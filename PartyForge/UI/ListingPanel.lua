local _, ns = ...

-- The browser's listing tab: the listing editor, with what is listed and where shown above it while
-- the player is listed, and below that the players asking to join a listed group. Edits are kept
-- while switching tabs; Cancel drops them. Posting and delisting go through OwnListing; requests
-- to join through JoinAsks.
local Panel = {
    STRIP_HEIGHT = 60,
    STRIP_GAP = 6,
    ASK_HEADER = 22,
    ASK_ROW = 26,
    MAX_ASK_ROWS = 5,
    LABEL_X = 16,
    CONTROL_X = 136,
    HEADING_Y = -14,
    FIRST_ROW_Y = -52,
    ROW_STEP = 38,
    ACTIVITY_WIDTH = 320,
    TITLE_WIDTH = 320,
    NOTE_WIDTH = 460,
    ROLE_STEP = 110,
    ROLE_GAP = 18,
    MAX_ACTIVITIES = 3,
    TITLE_LETTERS = 40,
    NOTE_LETTERS = 60,
    HELP_ICON = "Interface\\Common\\help-i",
    FOR_LEVEL = "For your level (%d)",
    NOTHING_FOR_LEVEL = "No dungeons or raids for your level",
    HELP_SIZE = 20,
    STRIP_FILL = { 0.1, 0.16, 0.07, 0.95 },
    STRIP_BORDER = { 0.33, 0.52, 0.18, 1 },
    GREEN = "|cffa8e07a",
    NOTE_HELP = {
        "Where your note shows",
        "OpenGroup and PartyForge users see your note.",
        "The game's Group Finder lists your activities and roles without it: the game doesn't let addons set its note.",
    },
    FINDER_TEXT = {
        pending = "Group Finder: posting...",
        listed = "Group Finder: listed",
        refused = "Group Finder: the game didn't allow it; list there from its own window",
        refusedRemove = "Group Finder: still listed; remove it from the game's own window",
        combatRemove = "Group Finder: still listed; click Delist again after combat",
        unavailable = "Group Finder: not available",
        noActivities = "Group Finder: needs an activity",
    },
}
ns.ListingPanel = Panel

local Model = ns.BrowserModel

local Methods = {}
Methods.__index = Methods

-- window: the BrowserWindow it belongs to. deps (the window's): ownListing() -> OwnListing|nil,
-- joinAsks() -> JoinAsks|nil, catalog(), now(), saved(), skin, className(classFile)
function Panel.new(window)
    return setmetatable({ window = window, deps = window.deps, shown = false, draft = Panel.emptyDraft() }, Methods)
end

function Panel.emptyDraft()
    return { activities = {}, title = "", note = "", roles = {} }
end

local function copyDraft(draft)
    local out = Panel.emptyDraft()
    if type(draft) ~= "table" then
        return out
    end
    for _, id in ipairs(type(draft.activities) == "table" and draft.activities or {}) do
        if type(id) == "number" and #out.activities < Panel.MAX_ACTIVITIES then
            out.activities[#out.activities + 1] = id
        end
    end
    out.title = type(draft.title) == "string" and draft.title or ""
    out.note = type(draft.note) == "string" and draft.note or ""
    for _, role in ipairs(Model.ROLES) do
        out.roles[role] = type(draft.roles) == "table" and draft.roles[role] == true or nil
    end
    return out
end
Panel.copyDraft = copyDraft

local function indexOf(list, value)
    for index, item in ipairs(list) do
        if item == value then
            return index
        end
    end
    return nil
end

-- Adds or removes an activity. Activities share one category, as in the game's Group Finder: one
-- from another category starts the choice over.
function Panel.toggleActivity(draft, id, catalog)
    local activities = draft.activities
    local at = indexOf(activities, id)
    if at then
        table.remove(activities, at)
        return
    end
    local chosen = catalog:get(id)
    local first = activities[1] and catalog:get(activities[1])
    if chosen and first and first.categoryID ~= chosen.categoryID then
        draft.activities = { id }
    elseif #activities < Panel.MAX_ACTIVITIES then
        activities[#activities + 1] = id
    end
end

function Panel.canAddActivity(draft, id, catalog)
    if indexOf(draft.activities, id) or #draft.activities < Panel.MAX_ACTIVITIES then
        return true
    end
    local chosen, first = catalog:get(id), catalog:get(draft.activities[1])
    return chosen ~= nil and first ~= nil and chosen.categoryID ~= first.categoryID
end

local function shortName(catalog, id)
    local activity = catalog:get(id)
    return activity and activity.shortName or catalog:name(id)
end

function Panel.activitiesText(activities, catalog)
    if #activities == 0 then
        return nil
    end
    local names = {}
    for index, id in ipairs(activities) do
        names[index] = shortName(catalog, id)
    end
    return table.concat(names, ", ")
end

local function roleIcons(need)
    local icons = {}
    for _, role in ipairs(Model.ROLES) do
        local bit = ns.Party[role:upper()]
        if need % (bit * 2) >= bit then
            icons[#icons + 1] = ns.BrowserWindow.roleIcon(role, 16)
        end
    end
    return table.concat(icons, " ")
end

-- The strip's lines: what is listed and where.
function Panel.stripText(status, catalog, now)
    local parts = {}
    local network = status.network
    if network then
        local what = network.title ~= "" and network.title or Panel.activitiesText(network.activities, catalog) or ""
        local label = network.kind == "player" and "Plays " or "Needs "
        parts[1] = Panel.GREEN .. "Listed:|r " .. what .. "  " .. label .. roleIcons(network.need)
        if network.reached > 0 then
            parts[2] = string.format(
                "OpenGroup: sent to %d %s, %s ago",
                network.reached,
                network.reached == 1 and "user" or "users",
                Model.ageText(now - (network.announcedAt or now))
            )
        else
            parts[2] = "OpenGroup: no users heard yet"
        end
    else
        parts[1] = Panel.GREEN .. "Listed|r in the game's Group Finder"
    end
    local finder = Panel.FINDER_TEXT[status.finder.result or ""]
    if finder then
        parts[#parts + 1] = finder
    end
    return table.concat(parts, "\n")
end

function Methods:own()
    return self.deps.ownListing()
end

local function label(parent, text, y)
    local fontString = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fontString:SetPoint("TOPLEFT", parent, "TOPLEFT", Panel.LABEL_X, y)
    fontString:SetText(text)
    return fontString
end

function Methods:editBox(parent, width, letters, onChange)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(width, 20)
    box:SetAutoFocus(false)
    box:SetMaxLetters(letters)
    box:HookScript("OnTextChanged", onChange)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    self.deps.skin:apply("editBox", box)
    local counter = parent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    counter:SetPoint("LEFT", box, "RIGHT", 10, 0)
    box.counter, box.letters = counter, letters
    return box
end

local function countLetters(text)
    local _, count = text:gsub("[^\128-\191]", "")
    return count
end

local function updateCounter(box)
    box.counter:SetText(string.format("%d/%d", countLetters(box:GetText() or ""), box.letters))
end

function Methods:activityEntry(menu, activity, catalog)
    local entry = menu:CreateCheckbox(ns.BrowserWindow.activityText(activity), function(id)
        return indexOf(self.draft.activities, id) ~= nil
    end, function(id)
        Panel.toggleActivity(self.draft, id, catalog)
        self:refreshEditor()
    end, activity.id)
    if not Panel.canAddActivity(self.draft, activity.id, catalog) then
        entry:SetEnabled(false)
        entry:SetTooltip(function(tooltip)
            tooltip:SetText("Up to three activities.")
        end)
    end
end

-- First the dungeons and raids for the player's level, then every activity by category.
function Methods:activityMenu(root)
    local catalog = self.deps.catalog()
    local level = self.deps.player().level
    local suitable = Model.suitableActivities(catalog, level)
    if level then
        local submenu = root:CreateButton(string.format(Panel.FOR_LEVEL, level))
        for _, id in ipairs(suitable) do
            self:activityEntry(submenu, catalog:get(id), catalog)
        end
        if #suitable == 0 then
            submenu:CreateButton(Panel.NOTHING_FOR_LEVEL):SetEnabled(false)
        end
    end
    for _, category in ipairs(Model.activityMenu(catalog)) do
        local submenu = root:CreateButton(category.name)
        for _, activity in ipairs(category.activities) do
            self:activityEntry(submenu, activity, catalog)
        end
    end
end

-- A row of role checkboxes, each with its icon and the player's name for the role, placed one after
-- another by text width. onClick(role, checked). Returns the row and the checks by role.
function Panel.roleRow(parent, onClick)
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(Panel.ROLE_STEP * #Model.ROLES, 26)
    local checks, previous = {}, nil
    for _, role in ipairs(Model.ROLES) do
        local check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
        check:SetSize(24, 24)
        if previous then
            check:SetPoint("LEFT", previous.name, "RIGHT", Panel.ROLE_GAP, 0)
        else
            check:SetPoint("LEFT", row, "LEFT", 0, 0)
        end
        check:SetMotionScriptsWhileDisabled(true)
        check:SetScript("OnClick", function(button)
            onClick(role, button:GetChecked() == true)
        end)
        local icon = row:CreateTexture(nil, "ARTWORK")
        icon:SetSize(20, 20)
        icon:SetPoint("LEFT", check, "RIGHT", 2, 0)
        icon:SetAtlas(ns.BrowserWindow.ROLE_ATLAS[role])
        local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        name:SetPoint("LEFT", icon, "RIGHT", 4, 0)
        name:SetText(ns.RoleNames.name(role))
        check.icon, check.name, check.role = icon, name, role
        checks[role], previous = check, check
    end
    return row, checks
end

-- Shows the player's current role names on a row from roleRow.
function Panel.refreshRoleNames(checks)
    for role, check in pairs(checks) do
        local name = ns.RoleNames.name(role)
        if check.name:GetText() ~= name then
            check.name:SetText(name)
        end
    end
end

function Methods:buildRoles(editor)
    self.roleRow, self.roleButtons = Panel.roleRow(editor, function(role, checked)
        self.draft.roles[role] = checked or nil
        self:refreshEditor()
    end)
end

function Methods:buildEditor()
    local window, frame = self.window, self.window.frame
    local editor = CreateFrame("Frame", nil, frame)
    editor:Hide()
    self.editor = editor
    self.heading = editor:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    self.heading:SetPoint("TOPLEFT", editor, "TOPLEFT", Panel.LABEL_X, Panel.HEADING_Y)

    self.labels = {
        activities = label(editor, "Activities", 0),
        roles = label(editor, "Roles I play", 0),
        title = label(editor, "Title", 0),
        note = label(editor, "Note", 0),
    }
    self.activityDropdown = CreateFrame("DropdownButton", nil, editor, "WowStyle1DropdownTemplate")
    self.activityDropdown:SetWidth(Panel.ACTIVITY_WIDTH)
    self.activityDropdown:SetupMenu(function(_, root)
        self:activityMenu(root)
    end)
    self.deps.skin:apply("dropdown", self.activityDropdown)
    self:buildRoles(editor)
    self.titleBox = self:editBox(editor, Panel.TITLE_WIDTH, Panel.TITLE_LETTERS, function(box)
        self.draft.title = box:GetText() or ""
        updateCounter(box)
        self:refreshPost()
    end)
    self.noteBox = self:editBox(editor, Panel.NOTE_WIDTH, Panel.NOTE_LETTERS, function(box)
        self.draft.note = box:GetText() or ""
        updateCounter(box)
        self:refreshPost()
    end)
    local help = CreateFrame("Button", nil, editor)
    help:SetSize(Panel.HELP_SIZE, Panel.HELP_SIZE)
    help:SetPoint("LEFT", self.noteBox.counter, "RIGHT", 6, 0)
    help:SetNormalTexture(Panel.HELP_ICON)
    ns.BrowserWindow.withTooltip(help, Panel.NOTE_HELP)
    self.noteHelp = help

    self.postButton = window:button(editor, "Post", 96, function()
        self:post()
    end, "primaryButton")
    ns.BrowserWindow.withTooltip(self.postButton, function()
        return { self:postTooltip() }
    end)
    self.cancelButton = window:button(editor, "Cancel", 80, function()
        self:cancel()
    end)
    ns.BrowserWindow.withTooltip(self.cancelButton, { "Drops your changes and goes back to Browse Groups." })
    self.cancelButton:SetPoint("LEFT", self.postButton, "RIGHT", 6, 0)
    self.hint = editor:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    self.hint:SetPoint("LEFT", self.cancelButton, "RIGHT", 12, 0)
end

-- Places the editor's rows; the roles row only for a solo player.
function Methods:layoutEditor(solo)
    local rows = { "activities", solo and "roles" or nil, "title", "note" }
    local controls = {
        activities = self.activityDropdown,
        roles = self.roleRow,
        title = self.titleBox,
        note = self.noteBox,
    }
    local y = Panel.FIRST_ROW_Y
    for _, key in ipairs(rows) do
        self.labels[key]:ClearAllPoints()
        self.labels[key]:SetPoint("TOPLEFT", self.editor, "TOPLEFT", Panel.LABEL_X, y - 4)
        local control = controls[key]
        control:ClearAllPoints()
        control:SetPoint("TOPLEFT", self.editor, "TOPLEFT", Panel.CONTROL_X + (key == "roles" and 0 or 6), y)
        y = y - Panel.ROW_STEP
    end
    self.labels.roles:SetShown(solo)
    self.roleRow:SetShown(solo)
    self.postButton:ClearAllPoints()
    self.postButton:SetPoint("TOPLEFT", self.editor, "TOPLEFT", Panel.CONTROL_X, y - 6)
end

function Methods:buildStrip()
    local strip = CreateFrame("Frame", nil, self.window.frame)
    strip:SetHeight(Panel.STRIP_HEIGHT)
    strip:Hide()
    ns.BrowserWindow.paintPanel(strip, Panel.STRIP_FILL, Panel.STRIP_BORDER)
    self.strip = strip
    self.delistButton = self.window:button(strip, "Delist", 70, function()
        local own = self:own()
        if own then
            own:delist()
        end
        self.window:refresh()
    end)
    self.delistButton:SetPoint("RIGHT", strip, "RIGHT", -8, ns.BrowserWindow.CARD_GAP / 2)
    local text = strip:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("LEFT", strip, "LEFT", 10, ns.BrowserWindow.CARD_GAP / 2)
    text:SetPoint("RIGHT", self.delistButton, "LEFT", -8, 0)
    text:SetJustifyH("LEFT")
    text:SetSpacing(3)
    self.stripText = text
end

function Methods:askRow(parent, index)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(Panel.ASK_ROW)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(Panel.ASK_HEADER + (index - 1) * Panel.ASK_ROW))
    row:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    row.dismiss = self.window:button(row, "Dismiss", 76, function()
        self:answer(row, "dismiss")
    end)
    row.dismiss:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.invite = self.window:button(row, "Invite", 70, function()
        self:answer(row, "invite")
    end)
    row.invite:SetPoint("RIGHT", row.dismiss, "LEFT", -4, 0)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("LEFT", row, "LEFT", 10, 0)
    row.text:SetPoint("RIGHT", row.invite, "LEFT", -8, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    return row
end

function Methods:buildAsks()
    local asks = CreateFrame("Frame", nil, self.window.frame)
    asks:Hide()
    self.asks = asks
    local heading = asks:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    heading:SetPoint("TOPLEFT", asks, "TOPLEFT", 10, -4)
    self.askHeading = heading
    self.askRows = {}
    for index = 1, Panel.MAX_ASK_ROWS do
        self.askRows[index] = self:askRow(asks, index)
    end
end

function Methods:build()
    self:buildStrip()
    self:buildAsks()
    self:buildEditor()
end

function Methods:waitingAsks()
    local asks = self.deps.joinAsks()
    return asks and asks:list() or {}
end

function Methods:askCount()
    return #self:waitingAsks()
end

function Methods:answer(row, action)
    local asks = self.deps.joinAsks()
    if asks and row.ask then
        asks[action](asks, row.ask.name)
    end
    self.window:refresh()
end

-- One line per request: name in class colour, level, class, roles, how long ago.
function Panel.askText(ask, className, now)
    local name = ns.BrowserWindow.classColored(ask.class, ns.Player.short(ask.name))
    local parts = { name, ns.BrowserWindow.GREY .. tostring(ask.level) .. "|r" }
    local class = ask.class and className(ask.class)
    if class then
        parts[#parts + 1] = class
    end
    parts[#parts + 1] = roleIcons(ask.need)
    parts[#parts + 1] = ns.BrowserWindow.GREY .. Model.ageText(now - ask.at) .. " ago|r"
    if ask.invitedAt then
        parts[#parts + 1] = Panel.GREEN .. "invited|r"
    end
    return table.concat(parts, "  ")
end

-- Shows the waiting requests; returns the height they take.
function Methods:refreshAsks(shown)
    local waiting = shown and self:waitingAsks() or {}
    self.asks:SetShown(#waiting > 0)
    if #waiting == 0 then
        for _, row in ipairs(self.askRows) do
            row.ask = nil
        end
        return 0
    end
    local extra = #waiting - Panel.MAX_ASK_ROWS
    self.askHeading:SetText(
        "Asking to join" .. (extra > 0 and (ns.BrowserWindow.GREY .. string.format("  (%d more)|r", extra)) or "")
    )
    local now = self.deps.now()
    for index, row in ipairs(self.askRows) do
        local ask = waiting[index]
        row.ask = ask
        row:SetShown(ask ~= nil)
        if ask then
            row.text:SetText(Panel.askText(ask, self.deps.className, now))
        end
    end
    return Panel.ASK_HEADER + math.min(#waiting, Panel.MAX_ASK_ROWS) * Panel.ASK_ROW + Panel.STRIP_GAP
end

function Methods:isListed()
    local own = self:own()
    return own ~= nil and own:isListed()
end

function Methods:currentDraft()
    local draft = copyDraft(self.draft)
    draft.title = self.titleBox:GetText() or ""
    draft.note = self.noteBox:GetText() or ""
    return draft
end

function Methods:postTooltip()
    local own = self:own()
    if not own then
        return "PartyForge is still starting."
    end
    local ok, reason = own:canPost(self:currentDraft())
    if not ok then
        return reason
    end
    return "Lists you on the OpenGroup network and in the game's Group Finder."
end

function Methods:refreshPost()
    local own = self:own()
    local ok = own ~= nil and own:canPost(self:currentDraft())
    self.postButton:SetEnabled(ok == true)
    self.postButton:SetText(self:isListed() and "Update" or "Post")
end

function Methods:refreshRoles()
    local own = self:own()
    for _, role in ipairs(Model.ROLES) do
        local check = self.roleButtons[role]
        local playable = own == nil or own:canPlay(role)
        check:SetEnabled(playable)
        check:SetChecked(playable and self.draft.roles[role] == true)
        check.icon:SetDesaturated(not playable)
        check.icon:SetAlpha(playable and 1 or 0.4)
        check.name:SetAlpha(playable and 1 or 0.4)
    end
end

function Methods:refreshEditor()
    if not self.shown then
        return
    end
    local own = self:own()
    local party = own and own:party()
    local solo = party == nil or party.size <= 1
    self.heading:SetText(
        solo and "Looking for a group"
            or string.format("Recruiting for your group (%d/%d)", party.size, ns.Party.MAX_SIZE)
    )
    self.hint:SetText(
        solo and "Your level and class are added automatically."
            or "Your party's size, classes, levels and open roles are added and kept up to date."
    )
    self:layoutEditor(solo)
    local catalog = self.deps.catalog()
    self.activityDropdown:OverrideText(Panel.activitiesText(self.draft.activities, catalog) or "Choose activities")
    self:refreshRoles()
    self:refreshPost()
end

-- Fills the editor with the last draft, or what is listed now, unless it still holds unposted edits.
function Methods:open()
    if self.loaded then
        return
    end
    self.loaded = true
    local saved = self.deps.saved().draft
    self.draft = copyDraft(saved)
    local network = self:own() and self:own():status().network
    if network and not saved then
        self.draft.activities = copyDraft({ activities = network.activities }).activities
        self.draft.title, self.draft.note = network.title, network.note
    end
    self.titleBox:SetText(self.draft.title)
    self.noteBox:SetText(self.draft.note)
    updateCounter(self.titleBox)
    updateCounter(self.noteBox)
end

function Methods:cancel()
    self.loaded = false
    self.window:selectTab(ns.BrowserWindow.BROWSE_TAB)
end

function Methods:post()
    local own = self:own()
    if not own then
        return
    end
    local draft = self:currentDraft()
    if own:post(draft) then
        self.deps.saved().draft = draft
        self.titleBox:ClearFocus()
        self.noteBox:ClearFocus()
        self.window:refresh()
    end
end

-- shown: whether the listing tab is the one open.
function Methods:refresh(shown)
    self.shown = shown
    local listed = shown and self:isListed()
    self.editor:SetShown(shown)
    self.strip:SetShown(listed)
    local asksHeight = self:refreshAsks(shown)
    if not shown then
        self.titleBox:ClearFocus()
        self.noteBox:ClearFocus()
        return
    end
    local offset = (listed and (Panel.STRIP_HEIGHT + Panel.STRIP_GAP) or 0) + asksHeight
    if offset ~= self.editorOffset then
        self:placeEditor(offset)
    end
    if listed then
        self.stripText:SetText(Panel.stripText(self:own():status(), self.deps.catalog(), self.deps.now()))
    end
    Panel.refreshRoleNames(self.roleButtons)
    self:refreshEditor()
end

-- The editor fills the tab below the strip and the requests to join, offset from the top.
function Methods:placeEditor(offset)
    local frame, area = self.window.frame, self.area
    local top = area.top + offset
    self.editorOffset = offset
    self.asks:ClearAllPoints()
    self.asks:SetPoint("TOPLEFT", frame, "TOPLEFT", area.left, -(area.top + Panel.STRIP_HEIGHT + Panel.STRIP_GAP))
    self.asks:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -area.right, -(top - Panel.STRIP_GAP))
    self.editor:ClearAllPoints()
    self.editor:SetPoint("TOPLEFT", frame, "TOPLEFT", area.left, -top)
    self.editor:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -area.right, area.bottom)
end

-- The listing tab's area within the window.
function Methods:arrange(left, top, right, bottom)
    local frame = self.window.frame
    self.area = { left = left, top = top, right = right, bottom = bottom }
    self.strip:ClearAllPoints()
    self.strip:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -top)
    self.strip:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -right, -top)
    self:placeEditor(self.editorOffset or 0)
end
