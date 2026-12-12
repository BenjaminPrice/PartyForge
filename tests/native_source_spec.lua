local loader = require("support.addon_loader")
local secret = require("support.secret")
local FakeCatalog = require("support.fake_catalog")
local FakeNative = require("support.fake_native")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local NativeResults, NativeSource, Store = ns.NativeResults, ns.NativeSource, ns.DiscoveryStore

local START = 1000000
local member = FakeNative.member

local function brdGroup()
    return {
        id = 11,
        activityIDs = { 811 },
        leaderName = "Lead Er",
        comment = "need heals",
        age = 120,
        members = {
            member("WARRIOR", 55, "TANK", { isLeader = true, areaName = "Searing Gorge" }),
            member("MAGE", 54, "DAMAGER"),
        },
    }
end

local function soloHealer()
    return {
        id = 12,
        activityIDs = { 806, 811 },
        leaderName = nil,
        comment = "",
        members = {
            member("PRIEST", 40, "DAMAGER", {
                isLeader = true,
                lfgRoles = { tank = false, healer = true, dps = true },
            }),
        },
    }
end

local function newWorld(results, secrets)
    local world = { now = START, lfgList = FakeCatalog.lfgList() }
    world.results = FakeNative.install(world.lfgList, results)
    world.reader = ns.Access.new(secret.env(secrets or {}, { C_LFGList = world.lfgList }))
    local catalog = ns.Catalog.new(ns.ActivitySource.read(world.reader))
    world.store = Store.new({
        now = function()
            return world.now
        end,
        catalog = function()
            return catalog
        end,
    })
    world.source = NativeSource.new({
        store = world.store,
        now = function()
            return world.now
        end,
        readAll = function()
            return NativeResults.readAll(world.reader)
        end,
        readOne = function(id)
            return NativeResults.readOne(world.reader, id)
        end,
    })
    return world
end

describe("NativeSource", function()
    it("turns a group result into a listing", function()
        local world = newWorld({ brdGroup() })

        world.source:onResults()

        local listing = world.store:get("native:11")
        assert.are.same({
            name = "Lead Er",
            nameStatus = "known",
            classFile = "WARRIOR",
            level = 55,
        }, listing.owner)
        assert.are.equal("group", listing.kind)
        assert.are.equal(2, listing.size)
        assert.are.same({}, listing.roles)
        assert.are.same({
            { classFile = "WARRIOR", level = 55, assignedRole = "TANK" },
            { classFile = "MAGE", level = 54, assignedRole = "DAMAGER" },
        }, listing.members)
        assert.are.same({ status = "unavailable" }, listing.title)
        assert.are.same({ status = "text", text = "need heals" }, listing.note)
        assert.are.same({ zone = "Searing Gorge" }, listing.where)
        assert.are.same({ sentAt = START, expiresAt = START + 300, listedFor = 120, age = 0 }, listing.freshness)
        assert.are.equal("Blackrock Depths", listing.activityInfo[1].name)
        assert.are.equal("whisper", listing.reachability.contact)
    end)

    it("reads a one-person result as a player with the roles they queued for, name loading", function()
        local world = newWorld({ soloHealer() })

        world.source:onResults()

        local listing = world.store:get("native:12")
        assert.are.equal("player", listing.kind)
        assert.are.same({ tank = false, healer = true, damage = true }, listing.roles)
        assert.are.same({ { classFile = "PRIEST", level = 40 } }, listing.members)
        assert.are.same({ status = "empty" }, listing.note)
        assert.are.equal("loading", listing.owner.nameStatus)
        assert.are.equal("unknown", listing.reachability.contact)
    end)

    it("fills in a leader name when the result updates, and drops delisted results", function()
        local world = newWorld({ soloHealer(), brdGroup() })
        world.source:onResults()

        world.results.get(12).leaderName = "Heal Er"
        world.source:onUpdated(12)
        world.results.get(11).isDelisted = true
        world.source:onUpdated(11)
        world.source:onUpdated(99)

        assert.are.equal("Heal Er", world.store:get("native:12").owner.name)
        assert.is_nil(world.store:get("native:11"))
        assert.are.equal(1, world.source:status().count)
    end)

    it("replaces the previous search and forgets results after five minutes", function()
        local world = newWorld({ brdGroup() })
        world.source:onResults()

        world.now = START + 10
        world.results.set({ soloHealer() })
        world.source:onResults()
        assert.is_nil(world.store:get("native:11"))
        assert.are.equal(START + 10, world.source:status().searchedAt)

        world.now = START + 309
        world.source:expire()
        assert.is_not_nil(world.store:get("native:12"))
        world.now = START + 310
        world.source:expire()
        assert.are.equal(0, world.store:size())
        assert.is_nil(world.source:status().searchedAt)
    end)

    it("pauses on secret values and keeps the last readable results", function()
        local hidden = secret.new()
        local world = newWorld({ brdGroup() }, { [hidden] = true })
        world.source:onResults()

        world.results.set({ { id = 13, activityIDs = { 811 }, leaderName = hidden, members = {} } })
        world.source:onResults()

        assert.is_true(world.source:status().paused)
        assert.is_not_nil(world.store:get("native:11"))
        assert.is_false(secret.contains(world.store.items, hidden))

        world.results.set({ brdGroup() })
        world.source:onResults()
        assert.is_false(world.source:status().paused)
    end)

    it("counts failed searches", function()
        local world = newWorld({})

        world.source:onFailed()

        assert.are.equal(1, world.source:status().failures)
    end)

    it("reads at most 250 results", function()
        local many = {}
        for id = 1, 251 do
            many[id] = { id = id, activityIDs = { 811 }, members = { member("MAGE", 55, "DAMAGER") } }
        end
        local world = newWorld(many)

        local status, results = NativeResults.readAll(world.reader)

        assert.are.equal("ok", status)
        assert.are.equal(250, #results)
        assert.are.equal(250, NativeResults.MAX_RESULTS)
    end)

    it("reads nothing without search results", function()
        local status, results = NativeResults.readAll(ns.Access.new({ C_LFGList = {} }))

        assert.are.equal("ok", status)
        assert.are.same({}, results)
    end)
end)

describe("DiscoveryStore related entries", function()
    it("links entries from different sources with the same leader and a shared activity", function()
        local world = newWorld({ brdGroup(), soloHealer() })
        world.source:onResults()
        local opengroup = ns.OpenGroupSource
        local function og(leader, activities)
            return opengroup.normalize({
                leader = leader,
                activities = activities,
                size = 3,
                class = "",
                level = 0,
                category = 2,
                need = 0,
                shard = 1,
                hops = 0,
                got = START,
            })
        end
        world.store:put(og("lead er-Forever", { 811 }))
        world.store:put(og("Lead Er", { 806 }))

        assert.are.same({ "opengroup:lead er-Forever" }, world.store:get("native:11").related)
        assert.are.same({ "native:11" }, world.store:get("opengroup:lead er-Forever").related)
        assert.are.same({}, world.store:get("opengroup:Lead Er").related)
        assert.are.same({}, world.store:get("native:12").related)
    end)
end)
