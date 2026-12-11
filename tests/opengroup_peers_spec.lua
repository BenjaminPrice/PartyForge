local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Peers, Player = ns.OpenGroupPeers, ns.Player

local DAY = 24 * 3600

local function newPeers(saved)
    local world = { now = 10 * DAY, saved = saved or {} }
    world.peers = Peers.new(world.saved, {
        now = function()
            return world.now
        end,
        short = Player.short,
        isMe = function(name)
            return Player.short(name) == "Me Self"
        end,
    })
    return world
end

describe("OpenGroupPeers", function()
    it("removes invalid and own entries from saved data", function()
        local world = newPeers({
            ["Good Peer"] = { shard = 4, level = 60, seen = 1, version = "0.6.3-beta" },
            ["Me Self-Realm"] = { shard = 4, level = 60, seen = 1 },
            ["Bad Shard"] = { shard = "4", level = 60, seen = 1 },
            ["Bad Version"] = { shard = 4, level = 60, seen = 1, version = 5 },
            [""] = { shard = 4, level = 60, seen = 1 },
            [7] = { shard = 4, level = 60, seen = 1 },
            ["Not Table"] = true,
        })

        assert.are.same({ "Good Peer" }, world.peers:recent())
    end)

    it("adds, updates and keeps saved fields only", function()
        local world = newPeers()
        world.peers:add("Ji Unit", 47, 55, "PartyForge-0.1.0")
        world.now = world.now + 5
        world.peers:add("Ji Unit", nil, nil, "")

        assert.are.same(
            { ["Ji Unit"] = { shard = 47, level = 55, seen = 10 * DAY + 5, version = "PartyForge-0.1.0" } },
            world.saved
        )
    end)

    it("sorts by most recently heard, then name", function()
        local world = newPeers()
        world.peers:add("Old", 1, 1)
        world.now = world.now + 1
        world.peers:add("Newer B", 1, 1)
        world.peers:add("Newer A", 1, 1)

        assert.are.same({ "Newer A", "Newer B", "Old" }, world.peers:recent())
        assert.are.same({ "Newer A" }, world.peers:recent(1))
        assert.are.same(
            { "Newer B", "Old" },
            world.peers:recent(nil, false, function(name)
                return name == "Newer A"
            end)
        )
    end)

    it("skips offline peers for ten minutes, matching by short name", function()
        local world = newPeers()
        world.peers:add("Ji Unit-Forever", 1, 1)
        world.peers:add("Other", 1, 1)

        assert.is_true(world.peers:markOffline("Ji Unit"))
        assert.is_false(world.peers:markOffline("Nobody"))
        assert.are.same({ "Other" }, world.peers:recent(nil, true))
        assert.are.equal(2, #world.peers:recent())

        world.now = world.now + Peers.OFFLINE_SECONDS
        assert.are.equal(2, #world.peers:recent(nil, true))
    end)

    it("hearing from an offline peer makes it live again", function()
        local world = newPeers()
        world.peers:add("Ji Unit", 1, 1)
        world.peers:markOffline("Ji Unit")

        world.peers:add("Ji Unit", 1, 1)

        assert.is_true(world.peers:isLive("Ji Unit"))
    end)

    it("shares other-shard peers first, never the recipient or stale peers", function()
        local world = newPeers()
        world.peers:add("Stale", 9, 1)
        world.now = world.now + 2 * DAY + 1
        world.peers:add("Same Shard", 5, 1)
        world.peers:add("Far Shard", 9, 1)
        world.peers:add("Recipient", 9, 1)

        assert.are.same({
            { name = "Far Shard", shard = 9 },
            { name = "Same Shard", shard = 5 },
        }, world.peers:shareList("Recipient", 5, 20))
        assert.are.equal(1, #world.peers:shareList("Recipient", 5, 1))
    end)

    it("forgets peers after seven days and keeps the newest six hundred", function()
        local world = newPeers()
        world.peers:add("Ancient", 1, 1)
        world.now = world.now + Peers.KEEP_SECONDS + 1
        for index = 1, Peers.MAX + 5 do
            world.now = world.now + 1
            world.peers:add("Peer " .. index, 1, 1)
        end

        world.peers:prune()

        assert.are.equal(Peers.MAX, world.peers:count())
        assert.is_nil(world.peers:get("Ancient"))
        assert.is_nil(world.peers:get("Peer 5"))
        assert.is_not_nil(world.peers:get("Peer 6"))
    end)
end)
