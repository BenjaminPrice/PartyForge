local _, ns = ...

-- The player's own listing: one Post click lists it on the OpenGroup network and in the game's
-- Group Finder, one Delist click takes both down. Solo players list the roles they play (only those
-- their class can play); a party leader lists the group, whose needed roles come from the party.
local OwnListing = {
    ROLES = { "tank", "healer", "damage" },
    MAX_ACTIVITIES = ns.GroupFinderListing.MAX_ACTIVITIES,
    REASONS = {
        openGroup = "OpenGroup is installed: post your listing in OpenGroup.",
        networkOff = "The OpenGroup network is turned off in PartyForge settings.",
        full = "Your group is full.",
        notLeader = "Only the group leader can post for the group.",
        combat = "You can post after combat.",
        nothing = "Choose an activity or write a title.",
        noRole = "Choose at least one role.",
    },
}
ns.OwnListing = OwnListing

local Party = ns.Party
local ROLE_BITS = { tank = Party.TANK, healer = Party.HEALER, damage = Party.DAMAGE }

local Methods = {}
Methods.__index = Methods

-- deps:
--   publisher (OpenGroupPublisher); finder (GroupFinderListing); party() -> Party.read()
--   classRoles() -> { tank, healer, damage } or nil when unknown; passive() -> OpenGroup is loaded
--   networkOn() -> the OpenGroup network is on in settings; inCombat(); catalog() -> Catalog
function OwnListing.new(deps)
    return setmetatable({ deps = deps }, Methods)
end

-- Whether the player's class can play the role; true when the game doesn't say.
function Methods:canPlay(role)
    local roles = self.deps.classRoles()
    return roles == nil or roles[role] == true
end

-- The roles from a draft that the player can play, as a set and as role bits.
function Methods:playableRoles(draft)
    local set, bits = {}, 0
    for _, role in ipairs(OwnListing.ROLES) do
        if type(draft.roles) == "table" and draft.roles[role] and self:canPlay(role) then
            set[role] = true
            bits = bits + ROLE_BITS[role]
        end
    end
    return set, bits
end

local function activitiesOf(draft)
    local ids = {}
    for _, id in ipairs(type(draft.activities) == "table" and draft.activities or {}) do
        if type(id) == "number" and #ids < OwnListing.MAX_ACTIVITIES then
            ids[#ids + 1] = id
        end
    end
    return ids
end

local function hasText(text)
    return type(text) == "string" and text:find("%S") ~= nil
end

-- Why the player can't post a listing at all right now, or nil.
function Methods:blocker()
    if self.deps.passive() then
        return OwnListing.REASONS.openGroup
    end
    if not self.deps.networkOn() then
        return OwnListing.REASONS.networkOff
    end
    local party = self.deps.party()
    if party.inRaid or party.size >= Party.MAX_SIZE then
        return OwnListing.REASONS.full
    end
    if not party.isLeader then
        return OwnListing.REASONS.notLeader
    end
    return nil
end

-- ok, reason: whether this draft can be posted now.
function Methods:canPost(draft)
    local blocker = self:blocker()
    if blocker then
        return false, blocker
    end
    if self.deps.inCombat() then
        return false, OwnListing.REASONS.combat
    end
    if #activitiesOf(draft) == 0 and not hasText(draft.title) then
        return false, OwnListing.REASONS.nothing
    end
    local _, bits = self:playableRoles(draft)
    if self:isSolo() and bits == 0 then
        return false, OwnListing.REASONS.noRole
    end
    return true
end

-- Party.read() for the player's party now.
function Methods:party()
    return self.deps.party()
end

function Methods:isSolo()
    return self.deps.party().size <= 1
end

-- From the Post click. draft: { activities, title, note, roles = { tank, healer, damage } }.
-- Returns ok, reason; reason when nothing was posted.
function Methods:post(draft)
    local ok, reason = self:canPost(draft)
    if not ok then
        return false, reason
    end
    local activities = activitiesOf(draft)
    local first = activities[1] and self.deps.catalog():get(activities[1])
    local set, bits = self:playableRoles(draft)
    local solo = self:isSolo()
    self.deps.publisher:post({
        activities = activities,
        category = first and first.categoryID or 0,
        title = draft.title,
        note = draft.note,
        roles = solo and bits or 0,
    })
    self.deps.finder:list(activities, solo and set or nil)
    return true
end

-- From the Delist click.
function Methods:delist()
    self.deps.publisher:delist()
    self.deps.finder:unlist()
end

-- What is listed: network (OpenGroupPublisher status, nil when not listed there) and finder
-- (GroupFinderListing status).
function Methods:status()
    return {
        network = self.deps.publisher:status(),
        finder = self.deps.finder:status(),
    }
end

-- Whether there is anything a Delist click would take down.
function Methods:isListed()
    local status = self:status()
    return status.network ~= nil or (status.finder.ours and status.finder.listed)
end
