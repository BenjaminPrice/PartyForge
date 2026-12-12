local loader = require("support.addon_loader")
local FakeCatalog = require("support.fake_catalog")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local ChatSource, Store = ns.ChatSource, ns.DiscoveryStore

local START = 1000000

local function newWorld(level)
    local world = { now = START, level = level or 60 }
    local catalog = ns.Catalog.new(ns.ActivitySource.read(ns.Access.new({ C_LFGList = FakeCatalog.lfgList() })))
    local function now()
        return world.now
    end
    world.store = Store.new({
        now = now,
        catalog = function()
            return catalog
        end,
    })
    world.source = ChatSource.new({
        store = world.store,
        now = now,
        catalog = function()
            return catalog
        end,
        level = function()
            return world.level
        end,
    })
    return world
end

local function line(author, text, fields)
    local out = { author = author, text = text, channel = "LookingForGroup" }
    for key, value in pairs(fields or {}) do
        out[key] = value
    end
    return out
end

describe("ChatSource", function()
    it("turns a group post into a listing that keeps the post's words", function()
        local world = newWorld()

        assert.is_true(world.source:observe(line("Lead Er", "LFM BRD 3/5 need heals", { classFile = "WARRIOR" })))

        local listing = world.store:get("chat:Lead Er")
        assert.are.equal("Blackrock Depths", listing.activityInfo[1].name)
        listing.activityInfo, listing.related, listing.freshness.age = nil, nil, nil
        assert.are.same({
            key = "chat:Lead Er",
            source = "chat",
            owner = { name = "Lead Er", classFile = "WARRIOR" },
            kind = "group",
            activities = { 811 },
            size = 3,
            roles = { tank = false, healer = true, damage = false },
            guessed = { activities = false, roles = false, size = false },
            title = { status = "notProvided" },
            note = { status = "text", text = "LFM BRD 3/5 need heals" },
            where = { channel = "LookingForGroup" },
            freshness = { sentAt = START, expiresAt = START + 600 },
            trust = { confirmed = true, hops = 0 },
            reachability = { contact = "whisper", structuredRequest = false },
        }, listing)
        assert.are.equal(1, world.source:status().count)
    end)

    it("clears the posts it listed and leaves a relayed copy that replaced one", function()
        local world = newWorld()
        world.source:observe(line("Lead Er", "LFM BRD need heals"))
        world.source:observe(line("Other One", "LFM strat need tank"))
        world.store:remove("chat:Other One")
        world.store:put({
            key = "chat:Other One",
            source = "chat",
            owner = { name = "Other One" },
            kind = "group",
            activities = {},
            roles = {},
            title = { status = "notProvided" },
            note = { status = "text", text = "relayed" },
            where = { shard = 12 },
            freshness = { sentAt = START, expiresAt = START + 600 },
            trust = { confirmed = false, hops = 1, via = "Re Porter" },
            reachability = { contact = "whisper", structuredRequest = false },
        })

        world.source:clear()

        assert.is_nil(world.store:get("chat:Lead Er"))
        assert.are.equal("relayed", world.store:get("chat:Other One").note.text)
        world.now = START + 700
        world.source:expire()
        assert.is_not_nil(world.store:get("chat:Other One"))
    end)

    it("ignores lines that are not group posts", function()
        local world = newWorld()

        assert.is_false(world.source:observe(line("Sell Er", "WTS [Arcanite Bar]")))
        assert.are.equal(0, world.store:size())
    end)

    it("keeps one listing per author, replaced by their next group post", function()
        local world = newWorld()
        world.source:observe(line("Lead Er", "LFM BRD need heals"))
        world.now = START + 60
        world.source:observe(line("Lead Er", "LF1M BRD tank"))
        world.source:observe(line("Lead Er", "anyone up for a duel?"))

        local listing = world.store:get("chat:Lead Er")
        assert.are.equal("LF1M BRD tank", listing.note.text)
        assert.are.equal(START + 60, listing.freshness.sentAt)
        assert.are.equal(1, world.store:size())
    end)

    it("drops a listing ten minutes after the author's last group post", function()
        local world = newWorld()
        world.source:observe(line("Lead Er", "LFM BRD need heals"))
        world.source:observe(line("Solo Er", "LFG scholo tank"))
        world.now = START + 300
        world.source:observe(line("Solo Er", "LFG scholo tank"))

        world.now = START + 599
        world.source:expire()
        assert.is_not_nil(world.store:get("chat:Lead Er"))

        world.now = START + 600
        world.source:expire()
        assert.is_nil(world.store:get("chat:Lead Er"))
        assert.is_not_nil(world.store:get("chat:Solo Er"))

        world.now = START + 900
        world.source:expire()
        assert.are.equal(0, world.store:size())
    end)

    it("reads ambiguous names for the reader's level", function()
        local world = newWorld(20)

        world.source:observe(line("Low Er", "LFM DM need tank"))

        assert.are.same({ 799 }, world.store:get("chat:Low Er").activities)
    end)
end)

describe("DiscoveryStore with chat posts", function()
    it("marks a role guessed from a class as uncertain", function()
        local world = newWorld()
        world.source:observe(line("Lead Er", "LFM BRD need priest"))
        world.source:observe(line("Other Er", "LFM BRD need heals"))

        local listings = world.store:list({ role = "healer" })

        assert.are.equal(2, #listings)
        for _, listing in ipairs(listings) do
            local guessed = listing.key == "chat:Lead Er"
            assert.are.equal(guessed or nil, listing.uncertain and listing.uncertain.role)
        end
        assert.are.equal(1, #world.store:list({ role = "tank" }))
        assert.is_true(world.store:list({ role = "tank" })[1].uncertain.role)
    end)

    it("uses a level range the post states before the activity's own range", function()
        local world = newWorld()
        world.source:observe(line("Lead Er", "LFM BRD 58-60 need heals"))

        assert.are.equal(1, #world.store:list({ level = 59 }))
        assert.are.same({}, world.store:list({ level = 53 }))
    end)
end)
