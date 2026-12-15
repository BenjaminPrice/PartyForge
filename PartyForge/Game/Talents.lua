local _, ns = ...

-- The player's specialization name ("Holy"): the talent tree group of the active spec group with
-- the most points spent, as the talent window's tree headers show them. nil when the game doesn't
-- say or no points are spent.
local Talents = {}
ns.Talents = Talents

local function value(reader, namespace, name, ...)
    local read = reader:call(namespace, name, ...)
    if read.status ~= ns.Access.AVAILABLE then
        return nil
    end
    return read.value
end

local function activeConfig(reader)
    local group = value(reader, "C_SpecializationInfo", "GetActiveSpecGroup")
    if type(group) ~= "number" then
        return nil
    end
    local configID = value(reader, "C_SpecializationInfo", "GetCombatConfigIDForSpecGroup", group)
    if type(configID) ~= "number" then
        return nil
    end
    local info = value(reader, "C_Traits", "GetConfigInfo", configID)
    local treeID = type(info) == "table" and type(info.treeIDs) == "table" and info.treeIDs[1]
    if type(treeID) ~= "number" then
        return nil
    end
    return configID, treeID
end

local function spentByGroup(reader, configID, groupIDs)
    local spent = {}
    local infos = value(reader, "C_Traits", "GetGroupCurrencyInfo", configID, groupIDs)
    for _, info in ipairs(type(infos) == "table" and infos or {}) do
        local currency = type(info.currencyInfos) == "table" and info.currencyInfos[1]
        if currency and type(currency.spent) == "number" then
            spent[info.traitNodeGroupID] = currency.spent
        end
    end
    return spent
end

function Talents.spec(reader)
    local configID, treeID = activeConfig(reader)
    if not configID then
        return nil
    end
    local groups = value(reader, "C_Traits", "GetGroupDisplayInfoByTreeID", treeID)
    if type(groups) ~= "table" then
        return nil
    end
    local groupIDs = {}
    for _, group in ipairs(groups) do
        groupIDs[#groupIDs + 1] = group.groupID
    end
    local spent = spentByGroup(reader, configID, groupIDs)
    local best, most = nil, 0
    for _, group in ipairs(groups) do
        local points = spent[group.groupID] or 0
        if type(group.displayName) == "string" and group.displayName ~= "" and points > most then
            best, most = group.displayName, points
        end
    end
    return best
end
