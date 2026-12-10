local loader = require("support.addon_loader")
local secret = require("support.secret")

local partyForge = loader.load("PartyForge", loader.partyForgeGlobals())
local Access = partyForge.Access

local function loadNativeCapture()
    local chunk = assert(loadfile("PartyForge_Diagnostics/NativeCapture.lua"))
    local ns = {}
    setfenv(chunk, setmetatable({}, { __index = _G }))
    chunk("PartyForge_Diagnostics", ns)
    return ns.NativeCapture
end

local NativeCapture = loadNativeCapture()

local function lfgEnv(results, players, overrides)
    local env = {
        C_ChatInfo = {
            InChatMessagingLockdown = function()
                return false
            end,
        },
        C_LFGList = {
            GetSearchResults = function()
                local ids = {}
                for id in pairs(results) do
                    ids[#ids + 1] = id
                end
                table.sort(ids)
                return #ids, ids
            end,
            GetSearchResultInfo = function(id)
                return results[id]
            end,
            GetSearchResultLeaderInfo = function(id)
                return players[id] and players[id][1]
            end,
            GetSearchResultPlayerInfo = function(id, index)
                return players[id] and players[id][index]
            end,
        },
    }
    for key, value in pairs(overrides or {}) do
        env[key] = value
    end
    return env
end

describe("NativeCapture.capture", function()
    it("records field availability, lengths, values and role counts without personal data", function()
        local results = {
            [7] = {
                leaderName = "Leadername",
                name = "Scholo full run",
                comment = "skip ras",
                voiceChat = "",
                partyGUID = "Party-1",
                numMembers = 2,
                isDelisted = false,
                age = 42,
                activityIDs = { 801, 802 },
            },
        }
        local players = {
            [7] = {
                { name = "Leadername", level = 60, classFilename = "PRIEST", assignedRole = "HEALER", lfgRoles = {} },
                { name = "Membername", level = 58, classFilename = "WARRIOR", assignedRole = "TANK" },
            },
        }

        local entry = NativeCapture.capture(Access.new(lfgEnv(results, players)))

        assert.are.same({ status = Access.AVAILABLE, value = false }, entry.chatLockdown)
        assert.are.equal(Access.AVAILABLE, entry.search)
        assert.are.equal(1, entry.totalResults)
        assert.is_false(entry.truncated)

        local result = entry.results[1]
        assert.are.equal(Access.AVAILABLE, result.info)
        assert.are.equal(Access.AVAILABLE, result.leaderInfo)
        assert.are.same({ status = Access.AVAILABLE, type = "string", length = 15 }, result.fields.name)
        assert.are.same({ status = Access.AVAILABLE, type = "string", length = 8 }, result.fields.comment)
        assert.are.same({ status = Access.AVAILABLE }, result.fields.leaderName)
        assert.are.same({ status = Access.NIL }, result.fields.questID)
        assert.are.same({ status = Access.AVAILABLE, value = 42 }, result.fields.age)
        assert.are.same({ status = Access.AVAILABLE, value = false }, result.fields.isDelisted)
        assert.are.same({ status = Access.AVAILABLE, value = { 801, 802 } }, result.fields.activityIDs)
        assert.are.same({ HEALER = 1, TANK = 1 }, result.roleCounts)
        assert.are.equal(Access.AVAILABLE, result.members[1].lfgRoles)
        assert.are.same({
            status = Access.AVAILABLE,
            name = Access.AVAILABLE,
            level = Access.AVAILABLE,
            areaName = Access.NIL,
            classFilename = Access.AVAILABLE,
            lfgRoles = Access.NIL,
            assignedRole = "TANK",
        }, result.members[2])

        local serialized = {}
        local function collect(value)
            if type(value) == "table" then
                for key, item in pairs(value) do
                    collect(key)
                    collect(item)
                end
            elseif type(value) == "string" then
                serialized[#serialized + 1] = value
            end
        end
        collect(entry)
        local text = table.concat(serialized, "\n")
        local personal = { "Leadername", "Membername", "Scholo", "skip ras", "Party-1", "PRIEST", "WARRIOR" }
        for _, private in ipairs(personal) do
            assert.is_nil(text:find(private, 1, true), private)
        end
    end)

    it("records secret fields and results as status only", function()
        local hidden = secret.new()
        local results = {
            [1] = { comment = hidden, name = "Visible", numMembers = 1, activityIDs = { 5, hidden } },
            [2] = hidden,
        }
        local players = { [1] = { hidden } }
        local env = secret.env({ [hidden] = true }, lfgEnv(results, players))

        local entry = NativeCapture.capture(Access.new(env))

        assert.are.same({ status = Access.SECRET }, entry.results[1].fields.comment)
        assert.are.same({ status = Access.AVAILABLE, value = { 5 } }, entry.results[1].fields.activityIDs)
        assert.are.same({ status = Access.SECRET }, entry.results[1].members[1])
        assert.are.equal(Access.SECRET, entry.results[2].info)
        assert.is_nil(entry.results[2].fields)
        assert.is_false(secret.contains(entry, hidden))
    end)

    it("stops at the search when results are unavailable", function()
        local env = {
            C_LFGList = {
                GetSearchResults = function()
                    error("blocked")
                end,
            },
        }

        local entry = NativeCapture.capture(Access.new(env))

        assert.are.equal(Access.ERROR, entry.search)
        assert.are.equal(Access.MISSING, entry.chatLockdown.status)
        assert.is_nil(entry.results)
    end)

    it("bounds the number of captured results", function()
        local results = {}
        for id = 1, NativeCapture.MAX_RESULTS + 5 do
            results[id] = { numMembers = 0 }
        end

        local entry = NativeCapture.capture(Access.new(lfgEnv(results, {})))

        assert.are.equal(NativeCapture.MAX_RESULTS, #entry.results)
        assert.is_true(entry.truncated)
        assert.are.equal(NativeCapture.MAX_RESULTS + 5, entry.totalResults)
    end)
end)
