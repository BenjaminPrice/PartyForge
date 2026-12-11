local _, ns = ...

-- Reads the Group Finder catalog the client offers: categories and their activities.
local ActivitySource = {
    MAX_CATEGORIES = 50,
    MAX_ACTIVITIES = 500,
}
ns.ActivitySource = ActivitySource

local AVAILABLE = ns.Access.AVAILABLE

local FIELDS = {
    "fullName",
    "shortName",
    "categoryID",
    "groupFinderActivityGroupID",
    "minLevelSuggestion",
    "maxLevelSuggestion",
    "maxNumPlayers",
    "mapID",
    "difficultyID",
}

local function ids(reader, limit, name, ...)
    local read = reader:call("C_LFGList", name, ...)
    local out = {}
    if read.status ~= AVAILABLE or type(read.value) ~= "table" then
        return out
    end
    for index = 1, math.min(#read.value, limit) do
        local item = reader:field(read.value, index)
        if item.status == AVAILABLE and type(item.value) == "number" then
            out[#out + 1] = item.value
        end
    end
    return out
end

local function activityInfo(reader, id)
    local read = reader:call("C_LFGList", "GetActivityInfoTable", id)
    if read.status ~= AVAILABLE then
        return nil
    end
    local info = { id = id }
    for _, key in ipairs(FIELDS) do
        local field = reader:field(read.value, key)
        if field.status == AVAILABLE then
            info[key] = field.value
        end
    end
    if type(info.fullName) ~= "string" or info.fullName == "" then
        return nil
    end
    return info
end

-- Returns { categories = { { id, name } }, activities = { info... } } with only readable entries.
function ActivitySource.read(reader)
    local result = { categories = {}, activities = {} }
    local seen = {}
    for _, categoryID in ipairs(ids(reader, ActivitySource.MAX_CATEGORIES, "GetAvailableCategories")) do
        local category = reader:call("C_LFGList", "GetLfgCategoryInfo", categoryID)
        local name = category.status == AVAILABLE and reader:field(category.value, "name").value or nil
        result.categories[#result.categories + 1] = { id = categoryID, name = type(name) == "string" and name or nil }
        for _, id in ipairs(ids(reader, ActivitySource.MAX_ACTIVITIES, "GetAvailableActivities", categoryID)) do
            if not seen[id] and #result.activities < ActivitySource.MAX_ACTIVITIES then
                seen[id] = true
                local info = activityInfo(reader, id)
                if info then
                    info.categoryID = info.categoryID or categoryID
                    result.activities[#result.activities + 1] = info
                end
            end
        end
    end
    return result
end
