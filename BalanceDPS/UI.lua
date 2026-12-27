-- The display: the next spell big in the middle, Moonfire above Insect Swarm on the
-- left, the spell after it above Eclipse on the right. During a cast the big icon
-- is that cast, and the small one the spell to press next.
local _, ns = ...
local Core = ns.Core

local UI = {}
ns.UI = UI

local BIG, SMALL, GAP = 64, 30, 4
local BIG_KEY, SMALL_KEY = 32, 16 -- font size of the hotkeys
local SWEEP_ALPHA, SWEEP_EDGE = 0.7, 16 -- the dark cast sweep and its soft front
local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"

local root, dotLayer, noDotLayer, eclipseIcon, swarmIcon, moonfireIcon
local showCurve, hideCurve, curveLimit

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

-- Long keys like SHIFT-E get a smaller font, so that they stay inside the icon.
local function SetHotkey(icon, key, size, fontSize)
    key = key or ""
    if icon.hotkeyText == key then return end
    icon.hotkeyText = key
    icon.hotkey:SetFont(FONT, fontSize, "OUTLINE")
    icon.hotkey:SetText(key)
    local width = icon.hotkey:GetStringWidth()
    if width > size - 2 then
        icon.hotkey:SetFont(FONT, math.max(8, math.floor(fontSize * (size - 2) / width)), "OUTLINE")
    end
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

-- The big and the small spell icon.
local function CreateLayer()
    local layer = CreateFrame("Frame", nil, root)
    layer:SetAllPoints()
    local big = CreateIcon(layer, BIG)
    big:SetPoint("CENTER")
    big.hotkey = CreateText(big, BIG_KEY, "BOTTOMRIGHT", -1, 1)
    big.label = CreateText(big, 11, "TOPLEFT", 2, -2)
    big.sweep = big:CreateTexture(nil, "ARTWORK", nil, 1)
    big.sweep:SetColorTexture(0, 0, 0, SWEEP_ALPHA)
    big.sweep:SetPoint("TOPLEFT")
    big.sweep:SetPoint("BOTTOMLEFT")
    big.edge = big:CreateTexture(nil, "ARTWORK", nil, 1)
    big.edge:SetColorTexture(1, 1, 1, 1)
    big.edge:SetGradient("HORIZONTAL", CreateColor(0, 0, 0, SWEEP_ALPHA), CreateColor(0, 0, 0, 0))
    local small = CreateIcon(layer, SMALL)
    small:SetPoint("TOPRIGHT")
    small.hotkey = CreateText(small, SMALL_KEY, "BOTTOMRIGHT", 0, 1)
    layer.big, layer.small = big, small
    return layer
end

function UI.Create(db)
    root = CreateFrame("Frame", "BalanceDPSFrame", UIParent)
    root:SetSize(SMALL + GAP + BIG + GAP + SMALL, BIG)
    root:SetClampedToScreen(true)
    root:SetMovable(true)
    root:RegisterForDrag("LeftButton")
    root:SetScript("OnDragStart", root.StartMoving)
    root:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relative, x, y = self:GetPoint()
        db.position = { point, relative, x, y }
    end)

    -- Two layers in the same place: with new DoTs and without them. The game shows
    -- one of them, depending on the target's health, which it keeps to itself.
    dotLayer, noDotLayer = CreateLayer(), CreateLayer()

    -- Two small icons on each side, as high as the big one.
    local function SideIcon(side, row)
        local icon = CreateIcon(root, SMALL)
        icon:SetPoint("TOP" .. side, 0, -row * (SMALL + GAP))
        return icon
    end
    moonfireIcon = SideIcon("LEFT", 0)
    swarmIcon = SideIcon("LEFT", 1)
    eclipseIcon = SideIcon("RIGHT", 1)

    SetSpell(moonfireIcon, "MF")
    moonfireIcon.timer = CreateText(moonfireIcon, 13, "CENTER", 0, 0)
    SetSpell(swarmIcon, "IS")
    swarmIcon.timer = CreateText(swarmIcon, 13, "CENTER", 0, 0)
    eclipseIcon.texture:SetTexture(C_Spell.GetSpellTexture(Core.ECLIPSE))
    eclipseIcon.timer = CreateText(eclipseIcon, 13, "TOPLEFT", 1, -1)
    eclipseIcon.stacks = CreateText(eclipseIcon, 12, "BOTTOMRIGHT", 1, 0)
    eclipseIcon.stacks:SetTextColor(1, 0.82, 0)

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
    for _, layer in ipairs({ dotLayer, noDotLayer }) do
        local big = layer.big
        big.sweep:SetShown(solid > 0)
        big.edge:SetShown(edge > 0)
        if solid > 0 then big.sweep:SetWidth(solid) end
        if edge > 0 then
            big.edge:SetSize(edge, BIG)
            big.edge:SetPoint("TOPLEFT", solid, 0)
        end
    end
end

local function StepCurve(below, above, limit)
    local curve = C_CurveUtil.CreateCurve()
    curve:SetType(Enum.LuaCurveType.Step)
    curve:AddPoint(0, below)
    curve:AddPoint(limit, above)
    return curve
end

-- Shows the layer with DoTs above this share of the target's health, the other below.
-- The alpha values are secret: they go from the game to the frame unread.
function UI.SetDotLimit(limit)
    if limit > 0 and limit < 1 then
        if limit ~= curveLimit then
            curveLimit = limit
            showCurve, hideCurve = StepCurve(0, 1, limit), StepCurve(1, 0, limit)
        end
        dotLayer:SetAlpha(UnitHealthPercent("target", true, showCurve))
        noDotLayer:SetAlpha(UnitHealthPercent("target", true, hideCurve))
    else
        dotLayer:SetAlpha(limit > 0 and 0 or 1)
        noDotLayer:SetAlpha(limit > 0 and 1 or 0)
    end
end

local function UpdateLayer(layer, noDots, state, now, hotkey, outOfRange, label)
    local first, second = Core.Display(state, now, noDots)
    SetSpell(layer.big, first)
    SetSpell(layer.small, second)
    SetHotkey(layer.big, hotkey(first), BIG, BIG_KEY)
    SetHotkey(layer.small, hotkey(second), SMALL, SMALL_KEY)
    layer.big.label:SetText(label or "")
    if outOfRange then
        layer.big.texture:SetVertexColor(1, 0.35, 0.35)
    else
        layer.big.texture:SetVertexColor(1, 1, 1)
    end
end

-- outOfRange tints the icon red; label is "DEMO", "DRAG ME" or empty.
function UI.Update(state, now, hotkey, outOfRange, label)
    UpdateLayer(dotLayer, false, state, now, hotkey, outOfRange, label)
    UpdateLayer(noDotLayer, true, state, now, hotkey, outOfRange, label)

    local stacks, remaining = Core.Eclipse(state, now)
    SetTimer(eclipseIcon, remaining)
    eclipseIcon.stacks:SetText(stacks > 0 and tostring(stacks) or "")
    SetTimer(swarmIcon, Core.DotRemaining(state, "IS", now))
    SetTimer(moonfireIcon, Core.DotRemaining(state, "MF", now))
end
