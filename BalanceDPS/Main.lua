-- Connects the game's events to Core and UI. Combat data the game hides
-- ("secret values") is never touched: Clean() turns it into nil.
local ADDON, ns = ...
local Core, UI = ns.Core, ns.UI

local UPDATE_INTERVAL = 0.05
local LOG_LIMIT = 5000

local state = Core.NewState()
local db
local keyByName = {}     -- localized spell name -> key, so every rank counts
local hotkeys = {}       -- key -> text on the icon
local plates = {}        -- nameplate token -> dots table
local dotsByGUID = {}    -- target GUID -> dots table, where the GUID is readable
local sentDots           -- dots table of the target the last cast was sent at
local currentCast        -- castGUID of the running cast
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
    return name and keyByName[name]
end

---------------------------------------------------------------- target

-- Inside instances the GUID of a creature is hidden. Its nameplate token stays
-- the same as long as the nameplate is visible, so that is the second way.
local function TargetPlate()
    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, "target")
    if not ok or not plate then return nil end
    return Clean(plate.namePlateUnitToken) or Clean(plate.UnitFrame and plate.UnitFrame.unit)
end

local function RememberTarget()
    local guid = Clean(UnitGUID("target"))
    local token = TargetPlate()
    if guid then dotsByGUID[guid] = state.dots end
    if token then plates[token] = state.dots end
end

local function OnTargetChanged()
    if not UnitExists("target") then
        state.dots = {}
        return
    end
    local guid = Clean(UnitGUID("target"))
    local token = TargetPlate()
    state.dots = guid and dotsByGUID[guid] or token and plates[token] or {}
    RememberTarget()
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
    demo = { state = s, busyUntil = GetTime() + 2, stopAt = GetTime() + 60 }
end

local function StepDemo(now)
    local s = demo.state
    if now >= demo.stopAt then
        demo = nil
        Print("Demo finished.")
        return
    end
    if now < demo.busyUntil then return end
    if s.cast then
        Core.OnCastSuccess(s, s.cast.key, now)
        s.inCombat = true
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
    Add("target nameplate", TargetPlate)
    Add("mana", function() return UnitPower("player", 0) end)
    Add("starfire cast time", function() return C_Spell.GetSpellInfo(Core.SPELLS.SF).castTime end)
    Add("starfire in range", function() return C_Spell.IsSpellInRange(Core.SPELLS.SF, "target") end)
    Add("form spell", function() return (select(4, GetShapeshiftFormInfo(GetShapeshiftForm()))) end)
    Add("nature's splendor known", function() return C_SpellBook.IsSpellKnown(Core.NATURES_SPLENDOR) end)
    Add("dot durations", function() return state.dotDuration.IS .. " / " .. state.dotDuration.MF end)
    for _, key in ipairs({ "MK", "W", "SF", "IS", "MF", "HU" }) do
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

handlers.PLAYER_TARGET_CHANGED = function()
    OnTargetChanged()
    ReadDots()
    Log("TARGET")
end

function handlers.NAME_PLATE_UNIT_ADDED(token)
    if UnitExists("target") and TargetPlate() == token then plates[token] = state.dots end
end

function handlers.NAME_PLATE_UNIT_REMOVED(token)
    plates[token] = nil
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

handlers.UPDATE_BINDINGS = ReadHotkeys
handlers.UPDATE_BONUS_ACTIONBAR = ReadHotkeys
handlers.ACTIONBAR_PAGE_CHANGED = ReadHotkeys
handlers.ACTIONBAR_SLOT_CHANGED = ReadHotkeys
handlers.SPELLS_CHANGED = ReadTalents
handlers.PLAYER_LEVEL_UP = function() C_Timer.After(1, CheckActive) end

function handlers.GROUP_ROSTER_UPDATE()
    state.grouped = IsInGroup() and true or false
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
    for key, id in pairs(Core.SPELLS) do
        local spellName = C_Spell.GetSpellName(id)
        if spellName then keyByName[spellName] = key end
    end
    UI.Create(db)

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

---------------------------------------------------------------- display loop

local function HasEnemy()
    return UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target")
end

local elapsedTotal = 0
frame:SetScript("OnUpdate", function(_, elapsed)
    elapsedTotal = elapsedTotal + elapsed
    if elapsedTotal < UPDATE_INTERVAL or not db then return end
    elapsedTotal = 0
    local now = GetTime()
    if demo then StepDemo(now) end
    if demo then
        UI.SetShown(true)
        UI.Update(demo.state, now, Hotkey, false, "DEMO")
        return
    end
    local shown = db.unlocked or active and not db.hidden and HasEnemy()
    UI.SetShown(shown)
    if not shown then return end
    -- All single target spells share one range.
    local outOfRange = Clean(C_Spell.IsSpellInRange(Core.SPELLS.W, "target")) == false
    UI.Update(state, now, Hotkey, outOfRange, state.aoe and "AOE")
end)

---------------------------------------------------------------- commands

local commands = {
    unlock = function() db.unlocked = true UI.SetLocked(false) Print("Drag the icon, then /bdps lock.") end,
    lock = function() db.unlocked = nil UI.SetLocked(true) Print("Locked.") end,
    reset = function() db.position, db.scale = nil, nil UI.ApplyPosition(db) end,
    toggle = function() db.hidden = not db.hidden or nil Print(db.hidden and "Hidden." or "Shown.") end,
    aoe = function() state.aoe = not state.aoe Print(state.aoe and "AoE: Hurricane." or "Single target.") end,
    demo = function() if demo then demo = nil else StartDemo() end end,
    diag = Diagnose,
    log = function()
        db.logging = not db.logging or nil
        if db.logging then db.log = {} end
        Print(db.logging and "Recording started." or "Recording stopped. /reload writes it to disk.")
    end,
    scale = function(value)
        value = tonumber(value)
        if not value or value < 0.5 or value > 3 then return Print("/bdps scale 0.5 to 3") end
        db.scale = value
        UI.ApplyPosition(db)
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
    if commands[command] then
        commands[command](value)
    else
        Print("/bdps unlock | lock | reset | scale 1.2 | toggle | aoe | demo | diag | log | splendor on/off/auto")
    end
end
