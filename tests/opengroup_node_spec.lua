local loader = require("support.addon_loader")
local Upstream = require("support.opengroup_upstream")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Node, SendQueue, Player = ns.OpenGroupNode, ns.SendQueue, ns.Player

local START = 1000000

local function newNode(options)
    options = options or {}
    local world = {
        now = START,
        clock = 50,
        shard = options.shard or 47,
        saved = options.saved or {},
        broadcasts = {},
        wire = {},
        ignored = options.ignored or {},
        group = options.group,
        inGuild = options.inGuild ~= false,
        tokens = 0,
    }
    local function isMe(name)
        return Player.short(name) == "Me Self"
    end
    world.queue = SendQueue.new({
        clock = function()
            return world.clock
        end,
        send = function(target, message)
            world.node:noteSent(target)
            world.wire[#world.wire + 1] = { to = target, message = message }
            return 0
        end,
    })
    world.peers = ns.OpenGroupPeers.new(world.saved, {
        now = function()
            return world.now
        end,
        short = Player.short,
        isMe = isMe,
    })
    world.listings = ns.OpenGroupListings.new({
        now = function()
            return world.now
        end,
    })
    world.node = Node.new({
        now = function()
            return world.now
        end,
        clock = function()
            return world.clock
        end,
        queue = world.queue,
        budget = ns.InboundBudget.new({
            clock = function()
                return world.clock
            end,
        }),
        peers = world.peers,
        broadcast = function(message, distribution)
            world.broadcasts[#world.broadcasts + 1] = { distribution = distribution, message = message }
        end,
        shard = function()
            return world.shard
        end,
        level = function()
            return 60
        end,
        clientVersion = "PF-0.1.0",
        isMe = isMe,
        short = Player.short,
        isIgnored = function(name)
            return world.ignored[Player.short(name)] == true
        end,
        inGuild = function()
            return world.inGuild
        end,
        groupDistribution = function()
            return world.group
        end,
        newToken = function()
            world.tokens = world.tokens + 1
            return "tok" .. world.tokens
        end,
        random = options.random or function(n)
            return n
        end,
        listings = world.listings,
        inCombat = function()
            return world.inCombat == true
        end,
        passive = options.passive,
        digests = options.digests,
    })

    -- Drains the queue and returns what went out as { to, message } pairs.
    function world.flush()
        world.wire = {}
        for _ = 1, 100 do
            world.clock = world.clock + 1
            world.queue:pump()
            if world.queue:size() == 0 then
                break
            end
        end
        return world.wire
    end

    function world.receive(message, sender, distribution)
        world.node:receive(message, distribution or "WHISPER", sender)
    end

    return world
end

local HELLO_OURS = "H1;47;60;0.6.2;PF-0.1.0"
local ANSWER_OURS = "A1;47;60;0.6.2;PF-0.1.0"

local function messagesTo(wire, name)
    local out = {}
    for _, item in ipairs(wire) do
        if item.to == name then
            out[#out + 1] = item.message
        end
    end
    return out
end

local function addPeers(world, count, shard, prefix)
    for index = 1, count do
        world.peers:add((prefix or "Peer ") .. index, shard, 60)
    end
end

describe("OpenGroupNode hello", function()
    it("answers an OpenGroup hello and records the peer", function()
        local world = newNode()

        world.receive(Upstream.hello(12, 58), "Ji Unit")

        assert.are.same({ ANSWER_OURS }, messagesTo(world.flush(), "Ji Unit"))
        assert.are.same({ shard = 12, level = 58, seen = START, version = "0.6.3-beta" }, world.saved["Ji Unit"])
    end)

    it("sends an answer OpenGroup reads as a peer without an update notice", function()
        local world = newNode()
        world.receive(Upstream.hello(12, 58), "Ji Unit")

        local kind, data = Upstream.parse(world.flush()[1].message)

        assert.are.equal("A1", kind)
        assert.are.same({ shard = 47, level = 60, shown = "0.6.2", version = "PF-0.1.0" }, data)
        assert.is_nil(Upstream.versionNumber(data.version))
    end)

    it("introduces up to twenty known peers, other shards first, in messages of ten", function()
        local world = newNode()
        addPeers(world, 15, 12, "Near ")
        addPeers(world, 15, 30, "Far ")

        world.receive(Upstream.hello(12, 58), "Ji Unit")
        local sent = messagesTo(world.flush(), "Ji Unit")

        assert.are.equal(3, #sent)
        local introduced, shards = {}, {}
        for index = 2, 3 do
            local kind, data = Upstream.parse(sent[index])
            assert.are.equal("X1", kind)
            for _, peer in ipairs(data.peers) do
                introduced[#introduced + 1] = peer.name
                shards[peer.shard] = (shards[peer.shard] or 0) + 1
            end
        end
        assert.are.equal(20, #introduced)
        assert.are.same({ [30] = 15, [12] = 5 }, shards)
        for _, name in ipairs(introduced) do
            assert.are_not.equal("Ji Unit", name)
        end
    end)

    it("answers the same sender at most every thirty seconds but always updates the peer", function()
        local world = newNode()
        world.receive(Upstream.hello(12, 58), "Ji Unit")
        world.flush()

        world.now = START + 29
        world.receive(Upstream.hello(13, 59), "Ji Unit")
        assert.are.same({}, world.flush())
        assert.are.equal(13, world.saved["Ji Unit"].shard)

        world.now = START + 30
        world.receive(Upstream.hello(13, 59), "Ji Unit")
        assert.are.same({ ANSWER_OURS }, messagesTo(world.flush(), "Ji Unit"))
    end)

    it("shares peers after an answer only when the peer is new", function()
        local world = newNode()
        addPeers(world, 2, 30)

        world.receive(Upstream.answer(12, 58), "Ji Unit")
        assert.are.equal(1, #messagesTo(world.flush(), "Ji Unit"))

        world.receive(Upstream.answer(12, 58), "Ji Unit")
        assert.are.same({}, world.flush())
    end)

    it("processes only hellos on guild, party and raid", function()
        local world = newNode()

        world.receive(Upstream.hello(12, 58), "Guildie", "GUILD")
        world.receive(Upstream.ping("x"), "Guildie", "GUILD")
        world.receive(Upstream.hello(12, 58), "Stranger", "CHANNEL")

        assert.are.same({ ANSWER_OURS }, messagesTo(world.flush(), "Guildie"))
        assert.is_nil(world.saved.Stranger)
        assert.are.equal(1, world.node.stats.received)
    end)
end)

describe("OpenGroupNode inbound guards", function()
    it("ignores ourselves, ignored players and malformed messages", function()
        local world = newNode({ ignored = { Pest = true } })

        world.receive(Upstream.hello(1, 1), "Me Self-Forever")
        world.receive(Upstream.hello(1, 1), "Pest")
        world.receive("H1;not;numbers", "Ji Unit")
        world.receive("ZZ;future", "Ji Unit")
        world.receive(nil, "Ji Unit")

        assert.are.same({}, world.flush())
        assert.are.equal(1, world.node.stats.ignored)
        assert.are.equal(2, world.node.stats.malformed)
        assert.are.same({}, world.saved)
    end)

    it("drops messages past a sender's budget", function()
        local world = newNode()
        for _ = 1, 25 do
            world.receive(Upstream.ping("x"), "Noisy")
        end

        assert.are.equal(20, #world.flush())
        assert.are.equal(5, world.node.stats.overBudget)
    end)

    it("counts message kinds that need no reply", function()
        local world = newNode()

        world.receive(Upstream.unlist("Ji Unit", 3), "Ji Unit")
        world.receive(Upstream.invited("BRD"), "Ji Unit")

        assert.are.same({ U1 = 1, I1 = 1 }, world.node.stats.kinds)
        assert.are.same({}, world.flush())
    end)
end)

describe("OpenGroupNode introductions and probes", function()
    it("says hello to introduced players in the slow lane", function()
        local world = newNode()
        world.peers:add("Known", 3, 60)
        world.queue:enqueue("Known", "A1;answer first")

        world.receive(Upstream.peerList({ { "New One", 5 }, { "Known", 3 }, { "Me Self", 47 } }), "Ji Unit")

        assert.are.same({
            { to = "Known", message = "A1;answer first" },
            { to = "New One", message = HELLO_OURS },
        }, world.flush())
        assert.are.equal(1, world.node.stats.probes.introduced)
    end)

    it("probes each introduced name once", function()
        local world = newNode()
        local names = {}
        for index = 1, 10 do
            names[#names + 1] = { "Stranger " .. index, 5 }
        end
        world.receive(Upstream.peerList(names), "A")
        world.receive(Upstream.peerList(names), "B")
        local more = {}
        for index = 11, 25 do
            more[#more + 1] = { "Stranger " .. index, 5 }
        end
        world.receive(Upstream.peerList({ unpack(more, 1, 10) }), "C")

        assert.are.equal(20, #world.flush())
    end)

    it("probes a name at most once per thirty minutes", function()
        local world = newNode()

        assert.is_true(world.node:probe("Stranger", "whisper"))
        world.now = START + 1799
        assert.is_false(world.node:probe("Stranger", "whisper"))
        world.now = START + 1800
        assert.is_true(world.node:probe("Stranger", "whisper"))
    end)

    it("never probes known peers, ignored players or ourselves", function()
        local world = newNode({ ignored = { Pest = true } })
        world.peers:add("Known", 3, 60)

        assert.is_false(world.node:probe("Known", "friend"))
        assert.is_false(world.node:probe("Pest", "friend"))
        assert.is_false(world.node:probe("Me Self", "friend"))
        assert.is_false(world.node:probe("", "friend"))
    end)

    it("greets friends and whisper partners", function()
        local world = newNode()

        assert.are.equal(2, world.node:greetFriends({ "Friend A", "Friend B", "Friend A" }))
        assert.is_true(world.node:noteWhisperPartner("Chatty"))

        assert.are.same({ friend = 2, whisper = 1 }, world.node.stats.probes)
        assert.are.equal(3, #world.flush())
    end)
end)

describe("OpenGroupNode login and group hellos", function()
    it("greets the twenty most recent peers, the guild and the group", function()
        local world = newNode({ group = "PARTY" })
        for index = 1, 25 do
            world.now = START + index
            world.peers:add("Peer " .. index, 5, 60)
        end

        world.node:greetKnownPeers()

        local wire = world.flush()
        assert.are.equal(20, #wire)
        assert.are.equal("Peer 25", wire[1].to)
        assert.are.equal(HELLO_OURS, wire[1].message)
        assert.are.same({
            { distribution = "GUILD", message = HELLO_OURS },
            { distribution = "PARTY", message = HELLO_OURS },
        }, world.broadcasts)
    end)

    it("skips the guild broadcast without a guild and the group one when solo", function()
        local world = newNode({ inGuild = false })

        world.node:greetKnownPeers()

        assert.are.same({}, world.broadcasts)
    end)

    it("greets a raid at most every thirty seconds", function()
        local world = newNode({ group = "RAID" })

        assert.is_true(world.node:greetGroup())
        world.now = START + 29
        assert.is_false(world.node:greetGroup())
        world.now = START + 30
        assert.is_true(world.node:greetGroup())
        assert.are.equal("RAID", world.broadcasts[2].distribution)
    end)
end)

describe("OpenGroupNode shard changes", function()
    it("tells fifteen recent live peers about a new shard at most every thirty seconds", function()
        local world = newNode()
        addPeers(world, 20, 5)
        world.peers:markOffline("Peer 1")

        assert.is_true(world.node:refreshShard())
        assert.are.same({}, world.flush())

        world.shard = 48
        assert.is_true(world.node:refreshShard())
        local wire = world.flush()
        assert.are.equal(15, #wire)
        assert.are.equal("H1;48;60;0.6.2;PF-0.1.0", wire[1].message)
        assert.are.same({}, messagesTo(wire, "Peer 1"))

        world.now = START + 10
        world.shard = 49
        assert.is_true(world.node:refreshShard())
        assert.are.same({}, world.flush())
    end)

    it("ignores an unknown shard", function()
        local world = newNode({ shard = 0 })

        assert.is_false(world.node:refreshShard())
    end)
end)

describe("OpenGroupNode missed whispers", function()
    it("hides a miss for a recent whisper of ours and marks the peer offline", function()
        local world = newNode()
        world.peers:add("Ji Unit-Forever", 5, 60)
        world.queue:enqueue("Ji Unit-Forever", "P1;x")
        world.flush()

        assert.is_true(world.node:noteMissedWhisper("Ji Unit"))
        assert.is_false(world.peers:isLive("Ji Unit-Forever"))
    end)

    it("leaves other players' misses alone", function()
        local world = newNode()
        world.queue:enqueue("Ji Unit", "P1;x")
        world.flush()

        assert.is_false(world.node:noteMissedWhisper("Somebody Else"))
        world.now = START + Node.MISS_WINDOW + 1
        assert.is_false(world.node:noteMissedWhisper("Ji Unit"))
    end)
end)

describe("OpenGroupNode ping", function()
    it("answers pings and times replies to its own", function()
        local world = newNode()

        world.receive(Upstream.ping("abc"), "Ji Unit")
        assert.are.same({ "Q1;abc;47" }, messagesTo(world.flush(), "Ji Unit"))

        local token = world.node:ping("Ji Unit")
        assert.are.same({ "P1;tok1" }, messagesTo(world.flush(), "Ji Unit"))
        world.clock = world.clock + 0.5
        world.receive(Upstream.pong(token, 12), "Ji Unit")

        local result = world.node:status().pings[1]
        assert.are.equal("Ji Unit", result.name)
        assert.are.equal(12, result.shard)
        assert.is_true(result.seconds > 0)
        assert.are.equal(12, world.saved["Ji Unit"].shard)
    end)

    it("ignores unknown pongs", function()
        local world = newNode()

        world.receive(Upstream.pong("nope", 12), "Ji Unit")

        assert.are.same({}, world.node:status().pings)
    end)
end)

describe("OpenGroupNode passive mode", function()
    it("learns peers but never sends while OpenGroup is installed", function()
        local world = newNode({ passive = true, group = "PARTY" })
        world.peers:add("Known", 5, 60)

        world.receive(Upstream.hello(12, 58), "Ji Unit")
        world.receive(Upstream.ping("abc"), "Ji Unit")
        world.receive(Upstream.peerList({ { "New One", 5 } }), "Ji Unit")
        world.node:greetKnownPeers()
        world.node:greetFriends({ "Friend" })
        world.node:refreshShard()
        world.shard = 50
        world.node:refreshShard()

        assert.is_nil(world.node:ping("Ji Unit"))
        assert.are.same({}, world.flush())
        assert.are.same({}, world.broadcasts)
        assert.is_not_nil(world.saved["Ji Unit"])
        assert.is_true(world.node:status().passive)
    end)
end)

describe("OpenGroupNode housekeeping", function()
    it("prunes peers and timers on tick", function()
        local world = newNode()
        world.peers:add("Ancient", 5, 60)
        world.receive(Upstream.hello(12, 58), "Ji Unit")
        world.node:probe("Stranger", "whisper")
        world.flush()

        world.now = START + ns.OpenGroupPeers.KEEP_SECONDS + 1
        world.node:tick()

        assert.is_nil(world.saved.Ancient)
        assert.are.same({}, world.node.answeredAt)
        assert.are.same({}, world.node.probed)
        assert.are.same({}, world.node.sentTo)
    end)

    it("reports a status snapshot that callers cannot modify", function()
        local world = newNode()
        world.receive(Upstream.hello(12, 58), "Ji Unit")
        world.flush()

        local status = world.node:status()
        status.received.kinds.H1 = 99

        assert.are.equal(1, world.node.stats.kinds.H1)
        assert.are.equal(47, status.shard)
        assert.are.equal(1, status.peerCount)
        assert.are.equal("0.6.3-beta", status.peers[1].version)
        assert.is_true(status.peers[1].live)
        assert.are.equal(1, status.sent.sent)
    end)
end)

local function upstreamListing(fields)
    local listing = {
        leader = "Lead Er",
        seq = 1,
        shard = 30,
        level = 60,
        size = 2,
        age = 0,
        hops = 0,
        class = "WARRIOR",
        need = 7,
        cat = 2,
        acts = { 1234 },
        title = "Strat run",
        note = "need heals",
    }
    for key, value in pairs(fields or {}) do
        listing[key] = value
    end
    return Upstream.listing(listing)
end

local function parsedTo(wire, name)
    local out = {}
    for _, message in ipairs(messagesTo(wire, name)) do
        local kind, data = Upstream.parse(message)
        out[#out + 1] = { kind = kind, data = data }
    end
    return out
end

local function relayWorld(options)
    local world = newNode(options)
    world.peers:add("Far A", 12, 60)
    world.peers:add("Far B", 13, 60)
    world.peers:add("Near A", 30, 60)
    world.peers:add("Near B", 30, 60)
    return world
end

describe("OpenGroupNode listings", function()
    it("keeps a leader's own listing under the sender's name and passes it on, other shards first", function()
        local world = relayWorld()

        world.receive(upstreamListing({ leader = "lead er" }), "Lead Er")

        local held = world.listings:get("Lead Er")
        assert.are.equal("Strat run", held.title)
        assert.is_nil(held.unconfirmed)
        local wire = world.flush()
        assert.are.same({ "Far A", "Far B", "Near A" }, {
            wire[1].to,
            wire[2].to,
            wire[3].to,
        })
        assert.are.equal(3, #wire)
        local kind, relayed = Upstream.parse(wire[1].message)
        assert.are.equal("L1", kind)
        assert.are.equal("Lead Er", relayed.leader)
        assert.are.equal(1, relayed.hops)
        assert.are.equal(0, relayed.age)
        assert.are.equal("need heals", relayed.note)
        assert.are.equal(3, world.node.stats.relayed)
        assert.are.same({ shard = 0, level = 0, seen = START }, world.saved["Lead Er"])
    end)

    it("shuffles relay targets within each group", function()
        local world = relayWorld({
            random = function()
                return 1
            end,
        })
        world.peers:add("Far C", 14, 60)

        world.receive(upstreamListing(), "Lead Er")

        local wire = world.flush()
        assert.are.same({ "Far B", "Far C", "Far A" }, { wire[1].to, wire[2].to, wire[3].to })
    end)

    it("marks a passed-on listing unconfirmed and says hello to its leader once", function()
        local world = relayWorld()

        world.receive(upstreamListing({ hops = 1, age = 20 }), "Near A")
        world.now = START + 10
        world.receive(upstreamListing({ hops = 1, seq = 2 }), "Far A")

        assert.is_true(world.listings:get("Lead Er").unconfirmed)
        local wire = world.flush()
        assert.are.same({ HELLO_OURS }, messagesTo(wire, "Lead Er"))
        local relayed = parsedTo(wire, "Far B")
        assert.are.equal(2, #relayed)
        assert.are.equal(2, relayed[1].data.hops)
        assert.are.equal(20, relayed[1].data.age)
        local toFirstSender = parsedTo(wire, "Near A")
        assert.are.equal(1, #toFirstSender)
        assert.are.equal(2, toFirstSender[1].data.seq)
    end)

    it("confirms a passed-on listing when the leader's own copy arrives, without passing it on again", function()
        local world = relayWorld()
        world.receive(upstreamListing({ hops = 1, seq = 4 }), "Near A")
        world.flush()

        world.receive(upstreamListing({ seq = 4 }), "Lead Er")

        assert.is_nil(world.listings:get("Lead Er").unconfirmed)
        assert.are.same({}, world.flush())
        world.now = START + 61
        world.node:tick()
        assert.is_not_nil(world.listings:get("Lead Er"))
    end)

    it("drops an unconfirmed listing after a minute and any listing after five", function()
        local world = relayWorld()
        world.receive(upstreamListing({ hops = 1 }), "Near A")
        world.receive(upstreamListing({ leader = "Other Lead" }), "Other Lead")

        world.now = START + 60
        world.node:tick()
        assert.is_not_nil(world.listings:get("Lead Er"))
        world.now = START + 61
        world.node:tick()
        assert.is_nil(world.listings:get("Lead Er"))

        world.now = START + 300
        world.node:tick()
        assert.is_not_nil(world.listings:get("Other Lead"))
        world.now = START + 301
        world.node:tick()
        assert.is_nil(world.listings:get("Other Lead"))
    end)

    it("does not pass on a listing that has made two hops", function()
        local world = relayWorld()

        world.receive(upstreamListing({ hops = 2 }), "Near A")

        assert.are.same({}, messagesTo(world.flush(), "Far A"))
        assert.is_not_nil(world.listings:get("Lead Er"))
    end)

    it("ignores a repeat within forty-five seconds and accepts it as a refresh after", function()
        local world = relayWorld()
        world.receive(upstreamListing(), "Lead Er")
        world.flush()

        world.now = START + 45
        world.receive(upstreamListing(), "Lead Er")
        assert.are.same({}, world.flush())

        world.now = START + 46
        world.receive(upstreamListing(), "Lead Er")
        assert.are.equal(3, #world.flush())
        assert.are.equal(1, world.listings.stats.stale)
    end)

    it("ignores listings led by ourselves or ignored players", function()
        local world = relayWorld({ ignored = { Pest = true } })

        world.receive(upstreamListing({ leader = "Me Self", hops = 1 }), "Near A")
        world.receive(upstreamListing({ leader = "Pest", hops = 1 }), "Near A")

        assert.are.equal(0, world.listings:count())
        assert.are.same({}, world.flush())
    end)

    it("removes a delisted listing and passes the delist on", function()
        local world = relayWorld()
        world.receive(upstreamListing({ seq = 5 }), "Lead Er")
        world.flush()

        world.receive(Upstream.unlist("Lead Er", 4), "Lead Er")
        assert.is_not_nil(world.listings:get("Lead Er"))

        world.receive(Upstream.unlist("Someone", 5), "Lead Er")
        assert.is_nil(world.listings:get("Lead Er"))
        assert.are.same({ "U1;Someone;5" }, messagesTo(world.flush(), "Far A"))
    end)

    it("removes without passing on a delist of sequence zero", function()
        local world = relayWorld()
        world.receive(upstreamListing({ seq = 0 }), "Lead Er")
        world.flush()

        world.receive(Upstream.unlist("Lead Er", 0), "Lead Er")

        assert.is_nil(world.listings:get("Lead Er"))
        assert.are.same({}, world.flush())
    end)

    it("sends up to five fresh listings, newest first, to a new hello before introductions", function()
        local world = newNode()
        world.peers:add("Far A", 12, 60)
        for index = 1, 7 do
            world.now = START + index
            local hops = index == 7 and 2 or 0
            world.receive(upstreamListing({ leader = "Lead " .. index, hops = hops }), "Lead " .. index)
        end
        world.receive(upstreamListing({ leader = "Ji Unit" }), "Ji Unit")
        world.flush()
        world.now = START + 20

        world.receive(Upstream.hello(12, 58), "Ji Unit")

        local sent = parsedTo(world.flush(), "Ji Unit")
        assert.are.equal("A1", sent[1].kind)
        local leaders = {}
        for index = 2, 6 do
            assert.are.equal("L1", sent[index].kind)
            leaders[#leaders + 1] = sent[index].data.leader
        end
        assert.are.same({ "Lead 7", "Lead 6", "Lead 5", "Lead 4", "Lead 3" }, leaders)
        assert.are.equal(2, sent[2].data.hops)
        assert.are.equal(1, sent[3].data.hops)
        assert.are.equal(13, sent[2].data.age)
        assert.are.equal("X1", sent[7].kind)
    end)

    it("keeps listings but sends nothing while OpenGroup is installed", function()
        local world = relayWorld({ passive = true })

        world.receive(upstreamListing({ hops = 1 }), "Near A")

        assert.is_true(world.listings:get("Lead Er").unconfirmed)
        assert.are.same({}, world.flush())
    end)

    it("reports listing counts in status", function()
        local world = relayWorld()
        world.receive(upstreamListing(), "Lead Er")

        local status = world.node:status()

        assert.are.equal(1, status.listingCount)
        assert.are.equal(1, status.listingStats.stored)
    end)
end)

describe("OpenGroupNode nearby players", function()
    it("says hello to one queued nearby player per tick, in the slow lane", function()
        local world = newNode()

        assert.is_true(world.node:noteNearby("Ji Unit"))
        assert.is_true(world.node:noteNearby("Bo Dax"))
        assert.is_false(world.node:noteNearby("Ji Unit"))
        assert.are.equal(2, world.node:status().nearbyQueued)

        assert.is_true(world.node:nearbyTick())
        assert.are.same({ { to = "Ji Unit", message = HELLO_OURS } }, world.flush())
        assert.is_true(world.node:nearbyTick())
        assert.is_false(world.node:nearbyTick())
        assert.are.equal(2, world.node.stats.probes.nearby)
    end)

    it("asks each nearby player once per session, even after thirty minutes", function()
        local world = newNode()
        world.node:noteNearby("Ji Unit")
        world.node:nearbyTick()

        world.now = START + 3600
        assert.is_false(world.node:noteNearby("Ji Unit"))
    end)

    it("keeps the thirty newest and skips known peers, ourselves and passive mode", function()
        local world = newNode()
        world.peers:add("Known", 5, 60)
        for index = 1, 31 do
            world.node:noteNearby("Player " .. index)
        end

        assert.is_false(world.node:noteNearby("Known"))
        assert.is_false(world.node:noteNearby("Me Self"))
        assert.are.equal(30, world.node:status().nearbyQueued)
        world.node:nearbyTick()
        assert.are.equal("Player 2", world.flush()[1].to)
        assert.is_false(newNode({ passive = true }).node:noteNearby("Ji Unit"))
    end)

    it("waits out combat", function()
        local world = newNode()
        world.node:noteNearby("Ji Unit")
        world.inCombat = true

        assert.is_false(world.node:nearbyTick())
        world.inCombat = false
        assert.is_true(world.node:nearbyTick())
    end)

    it("moves on when a queued player became a peer meanwhile", function()
        local world = newNode()
        world.node:noteNearby("Ji Unit")
        world.node:noteNearby("Bo Dax")
        world.peers:add("Ji Unit", 5, 60)

        assert.is_true(world.node:nearbyTick())
        assert.are.equal("Bo Dax", world.flush()[1].to)
    end)
end)

describe("OpenGroupNode chat authors and /who", function()
    it("says hello to the author of a group post", function()
        local world = newNode()

        assert.is_true(world.node:noteChatAuthor("Ji Unit-Forever"))
        assert.is_false(world.node:noteChatAuthor("Ji Unit-Forever"))

        assert.are.same({ { to = "Ji Unit-Forever", message = HELLO_OURS } }, world.flush())
        assert.are.equal(1, world.node.stats.probes.chat)
    end)

    it("says hello to at most fifteen new names from /who results", function()
        local world = newNode()
        world.peers:add("Who 1", 5, 60)
        local names = {}
        for index = 1, 20 do
            names[#names + 1] = "Who " .. index
        end

        assert.are.equal(15, world.node:noteWhoResults(names))
        local wire = world.flush()
        assert.are.equal(15, #wire)
        assert.are.equal("Who 2", wire[1].to)
        assert.are.equal("Who 16", wire[15].to)
    end)
end)

describe("OpenGroupNode digests from other shards", function()
    local function recordingDigests()
        local got = {}
        return got,
            {
                onFinderDigest = function(_, reporter, data)
                    got[#got + 1] = { kind = "finder", reporter = reporter, shard = data.shard, items = #data.items }
                end,
                onChatDigest = function(_, reporter, data)
                    got[#got + 1] = { kind = "chat", reporter = reporter, shard = data.shard, items = #data.items }
                end,
            }
    end
    local finder = { { leader = "Far Lead", act = 811, size = 3, need = 2, age = 0 } }
    local chat = { { leader = "Far Poster", age = 0, act = 811, need = 2, size = 3, text = "LFM BRD" } }

    it("passes on digests from known OpenGroup users on other shards", function()
        local got, digests = recordingDigests()
        local world = newNode({ digests = digests })
        world.peers:add("Re Porter", 12, 60)

        world.receive(Upstream.finderDigest(12, 1, finder)[1], "Re Porter")
        world.receive(Upstream.chatDigest(12, 1, chat)[1], "Re Porter")

        assert.are.same({
            { kind = "finder", reporter = "Re Porter", shard = 12, items = 1 },
            { kind = "chat", reporter = "Re Porter", shard = 12, items = 1 },
        }, got)
        assert.are.same({}, world.flush())
    end)

    it("ignores digests from strangers, about the player's own shard or without a shard", function()
        local got, digests = recordingDigests()
        local world = newNode({ digests = digests })
        world.peers:add("Same Shard", 47, 60)

        world.receive(Upstream.finderDigest(12, 1, finder)[1], "Stran Ger")
        world.receive(Upstream.chatDigest(47, 1, chat)[1], "Same Shard")
        world.receive(Upstream.chatDigest(0, 1, chat)[1], "Same Shard")

        assert.are.same({}, got)
        assert.are.same({ F1 = 1, C1 = 2 }, world.node.stats.kinds)
    end)
end)
