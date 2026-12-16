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

describe("Forming a queued group", function()
    local ORDER = {
        { "Ta", "Nk", ROLES.tank },
        { "He", "Al", ROLES.healer },
        { "Da", "One", ROLES.dps },
        { "Da", "Two", ROLES.dps },
        { "Da", "Three", ROLES.dps },
    }

    local function five(world, extra)
        local clients = {}
        for index, spec in ipairs(extra or ORDER) do
            local invited = {}
            local client = player(world, spec[1], spec[2], {
                classRoles = spec[3],
                globals = {
                    C_PartyInfo = {
                        InviteUnit = function(name)
                            invited[#invited + 1] = name
                        end,
                    },
                },
            })
            client.invited = invited
            clients[index] = client
        end
        world.loginAll()
        for _, client in ipairs(clients) do
            client.api().Queue.join({ DEADMINES })
            world.advance(1)
        end
        world.advance(2)
        return clients
    end

    local function view(client)
        return client.ns.Boot.queueMatcher():view()
    end

    local function matcher(client)
        return client.ns.Boot.queueMatcher()
    end

    local function phases(clients)
        local out = {}
        for index, client in ipairs(clients) do
            local shown = view(client)
            out[index] = shown and shown.phase or "none"
        end
        return out
    end

    local function joinParty(leader, members)
        for _, client in ipairs(members) do
            local units, party = {}, {}
            for _, other in ipairs(members) do
                if other ~= client then
                    local first, surname = other.fullName:match("^(%S+) (%S+)$")
                    units["party" .. (#party + 1)] = { first = first, surname = surname }
                    party[#party + 1] = { name = other.fullName }
                end
            end
            if client ~= leader then
                local first, surname = leader.fullName:match("^(%S+) (%S+)$")
                units["party" .. (#party + 1)] = { first = first, surname = surname }
                party[#party + 1] = { name = leader.fullName }
            end
            client.options.units, client.options.party, client.options.groupSize = units, party, 5
        end
        for _, client in ipairs(members) do
            client.fire("GROUP_ROSTER_UPDATE")
        end
    end

    it("prompts all five, and the longest-waiting player invites once everyone joins", function()
        local world = GameWorld.new()
        local clients = five(world)

        assert.are.same({ "prompt", "prompt", "prompt", "prompt", "prompt" }, phases(clients))
        local prompt = view(clients[2])
        assert.are.equal(DEADMINES, prompt.activity)
        assert.are.equal("healer", prompt.role)
        assert.are.equal(5, #prompt.roster)
        assert.is_true(matcher(clients[2]):takeAlert())
        assert.is_false(matcher(clients[2]):takeAlert())

        for index = 5, 2, -1 do
            matcher(clients[index]):respond(true)
            world.advance(1)
        end
        world.advance(3)
        assert.are.equal("joined", view(clients[3]).roster[2].state)
        assert.are.equal("waiting", view(clients[3]).roster[1].state)
        assert.are.same({ "prompt", "joined", "joined", "joined", "joined" }, phases(clients))

        matcher(clients[1]):respond(true)
        world.advance(5)

        assert.are.same({ "forming", "forming", "forming", "forming", "forming" }, phases(clients))
        assert.is_true(view(clients[1]).isLeader)
        assert.are.equal("Ta Nk", view(clients[4]).leader)
        assert.is_false(view(clients[4]).isLeader)
        for _, client in ipairs(clients) do
            assert.is_false(client.api().Queue.status().queued)
        end

        matcher(clients[4]):inviteAll()
        assert.are.same({}, clients[4].invited)
        matcher(clients[1]):inviteAll()
        assert.are.same({ "He Al", "Da One", "Da Two", "Da Three" }, clients[1].invited)

        joinParty(clients[1], { clients[1], clients[2], clients[3] })
        assert.are.same({ "Da Two", "Da Three" }, view(clients[1]).missing)
        joinParty(clients[1], clients)
        assert.are.same({ "complete", "complete", "complete", "complete", "complete" }, phases(clients))
        matcher(clients[1]):dismiss()
        assert.is_nil(view(clients[1]))
    end)

    it("replaces a player who declines and takes them out of the queue", function()
        local world = GameWorld.new()
        local order = {}
        for index, spec in ipairs(ORDER) do
            order[index] = spec
        end
        order[6] = { "Sp", "Are", ROLES.dps }
        local clients = five(world, order)

        assert.are.equal("none", phases(clients)[6])
        matcher(clients[3]):respond(false)
        world.advance(3)

        assert.is_false(clients[3].api().Queue.status().queued)
        assert.is_nil(view(clients[3]))
        assert.are.equal("prompt", phases(clients)[6])
        local roster = view(clients[1]).roster
        assert.are.same({ "Sp Are", "waiting" }, { roster[3].name, roster[3].state })
        for _, index in ipairs({ 1, 2, 4, 5, 6 }) do
            matcher(clients[index]):respond(true)
            world.advance(1)
        end
        world.advance(5)
        assert.are.equal("forming", view(clients[6]).phase)
        assert.are.equal("Ta Nk", view(clients[6]).leader)
    end)

    it("takes a player who doesn't answer out of the queue and gives up after the refill limit", function()
        local world = GameWorld.new()
        local clients = five(world)
        for index = 1, 4 do
            matcher(clients[index]):respond(true)
        end

        world.advance(61)

        assert.is_nil(view(clients[5]))
        assert.is_false(clients[5].api().Queue.status().queued)
        assert.are.equal("vacant", view(clients[1]).roster[5].state)
        world.advance(65)
        for index = 1, 4 do
            assert.is_nil(view(clients[index]), tostring(index))
            assert.is_true(clients[index].api().Queue.status().queued, tostring(index))
        end
    end)

    it("ends the group when its builder declines, keeping the others queued", function()
        local world = GameWorld.new()
        local clients = five(world)
        matcher(clients[2]):respond(true)

        matcher(clients[1]):respond(false)
        world.advance(5)

        assert.are.same({ "none", "none", "none", "none", "none" }, phases(clients))
        assert.is_false(clients[1].api().Queue.status().queued)
        assert.is_true(clients[2].api().Queue.status().queued)
    end)

    it("lets go of a player who leaves the queue while asked", function()
        local world = GameWorld.new()
        local clients = five(world)

        clients[4].api().Queue.leave()
        world.advance(2)

        assert.is_nil(view(clients[4]))
        assert.are.equal("vacant", view(clients[1]).roster[4].state)
    end)
    local function whispersTo(world, from, to, kind)
        local out = {}
        for _, entry in ipairs(world.sentBy(from, "WHISPER")) do
            if entry.to == to and entry.message:sub(1, #kind) == kind then
                out[#out + 1] = entry.message
            end
        end
        return out
    end

    local function fromOutside(client, sender, message)
        client.fire("CHAT_MSG_ADDON", "PartyForgeQ", message, "WHISPER", sender)
    end

    it("is built only by the longest-waiting player", function()
        local world = GameWorld.new()
        local clients = five(world)

        assert.are.equal(1, #whispersTo(world, "Ta Nk", "Da Three", "R1;"))
        for index = 2, 5 do
            for _, entry in ipairs(world.sentBy(clients[index].fullName, "WHISPER")) do
                assert.is_nil(entry.message:match("^R1;"), entry.message)
            end
        end
    end)

    it("leaves building to a player who has waited longer", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit")
        world.loginAll()
        ji.api().Queue.join({ DEADMINES })
        world.advance(30)
        fromOutside(ji, "Gh Ost", "Q1;0;c1;1;900;799;Gh Ost:t")
        fromOutside(ji, "Hh Two", "Q1;0;c2;1;5;799;Hh Two:h")
        fromOutside(ji, "Dd One", "Q1;0;c3;1;5;799;Dd One:d")
        fromOutside(ji, "Dd Two", "Q1;0;c4;1;5;799;Dd Two:d")
        world.advance(3)

        assert.are.equal(4, #ji.api().Queue.status().entries)
        assert.is_nil(view(ji))
        for _, entry in ipairs(world.sentBy("Ji Unit", "WHISPER")) do
            assert.is_nil(entry.message:match("^R1;"), entry.message)
        end
    end)

    it("answers a hold for an old queue session gone, and one for a second group busy", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit")
        world.loginAll()
        ji.api().Queue.join({ DEADMINES })
        local session = ji.api().Queue.status().session

        fromOutside(ji, "Gh Ost", "R1;a1;ffff;1;799;d")
        fromOutside(ji, "Gh Ost", "R1;a2;" .. session .. ";1;799;d")
        fromOutside(ji, "Mo Re", "R1;a3;" .. session .. ";1;799;d")
        world.advance(2)

        assert.are.same({ "R2;a1;gone", "R2;a2;ok" }, whispersTo(world, "Ji Unit", "Gh Ost", "R2;"))
        assert.are.same({ "R2;a3;busy" }, whispersTo(world, "Ji Unit", "Mo Re", "R2;"))
    end)

    it("gives up on a group whose builder goes quiet after the player joins", function()
        local world = GameWorld.new()
        local ji = player(world, "Ji", "Unit")
        world.loginAll()
        ji.api().Queue.join({ DEADMINES })
        local session = ji.api().Queue.status().session
        fromOutside(ji, "Gh Ost", "R1;a1;" .. session .. ";1;799;d")
        fromOutside(ji, "Gh Ost", "G1;a1;799;Gh Ost:t:a,Ji Unit:d:w")
        matcher(ji):respond(true)

        world.advance(140)
        assert.are.equal("joined", view(ji).phase)
        world.advance(15)
        assert.is_nil(view(ji))
        assert.is_true(ji.api().Queue.status().queued)
    end)

    it("keeps a forming group when a late release arrives", function()
        local world = GameWorld.new()
        local clients = five(world)
        for index = 1, 5 do
            matcher(clients[index]):respond(true)
        end
        world.advance(5)
        local match = matcher(clients[2]).part.match

        fromOutside(clients[2], "Ta Nk", "Z1;" .. match)

        assert.are.equal("forming", view(clients[2]).phase)
    end)

    it("frees the slot of a player who joined and then leaves the queue", function()
        local world = GameWorld.new()
        local clients = five(world)
        matcher(clients[3]):respond(true)
        world.advance(4)
        assert.are.equal("joined", view(clients[1]).roster[3].state)

        clients[3].api().Queue.leave()
        world.advance(2)

        assert.are.equal("vacant", view(clients[1]).roster[3].state)
    end)

    it("doesn't send a release to a player who declined", function()
        local world = GameWorld.new()
        local clients = five(world)
        matcher(clients[3]):respond(false)
        world.advance(2)

        matcher(clients[1]):respond(false)
        world.advance(2)

        assert.are.same({}, whispersTo(world, "Ta Nk", "Da One", "Z1;"))
        assert.are.equal(1, #whispersTo(world, "Ta Nk", "Da Two", "Z1;"))
    end)

    it("offers a vacant slot to each solo player once", function()
        local world = GameWorld.new()
        local clients = five(world)
        fromOutside(clients[1], "Pa Ir", "Q1;0;ce;1;1000;799;Pa Ir:d,Ot Her:d")
        fromOutside(clients[1], "Gh Ost", "Q1;0;cd;1;900;799;Gh Ost:d")

        matcher(clients[3]):respond(false)
        world.advance(40)

        assert.are.equal(1, #whispersTo(world, "Ta Nk", "Gh Ost", "R1;"))
        assert.are.same({}, whispersTo(world, "Ta Nk", "Pa Ir", "R1;"))
    end)

    it("finds a replacement for a player whose prompt was never answered", function()
        local world = GameWorld.new()
        local clients = five(world)
        world.external["Gh Ost"] = function(message)
            local match = message:match("^R1;(%x+);")
            if match then
                fromOutside(clients[1], "Gh Ost", "R2;" .. match .. ";ok")
            end
        end
        fromOutside(clients[1], "Gh Ost", "Q1;0;cd;1;900;799;Gh Ost:d")
        for _, index in ipairs({ 1, 2, 4, 5 }) do
            matcher(clients[index]):respond(true)
        end
        matcher(clients[3]):respond(false)
        world.advance(5)
        assert.are.same({ "Gh Ost", "waiting" }, { view(clients[1]).roster[3].name, view(clients[1]).roster[3].state })

        world.advance(70)

        assert.are.equal("vacant", view(clients[1]).roster[3].state)
    end)
end)
