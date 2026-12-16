local _, ns = ...

-- The player's own place in the queue. Joining starts a new session; changing what is queued for
-- keeps the session (and its place) and raises the revision.
local QueueSession = {}
ns.QueueSession = QueueSession

local Methods = {}
Methods.__index = Methods

-- deps: clock() seconds, newSession() -> hex string
function QueueSession.new(deps)
    return setmetatable({ deps = deps }, Methods)
end

local function copy(activities, members)
    local ids, people = {}, {}
    for index, id in ipairs(activities) do
        ids[index] = id
    end
    for index, member in ipairs(members) do
        local roles = {}
        for role, on in pairs(member.roles) do
            roles[role] = on
        end
        people[index] = { name = member.name, roles = roles }
    end
    return ids, people
end

function Methods:isQueued()
    return self.session ~= nil
end

-- members: { { name, roles = { tank, healer, dps } } }, the owner first.
function Methods:join(activities, members)
    self.session = self.deps.newSession()
    self.revision = 1
    self.joinedAt = self.deps.clock()
    self.activities, self.members = copy(activities, members)
end

function Methods:change(activities, members)
    if not self.session then
        return
    end
    self.revision = self.revision + 1
    self.activities, self.members = copy(activities, members)
end

-- The withdrawal to send, or nil when not queued.
function Methods:leave()
    if not self.session then
        return nil
    end
    local withdraw = { hops = 0, session = self.session, revision = self.revision, owner = self.members[1].name }
    self.session, self.revision, self.joinedAt, self.activities, self.members = nil, nil, nil, nil, nil
    return withdraw
end

function Methods:waited()
    return self.session and math.floor(self.deps.clock() - self.joinedAt) or nil
end

-- The announcement to send, or nil when not queued.
function Methods:announcement()
    if not self.session then
        return nil
    end
    local activities, members = copy(self.activities, self.members)
    return {
        hops = 0,
        session = self.session,
        revision = self.revision,
        waited = self:waited(),
        activities = activities,
        members = members,
    }
end

-- The player's entry in the match engine's form, or nil when not queued.
function Methods:entry()
    if not self.session then
        return nil
    end
    local activities, members = copy(self.activities, self.members)
    return { id = members[1].name, since = self.joinedAt, activities = activities, members = members }
end
