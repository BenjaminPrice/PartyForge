local GameWorld = require("support.game_world")
local Upstream = require("support.opengroup_upstream")
local FakeCatalog = require("support.fake_catalog")
local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Party = ns.Party
local Publisher = ns.OpenGroupPublisher
local Codec = ns.OpenGroupCodec

local BRD = 811

local function horde(first, surname, options)
    options = options or {}
    options.first, options.surname = first, surname
    return options
end

-- Two PartyForge users in one guild who have found each other; ji can list.
local function pair(jiOptions)
    local world = GameWorld.new()
    jiOptions = jiOptions or {}
    jiOptions.guild, jiOptions.lfgList, jiOptions.finder = "Forge", FakeCatalog.lfgList(), jiOptions.finder or {}
    local ji = world.client(horde("Ji", "Unit", jiOptions))
    local bo = world.client(horde("Bo", "Dax", { guild = "Forge", lfgList = FakeCatalog.lfgList() }))
    world.loginAll()
    world.advance(15)
    return world, ji, bo
end

local function own(client)
    return client.ns.Boot.ownListing()
end

local function lastSent(world, from, prefix)
    local found
    for _, entry in ipairs(world.sentBy(from, "WHISPER")) do
        if entry.message:sub(1, #prefix) == prefix then
            found = entry
        end
    end
    return found
end

local function calls(client, kind)
    local out = {}
    for _, call in ipairs(client.options.finder.calls) do
        if call.kind == kind then
            out[#out + 1] = call.data or kind
        end
    end
    return out
end

local SOLO_DRAFT = {
    activities = { BRD },
    title = "Healer LF BRD",
    note = "Can heal or DPS, no rush",
    roles = { healer = true, damage = true },
}

describe("Posting your own listing", function()
    it("lists a solo player on OpenGroup with title, note and roles, and in the game's Group Finder", function()
        local world, ji, bo = pair()

        assert.is_true(own(ji):post(SOLO_DRAFT))
        world.advance(1)

        local listing = bo.api().Discovery.get("opengroup:Ji Unit")
        assert.are.equal("player", listing.kind)
        assert.are.equal("Can heal or DPS, no rush", listing.note.text)
        assert.are.equal("Blackrock Depths", listing.activityInfo[1].name)

        local kind, data = Upstream.parse(lastSent(world, "Ji Unit", "L1;").message)
        assert.are.equal("L1", kind)
        assert.are.equal("Healer LF BRD", data.title)
        assert.are.equal(Party.HEALER + Party.DAMAGE, data.need)
        assert.are.equal(2, data.cat)
        assert.are.same({ BRD }, data.acts)
        assert.are.equal("PRIEST", data.class)
        assert.are.equal(1, data.size)

        assert.are.same({ { tank = false, healer = true, dps = true } }, calls(ji, "SetRoles"))
        assert.are.same({ { activityIDs = { BRD }, newPlayerFriendly = false } }, calls(ji, "CreateListing"))
        assert.are.equal("listed", own(ji):status().finder.result)
        assert.are.equal(1, own(ji):status().network.reached)
    end)

    it("leaves out roles the player's class can't play", function()
        local world, ji = pair({ class = "MAGE", classRoles = { tank = false, healer = false, damage = true } })

        assert.is_false(own(ji):canPlay("healer"))
        own(ji):post({ activities = { BRD }, roles = { tank = true, healer = true, damage = true } })
        world.advance(1)

        local _, data = Upstream.parse(lastSent(world, "Ji Unit", "L1;").message)
        assert.are.equal(Party.DAMAGE, data.need)
        assert.are.same({ { tank = false, healer = false, dps = true } }, calls(ji, "SetRoles"))
        local ok, reason = own(ji):canPost({ activities = { BRD }, roles = { healer = true } })
        assert.is_false(ok)
        assert.are.equal("Choose at least one role.", reason)
    end)

    it("keeps the game's saved roles when they already match", function()
        local _, ji = pair()
        ji.options.finder.roles = { tank = false, healer = true, dps = true }

        own(ji):post(SOLO_DRAFT)

        assert.are.same({}, calls(ji, "SetRoles"))
    end)

    it("lists a party leader's group with the roles the party still needs and its members", function()
        local world, ji = pair({
            groupSize = 3,
            role = "HEALER",
            party = { { class = "WARRIOR", level = 58, role = "TANK" }, { class = "MAGE", level = 57 } },
        })

        ji.options.finder.roles = { tank = true, healer = false, dps = false }
        own(ji):post({ activities = { BRD }, title = "BRD arena", roles = { healer = true } })
        world.advance(1)

        local _, data = Upstream.parse(lastSent(world, "Ji Unit", "L1;").message)
        assert.are.equal(Party.DAMAGE, data.need)
        assert.are.equal(3, data.size)
        assert.are.equal(3, #data.members)
        assert.are.same({}, calls(ji, "SetRoles"))
        assert.are.equal(1, #calls(ji, "CreateListing"))
        assert.are.equal("group", own(ji):status().network.kind)
    end)

    it("says why a listing can't be posted", function()
        local world, ji = pair()
        local function reason(draft)
            local ok, why = own(ji):canPost(draft or SOLO_DRAFT)
            assert.is_false(ok)
            return why
        end

        assert.are.equal("Choose an activity or write a title.", reason({ title = "  ", roles = { healer = true } }))
        assert.is_true(own(ji):canPost({ title = "Questing in Felwood", roles = { damage = true } }))
        ji.options.inCombat = true
        assert.are.equal("You can post after combat.", reason())
        ji.options.inCombat = false
        ji.options.groupSize, ji.options.leader = 2, false
        assert.are.equal("Only the group leader can post for the group.", reason())
        ji.options.groupSize = 5
        assert.are.equal("Your group is full.", reason())
        ji.options.groupSize, ji.options.leader = 0, true
        ji.ns.Boot.preferences():setSource("opengroup", false)
        assert.are.equal("The OpenGroup network is turned off in PartyForge settings.", reason())

        local posted, why = own(ji):post(SOLO_DRAFT)
        assert.is_false(posted)
        assert.are.equal("The OpenGroup network is turned off in PartyForge settings.", why)
        assert.are.same({}, ji.options.finder.calls)
        assert.is_nil(lastSent(world, "Ji Unit", "L1;"))
    end)

    it("leaves posting to OpenGroup when it is installed", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { openGroupLoaded = true, finder = {} }))
        world.loginAll()

        local ok, reason = own(ji):canPost(SOLO_DRAFT)
        assert.is_false(ok)
        assert.are.equal("OpenGroup is installed: post your listing in OpenGroup.", reason)
    end)

    it("ignores what the game blocks for other addons", function()
        local world, ji = pair()

        own(ji):post(SOLO_DRAFT)
        ji.fire("ADDON_ACTION_BLOCKED", "OtherAddon", "CastSpellByName()")
        world.advance(1)

        assert.are.equal("listed", own(ji):status().finder.result)
    end)

    it("sends a level change it notices on its own within the change limit", function()
        local world, ji = pair()
        own(ji):post(SOLO_DRAFT)
        world.advance(50)

        ji.options.level = 61
        world.advance(6)

        local _, data = Upstream.parse(lastSent(world, "Ji Unit", "L1;").message)
        assert.are.equal(61, data.level)
    end)

    it("keeps the OpenGroup listing when the game refuses its own", function()
        local world, ji, bo = pair({ finder = { refuse = true } })

        own(ji):post(SOLO_DRAFT)
        world.advance(1)

        assert.are.equal("refused", own(ji):status().finder.result)
        assert.is_not_nil(bo.api().Discovery.get("opengroup:Ji Unit"))
        own(ji):delist()
        assert.are.same({}, calls(ji, "RemoveListing"))
    end)

    it("updates a listing in the game's Group Finder and never removes one the player made there", function()
        local world, ji = pair()
        ji.options.finder.active = true

        own(ji):post(SOLO_DRAFT)
        world.advance(1)
        assert.are.equal(1, #calls(ji, "UpdateListing"))
        own(ji):delist()
        world.advance(1)
        assert.are.equal(1, #calls(ji, "RemoveListing"))

        ji.options.finder.active = true
        world.advance(1)
        own(ji):delist()
        assert.are.equal(1, #calls(ji, "RemoveListing"))
        assert.is_false(own(ji):isListed())
    end)

    it("delists from both with one click", function()
        local world, ji, bo = pair()
        own(ji):post(SOLO_DRAFT)
        world.advance(1)
        assert.is_true(own(ji):isListed())

        own(ji):delist()
        world.advance(1)

        assert.is_nil(bo.api().Discovery.get("opengroup:Ji Unit"))
        assert.are.equal(1, #calls(ji, "RemoveListing"))
        assert.is_false(own(ji):isListed())
        assert.is_nil(own(ji):status().network)
    end)

    it("waits for combat to end before taking down the game's listing", function()
        local world, ji = pair()
        own(ji):post(SOLO_DRAFT)
        world.advance(1)
        ji.options.inCombat = true

        own(ji):delist()

        assert.are.same({}, calls(ji, "RemoveListing"))
        assert.are.equal("combatRemove", own(ji):status().finder.result)
        assert.is_true(own(ji):isListed())
        ji.options.inCombat = false
        own(ji):delist()
        assert.are.equal(1, #calls(ji, "RemoveListing"))
    end)

    it("sends the listing to users who greet the player", function()
        local world = GameWorld.new()
        local ji = world.client(horde("Ji", "Unit", { lfgList = FakeCatalog.lfgList(), finder = {} }))
        world.loginAll()
        own(ji):post(SOLO_DRAFT)
        local ka = world.client(horde("Ka", "Ren", {
            lfgList = FakeCatalog.lfgList(),
            savedVariables = { schema = 1, peers = { Horde = { ["Ji Unit"] = { shard = 47, level = 60, seen = 1 } } } },
        }))
        ka.fire("PLAYER_LOGIN")

        world.advance(11)

        local listing = ka.api().Discovery.get("opengroup:Ji Unit")
        assert.are.equal("Healer LF BRD", listing.title.text)
        assert.are.equal(0, listing.trust.hops)
    end)

    it("withdraws a solo listing from OpenGroup when the player joins a group", function()
        local world, ji, bo = pair()
        own(ji):post(SOLO_DRAFT)
        world.advance(1)

        ji.options.groupSize = 2
        ji.options.party = { { class = "WARRIOR", level = 60, role = "TANK" } }
        ji.fire("GROUP_ROSTER_UPDATE")
        world.advance(1)

        assert.is_nil(bo.api().Discovery.get("opengroup:Ji Unit"))
        assert.is_nil(own(ji):status().network)
    end)

    it("stops sending and forgets the listing when the OpenGroup network is turned off", function()
        local world, ji = pair()
        own(ji):post(SOLO_DRAFT)
        local sent = #world.sentBy("Ji Unit", "WHISPER")

        ji.ns.Boot.preferences():setSource("opengroup", false)
        world.advance(200)

        assert.are.equal(sent, #world.sentBy("Ji Unit", "WHISPER"))
        assert.is_nil(own(ji):status().network)
    end)
end)

local function group(size, leader)
    local members = { { class = "PRIEST", level = 60, role = Party.HEALER } }
    for index = 2, size do
        members[index] = { class = "WARRIOR", level = 60, role = index == 2 and Party.TANK or Party.DAMAGE }
    end
    return { size = size, isLeader = leader ~= false, members = members }
end

-- A publisher over named live users, with the party and clock under the test's control.
local function publisher(options)
    options = options or {}
    local state = {
        now = 1000,
        sent = {},
        silent = false,
        saved = options.saved or {},
        party = options.party or group(1),
    }
    local names = {}
    for index = 1, options.peers or 30 do
        names[index] = string.format("Peer %02d", index)
    end
    state.publisher = Publisher.new({
        now = function()
            return state.now
        end,
        saved = state.saved,
        peers = {
            recent = function(_, max)
                local out = {}
                for index = 1, math.min(max or #names, #names) do
                    out[index] = names[#names - index + 1]
                end
                return out
            end,
        },
        send = function(name, message)
            state.sent[#state.sent + 1] = { to = name, message = message }
            return true
        end,
        silent = function()
            return state.silent
        end,
        me = function()
            return "Ji Unit"
        end,
        shard = function()
            return 47
        end,
        party = function()
            return state.party
        end,
        excluded = function()
            return false
        end,
    })
    function state.take()
        local out = state.sent
        state.sent = {}
        return out
    end
    return state
end

local function targets(sent)
    local out = {}
    for index, entry in ipairs(sent) do
        out[index] = entry.to
    end
    return out
end

describe("OpenGroupPublisher", function()
    it("sends to twenty-five live users in name order and the next ones ninety seconds later", function()
        local state = publisher()
        state.publisher:post({ activities = { BRD }, roles = Party.HEALER })

        local first = targets(state.take())
        assert.are.equal(25, #first)
        assert.are.equal("Peer 01", first[1])
        assert.are.equal("Peer 25", first[25])

        state.now = state.now + 89
        state.publisher:tick()
        assert.are.same({}, state.take())
        state.now = state.now + 1
        state.publisher:tick()
        local second = targets(state.take())
        assert.are.same({ "Peer 26", "Peer 27", "Peer 28", "Peer 29", "Peer 30", "Peer 01" }, {
            second[1],
            second[2],
            second[3],
            second[4],
            second[5],
            second[6],
        })
        assert.are.equal(25, #second)
    end)

    it("takes a new sequence number for every post, change and delist and keeps the counter", function()
        local saved = { seq = 41 }
        local state = publisher({ saved = saved, peers = 1, party = group(2) })

        state.publisher:post({ title = "Strat live", activities = {} })
        local _, posted = Codec.decode(state.take()[1].message)
        assert.are.equal(42, posted.seq)
        state.now = state.now + 60
        state.party = group(3)
        state.publisher:partyChanged()
        local _, changed = Codec.decode(state.take()[1].message)
        assert.are.equal(43, changed.seq)
        state.publisher:delist()
        local kind, delist = Codec.decode(state.take()[1].message)
        assert.are.equal("U1", kind)
        assert.are.equal(44, delist.seq)
        assert.are.equal(44, saved.seq)

        local repaired = { seq = "bad" }
        publisher({ saved = repaired }).publisher:post({ title = "x" })
        assert.are.equal(1, repaired.seq)
    end)

    it("sends party changes at most every forty-five seconds", function()
        local state = publisher({ peers = 1, party = group(2) })
        state.publisher:post({ activities = { BRD } })
        state.take()

        state.now = state.now + 10
        state.party = group(3)
        state.publisher:partyChanged()
        assert.are.same({}, state.take())
        state.publisher:partyChanged()
        state.now = state.now + 34
        state.publisher:tick()
        assert.are.same({}, state.take())
        state.now = state.now + 1
        state.publisher:tick()
        local _, data = Codec.decode(state.take()[1].message)
        assert.are.equal(3, data.size)

        state.now = state.now + 100
        state.publisher:partyChanged()
        state.publisher:tick()
        assert.are.equal(1, #state.take())
    end)

    it("withdraws a group listing when the leader changes, the group fills or breaks up", function()
        for _, party in ipairs({ group(3, false), group(5), group(1) }) do
            local state = publisher({ peers = 3, party = group(2) })
            state.publisher:post({ activities = { BRD } })
            state.take()

            state.party = party
            state.publisher:partyChanged()

            local sent = state.take()
            assert.are.equal(3, #sent)
            assert.are.equal("U1", Codec.decode(sent[1].message))
            assert.is_nil(state.publisher:status())
        end
    end)

    it("delists to the forty most recent users", function()
        local state = publisher({ peers = 60 })
        state.publisher:post({ activities = { BRD }, roles = Party.DAMAGE })
        state.take()

        assert.is_true(state.publisher:delist())

        local sent = state.take()
        assert.are.equal(40, #sent)
        assert.are.equal("Peer 60", sent[1].to)
        assert.is_false(state.publisher:delist())
    end)

    it("sends nothing while silent but keeps the listing", function()
        local state = publisher()
        state.silent = true

        state.publisher:post({ activities = { BRD }, roles = Party.TANK })
        state.now = state.now + 200
        state.publisher:tick()
        state.publisher:delist()
        state.publisher:post({ activities = { BRD }, roles = Party.TANK })

        assert.are.same({}, state.take())
        assert.is_nil(state.publisher:message())
        assert.are.equal(0, state.publisher:status().reached)
        state.silent = false
        assert.are.equal("L1", Codec.decode(state.publisher:message()))
    end)
end)

describe("Party", function()
    it("needs the roles missing from one tank, one healer and three damage", function()
        local function need(...)
            local members = {}
            for index, role in ipairs({ ... }) do
                members[index] = { role = role }
            end
            return Party.openRoles(members)
        end

        assert.are.equal(Party.TANK + Party.HEALER + Party.DAMAGE, need(0))
        assert.are.equal(Party.HEALER + Party.DAMAGE, need(Party.TANK))
        assert.are.equal(Party.TANK + Party.HEALER, need(0, 0, Party.DAMAGE))
        assert.are.equal(Party.DAMAGE, need(Party.TANK, Party.HEALER, 0))
        assert.are.equal(0, need(Party.TANK, Party.HEALER, 0, 0, 0))
    end)
end)
