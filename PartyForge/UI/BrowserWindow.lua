local _, ns = ...

-- The Party Finder browser. Two tabs, as in the game's Group Finder: Browse Groups, with filters and
-- the Group Finder search on top and Groups and Players sections of listing cards, and the player's
-- own listing (ListingPanel). The sources' status shows at the bottom of both. Hovering a card shows
-- its details beside the window. Built on first open from the game's own templates; what it shows
-- comes from BrowserModel.
local Window = {
    NAME = "PartyForgeBrowserFrame",
    WIDTH = 860,
    HEIGHT = 600,
    MIN_WIDTH = 820,
    MIN_HEIGHT = 420,
    MAX_WIDTH = 1600,
    MAX_HEIGHT = 1200,
    PADDING = 12,
    GAP = 6,
    TOP_ROW_Y = -32,
    SECOND_ROW_Y = -60,
    LIST_TOP = 90,
    PAGE_TOP = 30,
    LIST_BOTTOM = 30,
    SEARCH_BOX_MIN_WIDTH = 120,
    CARD_HEIGHT = 66,
    CARD_GAP = 4,
    HEADER_HEIGHT = 26,
    TICK_SECONDS = 1,
    AGE_REFRESH_TICKS = 5,
    DEFAULT_SEARCH_CATEGORY = 2,
    MAX_OFFSET = 4000,
    ROLE_ATLAS = {
        tank = "groupfinder-icon-role-large-tank",
        healer = "groupfinder-icon-role-large-heal",
        damage = "groupfinder-icon-role-large-dps",
    },
    BADGE_COLORS = { GF = "|cff66b3ff", OG = "|cff4fe04f", Chat = "|cffffb84d", Shard = "|cffc080ff" },
    GREY = "|cff9d9d9d",
    SOFT = "|cffc8c8c8",
    GOLD = "|cffffd100",
    COLORS = {
        card = { 0.13, 0.10, 0.07, 0.92 },
        cardBorder = { 0.42, 0.33, 0.18, 1 },
        cardHover = { 0.9, 0.72, 0.32, 1 },
        header = { 0.36, 0.22, 0.04, 0.95 },
        headerBorder = { 0.75, 0.58, 0.2, 1 },
    },
    HEADER_ACCENT_WIDTH = 3,
    SETTINGS_ICON = "GM-icon-settings",
    SETTINGS_SIZE = 18,
    SECOND_BUTTON_WIDTH = 92,
    BROWSE_TAB = 1,
    LISTING_TAB = 2,
    QUEUE_TAB = 3,
    SETTINGS_TAB = 4,
    TAB_LABELS = { "Browse Groups", "Create Listing", "Dungeon Finder", "Settings" },
    EDIT_LISTING_LABEL = "Edit Listing",
}
ns.BrowserWindow = Window

local Model = ns.BrowserModel

-- An activity's menu text: its name and, in grey, its suggested levels.
function Window.activityText(activity)
    local levels = Model.levelText(activity)
    return levels and (activity.name .. "  " .. Window.GREY .. levels .. "|r") or activity.name
end

local Methods = {}
Methods.__index = Methods

-- deps:
--   store() -> DiscoveryStore|nil; sources() -> table|nil; peerCount() -> number; catalog() -> Catalog
--   player() -> { name, level, className }; isMe(name); className(classFile) -> string|nil; now()
--   saved() -> table kept between sessions; skin (Skin); scale() -> window scale
--   sourceOn(origin) -> whether the player has that source turned on in settings
--   canSearch() -> ok, reason; search(categoryID); whisper(name, text); invite(name)
--   preferences() -> Preferences|nil; looks(); knownPeerCount(); forgetPeers(); confirm(request); reload()
--   whisperTemplate(kind) -> the wording for a whisper (WhisperTemplate)
--   ownListing() -> OwnListing|nil; joinAsks() -> JoinAsks|nil
--   queue() -> { join(ids, roles), leave(), status(), matcher() } (the Dungeon Finder queue)
function Window.new(deps)
    return setmetatable({ deps = deps, rows = {}, ticks = 0, revision = -1, tab = Window.BROWSE_TAB }, Methods)
end

function Methods:saved()
    return self.deps.saved()
end

-- Card and header colours: the look's own, or the window's.
function Methods:colors()
    return self.deps.skin:palette() or Window.COLORS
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

-- kind: the Skin kind, "button" unless given.
function Methods:button(parent, text, width, onClick, kind)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 22)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    button:SetMotionScriptsWhileDisabled(true)
    self.deps.skin:apply(kind or "button", button)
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
        if type(lines) == "function" then
            showTooltip(self, lines())
        else
            showTooltip(self, lines)
        end
    end)
    widget:SetScript("OnLeave", hideTooltip)
end

Window.withTooltip = withTooltip

function Methods:dropdown(width, generator)
    local dropdown = CreateFrame("DropdownButton", nil, self.browsePage, "WowStyle1DropdownTemplate")
    dropdown:SetWidth(width)
    dropdown:SetupMenu(generator)
    self.deps.skin:apply("dropdown", dropdown)
    return dropdown
end

-- A flat fill with a one-pixel border, drawn with the frame's own textures, leaving the list's gap
-- free at the bottom.
local function paintPanel(frame, fill, border)
    local gap = Window.CARD_GAP
    local background = frame:CreateTexture(nil, "BACKGROUND")
    background:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    background:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, gap)
    background:SetColorTexture(unpack(fill))
    local edges = {}
    for index, points in ipairs({
        { "TOPLEFT", "TOPRIGHT" },
        { "BOTTOMLEFT", "BOTTOMRIGHT" },
        { "TOPLEFT", "BOTTOMLEFT" },
        { "TOPRIGHT", "BOTTOMRIGHT" },
    }) do
        local edge = frame:CreateTexture(nil, "BORDER")
        edge:SetPoint(points[1], frame, points[1], 0, points[1]:find("BOTTOM") and gap or 0)
        edge:SetPoint(points[2], frame, points[2], 0, points[2]:find("BOTTOM") and gap or 0)
        if index <= 2 then
            edge:SetHeight(1)
        else
            edge:SetWidth(1)
        end
        edge:SetColorTexture(unpack(border))
        edges[index] = edge
    end
    return edges
end

Window.paintPanel = paintPanel

local function colorEdges(edges, color)
    for _, edge in ipairs(edges) do
        edge:SetColorTexture(unpack(color))
    end
end

function Methods:buildFilters()
    local page, state = self.browsePage, self.state
    local search = CreateFrame("EditBox", nil, page, "SearchBoxTemplate")
    search:SetHeight(20)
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

    self.activityDropdown = self:dropdown(160, function(_, root)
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
                submenu:CreateCheckbox(Window.activityText(activity), function(id)
                    return Model.hasActivity(state, id)
                end, function(id)
                    Model.toggleActivity(state, id)
                    self:filtersChanged()
                end, activity.id)
            end
        end
    end)

    self.roleDropdown = self:dropdown(100, function(_, root)
        root:CreateRadio("Any role", function()
            return state.role == nil
        end, function()
            state.role = nil
            self:filtersChanged()
        end)
        for _, role in ipairs(Model.ROLES) do
            root:CreateRadio(ns.RoleNames.name(role), function(value)
                return state.role == value
            end, function(value)
                state.role = value
                self:filtersChanged()
            end, role)
        end
    end)

    self.sourceDropdown = self:dropdown(120, function(_, root)
        for _, origin in ipairs(Model.ORIGINS) do
            local entry = root:CreateCheckbox(Model.ORIGIN_NAMES[origin], function(value)
                return state.origins[value]
            end, function(value)
                state.origins[value] = not state.origins[value]
                self:filtersChanged()
            end, origin)
            if not self.deps.sourceOn(origin) then
                entry:SetEnabled(false)
                entry:SetTooltip(function(tooltip)
                    tooltip:SetText("Turned off in PartyForge settings.")
                end)
            end
        end
    end)

    self.resetButton = self:button(page, "Reset", 64, function()
        local collapsed = state.collapsed
        self.state = Model.defaultState()
        self.state.collapsed = collapsed
        state = self.state
        self.searchBox:SetText("")
        self:filtersChanged()
    end)

    self:buildSearch()

    self.sortDropdown = self:dropdown(160, function(_, root)
        for _, sort in ipairs(Model.SORTS) do
            root:CreateRadio(sort.label, function(column)
                return state.sort.column == column
            end, function(column)
                Model.setSort(state, column)
                self:filtersChanged()
            end, sort.column)
        end
    end)
    self.sortDropdown:SetPoint("TOPLEFT", self.frame, "TOPLEFT", Window.PADDING, Window.SECOND_ROW_Y)
end

-- The Group Finder search: a category and the button that runs it.
function Methods:buildSearch()
    self.categoryDropdown = self:dropdown(110, function(_, root)
        for _, category in ipairs(self.deps.catalog():categories()) do
            root:CreateRadio(category.name, function(id)
                return self:searchCategory() == id
            end, function(id)
                self:saved().searchCategory = id
            end, category.id)
        end
    end)
    self.searchButton = self:button(self.browsePage, "Search", 76, function()
        local ok = self.deps.canSearch()
        if ok then
            self.deps.search(self:searchCategory())
        end
    end, "primaryButton")
    withTooltip(self.searchButton, function()
        local ok, reason = self.deps.canSearch()
        return { ok and "Search the game's Group Finder in the chosen category." or reason }
    end)
end

function Methods:searchCategory()
    local saved = self:saved().searchCategory
    return type(saved) == "number" and saved or Window.DEFAULT_SEARCH_CATEGORY
end

-- One line, left to right: text search (taking the spare width), activity, role, sources, reset;
-- the Group Finder category and search button at the right end.
function Methods:arrangeTopRow()
    local frame, pad, gap, y = self.frame, Window.PADDING, Window.GAP, Window.TOP_ROW_Y
    local fixed = self.activityDropdown:GetWidth()
        + self.roleDropdown:GetWidth()
        + self.sourceDropdown:GetWidth()
        + self.resetButton:GetWidth()
        + self.categoryDropdown:GetWidth()
        + self.searchButton:GetWidth()
    local spare = frame:GetWidth() - pad * 2 - 6 - fixed - gap * 6 - 12
    self.searchBox:SetWidth(math.max(Window.SEARCH_BOX_MIN_WIDTH, spare))
    self.searchBox:ClearAllPoints()
    self.searchBox:SetPoint("TOPLEFT", frame, "TOPLEFT", pad + 6, y - 2)
    local previous = self.searchBox
    for _, widget in ipairs({ self.activityDropdown, self.roleDropdown, self.sourceDropdown, self.resetButton }) do
        widget:ClearAllPoints()
        widget:SetPoint("LEFT", previous, "RIGHT", gap, 0)
        previous = widget
    end
    self.searchButton:ClearAllPoints()
    self.searchButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -pad, y)
    self.categoryDropdown:ClearAllPoints()
    self.categoryDropdown:SetPoint("RIGHT", self.searchButton, "LEFT", -gap, 0)
end

local function roleIcon(role, size)
    return CreateAtlasMarkup(Window.ROLE_ATLAS[role], size, size)
end
Window.roleIcon = roleIcon

-- Members per role when known ("1 [tank] 1 [healer] 3 [damage]"), otherwise the roles needed or played.
local function rolesMarkup(row)
    if row.roleCounts then
        local parts = {}
        for _, role in ipairs(Model.ROLES) do
            parts[#parts + 1] = row.roleCounts[role] .. " " .. roleIcon(role, 18)
        end
        return table.concat(parts, "  ")
    end
    if row.rolesText == "?" then
        return Window.GREY .. "Roles ?|r"
    end
    local parts = {}
    for _, role in ipairs(row.roles) do
        parts[#parts + 1] = roleIcon(role, 18)
    end
    local label = row.section == "player" and "Plays " or "Needs "
    local text = Window.GREY .. label .. "|r" .. table.concat(parts, " ")
    if row.rolesUncertain then
        text = text .. Window.GREY .. " ?|r"
    end
    return text
end

local function classColored(classFile, text)
    local color = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    return color and color:WrapTextInColorCode(text) or text
end
Window.classColored = classColored

local function nameText(row)
    local name = classColored(row.classFile, row.name or "...")
    return row.level and (name .. Window.GREY .. " (" .. row.level .. ")|r") or name
end

local function badgeText(row)
    local parts = {}
    for index, badge in ipairs(row.badgeList) do
        local color = Window.BADGE_COLORS[badge] or Window.BADGE_COLORS.Shard
        parts[index] = color .. badge .. "|r"
    end
    return table.concat(parts, Window.GREY .. " + |r") .. Window.GREY .. "  ·  |r" .. row.ageText
end

local function footerText(row)
    if row.line then
        return Window.SOFT .. row.line .. "|r"
    end
    if row.zone then
        return Window.GREY .. "Leader zone: " .. row.zone .. "|r"
    end
    return ""
end

function Methods:context()
    local asks = self.deps.joinAsks()
    return {
        player = self.deps.player(),
        isMe = self.deps.isMe,
        className = self.deps.className,
        whisperTemplate = self.deps.whisperTemplate,
        canAsk = asks and function()
            return asks:canAsk()
        end,
        askedAt = asks and function(name)
            return asks:askedAt(name)
        end,
    }
end

-- The selected card's details, beside the window.
function Methods:showDetails(card)
    local row = card.row
    if not row then
        return
    end
    local details = Model.details(row, self:context())
    GameTooltip:SetOwner(card, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    GameTooltip:SetPoint("TOPLEFT", self.frame, "TOPRIGHT", 4, 0)
    GameTooltip:SetText(classColored(row.classFile, details.heading), 1, 1, 1, 1, true)
    for _, member in ipairs(details.members) do
        local role = member.role and (roleIcon(member.role, 14) .. " ") or ""
        local className = member.classFile and self.deps.className(member.classFile) or "Unknown class"
        GameTooltip:AddDoubleLine(
            role .. classColored(member.classFile, className),
            member.level and tostring(member.level) or "",
            1,
            1,
            1,
            0.8,
            0.8,
            0.8
        )
    end
    if row.roleCounts then
        local counts = row.roleCounts
        GameTooltip:AddLine(
            string.format(
                "%sMembers:|r %d (%d/%d/%d)",
                Window.GOLD,
                #details.members,
                counts.tank,
                counts.healer,
                counts.damage
            ),
            1,
            1,
            1
        )
    end
    if not row.roleCounts and #row.roles > 0 then
        local names = {}
        for index, role in ipairs(row.roles) do
            names[index] = roleIcon(role, 14) .. " " .. ns.RoleNames.name(role)
        end
        local label = row.section == "player" and "Queued as:" or "Needs:"
        GameTooltip:AddLine(Window.GOLD .. label .. "|r " .. table.concat(names, ", "), 1, 1, 1, true)
    end
    if details.title then
        GameTooltip:AddLine(details.title, 1, 1, 1, true)
    end
    for _, note in ipairs(details.notes) do
        GameTooltip:AddLine('"' .. note .. '"', 1, 1, 1, true)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(Window.GOLD .. "Activities|r", 1, 1, 1)
    GameTooltip:AddLine(
        "  " .. details.activities .. (details.activityGuessed and " (guessed from the post)" or ""),
        1,
        1,
        1,
        true
    )
    if details.levelRange then
        GameTooltip:AddLine("  " .. details.levelRange, 1, 1, 1)
    end
    if details.zone then
        GameTooltip:AddLine(Window.GOLD .. "Leader zone:|r " .. details.zone, 1, 1, 1)
    end
    GameTooltip:AddLine(" ")
    for _, seen in ipairs(details.seen) do
        GameTooltip:AddLine(seen, 0.62, 0.62, 0.62, true)
    end
    for _, hint in ipairs(Model.rowHints(row)) do
        GameTooltip:AddLine(hint, 1, 0.6, 0.2, true)
    end
    GameTooltip:Show()
end

-- The card's second button: Invite for players, Ask to join for OpenGroup groups.
local function secondAction(details, row)
    if details.ask then
        return "ask"
    end
    return row.section == "player" and "invite" or nil
end

function Methods:contact(card, action)
    local row = card.row
    if not row then
        return
    end
    local details = Model.details(row, self:context())
    if action == "second" then
        action = secondAction(details, row)
    end
    if action == "whisper" and details.whisper.enabled then
        self.deps.whisper(details.whisper.target, details.whisper.text)
    elseif action == "invite" and details.invite.enabled then
        self.deps.invite(details.invite.target)
    elseif action == "ask" and details.ask.enabled then
        local asks = self.deps.joinAsks()
        if asks and asks:ask(details.ask.target, details.ask.need) then
            self.deps.whisper(details.whisper.target, details.whisper.text)
        end
        self:refresh()
    end
end

function Methods:contactTooltip(card, action)
    local row = card.row
    if not row then
        return nil
    end
    local details = Model.details(row, self:context())
    if action == "second" then
        action = secondAction(details, row)
        if not action then
            return nil
        end
    end
    local entry = details[action]
    if entry.reason then
        return { entry.reason }
    end
    if action == "whisper" then
        return { "Opens a whisper you can edit; nothing is sent until you press Enter." }
    elseif action == "ask" then
        local lines = {
            "Sends the leader your class, level and roles through OpenGroup, and opens a whisper you can edit.",
        }
        if entry.askedAt then
            table.insert(
                lines,
                1,
                string.format("You asked %s ago; click to ask again.", Model.ageText(self.deps.now() - entry.askedAt))
            )
        end
        return lines
    end
    return { "Invites this player to your group." }
end

function Methods:createCard(card)
    local colors = self:colors()
    card:EnableMouse(true)
    card.edges = paintPanel(card, colors.card, colors.cardBorder)
    local function text(font, x, y)
        local fontString = card:CreateFontString(nil, "OVERLAY", font)
        fontString:SetPoint("TOPLEFT", card, "TOPLEFT", x, y)
        fontString:SetJustifyH("LEFT")
        fontString:SetWordWrap(false)
        return fontString
    end
    card.name = text("GameFontNormalLarge", 10, -7)
    card.activity = text("GameFontHighlight", 10, -28)
    card.footer = text("GameFontHighlightSmall", 10, -46)
    card.roles = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    card.roles:SetJustifyH("LEFT")
    card.size = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    card.badges = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    card.badges:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -10, 8 + Window.CARD_GAP)
    card.badges:SetJustifyH("RIGHT")

    card.whisper = self:button(card, "Whisper", 86, function()
        self:contact(card, "whisper")
    end)
    card.whisper:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -6)
    withTooltip(card.whisper, function()
        return self:contactTooltip(card, "whisper")
    end)
    card.invite = self:button(card, "Invite", Window.SECOND_BUTTON_WIDTH, function()
        self:contact(card, "second")
    end)
    card.invite:SetPoint("RIGHT", card.whisper, "LEFT", -4, 0)
    withTooltip(card.invite, function()
        return self:contactTooltip(card, "second")
    end)

    card.size:SetPoint("RIGHT", card.invite, "LEFT", -12, 0)
    card.roles:SetPoint("RIGHT", card.size, "LEFT", -14, 0)

    card:SetScript("OnEnter", function()
        colorEdges(card.edges, colors.cardHover)
        self:showDetails(card)
    end)
    card:SetScript("OnLeave", function()
        colorEdges(card.edges, colors.cardBorder)
        hideTooltip()
    end)
end

function Methods:initCard(card, row)
    if not card.edges then
        self:createCard(card)
    end
    card.row = row
    local width = self.scrollBox:GetWidth()
    card.name:SetText(nameText(row))
    card.activity:SetText(row.activity .. (row.activityGuessed and (Window.GREY .. " ?|r") or ""))
    card.footer:SetText(footerText(row))
    card.footer:SetWidth(math.max(80, width - 260))
    card.roles:SetText(rolesMarkup(row))
    card.size:SetText(row.size)
    card.badges:SetText(badgeText(row))
    local details = Model.details(row, self:context())
    local second = secondAction(details, row)
    card.invite:SetShown(second ~= nil)
    if second == "ask" then
        card.invite:SetText(details.ask.askedAt and "Asked" or "Ask to join")
        card.invite:SetEnabled(details.ask.enabled)
    elseif second == "invite" then
        card.invite:SetText("Invite")
        card.invite:SetEnabled(details.invite.enabled)
    end
    card.whisper:SetEnabled(details.whisper.enabled)
end

function Methods:initHeader(header, entry)
    local colors = self:colors()
    if not header.label then
        paintPanel(header, colors.header, colors.headerBorder)
        if colors.headerAccent then
            local accent = header:CreateTexture(nil, "ARTWORK")
            accent:SetPoint("TOPLEFT", header, "TOPLEFT", 0, 0)
            accent:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, Window.CARD_GAP)
            accent:SetWidth(Window.HEADER_ACCENT_WIDTH)
            accent:SetColorTexture(unpack(colors.headerAccent))
        end
        header.label = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        header.label:SetPoint("LEFT", header, "LEFT", 10, Window.CARD_GAP / 2)
        header.sign = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        header.sign:SetPoint("RIGHT", header, "RIGHT", -10, Window.CARD_GAP / 2)
        header:SetScript("OnClick", function(button)
            Model.toggleSection(self.state, button.entry.section)
            self:filtersChanged()
        end)
    end
    header.entry = entry
    header.label:SetText(colors.headerText and (colors.headerText .. entry.label .. "|r") or entry.label)
    header.sign:SetText(entry.collapsed and "+" or "-")
end

function Methods:buildList()
    local page = self.browsePage
    local scrollBox = CreateFrame("Frame", nil, page, "WowScrollBoxList")
    local scrollBar = CreateFrame("EventFrame", nil, page, "MinimalScrollBar")
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtentCalculator(function(_, entry)
        return entry.header and (Window.HEADER_HEIGHT + Window.CARD_GAP) or (Window.CARD_HEIGHT + Window.CARD_GAP)
    end)
    view:SetElementFactory(function(factory, entry)
        if entry.header then
            factory("Button", function(header, data)
                self:initHeader(header, data)
            end)
        else
            factory("Frame", function(card, data)
                self:initCard(card, data)
            end)
        end
    end)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
    self.deps.skin:apply("scrollBar", scrollBar)
    self.scrollBox, self.scrollBar = scrollBox, scrollBar

    local empty = page:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    empty:SetPoint("TOPLEFT", scrollBox, "TOPLEFT", 20, -24)
    empty:SetPoint("RIGHT", scrollBox, "RIGHT", -20, 0)
    empty:SetJustifyH("LEFT")
    self.emptyText = empty
end

function Methods:buildStatus()
    local frame, pad = self.frame, Window.PADDING
    local status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", pad, 10)
    status:SetPoint("RIGHT", frame, "RIGHT", -24, 0)
    status:SetJustifyH("LEFT")
    status:SetWordWrap(false)
    self.statusText = status

    local resize = CreateFrame("Button", nil, frame, "PanelResizeButtonTemplate")
    resize:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
    resize:Init(frame, Window.MIN_WIDTH, Window.MIN_HEIGHT, Window.MAX_WIDTH, Window.MAX_HEIGHT)
    resize:SetOnResizeStoppedCallback(function()
        self:savePlacement()
    end)
end

-- Tabs along the bottom edge, as on the game's own windows.
function Methods:buildTabs()
    local frame = self.frame
    self.tabs = {}
    for id, text in ipairs(Window.TAB_LABELS) do
        local tab = CreateFrame("Button", Window.NAME .. "Tab" .. id, frame, "PanelTabButtonTemplate")
        tab:SetID(id)
        tab:SetText(text)
        tab:SetScript("OnClick", function()
            self:selectTab(id)
        end)
        self.deps.skin:apply("tab", tab)
        self.tabs[id] = tab
    end
    self.tabs[1]:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 11, 2)
    PanelTemplates_SetNumTabs(frame, #self.tabs)
    PanelTemplates_SetTab(frame, self.tab)
end

function Methods:selectTab(id)
    self.tab = id
    PanelTemplates_SetTab(self.frame, id)
    if id == Window.LISTING_TAB then
        self.listing:open()
    end
    self:arrange()
    self:refresh()
end

function Methods:refreshTabs()
    local label = self.listing:isListed() and Window.EDIT_LISTING_LABEL or Window.TAB_LABELS[Window.LISTING_TAB]
    local waiting = self.listing:askCount()
    if waiting > 0 then
        label = string.format("%s (%d)", label, waiting)
    end
    local tab = self.tabs[Window.LISTING_TAB]
    if tab:GetText() ~= label then
        tab:SetText(label)
        PanelTemplates_TabResize(tab, 0)
    end
end

-- Places the top row, the list and the listing tab's parts for the current size.
function Methods:arrange()
    local frame, pad = self.frame, Window.PADDING
    local top = self.tab == Window.BROWSE_TAB and Window.LIST_TOP or Window.PAGE_TOP
    frame.Inset:ClearAllPoints()
    frame.Inset:SetPoint("TOPLEFT", frame, "TOPLEFT", pad - 4, -(top - 4))
    frame.Inset:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(pad - 4), Window.LIST_BOTTOM - 4)
    self:arrangeTopRow()
    self.listing:arrange(pad, Window.PAGE_TOP, pad + 16, Window.LIST_BOTTOM)
    self.settings:arrange(pad, Window.PAGE_TOP, pad, Window.LIST_BOTTOM)
    self.queue:arrange(pad, Window.PAGE_TOP, pad, Window.LIST_BOTTOM)
    self.scrollBox:ClearAllPoints()
    self.scrollBox:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, -Window.LIST_TOP)
    self.scrollBox:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(pad + 16), Window.LIST_BOTTOM)
    self.scrollBar:ClearAllPoints()
    self.scrollBar:SetPoint("TOPLEFT", self.scrollBox, "TOPRIGHT", 6, 0)
    self.scrollBar:SetPoint("BOTTOMLEFT", self.scrollBox, "BOTTOMRIGHT", 6, 0)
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
    table.insert(UISpecialFrames, Window.NAME)
    self.deps.skin:apply("window", frame)
    self.deps.skin:apply("closeButton", frame.CloseButton)
    self.deps.skin:apply("inset", frame.Inset)
    self:buildSettingsButton()
    self:applyScale()

    self.browsePage = CreateFrame("Frame", nil, frame)
    self.browsePage:SetAllPoints(frame)
    self.listing = ns.ListingPanel.new(self)
    self.settings = ns.SettingsPanel.new(self)
    self.queue = ns.QueuePanel.new(self)
    self:buildFilters()
    self:buildList()
    self.listing:build()
    self.settings:build()
    self.queue:build()
    self:buildStatus()
    self:buildTabs()
    self:restorePlacement()
    self.searchBox:SetText(self.state.text)

    frame:SetScript("OnSizeChanged", function()
        self:arrange()
        self:refresh()
    end)
    frame:SetScript("OnShow", function()
        self:selectTab(Window.BROWSE_TAB)
    end)
    self:arrange()
    C_Timer.NewTicker(Window.TICK_SECONDS, function()
        self:tick()
    end)
end

-- Shares the close button's frame level so the template's title bar art never covers it.
function Methods:buildSettingsButton()
    local gear = CreateFrame("Button", nil, self.frame)
    gear:SetSize(Window.SETTINGS_SIZE, Window.SETTINGS_SIZE)
    gear:SetPoint("RIGHT", self.frame.CloseButton, "LEFT", -2, 0)
    gear:SetFrameLevel(self.frame.CloseButton:GetFrameLevel())
    gear:SetNormalAtlas(Window.SETTINGS_ICON)
    gear:SetHighlightAtlas(Window.SETTINGS_ICON, "ADD")
    gear:SetScript("OnClick", function()
        self:selectTab(self.tab == Window.SETTINGS_TAB and Window.BROWSE_TAB or Window.SETTINGS_TAB)
    end)
    withTooltip(gear, { "PartyForge settings" })
    self.settingsButton = gear
end

function Methods:applyScale()
    if self.frame then
        self.frame:SetScale(self.deps.scale())
    end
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
        if self.tab == Window.QUEUE_TAB then
            self.queue:refresh(true)
        end
    end
end

function Methods:refreshSearchButton()
    local ok = self.deps.canSearch()
    self.searchButton:SetEnabled(ok == true)
end

function Methods:refreshFilters()
    local state, catalog = self.state, self.deps.catalog()
    self.activityDropdown:OverrideText(Model.activityLabel(state, catalog))
    self.roleDropdown:OverrideText(state.role and ns.RoleNames.name(state.role) or "Any role")
    local shown = 0
    for _, origin in ipairs(Model.ORIGINS) do
        if state.origins[origin] then
            shown = shown + 1
        end
    end
    self.sourceDropdown:OverrideText(shown == #Model.ORIGINS and "All sources" or ("Sources: " .. shown))
    self.sortDropdown:OverrideText("Sort: " .. Model.sortLabel(state))
    self.resetButton:SetEnabled(Model.isFiltered(state))
    local label = "Category"
    for _, category in ipairs(catalog:categories()) do
        if category.id == self:searchCategory() then
            label = category.name
        end
    end
    self.categoryDropdown:OverrideText(label)
end

function Methods:refresh()
    if not self.frame then
        return
    end
    local store, deps = self.deps.store(), self.deps
    self.revision = store and store:revision() or -1
    local listings = store and store:list(Model.storeFilter(self.state)) or {}
    self.rows = Model.rows(listings, self.state)
    self.scrollBox:SetDataProvider(
        CreateDataProvider(Model.entries(self.rows, self.state)),
        ScrollBoxConstants.RetainScrollPosition
    )
    local total = store and store:size() or 0
    local sources = deps.sources()
    local empty = Model.emptyText(total, #self.rows, sources, deps.peerCount())
    self.browsePage:SetShown(self.tab == Window.BROWSE_TAB)
    self.listing:refresh(self.tab == Window.LISTING_TAB)
    self.settings:refresh(self.tab == Window.SETTINGS_TAB)
    self.queue:refresh(self.tab == Window.QUEUE_TAB)
    self:refreshTabs()
    self.emptyText:SetText(empty or "")
    self.emptyText:SetShown(empty ~= nil)
    self.statusText:SetText(Model.statusText(sources, deps.peerCount(), deps.now()))
    self:refreshFilters()
    self:refreshSearchButton()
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

function Methods:showQueue()
    if not self.frame then
        self:build()
    end
    self.frame:Show()
    self:selectTab(Window.QUEUE_TAB)
end

function Methods:showSettings()
    if not self.frame then
        self:build()
    end
    self.frame:Show()
    self:selectTab(Window.SETTINGS_TAB)
end
