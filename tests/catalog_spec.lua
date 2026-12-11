local loader = require("support.addon_loader")
local secret = require("support.secret")
local FakeCatalog = require("support.fake_catalog")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Access, ActivitySource, Catalog = ns.Access, ns.ActivitySource, ns.Catalog

local function readerFor(env, secrets)
    return Access.new(secret.env(secrets or {}, env))
end

local function foreverCatalog()
    return Catalog.new(ActivitySource.read(readerFor({ C_LFGList = FakeCatalog.lfgList() })))
end

describe("ActivitySource", function()
    it("reads every category and activity the live client reported", function()
        local source = ActivitySource.read(readerFor({ C_LFGList = FakeCatalog.lfgList() }))

        assert.are.equal(5, #source.categories)
        assert.are.equal("Dungeons", source.categories[1].name)
        assert.are.equal(81, #source.activities)
    end)

    it("reads nothing when the Group Finder API is missing or hidden", function()
        assert.are.same({ categories = {}, activities = {} }, ActivitySource.read(readerFor({})))
        local hidden = secret.new()
        local lfgList = FakeCatalog.lfgList()
        lfgList.GetActivityInfoTable = function(id)
            if id == 811 then
                return { fullName = hidden, maxNumPlayers = 5 }
            end
            return FakeCatalog.fixture.activities[id]
        end
        local source = ActivitySource.read(readerFor({ C_LFGList = lfgList }, { [hidden] = true }))
        assert.are.equal(80, #source.activities)
    end)
end)

describe("Catalog", function()
    it("describes an activity from the client's data", function()
        local brd = foreverCatalog():get(811)

        assert.are.same({
            id = 811,
            name = "Blackrock Depths",
            shortName = "Blackrock Depths",
            kind = "dungeon",
            categoryID = 2,
            groupID = 285,
            size = 5,
            levelMin = 52,
            levelMax = 60,
            mapID = 230,
            difficultyID = 1,
            aliases = { "brd" },
        }, brd)
    end)

    it("sorts activities into kinds, Forever's new dungeons included", function()
        local catalog = foreverCatalog()
        local counts = {}
        for _, activity in ipairs(catalog:list()) do
            counts[activity.kind] = (counts[activity.kind] or 0) + 1
        end

        assert.are.same({ dungeon = 34, raid = 3, zone = 40, battleground = 3, custom = 1 }, counts)
        assert.are.equal("dungeon", catalog:get(1985).kind)
        assert.are.equal("The Drowned City", catalog:name(1985))
        assert.is_nil(catalog:get(853).size)
        assert.are.equal("Hall of Thanes", catalog:list("dungeon")[1].name)
    end)

    it("lists the client's categories in its order", function()
        local categories = foreverCatalog():categories()

        assert.are.same({ id = 2, name = "Dungeons", kind = "dungeon" }, categories[1])
        assert.are.equal(5, #categories)
        local unnamed = ns.Catalog.new({ categories = { { id = 7 } } }):categories()[1]
        assert.are.equal("Category 7", unnamed.name)
    end)

    it("names unknown activities without guessing", function()
        local catalog = foreverCatalog()

        assert.are.equal("Unknown activity 802", catalog:name(802))
        assert.is_nil(catalog:get(802))
        assert.is_false(catalog:matchable(802))
    end)

    it("allows matchmaking for five- and ten-player dungeons only", function()
        local catalog = foreverCatalog()

        assert.is_true(catalog:matchable(811))
        assert.is_true(catalog:matchable(837))
        assert.is_true(catalog:matchable(1978))
        assert.is_false(catalog:matchable(838))
        assert.is_false(catalog:matchable(1988))
        assert.is_false(catalog:matchable(922))
        assert.is_false(catalog:matchable(853))
        assert.is_false(catalog:matchable(1064))
    end)

    it("resolves the names players use, including ambiguous ones", function()
        local catalog = foreverCatalog()

        assert.are.same({ 811 }, catalog:byAlias("BRD"))
        assert.are.same({ 1603 }, catalog:byAlias("Strat UD"))
        assert.are.same({ 816, 1603 }, catalog:byAlias("strat"))
        assert.are.same({ 799, 813, 814, 815 }, catalog:byAlias("DM"))
        assert.are.same({ 813 }, catalog:byAlias("DM:E"))
        assert.are.same({ 805, 827, 828, 829 }, catalog:byAlias("sm"))
        assert.are.same({ 808 }, catalog:byAlias("Zul'Farrak"))
        assert.are.same({ 838 }, catalog:byAlias("Onyxia's Lair"))
        assert.are.same({ 838 }, catalog:byAlias("onyxias lair"))
        assert.are.same({ 808 }, catalog:byAlias("ZulFarrak"))
        assert.are.same({ 1985 }, catalog:byAlias("the drowned city"))
        assert.are.same({}, catalog:byAlias("stockade"))
    end)

    it("hands out copies", function()
        local catalog = foreverCatalog()
        catalog:get(811).name = "changed"
        catalog:byAlias("brd")[1] = 0

        assert.are.equal("Blackrock Depths", catalog:name(811))
        assert.are.same({ 811 }, catalog:byAlias("brd"))
    end)

    it("falls back to category names and treats unknown categories as other", function()
        local catalog = Catalog.new({
            categories = { { id = 900, name = "Raids (New)" }, { id = 901, name = "Pets" } },
            activities = {
                { id = 1, fullName = "Big Raid", shortName = "", categoryID = 900, maxNumPlayers = 20 },
                { id = 2, fullName = "Pet Thing", shortName = "Pets", categoryID = 901, maxNumPlayers = 0 },
            },
        })

        assert.are.equal("raid", catalog:get(1).kind)
        assert.are.equal("Big Raid", catalog:get(1).shortName)
        assert.are.equal("other", catalog:get(2).kind)
        assert.are.equal(0, Catalog.new({}):count())
        local localized = Catalog.new({
            categories = { { id = 2, name = "Mazmorras" } },
            activities = { { id = 811, fullName = "Profundidades de Roca Negra", categoryID = 2, maxNumPlayers = 5 } },
        })
        assert.is_true(localized:matchable(811))
    end)
end)
