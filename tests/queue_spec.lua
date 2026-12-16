local GameWorld = require("support.game_world")
local FakeCatalog = require("support.fake_catalog")

local DEADMINES, ULDAMAN, UBRS = 799, 807, 837
local ROLES = {
    tank = { tank = true, healer = false, damage = false },
    healer = { tank = false, healer = true, damage = false },
    dps = { tank = false, healer = false, damage = true },
}

local function player(world, first, surname, options)
    options = options or {}
    options.first, options.surname = first, surname
    options.lfgList = options.lfgList or FakeCatalog.lfgList()
    options.classRoles = options.classRoles or ROLES.dps
    return world.client(options)
end

-- A saved PartyForge user, as if met before.
local function knows(...)
    local peers = {}
    for _, name in ipairs({ ... }) do
        peers[name] = { shard = 47, level = 60, seen = 990, version = "PF-0.0.0-dev" }
    end
    return { schema = 1, peers = { Horde = peers } }
end

local function owners(client)
    local names = {}
    for _, entry in ipairs(client.api().Queue.status().entries) do
        names[#names + 1] = entry.id
    end
    return names
end

local function queueMessages(world, name, distribution)
    local out = {}
    for _, entry in ipairs(world.sentBy(name, distribution)) do
        if entry.message:match("^Q[01];") then
            out[#out + 1] = entry
        end
    end
    return out
end

describe("Queue network", function()
    it("tells guildmates and the hidden channel, and hides the channel from chat", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit", { guild = "Forge", classRoles = ROLES.tank })
        local bo = player(world, "Bo", "Dax", { guild = "Forge" })
        local stranger = player(world, "Lo", "Nely")
        world.loginAll()
        stranger.api().Queue.join({ ULDAMAN })

        assert.is_true(ji.api().Queue.join({ DEADMINES, ULDAMAN }))

        assert.are.equal(
            "Q1;0;" .. ji.api().Queue.status().session .. ";1;0;799,807;Ji Unit:t",
            queueMessages(world, "Ji Unit", "GUILD")[1].message
        )
        assert.are.same({ "Ji Unit" }, owners(bo))
        assert.are.same({ "Ji Unit" }, owners(stranger))
        assert.are.same({}, owners(ji))
        world.advance(61)
        assert.are.same({ "Lo Nely" }, owners(ji))
        assert.is_not_nil(ji.joined.PartyForgeQueue)
        assert.is_nil(bo.joined.PartyForgeQueue)
        assert.are.same({ "PartyForgeQueue" }, ji.chatWindows[1].removed)
        assert.are.same({ "PartyForgeQueue" }, ji.chatWindows[2].removed)
        assert.is_true(ji.prefixes.PartyForgeQ)
    end)

    it("whispers PartyForge users it knows and passes first-hand entries on once", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit", { savedVariables = knows("Bo Dax", "Og User") })
        local bo = player(world, "Bo", "Dax", { savedVariables = knows("Mo Rell") })
        local mo = player(world, "Mo", "Rell", { savedVariables = knows("Ji Unit") })
        ji.db().peers.Horde["Og User"].version = "0.6.3"
        world.loginAll()
        world.advance(1)

        ji.api().Queue.join({ DEADMINES })
        world.advance(2)

        local to = {}
        for _, entry in ipairs(queueMessages(world, "Ji Unit", "WHISPER")) do
            to[#to + 1] = entry.to
        end
        assert.are.same({ "Bo Dax" }, to)
        assert.are.same({ "Ji Unit" }, owners(bo))
        assert.are.same({ "Ji Unit" }, owners(mo))
        assert.are.equal("1", queueMessages(world, "Bo Dax", "WHISPER")[1].message:match("^Q1;(%d)"))
        assert.are.same({}, queueMessages(world, "Mo Rell", "WHISPER"))

        world.advance(200)
        assert.are.same({ "Ji Unit" }, owners(mo))
        assert.are.equal(2, #queueMessages(world, "Bo Dax", "WHISPER"))
        ji.api().Queue.leave()
        world.advance(2)
        assert.are.same({}, owners(mo))
    end)

    it("takes the entry back out on leaving the queue or joining a party", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit", { guild = "Forge" })
        local bo = player(world, "Bo", "Dax", { guild = "Forge" })
        world.loginAll()
        ji.api().Queue.join({ DEADMINES })

        ji.api().Queue.leave()

        assert.are.same({}, owners(bo))
        assert.is_false(ji.api().Queue.status().queued)
        assert.is_nil(ji.joined.PartyForgeQueue)
        bo.api().Queue.join({ DEADMINES })
        bo.options.groupSize = 2
        bo.fire("GROUP_ROSTER_UPDATE")
        assert.are.same({}, owners(ji))
        assert.is_false(bo.api().Queue.status().queued)
    end)

    it("announces again while queued and forgets entries that stop", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit")
        local bo = player(world, "Bo", "Dax")
        world.loginAll()
        bo.api().Queue.join({ DEADMINES })
        ji.api().Queue.join({ DEADMINES })

        world.advance(65)

        local sent = queueMessages(world, "Ji Unit", "CHANNEL")
        assert.are.equal(2, #sent)
        assert.are.equal("60", sent[2].message:match("^Q1;0;%x+;1;(%d+);"))
        assert.are.same({ "Ji Unit" }, owners(bo))
        world.channelsDeliver = false
        world.advance(140)
        assert.are.same({ "Ji Unit" }, owners(bo))
        world.advance(10)
        assert.are.same({}, owners(bo))
    end)

    it("previews the group five queued players would make", function()
        local world = GameWorld.new()
        local players = {
            player(world, "Ta", "Nk", { classRoles = ROLES.tank }),
            player(world, "He", "Al", { classRoles = ROLES.healer }),
            player(world, "Da", "One"),
            player(world, "Da", "Two"),
            player(world, "Da", "Three"),
        }
        world.loginAll()
        for _, client in ipairs(players) do
            client.api().Queue.join({ DEADMINES, ULDAMAN })
            world.advance(1)
        end
        world.advance(60)

        local preview = players[3].api().Queue.status().preview

        assert.are.equal(DEADMINES, preview.activity)
        assert.are.same({ "Ta Nk", "He Al", "Da One", "Da Two", "Da Three" }, preview.entries)
        assert.are.equal("healer", preview.roles["He Al"])
    end)

    it("hears no one when the channel carries nothing and no one else is known", function()
        local world = GameWorld.new()
        world.channelsDeliver = false
        local ji = player(world, "Ji", "Unit")
        local bo = player(world, "Bo", "Dax")
        world.loginAll()

        ji.api().Queue.join({ DEADMINES })
        bo.api().Queue.join({ DEADMINES })

        assert.are.same({}, owners(ji))
        assert.are.same({}, owners(bo))
        assert.are.equal(1, ji.api().Queue.status().channel.sent)
    end)

    it("refuses to queue a party, other activities, or a player with no roles", function()
        local world = GameWorld.new()
        local grouped = player(world, "Gr", "Oup", { groupSize = 3 })
        local roleless = player(world, "No", "Role", { classRoles = { tank = false, healer = false, damage = false } })
        local ji = player(world, "Ji", "Unit")
        assert.are.same({ false, "not started" }, { ji.api().Queue.join({ DEADMINES }) })
        world.loginAll()

        assert.are.same({ false, "only solo players can queue for now" }, { grouped.api().Queue.join({ DEADMINES }) })
        assert.are.same({ false, "no roles" }, { roleless.api().Queue.join({ DEADMINES }) })
        assert.are.same({ false, "no activities" }, { ji.api().Queue.join({}) })
        assert.are.same({ false, "not a five-player dungeon: 837" }, { ji.api().Queue.join({ DEADMINES, UBRS }) })
        assert.is_false(ji.api().Queue.status().queued)
    end)

    it("changes what it is queued for without losing its place", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit", { guild = "Forge" })
        local bo = player(world, "Bo", "Dax", { guild = "Forge" })
        world.loginAll()
        ji.api().Queue.join({ DEADMINES })
        local session = ji.api().Queue.status().session
        world.advance(10)

        assert.is_true(ji.api().Queue.join({ ULDAMAN }))

        local status = ji.api().Queue.status()
        assert.are.same({ session, 2, { ULDAMAN } }, { status.session, status.revision, status.activities })
        assert.are.same({ ULDAMAN }, bo.api().Queue.status().entries[1].activities)
        assert.are.equal(1000, bo.api().Queue.status().entries[1].since)
    end)

    it("drops queue messages from someone claiming to be another player", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit")
        world.loginAll()

        ji.fire("CHAT_MSG_ADDON", "PartyForgeQ", "Q1;0;ab;1;5;799;Bo Dax:t", "WHISPER", "Mal Lory")
        ji.fire("CHAT_MSG_ADDON", "PartyForgeQ", "garbage", "WHISPER", "Mal Lory")
        ji.fire("CHAT_MSG_ADDON", "PartyForgeQ", "Q1;1;ab;1;5;799;Ji Unit:t", "WHISPER", "Mal Lory")

        local status = ji.api().Queue.status()
        assert.are.same({}, owners(ji))
        assert.are.same({ ["not owner"] = 1, malformed = 1, own = 1 }, status.stats.dropped)
    end)
end)
