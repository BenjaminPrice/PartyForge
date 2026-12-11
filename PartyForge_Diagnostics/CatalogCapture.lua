local _, ns = ...

local AVAILABLE = "AVAILABLE"

-- The game's Group Finder catalog (categories, activity groups, activities) and its classes and
-- roles, as the client reports them. Game data only; nothing about other players.
local CatalogCapture = {
    MAX_CATEGORIES = 50,
    MAX_GROUPS = 200,
    MAX_ACTIVITIES = 500,
    MAX_CLASSES = 50,
    MAX_CLASS_ID = 50,
    MAX_SPECS = 8,
}
ns.CatalogCapture = CatalogCapture

local CATEGORY_FIELDS = {
    "name",
    "searchPromptOverride",
    "separateRecommended",
    "autoChooseActivity",
    "preferCurrentArea",
    "showPlaystyleDropdown",
    "allowCrossFaction",
}

local ACTIVITY_FIELDS = {
    "fullName",
    "shortName",
    "categoryID",
    "groupFinderActivityGroupID",
    "ilvlSuggestion",
    "filters",
    "minLevel",
    "minLevelSuggestion",
    "maxLevelSuggestion",
    "maxNumPlayers",
    "displayType",
    "orderIndex",
    "useHonorLevel",
    "isMythicPlusActivity",
    "isRatedPvpActivity",
    "isCurrentRaidActivity",
    "isPvpActivity",
    "isMythicActivity",
    "allowCrossFaction",
    "isHeroicActivity",
    "isNormalActivity",
    "mapID",
    "difficultyID",
    "redirectedDifficultyID",
    "useDungeonRoleExpectations",
}

local function isPlain(value)
    local kind = type(value)
    return kind == "string" or kind == "number" or kind == "boolean"
end

-- Readable plain fields go in `fields`; anything else is listed in `unread` with its status.
local function copyFields(reader, info, keys)
    local out = { fields = {}, unread = {} }
    for _, key in ipairs(keys) do
        local read = reader:field(info, key)
        if read.status == AVAILABLE and isPlain(read.value) then
            out.fields[key] = read.value
        else
            out.unread[key] = read.status
        end
    end
    return out
end

-- A list of ids from an API returning an array of numbers.
local function idList(reader, limit, namespace, name, ...)
    local read = reader:call(namespace, name, ...)
    local out = { status = read.status, ids = {} }
    if read.status ~= AVAILABLE or type(read.value) ~= "table" then
        return out
    end
    for index = 1, #read.value do
        local item = reader:field(read.value, index)
        if item.status == AVAILABLE and type(item.value) == "number" then
            if #out.ids >= limit then
                out.truncated = true
                break
            end
            out.ids[#out.ids + 1] = item.value
        end
    end
    return out
end

local function captureActivity(reader, id)
    local read = reader:call("C_LFGList", "GetActivityInfoTable", id)
    local activity = { id = id, status = read.status }
    if read.status == AVAILABLE then
        local copied = copyFields(reader, read.value, ACTIVITY_FIELDS)
        activity.fields, activity.unread = copied.fields, copied.unread
    end
    return activity
end

local function captureGroup(reader, categoryID, groupID)
    local read = reader:call("C_LFGList", "GetActivityGroupInfo", groupID)
    local group = { id = groupID, status = read.status }
    if read.status == AVAILABLE then
        group.name, group.orderIndex = read.values[1], read.values[2]
    end
    group.activities =
        idList(reader, CatalogCapture.MAX_ACTIVITIES, "C_LFGList", "GetAvailableActivities", categoryID, groupID)
    return group
end

local function captureCategories(reader, data, seenActivities)
    local categories = idList(reader, CatalogCapture.MAX_CATEGORIES, "C_LFGList", "GetAvailableCategories")
    data.categories = { status = categories.status, truncated = categories.truncated, items = {} }
    local groupCount = 0
    for _, categoryID in ipairs(categories.ids) do
        local info = reader:call("C_LFGList", "GetLfgCategoryInfo", categoryID)
        local category = { id = categoryID, status = info.status, groups = {} }
        if info.status == AVAILABLE then
            local copied = copyFields(reader, info.value, CATEGORY_FIELDS)
            category.fields, category.unread = copied.fields, copied.unread
        end
        category.activities =
            idList(reader, CatalogCapture.MAX_ACTIVITIES, "C_LFGList", "GetAvailableActivities", categoryID)
        local groups = idList(reader, CatalogCapture.MAX_GROUPS, "C_LFGList", "GetAvailableActivityGroups", categoryID)
        category.groupStatus = groups.status
        for _, groupID in ipairs(groups.ids) do
            if groupCount >= CatalogCapture.MAX_GROUPS then
                data.truncated = true
                break
            end
            groupCount = groupCount + 1
            local group = captureGroup(reader, categoryID, groupID)
            category.groups[#category.groups + 1] = group
            for _, id in ipairs(group.activities.ids) do
                seenActivities[#seenActivities + 1] = id
            end
        end
        for _, id in ipairs(category.activities.ids) do
            seenActivities[#seenActivities + 1] = id
        end
        data.truncated = data.truncated or categories.truncated or category.activities.truncated
        data.categories.items[#data.categories.items + 1] = category
    end
end

local function captureActivities(reader, data, ids)
    local seen = {}
    data.activities = {}
    for _, id in ipairs(ids) do
        if not seen[id] then
            seen[id] = true
            if #data.activities >= CatalogCapture.MAX_ACTIVITIES then
                data.truncated = true
                return
            end
            data.activities[#data.activities + 1] = captureActivity(reader, id)
        end
    end
    table.sort(data.activities, function(a, b)
        return a.id < b.id
    end)
end

local function captureClass(reader, classID)
    local read = reader:call("C_CreatureInfo", "GetClassInfo", classID)
    local class = { id = classID, status = read.status, specs = {} }
    if read.status ~= AVAILABLE then
        return class
    end
    local copied = copyFields(reader, read.value, { "className", "classFile", "classID" })
    class.fields, class.unread = copied.fields, copied.unread
    local count = reader:call(nil, "GetNumSpecializationsForClassID", classID)
    class.specStatus = count.status
    local total = type(count.value) == "number" and math.min(count.value, CatalogCapture.MAX_SPECS) or 0
    for index = 1, total do
        local spec = reader:call(nil, "GetSpecializationInfoForClassID", classID, index)
        local entry = { status = spec.status }
        if spec.status == AVAILABLE then
            entry.id, entry.name, entry.role = spec.values[1], spec.values[2], spec.values[5]
        end
        class.specs[#class.specs + 1] = entry
    end
    return class
end

local function captureClasses(reader, data)
    local count = reader:call(nil, "GetNumClasses")
    data.classes = { status = count.status, items = {} }
    if count.status ~= AVAILABLE or type(count.value) ~= "number" then
        return
    end
    data.classes.count = count.value
    -- Class ids have gaps (classes a client does not have), so scan ids until all are found.
    local wanted = math.min(count.value, CatalogCapture.MAX_CLASSES)
    for classID = 1, CatalogCapture.MAX_CLASS_ID do
        if #data.classes.items >= wanted then
            break
        end
        local class = captureClass(reader, classID)
        if class.status == AVAILABLE then
            data.classes.items[#data.classes.items + 1] = class
        end
    end
    data.truncated = data.truncated or count.value > CatalogCapture.MAX_CLASSES
end

local function capturePlayer(reader, data)
    local roles = reader:call(nil, "UnitGetAvailableRoles", "player")
    local class = reader:call(nil, "UnitClass", "player")
    local level = reader:call(nil, "UnitLevel", "player")
    local soft = reader:call(nil, "AreClassRolesSoftSuggestions")
    data.player = { rolesStatus = roles.status, classStatus = class.status, levelStatus = level.status }
    data.player.rolesAreSuggestions = soft.status
    if soft.status == AVAILABLE then
        data.player.rolesAreSuggestions = soft.value
    end
    if roles.status == AVAILABLE then
        data.player.tank, data.player.healer, data.player.damage = roles.values[1], roles.values[2], roles.values[3]
    end
    if class.status == AVAILABLE then
        data.player.classFile, data.player.classID = class.values[2], class.values[3]
    end
    if level.status == AVAILABLE then
        data.player.level = level.value
    end
end

function CatalogCapture.capture(reader)
    local data = { truncated = false }
    local activityIDs = {}
    captureCategories(reader, data, activityIDs)
    captureActivities(reader, data, activityIDs)
    captureClasses(reader, data)
    capturePlayer(reader, data)
    return data
end

function CatalogCapture.summary(data)
    local text = string.format(
        "catalog recorded: %d categories, %d activities, %d classes%s",
        #data.categories.items,
        #data.activities,
        #data.classes.items,
        data.truncated and " (truncated)" or ""
    )
    if #data.activities == 0 then
        text = text .. "; open the Group Finder once and run it again"
    end
    return text
end
