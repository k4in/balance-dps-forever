-- The display: big icon (next spell), small icon (the one after), and a row with
-- Eclipse stacks, Insect Swarm and Moonfire timers.
local _, ns = ...
local Core = ns.Core

local UI = {}
ns.UI = UI

local BIG, SMALL, ROW, GAP = 64, 36, 30, 4
local SWEEP_ALPHA, SWEEP_EDGE = 0.7, 16 -- the dark cast sweep and its soft front
local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"

local root, nextIcon, afterIcon, eclipseIcon, swarmIcon, moonfireIcon

local function CreateIcon(parent, size)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(size, size)
    local border = f:CreateTexture(nil, "BACKGROUND")
    border:SetPoint("TOPLEFT", -1, 1)
    border:SetPoint("BOTTOMRIGHT", 1, -1)
    border:SetColorTexture(0, 0, 0, 0.9)
    f.texture = f:CreateTexture(nil, "ARTWORK")
    f.texture:SetAllPoints()
    f.texture:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    return f
end

local function CreateText(icon, size, point, x, y)
    local text = icon:CreateFontString(nil, "OVERLAY")
    text:SetFont(FONT, size, "OUTLINE")
    text:SetPoint(point, icon, point, x, y)
    return text
end

local function SetSpell(icon, key)
    if icon.key == key then return end
    icon.key = key
    icon.texture:SetTexture(C_Spell.GetSpellTexture(Core.SPELLS[key]))
end

local function SetTimer(icon, remaining)
    if remaining > 0 then
        icon.timer:SetText(remaining < 3 and string.format("%.1f", remaining) or string.format("%d", remaining))
        if remaining < 3 then icon.timer:SetTextColor(1, 0.3, 0.3) else icon.timer:SetTextColor(1, 1, 1) end
    else
        icon.timer:SetText("")
    end
    icon.texture:SetDesaturated(remaining <= 0)
    icon:SetAlpha(remaining > 0 and 1 or 0.5)
end

function UI.Create(db)
    root = CreateFrame("Frame", "BalanceDPSFrame", UIParent)
    root:SetSize(BIG + GAP + SMALL, BIG + GAP + ROW)
    root:SetClampedToScreen(true)
    root:SetMovable(true)
    root:RegisterForDrag("LeftButton")
    root:SetScript("OnDragStart", root.StartMoving)
    root:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relative, x, y = self:GetPoint()
        db.position = { point, relative, x, y }
    end)

    nextIcon = CreateIcon(root, BIG)
    nextIcon:SetPoint("TOPLEFT")
    nextIcon.hotkey = CreateText(nextIcon, 16, "BOTTOMRIGHT", -2, 2)
    nextIcon.label = CreateText(nextIcon, 11, "TOPLEFT", 2, -2)

    nextIcon.sweep = nextIcon:CreateTexture(nil, "ARTWORK", nil, 1)
    nextIcon.sweep:SetColorTexture(0, 0, 0, SWEEP_ALPHA)
    nextIcon.sweep:SetPoint("TOPLEFT")
    nextIcon.sweep:SetPoint("BOTTOMLEFT")
    nextIcon.edge = nextIcon:CreateTexture(nil, "ARTWORK", nil, 1)
    nextIcon.edge:SetColorTexture(1, 1, 1, 1)
    nextIcon.edge:SetGradient("HORIZONTAL", CreateColor(0, 0, 0, SWEEP_ALPHA), CreateColor(0, 0, 0, 0))

    afterIcon = CreateIcon(root, SMALL)
    afterIcon:SetPoint("TOPLEFT", nextIcon, "TOPRIGHT", GAP, 0)
    afterIcon:SetAlpha(0.8)

    local function RowIcon(index)
        local icon = CreateIcon(root, ROW)
        icon:SetPoint("TOPLEFT", nextIcon, "BOTTOMLEFT", (index - 1) * (ROW + GAP), -GAP)
        icon.timer = CreateText(icon, 13, "CENTER", 0, 0)
        return icon
    end
    eclipseIcon = RowIcon(1)
    eclipseIcon.texture:SetTexture(C_Spell.GetSpellTexture(Core.ECLIPSE))
    eclipseIcon.stacks = CreateText(eclipseIcon, 12, "BOTTOMRIGHT", 1, 0)
    eclipseIcon.stacks:SetTextColor(1, 0.82, 0)
    eclipseIcon.timer:ClearAllPoints()
    eclipseIcon.timer:SetPoint("TOPLEFT", 1, -1)
    swarmIcon = RowIcon(2)
    SetSpell(swarmIcon, "IS")
    moonfireIcon = RowIcon(3)
    SetSpell(moonfireIcon, "MF")

    UI.ApplyPosition(db)
    UI.SetLocked(not db.unlocked)
    root:Hide()
end

function UI.ApplyPosition(db)
    local p = db.position or { "CENTER", "CENTER", 0, -160 }
    root:ClearAllPoints()
    root:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    root:SetScale(db.scale or 1)
end

function UI.SetLocked(locked)
    root:EnableMouse(not locked)
end

function UI.SetShown(shown)
    root:SetShown(shown)
end

-- Darkens the big icon from left to right while a spell is cast; all dark means done.
-- progress is 0 to 1, or nil without a cast.
function UI.SetCast(progress)
    local front = (progress or 0) * (BIG + SWEEP_EDGE)
    local solid = math.min(BIG, math.max(0, front - SWEEP_EDGE))
    local edge = math.min(BIG, front) - solid
    nextIcon.sweep:SetShown(solid > 0)
    nextIcon.edge:SetShown(edge > 0)
    if solid > 0 then nextIcon.sweep:SetWidth(solid) end
    if edge > 0 then
        nextIcon.edge:SetSize(edge, BIG)
        nextIcon.edge:SetPoint("TOPLEFT", solid, 0)
    end
end

-- outOfRange tints the icon red; label is "DEMO", "DRAG ME" or empty.
function UI.Update(state, now, hotkey, outOfRange, label)
    local first, second = Core.Recommend(state, now)
    SetSpell(nextIcon, first)
    SetSpell(afterIcon, second)
    nextIcon.hotkey:SetText(hotkey(first) or "")
    nextIcon.label:SetText(label or "")
    if outOfRange then
        nextIcon.texture:SetVertexColor(1, 0.35, 0.35)
    else
        nextIcon.texture:SetVertexColor(1, 1, 1)
    end

    local stacks, remaining = Core.Eclipse(state, now)
    SetTimer(eclipseIcon, remaining)
    eclipseIcon.stacks:SetText(stacks > 0 and tostring(stacks) or "")
    SetTimer(swarmIcon, Core.DotRemaining(state, "IS", now))
    SetTimer(moonfireIcon, Core.DotRemaining(state, "MF", now))
    return first, second
end
