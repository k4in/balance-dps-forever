-- Run from the repository root: luajit tests/run.lua
-- 1. unit tests of the rotation, 2. the whole addon in a mocked WoW client that
-- hides combat data, fighting simulated bosses.
local failures, checks = 0, 0
local function check(name, got, want)
    checks = checks + 1
    if got ~= want then
        failures = failures + 1
        print(("FAIL %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
end

local function load(file, ns)
    assert(loadfile("BalanceDPS/" .. file))("BalanceDPS", ns)
end

---------------------------------------------------------------- unit tests
local ns = {}
load("Core.lua", ns)
local Core = ns.Core

local function fight()
    local s = Core.NewState()
    s.inCombat = true
    s.dots = { IS = 112, MF = 112 }
    return s
end
local function eclipse(s, n) s.eclipse, s.eclipseExp = n, 115 end

local s = Core.NewState()
s.moonkin = false
check("moonkin form first", Core.Recommend(s, 100), "MK")
s.moonkin = true
check("opener", Core.Recommend(s, 100), "W")
check("opener, second Wrath", select(2, Core.Recommend(s, 100)), "W")
s.inCombat = true
check("Insect Swarm missing", Core.Recommend(s, 100), "IS")
check("Moonfire after it", select(2, Core.Recommend(s, 100)), "MF")

s = fight()
check("no Eclipse", Core.Recommend(s, 100), "W")
check("Starfire after Wrath", select(2, Core.Recommend(s, 100)), "SF")
eclipse(s, 1)
check("Eclipse up", Core.Recommend(s, 100), "SF")
check("last stack used", select(2, Core.Recommend(s, 100)), "W")
s.eclipseExp = 100
check("Eclipse expired", Core.Recommend(s, 100), "W")
eclipse(s, 2) s.dots.MF = 102
check("DoT ends during Starfire", Core.Recommend(s, 100), "W")
eclipse(s, 3)
check("no Wrath at 3 stacks", Core.Recommend(s, 100), "SF")

s = fight()
Core.OnCastStart(s, "W", 100, 1.5)
check("counts the running Wrath", Core.Recommend(s, 100.2), "SF")
check("stacks not shown early", (Core.Eclipse(s, 100.2)), 0)
Core.OnCastSuccess(s, "W", 101.5)
check("2 stacks per Wrath", (Core.Eclipse(s, 101.5)), 2)
Core.OnTargetCombat(s, "RESIST", 64, 102)
check("resist of another school", (Core.Eclipse(s, 102)), 2)
check("resisted Wrath", Core.OnTargetCombat(s, "RESIST", 8, 102.1), "W")
check("stacks taken back", (Core.Eclipse(s, 102.1)), 0)

s = fight()
s.grouped = true
Core.OnCastSuccess(s, "W", 100)
check("in a group a Nature resist is not ours", Core.OnTargetCombat(s, "RESIST", 8, 101), nil)

s = fight()
eclipse(s, 3)
Core.OnCastSuccess(s, "W", 100)
check("cap at 4", (Core.Eclipse(s, 100)), 4)
Core.OnTargetCombat(s, "RESIST", 8, 100.5)
check("capped Wrath resisted", (Core.Eclipse(s, 100.5)), 3)

s = fight()
s.dots.MF = nil
Core.OnCastSuccess(s, "MF", 100)
check("Moonfire timer", Core.DotRemaining(s, "MF", 100), 12)
Core.OnTargetCombat(s, "RESIST", 64, 100.1)
check("resisted Moonfire", Core.DotRemaining(s, "MF", 100.1), 0)
Core.OnCastSuccess(s, "MF", 102)
Core.OnTargetCombat(s, "RESIST", 64, 104)
check("late resist is not ours", Core.DotRemaining(s, "MF", 104), 10)
Core.SetSplendor(s, true)
Core.OnCastSuccess(s, "IS", 104)
check("Nature's Splendor", Core.DotRemaining(s, "IS", 104), 14)

s = fight()
eclipse(s, 2)
Core.OnCastStart(s, "SF", 100, 3.0)
check("slow Starfire: no Eclipse", (Core.Eclipse(s, 100)), 0)
Core.OnCastStart(s, "SF", 103, 2.5)
check("fast Starfire: Eclipse", (Core.Eclipse(s, 103)), 1)
Core.OnCastStop(s)
check("cancelled cast keeps stacks", (Core.Eclipse(s, 103)), 1)

---------------------------------------------------------------- mocked client
local now, rng
local Secret = {}
local function boom() error("touched a secret value", 3) end
Secret.__index, Secret.__newindex, Secret.__call, Secret.__add, Secret.__sub, Secret.__mul, Secret.__div =
    boom, boom, boom, boom, boom, boom, boom
Secret.__lt, Secret.__le, Secret.__eq, Secret.__concat, Secret.__len, Secret.__unm = boom, boom, boom, boom, boom, boom
local function secret() return setmetatable({}, Secret) end

local NAMES = { [24858] = "Moonkin Form", [9912] = "Wrath", [25298] = "Starfire", [24977] = "Insect Swarm",
    [9835] = "Moonfire", [17402] = "Hurricane", [408255] = "Eclipse" }
local SLOTS = { [73] = 9912, [74] = 25298, [61] = 24977, [62] = 9835 } -- Moonkin page and first extra bar

local function widget()
    local w = { scripts = {}, events = {}, shown = true }
    return setmetatable(w, { __index = function(_, method)
        if method == "CreateTexture" or method == "CreateFontString" then return function() return widget() end end
        if method == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
        if method == "RegisterEvent" or method == "RegisterUnitEvent" then return function(self, e) self.events[e] = true end end
        if method == "UnregisterEvent" then return function(self, e) self.events[e] = nil end end
        if method == "SetText" then return function(self, t) self.text = t end end
        if method == "SetShown" then return function(self, v) self.shown = v end end
        if method == "SetTexture" then return function(self, t) self.id = t end end
        if method:match("^Get") then return function() return "CENTER", nil, "CENTER", 0, 0 end end
        return function() end
    end })
end

local function newClient(opt)
    now = 1000
    local c = { frames = {}, target = "boss", combat = false, form = 0, casting = nil, printed = {} }
    local env = {
        issecretvalue = function(v) return rawequal(getmetatable(v), Secret) end,
        GetTime = function() return now end,
        CreateFrame = function() local w = widget() table.insert(c.frames, w) return w end,
        UIParent = {}, SlashCmdList = {},
        print = function(...) table.insert(c.printed, table.concat({ ... }, " ")) end,
        wipe = function(t) for k in pairs(t) do t[k] = nil end end,
        C_Timer = { After = function() end },
        C_Spell = {
            GetSpellName = function(id) return NAMES[id] end,
            GetSpellTexture = function(id) return id end,
            GetSpellInfo = function() return { castTime = 3000 } end,
            IsSpellInRange = function() return true end,
        },
        C_SpellBook = { IsSpellKnown = function(id) return id ~= 1223083 or opt.splendor or false end },
        C_ActionBar = { GetBonusBarOffset = function() return c.form end, GetActionBarPage = function() return 1 end },
        C_Secrets = { ShouldSpellAuraBeSecret = function() return c.combat end },
        C_UnitAuras = {
            GetPlayerAuraBySpellID = function()
                if c.combat then error("secret aura") end
                return c.aura and c.aura()
            end,
            GetAuraDataBySpellName = function() if c.combat then error("secret aura") end return nil end,
        },
        C_NamePlate = { GetNamePlateForUnit = function()
            return c.target and not opt.noPlates and { namePlateUnitToken = "nameplate-" .. c.target } or nil
        end },
        UnitGUID = function() if opt.instance then return secret() end return c.target end,
        UnitExists = function() return c.target ~= nil end,
        UnitCanAttack = function() return true end,
        UnitIsDead = function() return false end,
        UnitClass = function() return "Druide", opt.class or "DRUID" end,
        UnitLevel = function() return 60 end,
        IsInGroup = function() return opt.raid ~= nil end,
        UnitPower = function() return secret() end,
        InCombatLockdown = function() return c.combat end,
        GetBuildInfo = function() return "1.60.1", "71619", "Dec", 16001 end,
        GetShapeshiftForm = function() return c.form end,
        GetShapeshiftFormInfo = function() return 1, true, true, 24858 end,
        GetActionInfo = function(slot) if SLOTS[slot] then return "spell", SLOTS[slot], "spell" end end,
        GetMacroSpell = function() end,
        GetBindingKey = function(command) return ({ ACTIONBUTTON1 = "1", ACTIONBUTTON2 = "2", MULTIACTIONBAR1BUTTON1 = "SHIFT-E" })[command] end,
        GetBindingText = function(key) return key end,
        UnitCastingInfo = function()
            if c.casting then return "", "", 1, c.casting.t * 1000, c.casting.e * 1000 end
        end,
    }
    setmetatable(env, { __index = _G })
    c.env = env
    c.ns = {}
    for _, file in ipairs({ "Core.lua", "UI.lua", "Main.lua" }) do
        setfenv(assert(loadfile("BalanceDPS/" .. file)), env)("BalanceDPS", c.ns)
    end
    c.main = c.frames[1]
    function c.fire(event, ...)
        if c.main.events[event] then c.main.scripts.OnEvent(c.main, event, ...) end
    end
    -- What the addon shows: spy on UI.Update.
    local update = c.ns.UI.Update
    c.ns.UI.Update = function(st, ...)
        c.first, c.second = update(st, ...)
        c.state = st
        return c.first, c.second
    end
    function c.tick() c.first = nil c.main.scripts.OnUpdate(c.main, 0.1) return c.first end
    c.fire("ADDON_LOADED", "BalanceDPS")
    c.fire("PLAYER_ENTERING_WORLD")
    return c
end

-- The boss fight. The truth lives here; the addon only gets events.
local function boss(seed, opt)
    math.randomseed(seed)
    rng = math.random
    local c = newClient(opt)
    local dur = { IS = opt.splendor and 14 or 12, MF = opt.splendor and 15 or 12 }
    local ecl, eclExp, dots, grace, travel = 0, 0, {}, 0, 0.8
    local queue = {}
    local r = { casts = 0, wrong = 0, resists = 0, slow = 0, starfires = 0, uptime = { IS = 0, MF = 0 } }
    local function at(t, fn) table.insert(queue, { t = t, fn = fn }) end
    local function advance(t)
        while true do
            local best
            for i, q in ipairs(queue) do if q.t <= t and (not best or q.t < queue[best].t) then best = i end end
            if not best then break end
            local q = table.remove(queue, best)
            now = math.max(now, q.t)
            q.fn()
        end
        now = t
    end
    local function stacks() return ecl > 0 and eclExp > now and ecl or 0 end
    c.aura = function() if stacks() > 0 then return { applications = ecl, expirationTime = eclExp } end end
    local start, finish
    local id, guid = Core.SPELLS, 0

    while not start or now < finish do
        advance(now + 0.03 + rng() * 0.12) -- reaction time
        local key = c.tick()
        assert(key, "nothing shown")
        r.casts = r.casts + 1
        guid = guid + 1
        local cast = "cast" .. guid
        -- What a player who sees everything would press.
        local truth = Core.NewState()
        truth.moonkin, truth.inCombat = c.form == 1, c.combat
        truth.eclipse, truth.eclipseExp, truth.dots = ecl, eclExp, dots
        truth.dotDuration = dur
        if start and Core.Recommend(truth, now) ~= key then
            r.wrong = r.wrong + 1
            if os.getenv("VERBOSE") then
                print(("%.2f shows %s, best %s; eclipse %d/%d IS %.2f/%.2f MF %.2f/%.2f"):format(now - start, key, (Core.Recommend(truth, now)),
                    (Core.Eclipse(c.state, now)), stacks(), Core.DotRemaining(c.state, "IS", now), (dots.IS or 0) - now,
                    Core.DotRemaining(c.state, "MF", now), (dots.MF or 0) - now))
            end
        end

        c.fire("UNIT_SPELLCAST_SENT", "player", "x", cast, id[key])
        local haste = grace > now and 0.9 or 1
        local duration
        if key == "W" then duration = 1.5 * haste
        elseif key == "SF" then
            duration = (stacks() > 0 and 2.5 or 3) * haste
            r.starfires = r.starfires + 1
            if stacks() == 0 then r.slow = r.slow + 1 end
        end
        if duration then
            c.casting = { t = now, e = now + duration }
            c.fire("UNIT_SPELLCAST_START", "player", cast, id[key])
            advance(now + duration)
            c.casting = nil
            if opt.stopFirst then c.fire("UNIT_SPELLCAST_STOP", "player", cast, id[key]) end
        end
        local lands = rng() >= opt.resist
        if key == "W" and lands then ecl, eclExp = math.min(4, stacks() + 2), now + 15 end
        if key == "SF" then ecl = math.max(0, stacks() - 1) end
        if (key == "IS" or key == "MF") and lands then
            local from = math.max(now, dots[key] or 0)
            dots[key] = now + dur[key]
            if start then r.uptime[key] = r.uptime[key] + math.min(dots[key], finish) - math.min(from, finish) end
        end
        if key == "MK" then c.form = 1 end
        c.fire("UNIT_SPELLCAST_SUCCEEDED", "player", cast, id[key])
        if not opt.stopFirst then c.fire("UNIT_SPELLCAST_STOP", "player", cast, id[key]) end
        if key == "MK" then
            c.fire("UPDATE_SHAPESHIFT_FORM")
        else
            c.fire("UNIT_AURA", "player")
            local school = key ~= "MF" and key ~= "SF" and 8 or 64
            at(now + (key == "W" and travel or 0.05), function()
                if not start then
                    start, finish = now, now + opt.length
                    c.combat = true
                    c.fire("PLAYER_REGEN_DISABLED")
                end
                if lands then
                    if rng() < 0.3 then grace = now + 3 end
                    c.fire("UNIT_COMBAT", "target", "WOUND", "", secret(), school)
                else
                    r.resists = r.resists + 1
                    c.fire("UNIT_COMBAT", "target", "RESIST", "", secret(), school)
                end
            end)
        end
        -- Other raid members hitting the same boss
        for _ = 1, opt.raid or 0 do
            at(now + rng() * 1.5, function()
                c.fire("UNIT_COMBAT", "target", rng() < 0.05 and "RESIST" or "WOUND", "", secret(), rng() < 0.3 and 8 or 64)
            end)
        end
        if not duration then advance(now + 1.5 * haste) end
    end
    r.wrongRate = r.wrong / r.casts
    r.slowRate = r.slow / math.max(1, r.starfires)
    r.is, r.mf = r.uptime.IS / opt.length, r.uptime.MF / opt.length
    return r
end

local function suite(name, opt, limits)
    local sum, fights = { wrongRate = 0, slowRate = 0, is = 0, mf = 0, resists = 0 }, 100
    for seed = 1, fights do
        local r = boss(seed, opt)
        for key in pairs(sum) do sum[key] = sum[key] + r[key] / fights end
    end
    print(("%-34s wrong %4.1f%%  Starfire without Eclipse %4.1f%%  IS %4.1f%%  MF %4.1f%%  resists %.1f"):format(
        name, sum.wrongRate * 100, sum.slowRate * 100, sum.is * 100, sum.mf * 100, sum.resists))
    check(name .. ": wrong suggestions", sum.wrongRate <= limits.wrong, true)
    check(name .. ": DoT uptime", math.min(sum.is, sum.mf) >= limits.uptime, true)
end

print("100 fights of 180 sec each")
suite("world boss, no resists", { length = 180, resist = 0 }, { wrong = 0.01, uptime = 0.88 })
suite("9% resists", { length = 180, resist = 0.09 }, { wrong = 0.02, uptime = 0.85 })
suite("raid instance, hidden GUIDs", { length = 180, resist = 0.09, instance = true, splendor = true }, { wrong = 0.02, uptime = 0.85 })
suite("no nameplates, STOP before SUCCESS", { length = 180, resist = 0.09, instance = true, noPlates = true, stopFirst = true }, { wrong = 0.02, uptime = 0.85 })
suite("raid with 10 other casters", { length = 180, resist = 0.09, instance = true, splendor = true, raid = 10 }, { wrong = 0.07, uptime = 0.85 })

---------------------------------------------------------------- behaviour in the client
for _, instance in ipairs({ false, true }) do
    local c = newClient({ instance = instance })
    c.form = 1
    c.fire("UPDATE_SHAPESHIFT_FORM")
    c.combat = true
    c.fire("PLAYER_REGEN_DISABLED")
    local function cast(id)
        c.fire("UNIT_SPELLCAST_SENT", "player", "x", "g", id)
        c.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id)
    end
    cast(24977)
    now = now + 2
    c.target = "add"
    c.fire("PLAYER_TARGET_CHANGED")
    check("new target needs DoTs", c.tick(), "IS")
    c.target = "boss"
    c.fire("PLAYER_TARGET_CHANGED")
    check("old target remembered, instance " .. tostring(instance), c.tick(), "MF")
    c.target = nil
    c.fire("PLAYER_TARGET_CHANGED")
    check("hidden without target", c.tick(), nil)
end

do
    local c = newClient({})
    c.form = 1
    c.fire("UPDATE_SHAPESHIFT_FORM")
    c.tick()
    local found
    for _, w in ipairs(c.frames) do if rawget(w, "hotkey") then found = w.hotkey.text end end
    check("hotkey from the Moonkin bar", found, "1")
    for _, command in ipairs({ "", "unlock", "lock", "scale 1.2", "scale x", "reset", "aoe", "aoe", "diag", "log", "splendor on", "splendor auto", "toggle", "toggle" }) do
        c.env.SlashCmdList.BALANCEDPS(command)
    end
    c.combat = true
    c.env.SlashCmdList.BALANCEDPS("diag")
    local text = table.concat(c.printed, "\n")
    check("diag reports hidden mana", text:find("mana = SECRET", 1, true) ~= nil, true)
    check("diag has no errors", text:find("ERROR", 1, true), nil)
    c.env.SlashCmdList.BALANCEDPS("demo")
    local seen = {}
    for _ = 1, 650 do now = now + 0.1 local key = c.tick() if key then seen[key] = true end end
    check("demo shows the rotation", seen.W and seen.SF and seen.IS and seen.MF, true)
    check("demo ends", c.printed[#c.printed]:find("Demo finished", 1, true) ~= nil, true)

    check("hidden for other classes", newClient({ class = "MAGE" }).tick(), nil)
end

print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
