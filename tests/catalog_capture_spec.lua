local harness = require("support.diagnostics_harness")
local secret = require("support.secret")

local function activity(name, short, size, minLevel)
    return {
        fullName = name,
        shortName = short,
        categoryID = 2,
        groupFinderActivityGroupID = 0,
        minLevel = minLevel,
        minLevelSuggestion = minLevel,
        maxLevelSuggestion = minLevel + 5,
        maxNumPlayers = size,
        difficultyID = 1,
        isNormalActivity = true,
    }
end

local function catalogGlobals(overrides)
    local activities = {
        [806] = activity("Blackrock Depths", "BRD", 5, 52),
        [828] = activity("Upper Blackrock Spire", "UBRS", 10, 58),
        [900] = activity("Dire Maul - East", "DM East", 5, 55),
    }
    local globals = {
        C_LFGList = {
            GetAvailableCategories = function()
                return { 2, 3 }
            end,
            GetLfgCategoryInfo = function(id)
                return { name = id == 2 and "Dungeons" or "Custom", separateRecommended = false }
            end,
            GetAvailableActivityGroups = function(categoryID)
                return categoryID == 2 and { 40 } or {}
            end,
            GetActivityGroupInfo = function()
                return "Dire Maul", 1
            end,
            GetAvailableActivities = function(categoryID, groupID)
                if categoryID ~= 2 then
                    return {}
                end
                if groupID == 40 then
                    return { 900 }
                end
                return { 828, 806, 900 }
            end,
            GetActivityInfoTable = function(id)
                return activities[id]
            end,
        },
        GetNumClasses = function()
            return 2
        end,
        C_CreatureInfo = {
            GetClassInfo = function(id)
                local files = { [1] = "WARRIOR", [3] = "DRUID" }
                return files[id] and { className = files[id]:lower(), classFile = files[id], classID = id }
            end,
        },
        GetNumSpecializationsForClassID = function(id)
            return id == 1 and 2 or 1
        end,
        GetSpecializationInfoForClassID = function(classID, index)
            local roles = { [1] = { "DAMAGER", "TANK" }, [3] = { "HEALER" } }
            return classID * 10 + index, "Spec " .. index, "", 0, roles[classID][index], false, false
        end,
        AreClassRolesSoftSuggestions = function()
            return false
        end,
        UnitGetAvailableRoles = function()
            return true, false, true
        end,
        UnitClass = function()
            return "Warrior", "WARRIOR", 1
        end,
        UnitLevel = function()
            return 58
        end,
    }
    for key, value in pairs(overrides or {}) do
        globals[key] = value
    end
    return globals
end

local function captured(world)
    return world.entries("catalog")[1].data
end

describe("/pfdiag catalog", function()
    it("records categories, groups, activities, classes and the player's roles", function()
        local world = harness.new({ globals = catalogGlobals() })

        world.slash("catalog")

        local data = captured(world)
        assert.are.equal(
            "PartyForge Diagnostics: catalog recorded: 2 categories, 3 activities, 2 classes",
            world.lastPrinted()
        )
        local dungeons = data.categories.items[1]
        assert.are.equal("Dungeons", dungeons.fields.name)
        assert.are.same({ 828, 806, 900 }, dungeons.activities.ids)
        assert.are.equal("Dire Maul", dungeons.groups[1].name)
        assert.are.same({ 900 }, dungeons.groups[1].activities.ids)
        assert.are.same({ 806, 828, 900 }, { data.activities[1].id, data.activities[2].id, data.activities[3].id })
        assert.are.equal("UBRS", data.activities[2].fields.shortName)
        assert.are.equal(10, data.activities[2].fields.maxNumPlayers)
        assert.are.equal("NIL", data.activities[2].unread.mapID)
        assert.are.same(
            { "DAMAGER", "TANK" },
            { data.classes.items[1].specs[1].role, data.classes.items[1].specs[2].role }
        )
        assert.are.equal("DRUID", data.classes.items[2].fields.classFile)
        assert.are.equal(3, data.classes.items[2].id)
        assert.are.same({
            rolesStatus = "AVAILABLE",
            classStatus = "AVAILABLE",
            levelStatus = "AVAILABLE",
            tank = true,
            healer = false,
            damage = true,
            classFile = "WARRIOR",
            classID = 1,
            level = 58,
            rolesAreSuggestions = false,
        }, data.player)
        assert.is_false(data.truncated)
    end)

    it("explains an empty catalog and records missing APIs", function()
        local world = harness.new({ globals = { C_LFGList = {} } })

        world.slash("catalog")

        local data = captured(world)
        assert.are.equal("MISSING", data.categories.status)
        assert.are.equal("MISSING", data.classes.status)
        assert.are.equal("MISSING", data.player.rolesAreSuggestions)
        assert.are.equal(
            "PartyForge Diagnostics: catalog recorded: 0 categories, 0 activities, 0 classes; "
                .. "open the Group Finder once and run it again",
            world.lastPrinted()
        )
    end)

    it("records secret and failing reads as statuses, never values", function()
        local hidden = secret.new()
        local globals = catalogGlobals({
            issecretvalue = function(value)
                return value == hidden
            end,
        })
        globals.C_LFGList.GetActivityInfoTable = function(id)
            if id == 806 then
                return { fullName = hidden, maxNumPlayers = 5 }
            end
            if id == 828 then
                error("boom")
            end
            return hidden
        end
        local world = harness.new({ globals = globals })

        world.slash("catalog")

        local data = captured(world)
        assert.are.equal("SECRET", data.activities[1].unread.fullName)
        assert.are.equal(5, data.activities[1].fields.maxNumPlayers)
        assert.are.equal("ERROR", data.activities[2].status)
        assert.are.equal("SECRET", data.activities[3].status)
        assert.is_false(secret.contains(world.db(), hidden))
    end)

    it("caps what it records and says so", function()
        local many = {}
        for index = 1, 600 do
            many[index] = index
        end
        local globals = catalogGlobals()
        globals.C_LFGList.GetAvailableActivities = function()
            return many
        end
        globals.C_LFGList.GetActivityInfoTable = function(id)
            return activity("Activity " .. id, "A" .. id, 5, 10)
        end
        local world = harness.new({ globals = globals })

        world.slash("catalog")

        local data = captured(world)
        assert.are.equal(500, #data.activities)
        assert.is_true(data.truncated)
        assert.matches("%(truncated%)$", world.lastPrinted())
    end)
end)
