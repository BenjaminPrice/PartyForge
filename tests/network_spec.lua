local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local SendQueue, InboundBudget = ns.SendQueue, ns.InboundBudget

local function newQueue(results)
    local world = { clock = 0, sent = {} }
    world.queue = SendQueue.new({
        clock = function()
            return world.clock
        end,
        send = function(target, message)
            world.sent[#world.sent + 1] = target .. ":" .. message
            return table.remove(results or {}, 1)
        end,
    })
    return world
end

describe("SendQueue", function()
    it("sends a burst of eight, then one per second", function()
        local world = newQueue()
        for index = 1, 12 do
            world.queue:enqueue("Peer" .. index, "H1")
        end

        world.queue:pump()
        assert.are.equal(8, #world.sent)

        world.clock = 0.5
        world.queue:pump()
        assert.are.equal(8, #world.sent)

        world.clock = 1
        world.queue:pump()
        assert.are.equal(9, #world.sent)
        assert.are.equal(3, world.queue:size())
        assert.are.equal(9, world.queue.stats.sent)
    end)

    it("sends the priority lane before the slow lane", function()
        local world = newQueue()
        world.queue:enqueue("Stranger", "H1", SendQueue.SLOW)
        world.queue:enqueue("Peer", "A1", SendQueue.PRIORITY)

        world.queue:pump()

        assert.are.same({ "Peer:A1", "Stranger:H1" }, world.sent)
    end)

    it("drops and counts messages past each lane's cap", function()
        local world = newQueue()
        for _ = 1, SendQueue.MAX_PRIORITY + 2 do
            world.queue:enqueue("Peer", "A1")
        end
        for _ = 1, SendQueue.MAX_SLOW + 1 do
            world.queue:enqueue("Peer", "H1", SendQueue.SLOW)
        end

        assert.are.equal(SendQueue.MAX_PRIORITY + SendQueue.MAX_SLOW, world.queue:size())
        assert.are.equal(3, world.queue.stats.overflow)
    end)

    it("keeps a throttled message and pauses before retrying", function()
        local world = newQueue({ 3 })
        world.queue:enqueue("Peer", "A1")
        world.queue:enqueue("Other", "A1")

        world.queue:pump()
        assert.are.same({ "Peer:A1" }, world.sent)
        assert.are.equal(2, world.queue:size())
        assert.are.equal(1, world.queue.stats.throttled)

        world.clock = 0.5
        world.queue:pump()
        assert.are.equal(1, #world.sent)

        world.clock = 1
        world.queue:pump()
        assert.are.same({ "Peer:A1", "Peer:A1", "Other:A1" }, world.sent)
        assert.are.equal(0, world.queue:size())
    end)

    it("treats the channel throttle like the addon throttle", function()
        local world = newQueue({ 8 })
        world.queue:enqueue("Peer", "A1")

        world.queue:pump()

        assert.are.equal(1, world.queue:size())
    end)

    it("drops and records other failures", function()
        local world = newQueue({ 11, "error", false })
        for _ = 1, 3 do
            world.queue:enqueue("Peer", "A1")
        end

        world.queue:pump()

        assert.are.equal(0, world.queue:size())
        assert.are.equal(3, world.queue.stats.refused)
        assert.are.equal(0, world.queue.stats.sent)
        assert.are.equal("false", world.queue.lastRefusal)
    end)

    it("accepts the success values older and newer clients return", function()
        local world = newQueue({ 0, true })
        world.queue:enqueue("A", "A1")
        world.queue:enqueue("B", "A1")
        world.queue:enqueue("C", "A1")

        world.queue:pump()

        assert.are.equal(3, world.queue.stats.sent)
    end)
end)

describe("InboundBudget", function()
    local function newBudget()
        local world = { clock = 0 }
        world.budget = InboundBudget.new({
            clock = function()
                return world.clock
            end,
        })
        return world
    end

    it("allows a burst of twenty per sender, then one per second", function()
        local world = newBudget()
        for _ = 1, 20 do
            assert.is_true(world.budget:spend("Noisy"))
        end
        assert.is_false(world.budget:spend("Noisy"))
        assert.is_true(world.budget:spend("Quiet"))

        world.clock = 1
        assert.is_true(world.budget:spend("Noisy"))
        assert.is_false(world.budget:spend("Noisy"))
    end)

    it("forgets idle senders", function()
        local world = newBudget()
        world.budget:spend("Noisy")

        world.clock = InboundBudget.IDLE_FORGET + 1
        world.budget:prune()

        assert.is_nil(world.budget.senders.Noisy)
    end)
end)
