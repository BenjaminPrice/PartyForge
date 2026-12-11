local GameWorld = require("support.game_world")
local Upstream = require("support.opengroup_upstream")
local secret = require("support.secret")

local function horde(first, surname, options)
    options = options or {}
    options.first, options.surname = first, surname
    return options
end

describe("PartyForge boot", function()
    it("advertises its version, cut to OpenGroup's sixteen characters", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { guild = "Forge" }))
        world.loginAll()

        world.advance(11)

        local _, data = Upstream.parse(world.sentBy("Ji Unit", "GUILD")[1].message)
        assert.are.equal("PartyForge-0.0.0", data.version)
        assert.are.equal("0.6.2", data.shown)
        assert.are.equal(16, #data.version)
        assert.is_not_nil(ji.api().OpenGroup.status())
    end)

    it("registers nothing on the network before login", function()
        local world = GameWorld.new()
        local client = world.client(horde("Ji", "Unit"))

        assert.are.same({}, client.prefixes)
        assert.is_nil(client.api().OpenGroup.status())
        assert.is_nil(client.api().OpenGroup.ping("Anyone"))
    end)

    it("finds a guildmate running PartyForge and saves the peer per faction", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { guild = "Forge" }))
        local bo = world.client(horde("Bo", "Dax", { guild = "Forge", level = 52 }))
        world.loginAll()

        world.advance(15)

        assert.is_true(ji.prefixes.OpenGroup)
        assert.are.equal("H1;47;60;0.6.2;PartyForge-0.0.0", world.sentBy("Ji Unit", "GUILD")[1].message)
        local saved = ji.db().peers.Horde["Bo Dax"]
        assert.are.equal(52, saved.level)
        assert.are.equal(47, saved.shard)
        assert.are.equal("PartyForge-0.0.0", saved.version)
        assert.is_not_nil(bo.db().peers.Horde["Ji Unit"])
        assert.are.equal(1, ji.db().schema)
    end)

    it("greets saved peers at login and learns their answers", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", {
            savedVariables = { schema = 1, peers = { Horde = { ["Bo Dax"] = { shard = 3, level = 50, seen = 1 } } } },
        }))
        world.client(horde("Bo", "Dax"))
        world.loginAll()

        world.advance(9)
        assert.are.same({}, world.sentBy("Ji Unit", "WHISPER"))
        world.advance(2)

        assert.are.equal("Bo Dax", world.sentBy("Ji Unit", "WHISPER")[1].to)
        assert.are.equal(47, ji.db().peers.Horde["Bo Dax"].shard)
        assert.are.equal(1, ji.api().OpenGroup.status().peerCount)
    end)

    it("resets corrupt or unknown saved data", function()
        for _, saved in ipairs({ "corrupt", { schema = 2, peers = {} }, { schema = 1, peers = "bad" } }) do
            local world = GameWorld.new()
            local client = world.client(horde("Ji", "Unit", { savedVariables = saved }))
            world.loginAll()

            assert.are.same({ schema = 1, peers = { Horde = {} } }, client.db())
        end
    end)

    it("only listens while OpenGroup itself is loaded", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { guild = "Forge", openGroupLoaded = true, friends = { "Pal" } }))
        world.client(horde("Bo", "Dax", { guild = "Forge" }))
        world.loginAll()

        world.advance(30)

        assert.are.same({}, world.sentBy("Ji Unit"))
        assert.is_not_nil(ji.db().peers.Horde["Bo Dax"])
        assert.is_true(ji.api().OpenGroup.status().passive)
    end)

    it("says hello to online friends twenty seconds after login", function()
        local world = GameWorld.new()
        world.client(horde("Ji", "Unit", { friends = { "Pal Friend" } }))
        world.loginAll()

        world.advance(19)
        assert.are.same({}, world.sentBy("Ji Unit", "WHISPER"))
        world.advance(2)

        local sent = world.sentBy("Ji Unit", "WHISPER")
        assert.are.equal("Pal Friend", sent[1].to)
    end)

    it("hides the not-found line for its own probe and keeps others", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit"))
        world.loginAll()

        ji.fire("CHAT_MSG_WHISPER", "hi", "Gone Player")
        world.advance(1)
        ji.system("No player named 'Someone Else' is currently playing.")
        ji.system("You are now AFK.")

        assert.are.same({ "No player named 'Gone Player' is currently playing." }, ji.hidden)
        assert.are.same({
            "No player named 'Someone Else' is currently playing.",
            "You are now AFK.",
        }, ji.shown)
    end)

    it("answers an unmodified OpenGroup hello on whisper", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit"))
        local replies = {}
        world.external["Og User"] = function(message)
            replies[#replies + 1] = message
        end
        world.loginAll()

        ji.fire("CHAT_MSG_ADDON", "OpenGroup", Upstream.hello(12, 58), "WHISPER", "Og User")
        world.advance(1)

        local kind, data = Upstream.parse(replies[1])
        assert.are.equal("A1", kind)
        assert.are.equal("PartyForge-0.0.0", data.version)
        assert.are.equal("0.6.3-beta", ji.db().peers.Horde["Og User"].version)
    end)

    it("ignores other prefixes and secret event arguments", function()
        local hidden = secret.new()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { secrets = { [hidden] = true } }))
        world.loginAll()

        ji.fire("CHAT_MSG_ADDON", "Other", Upstream.hello(12, 58), "WHISPER", "Og User")
        ji.fire("CHAT_MSG_ADDON", "OpenGroup", hidden, "WHISPER", "Og User")
        ji.fire("CHAT_MSG_ADDON", "OpenGroup", Upstream.hello(12, 58), "WHISPER", hidden)
        ji.fire("CHAT_MSG_WHISPER", "hi", hidden)
        world.advance(30)

        assert.are.same({}, ji.db().peers.Horde)
        assert.are.equal(0, ji.api().OpenGroup.status().failures.count)
    end)

    it("uses the shard seen in channel events when the channel list has none", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { guild = "Forge", channels = {} }))
        world.loginAll()

        ji.fire("CHAT_MSG_CHANNEL_NOTICE", "YOU_CHANGED", "", "", "2. Trade 31", "", "", 0, 2, "Trade 31")
        world.advance(11)

        assert.are.equal(31, ji.api().OpenGroup.status().shard)
        assert.are.equal("H1;31;60;0.6.2;PartyForge-0.0.0", world.sentBy("Ji Unit", "GUILD")[1].message)
    end)

    it("greets the party when the roster changes", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { group = "g1", groupSize = 2 }))
        world.client(horde("Bo", "Dax", { group = "g1", groupSize = 2 }))
        world.loginAll()

        ji.fire("GROUP_ROSTER_UPDATE")

        assert.are.equal("PARTY", world.sentBy("Ji Unit")[1].distribution)
        world.advance(1)
        assert.is_not_nil(ji.db().peers.Horde["Bo Dax"])
    end)

    it("pings through the public API", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit"))
        world.client(horde("Bo", "Dax"))
        world.loginAll()

        local token = ji.api().OpenGroup.ping("Bo Dax")
        world.advance(1)

        assert.is_string(token)
        assert.are.equal("Bo Dax", ji.api().OpenGroup.status().pings[1].name)
    end)

    it("passes an OpenGroup leader's listing on to other PartyForge users, who check with the leader", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { guild = "Forge" }))
        local bo = world.client(horde("Bo", "Dax", { guild = "Forge" }))
        local toLeader = {}
        world.external["Og Lead"] = function(message)
            toLeader[#toLeader + 1] = message
        end
        world.loginAll()
        world.advance(15)
        local listing = Upstream.listing({
            leader = "Og Lead",
            seq = 3,
            shard = 12,
            level = 58,
            size = 2,
            age = 0,
            hops = 0,
            class = "PRIEST",
            need = 5,
            cat = 2,
            acts = { 1234 },
            title = "Scholo",
            note = "",
        })

        ji.fire("CHAT_MSG_ADDON", "OpenGroup", listing, "WHISPER", "Og Lead")
        world.advance(2)

        local seenByJi = ji.api().OpenGroup.listings()
        assert.are.equal(1, #seenByJi)
        assert.are.equal("Scholo", seenByJi[1].title)
        assert.is_false(seenByJi[1].unconfirmed)
        local seenByBo = bo.api().OpenGroup.listings()
        assert.are.equal("Og Lead", seenByBo[1].leader)
        assert.are.equal(1, seenByBo[1].hops)
        assert.is_true(seenByBo[1].unconfirmed)
        local kind = Upstream.parse(toLeader[1])
        assert.are.equal("H1", kind)

        bo.fire("CHAT_MSG_ADDON", "OpenGroup", listing, "WHISPER", "Og Lead")
        assert.is_false(bo.api().OpenGroup.listings()[1].unconfirmed)
        assert.are.equal(1, ji.api().OpenGroup.status().listingCount)
    end)

    it("has no listings before login", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit"))

        assert.is_nil(ji.api().OpenGroup.listings())
    end)
end)
