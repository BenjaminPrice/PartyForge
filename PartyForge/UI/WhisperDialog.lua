local _, ns = ...

-- The dialog, opened from settings, where the player rewords PartyForge's whispers. Each message has
-- an edit box, a preview with the player's own details, and Reset; Save keeps both, Cancel neither.
local Dialog = {
    NAME = "PartyForgeWhisperDialog",
    WIDTH = 540,
    HEIGHT = 380,
    PAD = 18,
    TOP = 36,
    SECTION = 104,
    RESET_WIDTH = 70,
    FOOT_BUTTON_WIDTH = 90,
    EXAMPLE = { activity = "Blackrock Depths", leader = "Bo" },
}
ns.WhisperDialog = Dialog

local Template = ns.WhisperTemplate

local Methods = {}
Methods.__index = Methods

-- deps: preferences() -> Preferences; player() -> { name, level, className, spec, roles (role bits) };
-- skin (Skin)
function Dialog.new(deps)
    return setmetatable({ deps = deps, boxes = {}, previews = {} }, Methods)
end

-- Example values for a message's preview: the player's details and a sample group.
function Dialog.previewValues(kind, player)
    local values = {
        activity = Dialog.EXAMPLE.activity,
        level = player.level,
        spec = player.spec,
        class = player.className,
        me = player.name and ns.Player.short(player.name),
    }
    if kind == "ask" then
        values.leader = Dialog.EXAMPLE.leader
        values.roles = ns.JoinAsks.rolesText(player.roles or 0)
    end
    return values
end

function Dialog.helpText()
    local parts = {}
    for _, token in ipairs(Template.TOKENS) do
        parts[#parts + 1] = string.format("{%s} %s", token, Template.TOKEN_HELP[token])
    end
    return table.concat(parts, ", ")
        .. ".\nText in [brackets] is left out when a token inside it has no value, such as a spec "
        .. "before any talent points."
end

local function newText(parent, font, width)
    local text = parent:CreateFontString(nil, "OVERLAY", font)
    text:SetWidth(width)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(true)
    return text
end

function Methods:button(parent, label, width, onClick, kind)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 22)
    button:SetText(label)
    button:SetScript("OnClick", onClick)
    self.deps.skin:apply(kind or "button", button)
    return button
end

function Methods:buildSection(index, kind)
    local frame = self.frame
    local inner = Dialog.WIDTH - 2 * Dialog.PAD
    local top = -(Dialog.TOP + (index - 1) * Dialog.SECTION)

    local label = newText(frame, "GameFontNormal", inner)
    label:SetPoint("TOPLEFT", frame, "TOPLEFT", Dialog.PAD, top)
    label:SetText(Template.NAMES[kind])

    local box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    box:SetSize(inner - Dialog.RESET_WIDTH - 12, 20)
    box:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 6, -6)
    box:SetAutoFocus(false)
    box:SetMaxLetters(Template.MAX_LETTERS)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:HookScript("OnTextChanged", function()
        self:refreshPreview(kind)
    end)
    self.deps.skin:apply("editBox", box)
    self.boxes[kind] = box

    local reset = self:button(frame, "Reset", Dialog.RESET_WIDTH, function()
        box:SetText(Template.DEFAULTS[kind])
    end)
    reset:SetPoint("LEFT", box, "RIGHT", 8, 0)

    local preview = newText(frame, "GameFontHighlightSmall", inner)
    preview:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -6, -8)
    self.previews[kind] = preview
end

function Methods:build()
    local frame = CreateFrame("Frame", Dialog.NAME, UIParent, "ButtonFrameTemplate")
    self.frame = frame
    frame:Hide()
    ButtonFrameTemplate_HidePortrait(frame)
    frame:SetTitle("Whisper messages")
    frame:SetSize(Dialog.WIDTH, Dialog.HEIGHT)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    table.insert(UISpecialFrames, Dialog.NAME)
    self.deps.skin:apply("window", frame)
    self.deps.skin:apply("closeButton", frame.CloseButton)
    self.deps.skin:apply("inset", frame.Inset)

    for index, kind in ipairs(Template.KINDS) do
        self:buildSection(index, kind)
    end

    local help = newText(frame, "GameFontDisableSmall", Dialog.WIDTH - 2 * Dialog.PAD)
    help:SetPoint("TOPLEFT", frame, "TOPLEFT", Dialog.PAD, -(Dialog.TOP + #Template.KINDS * Dialog.SECTION))
    help:SetText(Dialog.helpText())

    local save = self:button(frame, "Save", Dialog.FOOT_BUTTON_WIDTH, function()
        self:save()
    end, "primaryButton")
    save:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 4)
    local cancel = self:button(frame, "Cancel", Dialog.FOOT_BUTTON_WIDTH, function()
        frame:Hide()
    end)
    cancel:SetPoint("RIGHT", save, "LEFT", -6, 0)
end

function Methods:refreshPreview(kind)
    local values = Dialog.previewValues(kind, self.deps.player())
    local text = Template.render(self.boxes[kind]:GetText() or "", values)
    self.previews[kind]:SetText("Preview: " .. text)
end

function Methods:open()
    if not self.frame then
        self:build()
    end
    local preferences = self.deps.preferences()
    for _, kind in ipairs(Template.KINDS) do
        self.boxes[kind]:SetText(preferences:whisperTemplate(kind))
        self:refreshPreview(kind)
    end
    self.frame:Show()
end

function Methods:save()
    local preferences = self.deps.preferences()
    for _, kind in ipairs(Template.KINDS) do
        preferences:setWhisperTemplate(kind, self.boxes[kind]:GetText() or "")
    end
    self.frame:Hide()
end

function Methods:isShown()
    return self.frame ~= nil and self.frame:IsShown()
end
