local loader = require("support.addon_loader")

local Codec = loader.load("PartyForge", loader.partyForgeGlobals()).OpenGroupCodec

local Upstream = require("support.opengroup_upstream")

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for key, item in pairs(value) do
        out[key] = copy(item)
    end
    return out
end

local function upstreamAsOurs(kind, data)
    local out = copy(data)
    if kind == "H1" or kind == "A1" then
        return {
            shard = data.shard,
            level = data.level,
            protocolVersion = data.shown,
            clientVersion = data.version,
        }
    elseif kind == "L1" or kind == "G1" then
        out.category, out.cat = out.cat, nil
        out.activities, out.acts = out.acts, nil
    elseif kind == "F1" then
        for _, item in ipairs(out.items) do
            item.activity, item.act = item.act, nil
            item.moreActivities, item.more = item.more, nil
        end
    elseif kind == "C1" then
        for _, item in ipairs(out.items) do
            item.author, item.leader = item.leader, nil
            item.activity, item.act = item.act, nil
        end
    elseif kind == "R1" then
        out.sources, out.what = out.what, nil
    end
    return out
end

local function oursComparable(kind, data)
    local out = copy(data)
    if kind == "L1" or kind == "G1" then
        out.title = out.title or ""
        out.note = out.note or ""
    end
    return out
end

local function upstreamListing(listing)
    return {
        leader = listing.leader,
        seq = listing.seq,
        shard = listing.shard,
        level = listing.level,
        size = listing.size,
        age = listing.age,
        hops = listing.hops,
        class = listing.class,
        need = listing.need,
        cat = listing.category,
        acts = listing.activities,
        price = listing.price,
        quest = listing.quest,
        title = listing.title,
        note = listing.note,
        spots = listing.spots,
        members = listing.members,
    }
end

local LISTINGS = {
    {
        leader = "Leader",
        seq = 7,
        shard = 47,
        level = 58,
        size = 3,
        age = 12,
        hops = 0,
        class = "PRIEST",
        need = 5,
        category = 2,
        activities = { 801, 802 },
        title = "",
        note = "Full clear; no |cffff0000 links|r",
        spots = { { role = 1 }, { role = 4, class = "HUNTER", min = 54, max = 52 }, { role = 0 } },
        members = { { class = "PRIEST", role = 2 }, { class = "WARRIOR", role = 1 }, { class = "UNKNOWN", role = 9 } },
    },
    {
        leader = "Solo",
        seq = 1,
        shard = 3,
        level = 60,
        size = 1,
        class = "druid",
        need = 7,
        category = 2,
        activities = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 },
    },
    {
        leader = "Porter",
        seq = 2,
        shard = 9,
        level = 60,
        size = 1,
        class = "WARLOCK",
        category = 90001,
        price = 5000,
        title = "Orgrimmar",
    },
    {
        leader = "Quester",
        seq = 3,
        shard = 9,
        level = 40,
        size = 2,
        class = "SHAMAN",
        category = 116,
        quest = 1234,
        title = "Some quest title that is far longer than forty characters",
        note = string.rep("n", 200),
        spots = { { role = 2 }, { role = 4 }, { role = 4 }, { role = 4 }, { role = 4 } },
        members = {
            { class = "SHAMAN", role = 2 },
            { class = "MAGE", role = 4 },
            { class = "ROGUE", role = 4 },
            { class = "HUNTER", role = 4 },
            { class = "DRUID", role = 1 },
            { class = "PALADIN", role = 1 },
        },
    },
}

describe("OpenGroup codec encoding matches upstream byte for byte", function()
    for index, listing in ipairs(LISTINGS) do
        it("listing " .. index, function()
            local ours = Codec.encode.listing(listing)
            assert.are.equal(Upstream.listing(upstreamListing(listing)), ours)
            assert.is_true(#ours <= Codec.MAX_LENGTH)
            assert.are.equal(Upstream.groupListing(upstreamListing(listing)), Codec.encode.partyListing(listing))
        end)
    end

    it("simple messages", function()
        assert.are.equal(Upstream.ping("tok;en|x"), Codec.encode.ping("tok;en|x"))
        assert.are.equal(Upstream.pong("abc", 12), Codec.encode.pong("abc", 12))
        assert.are.equal(Upstream.unlist("Leader", 9), Codec.encode.delist("Leader", 9))
        assert.are.equal(Upstream.join("death knight", 61, 9), Codec.encode.joinRequest("death knight", 61, 9))
        assert.are.equal(Upstream.join("PRIEST", 300, 6), Codec.encode.joinRequest("PRIEST", 300, 6))
        assert.are.equal(Upstream.groupUnlisted(4), Codec.encode.partyDelist(4))
        assert.are.equal(Upstream.groupAsk(), Codec.encode.partyListingRequest())
    end)

    it("peer exchange", function()
        local peers = {}
        for index = 1, 14 do
            peers[#peers + 1] = { name = "Peer:" .. index .. ",x", shard = index * 3 }
        end
        peers[3].name = ""

        local upstreamPeers = {}
        for _, peer in ipairs(peers) do
            upstreamPeers[#upstreamPeers + 1] = { peer.name, peer.shard }
        end

        assert.are.equal(Upstream.peerList(upstreamPeers), Codec.encode.peers(peers))
        assert.is_nil(Codec.encode.peers({ { name = "", shard = 1 } }))
    end)
end)

describe("OpenGroup hello", function()
    it("advertises the implemented protocol level and PartyForge's own version", function()
        assert.are.equal("H1;47;60;0.6.2;PartyForge-0.1.0", Codec.encode.hello(47, 60, "PartyForge-0.1.0"))
        assert.are.equal("A1;47;60;0.6.2;PartyForge-0.1.0", Codec.encode.answer(47, 60, "PartyForge-0.1.0-dev"))
    end)

    it("is read by upstream without an update notice or the compressed chat feed", function()
        local kind, data = Upstream.parse(Codec.encode.hello(47, 60, "PartyForge-0.1.0-dev"))

        assert.are.equal("H1", kind)
        assert.are.equal("PartyForge-0.1.0", data.version)
        assert.are.equal("0.6.2", data.shown)
        assert.is_nil(Upstream.versionNumber(data.version))
        assert.is_true((Upstream.versionNumber(data.version) or 0) < 603)
        assert.is_true(Upstream.versionNumber(data.shown) < Upstream.versionNumber(Upstream.VERSION))
    end)

    it("reads upstream hellos, including senders without a client version", function()
        assert.are.same(
            { shard = 47, level = 60, protocolVersion = "0.6.3-beta", clientVersion = "0.6.3-beta" },
            select(2, Codec.decode(Upstream.hello(47, 60)))
        )
        assert.are.same(
            { shard = 1, level = 2, protocolVersion = "0.5.0", clientVersion = "0.5.0" },
            select(2, Codec.decode("H1;1;2;0.5.0"))
        )
        assert.are.same(
            { shard = 1, level = 2, protocolVersion = "", clientVersion = "" },
            select(2, Codec.decode("A1;1;2"))
        )
    end)
end)

local function upstreamCorpus()
    local corpus = {
        Upstream.hello(47, 60),
        Upstream.answer(12, 1),
        Upstream.peerList({ { "Alpha", 1 }, { "Beta", 2 } }),
        Upstream.ping("token"),
        Upstream.pong("token", 5),
        Upstream.unlist("Leader", 4),
        Upstream.join("MAGE", 30, 4),
        Upstream.invited("Deadmines run"),
        Upstream.groupUnlisted(3),
        Upstream.groupAsk(),
        Upstream.reporting(12, "fc"),
        Upstream.reporting(3),
        "R1;1;zz",
    }
    for _, listing in ipairs(LISTINGS) do
        corpus[#corpus + 1] = Upstream.listing(upstreamListing(listing))
        corpus[#corpus + 1] = Upstream.groupListing(upstreamListing(listing))
    end

    local finderItems = {}
    for index = 1, 30 do
        finderItems[#finderItems + 1] = {
            leader = "Leader" .. index,
            act = 800 + index,
            size = index % 5 + 1,
            need = index % 8,
            age = index * 7,
            more = index % 3 == 0 and { 1, 2, 3, 4 } or nil,
        }
    end
    for _, message in ipairs(Upstream.finderDigest(47, 9, finderItems)) do
        corpus[#corpus + 1] = message
    end

    local chatItems = {}
    for index = 1, 12 do
        chatItems[#chatItems + 1] = {
            leader = "Poster" .. index,
            age = index,
            act = index,
            need = 4,
            size = 1,
            text = "LFM SM ~ need heals ^ " .. index,
        }
    end
    for _, message in ipairs(Upstream.chatDigest(47, 3, chatItems)) do
        corpus[#corpus + 1] = message
    end
    return corpus
end

describe("OpenGroup codec decoding matches upstream", function()
    it("decodes every upstream-built message to the same values", function()
        for _, message in ipairs(upstreamCorpus()) do
            local upstreamKind, upstreamData = Upstream.parse(message)
            local kind, data = Codec.decode(message)

            assert.are.equal(upstreamKind, kind, message)
            assert.are.same(upstreamAsOurs(upstreamKind, upstreamData), oursComparable(kind, data), message)
        end
    end)

    it("accepts and rejects the same mutated messages", function()
        local seed = 12345
        local function random(limit)
            seed = (seed * 1103515245 + 12345) % 2147483648
            return seed % limit + 1
        end
        local inserts = { ";", ",", "/", ":", "~", "^", "a", "9", "-1", "nan", "inf", "99999999999", " ", "|" }

        local function mutate(message)
            local position = random(#message + 1)
            local choice = random(4)
            if choice == 1 then
                return message:sub(1, position - 1) .. message:sub(position + 1)
            elseif choice == 2 then
                return message:sub(1, position - 1) .. inserts[random(#inserts)] .. message:sub(position)
            elseif choice == 3 then
                return message:sub(1, position - 1)
            end
            return message:sub(1, position - 1) .. inserts[random(#inserts)] .. message:sub(position + 1)
        end

        local compared = 0
        for _, original in ipairs(upstreamCorpus()) do
            local message = original
            for _ = 1, 60 do
                message = mutate(message)
                if #message == 0 then
                    message = original
                end
                local upstreamKind, upstreamData = Upstream.parse(message)
                if upstreamKind ~= "T1" and upstreamKind ~= "B1" then
                    local kind, data = Codec.decode(message)
                    assert.are.equal(upstreamKind, kind, message)
                    if kind then
                        assert.are.same(upstreamAsOurs(upstreamKind, upstreamData), oursComparable(kind, data), message)
                    end
                    compared = compared + 1
                end
            end
        end
        assert.is_true(compared > 1000)
    end)
end)

describe("OpenGroup codec input handling", function()
    it("shortens text without splitting a character", function()
        local text = "a" .. string.rep("\195\169", 25)

        local cut = Codec.clean(text, 40)

        assert.are.equal("a" .. string.rep("\195\169", 19), cut)
        assert.are.equal(string.rep("\195\169", 20), Codec.clean(string.rep("\195\169", 25), 40))
        assert.are.equal("abc", Codec.clean(" abc;", 40):sub(1, 3))
    end)

    it("keeps a missing note distinct from an empty one", function()
        local base = "L1;Leader;1;2;60;5;0;0;PRIEST;7;2;801;0;0;"

        local _, missing = Codec.decode(base .. "Title")
        local _, empty = Codec.decode(base .. "Title;")
        local _, untitled = Codec.decode("L1;Leader;1;2;60;5;0;0;PRIEST;7;2;801;0;0")

        assert.is_nil(missing.note)
        assert.are.equal("", empty.note)
        assert.is_nil(untitled.title)
        assert.is_nil(untitled.note)
    end)

    it("rejects oversized, non-string, unknown and unsupported messages", function()
        assert.is_nil(Codec.decode("P1;" .. string.rep("a", 253)))
        assert.is_nil(Codec.decode(nil))
        assert.is_nil(Codec.decode(42))
        assert.is_nil(Codec.decode("Z9;1"))
        assert.is_nil(Codec.decode("T1;Origin;47;1;1;1;0;;;!!!!"))
        assert.is_nil(Codec.decode("B1;100"))
        assert.is_nil(Codec.decode(""))
    end)

    it("rejects stale listings and range violations", function()
        assert.is_nil(Codec.decode("L1;Leader;1;2;60;5;301;0;PRIEST;7;2;801;0;0;;"))
        assert.is_nil(Codec.decode("L1;Leader;1;2;60;0;0;0;PRIEST;7;2;801;0;0;;"))
        assert.is_nil(Codec.decode("L1;Leader;1;2;60;5;0;0;PRIEST;8;2;801;0;0;;"))
        assert.is_nil(Codec.decode("L1;;1;2;60;5;0;0;PRIEST;7;2;801;0;0;;"))
        assert.is_nil(Codec.decode("L1;Leader;1;2;60;5;0;0;PRIEST;7;2;;0;0;;"))
    end)

    it("bounds list sizes taken from untrusted input", function()
        local activities = {}
        for index = 1, 20 do
            activities[index] = tostring(index)
        end
        local _, listing =
            Codec.decode("L1;Leader;1;2;60;5;0;0;PRIEST;7;2;" .. table.concat(activities, ",") .. ";0;0;;")
        assert.are.equal(Codec.MAX_ACTIVITIES, #listing.activities)

        local peers = {}
        for index = 1, 15 do
            peers[index] = "P" .. index .. ":" .. index
        end
        local _, exchange = Codec.decode("X1;" .. table.concat(peers, ","))
        assert.are.equal(Codec.MAX_PEERS, #exchange.peers)
    end)

    it("keeps every encoded message within the send limit", function()
        local long = string.rep("x", 400)
        for _, message in ipairs({
            Codec.encode.listing({ leader = long, class = long, title = long, note = long, activities = { 1 } }),
            Codec.encode.hello(99999, 200, long),
            Codec.encode.ping(long),
            Codec.encode.delist(long, 2 ^ 31),
        }) do
            assert.is_true(#message <= Codec.MAX_LENGTH, message)
            assert.is_nil(message:find("[|\r\n]"))
        end
    end)
end)

describe("OpenGroup fixture packaging", function()
    it("never ships the upstream test fixture", function()
        local toc = require("toc")
        for _, file in ipairs(toc.packageFiles("PartyForge")) do
            assert.is_nil(file:find("fixtures", 1, true), file)
            assert.is_nil(file:find("Proto.lua", 1, true), file)
        end
    end)
end)
