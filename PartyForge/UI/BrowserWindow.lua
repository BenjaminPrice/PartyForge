local _, ns = ...

-- The Party Finder browser: filters on top, the list, the selected listing's details below it and
-- the sources' status at the bottom. Built on first open from the game's own templates; what it
-- shows comes from BrowserModel.
local Window = {
    NAME = "PartyForgeBrowserFrame",
    DETAILS_SCROLL_NAME = "PartyForgeBrowserDetailsScroll",
    WIDTH = 760,
    HEIGHT = 520,
    MIN_WIDTH = 640,
    MIN_HEIGHT = 440,
    MAX_WIDTH = 1600,
    MAX_HEIGHT = 1200,
    ROW_HEIGHT = 32,
    DETAILS_HEIGHT = 136,
    LIST_TOP = 112,
    PADDING = 12,
    COLUMN_GAP = 6,
    TICK_SECONDS = 1,
    AGE_REFRESH_TICKS = 5,
    DEFAULT_SEARCH_CATEGORY = 2,
    MAX_OFFSET = 4000,
    COLUMNS = {
        { key = "level", label = "Lv", width = 24 },
        { key = "name", label = "Name", width = 112, sort = "name" },
        { key = "activity", label = "Activity", sort = "activity" },
        { key = "roles", label = "Roles", width = 76 },
        { key = "size", label = "Size", width = 44, sort = "size" },
        { key = "source", label = "Source", width = 96 },
        { key = "age", label = "Age", width = 34, sort = "age" },
    },
    KIND_LABELS = { group = "Groups", player = "Players", all = "All" },
    ROLE_LABELS = { tank = "Tank", healer = "Healer", damage = "Damage" },
    ROLE_ATLAS = {
        tank = "groupfinder-icon-role-micro-tank",
        healer = "groupfinder-icon-role-micro-heal",
        damage = "groupfinder-icon-role-micro-dps",
    },
    GREY = "|cff9d9d9d",
}
ns.BrowserWindow = Window

local Model = ns.BrowserModel

local Methods = {}
Methods.__index = Methods

-- Column positions for a list of the given inner width: { key = { x, width } }. The activity
-- column takes whatever the fixed columns leave.
function Window.layout(width)
    local fixed = 0
    for _, column in ipairs(Window.COLUMNS) do
        fixed = fixed + (column.width or 0)
    end
    local flex = math.max(80, width - fixed - Window.COLUMN_GAP * (#Window.COLUMNS - 1))
    local out, x = {}, 0
    for _, column in ipairs(Window.COLUMNS) do
        local columnWidth = column.width or flex
        out[column.key] = { x = x, width = columnWidth }
        x = x + columnWidth + Window.COLUMN_GAP
    end
    return out
end

-- deps:
--   store() -> DiscoveryStore|nil; sources() -> table|nil; peerCount() -> number; catalog() -> Catalog
--   player() -> { name, level, className }; isMe(name); className(classFile) -> string|nil; now()
--   saved() -> table kept between sessions; skin (Skin)
--   canSearch() -> ok, reason; search(categoryID); whisper(name, text); invite(name)
function Window.new(deps)
    return setmetatable({ deps = deps, rows = {}, ticks = 0, revision = -1 }, Methods)
end

function Methods:saved()
    return self.deps.saved()
end

local function copyState(state)
    local out = {}
    for key, value in pairs(state) do
        if type(value) == "table" then
            local inner = {}
            for innerKey, innerValue in pairs(value) do
                inner[innerKey] = innerValue
            end
            out[key] = inner
        else
            out[key] = value
        end
    end
    return out
end

function Methods:filtersChanged()
    self:saved().filters = copyState(self.state)
    self:refresh()
end

local function finite(value, limit)
    return type(value) == "number" and value == value and math.abs(value) <= limit
end

function Methods:restorePlacement()
    local frame, placement = self.frame, self:saved().placement
    frame:ClearAllPoints()
    if
        type(placement) == "table"
        and finite(placement.x, Window.MAX_OFFSET)
        and finite(placement.y, Window.MAX_OFFSET)
    then
        frame:SetPoint("CENTER", UIParent, "CENTER", placement.x, placement.y)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    local width = type(placement) == "table" and placement.width
    local height = type(placement) == "table" and placement.height
    local fits = finite(width, Window.MAX_WIDTH)
        and finite(height, Window.MAX_HEIGHT)
        and width >= Window.MIN_WIDTH
        and height >= Window.MIN_HEIGHT
    frame:SetSize(fits and width or Window.WIDTH, fits and height or Window.HEIGHT)
end

function Methods:savePlacement()
    local frame = self.frame
    local x, y = frame:GetCenter()
    local parentX, parentY = UIParent:GetCenter()
    if not (x and parentX) then
        return
    end
    self:saved().placement = { x = x - parentX, y = y - parentY, width = frame:GetWidth(), height = frame:GetHeight() }
end

function Methods:resetPlacement()
    self:saved().placement = nil
    if self.frame then
        self:restorePlacement()
    end
end

function Methods:button(parent, text, width, onClick)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 22)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    button:SetMotionScriptsWhileDisabled(true)
    self.deps.skin:apply("button", button)
    return button
end

local function showTooltip(owner, lines)
    if not lines or #lines == 0 then
        return
    end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    for index, line in ipairs(lines) do
        if index == 1 then
            GameTooltip:SetText(line, 1, 1, 1, 1, true)
        else
            GameTooltip:AddLine(line, nil, nil, nil, true)
        end
    end
    GameTooltip:Show()
end

local function hideTooltip()
    GameTooltip:Hide()
end

local function withTooltip(widget, lines)
    widget:SetScript("OnEnter", function(self)
        showTooltip(self, type(lines) == "function" and lines() or lines)
    end)
    widget:SetScript("OnLeave", hideTooltip)
end

function Methods:dropdown(width, generator)
    local dropdown = CreateFrame("DropdownButton", nil, self.frame, "WowStyle1DropdownTemplate")
    dropdown:SetWidth(width)
    dropdown:SetupMenu(generator)
    self.deps.skin:apply("dropdown", dropdown)
    return dropdown
end

function Methods:buildFilters()
    local frame, state, pad = self.frame, self.state, Window.PADDING
    self.kindButtons = {}
    local x = pad
    for _, kind in ipairs(Model.KINDS) do
        local button = self:button(frame, Window.KIND_LABELS[kind], 70, function()
            state.kind = kind
            self:filtersChanged()
        end)
        button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -32)
        self.kindButtons[kind] = button
        x = x + 72
    end

    self.activityDropdown = self:dropdown(190, function(_, root)
        root:CreateButton("Any activity", function()
            state.activities = nil
            self:filtersChanged()
        end)
        root:CreateButton("Suitable for my level", function()
            local ids = Model.suitableActivities(self.deps.catalog(), self.deps.player().level)
            state.activities = #ids > 0 and ids or nil
            self:filtersChanged()
        end)
        for _, category in ipairs(Model.activityMenu(self.deps.catalog())) do
            local submenu = root:CreateButton(category.name)
            for _, activity in ipairs(category.activities) do
                submenu:CreateCheckbox(activity.name, function(id)
                    return Model.hasActivity(state, id)
                end, function(id)
                    Model.toggleActivity(state, id)
                    self:filtersChanged()
                end, activity.id)
            end
        end
    end)
    self.activityDropdown:SetPoint("TOPLEFT", frame, "TOPLEFT", x + 6, -32)

    self.roleDropdown = self:dropdown(110, function(_, root)
        root:CreateRadio("Any role", function()
            return state.role == nil
        end, function()
            state.role = nil
            self:filtersChanged()
        end)
        for _, role in ipairs(Model.ROLES) do
            root:CreateRadio(Window.ROLE_LABELS[role], function(value)
                return state.role == value
            end, function(value)
                state.role = value
                self:filtersChanged()
            end, role)
        end
    end)
    self.roleDropdown:SetPoint("LEFT", self.activityDropdown, "RIGHT", 6, 0)

    local fits = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
    fits:SetSize(24, 24)
    fits:SetPoint("LEFT", self.roleDropdown, "RIGHT", 6, 0)
    fits.Text:SetText("Fits my level")
    fits:SetScript("OnClick", function(button)
        state.fitsLevel = button:GetChecked() == true
        self:filtersChanged()
    end)
    self.deps.skin:apply("checkbox", fits)
    self.fitsCheck = fits

    local search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
    search:SetSize(220, 20)
    search:SetPoint("TOPLEFT", frame, "TOPLEFT", pad + 6, -62)
    search:SetAutoFocus(false)
    search:HookScript("OnTextChanged", function(box)
        local text = box:GetText() or ""
        if text ~= state.text then
            state.text = text
            self:filtersChanged()
        end
    end)
    self.deps.skin:apply("editBox", search)
    self.searchBox = search

    self.sourceDropdown = self:dropdown(150, function(_, root)
        for _, origin in ipairs(Model.ORIGINS) do
            root:CreateCheckbox(Model.ORIGIN_NAMES[origin], function(value)
                return state.origins[value]
            end, function(value)
                state.origins[value] = not state.origins[value]
                self:filtersChanged()
            end, origin)
        end
    end)
    self.sourceDropdown:SetPoint("LEFT", search, "RIGHT", 12, 0)

    self.resetButton = self:button(frame, "Reset", 80, function()
        self.state = Model.defaultState()
        state = self.state
        self.searchBox:SetText("")
        self:filtersChanged()
    end)
    self.resetButton:SetPoint("LEFT", self.sourceDropdown, "RIGHT", 8, 0)
end

function Methods:buildHeaders()
    self.headers = {}
    for _, column in ipairs(Window.COLUMNS) do
        local header = CreateFrame("Button", nil, self.frame)
        header:SetHeight(18)
        local label = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        label:SetAllPoints()
        label:SetJustifyH("LEFT")
        header.label = label
        if column.sort then
            header:SetScript("OnClick", function()
                Model.toggleSort(self.state, column.sort)
                self:filtersChanged()
            end)
        end
        self.headers[column.key] = header
    end
end

local function setCellText(cell, text)
    cell:SetText(text or "")
end

function Methods:placeCells(rowFrame)
    local columns = self.columns
    for key, cell in pairs(rowFrame.cells) do
        local column = columns[key]
        cell:ClearAllPoints()
        cell:SetPoint("TOPLEFT", rowFrame, "TOPLEFT", column.x + 4, -3)
        cell:SetWidth(column.width)
    end
    rowFrame.line:ClearAllPoints()
    rowFrame.line:SetPoint("TOPLEFT", rowFrame, "TOPLEFT", columns.activity.x + 4, -17)
    rowFrame.line:SetWidth(columns.activity.width + columns.roles.width)
end

function Methods:createRowParts(rowFrame)
    rowFrame.cells = {}
    for _, column in ipairs(Window.COLUMNS) do
        local cell = rowFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cell:SetJustifyH("LEFT")
        cell:SetWordWrap(false)
        rowFrame.cells[column.key] = cell
    end
    rowFrame.line = rowFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    rowFrame.line:SetJustifyH("LEFT")
    rowFrame.line:SetWordWrap(false)
    local highlight = rowFrame:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 1, 1, 0.08)
    rowFrame.selectedTexture = rowFrame:CreateTexture(nil, "BACKGROUND")
    rowFrame.selectedTexture:SetAllPoints()
    rowFrame.selectedTexture:SetColorTexture(1, 0.82, 0, 0.15)
    rowFrame:SetScript("OnClick", function(button)
        self:select(button.row and button.row.key)
    end)
    rowFrame:SetScript("OnEnter", function(button)
        if button.row then
            showTooltip(button, Model.rowHints(button.row))
        end
    end)
    rowFrame:SetScript("OnLeave", hideTooltip)
end

local function rolesMarkup(row)
    if row.rolesText == "?" then
        return "?"
    end
    local parts = {}
    for _, role in ipairs(row.roles) do
        parts[#parts + 1] = CreateAtlasMarkup(Window.ROLE_ATLAS[role], 12, 12) .. Model.ROLE_LETTERS[role]
    end
    local text = table.concat(parts, " ")
    if row.rolesUncertain then
        text = text .. Window.GREY .. "?|r"
    end
    return text
end

local function nameText(row)
    local name = row.name or "..."
    local color = row.classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[row.classFile]
    return color and color:WrapTextInColorCode(name) or name
end

function Methods:initRow(rowFrame, row)
    if not rowFrame.cells then
        self:createRowParts(rowFrame)
    end
    rowFrame.row = row
    self:placeCells(rowFrame)
    local cells = rowFrame.cells
    setCellText(cells.level, row.level and tostring(row.level) or "")
    setCellText(cells.name, nameText(row))
    setCellText(cells.activity, row.activity .. (row.activityGuessed and (Window.GREY .. " ?|r") or ""))
    setCellText(cells.roles, rolesMarkup(row))
    setCellText(cells.size, row.size)
    setCellText(cells.source, row.badges)
    setCellText(cells.age, row.ageText)
    setCellText(rowFrame.line, row.line)
    rowFrame.selectedTexture:SetShown(row.key == self.selectedKey)
end

function Methods:buildList()
    local frame = self.frame
    local scrollBox = CreateFrame("Frame", nil, frame, "WowScrollBoxList")
    local scrollBar = CreateFrame("EventFrame", nil, frame, "MinimalScrollBar")
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(Window.ROW_HEIGHT)
    view:SetElementInitializer("Button", function(rowFrame, row)
        self:initRow(rowFrame, row)
    end)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
    self.deps.skin:apply("scrollBar", scrollBar)
    self.scrollBox, self.scrollBar = scrollBox, scrollBar

    local empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    empty:SetPoint("TOPLEFT", scrollBox, "TOPLEFT", 20, -24)
    empty:SetPoint("RIGHT", scrollBox, "RIGHT", -20, 0)
    empty:SetJustifyH("LEFT")
    self.emptyText = empty
end

function Methods:buildDetails()
    local frame, pad = self.frame, Window.PADDING
    local details = CreateFrame("Frame", nil, frame)
    details:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", pad, 30)
    details:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -pad, 30)
    details:SetHeight(Window.DETAILS_HEIGHT)
    self.details = details

    local heading = details:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    heading:SetPoint("TOPLEFT", details, "TOPLEFT", 4, -6)
    heading:SetPoint("RIGHT", details, "RIGHT", -4, 0)
    heading:SetJustifyH("LEFT")
    heading:SetWordWrap(false)
    self.detailsHeading = heading

    local scroll = CreateFrame("ScrollFrame", Window.DETAILS_SCROLL_NAME, details, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -4)
    scroll:SetPoint("BOTTOMRIGHT", details, "BOTTOMRIGHT", -26, 30)
    local body = CreateFrame("Frame", nil, scroll)
    body:SetSize(1, 1)
    local text = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
    text:SetJustifyH("LEFT")
    text:SetJustifyV("TOP")
    scroll:SetScrollChild(body)
    self.deps.skin:apply("sliderScrollBar", scroll.ScrollBar)
    self.detailsScroll, self.detailsBody, self.detailsText = scroll, body, text

    self.inviteButton = self:button(details, "Invite", 90, function()
        local current = self.current
        if current and current.invite.enabled then
            self.deps.invite(current.invite.target)
        end
    end)
    self.inviteButton:SetPoint("BOTTOMRIGHT", details, "BOTTOMRIGHT", 0, 2)
    withTooltip(self.inviteButton, function()
        return self.current and self.current.invite.reason and { self.current.invite.reason }
    end)
    self.whisperButton = self:button(details, "Whisper...", 100, function()
        local current = self.current
        if current and current.whisper.enabled then
            self.deps.whisper(current.whisper.target, current.whisper.text)
        end
    end)
    self.whisperButton:SetPoint("RIGHT", self.inviteButton, "LEFT", -6, 0)
    withTooltip(self.whisperButton, function()
        local current = self.current
        if not current then
            return nil
        end
        return { current.whisper.reason or "Opens a whisper you can edit; nothing is sent until you press Enter." }
    end)
end

function Methods:buildStatus()
    local frame, pad = self.frame, Window.PADDING
    local status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", pad, 10)
    status:SetJustifyH("LEFT")
    status:SetWordWrap(false)
    self.statusText = status

    self.searchButton = self:button(frame, "Search", 80, function()
        local ok = self.deps.canSearch()
        if ok then
            self.deps.search(self:searchCategory())
        end
    end)
    self.searchButton:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -24, 4)
    withTooltip(self.searchButton, function()
        local ok, reason = self.deps.canSearch()
        return { ok and "Search the game's Group Finder in the chosen category." or reason }
    end)

    self.categoryDropdown = self:dropdown(130, function(_, root)
        for _, category in ipairs(self.deps.catalog():categories()) do
            root:CreateRadio(category.name, function(id)
                return self:searchCategory() == id
            end, function(id)
                self:saved().searchCategory = id
            end, category.id)
        end
    end)
    self.categoryDropdown:SetPoint("RIGHT", self.searchButton, "LEFT", -6, 0)
    status:SetPoint("RIGHT", self.categoryDropdown, "LEFT", -8, 0)

    local resize = CreateFrame("Button", nil, frame, "PanelResizeButtonTemplate")
    resize:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
    resize:Init(frame, Window.MIN_WIDTH, Window.MIN_HEIGHT, Window.MAX_WIDTH, Window.MAX_HEIGHT)
    resize:SetOnResizeStoppedCallback(function()
        self:savePlacement()
    end)
end

function Methods:searchCategory()
    local saved = self:saved().searchCategory
    return type(saved) == "number" and saved or Window.DEFAULT_SEARCH_CATEGORY
end

-- Places the list, headers and empty text for the current size.
function Methods:arrange()
    local frame, pad = self.frame, Window.PADDING
    local listWidth = frame:GetWidth() - pad * 2 - 20
    self.columns = Window.layout(listWidth)
    for key, header in pairs(self.headers) do
        local column = self.columns[key]
        header:ClearAllPoints()
        header:SetPoint("TOPLEFT", frame, "TOPLEFT", pad + column.x + 4, -(Window.LIST_TOP - 22))
        header:SetWidth(column.width)
    end
    self.scrollBox:ClearAllPoints()
    self.scrollBox:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, -Window.LIST_TOP)
    self.scrollBox:SetPoint("BOTTOMRIGHT", self.details, "TOPRIGHT", -20, 6)
    self.scrollBar:ClearAllPoints()
    self.scrollBar:SetPoint("TOPLEFT", self.scrollBox, "TOPRIGHT", 6, 0)
    self.scrollBar:SetPoint("BOTTOMLEFT", self.scrollBox, "BOTTOMRIGHT", 6, 0)
    self.detailsBody:SetWidth(math.max(1, self.details:GetWidth() - 34))
    self.detailsText:SetWidth(math.max(1, self.details:GetWidth() - 34))
    self.scrollBox:ForEachFrame(function(rowFrame)
        if rowFrame.cells then
            self:placeCells(rowFrame)
        end
    end)
end

function Methods:build()
    local frame = CreateFrame("Frame", Window.NAME, UIParent, "ButtonFrameTemplate")
    self.frame = frame
    frame:Hide()
    self.state = Model.restoreState(self:saved().filters)
    ButtonFrameTemplate_HidePortrait(frame)
    frame:SetTitle("PartyForge")
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:SetResizable(true)
    frame:SetClampedToScreen(true)
    frame:SetResizeBounds(Window.MIN_WIDTH, Window.MIN_HEIGHT, Window.MAX_WIDTH, Window.MAX_HEIGHT)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        self:savePlacement()
    end)
    frame.Inset:ClearAllPoints()
    frame.Inset:SetPoint("TOPLEFT", frame, "TOPLEFT", Window.PADDING - 4, -(Window.LIST_TOP - 24))
    frame.Inset:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(Window.PADDING - 4), 28)
    table.insert(UISpecialFrames, Window.NAME)
    self.deps.skin:apply("window", frame)
    self.deps.skin:apply("closeButton", frame.CloseButton)
    self.deps.skin:apply("inset", frame.Inset)

    self:buildFilters()
    self:buildHeaders()
    self:buildList()
    self:buildDetails()
    self:buildStatus()
    self:restorePlacement()
    self.searchBox:SetText(self.state.text)

    frame:SetScript("OnSizeChanged", function()
        self:arrange()
    end)
    frame:SetScript("OnShow", function()
        self:refresh()
    end)
    self:arrange()
    C_Timer.NewTicker(Window.TICK_SECONDS, function()
        self:tick()
    end)
end

function Methods:tick()
    if not self.frame:IsShown() then
        return
    end
    self.ticks = self.ticks + 1
    local store = self.deps.store()
    local revision = store and store:revision() or -1
    if revision ~= self.revision or self.ticks % Window.AGE_REFRESH_TICKS == 0 then
        self:refresh()
    else
        self:refreshSearchButton()
    end
end

function Methods:refreshSearchButton()
    local ok = self.deps.canSearch()
    self.searchButton:SetEnabled(ok == true)
end

function Methods:refreshFilters()
    local state, catalog = self.state, self.deps.catalog()
    for kind, button in pairs(self.kindButtons) do
        if kind == state.kind then
            button:LockHighlight()
        else
            button:UnlockHighlight()
        end
    end
    self.activityDropdown:OverrideText(Model.activityLabel(state, catalog))
    self.roleDropdown:OverrideText(state.role and Window.ROLE_LABELS[state.role] or "Any role")
    local shown = 0
    for _, origin in ipairs(Model.ORIGINS) do
        if state.origins[origin] then
            shown = shown + 1
        end
    end
    self.sourceDropdown:OverrideText(shown == #Model.ORIGINS and "All sources" or ("Sources: " .. shown))
    local level = self.deps.player().level
    self.fitsCheck.Text:SetText(level and ("Fits level " .. level) or "Fits my level")
    self.fitsCheck:SetChecked(state.fitsLevel)
    self.resetButton:SetEnabled(Model.isFiltered(state))
    local categories = self.deps.catalog():categories()
    local label = "Category"
    for _, category in ipairs(categories) do
        if category.id == self:searchCategory() then
            label = category.name
        end
    end
    self.categoryDropdown:OverrideText(label)
    for _, column in ipairs(Window.COLUMNS) do
        local text = column.label
        if column.sort and state.sort.column == column.sort then
            text = text .. (state.sort.descending and " v" or " ^")
        end
        self.headers[column.key].label:SetText(text)
    end
end

function Methods:showDetails(row)
    if not row then
        self.current = nil
        self.detailsHeading:SetText("Select a listing to see its details.")
        self.detailsText:SetText("")
        self.whisperButton:SetEnabled(false)
        self.inviteButton:SetEnabled(false)
        return
    end
    local details = Model.details(row, {
        player = self.deps.player(),
        isMe = self.deps.isMe,
        className = self.deps.className,
    })
    self.current = details
    self.detailsHeading:SetText(details.heading)
    local lines = { details.activities .. (details.activityGuessed and " (guessed from the post)" or "") }
    if details.levelRange then
        lines[#lines + 1] = details.levelRange
    end
    if details.title then
        lines[#lines + 1] = "Title: " .. details.title
    end
    for _, note in ipairs(details.notes) do
        lines[#lines + 1] = "Message: " .. note
    end
    for _, seen in ipairs(details.seen) do
        lines[#lines + 1] = Window.GREY .. "Seen: " .. seen .. "|r"
    end
    self.detailsText:SetText(table.concat(lines, "\n"))
    self.detailsBody:SetHeight(math.max(1, self.detailsText:GetStringHeight()))
    self.whisperButton:SetEnabled(details.whisper.enabled)
    self.inviteButton:SetEnabled(details.invite.enabled)
end

function Methods:select(key)
    self.selectedKey = key
    self:refresh()
end

function Methods:selectedRow()
    for _, row in ipairs(self.rows) do
        for _, listing in ipairs(row.listings) do
            if listing.key == self.selectedKey then
                return row
            end
        end
    end
    return nil
end

function Methods:refresh()
    if not self.frame then
        return
    end
    local store, deps = self.deps.store(), self.deps
    self.revision = store and store:revision() or -1
    local listings = store and store:list(Model.storeFilter(self.state, deps.player().level)) or {}
    self.rows = Model.rows(listings, self.state)
    local selected = self:selectedRow()
    self.selectedKey = selected and selected.key or nil
    self.scrollBox:SetDataProvider(CreateDataProvider(self.rows), ScrollBoxConstants.RetainScrollPosition)
    local total = store and store:size() or 0
    local sources = deps.sources()
    local empty = Model.emptyText(total, #self.rows, sources, deps.peerCount())
    self.emptyText:SetText(empty or "")
    self.emptyText:SetShown(empty ~= nil)
    self.statusText:SetText(Model.statusText(sources, deps.peerCount(), deps.now()))
    self:refreshFilters()
    self:refreshSearchButton()
    self:showDetails(selected)
end

function Methods:toggle()
    if not self.frame then
        self:build()
        self.frame:Show()
        return
    end
    self.frame:SetShown(not self.frame:IsShown())
end

function Methods:isShown()
    return self.frame ~= nil and self.frame:IsShown()
end
