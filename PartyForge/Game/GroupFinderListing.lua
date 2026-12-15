local _, ns = ...

-- The player's listing in the game's own Group Finder, made with the same calls as the game's Post
-- button: activities only, since the game reads a listing's note from its own window. The game
-- wants a click for these, so list and unlist are only called from the player's Post and Delist
-- clicks, once each. Only a listing PartyForge made is ever taken down. A refusal arrives as
-- ADDON_ACTION_BLOCKED or ADDON_ACTION_FORBIDDEN naming PartyForge.
local Listing = {
    ADDON = "PartyForge",
    MAX_ACTIVITIES = 3,
    REFUSAL_WINDOW = 3,
    ANSWER_WINDOW = 10,
}
ns.GroupFinderListing = Listing

local Methods = {}
Methods.__index = Methods

-- deps: reader (Access reader over the game's globals); clock() -> seconds
function Listing.new(deps)
    return setmetatable({ deps = deps, ours = false, result = nil }, Methods)
end

function Methods:call(namespace, name, ...)
    return self.deps.reader:call(namespace, name, ...)
end

function Methods:hasEntry()
    return self:call("C_LFGList", "HasActiveEntryInfo").value == true
end

function Methods:inCombat()
    return self:call(nil, "InCombatLockdown").value == true
end

function Methods:available()
    local reader = self.deps.reader
    return reader:has("C_LFGList", "CreateListing")
        and reader:has("C_LFGList", "UpdateListing")
        and reader:has("C_LFGList", "HasActiveEntryInfo")
end

local function sameRoles(have, want)
    return type(have) == "table"
        and (not have.tank) == not want.tank
        and (not have.healer) == not want.healer
        and (not have.dps) == not want.dps
end

-- Solo players are listed with the roles saved in the game's Group Finder.
function Methods:applyRoles(roles)
    local want = { tank = roles.tank == true, healer = roles.healer == true, dps = roles.damage == true }
    if not sameRoles(self:call("C_LFGListRoles", "GetRoles").value, want) then
        self:call("C_LFGListRoles", "SetRoles", want)
    end
end

-- From the Post click. activities: up to MAX_ACTIVITIES Group Finder activity ids; roles: { tank,
-- healer, damage } for a solo player, nil for a group. Returns "sent", or why nothing was sent:
-- "unavailable", "combat", "noActivities".
function Methods:list(activities, roles)
    if not self:available() then
        self.result = "unavailable"
        return self.result
    end
    if self:inCombat() then
        self.result = "combat"
        return self.result
    end
    if #activities == 0 then
        self.result = "noActivities"
        return self.result
    end
    if roles then
        self:applyRoles(roles)
    end
    local update = self:hasEntry()
    self.pending = { at = self.deps.clock(), action = update and "update" or "create", wasOurs = self.ours }
    self.ours = true
    self.result = "pending"
    local data = { activityIDs = activities, newPlayerFriendly = false }
    self:call("C_LFGList", update and "UpdateListing" or "CreateListing", data)
    return "sent"
end

-- From the Delist click. Returns "sent", or why nothing was sent: "notOurs", "combat".
function Methods:unlist()
    if not self.ours or not self:hasEntry() then
        self.ours = false
        self.result = nil
        return "notOurs"
    end
    if self:inCombat() then
        self.result = "combatRemove"
        return "combat"
    end
    self.pending = { at = self.deps.clock(), action = "remove" }
    self.ours = false
    self.result = nil
    self:call("C_LFGList", "RemoveListing")
    return "sent"
end

function Methods:pendingWithin(seconds)
    local pending = self.pending
    return pending ~= nil and self.deps.clock() - pending.at <= seconds
end

-- LFG_LIST_ACTIVE_ENTRY_UPDATE
function Methods:onEntryUpdate()
    local listed = self:hasEntry()
    if self:pendingWithin(Listing.ANSWER_WINDOW) and self.pending.action ~= "remove" and listed then
        self.result = "listed"
    end
    if not listed then
        self.ours = false
        if self.result == "listed" or self.result == "pending" then
            self.result = nil
        end
    end
    self.pending = nil
end

-- ADDON_ACTION_BLOCKED and ADDON_ACTION_FORBIDDEN
function Methods:onRefused(addon)
    if addon ~= Listing.ADDON or not self:pendingWithin(Listing.REFUSAL_WINDOW) then
        return false
    end
    if self.pending.action == "remove" then
        self.ours = true
        self.result = "refusedRemove"
    else
        self.ours = self.pending.wasOurs
        self.result = "refused"
    end
    self.pending = nil
    return true
end

-- result: nil, "pending", "listed", "refused", "refusedRemove", "combat", "combatRemove",
-- "unavailable" or "noActivities"; listed: the game has an active listing for the player.
function Methods:status()
    return { result = self.result, listed = self:hasEntry(), ours = self.ours }
end
