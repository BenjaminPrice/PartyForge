local _, ns = ...

-- The browser's Dungeon Finder tab. Before joining: the player's roles and the five-player dungeons,
-- for their level or all, then Join Queue. While queued: what for and as what, how long, the
-- PartyForge players heard in the queue by role, and Leave Queue. The choice is kept between sessions.
local Panel = {
    LABEL_WIDTH = 110,
    ROW_HEIGHT = 24,
    LIST_TOP = 74,
    FOOTER = 40,
    LEVEL_RIGHT = 12,
    BUTTON_WIDTH = 140,
    SHOW_WIDTH = 200,
    LINE_STEP = 24,
    FOR_LEVEL = "For your level (%d)",
    ALL = "All dungeons",
    NONE_FOR_LEVEL = "No five-player dungeon suits your level. Choose All dungeons to see them all.",
    NO_ESTIMATE = "No wait estimate: PartyForge only sees the players it hears.",
    FOUND = "A group has been found. Answer the ready prompt.",
}
ns.QueuePanel = Panel

local Model = ns.BrowserModel
local ListingPanel = ns.ListingPanel

local Methods = {}
Methods.__index = Methods

-- window: the BrowserWindow it belongs to. deps (the window's): queue() -> { join(ids, roles) -> ok,
-- reason; leave(); status() -> status or nil; matcher() -> QueueMatcher or nil }, catalog(), player(),
-- ownListing(), saved(), skin
function Panel.new(window)
    return setmetatable({ window = window, deps = window.deps }, Methods)
end

-- The saved choice: { roles = { tank, healer, damage }, activities = { [id] = true }, showAll }.
function Panel.choice(saved)
    local choice = type(saved.queue) == "table" and saved.queue or {}
    choice.roles = type(choice.roles) == "table" and choice.roles or {}
    choice.activities = type(choice.activities) == "table" and choice.activities or {}
    choice.showAll = choice.showAll == true
    saved.queue = choice
    return choice
end

-- The dungeons the queue takes, by level then name; only those for the level unless showAll.
function Panel.dungeons(catalog, level, showAll)
    local suits = {}
    for _, id in ipairs(Model.suitableActivities(catalog, level)) do
        suits[id] = true
    end
    local out = {}
    for _, activity in ipairs(catalog:list("dungeon")) do
        if ns.Composer.queueable(catalog, activity.id) and (showAll or suits[activity.id]) then
            out[#out + 1] = activity
        end
    end
    return out
end

-- Chosen activity ids the queue takes, sorted.
function Panel.chosenIds(choice, catalog)
    local ids = {}
    for id, on in pairs(choice.activities) do
        if on and ns.Composer.queueable(catalog, id) then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    return ids
end

function Panel.waitText(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    return string.format("Waiting %d:%02d", math.floor(seconds / 60), seconds % 60)
end

local QUEUE_ROLE = { tank = "tank", healer = "healer", dps = "damage" }

-- "Tank, Damage" in the player's role names, from the queue's roles.
function Panel.rolesText(roles)
    local names = {}
    for _, role in ipairs({ "tank", "healer", "dps" }) do
        if roles and roles[role] then
            names[#names + 1] = ns.RoleNames.name(role)
        end
    end
    return table.concat(names, ", ")
end

-- "2 Tank · 1 Healer · 4 Damage": how many heard players can play each role.
function Panel.heardText(entries)
    local counts = { tank = 0, healer = 0, dps = 0 }
    for _, entry in ipairs(entries) do
        for _, member in ipairs(entry.members) do
            for role in pairs(counts) do
                if member.roles[role] then
                    counts[role] = counts[role] + 1
                end
            end
        end
    end
    local parts = {}
    for _, role in ipairs({ "tank", "healer", "dps" }) do
        parts[#parts + 1] = string.format("%d %s", counts[role], ns.RoleNames.name(QUEUE_ROLE[role]))
    end
    return table.concat(parts, " · ")
end

local function text(parent, font)
    local fontString = parent:CreateFontString(nil, "OVERLAY", font)
    fontString:SetJustifyH("LEFT")
    return fontString
end

function Methods:choice()
    return Panel.choice(self.deps.saved())
end

function Methods:buildChoice(page)
    local setup = CreateFrame("Frame", nil, page)
    setup:SetAllPoints(page)
    self.setup = setup
    local rolesLabel = text(setup, "GameFontNormal")
    rolesLabel:SetPoint("TOPLEFT", setup, "TOPLEFT", 8, -6)
    rolesLabel:SetText("Your roles")
    local row, checks = ListingPanel.roleRow(setup, function(role, checked)
        self:choice().roles[role] = checked or nil
        self:refresh(true)
    end)
    row:SetPoint("TOPLEFT", setup, "TOPLEFT", Panel.LABEL_WIDTH, 0)
    self.roleChecks = checks

    local dungeons = text(setup, "GameFontNormal")
    dungeons:SetPoint("TOPLEFT", setup, "TOPLEFT", 8, -42)
    dungeons:SetText("Dungeons")
    self.showDropdown = CreateFrame("DropdownButton", nil, setup, "WowStyle1DropdownTemplate")
    self.showDropdown:SetWidth(Panel.SHOW_WIDTH)
    self.showDropdown:SetPoint("TOPLEFT", setup, "TOPLEFT", Panel.LABEL_WIDTH, -36)
    self.showDropdown:SetupMenu(function(_, root)
        self:showMenu(root)
    end)
    self.deps.skin:apply("dropdown", self.showDropdown)

    self:buildList(setup)

    self.countText = text(setup, "GameFontHighlight")
    self.countText:SetPoint("BOTTOMLEFT", setup, "BOTTOMLEFT", 8, 12)
    self.joinButton = self.window:button(setup, "Join Queue", Panel.BUTTON_WIDTH, function()
        self:join()
    end)
    self.joinButton:SetPoint("BOTTOMRIGHT", setup, "BOTTOMRIGHT", 0, 6)
    self.errorText = text(setup, "GameFontRedSmall")
    self.errorText:SetPoint("RIGHT", self.joinButton, "LEFT", -12, 0)
    self.emptyText = text(setup, "GameFontDisable")
    self.emptyText:SetPoint("TOPLEFT", setup, "TOPLEFT", 16, -(Panel.LIST_TOP + 8))
    self.emptyText:SetPoint("RIGHT", setup, "RIGHT", -16, 0)
    self.emptyText:SetText(Panel.NONE_FOR_LEVEL)
end

function Methods:showMenu(root)
    local level = self.deps.player().level
    if level then
        root:CreateRadio(string.format(Panel.FOR_LEVEL, level), function()
            return not self:choice().showAll
        end, function()
            self:choice().showAll = false
            self:refresh(true)
        end)
    end
    root:CreateRadio(Panel.ALL, function()
        return self:choice().showAll or not level
    end, function()
        self:choice().showAll = true
        self:refresh(true)
    end)
end

function Methods:initRow(row, activity)
    if not row.check then
        row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
        row.check:SetSize(24, 24)
        row.check:SetPoint("LEFT", row, "LEFT", 4, 0)
        row.name = text(row, "GameFontHighlight")
        row.name:SetPoint("LEFT", row.check, "RIGHT", 4, 0)
        row.levels = text(row, "GameFontDisable")
        row.levels:SetPoint("RIGHT", row, "RIGHT", -Panel.LEVEL_RIGHT, 0)
        row.check:SetScript("OnClick", function(button)
            self:choice().activities[button.activityID] = button:GetChecked() == true or nil
            self:refreshFooter()
        end)
    end
    row.check.activityID = activity.id
    row.check:SetChecked(self:choice().activities[activity.id] == true)
    row.name:SetText(activity.name)
    row.levels:SetText(Model.levelText(activity) or "")
end

function Methods:buildList(setup)
    local scrollBox = CreateFrame("Frame", nil, setup, "WowScrollBoxList")
    local scrollBar = CreateFrame("EventFrame", nil, setup, "MinimalScrollBar")
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtentCalculator(function()
        return Panel.ROW_HEIGHT
    end)
    view:SetElementFactory(function(factory)
        factory("Frame", function(row, activity)
            self:initRow(row, activity)
        end)
    end)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
    self.deps.skin:apply("scrollBar", scrollBar)
    scrollBox:SetPoint("TOPLEFT", setup, "TOPLEFT", 0, -Panel.LIST_TOP)
    scrollBox:SetPoint("BOTTOMRIGHT", setup, "BOTTOMRIGHT", -20, Panel.FOOTER)
    scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 6, 0)
    scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 6, 0)
    self.scrollBox = scrollBox
end

function Methods:buildQueued(page)
    local queued = CreateFrame("Frame", nil, page)
    queued:SetAllPoints(page)
    self.queued = queued
    self.lines = {}
    local fonts = { "GameFontNormalLarge", "GameFontHighlight", "GameFontHighlight", "GameFontHighlight" }
    fonts[5], fonts[6], fonts[7] = "GameFontHighlight", "GameFontDisableSmall", "GameFontGreen"
    for index, font in ipairs(fonts) do
        local line = text(queued, font)
        line:SetPoint("TOPLEFT", queued, "TOPLEFT", 8, -6 - (index - 1) * Panel.LINE_STEP)
        line:SetPoint("RIGHT", queued, "RIGHT", -8, 0)
        self.lines[index] = line
    end
    self.lines[4]:SetText("Other PartyForge players heard in the queue:")
    self.lines[6]:SetText(Panel.NO_ESTIMATE)
    self.leaveButton = self.window:button(queued, "Leave Queue", Panel.BUTTON_WIDTH, function()
        self.deps.queue().leave()
        self:refresh(true)
    end)
    self.leaveButton:SetPoint("BOTTOMRIGHT", queued, "BOTTOMRIGHT", 0, 6)
end

function Methods:build()
    local page = CreateFrame("Frame", nil, self.window.frame)
    page:Hide()
    self.page = page
    self:buildChoice(page)
    self:buildQueued(page)
end

-- The tab's area within the window.
function Methods:arrange(left, top, right, bottom)
    local frame = self.window.frame
    self.page:ClearAllPoints()
    self.page:SetPoint("TOPLEFT", frame, "TOPLEFT", left + 4, -(top + 4))
    self.page:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(right + 4), bottom)
end

function Methods:join()
    local choice, catalog = self:choice(), self.deps.catalog()
    local ok, reason = self.deps.queue().join(Panel.chosenIds(choice, catalog), choice.roles)
    self.error = not ok and reason or nil
    self:refresh(true)
end

function Methods:refreshFooter()
    local choice = self:choice()
    local ids = Panel.chosenIds(choice, self.deps.catalog())
    local own = self.deps.ownListing()
    local anyRole = false
    for role, on in pairs(choice.roles) do
        anyRole = anyRole or (on and (own == nil or own:canPlay(role)))
    end
    self.countText:SetText(#ids == 1 and "1 dungeon" or string.format("%d dungeons", #ids))
    self.joinButton:SetEnabled(anyRole and #ids > 0)
    self.errorText:SetText(self.error and ("Not queued: " .. self.error) or "")
end

function Methods:refreshChoice()
    local choice, catalog = self:choice(), self.deps.catalog()
    local own = self.deps.ownListing()
    ListingPanel.refreshRoleNames(self.roleChecks)
    for role, check in pairs(self.roleChecks) do
        local playable = own == nil or own:canPlay(role)
        check:SetEnabled(playable)
        check:SetChecked(playable and choice.roles[role] == true)
        check.icon:SetDesaturated(not playable)
        check.icon:SetAlpha(playable and 1 or 0.4)
        check.name:SetAlpha(playable and 1 or 0.4)
    end
    local level = self.deps.player().level
    local showAll = choice.showAll or not level
    self.showDropdown:OverrideText(showAll and Panel.ALL or string.format(Panel.FOR_LEVEL, level))
    local dungeons = Panel.dungeons(catalog, level, showAll)
    self.scrollBox:SetDataProvider(CreateDataProvider(dungeons), ScrollBoxConstants.RetainScrollPosition)
    self.emptyText:SetShown(#dungeons == 0)
    self:refreshFooter()
end

function Methods:refreshQueued(status)
    local catalog = self.deps.catalog()
    local names = {}
    for index, id in ipairs(status.activities or {}) do
        names[index] = catalog:name(id)
    end
    self.lines[1]:SetText("In the queue: " .. table.concat(names, ", "))
    self.lines[2]:SetText("As: " .. Panel.rolesText(status.roles))
    self.lines[3]:SetText(Panel.waitText(status.waited))
    self.lines[5]:SetText("   " .. Panel.heardText(status.entries))
    local matcher = self.deps.queue().matcher()
    self.lines[7]:SetText(matcher and matcher:isBusy() and Panel.FOUND or "")
end

-- shown: whether the Dungeon Finder tab is the one open.
function Methods:refresh(shown)
    self.page:SetShown(shown)
    if not shown then
        return
    end
    local status = self.deps.queue().status()
    local queued = status ~= nil and status.queued
    self.setup:SetShown(not queued)
    self.queued:SetShown(queued)
    if queued then
        self:refreshQueued(status)
    else
        self:refreshChoice()
    end
end
