-- Group Finder search results shaped like the ones Forever returned in live captures.
local FakeNative = {}

-- results: { { id, activityIDs, leaderName, comment, numMembers, age, isDelisted, members = { ... } } }
function FakeNative.install(lfgList, results)
    local byId = {}
    local function index()
        byId = {}
        for _, result in ipairs(results) do
            byId[result.id] = result
        end
    end
    index()
    lfgList.GetSearchResults = function()
        local ids = {}
        for _, result in ipairs(results) do
            ids[#ids + 1] = result.id
        end
        return #ids, ids
    end
    lfgList.GetSearchResultInfo = function(id)
        local result = byId[id]
        if not result then
            return nil
        end
        return {
            searchResultID = id,
            activityIDs = result.activityIDs,
            leaderName = result.leaderName,
            name = "",
            comment = result.comment,
            numMembers = #result.members,
            age = result.age or 60,
            isDelisted = result.isDelisted == true,
            questID = result.questID,
        }
    end
    lfgList.GetSearchResultPlayerInfo = function(id, memberIndex)
        local result = byId[id]
        return result and result.members[memberIndex]
    end
    return {
        set = function(newResults)
            results = newResults
            index()
        end,
        get = function(id)
            return byId[id]
        end,
    }
end

function FakeNative.member(classFile, level, role, fields)
    local member = {
        classFilename = classFile,
        level = level,
        assignedRole = role,
        lfgRoles = { tank = role == "TANK", healer = role == "HEALER", dps = role == "DAMAGER" },
        isLeader = false,
    }
    for key, value in pairs(fields or {}) do
        member[key] = value
    end
    return member
end

return FakeNative
