-- The options window and the minimap button that opens it. Both only call ns.Settings
-- (Main.lua), so the slash commands do exactly the same.
local _, ns = ...

local Options = {}
ns.Options = Options

local window, showCheck, alwaysRadio, combatRadio, scaleSlider, scaleText, lockButton, demoButton

local function Label(parent, text, font, ...)
    local label = parent:CreateFontString(nil, "OVERLAY", font)
    label:SetPoint(...)
    label:SetText(text)
    return label
end

local function Toggle(template, text, x, y, onClick)
    local button = CreateFrame("CheckButton", nil, window, template)
    button:SetPoint("LEFT", window, "TOPLEFT", x, y)
    button:SetScript("OnClick", onClick)
    Label(button, text, "GameFontHighlight", "LEFT", button, "RIGHT", 4, 0)
    return button
end

local function Button(x, y, onClick)
    local button = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    button:SetSize(110, 24)
    button:SetPoint("TOPLEFT", x, y)
    button:SetScript("OnClick", onClick)
    return button
end

local function CreateWindow()
    local settings = ns.Settings
    window = CreateFrame("Frame", "BalanceDPSOptions", UIParent, "BasicFrameTemplateWithInset")
    window:SetSize(270, 262)
    window:SetPoint("CENTER")
    window:SetFrameStrata("DIALOG")
    window:SetClampedToScreen(true)
    window:SetMovable(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    window:Hide()
    table.insert(UISpecialFrames, "BalanceDPSOptions") -- Escape closes it
    Label(window, "Balance DPS", "GameFontNormal", "TOP", 0, -5)

    showCheck = Toggle("UICheckButtonTemplate", "Show DPS helper", 16, -48, function(self)
        settings.SetHidden(not self:GetChecked())
    end)
    alwaysRadio = Toggle("UIRadioButtonTemplate", "Show always", 24, -78, function() settings.SetCombatOnly(false) end)
    combatRadio = Toggle("UIRadioButtonTemplate", "Only in fight", 24, -100, function() settings.SetCombatOnly(true) end)

    scaleText = Label(window, "", "GameFontHighlight", "TOPLEFT", 20, -126)
    scaleSlider = CreateFrame("Slider", nil, window, "UISliderTemplate")
    scaleSlider:SetSize(226, 17)
    scaleSlider:SetPoint("TOPLEFT", 20, -146)
    scaleSlider:SetMinMaxValues(settings.MIN_SCALE, settings.MAX_SCALE)
    scaleSlider:SetValueStep(0.1)
    scaleSlider:SetObeyStepOnDrag(true)
    scaleSlider:SetScript("OnValueChanged", function(_, value, userInput)
        if userInput then settings.SetScale(value) end
    end)

    lockButton = Button(20, -180, function() settings.SetUnlocked(not settings.Get().unlocked) end)
    demoButton = Button(136, -180, settings.ToggleDemo)
    Button(20, -212, settings.ResetPosition):SetText("Reset position")
end

-- Brings the window in line with the settings, also after a slash command.
function Options.Refresh()
    if not window then return end
    local db = ns.Settings.Get()
    showCheck:SetChecked(not db.hidden)
    alwaysRadio:SetChecked(not db.combatOnly)
    combatRadio:SetChecked(db.combatOnly or false)
    scaleText:SetText(string.format("Scale: %.1f", db.scale or 1))
    scaleSlider:SetValue(db.scale or 1)
    lockButton:SetText(db.unlocked and "Lock" or "Unlock")
    demoButton:SetText(ns.Settings.DemoRunning() and "Stop demo" or "Run demo")
end

function Options.Toggle()
    if not window then CreateWindow() end
    Options.Refresh()
    window:SetShown(not window:IsShown())
end

---------------------------------------------------------------- minimap button

function Options.CreateMinimapButton(db)
    local button = CreateFrame("Button", "BalanceDPSMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetSize(24, 24)
    background:SetPoint("CENTER")
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\Icons\\Spell_Nature_ForceOfNature")
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER")
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(50, 50)
    border:SetPoint("TOPLEFT")

    local function Place()
        local angle = math.rad(db.minimapAngle or 200)
        local radius = Minimap:GetWidth() / 2 + 5
        button:ClearAllPoints()
        button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
    end
    local function FollowCursor()
        local x, y = GetCursorPosition()
        local centerX, centerY = Minimap:GetCenter()
        local scale = Minimap:GetEffectiveScale()
        db.minimapAngle = math.deg(math.atan2(y / scale - centerY, x / scale - centerX))
        Place()
    end
    button:SetScript("OnDragStart", function() button:SetScript("OnUpdate", FollowCursor) end)
    button:SetScript("OnDragStop", function() button:SetScript("OnUpdate", nil) end)
    button:SetScript("OnClick", Options.Toggle)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Balance DPS")
        GameTooltip:AddLine("Click: options. Drag: move this button.", 1, 1, 1)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Place()
end
