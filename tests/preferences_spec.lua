local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Preferences = ns.Preferences

describe("Preferences", function()
    it("starts from the defaults and saves them", function()
        local saved = {}
        local preferences = Preferences.new(saved)

        assert.are.same({
            look = "auto",
            scale = 1,
            sources = { native = true, opengroup = true, chat = true, relay = true },
            rememberPeers = true,
            whispers = {},
            roleNames = {},
        }, saved)
        assert.are.equal("auto", preferences:sessionLook())
        assert.is_true(preferences:remembersPeers())
    end)

    it("keeps valid choices and repairs anything else", function()
        local kept = Preferences.new({
            look = "partyforge",
            scale = 0.85,
            sources = { native = false, opengroup = true, chat = false, relay = false },
            rememberPeers = false,
        })
        assert.are.equal("partyforge", kept:look())
        assert.are.equal(0.85, kept:scale())
        assert.is_false(kept:source("native"))
        assert.is_false(kept:source("chat"))
        assert.is_false(kept:remembersPeers())

        local repaired = {
            look = "neon",
            scale = 0 / 0,
            sources = { native = "no", extra = true },
            rememberPeers = "yes",
        }
        Preferences.new(repaired)
        assert.are.equal("auto", repaired.look)
        assert.are.equal(1, repaired.scale)
        assert.is_true(repaired.sources.native)
        assert.is_true(repaired.rememberPeers)
        assert.are.equal(1, Preferences.new({ sources = "bad" }):scale())
        assert.are.equal(1.3, Preferences.new({ scale = 9 }):scale())
        assert.are.equal(0.7, Preferences.new({ scale = 0.1 }):scale())
    end)

    it("keeps the session's look while a new one waits for a reload", function()
        local preferences = Preferences.new({ look = "forever" })
        local changes = {}
        preferences:subscribe(function(key)
            changes[#changes + 1] = key
        end)

        assert.is_true(preferences:setLook("partyforge"))
        assert.is_false(preferences:setLook("partyforge"))
        assert.is_false(preferences:setLook("neon"))

        assert.are.equal("partyforge", preferences:look())
        assert.are.equal("forever", preferences:sessionLook())
        assert.are.same({ "look" }, changes)
    end)

    it("rounds the scale to its steps and stays in range", function()
        local preferences = Preferences.new({})

        assert.is_true(preferences:setScale(0.87))
        assert.are.equal(0.85, preferences:scale())
        assert.is_false(preferences:setScale(0.86))
        assert.is_false(preferences:setScale("big"))
        preferences:setScale(5)
        assert.are.equal(1.3, preferences:scale())
    end)

    it("needs the OpenGroup network for groups from other shards", function()
        local preferences = Preferences.new({})
        local changes = 0
        preferences:subscribe(function(key)
            assert.are.equal("sources", key)
            changes = changes + 1
        end)

        assert.is_true(preferences:setSource("opengroup", false))
        assert.is_false(preferences:setSource("opengroup", false))
        assert.is_false(preferences:setSource("unknown", false))

        assert.is_true(preferences:source("relay"))
        assert.is_false(preferences:isOn("relay"))
        assert.is_false(preferences:isOn("opengroup"))
        assert.is_true(preferences:isOn("chat"))
        preferences:setSource("opengroup", true)
        assert.is_true(preferences:isOn("relay"))
        assert.are.equal(2, changes)
    end)

    it("remembers whether to keep OpenGroup users", function()
        local preferences = Preferences.new({})
        local changes = {}
        preferences:subscribe(function(key)
            changes[#changes + 1] = key
        end)

        assert.is_true(preferences:setRememberPeers(false))
        assert.is_false(preferences:setRememberPeers(false))

        assert.is_false(preferences:remembersPeers())
        assert.are.same({ "rememberPeers" }, changes)
    end)

    it("keeps the player's wording for each whisper, and the default when it matches or is empty", function()
        local saved = { whispers = { ask = "Hey {leader}!", invite = 5, other = "x" } }
        local preferences = Preferences.new(saved)
        local changes = {}
        preferences:subscribe(function(key)
            changes[#changes + 1] = key
        end)

        assert.are.same({ ask = "Hey {leader}!" }, saved.whispers)
        assert.are.equal("Hey {leader}!", preferences:whisperTemplate("ask"))
        assert.are.equal(ns.WhisperTemplate.DEFAULTS.invite, preferences:whisperTemplate("invite"))

        assert.is_true(preferences:setWhisperTemplate("invite", "Join {me}?"))
        assert.is_false(preferences:setWhisperTemplate("invite", "Join {me}?"))
        assert.is_true(preferences:setWhisperTemplate("ask", ns.WhisperTemplate.DEFAULTS.ask))
        assert.is_false(preferences:setWhisperTemplate("other", "x"))
        assert.is_true(preferences:setWhisperTemplate("invite", ""))
        assert.are.same({}, saved.whispers)
        assert.are.same({ "whispers", "whispers", "whispers" }, changes)
    end)
end)

describe("Role name preferences", function()
    it("keeps a typed name safe and short, and an empty or default name means the default", function()
        local saved = {}
        local preferences = Preferences.new(saved)

        assert.is_true(preferences:setRoleName("damage", "  |cffff0000Glass cannon of doom forever|r\n"))
        assert.are.equal("cffff0000Glass canno", preferences:roleName("damage"))
        assert.is_true(preferences:setRoleName("damage", "Damage"))
        assert.is_nil(saved.roleNames.damage)
        assert.is_false(preferences:setRoleName("mage", "Caster"))
        assert.are.equal("Tank", preferences:roleName("tank"))
    end)

    it("drops saved names that are empty or for unknown roles", function()
        local saved = { roleNames = { tank = "Prot", healer = "  ", wizard = "Caster" } }
        local preferences = Preferences.new(saved)

        assert.are.same({ tank = "Prot" }, saved.roleNames)
        assert.are.equal("Healer", preferences:roleName("healer"))
    end)
end)
