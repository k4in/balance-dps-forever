-- Connects the game's events to Core and UI. Combat data the game hides
-- ("secret values") is never touched: Clean() turns it into nil.
local ADDON, ns = ...
local Core, UI, Options = ns.Core, ns.UI, ns.Options

local UPDATE_INTERVAL = 0.05
local LOG_LIMIT = 5000

local state = Core.NewState()
local db
local hotkeys = {}       -- key -> text on the icon
local plates = {}        -- nameplate frame -> dots table
local dotsByGUID = {}    -- target GUID -> dots table, where the GUID is readable
local sentDots           -- dots table of the target the last cast was sent at
local currentCast        -- castGUID of the running cast
local target = { kind = "player" } -- what Core.DotLimit needs to know about the target
local demo               -- { state, nextAt, key } while the demo runs
local active = false     -- level 60 druid

local function Print(...)
    print("|cffff7d0aBalance DPS:|r", ...)
end

local function Clean(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return value
end

local function Log(event, detail)
    if not (db and db.logging) then return end
    local now = GetTime()
    local first = Core.Recommend(state, now)
    local stacks = Core.Eclipse(state, now)
    if #db.log >= LOG_LIMIT then return end
    table.insert(db.log, string.format("%.2f;%s;%s;ecl=%d;is=%.1f;mf=%.1f;next=%s", now, event, tostring(detail or ""),
        stacks, Core.DotRemaining(state, "IS", now), Core.DotRemaining(state, "MF", now), first))
end

local function KeyOf(spellID)
    spellID = Clean(spellID)
    local name = spellID and Clean(C_Spell.GetSpellName(spellID))
    return name and Core.KEY_BY_NAME[name]
end

---------------------------------------------------------------- target

-- Inside instances the GUID of a creature is hidden. The nameplate frame belongs to
-- the same creature as long as the nameplate is visible, so that is the second way.
local function Plate(unit)
    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
    return ok and Clean(plate) or nil
end

local function RememberTarget()
    if not UnitExists("target") then return end
    local guid, plate = Clean(UnitGUID("target")), Plate("target")
    if guid then dotsByGUID[guid] = state.dots end
    if plate then plates[plate] = state.dots end
end

local function OnTargetChanged()
    local dots
    if UnitExists("target") then
        local guid, plate = Clean(UnitGUID("target")), Plate("target")
        dots = guid and dotsByGUID[guid] or plate and plates[plate]
    end
    Core.OnTargetChanged(state, dots or {})
    RememberTarget()
end

---------------------------------------------------------------- dying targets

local function IsBoss()
    if Clean(UnitIsBossMob("target")) or Clean(UnitClassification("target")) == "worldboss"
        or Clean(UnitLevel("target")) == -1 then
        return true
    end
    for i = 1, 5 do
        local ok, same = pcall(UnitIsUnit, "target", "boss" .. i)
        if ok and Clean(same) then return true end
    end
    return false
end

-- Kills are remembered by name, or where the game hides it by level and kind.
local function ReadTarget()
    if not UnitExists("target") or UnitIsPlayer("target") or not UnitCanAttack("player", "target") then
        target = { kind = "player" }
        return
    end
    local classification = Clean(UnitClassification("target")) or "normal"
    local kind = IsBoss() and "boss" or classification:find("elite") and "elite" or "normal"
    local who = Clean((UnitName("target"))) or kind .. " " .. tostring(Clean(UnitLevel("target")))
    target = { kind = kind, key = who .. (state.grouped and " (group)" or "") }
end

-- The clock runs from the first moment we fight this target until it is dead.
local function WatchKill(now)
    if target.kind == "player" then return end
    local dots = state.dots
    if UnitIsDead("target") then
        if dots.engagedAt and target.kind ~= "boss" then
            Core.LearnKill(db.kills, target.key, now - dots.engagedAt)
            Log("KILL", string.format("%s %.1f", target.key, now - dots.engagedAt))
        end
        dots.engagedAt = nil
    elseif state.inCombat and not dots.engagedAt then
        dots.engagedAt = now
    end
end

---------------------------------------------------------------- readable auras

local function AuraReadable(spellID)
    if not (C_Secrets and C_Secrets.ShouldSpellAuraBeSecret) then return false end
    local ok, secret = pcall(C_Secrets.ShouldSpellAuraBeSecret, spellID)
    return ok and Clean(secret) == false
end

local function ReadEclipse()
    if not AuraReadable(Core.ECLIPSE) then return end
    local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, Core.ECLIPSE)
    if not ok then return end
    if not aura then return Core.SetEclipse(state, 0, 0) end
    local stacks, expiration = Clean(aura.applications), Clean(aura.expirationTime)
    if stacks and expiration then Core.SetEclipse(state, math.max(1, stacks), expiration) end
end

local function ReadDots()
    for _, key in ipairs({ "IS", "MF" }) do
        local id = Core.SPELLS[key]
        if AuraReadable(id) then
            local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName, "target", C_Spell.GetSpellName(id), "HARMFUL|PLAYER")
            if ok then
                local expiration = aura and Clean(aura.expirationTime)
                if expiration or not aura then state.dots[key] = expiration end
            end
        end
    end
end

---------------------------------------------------------------- setup

local function ReadForm()
    local index = Clean(GetShapeshiftForm())
    local spellID = index and index > 0 and Clean((select(4, GetShapeshiftFormInfo(index))))
    if index then state.moonkin = spellID == Core.SPELLS.MK end
end

local function ReadTalents()
    if db.splendor ~= nil then
        Core.SetSplendor(state, db.splendor)
    else
        Core.SetSplendor(state, C_SpellBook.IsSpellKnown(Core.NATURES_SPLENDOR) or false)
    end
end

local BARS = {
    { 61, "MULTIACTIONBAR1BUTTON" }, { 49, "MULTIACTIONBAR2BUTTON" }, { 25, "MULTIACTIONBAR3BUTTON" },
    { 37, "MULTIACTIONBAR4BUTTON" }, { 145, "MULTIACTIONBAR5BUTTON" }, { 157, "MULTIACTIONBAR6BUTTON" },
    { 169, "MULTIACTIONBAR7BUTTON" },
}

local function BindingText(slot, command)
    local key = command and GetBindingKey(command)
        or GetBindingKey("CLICK BT4Button" .. slot .. ":Keybind")
        or GetBindingKey("CLICK BT4Button" .. slot .. ":LeftButton")
    return key and GetBindingText(key, "", true)
end

local function KeyInSlot(slot)
    local kind, id, subType = GetActionInfo(slot)
    kind, id, subType = Clean(kind), Clean(id), Clean(subType)
    if not id then return nil end
    if kind == "macro" and subType ~= "spell" then
        id = Clean((GetMacroSpell(id)))
    elseif kind ~= "spell" and kind ~= "macro" then
        return nil
    end
    return id and KeyOf(id)
end

local function ReadHotkeys()
    wipe(hotkeys)
    local function Scan(first, command)
        for i = 0, 11 do
            local key = KeyInSlot(first + i)
            if key and not hotkeys[key] then
                hotkeys[key] = BindingText(first + i, command and command .. (i + 1))
            end
        end
    end
    -- The main bar shows another page in Moonkin Form.
    local offset = Clean(C_ActionBar.GetBonusBarOffset()) or 0
    local page = offset > 0 and offset + 6 or Clean(C_ActionBar.GetActionBarPage()) or 1
    Scan((page - 1) * 12 + 1, "ACTIONBUTTON")
    for _, bar in ipairs(BARS) do Scan(bar[1], bar[2]) end
end

local function Hotkey(key)
    return hotkeys[key]
end

local function CheckActive()
    local _, class = UnitClass("player")
    active = class == "DRUID" and UnitLevel("player") >= 60
end

---------------------------------------------------------------- demo

-- A pretend fight that presses exactly what the addon recommends.
local function StartDemo()
    local s = Core.NewState()
    s.dotDuration = state.dotDuration
    demo = { state = s, busyUntil = GetTime() + 1, stopAt = GetTime() + 60 }
end

local function StepDemo(now)
    local s = demo.state
    if now >= demo.stopAt then
        ns.Settings.ToggleDemo()
        return
    end
    if now < demo.busyUntil then return end
    if s.cast then
        Core.OnCastSuccess(s, s.cast.key, now)
        s.inCombat = true
        demo.busyUntil = now + 0.3 -- reaction time, so that every next spell is seen
        return
    end
    local key = Core.Recommend(s, now)
    if key == "W" then
        Core.OnCastStart(s, key, now, 1.5)
        demo.busyUntil = now + 1.5
    elseif key == "SF" then
        local duration = Core.Eclipse(s, now) > 0 and 2.5 or 3
        Core.OnCastStart(s, key, now, duration)
        demo.busyUntil = now + duration
    else
        Core.OnCastSuccess(s, key, now)
        demo.busyUntil = now + 1.5
    end
end

---------------------------------------------------------------- diagnosis

-- What this client lets addons read right now. Run it in and out of combat.
local function Diagnose()
    local lines = {}
    local function Add(name, fn)
        local ok, value = pcall(fn)
        local text
        if not ok then
            text = "ERROR"
        elseif issecretvalue and issecretvalue(value) then
            text = "SECRET"
        else
            text = tostring(value)
        end
        table.insert(lines, name .. " = " .. text)
    end
    Add("build", function() return table.concat({ GetBuildInfo() }, " ", 1, 4) end)
    Add("inCombat", function() return InCombatLockdown() end)
    Add("eclipse aura secret", function() return C_Secrets.ShouldSpellAuraBeSecret(Core.ECLIPSE) end)
    Add("insect swarm aura secret", function() return C_Secrets.ShouldSpellAuraBeSecret(Core.SPELLS.IS) end)
    Add("moonfire aura secret", function() return C_Secrets.ShouldSpellAuraBeSecret(Core.SPELLS.MF) end)
    Add("target guid", function() return UnitGUID("target") and "readable" end)
    Add("target nameplate", function() return Plate("target") and "found" end)
    Add("target kind", function() return target.kind .. ", " .. tostring(target.key) end)
    Add("no new dots below", function()
        local limit, life = Core.DotLimit(state, target, db.kills)
        return string.format("%d%% health, expected life %s sec", limit * 100, life and string.format("%d", life) or "-")
    end)
    Add("health curve", function()
        local curve = C_CurveUtil.CreateCurve()
        curve:SetType(Enum.LuaCurveType.Step)
        curve:AddPoint(0, 0)
        curve:AddPoint(0.5, 1)
        return UnitHealthPercent("target", true, curve)
    end)
    Add("mana", function() return UnitPower("player", 0) end)
    Add("starfire cast time", function() return C_Spell.GetSpellInfo(Core.SPELLS.SF).castTime end)
    Add("starfire in range", function() return C_Spell.IsSpellInRange(Core.SPELLS.SF, "target") end)
    Add("form spell", function() return (select(4, GetShapeshiftFormInfo(GetShapeshiftForm()))) end)
    Add("nature's splendor known", function() return C_SpellBook.IsSpellKnown(Core.NATURES_SPLENDOR) end)
    Add("dot durations", function() return state.dotDuration.IS .. " / " .. state.dotDuration.MF end)
    for _, key in ipairs({ "MK", "W", "SF", "IS", "MF" }) do
        Add(key, function()
            return (C_SpellBook.IsSpellKnown(Core.SPELLS[key]) and "known" or "UNKNOWN") .. ", key " .. (hotkeys[key] or "-")
        end)
    end
    for _, line in ipairs(lines) do Print(line) end
    db.diag = db.diag or {}
    table.insert(db.diag, lines)
end

---------------------------------------------------------------- events

local handlers = {}
local frame = CreateFrame("Frame")

function handlers.PLAYER_REGEN_DISABLED()
    state.inCombat = true
    Log("COMBAT_START")
end

function handlers.PLAYER_REGEN_ENABLED()
    state.inCombat = false
    wipe(dotsByGUID)
    RememberTarget()
    ReadHotkeys()
    ReadEclipse()
    Log("COMBAT_END")
end

function handlers.PLAYER_TARGET_CHANGED()
    OnTargetChanged()
    ReadTarget()
    ReadDots()
    Log("TARGET")
end

function handlers.NAME_PLATE_UNIT_ADDED(token)
    local plate = Plate(token)
    if plate and UnitExists("target") and Plate("target") == plate then plates[plate] = state.dots end
end

function handlers.NAME_PLATE_UNIT_REMOVED(token)
    local plate = Plate(token)
    if plate then plates[plate] = nil end
end

function handlers.UNIT_SPELLCAST_SENT()
    sentDots = state.dots
end

function handlers.UNIT_SPELLCAST_START(_, castGUID, spellID)
    local key = KeyOf(spellID)
    if not key then return end
    currentCast = Clean(castGUID)
    local _, _, _, startMs, endMs = UnitCastingInfo("player")
    startMs, endMs = Clean(startMs), Clean(endMs)
    local duration = startMs and endMs and (endMs - startMs) / 1000
    Core.OnCastStart(state, key, GetTime(), duration)
    Log("START", key .. (duration and string.format(" %.2f", duration) or " ?"))
end

function handlers.UNIT_SPELLCAST_DELAYED()
    local _, _, _, _, endMs = UnitCastingInfo("player")
    endMs = Clean(endMs)
    if endMs and state.cast then state.cast.endT = endMs / 1000 end
end

function handlers.UNIT_SPELLCAST_STOP(_, castGUID)
    if currentCast and Clean(castGUID) == currentCast then
        currentCast = nil
        Core.OnCastStop(state)
    end
end
handlers.UNIT_SPELLCAST_FAILED = handlers.UNIT_SPELLCAST_STOP
handlers.UNIT_SPELLCAST_INTERRUPTED = handlers.UNIT_SPELLCAST_STOP

function handlers.UNIT_SPELLCAST_SUCCEEDED(_, _, spellID)
    local key = KeyOf(spellID)
    if not key then return end
    currentCast = nil
    Core.OnCastSuccess(state, key, GetTime(), sentDots)
    Log("SUCCESS", key)
end

function handlers.UNIT_COMBAT(_, event, _, _, school)
    event, school = Clean(event), Clean(school)
    if not event then return end
    if event ~= "WOUND" then Log("TARGET_" .. event, school) end
    local undone = Core.OnTargetCombat(state, event, school, GetTime())
    if undone then Log("MISSED", undone .. " " .. event) end
end

function handlers.UNIT_AURA(unit)
    if unit == "player" then ReadEclipse() else ReadDots() end
end

function handlers.UPDATE_SHAPESHIFT_FORM()
    ReadForm()
    ReadHotkeys()
end

handlers.INSTANCE_ENCOUNTER_ENGAGE_UNIT = ReadTarget -- now the boss units are known
handlers.UPDATE_BINDINGS = ReadHotkeys
handlers.UPDATE_BONUS_ACTIONBAR = ReadHotkeys
handlers.ACTIONBAR_PAGE_CHANGED = ReadHotkeys
handlers.ACTIONBAR_SLOT_CHANGED = ReadHotkeys
handlers.SPELLS_CHANGED = ReadTalents
handlers.PLAYER_LEVEL_UP = function() C_Timer.After(1, CheckActive) end

function handlers.GROUP_ROSTER_UPDATE()
    state.grouped = IsInGroup() and true or false
    ReadTarget()
end

function handlers.PLAYER_ENTERING_WORLD()
    handlers.GROUP_ROSTER_UPDATE()
    CheckActive()
    wipe(plates)
    state.inCombat = InCombatLockdown() and true or false
    ReadForm()
    ReadTalents()
    ReadHotkeys()
    OnTargetChanged()
end

function handlers.ADDON_LOADED(name)
    if name ~= ADDON then return end
    frame:UnregisterEvent("ADDON_LOADED")
    BalanceDPSDB = BalanceDPSDB or {}
    db = BalanceDPSDB
    db.log = db.log or {}
    db.kills = db.kills or {}
    UI.Create(db)
    Options.CreateMinimapButton(db)

    local unitEvents = {
        UNIT_SPELLCAST_SENT = "player", UNIT_SPELLCAST_START = "player", UNIT_SPELLCAST_STOP = "player",
        UNIT_SPELLCAST_FAILED = "player", UNIT_SPELLCAST_INTERRUPTED = "player",
        UNIT_SPELLCAST_DELAYED = "player", UNIT_SPELLCAST_SUCCEEDED = "player", UNIT_COMBAT = "target",
    }
    for event in pairs(handlers) do
        if event == "UNIT_AURA" then
            frame:RegisterUnitEvent(event, "player", "target")
        elseif unitEvents[event] then
            frame:RegisterUnitEvent(event, unitEvents[event])
        elseif event ~= "ADDON_LOADED" then
            frame:RegisterEvent(event)
        end
    end
end

frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(_, event, ...) handlers[event](...) end)

---------------------------------------------------------------- settings

local Settings = { MIN_SCALE = 0.5, MAX_SCALE = 3 }
ns.Settings = Settings

function Settings.Get() return db end
function Settings.DemoRunning() return demo ~= nil end

function Settings.SetHidden(hidden)
    db.hidden = hidden or nil
    Options.Refresh()
end

function Settings.SetCombatOnly(combatOnly)
    db.combatOnly = combatOnly or nil
    Options.Refresh()
end

function Settings.SetUnlocked(unlocked)
    db.unlocked = unlocked or nil
    UI.SetLocked(not unlocked)
    Options.Refresh()
end

function Settings.SetScale(scale)
    db.scale = math.min(Settings.MAX_SCALE, math.max(Settings.MIN_SCALE, math.floor(scale * 10 + 0.5) / 10))
    UI.ApplyPosition(db)
    Options.Refresh()
end

function Settings.ResetPosition()
    db.position = nil
    UI.ApplyPosition(db)
end

function Settings.ToggleDemo()
    if demo then demo = nil else StartDemo() end
    Options.Refresh()
end

---------------------------------------------------------------- display loop

local sinceUpdate = 0
frame:SetScript("OnUpdate", function(_, elapsed)
    if not db then return end
    local now = GetTime()
    if demo then StepDemo(now) end
    WatchKill(now)
    local shown = demo or db.unlocked
        or active and not db.hidden and (state.inCombat or not db.combatOnly)
    UI.SetShown(shown and true or false)
    if not shown then return end

    local current = demo and demo.state or state
    UI.SetCast(Core.CastProgress(current, now)) -- every frame, so that it moves smoothly
    sinceUpdate = sinceUpdate + elapsed
    if sinceUpdate < UPDATE_INTERVAL then return end
    sinceUpdate = 0
    -- All spells share one range. Without a target the answer is nil.
    local outOfRange = not demo and Clean(C_Spell.IsSpellInRange(Core.SPELLS.W, "target")) == false
    UI.SetDotLimit(demo and 0 or (Core.DotLimit(state, target, db.kills)))
    UI.Update(current, now, Hotkey, outOfRange, db.unlocked and "DRAG ME" or demo and "DEMO")
end)

---------------------------------------------------------------- commands

local commands = {
    unlock = function() Settings.SetUnlocked(true) end,
    lock = function() Settings.SetUnlocked(false) end,
    reset = Settings.ResetPosition,
    toggle = function() Settings.SetHidden(not db.hidden) end,
    demo = Settings.ToggleDemo,
    diag = Diagnose,
    log = function()
        db.logging = not db.logging or nil
        if db.logging then db.log = {} end
        Print(db.logging and "Recording started." or "Recording stopped. /reload writes it to disk.")
    end,
    scale = function(value)
        value = tonumber(value)
        if value then Settings.SetScale(value) else Print("/bdps scale 0.5 to 3") end
    end,
    splendor = function(value)
        if value == "on" then db.splendor = true elseif value == "off" then db.splendor = false else db.splendor = nil end
        ReadTalents()
        Print("Insect Swarm / Moonfire: " .. state.dotDuration.IS .. " / " .. state.dotDuration.MF .. " sec")
    end,
}

SLASH_BALANCEDPS1 = "/bdps"
SlashCmdList.BALANCEDPS = function(message)
    local command, value = message:lower():match("^(%S*)%s*(.-)$")
    if command == "" then
        Options.Toggle()
    elseif commands[command] then
        commands[command](value)
    else
        Print("/bdps opens the options. Also: unlock | lock | reset | scale 1.2 | toggle | demo | diag | log | splendor on/off/auto")
    end
end
