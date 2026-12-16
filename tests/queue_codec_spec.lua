local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Codec, Board, Session = ns.QueueCodec, ns.QueueBoard, ns.QueueSession

local function announce(overrides)
    local entry = {
        hops = 0,
        session = "1a2b",
        revision = 3,
        waited = 42,
        activities = { 799, 807 },
        members = {
            { name = "Ji Unit", roles = { tank = true, dps = true } },
            { name = "Bo Dax", roles = { healer = true } },
        },
    }
    for key, value in pairs(overrides or {}) do
        entry[key] = value
    end
    return entry
end

describe("QueueCodec", function()
    it("writes and reads a queue entry", function()
        local message = Codec.encode.announce(announce())

        assert.are.equal("Q1;0;1a2b;3;42;799,807;Ji Unit:td,Bo Dax:h", message)
        local decoded = Codec.decode(message)
        assert.are.equal("announce", decoded.kind)
        assert.are.equal("Ji Unit", decoded.owner)
        assert.are.same(announce().members, decoded.members)
        assert.are.same({ 799, 807 }, decoded.activities)
        assert.are.same({ 0, "1a2b", 3, 42 }, { decoded.hops, decoded.session, decoded.revision, decoded.waited })
    end)

    it("writes and reads a withdrawal", function()
        local message = Codec.encode.withdraw({ hops = 1, session = "ff", revision = 2, owner = "Ji Unit" })

        assert.are.equal("Q0;1;ff;2;Ji Unit", message)
        assert.are.same(
            { kind = "withdraw", hops = 1, session = "ff", revision = 2, owner = "Ji Unit" },
            Codec.decode(message)
        )
    end)

    it("refuses to write entries it could not send", function()
        local long = {}
        for index = 1, 5 do
            long[index] = { name = string.rep("N", 50) .. index, roles = { dps = true } }
        end
        local many = {}
        for index = 1, 13 do
            many[index] = 800 + index
        end
        local bad = {
            announce({ hops = 2 }),
            announce({ session = "not hex" }),
            announce({ session = string.rep("a", 17) }),
            announce({ revision = 0 }),
            announce({ waited = -1 }),
            announce({ waited = 1.5 }),
            announce({ activities = {} }),
            announce({ activities = many }),
            announce({ activities = { 0 } }),
            announce({ members = {} }),
            announce({ members = { { name = "A;B", roles = { dps = true } } } }),
            announce({ members = { { name = "Ji Unit", roles = {} } } }),
            announce({ members = long }),
            announce({ members = { long[1], long[2], long[3], long[4], long[5], long[1] } }),
        }
        for index, entry in ipairs(bad) do
            assert.is_nil(Codec.encode.announce(entry), tostring(index))
        end
        assert.is_nil(Codec.encode.withdraw({ hops = 0, session = "ff", revision = 1, owner = "" }))
        assert.is_nil(Codec.encode.withdraw({ hops = 0, session = "ff", revision = 1, owner = string.rep("N", 250) }))
    end)

    it("ignores messages that are malformed or not its own", function()
        local good = Codec.encode.announce(announce())
        local bad = {
            "H1;47;60;0.6.2;PF-1",
            "Q1;0;1a2b;3;42;799,807",
            "Q1;0;1a2b;3;42;;Ji Unit:t",
            "Q1;0;1a2b;3;42;799,x;Ji Unit:t",
            "Q1;0;1a2b;3;42;799;Ji Unit:tx",
            "Q1;0;1a2b;3;42;799;Ji Unit",
            "Q1;2;1a2b;3;42;799;Ji Unit:t",
            "Q1;0;1a2b;3;9999999999;799;Ji Unit:t",
            "Q1;0;zz;3;42;799;Ji Unit:t",
            "Q1;0;1a2b;3;42;1,2,3,4,5,6,7,8,9,10,11,12,13;Ji Unit:t",
            "Q1;0;1a2b;3;42;799;A:t,B:t,C:t,D:t,E:t,F:t",
            "Q0;0;ff;1",
            "Q0;0;ff;1;A,B",
            good .. string.rep("x", 255),
            42,
        }
        for _, message in ipairs(bad) do
            assert.is_nil(Codec.decode(message), tostring(message))
        end
    end)
end)

describe("QueueBoard", function()
    local clock, board
    before_each(function()
        clock = 100
        board = Board.new({
            clock = function()
                return clock
            end,
        })
    end)

    local function heard(overrides)
        return Codec.decode(Codec.encode.announce(announce(overrides)))
    end

    it("keeps one entry per owner and dates it from the wait it reports", function()
        assert.are.equal("new", board:apply(heard()))
        clock = 110
        assert.are.equal("repeated", board:apply(heard()))
        assert.are.equal("stale", board:apply(heard({ revision = 2 })))
        assert.are.equal("updated", board:apply(heard({ revision = 4, waited = 99, activities = { 807 } })))

        local list = board:list()
        assert.are.equal(1, board:count())
        assert.are.same(
            { "Ji Unit", 58, { 807 }, 4 },
            { list[1].id, list[1].since, list[1].activities, list[1].revision }
        )
        assert.are.equal("new", board:apply(heard({ session = "beef", waited = 0, revision = 1 })))
        assert.are.equal(110, board:list()[1].since)
    end)

    it("lists the longest-waiting entries first", function()
        board:apply(heard({ waited = 5 }))
        board:apply(heard({ members = { { name = "Old One", roles = { dps = true } } }, waited = 50 }))
        board:apply(heard({ members = { { name = "Also Old", roles = { dps = true } } }, waited = 50 }))

        local ids = {}
        for _, entry in ipairs(board:list()) do
            ids[#ids + 1] = entry.id
        end
        assert.are.same({ "Also Old", "Old One", "Ji Unit" }, ids)
    end)

    it("removes an entry on a withdrawal for its session that isn't older", function()
        board:apply(heard())

        assert.is_false(board:withdraw({ owner = "Ji Unit", session = "1a2b", revision = 2 }))
        assert.is_false(board:withdraw({ owner = "Ji Unit", session = "beef", revision = 9 }))
        assert.is_false(board:withdraw({ owner = "Nobody", session = "1a2b", revision = 9 }))
        assert.are.equal(1, board:count())
        assert.is_true(board:withdraw({ owner = "Ji Unit", session = "1a2b", revision = 3 }))
        assert.are.equal(0, board:count())
    end)

    it("forgets entries not heard again within the time limit", function()
        board:apply(heard())
        clock = 100 + Board.TTL
        board:expire()
        assert.are.equal(1, board:count())

        clock = clock + 1
        board:expire()
        assert.are.equal(0, board:count())
    end)

    it("holds a bounded number of entries", function()
        local max = Board.MAX
        Board.MAX = 2
        board:apply(heard({ members = { { name = "A", roles = { dps = true } } } }))
        board:apply(heard({ members = { { name = "B", roles = { dps = true } } } }))

        local full = board:apply(heard({ members = { { name = "C", roles = { dps = true } } } }))
        local update = board:apply(heard({ members = { { name = "B", roles = { dps = true } } }, revision = 9 }))
        Board.MAX = max

        assert.are.same({ "full", "updated", 2 }, { full, update, board:count() })
        board:clear()
        assert.are.equal(0, board:count())
    end)

    it("gives copies", function()
        board:apply(heard())
        local list = board:list()
        list[1].activities[1] = 1
        list[1].members[1].roles.healer = true

        assert.are.same({ 799, 807 }, board:list()[1].activities)
        assert.is_nil(board:list()[1].members[1].roles.healer)
    end)
end)

describe("QueueSession", function()
    local clock, session
    before_each(function()
        clock = 50
        local next = 0
        session = Session.new({
            clock = function()
                return clock
            end,
            newSession = function()
                next = next + 1
                return "s" .. next
            end,
        })
    end)

    local me = { { name = "Ji Unit", roles = { tank = true } } }

    it("announces nothing until joined", function()
        assert.is_false(session:isQueued())
        assert.is_nil(session:announcement())
        assert.is_nil(session:entry())
        assert.is_nil(session:leave())
        assert.is_nil(session:waited())
        session:change({ 799 }, me)
        assert.is_false(session:isQueued())
    end)

    it("keeps its session and start through changes", function()
        session:join({ 799 }, me)
        clock = 80.7
        session:change({ 807 }, me)

        assert.are.same({
            hops = 0,
            session = "s1",
            revision = 2,
            waited = 30,
            activities = { 807 },
            members = me,
        }, session:announcement())
        assert.are.same({ id = "Ji Unit", since = 50, activities = { 807 }, members = me }, session:entry())
    end)

    it("leaves with a withdrawal for the current revision and starts afresh on joining again", function()
        session:join({ 799 }, me)
        session:change({ 799 }, me)

        assert.are.same({ hops = 0, session = "s1", revision = 2, owner = "Ji Unit" }, session:leave())
        assert.is_false(session:isQueued())
        session:join({ 799 }, me)
        assert.are.same({ "s2", 1 }, { session:announcement().session, session:announcement().revision })
    end)

    it("keeps its own copy of what was queued", function()
        local activities = { 799 }
        local members = { { name = "Ji Unit", roles = { tank = true } } }
        session:join(activities, members)
        activities[1] = 1
        members[1].roles.dps = true

        assert.are.same({ 799 }, session:announcement().activities)
        assert.are.same({ tank = true }, session:announcement().members[1].roles)
    end)
end)
