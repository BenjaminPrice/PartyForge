local _, ns = ...

-- Other players' queue entries as heard, one per owner. An entry not announced again within TTL
-- seconds is dropped. The wait an entry reports is turned into a local start time when its session
-- is first heard, so remote clocks never matter.
local QueueBoard = {
    TTL = 150,
    MAX = 300,
}
ns.QueueBoard = QueueBoard

local Methods = {}
Methods.__index = Methods

-- deps: clock() seconds
function QueueBoard.new(deps)
    return setmetatable({ deps = deps, entries = {}, size = 0 }, Methods)
end

local function copyMembers(members)
    local out = {}
    for index, member in ipairs(members) do
        local roles = {}
        for role, on in pairs(member.roles) do
            roles[role] = on
        end
        out[index] = { name = member.name, roles = roles }
    end
    return out
end

local function copyList(list)
    local out = {}
    for index, value in ipairs(list) do
        out[index] = value
    end
    return out
end

-- announce: a decoded Q1. Returns "new", "updated", "repeated" (same revision again: kept fresh),
-- "stale" (an older revision) or "full".
function Methods:apply(announce)
    local now = self.deps.clock()
    local stored = self.entries[announce.owner]
    if stored and stored.session == announce.session and stored.revision >= announce.revision then
        if stored.revision > announce.revision then
            return "stale"
        end
        stored.heard = now
        return "repeated"
    end
    if not stored and self.size >= QueueBoard.MAX then
        return "full"
    end
    local result = "updated"
    if not stored or stored.session ~= announce.session then
        if not stored then
            self.size = self.size + 1
        end
        stored = { owner = announce.owner, session = announce.session, since = now - announce.waited }
        self.entries[announce.owner] = stored
        result = "new"
    end
    stored.revision = announce.revision
    stored.heard = now
    stored.activities = copyList(announce.activities)
    stored.members = copyMembers(announce.members)
    return result
end

-- withdraw: a decoded Q0. Returns whether an entry was removed.
function Methods:withdraw(withdraw)
    local stored = self.entries[withdraw.owner]
    if not stored or stored.session ~= withdraw.session or stored.revision > withdraw.revision then
        return false
    end
    self:remove(withdraw.owner)
    return true
end

-- Whether the owner's entry was last passed on at least `every` seconds ago (or never); if so,
-- notes it as passed on now.
function Methods:relayDue(owner, every)
    local stored = self.entries[owner]
    local now = self.deps.clock()
    if not stored or (stored.relayedAt and now - stored.relayedAt < every) then
        return false
    end
    stored.relayedAt = now
    return true
end

function Methods:remove(owner)
    if self.entries[owner] then
        self.entries[owner] = nil
        self.size = self.size - 1
    end
end

function Methods:expire()
    local now = self.deps.clock()
    for owner, entry in pairs(self.entries) do
        if now - entry.heard > QueueBoard.TTL then
            self:remove(owner)
        end
    end
end

function Methods:clear()
    self.entries = {}
    self.size = 0
end

function Methods:count()
    return self.size
end

-- Copies in the match engine's form ({ id = owner, since, activities, members }), longest-waiting first.
function Methods:list()
    local out = {}
    for owner, entry in pairs(self.entries) do
        out[#out + 1] = {
            id = owner,
            session = entry.session,
            since = entry.since,
            activities = copyList(entry.activities),
            members = copyMembers(entry.members),
            revision = entry.revision,
        }
    end
    table.sort(out, function(a, b)
        if a.since ~= b.since then
            return a.since < b.since
        end
        return a.id < b.id
    end)
    return out
end
