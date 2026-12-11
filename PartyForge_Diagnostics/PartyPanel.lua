local _, ns = ...

local PartyPanel = {
    NAME = "PartyForgeDiagnosticsPartyPanel",
    ROWS = {
        { "invite", "invite:timer", "leave" },
        { "readycheck", "readycheck:timer" },
        { "ready", "notready" },
        { "tank", "healer", "damager" },
        { "accept", "accept:timer", "decline" },
    },
}
ns.PartyPanel = PartyPanel

local WIDTH, BUTTON_WIDTH, BUTTON_HEIGHT, SPACING = 480, 148, 22, 6

local function parseButton(spec)
    local key, variant = spec:match("^([^:]+):?(.*)$")
    return ns.PartyActions.find(key), variant == "" and "click" or variant
end

local function buttonLabel(action, variant)
    if variant == "timer" then
        return action.label .. " in 1s"
    end
    return action.label
end

-- deps: createFrame(kind, name, parent, template), parent, specialFrames,
-- perform(action, variant, target), report(message)
function PartyPanel.create(deps)
    local frame = deps.createFrame("Frame", PartyPanel.NAME, deps.parent, "BasicFrameTemplateWithInset")
    frame:SetSize(WIDTH, 290)
    frame:SetPoint("CENTER")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame.TitleText:SetText("PartyForge Diagnostics: party")
    frame:Hide()
    deps.specialFrames[#deps.specialFrames + 1] = PartyPanel.NAME

    local targetLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    targetLabel:SetPoint("TOPLEFT", 16, -34)
    targetLabel:SetText("Target:")

    local target = deps.createFrame("EditBox", nil, frame, "InputBoxTemplate")
    target:SetSize(200, 20)
    target:SetPoint("LEFT", targetLabel, "RIGHT", 12, 0)
    target:SetAutoFocus(false)
    target:SetScript("OnEscapePressed", target.ClearFocus)
    target:SetScript("OnEnterPressed", target.ClearFocus)

    local buttons = {}
    for rowIndex, row in ipairs(PartyPanel.ROWS) do
        for columnIndex, spec in ipairs(row) do
            local action, variant = parseButton(spec)
            local button = deps.createFrame("Button", nil, frame, "UIPanelButtonTemplate")
            button:SetSize(BUTTON_WIDTH, BUTTON_HEIGHT)
            button:SetPoint(
                "TOPLEFT",
                16 + (columnIndex - 1) * (BUTTON_WIDTH + SPACING),
                -62 - (rowIndex - 1) * (BUTTON_HEIGHT + SPACING)
            )
            button:SetText(buttonLabel(action, variant))
            button:SetScript("OnClick", function()
                local name = target:GetText()
                if action.needsTarget and (name == nil or name == "") then
                    deps.report("enter a target name first")
                    return
                end
                deps.perform(action, variant, name)
            end)
            buttons[spec] = button
        end
    end

    local inviteLine = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    inviteLine:SetPoint("BOTTOMLEFT", 16, 36)
    inviteLine:SetJustifyH("LEFT")

    local lastLine = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lastLine:SetPoint("BOTTOMLEFT", 16, 16)
    lastLine:SetJustifyH("LEFT")

    local panel = { frame = frame, target = target, buttons = buttons }

    function panel.toggle()
        frame:SetShown(not frame:IsShown())
    end

    function panel.hide()
        frame:Hide()
    end

    function panel.setInvite(text)
        inviteLine:SetText(text or "")
    end

    function panel.setLast(text)
        lastLine:SetText(text or "")
    end

    return panel
end
