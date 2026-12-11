local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Listings, Codec = ns.OpenGroupListings, ns.OpenGroupCodec

local START = 1000000

local function newStore()
    local world = { now = START }
    world.store = Listings.new({
        now = function()
            return world.now
        end,
    })
    return world
end

local function listing(fields)
    local out = { leader = "Lead Er", seq = 1, shard = 30, age = 0, hops = 0, activities = { 1 }, title = "Run" }
    for key, value in pairs(fields or {}) do
        out[key] = value
    end
    return out
end

describe("OpenGroupListings", function()
    it("dates a listing from when its leader sent it", function()
        local world = newStore()

        world.store:observe(listing({ age = 30 }), "Lead Er")

        assert.are.equal(START - 30, world.store:get("Lead Er").got)
        assert.are.equal("Lead Er", world.store:get("Lead Er").via)
    end)

    it("keeps at most three hundred listings, dropping the oldest", function()
        assert.are.equal(300, Listings.MAX)
        local world = newStore()
        for index = 1, Listings.MAX do
            world.now = START + index
            world.store:observe(listing({ leader = "Lead " .. index }), "x")
        end

        world.now = START + 1000
        world.store:observe(listing({ leader = "Newest" }), "x")

        assert.are.equal(Listings.MAX, world.store:count())
        assert.is_nil(world.store:get("Lead 1"))
        assert.is_not_nil(world.store:get("Lead 2"))
        assert.is_not_nil(world.store:get("Newest"))
    end)

    it("does not evict when a held listing is replaced", function()
        local world = newStore()
        for index = 1, Listings.MAX do
            world.store:observe(listing({ leader = "Lead " .. index }), "x")
        end

        world.store:observe(listing({ leader = "Lead 1", seq = 2 }), "x")

        assert.are.equal(Listings.MAX, world.store:count())
        assert.are.equal(2, world.store:get("Lead 1").seq)
    end)

    it("treats a passed-on copy as confirmed while the leader's own copy is recent", function()
        local world = newStore()
        world.store:observe(listing(), "Lead Er")

        world.now = START + 100
        local stored, ask = world.store:observe(listing({ seq = 2, hops = 1 }), "Relay")
        assert.is_nil(stored.unconfirmed)
        assert.is_false(ask)

        world.now = START + 400
        stored, ask = world.store:observe(listing({ seq = 3, hops = 1 }), "Relay")
        assert.is_true(stored.unconfirmed)
        assert.is_true(ask)
    end)

    it("asks the leader again only after thirty minutes", function()
        local world = newStore()
        local _, ask = world.store:observe(listing({ hops = 1 }), "Relay")
        assert.is_true(ask)

        world.now = START + 61
        world.store:expire()
        _, ask = world.store:observe(listing({ hops = 1, seq = 2 }), "Relay")
        assert.is_false(ask)

        world.now = START + Listings.VERIFY_FORGET + 1
        world.store:expire()
        _, ask = world.store:observe(listing({ hops = 1, seq = 3 }), "Relay")
        assert.is_true(ask)
    end)

    it("finds a delist by sender when the leader name differs", function()
        local world = newStore()
        world.store:observe(listing({ leader = "Lead Er-Forever" }), "Lead Er-Forever")

        local removed = world.store:remove("Lead Er", 1, "Lead Er-Forever")

        assert.are.equal("Lead Er-Forever", removed.leader)
        assert.are.equal(0, world.store:count())
    end)

    it("lists fresh listings newest first, skipping one leader and stale ones", function()
        local world = newStore()
        world.store:observe(listing({ leader = "Old", age = 299 }), "Old")
        world.store:observe(listing({ leader = "Mid", age = 10 }), "Mid")
        world.store:observe(listing({ leader = "New" }), "New")
        world.store:observe(listing({ leader = "Asker" }), "Asker")
        world.now = START + 1

        local leaders = {}
        for _, item in ipairs(world.store:fresh(5, "Asker")) do
            leaders[#leaders + 1] = item.leader
        end

        assert.are.same({ "New", "Mid" }, leaders)
    end)

    it("snapshots copies with ages and keeps a missing note apart from an empty one", function()
        local world = newStore()
        local _, missing = Codec.decode("L1;Lead A;1;30;60;1;0;0;MAGE;7;2;1;0;0;Run")
        local _, empty = Codec.decode("L1;Lead B;1;30;60;1;0;1;MAGE;7;2;1;0;0;Run;")
        world.store:observe(missing, "Lead A")
        world.store:observe(empty, "Relay")
        world.now = START + 5

        local snapshot = world.store:snapshot()
        snapshot[1].title = "changed"

        assert.are.equal(2, #snapshot)
        local byLeader = {}
        for _, item in ipairs(snapshot) do
            byLeader[item.leader] = item
        end
        assert.is_nil(byLeader["Lead A"].note)
        assert.are.equal("", byLeader["Lead B"].note)
        assert.are.equal(5, byLeader["Lead A"].age)
        assert.is_false(byLeader["Lead A"].unconfirmed)
        assert.is_true(byLeader["Lead B"].unconfirmed)
        assert.is_nil(byLeader["Lead A"].got)
        assert.are.equal("Run", world.store:get(snapshot[1].leader).title)
        assert.are.equal(1, #world.store:snapshot(1))
    end)
end)

describe("OpenGroupListings change reports", function()
    it("reports stores, confirmations and every way a listing goes away", function()
        local events = {}
        local world = { now = START }
        local store = Listings.new({
            now = function()
                return world.now
            end,
            onChange = function(item)
                events[#events + 1] = "change " .. item.leader .. (item.unconfirmed and " unconfirmed" or "")
            end,
            onRemove = function(leader)
                events[#events + 1] = "remove " .. leader
            end,
        })

        store:observe(listing({ leader = "Relayed", hops = 1 }), "Relay")
        store:observe(listing({ leader = "Relayed" }), "Relayed")
        store:observe(listing({ leader = "Gone", hops = 1 }), "Relay")
        store:observe(listing({ leader = "Delisted" }), "Delisted")
        store:remove("Delisted", 1, "Delisted")
        world.now = START + 61
        store:expire()
        world.now = START + 301
        store:expire()

        assert.are.same({
            "change Relayed unconfirmed",
            "change Relayed",
            "change Gone unconfirmed",
            "change Delisted",
            "remove Delisted",
            "remove Gone",
            "remove Relayed",
        }, events)
    end)

    it("reports the listing it drops to make room", function()
        local removed = {}
        local store = Listings.new({
            now = function()
                return START
            end,
            onRemove = function(leader)
                removed[#removed + 1] = leader
            end,
        })
        for index = 1, Listings.MAX + 1 do
            store:observe(listing({ leader = "Lead " .. index, age = Listings.MAX + 1 - index }), "x")
        end

        assert.are.same({ "Lead 1" }, removed)
    end)
end)
