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
check("no cast, no progress", Core.CastProgress(s, 103), nil)
Core.OnCastStart(s, "SF", 104, 2.5)
check("cast progress", Core.CastProgress(s, 105.25), 0.5)
check("cast progress ends full", Core.CastProgress(s, 107), 1)
check("lost stop event", Core.CastProgress(s, 108), nil)

-- Wrath, Starfire, Starfire as the player sees it: big icon, small icon
local function shows(name, t, big, small)
    local a, b = Core.Display(s, t)
    check(name, a .. " " .. b, big .. " " .. small)
end
s = fight()
s.dots = { IS = 130, MF = 130 }
shows("before Wrath", 100, "W", "SF")
Core.OnCastStart(s, "W", 100, 1.5)
shows("casting Wrath", 101, "W", "SF")
Core.OnCastSuccess(s, "W", 101.5)
shows("Wrath done", 101.5, "SF", "SF")
Core.OnCastStart(s, "SF", 101.6, 2.5)
shows("casting the first Starfire", 103, "SF", "SF")
Core.OnCastSuccess(s, "SF", 104.1)
shows("first Starfire done", 104.1, "SF", "W")
Core.OnCastStart(s, "SF", 104.2, 2.5)
shows("casting the second Starfire", 105, "SF", "W")
Core.OnCastSuccess(s, "SF", 106.7)
shows("second Starfire done", 106.7, "W", "SF")

-- An instant has no cast to wait for.
s = fight()
s.dots = {}
shows("before Insect Swarm", 100, "IS", "MF")
Core.OnCastSuccess(s, "IS", 100)
shows("right after Insect Swarm", 100, "MF", "W")

s = fight()
s.dots.IS = nil
local old = s.dots
Core.OnCastSuccess(s, "IS", 100)
Core.OnTargetChanged(s, {})
check("resist on the new target is not ours", Core.OnTargetCombat(s, "RESIST", 8, 100.1), nil)
check("old target keeps its DoT", old.IS, 112)

---------------------------------------------------------------- mocked client
local now, rng
local Secret = {}
local function boom() error("touched a secret value", 3) end
Secret.__index, Secret.__newindex, Secret.__call, Secret.__add, Secret.__sub, Secret.__mul, Secret.__div =
    boom, boom, boom, boom, boom, boom, boom
Secret.__lt, Secret.__le, Secret.__eq, Secret.__concat, Secret.__len, Secret.__unm = boom, boom, boom, boom, boom, boom
local function secret(value) return setmetatable({ hidden = value }, Secret) end
local function reveal(value) return type(value) == "table" and rawget(value, "hidden") or value end

local NAMES = { [24858] = "Moonkin Form", [9912] = "Wrath", [25298] = "Starfire", [24977] = "Insect Swarm",
    [9835] = "Moonfire", [408255] = "Eclipse" }
local SLOTS = { [73] = 9912, [74] = 25298, [61] = 24977, [62] = 9835 } -- Moonkin page and first extra bar

local function widget(name)
    local w = { name = name, scripts = {}, events = {}, shown = true }
    return setmetatable(w, { __index = function(_, method)
        if method == "CreateTexture" or method == "CreateFontString" then return function() return widget() end end
        if method == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
        if method == "RegisterEvent" or method == "RegisterUnitEvent" then return function(self, e) self.events[e] = true end end
        if method == "UnregisterEvent" then return function(self, e) self.events[e] = nil end end
        if method == "SetText" then return function(self, t) self.text = t end end
        if method == "SetShown" then return function(self, v) self.shown = v end end
        if method == "SetTexture" then return function(self, t) self.id = t end end
        if method == "IsShown" then return function(self) return self.shown end end
        if method == "Hide" then return function(self) self.shown = false end end
        if method == "SetChecked" then return function(self, v) self.checked = v end end
        if method == "GetChecked" then return function(self) return self.checked end end
        if method == "SetAlpha" then return function(self, v) self.alpha = v end end
        if method == "SetFont" then return function(self, _, size) self.fontSize = size end end
        if method == "GetStringWidth" then return function(self) return #self.text * self.fontSize * 0.6 end end
        if method == "SetWidth" then return function(self, v) self.width = v end end
        if method == "GetWidth" or method == "GetEffectiveScale" then return function() return 1 end end
        if method == "GetCenter" then return function() return 0, 0 end end
        if method:match("^Get") then return function() return "CENTER", nil, "CENTER", 0, 0 end end
        return function() end
    end })
end

local function newClient(opt)
    now = 1000
    local c = { frames = {}, target = "boss", combat = false, form = 0, casting = nil, printed = {}, health = 1, plates = { boss = {}, add = {} } }
    local env = {
        issecretvalue = function(v) return rawequal(getmetatable(v), Secret) end,
        GetTime = function() return now end,
        CreateFrame = function(_, name) local w = widget(name) table.insert(c.frames, w) return w end,
        UIParent = {}, SlashCmdList = {}, UISpecialFrames = {}, Minimap = widget(), GameTooltip = widget(),
        CreateColor = function() return {} end,
        GetCursorPosition = function() return 0, 10 end,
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
        C_NamePlate = { GetNamePlateForUnit = function(unit)
            -- One frame per nameplate; c.plates maps a creature to its frame.
            local creature = unit == "target" and c.target or unit:match("^nameplate%-(.+)")
            return not opt.noPlates and creature and c.plates[creature] or nil
        end },
        UnitGUID = function() if opt.instance then return secret() end return c.target end,
        UnitExists = function() return c.target ~= nil end,
        UnitCanAttack = function() return true end,
        UnitIsDead = function() return c.health <= 0 end,
        UnitIsPlayer = function() return opt.noLimit or false end,
        UnitIsBossMob = function() return opt.kind == nil end,
        UnitClassification = function() return opt.kind or "elite" end,
        UnitIsUnit = function() return secret(true) end,
        UnitName = function() if opt.instance then return secret("x") end return c.target end,
        -- The game evaluates the curve; the addon gets a value it cannot read.
        UnitHealthPercent = function(_, _, curve)
            local result
            for _, point in ipairs(curve.points) do if c.health >= point[1] then result = point[2] end end
            return secret(result)
        end,
        Enum = { LuaCurveType = { Step = 1 } },
        C_CurveUtil = { CreateCurve = function()
            return { points = {}, SetType = function() end, AddPoint = function(self, x, y) table.insert(self.points, { x, y }) end }
        end },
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
    for _, file in ipairs({ "Core.lua", "UI.lua", "Options.lua", "Main.lua" }) do
        setfenv(assert(loadfile("BalanceDPS/" .. file)), env)("BalanceDPS", c.ns)
    end
    c.main = c.frames[1]
    function c.fire(event, ...)
        if c.main.events[event] then c.main.scripts.OnEvent(c.main, event, ...) end
    end
    -- What the addon shows: spy on UI.Update.
    local update = c.ns.UI.Update
    c.ns.UI.Update = function(st, ...)
        update(st, ...)
        c.state = st
        -- What the player sees: the layer that is not transparent.
        c.layer = nil
        for _, w in ipairs(c.frames) do
            if rawget(w, "big") and reveal(w.alpha) == 1 then
                assert(not c.layer, "both layers visible")
                c.layer = w
            end
        end
        c.first, c.second = c.layer.big.key, c.layer.small.key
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
    local r = { casts = 0, wrong = 0, resists = 0, slow = 0, late = 0, starfires = 0, uptime = { IS = 0, MF = 0 } }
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
        c.health = start and math.max(0.001, (finish - now) / opt.length) or 1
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
        local limit = opt.noLimit and 0 or opt.kind and dur.MF / opt.length or 0.07
        if start and (key == "IS" or key == "MF") and finish - now < dur[key] - 1.5 then r.late = r.late + 1 end
        if start and Core.Recommend(truth, now, c.health < limit) ~= key then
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
    local sum, fights = { wrongRate = 0, slowRate = 0, is = 0, mf = 0, resists = 0, late = 0 }, 100
    for seed = 1, fights do
        local r = boss(seed, opt)
        for key in pairs(sum) do sum[key] = sum[key] + r[key] / fights end
    end
    print(("%-34s wrong %4.1f%%  Starfire without Eclipse %4.1f%%  IS %4.1f%%  MF %4.1f%%  resists %4.1f  cut off DoTs %.2f"):format(
        name, sum.wrongRate * 100, sum.slowRate * 100, sum.is * 100, sum.mf * 100, sum.resists, sum.late))
    check(name .. ": wrong suggestions", sum.wrongRate <= limits.wrong, true)
    if limits.late then check(name .. ": DoTs cut off by death", sum.late <= limits.late, true) end
    check(name .. ": DoT uptime", math.min(sum.is, sum.mf) >= limits.uptime, true)
end

print("100 fights of 180 sec each")
suite("world boss, no resists", { length = 180, resist = 0 }, { wrong = 0.01, uptime = 0.85, late = 0.1 })
suite("the same without the health limit", { length = 180, resist = 0, noLimit = true }, { wrong = 0.01, uptime = 0.88 })
suite("9% resists", { length = 180, resist = 0.09 }, { wrong = 0.02, uptime = 0.85 })
suite("raid instance, hidden GUIDs", { length = 180, resist = 0.09, instance = true, splendor = true }, { wrong = 0.02, uptime = 0.85 })
suite("no nameplates, STOP before SUCCESS", { length = 180, resist = 0.09, instance = true, noPlates = true, stopFirst = true }, { wrong = 0.02, uptime = 0.85 })
suite("raid with 10 other casters", { length = 180, resist = 0.09, instance = true, splendor = true, raid = 10 }, { wrong = 0.07, uptime = 0.85 })

---------------------------------------------------------------- dying targets
suite("elite, 45 sec, life known", { length = 45, resist = 0, kind = "elite" }, { wrong = 0.02, uptime = 0.5, late = 0.1 })
suite("the same without the health limit", { length = 45, resist = 0, kind = "elite", noLimit = true }, { wrong = 0.02, uptime = 0.5 })
do
    local normal, kills = { kind = "normal", key = "Wolf" }, {}
    local s = Core.NewState()
    Core.SetSplendor(s, true)
    check("unknown mob: 15 of 20 sec", Core.DotLimit(s, normal, kills), 0.75)
    check("unknown elite: 15 of 45 sec", math.floor(Core.DotLimit(s, { kind = "elite", key = "x" }, kills) * 100 + 0.5), 33)
    check("boss", Core.DotLimit(s, { kind = "boss", key = "x" }, kills), 0.07)
    check("player", Core.DotLimit(s, { kind = "player" }, kills), 0)
    Core.LearnKill(kills, "Wolf", 50) Core.LearnKill(kills, "Wolf", 70)
    check("learned mob: 15 of 60 sec", Core.DotLimit(s, normal, kills), 0.25)
    for _ = 1, 5 do Core.LearnKill(kills, "Wolf", 10) end
    check("only the last kills count", Core.DotLimit(s, normal, kills), 1)

    s.inCombat = true
    check("dying target gets no DoTs", Core.Recommend(s, 100, true), "W")
    s.eclipse, s.eclipseExp, s.dots = 2, 115, { IS = 101, MF = 101 }
    check("and no Wrath to prepare them", Core.Recommend(s, 100, true), "SF")
end

---------------------------------------------------------------- target changes
local function combatClient(opt)
    local c = newClient(opt)
    c.form = 1
    c.fire("UPDATE_SHAPESHIFT_FORM")
    c.combat = true
    c.fire("PLAYER_REGEN_DISABLED")
    function c.cast(id)
        c.fire("UNIT_SPELLCAST_SENT", "player", "x", "g", id)
        c.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id)
        now = now + 1.5
    end
    function c.select(target)
        c.target = target
        c.fire("PLAYER_TARGET_CHANGED")
    end
    function c.remaining(key)
        c.tick()
        return math.floor(Core.DotRemaining(c.state, key, now) + 0.5)
    end
    return c
end
local SWARM, MOONFIRE = Core.SPELLS.IS, Core.SPELLS.MF

for _, instance in ipairs({ false, true }) do
    local where = instance and " (instance)" or " (open world)"
    local c = combatClient({ instance = instance })
    c.cast(SWARM) c.cast(MOONFIRE)
    check("both DoTs up" .. where, c.tick(), "W")
    c.select("add")
    check("add has no DoTs" .. where, c.tick(), "IS")
    c.cast(SWARM)
    check("add needs Moonfire" .. where, c.tick(), "MF")
    c.select("boss")
    check("boss Swarm kept running" .. where, c.remaining("IS"), 8)
    check("boss Moonfire kept running" .. where, c.remaining("MF"), 9)
    c.select("add")
    check("add keeps only its Swarm" .. where, c.tick(), "MF")
    c.select(nil)
    check("shown without target" .. where, c.tick() ~= nil, true)
    check("no timers without target" .. where, c.remaining("IS"), 0)
    now = now + 9
    c.select("boss")
    check("DoTs ran out while away" .. where, c.tick(), "IS")
end

do -- The game reuses nameplate frames for other creatures.
    local c = combatClient({ instance = true })
    c.cast(SWARM)
    c.select(nil)
    c.fire("NAME_PLATE_UNIT_REMOVED", "nameplate-boss")
    c.plates.new, c.plates.boss = c.plates.boss, nil
    c.fire("NAME_PLATE_UNIT_ADDED", "nameplate-new")
    c.select("new")
    check("reused nameplate starts clean", c.tick(), "IS")
end

do -- The nameplate appears only after the target got its DoT.
    local c = combatClient({ instance = true })
    local plate = c.plates.boss
    c.plates.boss = nil
    c.select("boss")
    c.cast(SWARM)
    c.plates.boss = plate
    c.fire("NAME_PLATE_UNIT_ADDED", "nameplate-boss")
    c.select("add")
    c.select("boss")
    check("late nameplate", c.tick(), "MF")
end

for _, instance in ipairs({ false, true }) do -- learning in the client
    local where = instance and " (instance)" or " (open world)"
    local c = combatClient({ instance = instance, kind = "normal" })
    check("healthy mob gets DoTs" .. where, c.tick(), "IS")
    c.health = 0.5
    check("half dead mob does not" .. where, c.tick(), "W")
    now = now + 40
    c.health = 0
    c.tick() c.tick()
    local key, list = next(c.env.BalanceDPSDB.kills)
    check("kill remembered as" .. where, key, instance and "normal 60" or "boss")
    check("kill time" .. where, #list == 1 and math.floor(list[1] + 0.5), 40)
    c.select("add")
    c.health = 0.5
    check("next mob uses it only for its own kind" .. where, c.tick(), instance and "IS" or "W")
end

---------------------------------------------------------------- display and options
do
    local c = newClient({})
    c.form = 1
    c.fire("UPDATE_SHAPESHIFT_FORM")
    c.tick()
    local function find(name) for _, w in ipairs(c.frames) do if rawget(w, "name") == name then return w end end end
    local icon
    icon = c.layer.big
    local after = c.layer.small
    local root, slash, db = find("BalanceDPSFrame"), c.env.SlashCmdList.BALANCEDPS, c.env.BalanceDPSDB
    check("hotkey from the Moonkin bar", icon.hotkey.text, "1")
    check("big hotkey", icon.hotkey.fontSize, 32)
    check("hotkey of the spell after", after.hotkey.text, "1")
    c.fire("PLAYER_REGEN_DISABLED") c.tick()
    check("long hotkey", icon.hotkey.text, "SHIFT-E")
    check("long hotkey fits the icon", icon.hotkey:GetStringWidth() <= 62, true)
    check("spell without a key", after.hotkey.text, "")
    c.fire("PLAYER_REGEN_ENABLED")

    check("shown out of combat by default", root.shown, true)
    c.ns.Settings.SetCombatOnly(true) c.tick()
    check("only in fight: hidden", root.shown, false)
    c.fire("PLAYER_REGEN_DISABLED") c.tick()
    check("only in fight: shown", root.shown, true)
    c.fire("PLAYER_REGEN_ENABLED")
    c.ns.Settings.SetCombatOnly(false)
    slash("toggle") c.tick()
    check("toggle hides", root.shown, false)
    slash("unlock") c.tick()
    check("unlocked is always shown", root.shown, true)
    slash("lock") slash("toggle") c.tick()
    check("toggle shows", root.shown, true)

    c.casting = { t = now, e = now + 2 }
    c.fire("UNIT_SPELLCAST_START", "player", "x", Core.SPELLS.W)
    now = now + 1 c.tick()
    check("cast darkens half the icon", math.abs(icon.sweep.width - 24) < 0.01 and icon.sweep.shown, true)
    c.fire("UNIT_SPELLCAST_INTERRUPTED", "player", "x", Core.SPELLS.W)
    c.tick()
    check("interrupted cast clears the icon", icon.sweep.shown or icon.edge.shown, false)

    local minimap = find("BalanceDPSMinimapButton")
    check("no window before the click", find("BalanceDPSOptions"), nil)
    minimap.scripts.OnClick(minimap)
    local window = find("BalanceDPSOptions")
    check("minimap button opens the options", window.shown, true)
    minimap.scripts.OnClick(minimap)
    check("and closes them", window.shown, false)
    minimap.scripts.OnDragStart(minimap)
    minimap.scripts.OnUpdate(minimap)
    minimap.scripts.OnDragStop(minimap)
    check("minimap button dragged to the top", math.floor(db.minimapAngle + 0.5), 90)

    -- Every control of the window
    for _, w in ipairs(c.frames) do
        if w.scripts.OnClick and w ~= minimap then w.scripts.OnClick(w) end
        if w.scripts.OnValueChanged then w.scripts.OnValueChanged(w, 1.4499, true) end
    end
    check("slider sets the scale", db.scale, 1.4)
    check("buttons unlock and start the demo", db.unlocked and c.ns.Settings.DemoRunning(), true)
    slash("demo") slash("lock")
    for _, command in ipairs({ "", "scale 9", "scale x", "reset", "unknown", "diag", "log", "splendor on", "splendor auto" }) do
        slash(command)
    end
    check("scale is limited", db.scale, 3)
    c.combat = true
    slash("diag")
    local text = table.concat(c.printed, "\n")
    check("diag reports hidden mana", text:find("mana = SECRET", 1, true) ~= nil, true)
    check("diag has no errors", text:find("ERROR", 1, true), nil)

    db.hidden, db.combatOnly = nil, nil
    slash("demo")
    local seen = {}
    for _ = 1, 590 do now = now + 0.1 local key = c.tick() if key then seen[key] = true end end
    check("demo shows the rotation", seen.W and seen.SF and seen.IS and seen.MF, true)
    check("demo still running", c.ns.Settings.DemoRunning(), true)
    now = now + 2 c.tick()
    check("demo ends", c.ns.Settings.DemoRunning(), false)

    local mage = newClient({ class = "MAGE" })
    check("hidden for other classes", mage.tick(), nil)
end

print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
