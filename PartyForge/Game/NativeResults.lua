local _, ns = ...

-- Reads the game's Group Finder search results. Any secret value pauses the whole read: nothing
-- secret is copied, and a partial read is never mistaken for the full result set.
local NativeResults = {
    MAX_RESULTS = 250,
    MAX_MEMBERS = 40,
}
ns.NativeResults = NativeResults

local Access = ns.Access
local AVAILABLE = Access.AVAILABLE

local Secret = {}

local function field(reader, info, key)
    local read = reader:field(info, key)
    if read.status == Access.SECRET then
        error(Secret)
    end
    return read.status == AVAILABLE and read.value or nil
end

local function call(reader, name, ...)
    local read = reader:call("C_LFGList", name, ...)
    if read.status == Access.SECRET then
        error(Secret)
    end
    return read
end

local function numbers(reader, list)
    local out = {}
    if type(list) ~= "table" then
        return out
    end
    for index = 1, #list do
        local value = field(reader, list, index)
        if type(value) == "number" then
            out[#out + 1] = value
        end
    end
    return out
end

local function text(value)
    return type(value) == "string" and value or nil
end

local function readRoles(reader, roles)
    if type(roles) ~= "table" then
        return nil
    end
    return {
        tank = field(reader, roles, "tank") == true,
        healer = field(reader, roles, "healer") == true,
        dps = field(reader, roles, "dps") == true,
    }
end

local function readMember(reader, id, index)
    local read = call(reader, "GetSearchResultPlayerInfo", id, index)
    if read.status ~= AVAILABLE then
        return nil
    end
    local info = read.value
    return {
        name = text(field(reader, info, "name")),
        level = field(reader, info, "level"),
        classFile = text(field(reader, info, "classFilename")),
        assignedRole = text(field(reader, info, "assignedRole")),
        lfgRoles = readRoles(reader, field(reader, info, "lfgRoles")),
        isLeader = field(reader, info, "isLeader") == true,
        areaName = text(field(reader, info, "areaName")),
    }
end

local function readResult(reader, id)
    local read = call(reader, "GetSearchResultInfo", id)
    if read.status ~= AVAILABLE then
        return nil
    end
    local info = read.value
    local numMembers = field(reader, info, "numMembers")
    local result = {
        id = id,
        activityIDs = numbers(reader, field(reader, info, "activityIDs")),
        leaderName = text(field(reader, info, "leaderName")),
        comment = text(field(reader, info, "comment")),
        numMembers = type(numMembers) == "number" and numMembers or nil,
        age = field(reader, info, "age"),
        isDelisted = field(reader, info, "isDelisted") == true,
        questID = field(reader, info, "questID"),
        members = {},
    }
    for index = 1, math.min(result.numMembers or 0, NativeResults.MAX_MEMBERS) do
        local member = readMember(reader, id, index)
        if member then
            result.members[#result.members + 1] = member
        end
    end
    return result
end

local function guarded(read, ...)
    local ok, value = pcall(read, ...)
    if ok then
        return "ok", value
    end
    if value == Secret then
        return "secret", nil
    end
    error(value, 0)
end

-- Returns status ("ok" | "secret"), results.
function NativeResults.readAll(reader)
    return guarded(function()
        local ids = call(reader, "GetSearchResults")
        local list = ids.status == AVAILABLE and ids.values[2] or nil
        local out = {}
        for _, id in ipairs(numbers(reader, list)) do
            if #out >= NativeResults.MAX_RESULTS then
                break
            end
            out[#out + 1] = readResult(reader, id)
        end
        return out
    end)
end

-- Returns status ("ok" | "secret"), result or nil.
function NativeResults.readOne(reader, id)
    return guarded(readResult, reader, id)
end
