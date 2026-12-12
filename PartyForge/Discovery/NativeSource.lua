local _, ns = ...

-- The game's Group Finder results as discovery listings. Result ids are only valid for the search
-- that returned them, so each search replaces the previous entries; entries also leave KEEP_SECONDS
-- after their search.
local NativeSource = {
    SOURCE = "native",
    KEEP_SECONDS = 300,
}
ns.NativeSource = NativeSource

local Methods = {}
Methods.__index = Methods

-- deps: store (DiscoveryStore); now(); readAll() -> status, results; readOne(id) -> status, result
function NativeSource.new(deps)
    return setmetatable({
        deps = deps,
        searchedAt = nil,
        paused = false,
        failures = 0,
    }, Methods)
end

function NativeSource.key(id)
    return NativeSource.SOURCE .. ":" .. tostring(id)
end

local function leaderOf(result)
    for _, member in ipairs(result.members) do
        if member.isLeader then
            return member
        end
    end
    return result.members[1] or {}
end

local function positive(value)
    if type(value) == "number" and value > 0 then
        return value
    end
    return nil
end

function NativeSource.normalize(result, searchedAt)
    local leader = leaderOf(result)
    local solo = result.numMembers == 1
    local roles = {}
    if solo and leader.lfgRoles then
        roles = { tank = leader.lfgRoles.tank, healer = leader.lfgRoles.healer, damage = leader.lfgRoles.dps }
    end
    -- A solo player's roles are the ones they queued for; the game's assignedRole is only a default.
    local members = {}
    for index, member in ipairs(result.members) do
        members[index] = {
            classFile = member.classFile,
            level = member.level,
            assignedRole = not solo and member.assignedRole or nil,
        }
    end
    local activities = {}
    for index, id in ipairs(result.activityIDs) do
        activities[index] = id
    end
    return {
        key = NativeSource.key(result.id),
        source = NativeSource.SOURCE,
        owner = {
            name = result.leaderName,
            nameStatus = result.leaderName and "known" or "loading",
            classFile = leader.classFile,
            level = leader.level,
        },
        kind = solo and "player" or "group",
        activities = activities,
        questID = positive(result.questID),
        size = result.numMembers,
        roles = roles,
        members = members,
        title = { status = "unavailable" },
        note = result.comment == nil and { status = "unavailable" }
            or result.comment == "" and { status = "empty" }
            or { status = "text", text = result.comment },
        where = { zone = leader.areaName },
        freshness = {
            sentAt = searchedAt,
            expiresAt = searchedAt + NativeSource.KEEP_SECONDS,
            listedFor = positive(result.age),
        },
        trust = { confirmed = true, hops = 0 },
        reachability = { contact = result.leaderName and "whisper" or "unknown", structuredRequest = false },
    }
end

function Methods:put(result)
    if result.isDelisted then
        self.deps.store:remove(NativeSource.key(result.id))
        return
    end
    self.deps.store:put(NativeSource.normalize(result, self.searchedAt))
end

-- LFG_LIST_SEARCH_RESULTS_RECEIVED
function Methods:onResults()
    local status, results = self.deps.readAll()
    if status == "secret" then
        self.paused = true
        return
    end
    self.paused = false
    self.searchedAt = self.deps.now()
    self.deps.store:removeSource(NativeSource.SOURCE)
    for _, result in ipairs(results) do
        self:put(result)
    end
end

-- LFG_LIST_SEARCH_RESULT_UPDATED(resultID)
function Methods:onUpdated(id)
    if not self.searchedAt or not self.deps.store:get(NativeSource.key(id)) then
        return
    end
    local status, result = self.deps.readOne(id)
    if status == "secret" then
        self.paused = true
        return
    end
    if result then
        self:put(result)
    end
end

-- LFG_LIST_SEARCH_FAILED
function Methods:onFailed()
    self.failures = self.failures + 1
end

function Methods:expire()
    if self.searchedAt and self.deps.now() - self.searchedAt >= NativeSource.KEEP_SECONDS then
        self.deps.store:removeSource(NativeSource.SOURCE)
        self.searchedAt = nil
    end
end

-- Removes every Group Finder result, as if no search had been made.
function Methods:clear()
    self.deps.store:removeSource(NativeSource.SOURCE)
    self.searchedAt = nil
end

function Methods:status()
    return {
        searchedAt = self.searchedAt,
        count = self.deps.store:countSource(NativeSource.SOURCE),
        paused = self.paused,
        failures = self.failures,
    }
end
