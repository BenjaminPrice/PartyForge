local GameWorld = require("support.game_world")
local Upstream = require("support.opengroup_upstream")
local secret = require("support.secret")
local FakeCatalog = require("support.fake_catalog")
local FakeNative = require("support.fake_native")

local function horde(first, surname, options)
    options = options or {}
    options.first, options.surname = first, surname
    return options
end

local function recipients(world, name)
    local out = {}
    for _, entry in ipairs(world.sentBy(name, "WHISPER")) do
        out[#out + 1] = entry.to
    end
    return out
end

describe("PartyForge boot", function()
    it("advertises its short client name and full version", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { guild = "Forge" }))
        world.loginAll()

        world.advance(11)

        local _, data = Upstream.parse(world.sentBy("Ji Unit", "GUILD")[1].message)
        assert.are.equal("PF-0.0.0-dev", data.version)
        assert.are.equal("0.6.2", data.shown)
        assert.is_true(#data.version <= 16)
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
        assert.are.equal("H1;47;60;0.6.2;PF-0.0.0-dev", world.sentBy("Ji Unit", "GUILD")[1].message)
        local saved = ji.db().peers.Horde["Bo Dax"]
        assert.are.equal(52, saved.level)
        assert.are.equal(47, saved.shard)
        assert.are.equal("PF-0.0.0-dev", saved.version)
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

            assert.are.same(
                { schema = 1, peers = { Horde = {} } },
                { schema = client.db().schema, peers = client.db().peers }
            )
            assert.are.equal("auto", client.db().settings.look)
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
        assert.are.equal("PF-0.0.0-dev", data.version)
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
        assert.are.equal("H1;31;60;0.6.2;PF-0.0.0-dev", world.sentBy("Ji Unit", "GUILD")[1].message)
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

    it("says hello to nearby players every two seconds and never inside instances", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", {
            units = {
                mouseover = { first = "Near", surname = "One" },
                nameplate1 = { first = "Near", surname = "Two" },
                nameplate2 = { first = "Ally", surname = "Guy", faction = "Alliance" },
            },
        }))
        world.loginAll()

        ji.fire("UPDATE_MOUSEOVER_UNIT")
        ji.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        ji.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
        world.advance(2.3)
        assert.are.same({ "Near One" }, recipients(world, "Ji Unit"))
        world.advance(2)
        assert.are.same({ "Near One", "Near Two" }, recipients(world, "Ji Unit"))
        assert.are.equal(2, ji.api().OpenGroup.status().received.probes.nearby)

        ji.options.inInstance = true
        ji.options.units.mouseover = { first = "Dungeon", surname = "Mate" }
        ji.fire("UPDATE_MOUSEOVER_UNIT")
        assert.are.equal(0, ji.api().OpenGroup.status().nearbyQueued)
    end)

    it("says hello to authors of group posts in world channels only", function()
        local hidden = secret.new()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { secrets = { [hidden] = true } }))
        world.loginAll()

        local function say(text, author, channel)
            ji.fire("CHAT_MSG_CHANNEL", text, author, "", "2. " .. channel, "", "", 0, 2, channel)
        end
        say("LFM BRD need tank", "Lead Er", "Trade 47")
        say("WTS bags", "Sell Er", "Trade 47")
        say("LFM BRD need tank", "Guild Er", "MyGuildChannel")
        say(hidden, "Hidden Text", "Trade 47")
        say("LFM BRD need tank", hidden, "LookingForGroup 47")
        world.advance(1)

        assert.are.same({ "Lead Er" }, recipients(world, "Ji Unit"))
        assert.are.equal(0, ji.api().OpenGroup.status().failures.count)
    end)

    it("says hello to new names from a /who the player ran", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { who = { "Who One", "Ji Unit", "Who Two" } }))
        world.loginAll()

        ji.fire("WHO_LIST_UPDATE")
        world.advance(1)

        assert.are.same({ "Who One", "Who Two" }, recipients(world, "Ji Unit"))
    end)

    it("builds the activity catalog at login and when the Group Finder's offer changes", function()
        local world = GameWorld.new()
        local lfgList = FakeCatalog.lfgList()
        local ji = world.client(horde("Ji", "Unit", { lfgList = lfgList }))

        assert.are.equal("Unknown activity 811", ji.api().Catalog.name(811))
        world.loginAll()
        assert.are.equal("Blackrock Depths", ji.api().Catalog.name(811))
        assert.is_true(ji.api().Catalog.matchable(837))
        assert.are.same({ 811 }, ji.api().Catalog.byAlias("brd"))
        assert.are.equal(34, #ji.api().Catalog.list("dungeon"))

        lfgList.GetAvailableCategories = function()
            return { 114 }
        end
        ji.fire("LFG_LIST_AVAILABILITY_UPDATE")
        assert.are.equal("Unknown activity 811", ji.api().Catalog.name(811))
        assert.are.equal(3, #ji.api().Catalog.list())
        assert.are.equal("raid", ji.api().Catalog.get(838).kind)
    end)

    it("shows OpenGroup listings in the discovery store with catalog names until they are delisted", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { lfgList = FakeCatalog.lfgList() }))
        world.loginAll()
        local revision = ji.api().Discovery.revision()

        ji.fire(
            "CHAT_MSG_ADDON",
            "OpenGroup",
            Upstream.listing({
                leader = "Og Lead",
                seq = 2,
                shard = 12,
                level = 55,
                size = 4,
                age = 0,
                hops = 0,
                class = "WARRIOR",
                need = 2,
                cat = 2,
                acts = { 811 },
                title = "",
                note = "last spot, healer",
            }),
            "WHISPER",
            "Og Lead"
        )

        local listings = ji.api().Discovery.list({ role = "healer", level = 55 })
        assert.are.equal(1, #listings)
        assert.are.equal("Blackrock Depths", listings[1].activityInfo[1].name)
        assert.are.equal("group", listings[1].kind)
        assert.are.equal("last spot, healer", listings[1].note.text)
        assert.is_true(ji.api().Discovery.revision() > revision)
        assert.are.equal("Og Lead", ji.api().Discovery.get("opengroup:Og Lead").owner.name)

        ji.fire("CHAT_MSG_ADDON", "OpenGroup", Upstream.unlist("Og Lead", 2), "WHISPER", "Og Lead")
        assert.are.same({}, ji.api().Discovery.list())
    end)

    it("shows the player's Group Finder results next to OpenGroup listings and drops them later", function()
        local world = GameWorld.new()
        local lfgList = FakeCatalog.lfgList()
        local native = FakeNative.install(lfgList, {
            {
                id = 7,
                activityIDs = { 811 },
                leaderName = nil,
                comment = "",
                members = {
                    FakeNative.member("PRIEST", 55, "HEALER", { isLeader = true, areaName = "Searing Gorge" }),
                    FakeNative.member("WARRIOR", 54, "TANK"),
                },
            },
        })
        local ji = world.client(horde("Ji", "Unit", { lfgList = lfgList }))
        world.loginAll()
        local before = ji.api().Discovery.sources().native
        assert.are.same({ searchedAt = nil, count = 0, paused = false, failures = 0, off = false }, before)

        ji.fire("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        local listing = ji.api().Discovery.get("native:7")
        assert.are.equal("loading", listing.owner.nameStatus)
        assert.are.equal("Blackrock Depths", listing.activityInfo[1].name)
        assert.are.equal("Searing Gorge", listing.where.zone)

        native.get(7).leaderName = "Na Lead"
        ji.fire("LFG_LIST_SEARCH_RESULT_UPDATED", 7)
        assert.are.equal("Na Lead", ji.api().Discovery.get("native:7").owner.name)

        ji.fire(
            "CHAT_MSG_ADDON",
            "OpenGroup",
            Upstream.listing({
                leader = "Na Lead",
                seq = 1,
                shard = 12,
                level = 55,
                size = 2,
                age = 0,
                hops = 0,
                class = "PRIEST",
                need = 4,
                cat = 2,
                acts = { 811 },
                title = "",
                note = "",
            }),
            "WHISPER",
            "Na Lead"
        )
        assert.are.same({ "opengroup:Na Lead" }, ji.api().Discovery.get("native:7").related)
        ji.fire("LFG_LIST_SEARCH_FAILED")
        local sources = ji.api().Discovery.sources()
        assert.are.same({ count = 1, off = false }, sources.opengroup)
        assert.are.equal(1, sources.native.count)
        assert.are.equal(1, sources.native.failures)

        world.advance(305)
        assert.is_nil(ji.api().Discovery.get("native:7"))
        assert.is_nil(ji.api().Discovery.sources().native.searchedAt)
        assert.are.same({ count = 0 }, ji.api().OpenGroup.status().failures)
    end)

    it("lists group posts from world channels, except the player's own, for ten minutes", function()
        local hidden = secret.new()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", {
            lfgList = FakeCatalog.lfgList(),
            secrets = { [hidden] = true },
            guids = { ["Player-1"] = "PRIEST", [hidden] = "MAGE" },
        }))
        world.loginAll()

        local function say(text, author, channel, guid)
            ji.fire("CHAT_MSG_CHANNEL", text, author, "", "2. " .. channel, "", "", 0, 2, channel, 0, 1, guid)
        end
        say("LFM BRD 3/5 need heals", "Lead Er", "LookingForGroup 47", "Player-1")
        say("LFG BRD tank", "Ji Unit", "LookingForGroup 47")
        say("LFM BRD need tank", "Guild Er", "MyGuildChannel")
        say("WTS bags", "Sell Er", "Trade 47")
        say("LFM BRD need tank", "Hid Den", "Trade 47", hidden)

        assert.is_nil(ji.api().Discovery.get("chat:Hid Den").owner.classFile)
        local listings = ji.api().Discovery.list({ sources = { "chat" }, kinds = { "group" }, role = "healer" })
        assert.are.equal(1, #listings)
        assert.are.equal("Lead Er", listings[1].owner.name)
        assert.are.equal("PRIEST", listings[1].owner.classFile)
        assert.are.equal("LookingForGroup", listings[1].where.channel)
        assert.are.equal("Blackrock Depths", listings[1].activityInfo[1].name)
        assert.are.same({ count = 2, off = false }, ji.api().Discovery.sources().chat)
        assert.are.equal("group", ji.api().Discovery.parsePost("LF1M BRD heals").kind)

        world.advance(605)
        assert.are.same({}, ji.api().Discovery.list({ sources = { "chat" } }))
        assert.are.equal(0, ji.api().OpenGroup.status().failures.count)
    end)

    it("lists other shards' Group Finder groups and chat posts from OpenGroup reporters", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { lfgList = FakeCatalog.lfgList() }))
        world.loginAll()
        local function whisper(message)
            ji.fire("CHAT_MSG_ADDON", "OpenGroup", message, "WHISPER", "Re Porter")
        end

        whisper(Upstream.hello(12, 60))
        for _, message in
            ipairs(Upstream.finderDigest(12, 1, {
                { leader = "Far Lead", act = 811, size = 3, need = 2, age = 0 },
            }))
        do
            whisper(message)
        end
        for _, message in
            ipairs(Upstream.chatDigest(12, 1, {
                { leader = "Far Poster", age = 0, act = 811, need = 2, size = 3, text = "LFM BRD need heals" },
            }))
        do
            whisper(message)
        end

        local group = ji.api().Discovery.get("relay:Far Lead")
        assert.are.equal("Blackrock Depths", group.activityInfo[1].name)
        assert.are.equal(12, group.where.shard)
        assert.are.equal("Re Porter", ji.api().Discovery.get("chat:Far Poster").trust.via)
        local sources = ji.api().Discovery.sources()
        assert.are.same({ finder = 1, chat = 1, off = false }, sources.relay)
        assert.are.same({ count = 1, off = false }, sources.chat)
        assert.are.equal(1, #ji.api().Discovery.list({ confirmedOnly = false, sources = { "relay" } }))
        assert.are.same({}, ji.api().Discovery.list({ confirmedOnly = true, sources = { "relay", "chat" } }))

        world.advance(305)
        assert.is_nil(ji.api().Discovery.get("relay:Far Lead"))
        assert.is_not_nil(ji.api().Discovery.get("chat:Far Poster"))
        world.advance(300)
        assert.is_nil(ji.api().Discovery.get("chat:Far Poster"))
        assert.are.equal(0, ji.api().OpenGroup.status().failures.count)
    end)

    it("has an empty discovery store before login", function()
        local ji = GameWorld.new().client(horde("Ji", "Unit"))

        assert.are.same({}, ji.api().Discovery.list())
        assert.is_nil(ji.api().Discovery.get("opengroup:Anyone"))
        assert.are.equal(0, ji.api().Discovery.revision())
        assert.is_nil(ji.api().Discovery.sources())
    end)
end)
