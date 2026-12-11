local loader = require("support.addon_loader")
local Upstream = require("support.opengroup_upstream")
local FakeCatalog = require("support.fake_catalog")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Codec, RelaySource, ChatSource, Store = ns.OpenGroupCodec, ns.RelaySource, ns.ChatSource, ns.DiscoveryStore

local START = 1000000

local function newWorld()
    local world = { now = START }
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
    world.chat = ChatSource.new({
        store = world.store,
        now = now,
        catalog = function()
            return catalog
        end,
        level = function()
            return 60
        end,
    })
    world.relays = RelaySource.new({
        store = world.store,
        now = now,
        isMe = function(name)
            return name == "Ji Unit"
        end,
        isIgnored = function(name)
            return name == "Bad Actor"
        end,
    })
    return world
end

local function decoded(messages)
    local out = {}
    for index, message in ipairs(messages) do
        local _, data = Codec.decode(message)
        out[index] = data
    end
    return out
end

local function finderDigest(digest, items)
    return decoded(Upstream.finderDigest(12, digest, items))
end

local function chatDigest(digest, items)
    return decoded(Upstream.chatDigest(12, digest, items))
end

local function strip(listing)
    listing.activityInfo, listing.related, listing.freshness.age = nil, nil, nil
    return listing
end

describe("RelaySource Group Finder digests", function()
    it("lists another shard's groups second-hand, aged by what the reporter said", function()
        local world = newWorld()

        for _, part in
            ipairs(finderDigest(1, {
                { leader = "Far Lead", act = 811, size = 3, need = 2, age = 40, more = { 812 } },
                { leader = "Far Solo", act = 797, size = 1, need = 5, age = 0 },
                { leader = "Far Pair", act = 797, size = 2, need = 1, age = 0 },
            }))
        do
            world.relays:onFinderDigest("Re Porter", part)
        end

        assert.are.same({
            key = "relay:Far Lead",
            source = "relay",
            owner = { name = "Far Lead" },
            kind = "group",
            activities = { 811, 812 },
            size = 3,
            roles = { tank = false, healer = true, damage = false },
            title = { status = "unavailable" },
            note = { status = "unavailable" },
            where = { shard = 12 },
            freshness = { sentAt = START - 40, expiresAt = START + 260 },
            trust = { confirmed = false, hops = 1, via = "Re Porter" },
            reachability = { contact = "whisper", structuredRequest = false },
        }, strip(world.store:get("relay:Far Lead")))
        assert.are.equal("group", world.store:get("relay:Far Pair").kind)
        local solo = world.store:get("relay:Far Solo")
        assert.are.equal("player", solo.kind)
        assert.are.same({ tank = true, healer = false, damage = true }, solo.roles)
        assert.are.same({ finder = 3, chat = 0 }, world.relays:status())
    end)

    it("replaces a reporter's groups with its next finished digest, across parts", function()
        local world = newWorld()
        for _, part in
            ipairs(finderDigest(1, {
                { leader = "Old Lead", act = 811, size = 3, need = 2, age = 0 },
                { leader = "Kept Lead", act = 811, size = 3, need = 2, age = 0 },
            }))
        do
            world.relays:onFinderDigest("Re Porter", part)
        end
        for _, part in ipairs(finderDigest(1, { { leader = "Other Lead", act = 811, size = 2, need = 1, age = 0 } })) do
            world.relays:onFinderDigest("Other Reporter", part)
        end

        local items = {}
        for index = 1, 40 do
            items[index] = { leader = "Lead" .. index, act = 811, size = 2, need = 1, age = 0 }
        end
        items[#items + 1] = { leader = "Kept Lead", act = 811, size = 4, need = 4, age = 0 }
        local parts = finderDigest(2, items)
        assert.is_true(#parts > 1)
        world.relays:onFinderDigest("Re Porter", parts[1])
        assert.is_not_nil(world.store:get("relay:Old Lead"))
        for index = 2, #parts do
            world.relays:onFinderDigest("Re Porter", parts[index])
        end

        assert.is_nil(world.store:get("relay:Old Lead"))
        assert.are.equal(4, world.store:get("relay:Kept Lead").size)
        assert.is_not_nil(world.store:get("relay:Other Lead"))
        assert.are.same({ finder = 42, chat = 0 }, world.relays:status())
    end)

    it("leaves out the player and ignored players, and forgets groups after five minutes", function()
        local world = newWorld()
        for _, part in
            ipairs(finderDigest(1, {
                { leader = "Ji Unit", act = 811, size = 3, need = 2, age = 0 },
                { leader = "Bad Actor", act = 811, size = 3, need = 2, age = 0 },
                { leader = "Far Lead", act = 811, size = 3, need = 2, age = 100 },
            }))
        do
            world.relays:onFinderDigest("Re Porter", part)
        end
        assert.are.equal(1, world.store:size())

        world.now = START + 199
        world.relays:expire()
        assert.is_not_nil(world.store:get("relay:Far Lead"))
        world.now = START + 200
        world.relays:expire()
        assert.are.equal(0, world.store:size())
    end)
end)

describe("RelaySource chat digests", function()
    local function relayPost(world, author, text, fields)
        local item = { leader = author, age = 30, act = 811, need = 2, size = 3, text = text }
        for key, value in pairs(fields or {}) do
            item[key] = value
        end
        for _, part in ipairs(chatDigest(fields and fields.digest or 1, { item })) do
            world.relays:onChatDigest("Re Porter", part)
        end
    end

    it("lists another shard's posts in the chat source, second-hand", function()
        local world = newWorld()

        relayPost(world, "Far Poster", "LFM BRD need heals")

        assert.are.same({
            key = "chat:Far Poster",
            source = "chat",
            owner = { name = "Far Poster" },
            kind = "group",
            activities = { 811 },
            size = 3,
            roles = { tank = false, healer = true, damage = false },
            title = { status = "notProvided" },
            note = { status = "text", text = "LFM BRD need heals" },
            where = { shard = 12, channel = "LookingForGroup" },
            freshness = { sentAt = START - 30, expiresAt = START + 570 },
            trust = { confirmed = false, hops = 1, via = "Re Porter" },
            reachability = { contact = "whisper", structuredRequest = false },
        }, strip(world.store:get("chat:Far Poster")))
        assert.are.same({ finder = 0, chat = 1 }, world.relays:status())
    end)

    it("never overwrites a post seen first-hand", function()
        local world = newWorld()
        world.chat:observe({ author = "Both Ways", text = "LFM BRD need tank", channel = "LookingForGroup" })

        relayPost(world, "Both Ways", "LFM BRD need heals")

        local listing = world.store:get("chat:Both Ways")
        assert.are.equal("LFM BRD need tank", listing.note.text)
        assert.are.equal(0, listing.trust.hops)
        assert.are.same({ finder = 0, chat = 0 }, world.relays:status())
    end)

    it("gives way to a first-hand post and never removes it later", function()
        local world = newWorld()
        relayPost(world, "Both Ways", "LFM BRD need heals")
        world.chat:observe({ author = "Both Ways", text = "LFM BRD need tank", channel = "LookingForGroup" })
        assert.are.same({ finder = 0, chat = 0 }, world.relays:status())

        relayPost(world, "Someone Else", "LFM BRD need dps", { digest = 2 })
        world.now = START + 590
        world.relays:expire()

        local listing = world.store:get("chat:Both Ways")
        assert.are.equal("LFM BRD need tank", listing.note.text)
        assert.are.equal(0, listing.trust.hops)
        assert.is_nil(world.store:get("chat:Someone Else"))
    end)
end)
