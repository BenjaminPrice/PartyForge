local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Skin = ns.Skin

local function skinWith(globals, look)
    return Skin.new({
        global = function(name)
            return globals[name]
        end,
        look = function()
            return look or "auto"
        end,
    })
end

local function frame(width)
    return {
        GetWidth = function()
            return width or 100
        end,
    }
end

local function fakeEllesmere(calls, options)
    options = options or {}
    local api = { apiVersion = 4 }
    for _, primitive in pairs(Skin.ELLESMERE) do
        api[primitive] = function(target)
            if options.failOn == primitive then
                error("broken " .. primitive)
            end
            calls[#calls + 1] = { primitive, target }
        end
    end
    api.IsEnabled = function()
        return options.enabled ~= false
    end
    local suite = {}
    function suite.RegisterSkin(name, callback)
        suite.registered = name
        suite.callback = function()
            callback(api)
        end
        return true
    end
    return suite
end

local function fakeElvUI(calls, options)
    options = options or {}
    local skins = {}
    for _, handler in pairs(Skin.ELVUI) do
        skins[handler] = function(self, target, width)
            assert(self == skins, "called as a method")
            if options.failOn == handler then
                error("broken " .. handler)
            end
            calls[#calls + 1] = { handler, target, width }
        end
    end
    local engine = { Initialized = options.initialized ~= false }
    function engine:GetModule(name, silent)
        assert(self == engine and name == "Skins" and silent == true)
        return skins
    end
    return { engine, {}, {}, {}, {} }
end

describe("Skin", function()
    it("leaves frames in the game's look when no suite is loaded", function()
        local skin = skinWith({})

        assert.is_false(skin:registerEllesmere())
        skin:apply("window", frame())

        assert.are.same({ look = "auto", suite = "Forever" }, skin:status())
    end)

    it("hands frames to EllesmereUI once it calls back, including frames made earlier", function()
        local calls = {}
        local suite = fakeEllesmere(calls)
        local skin = skinWith({ EllesmereUI = suite })
        local window, search = frame(), frame()

        assert.is_true(skin:registerEllesmere())
        assert.are.equal("PartyForge", suite.registered)
        skin:apply("window", window)
        assert.are.same({}, calls)
        suite.callback()
        skin:apply("editBox", search)
        skin:apply("unknown", frame())
        skin:apply("button", nil)

        assert.are.same({ { "Shell", window }, { "EditBox", search } }, calls)
        assert.are.equal("EllesmereUI", skin:status().suite)
    end)

    it("uses ElvUI's skin handlers, with the width for dropdowns", function()
        local calls = {}
        local skin = skinWith({ ElvUI = fakeElvUI(calls) })
        local dropdown, scrollBar = frame(180), frame()

        skin:apply("dropdown", dropdown)
        skin:apply("scrollBar", scrollBar)

        assert.are.same({ { "HandleDropDownBox", dropdown, 180 }, { "HandleTrimScrollBar", scrollBar } }, calls)
        assert.are.equal("ElvUI", skin:status().suite)
    end)

    it("waits for ElvUI to finish loading and prefers EllesmereUI when both are there", function()
        local elvCalls, euiCalls = {}, {}
        assert.are.equal("Forever", skinWith({ ElvUI = fakeElvUI(elvCalls, { initialized = false }) }):status().suite)

        local suite = fakeEllesmere(euiCalls)
        local skin = skinWith({ ElvUI = fakeElvUI(elvCalls), EllesmereUI = suite })
        skin:registerEllesmere()
        suite.callback()
        skin:apply("button", frame())

        assert.are.equal(1, #euiCalls)
        assert.are.same({}, elvCalls)
    end)

    it("falls back to ElvUI or the game's look when EllesmereUI skinning is off", function()
        local calls = {}
        local suite = fakeEllesmere(calls, { enabled = false })
        local skin = skinWith({ EllesmereUI = suite })
        skin:registerEllesmere()
        suite.callback()

        skin:apply("button", frame())

        assert.are.same({}, calls)
        assert.are.equal("Forever", skin:status().suite)
    end)

    it("stops using a suite for the session after it fails", function()
        local calls = {}
        local suite = fakeEllesmere(calls, { failOn = "Button" })
        local skin = skinWith({ EllesmereUI = suite })
        skin:registerEllesmere()
        suite.callback()

        skin:apply("button", frame())
        skin:apply("window", frame())

        assert.are.same({}, calls)
        local status = skin:status()
        assert.are.equal("Forever", status.suite)
        assert.is_truthy(status.lastError:find("^EllesmereUI: .*broken Button"))

        local elvCalls = {}
        local elv = skinWith({ ElvUI = fakeElvUI(elvCalls, { failOn = "HandleButton" }) })
        elv:apply("button", frame())
        elv:apply("window", frame())
        assert.are.same({}, elvCalls)
        assert.is_truthy(elv:status().lastError:find("^ElvUI: "))
    end)

    it("uses only the look the player chose for the session", function()
        local elvCalls, euiCalls = {}, {}
        local suite = fakeEllesmere(euiCalls)
        local globals = { ElvUI = fakeElvUI(elvCalls), EllesmereUI = suite }
        local looks = {}
        for _, look in ipairs({ "forever", "elvui", "ellesmere", "partyforge" }) do
            local skin = skinWith(globals, look)
            skin:registerEllesmere()
            suite.callback()
            looks[look] = skin:status().suite
        end
        skinWith(globals, "forever"):apply("button", frame())
        skinWith(globals, "elvui"):apply("button", frame())

        assert.are.same(
            { forever = "Forever", elvui = "ElvUI", ellesmere = "EllesmereUI", partyforge = "PartyForge" },
            looks
        )
        assert.are.equal(1, #elvCalls)
        assert.are.same({}, euiCalls)
        assert.are.equal("Forever", skinWith({}, "elvui"):status().suite)
        assert.are.equal("Forever", skinWith({}, "ellesmere"):status().suite)
    end)

    it("gives the PartyForge look's colours only while it is in use", function()
        assert.are.equal(ns.ForgeLook.PALETTE, skinWith({}, "partyforge"):palette())
        assert.is_nil(skinWith({}, "forever"):palette())
        assert.is_nil(skinWith({}, "auto"):palette())
    end)

    it("drops the PartyForge look for the session if painting fails", function()
        local skin = skinWith({}, "partyforge")

        skin:apply("button", frame())

        local status = skin:status()
        assert.are.equal("Forever", status.suite)
        assert.is_truthy(status.lastError:find("^PartyForge: "))
        assert.is_nil(skin:palette())
    end)

    it("offers a suite's look only while that suite is loaded", function()
        assert.are.same({ "auto", "forever", "partyforge" }, skinWith({}):availableLooks())
        assert.are.same(
            { "auto", "forever", "partyforge", "ellesmere", "elvui" },
            skinWith({ EllesmereUI = fakeEllesmere({}), ElvUI = fakeElvUI({}) }):availableLooks()
        )
    end)

    it("survives a registration that throws", function()
        local skin = skinWith({
            EllesmereUI = {
                RegisterSkin = function()
                    error("nope")
                end,
            },
        })

        assert.is_false(skin:registerEllesmere())
    end)
end)
