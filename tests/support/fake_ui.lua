-- Just enough of the game's frame API and shared templates for PartyForge's window to be built,
-- refreshed and clicked in tests. Methods a widget does not have are missing on purpose, so a call
-- to anything unexpected fails. Looks and real layout are not simulated.
local FakeUI = {}

local Widget = {}
Widget.__index = Widget

local function newWidget(ui, kind, name, parent, template)
    local widget = setmetatable({
        ui = ui,
        kind = kind,
        name = name,
        parent = parent,
        template = template,
        shown = true,
        points = {},
        width = 0,
        height = 0,
        scripts = {},
        hooks = {},
        enabled = true,
        checked = false,
        highlighted = false,
    }, Widget)
    ui.created[#ui.created + 1] = widget
    return widget
end

function Widget:fire(script, ...)
    local handler = self.scripts[script]
    if handler then
        handler(self, ...)
    end
    for _, hook in ipairs(self.hooks[script] or {}) do
        hook(self, ...)
    end
end

function Widget:SetPoint(...)
    self.points[#self.points + 1] = { ... }
end

function Widget:ClearAllPoints()
    self.points = {}
end

function Widget:SetAllPoints()
    self.points = { { "ALL" } }
end

function Widget:SetSize(width, height)
    self.width, self.height = width, height
    self:fire("OnSizeChanged", width, height)
end

function Widget:SetWidth(width)
    self.width = width
end

function Widget:SetHeight(height)
    self.height = height
end

function Widget:GetWidth()
    return self.width
end

function Widget:GetHeight()
    return self.height
end

function Widget:GetCenter()
    return self.centerX or 500, self.centerY or 400
end

function Widget:Show()
    if not self.shown then
        self.shown = true
        self:fire("OnShow")
    end
end

function Widget:Hide()
    if self.shown then
        self.shown = false
        self:fire("OnHide")
    end
end

function Widget:SetShown(shown)
    if shown then
        self:Show()
    else
        self:Hide()
    end
end

function Widget:IsShown()
    return self.shown
end

-- Shown along with every parent.
function Widget:IsVisible()
    local widget = self
    while widget do
        if not widget.shown then
            return false
        end
        widget = widget.parent
    end
    return true
end

function Widget:SetID(id)
    self.id = id
end

function Widget:GetID()
    return self.id or 0
end

function Widget:SetScript(script, handler)
    self.scripts[script] = handler
end

function Widget:HookScript(script, handler)
    self.hooks[script] = self.hooks[script] or {}
    table.insert(self.hooks[script], handler)
end

function Widget:SetText(text)
    self.text = text
    if self.kind == "EditBox" then
        self:fire("OnTextChanged", false)
    end
end

function Widget:GetText()
    return self.text
end

-- EditBoxes.
function Widget:SetMaxLetters(letters)
    self.maxLetters = letters
end

function Widget:ClearFocus()
    self.focused = false
end

function Widget:SetFocus()
    self.focused = true
end

-- Typing into an edit box: kept to its letter limit, then OnTextChanged as user input.
function Widget:type(text)
    if self.maxLetters then
        local letters, out = 0, {}
        for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            if letters < self.maxLetters then
                out[#out + 1] = char
                letters = letters + 1
            end
        end
        text = table.concat(out)
    end
    self.text = text
    self:fire("OnTextChanged", true)
end

-- Fires OnEnable or OnDisable when the state changes, as the game does.
function Widget:SetEnabled(enabled)
    local was = self.enabled
    self.enabled = enabled == true
    if was ~= self.enabled then
        self:fire(self.enabled and "OnEnable" or "OnDisable")
    end
end

function Widget:IsEnabled()
    return self.enabled
end

function Widget:SetChecked(checked)
    self.checked = checked == true
end

function Widget:GetChecked()
    return self.checked
end

function Widget:LockHighlight()
    self.highlighted = true
end

function Widget:UnlockHighlight()
    self.highlighted = false
end

function Widget:SetTitle(title)
    self.title = title
end

-- Calls with no effect on what tests check.
for _, method in ipairs({
    "SetMotionScriptsWhileDisabled",
    "SetToplevel",
    "SetMovable",
    "SetResizable",
    "SetClampedToScreen",
    "SetResizeBounds",
    "EnableMouse",
    "RegisterForDrag",
    "StartMoving",
    "StopMovingOrSizing",
    "SetAutoFocus",
    "SetFrameStrata",
    "SetJustifyH",
    "SetJustifyV",
    "SetWordWrap",
    "SetScrollChild",
    "SetHeightToFit",
    "SetSpacing",
}) do
    Widget[method] = function() end
end

function Widget:SetMinMaxValues(minValue, maxValue)
    self.minValue, self.maxValue = minValue, maxValue
end

function Widget:SetValue(value)
    self.value = value
end

function Widget:SetStatusBarTexture(texture)
    self.statusBarTexture = texture
end

function Widget:SetStatusBarColor(...)
    self.statusBarColor = { ... }
end

function Widget:SetColorTexture(...)
    self.color = { ... }
end

-- Textures.
function Widget:SetAtlas(atlas)
    self.atlas = atlas
end

function Widget:SetDesaturated(desaturated)
    self.desaturated = desaturated == true
end

function Widget:SetAlpha(alpha)
    self.alpha = alpha
end

function Widget:SetNormalTexture(texture)
    self.normalTexture = texture
end

function Widget:SetFrameLevel(level)
    self.frameLevel = level
end

function Widget:GetFrameLevel()
    return self.frameLevel or (self.parent and self.parent.GetFrameLevel and self.parent:GetFrameLevel() + 1) or 1
end

function Widget:SetScale(scale)
    self.scale = scale
end

function Widget:SetNormalAtlas(atlas)
    self.normalAtlas = atlas
end

function Widget:SetHighlightAtlas(atlas, blendMode)
    self.highlightAtlas, self.highlightBlend = atlas, blendMode
end

function Widget:GetHighlightTexture()
    return self.highlightTexture
end

function Widget:GetStringHeight()
    local _, lines = (self.text or ""):gsub("\n", "\n")
    return 12 * (lines + 1)
end

function Widget:CreateFontString()
    return newWidget(self.ui, "FontString", nil, self)
end

function Widget:CreateTexture()
    return newWidget(self.ui, "Texture", nil, self)
end

-- Dropdowns (WowStyle1DropdownTemplate).
function Widget:SetupMenu(generator)
    self.generator = generator
end

function Widget:OverrideText(text)
    self.text = text
end

-- PanelResizeButtonTemplate.
function Widget:Init(target, minWidth, minHeight)
    self.resizeTarget, self.minWidth, self.minHeight = target, minWidth, minHeight
end

function Widget:SetOnResizeStoppedCallback(callback)
    self.resizeStopped = callback
end

-- WowScrollBoxList: a frame is made (or reused, per frame type) for every element, as if all were
-- visible, in element order.
function Widget:SetDataProvider(provider)
    self.provider = provider
    self.pools = self.pools or {}
    for _, pool in pairs(self.pools) do
        for _, frame in ipairs(pool) do
            frame.shown, frame.inUse = false, false
        end
    end
    self.rowFrames = {}
    for _, element in ipairs(provider.items) do
        self.view.factory(function(frameType, initializer)
            local pool = self.pools[frameType] or {}
            self.pools[frameType] = pool
            local frame
            for _, candidate in ipairs(pool) do
                if not candidate.inUse and not frame then
                    frame = candidate
                end
            end
            if not frame then
                frame = newWidget(self.ui, frameType, nil, self)
                pool[#pool + 1] = frame
            end
            frame.shown, frame.inUse = true, true
            assert(self.view.extent(#self.rowFrames + 1, element) > 0)
            initializer(frame, element)
            self.rowFrames[#self.rowFrames + 1] = frame
        end, element)
    end
end

function Widget:ForEachFrame(callback)
    for _, frame in ipairs(self.rowFrames or {}) do
        callback(frame)
    end
end

-- A click does nothing on a disabled button; a check button flips before its OnClick runs.
function Widget:Click()
    if not self.enabled then
        return
    end
    if self.kind == "CheckButton" then
        self.checked = not self.checked
    end
    self:fire("OnClick", "LeftButton")
end

local function textures(widget, keys)
    for _, key in ipairs(keys) do
        widget[key] = widget:CreateTexture()
    end
end

-- The parts of the game's templates that PartyForge touches, under the same keys.
local TEMPLATE_PARTS = {
    ButtonFrameTemplate = function(ui, widget)
        textures(widget, { "NineSlice", "Bg", "TopTileStreaks" })
        widget.Inset = newWidget(ui, "Frame", nil, widget, "InsetFrameTemplate")
        textures(widget.Inset, { "NineSlice", "Bg" })
        widget.NineSlice.frameLevel = 500
        widget.CloseButton = newWidget(ui, "Button", nil, widget, "UIPanelCloseButton")
        widget.CloseButton.frameLevel = 510
    end,
    UIPanelButtonTemplate = function(_, widget)
        textures(widget, { "Left", "Middle", "Right", "highlightTexture" })
    end,
    SearchBoxTemplate = function(_, widget)
        textures(widget, { "Left", "Middle", "Right" })
    end,
    InputBoxTemplate = function(_, widget)
        textures(widget, { "Left", "Middle", "Right" })
    end,
    WowStyle1DropdownTemplate = function(_, widget)
        textures(widget, { "Background" })
    end,
    -- Setting a new value calls OnValueChanged; drag(value) does it as a player's drag, with
    -- OnInteractEnd when let go.
    MinimalSliderWithSteppersTemplate = function(_, widget)
        widget.callbacks = {}
        widget.InteractionFlags = {
            IsAnySet = function()
                return widget.dragging == true
            end,
        }
        function widget.Init(self, value, minValue, maxValue, steps, formatters)
            self.minValue, self.maxValue, self.steps, self.formatters = minValue, maxValue, steps, formatters
            self.value = value
        end
        function widget.RegisterCallback(self, event, fn, owner)
            self.callbacks[event] = function(...)
                fn(owner, ...)
            end
        end
        function widget.SetValue(self, value)
            if value == self.value then
                return
            end
            self.value = value
            if self.callbacks.OnValueChanged then
                self.callbacks.OnValueChanged(value)
            end
        end
        function widget.GetValue(self)
            return self.value
        end
        function widget.label(self)
            local _, formatter = next(self.formatters)
            return formatter(self.value)
        end
        function widget.drag(self, value)
            self.dragging = true
            self:SetValue(value)
            self.dragging = false
            if self.callbacks.OnInteractEnd then
                self.callbacks.OnInteractEnd()
            end
        end
    end,
    PanelTabButtonTemplate = function(_, widget)
        local parts = { "Left", "Middle", "Right", "LeftActive", "MiddleActive", "RightActive" }
        textures(widget, parts)
        widget.TabTextures = {}
        for index, key in ipairs(parts) do
            widget.TabTextures[index] = widget[key]
        end
        widget.Text = widget:CreateFontString()
        widget.parent.Tabs = widget.parent.Tabs or {}
        table.insert(widget.parent.Tabs, widget)
    end,
}

-- A menu description that records what a dropdown's generator builds.
local function newDescription(text, kind, isSelected, setSelected, data)
    local description = {
        text = text,
        kind = kind,
        isSelected = isSelected,
        setSelected = setSelected,
        data = data,
        entries = {},
    }
    local function add(entryKind)
        return function(self, entryText, first, second, entryData)
            local entry
            if entryKind == "button" then
                entry = newDescription(entryText, entryKind, nil, first, nil)
            else
                entry = newDescription(entryText, entryKind, first, second, entryData)
            end
            self.entries[#self.entries + 1] = entry
            return entry
        end
    end
    function description.SetEnabled(_, enabled)
        description.enabled = enabled
    end
    function description.SetTooltip(_, fn)
        description.tooltip = fn
    end
    description.CreateButton = add("button")
    description.CreateCheckbox = add("checkbox")
    description.CreateRadio = add("radio")
    return description
end

-- The entries of a dropdown's menu as the player would see them when opening it.
function FakeUI.menu(dropdown)
    local root = newDescription(nil, "root")
    dropdown.generator(dropdown, root)
    return root
end

-- Finds a menu entry by its text along a path ("Dungeons", "Blackrock Depths"); an entry's text may
-- add two spaces and more after it, such as suggested levels.
function FakeUI.entry(root, ...)
    local current = root
    for _, text in ipairs({ ... }) do
        local found
        for _, entry in ipairs(current.entries) do
            if entry.text == text or entry.text:sub(1, #text + 2) == text .. "  " then
                found = entry
            end
        end
        assert(found, "no menu entry " .. tostring(text))
        current = found
    end
    return current
end

function FakeUI.choose(entry)
    assert(entry.enabled ~= false, "menu entry " .. tostring(entry.text) .. " is disabled")
    entry.setSelected(entry.data)
end

-- The tooltip lines a menu entry shows.
function FakeUI.entryTooltip(entry)
    local lines = {}
    entry.tooltip({
        SetText = function(_, text)
            lines[#lines + 1] = text
        end,
    }, entry)
    return lines
end

function FakeUI.selected(entry)
    return entry.isSelected(entry.data) == true
end

-- Adds the frame API to a client's globals. Frames with no template, name or parent stay with
-- `plain` (the client's event frames). Returns the ui: created widgets, tooltip, whispers, invites,
-- chatBox (the open chat box) and focus (the widget with keyboard focus).
function FakeUI.install(globals, plain)
    local ui = { created = {}, tooltip = {}, whispers = {}, invites = {}, searches = {} }
    globals.CreateFrame = function(kind, name, parent, template)
        if not template and not name and not parent and kind == "Frame" then
            return plain()
        end
        local widget = newWidget(ui, kind, name, parent, template)
        if name then
            globals[name] = widget
        end
        if TEMPLATE_PARTS[template] then
            TEMPLATE_PARTS[template](ui, widget)
        end
        return widget
    end
    globals.UIParent = newWidget(ui, "Frame", "UIParent")
    globals.UIParent.width, globals.UIParent.height = 1920, 1080
    globals.UISpecialFrames = {}
    globals.MinimalSliderWithSteppersMixin = {
        Label = { Right = 2 },
        Event = { OnValueChanged = "OnValueChanged", OnInteractEnd = "OnInteractEnd" },
    }
    globals.ButtonFrameTemplate_HidePortrait = function(frame)
        frame.portraitHidden = true
    end
    globals.PanelTemplates_SetNumTabs = function(frame, count)
        frame.numTabs = count
    end
    -- The selected tab is disabled, as in the game, so clicking it again does nothing.
    globals.PanelTemplates_SetTab = function(frame, id)
        frame.selectedTab = id
        for index = 1, frame.numTabs or 0 do
            frame.Tabs[index]:SetEnabled(index ~= id)
        end
    end
    globals.PanelTemplates_TabResize = function(tab)
        tab.resized = (tab.resized or 0) + 1
    end
    globals.GameTooltip = {
        SetOwner = function(_, owner)
            ui.tooltip = { owner = owner }
        end,
        SetText = function(_, text)
            ui.tooltip[#ui.tooltip + 1] = text
        end,
        AddLine = function(_, text)
            ui.tooltip[#ui.tooltip + 1] = text
        end,
        AddDoubleLine = function(_, left, right)
            ui.tooltip[#ui.tooltip + 1] = left .. " | " .. right
        end,
        ClearAllPoints = function() end,
        SetPoint = function(_, ...)
            ui.tooltip.point = { ... }
        end,
        Show = function() end,
        Hide = function()
            ui.tooltip = {}
        end,
    }
    globals.CreateScrollBoxListLinearView = function()
        local view = {}
        function view.SetElementExtentCalculator(self, calculator)
            self.extent = calculator
        end
        function view.SetElementFactory(self, factory)
            self.factory = factory
        end
        return view
    end
    globals.ScrollUtil = {
        InitScrollBoxListWithScrollBar = function(box, bar, view)
            box.view, box.bar = view, bar
        end,
        InitScrollFrameWithScrollBar = function(scrollFrame, bar)
            scrollFrame.bar = bar
        end,
    }
    globals.CreateDataProvider = function(items)
        return { items = items }
    end
    globals.ScrollBoxConstants = { RetainScrollPosition = true }
    globals.CreateAtlasMarkup = function(atlas, width, height)
        return string.format("|A:%s:%d:%d|a", atlas, width, height)
    end
    globals.RAID_CLASS_COLORS = {
        WARRIOR = {
            WrapTextInColorCode = function(_, text)
                return "|cffc69b6d" .. text .. "|r"
            end,
        },
    }
    globals.LOCALIZED_CLASS_NAMES_MALE = { WARRIOR = "Warrior", PRIEST = "Priest" }
    globals.UnitClass = globals.UnitClass or function()
        return "Priest", "PRIEST", 5
    end
    globals.ChatFrameUtil = globals.ChatFrameUtil or {}
    globals.ChatFrameUtil.SendTellWithMessage = function(name, text)
        ui.whispers[#ui.whispers + 1] = { name = name, text = text }
        ui.chatBox = { text = text }
        ui.focus = ui.chatBox
    end
    globals.GetCurrentKeyBoardFocus = function()
        return ui.focus
    end
    globals.C_PartyInfo = {
        InviteUnit = function(name)
            ui.invites[#ui.invites + 1] = name
        end,
    }
    globals.C_LFGList = globals.C_LFGList or {}
    globals.C_LFGList.Search = function(categoryID, ...)
        ui.searches[#ui.searches + 1] = { categoryID, ... }
    end

    function ui.named(name)
        return globals[name]
    end

    -- The first widget made from a template whose text (or label) matches.
    function ui.find(template, text)
        for _, widget in ipairs(ui.created) do
            if widget.template == template and (text == nil or widget.text == text) then
                return widget
            end
        end
        return nil
    end

    function ui.all(template)
        local out = {}
        for _, widget in ipairs(ui.created) do
            if widget.template == template then
                out[#out + 1] = widget
            end
        end
        return out
    end

    return ui
end

return FakeUI
