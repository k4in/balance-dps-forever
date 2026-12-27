-- Rotation logic and combat tracking. No WoW API in this file, so that
-- tests/run.lua can run it outside the game. Every function gets the time passed in.
local _, ns = ...

local Core = {}
ns.Core = Core

-- Short keys used everywhere: MK Moonkin Form, W Wrath, SF Starfire,
-- IS Insect Swarm, MF Moonfire. Max ranks only.
Core.SPELLS = { MK = 24858, W = 9912, SF = 25298, IS = 24977, MF = 9835 }
-- By name, so that a cast of any rank is tracked.
Core.KEY_BY_NAME = {
    ["Moonkin Form"] = "MK", Wrath = "W", Starfire = "SF", ["Insect Swarm"] = "IS", Moonfire = "MF",
}
Core.ECLIPSE = 408255
Core.NATURES_SPLENDOR = 1223083

local GCD = 1.5
local WRATH_CAST = 1.5         -- with 5/5 Starlight Wrath
local STARFIRE_CAST = 3.0      -- with 5/5 Starlight Wrath
local ECLIPSE_REDUCTION = 0.5
local ECLIPSE_DURATION = 15
local ECLIPSE_PER_WRATH = 2
local ECLIPSE_MAX = 4
-- Starfire start-to-end: 3.0 / 2.7 without Eclipse, 2.5 / 2.25 with it (second value: Nature's Grace).
local ECLIPSE_CAST_LIMIT = 2.6
-- Longer than 3.0 means Starlight Wrath is missing, and the limit above says nothing.
local STARFIRE_CAST_SANE = 3.1

local SCHOOL = { W = 8, IS = 8, MF = 64 }
-- How long after the cast a resist can still belong to it (Wrath travels).
local MISS_WINDOW = { W = 1.6, IS = 0.3, MF = 0.3 }
local MISS_EVENTS = { RESIST = true, MISS = true, IMMUNE = true, EVADE = true, REFLECT = true }

function Core.NewState()
    return {
        eclipse = 0, eclipseExp = 0,
        dots = {},           -- expiry per spell on the current target: { IS = t, MF = t }
        gcdEnd = 0,
        cast = nil,          -- { key, startT, endT }
        pending = {},        -- casts that may still be resisted
        dotDuration = { IS = 12, MF = 12 },
        moonkin = true, inCombat = false,
        grouped = false,     -- others may be casting at the same target
    }
end

function Core.SetSplendor(s, known)
    s.dotDuration.IS = known and 14 or 12
    s.dotDuration.MF = known and 15 or 12
end

function Core.Eclipse(s, now)
    if s.eclipse > 0 and s.eclipseExp > now then return s.eclipse, s.eclipseExp - now end
    return 0, 0
end

function Core.DotRemaining(s, key, now)
    return math.max(0, (s.dots[key] or 0) - now)
end

local function GrantEclipse(s, now)
    local before = Core.Eclipse(s, now)
    s.eclipse = math.min(ECLIPSE_MAX, before + ECLIPSE_PER_WRATH)
    s.eclipseExp = now + ECLIPSE_DURATION
    return s.eclipse - before
end

local function SpendEclipse(s, now)
    s.eclipse = math.max(0, (Core.Eclipse(s, now)) - 1)
end

---------------------------------------------------------------- tracking

-- The player started a cast. duration is the real cast time, or nil when unknown.
function Core.OnCastStart(s, key, now, duration)
    s.gcdEnd = now + GCD
    s.cast = { key = key, startT = now, endT = now + (duration or GCD) }
    if key == "SF" and duration and duration <= STARFIRE_CAST_SANE then
        -- The cast time shows whether Eclipse was really up.
        local n = Core.Eclipse(s, now)
        if duration <= ECLIPSE_CAST_LIMIT and n == 0 then
            s.eclipse, s.eclipseExp = 1, s.cast.endT + 0.5
        elseif duration > ECLIPSE_CAST_LIMIT and n > 0 then
            s.eclipse = 0
        end
    end
end

-- How far the running cast is, 0 to 1, or nil without one.
function Core.CastProgress(s, now)
    local cast = s.cast
    -- The end is grace for lag; after that the stop event got lost.
    if not cast or now > cast.endT + 1 then return nil end
    return math.min(1, math.max(0, (now - cast.startT) / (cast.endT - cast.startT)))
end

-- Resists of the old target are no longer reported.
function Core.OnTargetChanged(s, dots)
    s.dots = dots
    s.pending = {}
end

function Core.OnCastStop(s)
    s.cast = nil
end

-- dots: the table of the target it was cast at, which may not be the current one.
function Core.OnCastSuccess(s, key, now, dots)
    s.cast = nil
    if key ~= "W" and key ~= "SF" then s.gcdEnd = now + GCD end -- instant
    dots = dots or s.dots
    if key == "W" then
        table.insert(s.pending, { key = key, t = now, granted = GrantEclipse(s, now) })
    elseif key == "SF" then
        SpendEclipse(s, now)
    elseif key == "IS" or key == "MF" then
        table.insert(s.pending, { key = key, t = now, dots = dots, before = dots[key] })
        dots[key] = now + s.dotDuration[key]
    elseif key == "MK" then
        s.moonkin = true
    end
end

-- UNIT_COMBAT on the target. It does not say who cast the spell, so school and
-- timing decide whether it was ours. Returns the key of the spell taken back.
function Core.OnTargetCombat(s, event, school, now)
    for i = #s.pending, 1, -1 do
        if now - s.pending[i].t > MISS_WINDOW[s.pending[i].key] then table.remove(s.pending, i) end
    end
    if not MISS_EVENTS[event] then return nil end
    local hit
    for i, p in ipairs(s.pending) do
        -- An instant lands at once, so it goes before a Wrath in flight.
        -- In a group a Nature resist within the long Wrath window is mostly someone
        -- else's, so there only the Starfire cast time corrects Eclipse.
        local ours = SCHOOL[p.key] == school and not (s.grouped and p.key == "W")
        if ours and (not hit or s.pending[hit].key == "W" and p.key ~= "W") then hit = i end
    end
    if not hit then return nil end
    local p = table.remove(s.pending, hit)
    if p.key == "W" then
        s.eclipse = math.max(0, (Core.Eclipse(s, now)) - p.granted)
    else
        p.dots[p.key] = p.before
    end
    return p.key
end

-- Real values, whenever the game lets addons read them.
function Core.SetEclipse(s, stacks, expiration)
    s.eclipse, s.eclipseExp = stacks, expiration
end

---------------------------------------------------------------- decision

-- The moment the next spell can start, with the running cast counted as done.
local function Project(s, now, noDots)
    local sim = {
        t = math.max(now, s.gcdEnd), eclipse = s.eclipse, eclipseExp = s.eclipseExp,
        dots = { IS = s.dots.IS, MF = s.dots.MF }, dotDuration = s.dotDuration,
        moonkin = s.moonkin, inCombat = s.inCombat, noDots = noDots,
    }
    local cast = s.cast
    if cast then
        sim.t = math.max(sim.t, cast.endT)
        if cast.key == "W" then
            GrantEclipse(sim, cast.endT)
        elseif cast.key == "SF" then
            SpendEclipse(sim, cast.endT)
        end
    end
    return sim
end

local function StarfireCast(sim)
    return STARFIRE_CAST - (Core.Eclipse(sim, sim.t) > 0 and ECLIPSE_REDUCTION or 0)
end

local function Pick(sim)
    if not sim.moonkin then return "MK" end
    local n = Core.Eclipse(sim, sim.t)
    -- Opener: two Wraths before the pull
    if not sim.inCombat and n <= 2 then return "W" end
    if sim.noDots then return n >= 1 and "SF" or "W" end
    local swarm = Core.DotRemaining(sim, "IS", sim.t)
    local moonfire = Core.DotRemaining(sim, "MF", sim.t)
    if swarm <= 0 then return "IS" end
    if moonfire <= 0 then return "MF" end
    -- A DoT runs out during the next Starfire: use the short cast first
    if n <= 2 and math.min(swarm, moonfire) < StarfireCast(sim) then return "W" end
    if n >= 1 then return "SF" end
    return "W"
end

local function Advance(sim, key)
    local start = sim.t
    if key == "W" then
        sim.t = start + WRATH_CAST
        GrantEclipse(sim, sim.t)
    elseif key == "SF" then
        sim.t = start + StarfireCast(sim)
        SpendEclipse(sim, sim.t)
    else
        sim.t = start + GCD
        if key == "MK" then sim.moonkin = true else sim.dots[key] = start + sim.dotDuration[key] end
    end
end

-- The next spell and the one after it. noDots: the target dies too soon for new DoTs.
function Core.Recommend(s, now, noDots)
    local sim = Project(s, now, noDots)
    local first = Pick(sim)
    Advance(sim, first)
    return first, Pick(sim)
end

-- What the big and the small icon show: the running cast and the spell to press
-- after it, or without a cast the next two spells.
function Core.Display(s, now, noDots)
    local first, second = Core.Recommend(s, now, noDots)
    if Core.CastProgress(s, now) then return s.cast.key, first end
    return first, second
end

---------------------------------------------------------------- dying targets

-- Health is hidden, so nothing here knows it. This only says below which share of
-- health a new DoT no longer runs its full length; the game does the comparison.
local BOSS_LIMIT = 0.07
local DEFAULT_LIFE = { elite = 45, normal = 20 } -- seconds, until kills are known
local KILLS_KEPT = 5

function Core.LearnKill(kills, key, seconds)
    local list = kills[key] or {}
    kills[key] = list
    table.insert(list, seconds)
    if #list > KILLS_KEPT then table.remove(list, 1) end
end

-- target: { kind = "boss" | "elite" | "normal" | "player", key }. Returns the limit
-- from 0 (always DoTs) to 1 (never) and the expected life in seconds.
function Core.DotLimit(s, target, kills)
    if target.kind == "player" then return 0 end
    if target.kind == "boss" then return BOSS_LIMIT end
    local list, life = kills[target.key], DEFAULT_LIFE[target.kind]
    if list and #list > 0 then
        life = 0
        for _, seconds in ipairs(list) do life = life + seconds / #list end
    end
    return math.min(1, math.max(s.dotDuration.IS, s.dotDuration.MF) / life), life
end
