local _, ns = ...

-- The browser's Settings tab. Appearance, sources and privacy on the left; role names and the whisper
-- messages, each with a preview in the player's own details, on the right. Every change is saved at once through
-- Preferences; Restore defaults puts everything back.
local Panel = {
    LEFT_WIDTH = 380,
    COLUMN_GAP = 28,
    INSET = 12,
    HEADER_STEP = 30,
    ROW_STEP = 32,
    CHECK_STEP = 26,
    LABEL_WIDTH = 110,
    LOOK_WIDTH = 200,
    SLIDER_WIDTH = 220,
    RESET_WIDTH = 70,
    SUB_INDENT = 22,
    SCALE_PERCENT_MIN = 70,
    SCALE_PERCENT_MAX = 130,
    SCALE_PERCENT_STEP = 5,
    WHISPER_STEP = 92,
    ROLE_NAME_WIDTH = 150,
    CUSTOM_WIDTH = 130,
    CUSTOM = "Custom...",
    ROLE_TITLES = { tank = "Tank role", healer = "Healer role", damage = "Damage role" },
    EXAMPLE = { activity = "Blackrock Depths", leader = "Bo" },
    SOURCE_LABELS = {
        native = "Group Finder results",
        opengroup = "OpenGroup network",
        chat = "Group posts in public chat",
        relay = "Groups from other shards",
    },
    SOURCE_TOOLTIPS = {
        native = "Off: the Search button is disabled and the game's Group Finder results are not listed.",
        opengroup = "Off: PartyForge stops taking part in the OpenGroup network. It sends nothing, "
            .. "passes nothing on and lists no OpenGroup groups.",
        chat = "Lists group posts from LookingForGroup and Trade chat.",
        relay = "Lists groups that OpenGroup users report from other shards. Needs the OpenGroup network.",
    },
    REMEMBER_TOOLTIP = "Keeps the names, shards and levels of OpenGroup users PartyForge has heard, for up to "
        .. "a week, so it can reach them again next time. Off: the saved list is removed and nothing is saved.",
    KNOWN_USERS = "Known OpenGroup users: %d",
}
ns.SettingsPanel = Panel

local Preferences = ns.Preferences
local Template = ns.WhisperTemplate

local Methods = {}
Methods.__index = Methods

-- window: the BrowserWindow it belongs to. deps (the window's): preferences() -> Preferences,
-- looks() -> look ids that can be chosen now, player(), knownPeerCount(), forgetPeers(),
-- confirm({ text, acceptText, cancelText, onAccept }), reload(), skin
function Panel.new(window)
    return setmetatable(
        { window = window, deps = window.deps, checks = {}, whispers = {}, roleNames = {}, customRoles = {} },
        Methods
    )
end

-- Example values for a whisper's preview: the player's details and a sample group.
function Panel.previewValues(kind, player)
    local values = {
        activity = Panel.EXAMPLE.activity,
        level = player.level,
        spec = player.spec,
        class = player.className,
        me = player.name and ns.Player.short(player.name),
    }
    if kind == "ask" then
        values.leader = Panel.EXAMPLE.leader
        values.roles = ns.JoinAsks.rolesText(player.roles or 0)
    end
    return values
end

function Panel.helpText()
    local parts = {}
    for _, token in ipairs(Template.TOKENS) do
        parts[#parts + 1] = string.format("{%s} %s", token, Template.TOKEN_HELP[token])
    end
    return table.concat(parts, ", ")
        .. ".\nText in [brackets] is left out when a token inside it has no value, such as a spec "
        .. "before any talent points."
end

local function percent(scale)
    return math.floor(scale * 100 + 0.5)
end

function Methods:preferences()
    return self.deps.preferences()
end

local function text(parent, font, value)
    local fontString = parent:CreateFontString(nil, "OVERLAY", font)
    fontString:SetJustifyH("LEFT")
    fontString:SetText(value or "")
    return fontString
end

-- A section heading at y in a column; returns the y below it.
local function header(column, title, y)
    text(column, "GameFontNormalLarge", title):SetPoint("TOPLEFT", column, "TOPLEFT", 0, y)
    return y - Panel.HEADER_STEP
end

local function rowLabel(column, title, y)
    local label = text(column, "GameFontHighlight", title)
    label:SetPoint("TOPLEFT", column, "TOPLEFT", 8, y - 4)
    return label
end

local function newCheck(column, label, tooltip, x, y, onClick)
    local check = CreateFrame("CheckButton", nil, column, "UICheckButtonTemplate")
    check:SetSize(24, 24)
    check:SetPoint("TOPLEFT", column, "TOPLEFT", x, y)
    check:SetMotionScriptsWhileDisabled(true)
    check:SetScript("OnClick", function(button)
        onClick(button:GetChecked() == true)
    end)
    check.label = text(column, "GameFontHighlight", label)
    check.label:SetPoint("LEFT", check, "RIGHT", 4, 0)
    ns.BrowserWindow.withTooltip(check, { label, tooltip })
    return check
end

function Methods:lookMenu(root)
    local preferences = self:preferences()
    local looks, listed = {}, {}
    for _, look in ipairs(self.deps.looks()) do
        looks[#looks + 1], listed[look] = look, true
    end
    if not listed[preferences:look()] then
        looks[#looks + 1] = preferences:look()
    end
    for _, look in ipairs(looks) do
        root:CreateRadio(Preferences.LOOK_NAMES[look], function(id)
            return self:preferences():look() == id
        end, function(id)
            if self:preferences():setLook(id) then
                self:offerReload()
            end
        end, look)
    end
end

function Methods:offerReload()
    local preferences = self:preferences()
    if preferences:look() == preferences:sessionLook() then
        return
    end
    self.deps.confirm({
        text = "Reload the interface to use the new PartyForge look?",
        acceptText = "Reload now",
        cancelText = "Later",
        onAccept = self.deps.reload,
    })
end

-- The scale changes once the slider is let go, so the window does not resize under the mouse.
function Methods:buildScale(column, y)
    rowLabel(column, "Window scale", y)
    local slider = CreateFrame("Frame", nil, column, "MinimalSliderWithSteppersTemplate")
    slider:SetWidth(Panel.SLIDER_WIDTH)
    slider:SetPoint("TOPLEFT", column, "TOPLEFT", Panel.LABEL_WIDTH, y + 8)
    local steps = (Panel.SCALE_PERCENT_MAX - Panel.SCALE_PERCENT_MIN) / Panel.SCALE_PERCENT_STEP
    slider:Init(percent(self:preferences():scale()), Panel.SCALE_PERCENT_MIN, Panel.SCALE_PERCENT_MAX, steps, {
        [MinimalSliderWithSteppersMixin.Label.Right] = function(value)
            return string.format("%d%%", value)
        end,
    })
    local Event = MinimalSliderWithSteppersMixin.Event
    slider:RegisterCallback(Event.OnValueChanged, function(_, value)
        self.pendingScale = value / 100
        if not slider.InteractionFlags:IsAnySet() then
            self:applyScale()
        end
    end, self)
    slider:RegisterCallback(Event.OnInteractEnd, function()
        self:applyScale()
    end, self)
    self.scaleSlider = slider
end

function Methods:applyScale()
    if self.pendingScale then
        self:preferences():setScale(self.pendingScale)
        self.pendingScale = nil
    end
end

function Methods:buildAppearance(column, y)
    y = header(column, "Appearance", y)
    rowLabel(column, "Look", y)
    self.lookDropdown = CreateFrame("DropdownButton", nil, column, "WowStyle1DropdownTemplate")
    self.lookDropdown:SetWidth(Panel.LOOK_WIDTH)
    self.lookDropdown:SetPoint("TOPLEFT", column, "TOPLEFT", Panel.LABEL_WIDTH, y)
    self.lookDropdown:SetupMenu(function(_, root)
        self:lookMenu(root)
    end)
    self.deps.skin:apply("dropdown", self.lookDropdown)
    y = y - Panel.ROW_STEP
    self:buildScale(column, y)
    y = y - Panel.ROW_STEP
    rowLabel(column, "Window", y)
    local reset = self.window:button(column, "Reset position", 130, function()
        self.window:resetPlacement()
    end)
    reset:SetPoint("TOPLEFT", column, "TOPLEFT", Panel.LABEL_WIDTH, y)
    ns.BrowserWindow.withTooltip(reset, { "Puts the window back in the middle at its usual size." })
    return y - Panel.ROW_STEP - 6
end

function Methods:buildSources(column, y)
    y = header(column, "Sources", y)
    for _, source in ipairs(Preferences.SOURCES) do
        local x = source == "relay" and Panel.SUB_INDENT or 0
        self.checks[source] = newCheck(
            column,
            Panel.SOURCE_LABELS[source],
            Panel.SOURCE_TOOLTIPS[source],
            x,
            y,
            function(on)
                self:preferences():setSource(source, on)
            end
        )
        y = y - Panel.CHECK_STEP
    end
    return y - 10
end

function Methods:buildPrivacy(column, y)
    y = header(column, "Privacy", y)
    local title = "Remember OpenGroup users between sessions"
    self.checks.remember = newCheck(column, title, Panel.REMEMBER_TOOLTIP, 0, y, function(on)
        self:preferences():setRememberPeers(on)
    end)
    y = y - Panel.ROW_STEP
    self.knownText = text(column, "GameFontHighlight")
    self.knownText:SetPoint("TOPLEFT", column, "TOPLEFT", 8, y - 4)
    local forget = self.window:button(column, "Forget all", 100, function()
        self:confirmForget()
    end)
    forget:SetPoint("TOPLEFT", column, "TOPLEFT", 220, y)
    ns.BrowserWindow.withTooltip(
        forget,
        { "Forgets every OpenGroup user PartyForge knows. It learns them again as it hears them." }
    )
end

function Methods:confirmForget()
    self.deps.confirm({
        text = string.format("Forget all %d known OpenGroup users?", self.deps.knownPeerCount()),
        acceptText = "Forget",
        cancelText = "Cancel",
        onAccept = function()
            self.deps.forgetPeers()
            self:refresh(true)
        end,
    })
end

function Methods:roleNameMenu(root, role)
    local function isChosen(name)
        return not self.customRoles[role] and self:preferences():roleName(role) == name
    end
    for _, name in ipairs(ns.RoleNames.PRESETS[role]) do
        root:CreateRadio(name, isChosen, function(chosen)
            self.customRoles[role] = nil
            self:preferences():setRoleName(role, chosen)
            self:refreshRoleNames()
        end, name)
    end
    root:CreateRadio(Panel.CUSTOM, function()
        return self:isCustom(role)
    end, function()
        self.customRoles[role] = true
        local box = self.roleNames[role].box
        box:SetText(self:preferences():roleName(role))
        self:refreshRoleNames()
        box:SetFocus()
    end)
end

-- Custom while the player chose it or their saved name is none of the usual terms.
function Methods:isCustom(role)
    return self.customRoles[role] == true or not ns.RoleNames.isPreset(role, self:preferences():roleName(role))
end

function Methods:buildRoleName(column, role, y)
    rowLabel(column, Panel.ROLE_TITLES[role], y)
    local dropdown = CreateFrame("DropdownButton", nil, column, "WowStyle1DropdownTemplate")
    dropdown:SetWidth(Panel.ROLE_NAME_WIDTH)
    dropdown:SetPoint("TOPLEFT", column, "TOPLEFT", Panel.LABEL_WIDTH, y)
    dropdown:SetupMenu(function(_, root)
        self:roleNameMenu(root, role)
    end)
    self.deps.skin:apply("dropdown", dropdown)
    local box = CreateFrame("EditBox", nil, column, "InputBoxTemplate")
    box:SetSize(Panel.CUSTOM_WIDTH, 20)
    box:SetPoint("LEFT", dropdown, "RIGHT", 14, 0)
    box:SetAutoFocus(false)
    box:SetMaxLetters(ns.RoleNames.MAX_LETTERS)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:HookScript("OnTextChanged", function()
        if self:isCustom(role) then
            self:preferences():setRoleName(role, box:GetText() or "")
        end
    end)
    self.deps.skin:apply("editBox", box)
    self.roleNames[role] = { dropdown = dropdown, box = box }
end

function Methods:buildRoleNames(column, y)
    y = header(column, "Role names", y)
    for _, role in ipairs(ns.RoleNames.ROLES) do
        self:buildRoleName(column, role, y)
        y = y - Panel.ROW_STEP
    end
    return y - 6
end

function Methods:refreshRoleNames()
    for role, parts in pairs(self.roleNames) do
        local custom = self:isCustom(role)
        parts.dropdown:OverrideText(custom and Panel.CUSTOM or self:preferences():roleName(role))
        parts.box:SetShown(custom)
        if not custom then
            parts.box:ClearFocus()
        end
    end
end

function Methods:buildWhisper(column, kind, y)
    text(column, "GameFontHighlight", Template.NAMES[kind]):SetPoint("TOPLEFT", column, "TOPLEFT", 8, y)
    local box = CreateFrame("EditBox", nil, column, "InputBoxTemplate")
    box:SetHeight(20)
    box:SetPoint("TOPLEFT", column, "TOPLEFT", 14, y - 20)
    box:SetPoint("RIGHT", column, "RIGHT", -(Panel.RESET_WIDTH + 12), 0)
    box:SetAutoFocus(false)
    box:SetMaxLetters(Template.MAX_LETTERS)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:HookScript("OnTextChanged", function()
        self:whisperChanged(kind)
    end)
    self.deps.skin:apply("editBox", box)
    local reset = self.window:button(column, "Reset", Panel.RESET_WIDTH, function()
        box:SetText(Template.DEFAULTS[kind])
    end)
    reset:SetPoint("LEFT", box, "RIGHT", 8, 0)
    local preview = text(column, "GameFontHighlightSmall")
    preview:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -6, -6)
    preview:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    preview:SetWordWrap(true)
    self.whispers[kind] = { box = box, preview = preview }
end

function Methods:whisperChanged(kind)
    self:preferences():setWhisperTemplate(kind, self.whispers[kind].box:GetText() or "")
    self:refreshPreview(kind)
end

function Methods:refreshPreview(kind)
    local values = Panel.previewValues(kind, self.deps.player())
    local wording = self.whispers[kind].box:GetText() or ""
    self.whispers[kind].preview:SetText("Preview: " .. Template.render(wording, values))
end

function Methods:buildWhispers(column, y)
    y = header(column, "Whispers", y)
    for _, kind in ipairs(Template.KINDS) do
        self:buildWhisper(column, kind, y)
        y = y - Panel.WHISPER_STEP
    end
    local help = text(column, "GameFontDisableSmall", Panel.helpText())
    help:SetPoint("TOPLEFT", column, "TOPLEFT", 8, y)
    help:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    help:SetWordWrap(true)
    local restore = self.window:button(column, "Restore defaults", 140, function()
        self:confirmRestore()
    end)
    restore:SetPoint("BOTTOMRIGHT", column, "BOTTOMRIGHT", 0, 4)
    ns.BrowserWindow.withTooltip(restore, { "Puts every PartyForge setting back to its default." })
end

function Methods:confirmRestore()
    self.deps.confirm({
        text = "Restore all PartyForge settings to their defaults?",
        acceptText = "Restore",
        cancelText = "Cancel",
        onAccept = function()
            if self:preferences():restoreDefaults() then
                self:offerReload()
            end
            self.customRoles = {}
            self:refreshWhispers()
            self:refreshRoleBoxes()
            self:refresh(true)
        end,
    })
end

-- Fills the custom role name boxes from the saved names.
function Methods:refreshRoleBoxes()
    for role, parts in pairs(self.roleNames) do
        local name = self:preferences():roleName(role)
        if parts.box:GetText() ~= name then
            parts.box:SetText(name)
        end
    end
end

function Methods:build()
    local page = CreateFrame("Frame", nil, self.window.frame)
    page:Hide()
    self.page = page
    self.left = CreateFrame("Frame", nil, page)
    self.right = CreateFrame("Frame", nil, page)
    local y = self:buildAppearance(self.left, 0)
    y = self:buildSources(self.left, y)
    self:buildPrivacy(self.left, y)
    self:buildWhispers(self.right, self:buildRoleNames(self.right, 0))
end

-- The tab's area within the window.
function Methods:arrange(left, top, right, bottom)
    local frame, inset = self.window.frame, Panel.INSET
    self.page:ClearAllPoints()
    self.page:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -top)
    self.page:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -right, bottom)
    self.left:ClearAllPoints()
    self.left:SetPoint("TOPLEFT", self.page, "TOPLEFT", inset, -inset)
    self.left:SetPoint("BOTTOMLEFT", self.page, "BOTTOMLEFT", inset, inset)
    self.left:SetWidth(Panel.LEFT_WIDTH)
    self.right:ClearAllPoints()
    self.right:SetPoint("TOPLEFT", self.left, "TOPRIGHT", Panel.COLUMN_GAP, 0)
    self.right:SetPoint("BOTTOMRIGHT", self.page, "BOTTOMRIGHT", -inset, inset)
end

function Methods:refreshWhispers()
    for kind, parts in pairs(self.whispers) do
        local wording = self:preferences():whisperTemplate(kind)
        if parts.box:GetText() ~= wording then
            parts.box:SetText(wording)
        end
        self:whisperChanged(kind)
    end
end

-- shown: whether the Settings tab is the one open. The whisper boxes are filled as it opens, so
-- they never change under the player's typing.
function Methods:refresh(shown)
    local opening = shown and not self.shown
    self.shown = shown
    self.page:SetShown(shown)
    if not shown then
        for _, parts in pairs(self.whispers) do
            parts.box:ClearFocus()
        end
        return
    end
    local preferences = self:preferences()
    self.lookDropdown:OverrideText(Preferences.LOOK_NAMES[preferences:look()])
    if not self.pendingScale then
        self.scaleSlider:SetValue(percent(preferences:scale()))
    end
    for _, source in ipairs(Preferences.SOURCES) do
        self.checks[source]:SetChecked(preferences:source(source))
    end
    self.checks.relay:SetEnabled(preferences:source("opengroup"))
    self.checks.remember:SetChecked(preferences:remembersPeers())
    self.knownText:SetText(string.format(Panel.KNOWN_USERS, self.deps.knownPeerCount()))
    if opening then
        self.customRoles = {}
        self:refreshWhispers()
        self:refreshRoleBoxes()
    end
    self:refreshRoleNames()
    for kind in pairs(self.whispers) do
        self:refreshPreview(kind)
    end
end
