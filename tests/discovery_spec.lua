local loader = require("support.addon_loader")
local secret = require("support.secret")
local Upstream = require("support.opengroup_upstream")
local FakeCatalog = require("support.fake_catalog")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Codec, Source, Store = ns.OpenGroupCodec, ns.OpenGroupSource, ns.DiscoveryStore

local START = 1000000

local catalog =
    ns.Catalog.new(ns.ActivitySource.read(ns.Access.new(secret.env({}, { C_LFGList = FakeCatalog.lfgList() }))))

-- An OpenGroup listing as OpenGroupListings holds it: decoded from upstream's own encoding.
local function held(fields, extra)
    local listing = {
        leader = "Lead Er",
        seq = 1,
        shard = 47,
        level = 58,
        size = 3,
        age = 0,
        hops = 0,
        class = "PRIEST",
        need = 1,
        cat = 2,
        acts = { 811 },
        title = "",
        note = "need a tank, full run",
    }
    for key, value in pairs(fields or {}) do
        listing[key] = value
    end
    local _, decoded = Codec.decode(Upstream.listing(listing))
    decoded.got = START - decoded.age
    for key, value in pairs(extra or {}) do
        decoded[key] = value
    end
    return decoded
end

local function newStore()
    local world = { now = START }
    world.store = Store.new({
        now = function()
            return world.now
        end,
        catalog = function()
            return catalog
        end,
    })
    return world
end

describe("OpenGroupSource.normalize", function()
    it("describes a group listing", function()
        local listing = Source.normalize(held({ spots = { { role = 1, class = "WARRIOR", min = 55, max = 60 } } }))

        assert.are.same({
            key = "opengroup:Lead Er",
            source = "opengroup",
            owner = { name = "Lead Er", classFile = "PRIEST", level = 58 },
            kind = "group",
            activities = { 811 },
            category = 2,
            size = 3,
            roles = { tank = true, healer = false, damage = false },
            spots = { { role = "tank", classFile = "WARRIOR", levelMin = 55, levelMax = 60 } },
            title = { status = "empty" },
            note = { status = "text", text = "need a tank, full run" },
            where = { shard = 47 },
            freshness = { sentAt = START, expiresAt = START + 300 },
            trust = { confirmed = true, hops = 0, via = nil },
            reachability = { contact = "whisper", structuredRequest = false },
        }, listing)
    end)

    it("reads a one-person listing as a player and their roles as the roles they play", function()
        local listing = Source.normalize(held({ size = 1, need = 6 }))

        assert.are.equal("player", listing.kind)
        assert.are.equal("group", Source.normalize(held({ size = 2 })).kind)
        assert.are.same({ tank = false, healer = true, damage = true }, listing.roles)
    end)

    it("keeps unstated roles unknown", function()
        assert.are.same({}, Source.normalize(held({ need = 0 })).roles)
    end)

    it("classifies summons and battleground queues like OpenGroup", function()
        local summon = Source.normalize(held({ cat = 90001, class = "WARLOCK", title = "Org", price = 5000 }))
        assert.are.equal("summon", summon.kind)
        assert.are.equal(5000, summon.price)
        assert.are.equal("bgOffer", Source.normalize(held({ cat = 90002, acts = { 922 } })).kind)
        assert.are.equal("bgWant", Source.normalize(held({ cat = 90003, acts = { 922 } })).kind)
        assert.is_nil(Source.normalize(held({ price = 5000 })).price)
    end)

    it("tells a missing note from an empty one", function()
        local _, missing = Codec.decode("L1;Lead A;1;30;60;1;0;0;MAGE;7;2;811;0;0;Run")
        missing.got = START

        local listing = Source.normalize(missing)

        assert.are.same({ status = "text", text = "Run" }, listing.title)
        assert.are.same({ status = "notProvided" }, listing.note)
    end)

    it("marks second-hand listings and party members", function()
        local listing = Source.normalize(held({
            hops = 1,
            members = { { class = "PRIEST", role = 2 }, { class = "MAGE", role = 4 } },
        }, { unconfirmed = true, via = "Relay Er" }))

        assert.are.same({ confirmed = false, hops = 1, via = "Relay Er" }, listing.trust)
        assert.are.same({
            { classFile = "PRIEST", roles = { tank = false, healer = true, damage = false } },
            { classFile = "MAGE", roles = { tank = false, healer = false, damage = true } },
        }, listing.members)
    end)
end)

describe("DiscoveryStore", function()
    it("names activities from the catalog and keeps unknown ones", function()
        local world = newStore()
        world.store:put(Source.normalize(held({ acts = { 811, 802 } })))
        world.now = START + 30

        local listing = world.store:get("opengroup:Lead Er")

        assert.are.equal(30, listing.freshness.age)
        assert.are.same({
            {
                id = 811,
                name = "Blackrock Depths",
                kind = "dungeon",
                known = true,
                levelMin = 52,
                levelMax = 60,
                size = 5,
            },
            { id = 802, name = "Unknown activity 802", known = false },
        }, listing.activityInfo)
    end)

    it("filters by kind, activity, source and confirmation, newest first", function()
        local world = newStore()
        world.store:put(Source.normalize(held({ leader = "Old Group" }, { got = START - 50 })))
        world.store:put(Source.normalize(held({ leader = "New Group" })))
        world.store:put(Source.normalize(held({ leader = "Solo", size = 1, acts = { 806 } })))
        world.store:put(Source.normalize(held({ leader = "Relayed", hops = 1 }, { unconfirmed = true })))

        local function keys(filter)
            local out = {}
            for _, listing in ipairs(world.store:list(filter)) do
                out[#out + 1] = listing.owner.name
            end
            return out
        end

        assert.are.same({ "New Group", "Relayed", "Solo", "Old Group" }, keys())
        assert.are.same({ "New Group", "Relayed", "Old Group" }, keys({ kinds = { "group" } }))
        assert.are.same({ "Solo" }, keys({ activities = { 806, 999 } }))
        assert.are.same({ "New Group", "Solo", "Old Group" }, keys({ confirmedOnly = true }))
        assert.are.same({}, keys({ sources = { "native" } }))
    end)

    it("filters by role and level, flagging what it cannot tell", function()
        local world = newStore()
        world.store:put(Source.normalize(held({ leader = "Wants Tank", need = 1 })))
        world.store:put(Source.normalize(held({ leader = "Wants Heals", need = 2 })))
        world.store:put(Source.normalize(held({ leader = "Unsaid", need = 0, acts = { 859 } })))
        world.store:put(Source.normalize(held({ leader = "Custom", acts = {}, title = "Anything" })))

        local tanks = world.store:list({ role = "tank" })
        local names = {}
        for _, listing in ipairs(tanks) do
            names[listing.owner.name] = listing.uncertain or false
        end
        assert.are.same({ ["Wants Tank"] = false, Unsaid = { role = true }, Custom = false }, names)

        local level40 = {}
        for _, listing in ipairs(world.store:list({ level = 40 })) do
            level40[listing.owner.name] = listing.uncertain or false
        end
        assert.are.same({ Unsaid = false, Custom = { level = true } }, level40)
    end)

    it("removes, bounds and announces changes", function()
        local world = newStore()
        local seen = {}
        world.store:subscribe(function(revision)
            seen[#seen + 1] = revision
        end)
        world.store:subscribe(function()
            error("listener bug")
        end)

        world.store:put(Source.normalize(held()))
        assert.is_true(world.store:remove("opengroup:Lead Er"))
        assert.is_false(world.store:remove("opengroup:Lead Er"))
        world.store:put(Source.normalize(held()))
        assert.are.equal(1, world.store:size())
        assert.are.same({ 1, 2, 3 }, seen)
        assert.are.equal(3, world.store.listenerErrors)

        for index = 1, Store.MAX + 1 do
            world.store:put(Source.normalize(held({ leader = "Lead " .. index }, { got = START + index })))
        end
        assert.are.equal(500, world.store:size())
        assert.is_nil(world.store:get("opengroup:Lead 1"))
        assert.is_not_nil(world.store:get("opengroup:Lead 2"))
    end)

    it("hands out copies", function()
        local world = newStore()
        local listing = Source.normalize(held())
        world.store:put(listing)
        listing.note.text = "changed"
        world.store:get("opengroup:Lead Er").note.text = "changed"

        assert.are.equal("need a tank, full run", world.store:list()[1].note.text)
    end)
end)
