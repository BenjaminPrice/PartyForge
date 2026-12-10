local _, ns = ...

local AVAILABLE = "AVAILABLE"

local NativeCapture = {
    MAX_RESULTS = 50,
    MAX_MEMBERS = 40,
}
ns.NativeCapture = NativeCapture

local STATUS_ONLY_FIELDS = { "leaderName", "voiceChat", "partyGUID", "questID" }
local TEXT_FIELDS = { "name", "comment" }
local VALUE_FIELDS = { "numMembers", "isDelisted", "age" }
local MEMBER_STATUS_ONLY_FIELDS = { "name", "level", "areaName", "classFilename", "lfgRoles" }

local function isScalar(value)
    local kind = type(value)
    return kind == "number" or kind == "boolean"
end

local function copyNumbers(reader, list)
    local copy = {}
    for index = 1, #list do
        local item = reader:field(list, index)
        if item.status == AVAILABLE and type(item.value) == "number" then
            copy[#copy + 1] = item.value
        end
    end
    return copy
end

local function textField(reader, info, key)
    local read = reader:field(info, key)
    local record = { status = read.status }
    if read.status == AVAILABLE then
        record.type = type(read.value)
        if record.type == "string" then
            record.length = #read.value
        end
    end
    return record
end

local function valueField(reader, info, key)
    local read = reader:field(info, key)
    local record = { status = read.status }
    if read.status == AVAILABLE and isScalar(read.value) then
        record.value = read.value
    end
    return record
end

local function activityIDsField(reader, info)
    local read = reader:field(info, "activityIDs")
    local record = { status = read.status }
    if read.status == AVAILABLE and type(read.value) == "table" then
        record.value = copyNumbers(reader, read.value)
    end
    return record
end

local function captureMember(reader, resultID, memberIndex, roleCounts)
    local read = reader:call("C_LFGList", "GetSearchResultPlayerInfo", resultID, memberIndex)
    local member = { status = read.status }
    if read.status ~= AVAILABLE then
        return member
    end

    for _, key in ipairs(MEMBER_STATUS_ONLY_FIELDS) do
        member[key] = reader:field(read.value, key).status
    end

    local role = reader:field(read.value, "assignedRole")
    member.assignedRole = role.status
    if role.status == AVAILABLE and type(role.value) == "string" then
        member.assignedRole = role.value
        roleCounts[role.value] = (roleCounts[role.value] or 0) + 1
    end
    return member
end

local function captureResult(reader, resultID)
    local record = {
        leaderInfo = reader:call("C_LFGList", "GetSearchResultLeaderInfo", resultID).status,
    }

    local info = reader:call("C_LFGList", "GetSearchResultInfo", resultID)
    record.info = info.status
    if info.status ~= AVAILABLE then
        return record
    end

    local fields = {}
    for _, key in ipairs(STATUS_ONLY_FIELDS) do
        fields[key] = { status = reader:field(info.value, key).status }
    end
    for _, key in ipairs(TEXT_FIELDS) do
        fields[key] = textField(reader, info.value, key)
    end
    for _, key in ipairs(VALUE_FIELDS) do
        fields[key] = valueField(reader, info.value, key)
    end
    fields.activityIDs = activityIDsField(reader, info.value)
    record.fields = fields

    local numMembers = fields.numMembers.value
    if type(numMembers) == "number" then
        record.members = {}
        record.roleCounts = {}
        for memberIndex = 1, math.min(numMembers, NativeCapture.MAX_MEMBERS) do
            record.members[memberIndex] = captureMember(reader, resultID, memberIndex, record.roleCounts)
        end
    end
    return record
end

function NativeCapture.capture(reader)
    local lockdown = reader:call("C_ChatInfo", "InChatMessagingLockdown")
    local search = reader:call("C_LFGList", "GetSearchResults")
    local entry = {
        chatLockdown = { status = lockdown.status, value = lockdown.value },
        search = search.status,
    }
    if search.status ~= AVAILABLE then
        return entry
    end

    if isScalar(search.values[1]) then
        entry.totalResults = search.values[1]
    end

    local resultIDs = search.values[2]
    if type(resultIDs) ~= "table" then
        return entry
    end

    entry.results = {}
    local captured = math.min(#resultIDs, NativeCapture.MAX_RESULTS)
    for index = 1, captured do
        entry.results[index] = captureResult(reader, resultIDs[index])
    end
    entry.truncated = #resultIDs > captured
    return entry
end
