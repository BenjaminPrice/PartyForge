local loader = require("support.addon_loader")
local secret = require("support.secret")
local FakeCatalog = require("support.fake_catalog")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Access, ActivitySource, Catalog, Composer = ns.Access, ns.ActivitySource, ns.Catalog, ns.Composer

local DEADMINES, ULDAMAN, UBRS, WARSONG = 799, 807, 837, 922

local catalog = Catalog.new(ActivitySource.read(Access.new(secret.env({}, { C_LFGList = FakeCatalog.lfgList() }))))

local ROLE_CODES = { t = "tank", h = "healer", d = "dps" }

local function member(name, codes)
    local roles = {}
    for code in codes:gmatch(".") do
        roles[ROLE_CODES[code]] = true
    end
    return { name = name, roles = roles }
end

-- entry("a", 1, "td") is a solo; entry("p", 2, { A = "t", B = "h" }) a premade, members by name.
local function entry(id, since, roles, activities)
    local members = {}
    if type(roles) == "string" then
        members[1] = member(id, roles)
    else
        local names = {}
        for name in pairs(roles) do
            names[#names + 1] = name
        end
        table.sort(names)
        for _, name in ipairs(names) do
            members[#members + 1] = member(name, roles[name])
        end
    end
    return { id = id, since = since, activities = activities or { DEADMINES }, members = members }
end

local function standardFive(prefix, since)
    return {
        entry(prefix .. "t", since, "t"),
        entry(prefix .. "h", since + 1, "h"),
        entry(prefix .. "d1", since + 2, "d"),
        entry(prefix .. "d2", since + 3, "d"),
        entry(prefix .. "d3", since + 4, "d"),
    }
end

local function counts(roles)
    local out = { tank = 0, healer = 0, dps = 0 }
    for _, role in pairs(roles) do
        out[role] = out[role] + 1
    end
    return out
end

describe("Composer", function()
    it("groups five solos who fill a tank, a healer and three DPS", function()
        local match = Composer.find(standardFive("", 0), catalog)

        assert.are.same({
            activity = DEADMINES,
            entries = { "t", "h", "d1", "d2", "d3" },
            roles = { t = "tank", h = "healer", d1 = "dps", d2 = "dps", d3 = "dps" },
        }, match)
    end)

    it("finds nothing until the roles can be filled", function()
        local queue = standardFive("", 0)
        table.remove(queue, 2)
        queue[#queue + 1] = entry("x", 10, "d")

        assert.is_nil(Composer.find(queue, catalog))
        assert.is_nil(Composer.find({}, catalog))
    end)

    it("gives flexible players the roles still open", function()
        local queue = {
            entry("a", 1, "thd"),
            entry("b", 2, "thd"),
            entry("c", 3, "thd"),
            entry("d", 4, "thd"),
            entry("e", 5, "thd"),
        }

        local match = Composer.find(queue, catalog)

        assert.are.same({ tank = 1, healer = 1, dps = 3 }, counts(match.roles))
        assert.are.same({ a = "tank", b = "healer", c = "dps", d = "dps", e = "dps" }, match.roles)
    end)

    it("moves a flexible player off a role someone else can only fill", function()
        local queue = {
            entry("flex", 1, "td"),
            entry("tank", 2, "t"),
            entry("h", 3, "h"),
            entry("d1", 4, "d"),
            entry("d2", 5, "d"),
        }

        local match = Composer.find(queue, catalog)

        assert.are.equal("dps", match.roles.flex)
        assert.are.equal("tank", match.roles.tank)
    end)

    it("joins premades of two and two with a solo, keeping each premade whole", function()
        local queue = {
            entry("pair1", 1, { Ann = "t", Bob = "d" }),
            entry("solo", 2, "d"),
            entry("pair2", 3, { Cid = "h", Dee = "d" }),
        }

        local match = Composer.find(queue, catalog)

        assert.are.same({ "pair1", "solo", "pair2" }, match.entries)
        assert.are.same({ Ann = "tank", Bob = "dps", solo = "dps", Cid = "healer", Dee = "dps" }, match.roles)
    end)

    it("leaves out a premade whose roles don't fit and never splits it", function()
        local queue = {
            entry("t", 1, "t"),
            entry("healers", 2, { Hal = "h", Hes = "h" }),
            entry("h", 3, "h"),
            entry("d1", 4, "d"),
            entry("d2", 5, "d"),
            entry("d3", 6, "d"),
        }

        local match = Composer.find(queue, catalog)

        assert.are.same({ "t", "h", "d1", "d2", "d3" }, match.entries)
    end)

    it("gives a contested healer to the group of the longest-waiting tank", function()
        local queue = {
            entry("newTank", 20, "t"),
            entry("oldTank", 1, "t"),
            entry("healer", 5, "h"),
            entry("d1", 6, "d"),
            entry("d2", 7, "d"),
            entry("d3", 8, "d"),
        }

        local match = Composer.find(queue, catalog)

        assert.are.same({ "oldTank", "healer", "d1", "d2", "d3" }, match.entries)
    end)

    it("prefers the longest-waiting players over a group that completes sooner", function()
        local queue = {
            entry("t", 1, "t"),
            entry("h", 2, "h"),
            entry("old", 3, "d"),
            entry("pair", 4, { Ann = "d", Bob = "d" }),
            entry("d", 5, "d"),
            entry("late", 6, "d"),
        }

        local match = Composer.find(queue, catalog)

        assert.are.same({ "t", "h", "old", "pair" }, match.entries)
    end)

    it("moves on to the next player when the longest-waiting one can't be grouped", function()
        local queue = standardFive("", 10)
        queue[#queue + 1] = entry("lonely", 1, "t", { ULDAMAN })

        local match = Composer.find(queue, catalog)

        assert.are.equal(DEADMINES, match.activity)
        assert.are.same({ "t", "h", "d1", "d2", "d3" }, match.entries)
    end)

    it("puts a player queued for several dungeons in one group, in the dungeon of the longest-waiting", function()
        local queue = {
            entry("multi", 1, "t", { ULDAMAN, DEADMINES }),
            entry("uh", 2, "h", { ULDAMAN }),
            entry("dh", 3, "h", { DEADMINES }),
            entry("d1", 4, "d", { ULDAMAN, DEADMINES }),
            entry("d2", 5, "d", { ULDAMAN, DEADMINES }),
            entry("d3", 6, "d", { ULDAMAN, DEADMINES }),
        }

        local match = Composer.find(queue, catalog)

        assert.are.equal(ULDAMAN, match.activity)
        assert.are.same({ "multi", "uh", "d1", "d2", "d3" }, match.entries)
    end)

    it("settles a tie between dungeons on the lower activity id", function()
        local queue = {}
        for index, item in ipairs(standardFive("", 0)) do
            item.activities = { ULDAMAN, DEADMINES }
            queue[index] = item
        end

        assert.are.equal(DEADMINES, Composer.find(queue, catalog).activity)
    end)

    it("queues only five-player dungeons", function()
        for _, activity in ipairs({ UBRS, WARSONG, 999999 }) do
            local queue = standardFive("", 0)
            for _, item in ipairs(queue) do
                item.activities = { activity }
            end
            assert.is_nil(Composer.find(queue, catalog), tostring(activity))
        end
    end)

    it("keeps a player in only their longest-waiting entry", function()
        local queue = {
            entry("Amy", 0, "t", { ULDAMAN }),
            entry("pair", 1, { Amy = "d", Bo = "h" }),
            entry("t", 2, "t"),
            entry("d1", 3, "d"),
            entry("d2", 4, "d"),
        }

        assert.is_nil(Composer.find(queue, catalog))
        local twice = entry("twice", 0, { Amy = "t" })
        twice.members[2] = member("Amy", "d")
        queue = standardFive("", 1)
        queue[#queue + 1] = twice
        assert.are.equal("t", Composer.find(queue, catalog).entries[1])
    end)

    it("ignores premades too large for the group and entries it can't read", function()
        local big = entry("big", 0, { A = "t", B = "h", C = "d", D = "d", E = "d", F = "d" })
        local noRoles = entry("noRoles", 0, "t")
        noRoles.members[1].roles = {}
        local sameId = entry("t", 0, "t")
        local empty = entry("empty", 0, "t")
        empty.members = {}
        local queue = standardFive("", 1)
        for _, bad in ipairs({ big, noRoles, sameId, empty, { id = "x" }, "junk" }) do
            queue[#queue + 1] = bad
        end
        queue[#queue + 1] = entry("t2", 30, "t")
        queue[#queue + 1] = entry("h2", 31, "h")

        local match = Composer.find(queue, catalog)

        assert.are.same({ "h", "d1", "d2", "d3", "t2" }, match.entries)
    end)

    it("gives the same group whatever order the entries arrive in", function()
        local queue = standardFive("a", 0)
        for _, item in ipairs(standardFive("b", 0)) do
            queue[#queue + 1] = item
        end
        local expected = Composer.find(queue, catalog)

        local reversed = {}
        for index = #queue, 1, -1 do
            reversed[#reversed + 1] = queue[index]
        end

        assert.are.same(expected, Composer.find(reversed, catalog))
        assert.are.equal("at", expected.entries[1])
    end)

    it("stops after a bounded amount of work", function()
        local queue = {}
        for index = 1, 200 do
            queue[index] = entry("tank" .. index, index, "t")
        end
        for _, item in ipairs(standardFive("z", 500)) do
            queue[#queue + 1] = item
        end
        local budget = Composer.NODE_BUDGET

        Composer.NODE_BUDGET = 100
        local limited = Composer.find(queue, catalog)
        Composer.NODE_BUDGET = budget

        assert.is_nil(limited)
        assert.are.same({ "tank1", "zh", "zd1", "zd2", "zd3" }, Composer.find(queue, catalog).entries)
    end)

    it("gives up on a queue of 200 players who can't make a group within its budget", function()
        local queue = {}
        for index = 1, 200 do
            queue[index] = entry("dps" .. index, index, "d", { DEADMINES, ULDAMAN })
        end
        local started = os.clock()

        assert.is_nil(Composer.find(queue, catalog))
        assert.is_true(os.clock() - started < 1)
    end)
end)
