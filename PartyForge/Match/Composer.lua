local _, ns = ...

-- Picks one complete group from queue entries: the activity, which entries, and each member's role.
-- Pure: sends nothing and touches no game state.
--
-- Entry: { id = string, since = number, activities = { activityID, ... },
--          members = { { name = string, roles = { tank = true, healer = true, dps = true } }, ... } }
-- Result: { activity = activityID, entries = { id, ... } oldest first, roles = { [name] = role } } or nil.
--
-- The longest-waiting entry is built into a group first; when no group can include it, the next one is
-- tried. Among its activities, the group of the longest-waiting entries wins; ties go to the lower id.
local Composer = {
    ROLES = { "tank", "healer", "dps" },
    SLOTS = { [5] = { tank = 1, healer = 1, dps = 3 } },
    NODE_BUDGET = 5000,
}
ns.Composer = Composer

-- Whether the queue takes an activity: a matchable dungeon whose size has role slots.
function Composer.queueable(catalog, activityID)
    local activity = catalog:matchable(activityID) and catalog:get(activityID)
    return activity ~= false and activity ~= nil and Composer.SLOTS[activity.size] ~= nil
end

local function validMember(member)
    if type(member) ~= "table" or type(member.name) ~= "string" or member.name == "" then
        return false
    end
    local roles = type(member.roles) == "table" and member.roles or {}
    for _, role in ipairs(Composer.ROLES) do
        if roles[role] == true then
            return true
        end
    end
    return false
end

local function validEntry(entry)
    if type(entry) ~= "table" or type(entry.id) ~= "string" or type(entry.since) ~= "number" then
        return false
    end
    if type(entry.activities) ~= "table" or type(entry.members) ~= "table" or #entry.members == 0 then
        return false
    end
    for _, member in ipairs(entry.members) do
        if not validMember(member) then
            return false
        end
    end
    return true
end

local function byPriority(a, b)
    if a.since ~= b.since then
        return a.since < b.since
    end
    return a.id < b.id
end

-- Valid entries oldest first. Entries sharing an id are dropped; a name already in an older entry
-- drops the newer entry.
local function prioritized(entries)
    local valid, idCount = {}, {}
    for _, entry in ipairs(entries) do
        if validEntry(entry) then
            valid[#valid + 1] = entry
            idCount[entry.id] = (idCount[entry.id] or 0) + 1
        end
    end
    local unique = {}
    for _, entry in ipairs(valid) do
        if idCount[entry.id] == 1 then
            unique[#unique + 1] = entry
        end
    end
    table.sort(unique, byPriority)
    local out, taken = {}, {}
    for _, entry in ipairs(unique) do
        local names, clash = {}, false
        for _, member in ipairs(entry.members) do
            clash = clash or taken[member.name] or names[member.name]
            names[member.name] = true
        end
        if not clash then
            for name in pairs(names) do
                taken[name] = true
            end
            out[#out + 1] = entry
        end
    end
    return out
end

local function slotsFor(catalog, activityID, cache)
    if cache[activityID] == nil then
        local activity = catalog:matchable(activityID) and catalog:get(activityID)
        cache[activityID] = activity and Composer.SLOTS[activity.size] or false
    end
    return cache[activityID] or nil
end

local function wants(entry, activityID)
    for _, id in ipairs(entry.activities) do
        if id == activityID then
            return true
        end
    end
    return false
end

-- Members fit the slots with each taking one of their roles; fills roles on success.
local function assign(members, index, free, roles)
    local member = members[index]
    if member == nil then
        return true
    end
    for _, role in ipairs(Composer.ROLES) do
        if member.roles[role] == true and free[role] > 0 then
            free[role] = free[role] - 1
            roles[member.name] = role
            if assign(members, index + 1, free, roles) then
                return true
            end
            roles[member.name] = nil
            free[role] = free[role] + 1
        end
    end
    return false
end

local function fits(members, slots)
    local free, roles = {}, {}
    for _, role in ipairs(Composer.ROLES) do
        free[role] = slots[role]
    end
    return assign(members, 1, free, roles) and roles or nil
end

local function groupSize(slots)
    local size = 0
    for _, role in ipairs(Composer.ROLES) do
        size = size + slots[role]
    end
    return size
end

-- The first group in priority order that includes the anchor, tried entry by entry (take before skip),
-- so it is the group of the longest-waiting entries. budget.left counts partial groups tried.
local function search(anchor, candidates, slots, budget)
    local size = groupSize(slots)
    local chosen, members = { anchor }, {}
    for _, member in ipairs(anchor.members) do
        members[#members + 1] = member
    end
    if not fits(members, slots) then
        return nil
    end
    local remaining = { [#candidates + 1] = 0 }
    for index = #candidates, 1, -1 do
        remaining[index] = remaining[index + 1] + #candidates[index].members
    end

    local function step(index)
        if #members == size then
            return fits(members, slots)
        end
        if budget.left <= 0 or #members + remaining[index] < size then
            return nil
        end
        local entry = candidates[index]
        budget.left = budget.left - 1
        local before = #members
        for _, member in ipairs(entry.members) do
            members[#members + 1] = member
        end
        chosen[#chosen + 1] = entry
        local roles = fits(members, slots) and step(index + 1)
        if roles then
            return roles
        end
        chosen[#chosen] = nil
        for position = #members, before + 1, -1 do
            members[position] = nil
        end
        return step(index + 1)
    end

    local roles = step(1)
    if not roles then
        return nil
    end
    return { entries = chosen, roles = roles }
end

local function earlier(a, b, rank)
    for position = 1, math.min(#a.entries, #b.entries) do
        local left, right = rank[a.entries[position]], rank[b.entries[position]]
        if left ~= right then
            return left < right
        end
    end
    return false
end

local function activitiesOf(entry)
    local ids, seen = {}, {}
    for _, id in ipairs(entry.activities) do
        if not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    return ids
end

local function result(activityID, group)
    local ids = {}
    for position, entry in ipairs(group.entries) do
        ids[position] = entry.id
    end
    return { activity = activityID, entries = ids, roles = group.roles }
end

-- catalog: matchable(id) and get(id).size.
function Composer.find(entries, catalog)
    local queue = prioritized(entries)
    local rank = {}
    for position, entry in ipairs(queue) do
        rank[entry] = position
    end
    local cache, budget = {}, { left = Composer.NODE_BUDGET }
    for anchorIndex, anchor in ipairs(queue) do
        local best, bestActivity
        for _, activityID in ipairs(activitiesOf(anchor)) do
            local slots = slotsFor(catalog, activityID, cache)
            if slots then
                local candidates = {}
                for index = anchorIndex + 1, #queue do
                    if wants(queue[index], activityID) then
                        candidates[#candidates + 1] = queue[index]
                    end
                end
                local group = search(anchor, candidates, slots, budget)
                if group and (best == nil or earlier(group, best, rank)) then
                    best, bestActivity = group, activityID
                end
            end
        end
        if best then
            return result(bestActivity, best)
        end
    end
    return nil
end
