local loader = require("support.addon_loader")

local function newFrame()
    local frame = { events = {} }
    function frame:RegisterEvent(event)
        self.events[event] = true
    end
    function frame:UnregisterEvent(event)
        self.events[event] = nil
    end
    function frame:SetScript(_, handler)
        self.onEvent = handler
    end
    function frame:fire(event, ...)
        assert(self.events[event], "event not registered: " .. event)
        self.onEvent(self, event, ...)
    end
    return frame
end

local function loadDiagnostics(savedVariables)
    local _, partyForgeEnv = loader.load("PartyForge", loader.partyForgeGlobals())
    local frame = newFrame()
    local printed = {}
    local globals = {
        PartyForge = partyForgeEnv.PartyForge,
        PartyForgeDiagnosticsDB = savedVariables,
        SlashCmdList = {},
        CreateFrame = function()
            return frame
        end,
        time = function()
            return 1000
        end,
        print = function(message)
            printed[#printed + 1] = message
        end,
        GetBuildInfo = function()
            return "1.60.1", "71346", "Dec  7 2026", 16001
        end,
        C_ChatInfo = {
            InChatMessagingLockdown = function()
                return false
            end,
        },
        C_LFGList = {
            GetSearchResults = function()
                return 0, {}
            end,
        },
    }
    globals._G = globals

    local ns, env = loader.load("PartyForge_Diagnostics", globals)
    frame:fire("ADDON_LOADED", "PartyForge_Diagnostics")

    local function slash(input)
        globals.SlashCmdList.PARTYFORGEDIAG(input)
    end
    return {
        ns = ns,
        env = env,
        frame = frame,
        printed = printed,
        slash = slash,
        db = function()
            return env.PartyForgeDiagnosticsDB
        end,
    }
end

describe("PartyForge Diagnostics", function()
    it("registers /pfdiag and creates saved variables on load", function()
        local diagnostics = loadDiagnostics(nil)

        assert.are.equal("/pfdiag", diagnostics.env.SLASH_PARTYFORGEDIAG1)
        assert.are.same({ entries = {} }, diagnostics.db())
        assert.is_nil(diagnostics.frame.events.ADDON_LOADED)
    end)

    it("replaces corrupt saved variables", function()
        local diagnostics = loadDiagnostics("corrupt")

        assert.are.same({ entries = {} }, diagnostics.db())
    end)

    it("keeps existing entries", function()
        local diagnostics = loadDiagnostics({ entries = { { test = "inventory" } } })

        diagnostics.slash("status")

        assert.are.equal("PartyForge Diagnostics: 1/200 entries, native capture off", diagnostics.printed[1])
    end)

    it("records an inventory entry", function()
        local diagnostics = loadDiagnostics(nil)

        diagnostics.slash("inventory")

        local entry = diagnostics.db().entries[1]
        assert.are.equal("inventory", entry.test)
        assert.are.equal(1000, entry.time)
        assert.are.equal("1.60.1 (71346)", entry.build)
        assert.are.equal(16001, entry.data.build.interface)
    end)

    it("captures native results only while enabled", function()
        local diagnostics = loadDiagnostics(nil)

        assert.is_nil(diagnostics.frame.events.LFG_LIST_SEARCH_RESULTS_RECEIVED)

        diagnostics.slash("NATIVE ON")
        diagnostics.frame:fire("LFG_LIST_SEARCH_RESULTS_RECEIVED")

        local entry = diagnostics.db().entries[1]
        assert.are.equal("native", entry.test)
        assert.are.equal(0, entry.data.totalResults)

        diagnostics.slash("native off")
        assert.is_nil(diagnostics.frame.events.LFG_LIST_SEARCH_RESULTS_RECEIVED)
    end)

    it("records a native snapshot on demand without enabling event capture", function()
        local diagnostics = loadDiagnostics(nil)

        diagnostics.slash("native snapshot")

        local entry = diagnostics.db().entries[1]
        assert.are.equal("native-snapshot", entry.test)
        assert.are.equal(0, entry.data.totalResults)
        assert.is_nil(diagnostics.frame.events.LFG_LIST_SEARCH_RESULTS_RECEIVED)
        assert.are.equal(
            "PartyForge Diagnostics: native-snapshot recorded (0 captured, search AVAILABLE)",
            diagnostics.printed[1]
        )
    end)

    it("clears entries and explains unknown commands", function()
        local diagnostics = loadDiagnostics(nil)
        diagnostics.slash("inventory")

        diagnostics.slash("clear")
        diagnostics.slash("bogus")
        diagnostics.slash("native maybe")

        assert.are.same({}, diagnostics.db().entries)
        assert.are.equal(
            "PartyForge Diagnostics: commands: inventory, native on|off|snapshot, status, clear",
            diagnostics.printed[3]
        )
        assert.are.equal("PartyForge Diagnostics: usage: /pfdiag native on|off|snapshot", diagnostics.printed[4])
    end)
end)

describe("Diagnostics log", function()
    local function loadLog()
        local chunk = assert(loadfile("PartyForge_Diagnostics/Log.lua"))
        local ns = {}
        setfenv(chunk, setmetatable({}, { __index = _G }))
        chunk("PartyForge_Diagnostics", ns)
        return ns.Log
    end

    it("defaults to 200 entries", function()
        assert.are.equal(200, loadLog().CAPACITY)
    end)

    it("drops the oldest entries beyond capacity", function()
        local db = {}
        local log = loadLog().attach(db, 3)

        for index = 1, 5 do
            log:add({ index = index })
        end

        assert.are.same({ { index = 3 }, { index = 4 }, { index = 5 } }, db.entries)
        assert.are.equal(3, log:count())
    end)
end)
