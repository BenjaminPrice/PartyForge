local _, ns = ...

-- The Dungeon Finder's ready prompt and the forming group that follows, centred on screen. It shows the
-- dungeon, the player's role, the five players with who has joined, and the time left to answer.
-- Only the player's click answers; there is no close button until everyone has joined.
local Dialog = {
    NAME = "PartyForgeReadyDialog",
    TICK = 1,
    WIDTH = 360,
    HEIGHT = 330,
    ROW_STEP = 22,
    ROWS = 5,
    BUTTON_WIDTH = 120,
    BAR_HEIGHT = 14,
    BAR_TEXTURE = "Interface\\TargetingFrame\\UI-StatusBar",
    WAITING = "Waiting for the others to join...",
    COMPLETE = "Your group is complete. Have a good run!",
    STATES = { waiting = "Deciding...", joined = "Joined", vacant = "Finding a replacement..." },
    STATE_COLORS = { waiting = "|cffffd100", joined = "|cff20ff20", vacant = "|cffa0a0a0" },
}
ns.ReadyDialog = Dialog

local ATLAS_ROLE = { tank = "tank", healer = "healer", dps = "damage" }

local Methods = {}
Methods.__index = Methods

-- deps: matcher() -> QueueMatcher or nil; catalog(); skin; alert() plays the ready sound and
-- flashes the game's taskbar icon
function Dialog.new(deps)
    return setmetatable({ deps = deps }, Methods)
end

function Dialog.timeText(seconds)
    seconds = math.max(0, math.ceil(seconds or 0))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function roleText(role, size)
    return ns.BrowserWindow.roleIcon(ATLAS_ROLE[role], size) .. " " .. ns.RoleNames.name(role)
end

function Dialog.memberText(member)
    return ns.BrowserWindow.roleIcon(ATLAS_ROLE[member.role], 16) .. " " .. member.name
end

function Dialog.stateText(member)
    return Dialog.STATE_COLORS[member.state] .. Dialog.STATES[member.state] .. "|r"
end

-- The line under the roster for the view's phase.
function Dialog.message(view)
    if view.phase == "joined" then
        return Dialog.WAITING
    elseif view.phase == "complete" then
        return Dialog.COMPLETE
    elseif view.phase == "forming" and view.isLeader then
        return "Everyone joined. You lead this group: invite the others."
    elseif view.phase == "forming" then
        return string.format("Everyone joined. %s will invite you: accept the game's party invite.", view.leader)
    end
    return "Join to keep your place in this group. Declining leaves the queue."
end

function Dialog.missingText(view)
    if view.phase ~= "forming" or #view.missing == 0 then
        return ""
    end
    return "Not in your party yet: " .. table.concat(view.missing, ", ")
end

function Dialog.inviteText(count)
    return count == 1 and "Invite 1 player" or string.format("Invite %d players", count)
end

local function text(parent, font, justify)
    local fontString = parent:CreateFontString(nil, "OVERLAY", font)
    fontString:SetJustifyH(justify or "LEFT")
    return fontString
end

local function button(self, parent, label, kind, onClick)
    local made = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    made:SetSize(Dialog.BUTTON_WIDTH, 22)
    made:SetText(label)
    made:SetScript("OnClick", onClick)
    self.deps.skin:apply(kind, made)
    return made
end

function Methods:buildRows(frame)
    self.rows = {}
    for index = 1, Dialog.ROWS do
        local y = -94 - (index - 1) * Dialog.ROW_STEP
        local name = text(frame, "GameFontHighlight")
        name:SetPoint("TOPLEFT", frame, "TOPLEFT", 24, y)
        local state = text(frame, "GameFontHighlight", "RIGHT")
        state:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -24, y)
        self.rows[index] = { name = name, state = state }
    end
end

function Methods:buildButtons(frame)
    self.joinButton = button(self, frame, "Join", "primaryButton", function()
        self:respond(true)
    end)
    self.joinButton:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -6, 14)
    self.declineButton = button(self, frame, "Decline", "button", function()
        self:respond(false)
    end)
    self.declineButton:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 6, 14)
    self.inviteButton = button(self, frame, Dialog.inviteText(0), "primaryButton", function()
        self:withMatcher("inviteAll")
    end)
    self.inviteButton:SetPoint("BOTTOM", frame, "BOTTOM", 0, 14)
    self.doneButton = button(self, frame, "Close", "button", function()
        self:withMatcher("dismiss")
    end)
    self.doneButton:SetPoint("BOTTOM", frame, "BOTTOM", 0, 14)
end

function Methods:build()
    local frame = CreateFrame("Frame", Dialog.NAME, UIParent, "ButtonFrameTemplate")
    frame:Hide()
    ButtonFrameTemplate_HidePortrait(frame)
    frame:SetTitle("PartyForge Dungeon Finder")
    frame:SetSize(Dialog.WIDTH, Dialog.HEIGHT)
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame.CloseButton:SetScript("OnClick", function()
        self:withMatcher("dismiss")
    end)
    self.deps.skin:apply("window", frame)
    self.deps.skin:apply("closeButton", frame.CloseButton)

    self.headline = text(frame, "GameFontNormalLarge", "CENTER")
    self.headline:SetPoint("TOP", frame, "TOP", 0, -32)
    self.dungeon = text(frame, "GameFontHighlightLarge", "CENTER")
    self.dungeon:SetPoint("TOP", self.headline, "BOTTOM", 0, -6)
    self.role = text(frame, "GameFontHighlight", "CENTER")
    self.role:SetPoint("TOP", self.dungeon, "BOTTOM", 0, -6)
    self:buildRows(frame)

    self.bar = CreateFrame("StatusBar", nil, frame)
    self.bar:SetStatusBarTexture(Dialog.BAR_TEXTURE)
    self.bar:SetStatusBarColor(1, 0.82, 0)
    self.bar:SetMinMaxValues(0, ns.QueueMatcher.READY_SECONDS)
    self.bar:SetHeight(Dialog.BAR_HEIGHT)
    self.bar:SetPoint("TOPLEFT", frame, "TOPLEFT", 24, -212)
    self.bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -24, -212)
    self.timer = text(self.bar, "GameFontHighlightSmall", "CENTER")
    self.timer:SetPoint("CENTER", self.bar, "CENTER")

    self.message = text(frame, "GameFontHighlight", "CENTER")
    self.message:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, -236)
    self.message:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, -236)
    self.message:SetWordWrap(true)
    self.missing = text(frame, "GameFontDisableSmall", "CENTER")
    self.missing:SetPoint("TOPLEFT", self.message, "BOTTOMLEFT", 0, -6)
    self.missing:SetPoint("TOPRIGHT", self.message, "BOTTOMRIGHT", 0, -6)
    self.missing:SetWordWrap(true)
    self:buildButtons(frame)
    self.frame = frame
end

function Methods:withMatcher(method, ...)
    local matcher = self.deps.matcher()
    if matcher then
        matcher[method](matcher, ...)
    end
end

function Methods:respond(yes)
    self:withMatcher("respond", yes)
end

function Methods:isShown()
    return self.frame ~= nil and self.frame:IsShown()
end

function Methods:refreshRows(view)
    for index, row in ipairs(self.rows) do
        local member = view.roster and view.roster[index]
        row.name:SetText(member and Dialog.memberText(member) or "")
        row.state:SetText(member and Dialog.stateText(member) or "")
    end
end

function Methods:refreshControls(view)
    local prompt, forming = view.phase == "prompt", view.phase == "forming"
    local missing = forming and #view.missing or 0
    self.bar:SetShown(prompt)
    if prompt then
        self.bar:SetValue(view.secondsLeft)
        self.timer:SetText(Dialog.timeText(view.secondsLeft))
    end
    self.joinButton:SetShown(prompt)
    self.declineButton:SetShown(prompt)
    self.inviteButton:SetShown(forming and view.isLeader)
    self.inviteButton:SetText(Dialog.inviteText(missing))
    self.inviteButton:SetEnabled(missing > 0)
    self.doneButton:SetShown(view.phase == "complete")
    self.frame.CloseButton:SetShown(forming or view.phase == "complete")
end

function Methods:refreshView(view)
    local ready = view.phase == "prompt" or view.phase == "joined"
    self.headline:SetText(ready and "A group is ready" or "Your group")
    self.dungeon:SetText(self.deps.catalog():name(view.activity))
    self.role:SetText("Your role: " .. roleText(view.role, 16))
    self:refreshRows(view)
    self.message:SetText(Dialog.message(view))
    self.missing:SetText(Dialog.missingText(view))
    self:refreshControls(view)
end

-- Shows, updates or hides the dialog for the matcher's current view; a new prompt plays its alert.
function Methods:refresh()
    local matcher = self.deps.matcher()
    if not matcher then
        return
    end
    if not self.frame then
        self:build()
    end
    if matcher:takeAlert() then
        self.deps.alert()
    end
    local view = matcher:view()
    if not view then
        self.frame:Hide()
        return
    end
    self:refreshView(view)
    self.frame:Show()
end
