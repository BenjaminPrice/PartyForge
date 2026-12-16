local loader = require("support.addon_loader")
local secret = require("support.secret")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Codec, Network, Channel = ns.QueueCodec, ns.QueueNetwork, ns.QueueChannel

local function short(name)
    return type(name) == "string" and (name:match("^([^%-]+)") or name) or nil
end

local function setup(options)
    options = options or {}
    local world = { clock = 100, whispers = {}, broadcasts = {}, channel = {}, relayOn = options.relayOn ~= false }
    world.peers = options.peers or { "Pa One", "Pa Two" }
    local channel = {
        join = function()
            world.channel[#world.channel + 1] = "join"
        end,
        leave = function()
            world.channel[#world.channel + 1] = "leave"
        end,
        send = function(_, prefix, message)
            world.channel[#world.channel + 1] = prefix .. " " .. message
            return true
        end,
    }
    local function clock()
        return world.clock
    end
    world.network = Network.new({
        clock = clock,
        session = ns.QueueSession.new({
            clock = clock,
            newSession = function()
                return "abc"
            end,
        }),
        board = ns.QueueBoard.new({ clock = clock }),
        budget = ns.InboundBudget.new({ clock = clock }),
        whisper = function(name, message)
            world.whispers[#world.whispers + 1] = name .. " " .. message
        end,
        broadcast = function(message, distribution)
            world.broadcasts[#world.broadcasts + 1] = distribution .. " " .. message
        end,
        channel = channel,
        peers = function(max)
            local out = {}
            for index = 1, math.min(max, #world.peers) do
                out[index] = world.peers[index]
            end
            return out
        end,
        groupDistribution = function()
            return options.group
        end,
        inGuild = function()
            return options.guild == true
        end,
        isMe = function(name)
            return short(name) == "Me Self"
        end,
        short = short,
        relayOn = function()
            return world.relayOn
        end,
        catalog = function()
            return {
                matchable = function()
                    return true
                end,
                get = function()
                    return { size = 5 }
                end,
            }
        end,
    })
    return world
end

local ME = { { name = "Me Self", roles = { tank = true } } }

local function heard(owner, hops, revision)
    return Codec.encode.announce({
        hops = hops or 0,
        session = "f0",
        revision = revision or 1,
        waited = 5,
        activities = { 799 },
        members = { { name = owner, roles = { dps = true } } },
    })
end

describe("QueueNetwork", function()
    it("announces to known PartyForge users, the group, the guild and the channel", function()
        local world = setup({ group = "PARTY", guild = true })

        assert.is_true(world.network:join({ 799 }, ME))

        local message = "Q1;0;abc;1;0;799;Me Self:t"
        assert.are.same({ "Pa One " .. message, "Pa Two " .. message }, world.whispers)
        assert.are.same({ "PARTY " .. message, "GUILD " .. message }, world.broadcasts)
        assert.are.same({ "join", "PartyForgeQ " .. message }, world.channel)
        assert.are.equal(2, world.network:status().stats.sent)
    end)

    it("leaves out the group and guild when the player has none", function()
        local world = setup()

        world.network:join({ 799 }, ME)

        assert.are.same({}, world.broadcasts)
    end)

    it("does not queue an entry it cannot announce", function()
        local world = setup()
        local long = { { name = string.rep("N", 300), roles = { tank = true } } }

        assert.is_false(world.network:join({ 799 }, long))

        assert.is_false(world.network:status().queued)
        assert.are.same({}, world.channel)
        assert.are.same({}, world.whispers)
        world.network:join({ 799 }, ME)
        assert.is_false(world.network:change({ 807 }, long))
        assert.are.same({ 1, { 799 } }, { world.network:status().revision, world.network:status().activities })
    end)

    it("announces again only while queued", function()
        local world = setup()
        world.network:join({ 799 }, ME)
        world.clock = 160
        world.network:tick()
        assert.are.equal(4, #world.whispers)

        world.network:leave()
        world.clock = 300
        world.network:tick()

        assert.are.equal(6, #world.whispers)
        assert.truthy(world.whispers[6]:find("Q0;0;abc;1;Me Self", 1, true))
    end)

    it("passes a new first-hand entry on to at most five users, not back to its sender or owner", function()
        local world = setup({ peers = { "Ow Ner", "Se Nder", "A A", "B B", "C C", "D D", "E E", "F F" } })

        world.network:receive(heard("Ow Ner"), "Ow Ner")

        local to = {}
        for _, line in ipairs(world.whispers) do
            to[#to + 1] = line:match("^(%S+ %S+)")
        end
        assert.are.same({ "Se Nder", "A A", "B B", "C C", "D D" }, to)
        assert.truthy(world.whispers[1]:find("Q1;1;", 1, true))
        assert.are.equal(5, world.network:status().stats.relayed)
    end)

    it("does not pass on second-hand news, or anything when passing on is off", function()
        local world = setup()
        world.network:receive(heard("Ow Ner", 1), "Ot Her")
        world.network:receive(
            Codec.encode.withdraw({ hops = 1, session = "f0", revision = 1, owner = "Ow Ner" }),
            "Ot Her"
        )
        assert.are.same({}, world.whispers)
        assert.are.equal(0, world.network:status().stats.relayed)

        world.relayOn = false
        world.network:receive(heard("Tw O"), "Tw O")
        world.network:receive(Codec.encode.withdraw({ hops = 0, session = "f0", revision = 1, owner = "Tw O" }), "Tw O")
        assert.are.same({}, world.whispers)
    end)

    it("passes on a first-hand withdrawal of an entry it had", function()
        local world = setup()
        world.network:receive(heard("Ow Ner"), "Ow Ner")
        world.whispers = {}

        world.network:receive(
            Codec.encode.withdraw({ hops = 0, session = "f0", revision = 1, owner = "Ow Ner" }),
            "Ow Ner"
        )
        world.network:receive(
            Codec.encode.withdraw({ hops = 0, session = "f0", revision = 1, owner = "Ow Ner" }),
            "Ow Ner"
        )

        assert.are.same({ "Pa One Q0;1;f0;1;Ow Ner", "Pa Two Q0;1;f0;1;Ow Ner" }, world.whispers)
    end)

    it("stops listening to a sender who sends too much", function()
        local world = setup({ peers = {} })
        for revision = 1, ns.InboundBudget.CAPACITY + 3 do
            world.network:receive(heard("Ow Ner", 0, revision), "Ow Ner")
        end

        local stats = world.network:status().stats
        assert.are.equal(ns.InboundBudget.CAPACITY, stats.received)
        assert.are.same({ budget = 3 }, stats.dropped)
    end)

    it("ignores its own messages and reports how long others have waited", function()
        local world = setup()
        world.network:receive(heard("Me Self"), "Me Self")
        world.network:receive(heard("Ow Ner"), "Ow Ner")
        world.clock = 130

        local status = world.network:status()
        assert.are.equal(1, status.stats.received)
        assert.are.equal(35, status.entries[1].waited)
    end)
end)

describe("QueueChannel", function()
    local function channel(env, result)
        local sent = {}
        local windows = {}
        local reader = ns.Access.new(secret.env({}, env))
        return Channel.new({
            reader = reader,
            sendAddon = function(prefix, message, distribution, target)
                sent[#sent + 1] = { prefix, message, distribution, target }
                return result
            end,
            chatWindows = function()
                return windows
            end,
        }),
            sent
    end

    it("joins by name when the game has no temporary channels", function()
        local joined = {}
        local env = {
            GetChannelName = function(name)
                return joined[name] or 0
            end,
            JoinChannelByName = function(name)
                joined[name] = 7
            end,
        }
        local queueChannel = channel(env, 0)

        queueChannel:join()

        assert.are.equal(7, queueChannel:status().index)
    end)

    it("counts a send the game refuses", function()
        local env = {
            GetChannelName = function()
                return 6
            end,
        }
        local queueChannel, sent = channel(env, 9)

        assert.is_false(queueChannel:send("PartyForgeQ", "Q1"))

        assert.are.same({ { "PartyForgeQ", "Q1", "CHANNEL", 6 } }, sent)
        local status = queueChannel:status()
        assert.are.same({ 0, 1, "9" }, { status.sent, status.failed, status.lastFailure })
    end)

    it("counts a send before the channel is joined", function()
        local queueChannel, sent = channel({}, 0)

        assert.is_false(queueChannel:send("PartyForgeQ", "Q1"))

        assert.are.same({}, sent)
        assert.are.equal("not joined", queueChannel:status().lastFailure)
    end)
end)
