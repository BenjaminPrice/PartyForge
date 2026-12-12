local loader = require("support.addon_loader")
local FakeCatalog = require("support.fake_catalog")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Model, Store = ns.BrowserModel, ns.DiscoveryStore

local START = 1000000
local catalog = ns.Catalog.new(ns.ActivitySource.read(ns.Access.new({ C_LFGList = FakeCatalog.lfgList() })))

local function newWorld()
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

-- A normalized listing; fields override the defaults (an OpenGroup group for Blackrock Depths).
local function listing(fields)
    local out = {
        key = "opengroup:Lead Er",
        source = "opengroup",
        owner = { name = "Lead Er", classFile = "WARRIOR", level = 58 },
        kind = "group",
        activities = { 811 },
        size = 3,
        roles = { tank = false, healer = true, damage = false },
        title = { status = "text", text = "BRD full run" },
        note = { status = "text", text = "no skips\nMS>OS" },
        where = { shard = 3 },
        freshness = { sentAt = START - 60, expiresAt = START + 300 },
        trust = { confirmed = true, hops = 0 },
        reachability = { contact = "whisper", structuredRequest = false },
    }
    for key, value in pairs(fields or {}) do
        out[key] = value
    end
    return out
end

local function rowsFor(world, state, level)
    state = state or Model.defaultState()
    return Model.rows(world.store:list(Model.storeFilter(state, level)), state)
end

local function keys(rows)
    local out = {}
    for index, row in ipairs(rows) do
        out[index] = row.key
    end
    return out
end

describe("BrowserModel rows", function()
    it("shows a listing's activity, headline, roles, size, source and age", function()
        local world = newWorld()
        world.store:put(listing())

        local row = rowsFor(world)[1]

        assert.are.same(
            {
                key = "opengroup:Lead Er",
                kind = "group",
                name = "Lead Er",
                classFile = "WARRIOR",
                level = 58,
                activity = "Blackrock Depths",
                activityGuessed = false,
                line = "BRD full run",
                roles = { "healer" },
                rolesText = "H",
                rolesUncertain = false,
                levelUncertain = false,
                size = "3/5",
                sizeValue = 3,
                badges = "OG",
                badgeList = { "OG" },
                section = "group",
                age = 60,
                ageText = "1m",
            },
            (function()
                row.listings = nil
                return row
            end)()
        )
    end)

    it("marks what chat text only suggests and what nobody stated", function()
        local world = newWorld()
        world.store:put(listing({
            key = "chat:Poster",
            source = "chat",
            owner = { name = "Poster" },
            activities = { 816, 1603 },
            size = 3,
            roles = { healer = true },
            guessed = { activities = true, roles = true, size = true },
            title = { status = "notProvided" },
            note = { status = "text", text = "LF2M strat need priest" },
            where = { channel = "LookingForGroup" },
        }))
        local quietListing =
            listing({ key = "opengroup:Quiet", owner = { name = "Quiet" }, activities = {}, roles = {} })
        quietListing.size = nil
        world.store:put(quietListing)

        local rows = rowsFor(world)
        local chat = rows[1].key == "chat:Poster" and rows[1] or rows[2]
        local quiet = rows[1].key == "opengroup:Quiet" and rows[1] or rows[2]

        assert.is_true(chat.activityGuessed)
        assert.are.equal("Stratholme (Main Gate), Stratholme (Service Gate)", chat.activity)
        assert.are.equal("H?", chat.rolesText)
        assert.is_true(chat.rolesUncertain)
        assert.are.equal("3/5?", chat.size)
        assert.are.equal("LF2M strat need priest", chat.line)
        assert.are.equal("Chat", chat.badges)
        assert.are.equal("?", quiet.rolesText)
        assert.is_true(quiet.rolesUncertain)
        assert.are.equal("?", quiet.size)
        assert.are.equal("Activity not stated", quiet.activity)
        assert.are.same({
            "Activity guessed from the post's wording.",
            "Roles guessed from class names in the post.",
            "Group size guessed from the post.",
        }, Model.rowHints(chat))
        assert.are.same({ "Roles not stated." }, Model.rowHints(quiet))
    end)

    it("shows one row for the same group heard from several sources, first-hand first", function()
        local world = newWorld()
        world.store:put(listing({
            key = "relay:Lead Er",
            source = "relay",
            title = { status = "unavailable" },
            note = { status = "unavailable" },
            where = { shard = 12 },
            freshness = { sentAt = START - 5, expiresAt = START + 300 },
            trust = { confirmed = false, hops = 1, via = "Re Porter" },
        }))
        world.store:put(listing({
            key = "native:7",
            source = "native",
            title = { status = "unavailable" },
            note = { status = "text", text = "native note" },
            where = { zone = "Searing Gorge" },
            freshness = { sentAt = START - 30, expiresAt = START + 300 },
        }))
        world.store:put(listing({ freshness = { sentAt = START - 90, expiresAt = START + 300 } }))
        world.store:put(listing({ key = "opengroup:Other", owner = { name = "Other" } }))

        local rows = rowsFor(world)

        assert.are.equal(2, #rows)
        local merged = rows[1].key == "native:7" and rows[1] or rows[2]
        assert.are.equal("native:7", merged.key)
        assert.are.equal("GF+OG+Shard 12", merged.badges)
        assert.are.equal(5, merged.age)
        assert.are.equal(3, #merged.listings)
        assert.are.equal("opengroup:Lead Er", merged.listings[2].key)
        assert.are.same({}, Model.rowHints(merged))
        local shardOnly = Model.rows({ world.store:get("relay:Lead Er") }, Model.defaultState())[1]
        assert.are.same({ "Reported by another player, not seen by you." }, Model.rowHints(shardOnly))
    end)

    it("filters by origin and by text in name, activity, title and note", function()
        local world = newWorld()
        world.store:put(listing())
        world.store:put(listing({
            key = "chat:Far",
            source = "chat",
            owner = { name = "Far" },
            activities = { 797 },
            title = { status = "notProvided" },
            note = { status = "text", text = "need tank" },
            trust = { confirmed = false, hops = 1, via = "Re Porter" },
        }))
        world.store:put(listing({
            key = "chat:Near",
            source = "chat",
            owner = { name = "Near" },
            activities = { 812 },
            title = { status = "notProvided" },
            note = { status = "text", text = "need heals" },
        }))

        local state = Model.defaultState()
        state.origins.shard = false
        assert.are.same({ "chat:Near", "opengroup:Lead Er" }, keys(rowsFor(world, state)))
        state = Model.defaultState()
        state.text = "  SCHOLO "
        assert.are.same({ "chat:Far" }, keys(rowsFor(world, state)))
        state.text = "lead"
        assert.are.same({ "opengroup:Lead Er" }, keys(rowsFor(world, state)))
        state.text = "full run"
        assert.are.same({ "opengroup:Lead Er" }, keys(rowsFor(world, state)))
        state.text = "heals"
        assert.are.same({ "chat:Near" }, keys(rowsFor(world, state)))
    end)

    it("passes activity, role and level filters to the store", function()
        local state = Model.defaultState()
        assert.are.same({}, Model.storeFilter(state, 58))

        state.activities, state.role, state.fitsLevel = { 811 }, "healer", true
        assert.are.same({ activities = { 811 }, role = "healer", level = 58 }, Model.storeFilter(state, 58))

        local world = newWorld()
        world.store:put(listing({ roles = { healer = true } }))
        local byRole = Model.defaultState()
        byRole.role = "tank"
        assert.is_true(rowsFor(world, byRole)[1].rolesUncertain)
        assert.are.equal("H", rowsFor(world, byRole)[1].rolesText)
        world.store:put(listing({ activities = {} }))
        local byLevel = Model.defaultState()
        byLevel.fitsLevel = true
        assert.is_true(rowsFor(world, byLevel, 58)[1].levelUncertain)
        assert.are.same({ "Level range unknown." }, Model.rowHints(rowsFor(world, byLevel, 58)[1]))
        assert.is_false(rowsFor(world, Model.defaultState(), 58)[1].levelUncertain)
    end)

    it("sorts newest first, by name, by activity or largest group first", function()
        local world = newWorld()
        world.store:put(listing({
            key = "opengroup:Bee",
            owner = { name = "bee" },
            activities = { 812 },
            size = 4,
            freshness = { sentAt = START - 10, expiresAt = START + 300 },
        }))
        world.store:put(listing({
            key = "opengroup:Ant",
            owner = { name = "Ant" },
            activities = { 811 },
            size = 2,
            freshness = { sentAt = START - 20, expiresAt = START + 300 },
        }))
        world.store:put(listing({
            key = "opengroup:Cat",
            owner = { name = "Cat" },
            kind = "player",
            activities = { 797 },
            size = 1,
            freshness = { sentAt = START - 30, expiresAt = START + 300 },
        }))
        local state = Model.defaultState()

        assert.are.same({ "opengroup:Bee", "opengroup:Ant", "opengroup:Cat" }, keys(rowsFor(world, state)))
        assert.are.equal("", rowsFor(world, state)[3].size)
        assert.are.equal("Newest first", Model.sortLabel(state))
        Model.setSort(state, "name")
        assert.are.same({ "opengroup:Ant", "opengroup:Bee", "opengroup:Cat" }, keys(rowsFor(world, state)))
        assert.are.equal("Name", Model.sortLabel(state))
        Model.setSort(state, "activity")
        assert.are.same({ "opengroup:Ant", "opengroup:Bee", "opengroup:Cat" }, keys(rowsFor(world, state)))
        Model.setSort(state, "size")
        assert.are.same({ column = "size", descending = true }, state.sort)
        assert.are.same({ "opengroup:Bee", "opengroup:Ant", "opengroup:Cat" }, keys(rowsFor(world, state)))
        Model.setSort(state, "bogus")
        assert.are.same({ column = "age", descending = false }, state.sort)
    end)

    it("counts members per role when the source lists them", function()
        local world = newWorld()
        world.store:put(listing({
            key = "native:7",
            source = "native",
            members = {
                { classFile = "WARRIOR", level = 58, assignedRole = "TANK" },
                { classFile = "PRIEST", level = 57, assignedRole = "HEALER" },
                { classFile = "MAGE", level = 56, assignedRole = "DAMAGER" },
            },
        }))
        world.store:put(listing({
            owner = { name = "Og Lead" },
            key = "opengroup:Og Lead",
            members = { { classFile = "MAGE", roles = { damage = true } } },
        }))
        world.store:put(listing({
            owner = { name = "Vague" },
            key = "opengroup:Vague",
            members = { { classFile = "DRUID", roles = { tank = true, healer = true } } },
        }))

        local byKey = {}
        for _, row in ipairs(rowsFor(world)) do
            byKey[row.key] = row
        end

        assert.are.same({ tank = 1, healer = 1, damage = 1 }, byKey["native:7"].roleCounts)
        assert.are.same({ tank = 0, healer = 0, damage = 1 }, byKey["opengroup:Og Lead"].roleCounts)
        assert.is_nil(byKey["opengroup:Vague"].roleCounts)
        assert.are.same(
            {
                { classFile = "WARRIOR", level = 58, role = "tank" },
                { classFile = "PRIEST", level = 57, role = "healer" },
                { classFile = "MAGE", level = 56, role = "damage" },
            },
            Model.details(byKey["native:7"], {
                player = {},
                isMe = function()
                    return false
                end,
                className = function() end,
            }).members
        )
    end)

    it("puts groups and players under their own headers, which collapse", function()
        local world = newWorld()
        world.store:put(listing())
        world.store:put(listing({ key = "opengroup:Sum", owner = { name = "Sum" }, kind = "summon" }))
        world.store:put(listing({ key = "chat:Solo", source = "chat", owner = { name = "Solo" }, kind = "player" }))
        local state = Model.defaultState()
        local rows = rowsFor(world, state)
        assert.are.equal("chat:Solo", rows[1].key)

        local function shape(entries)
            local out = {}
            for index, entry in ipairs(entries) do
                out[index] = entry.header and (entry.label .. (entry.collapsed and " +" or " -")) or entry.key
            end
            return out
        end

        assert.are.same({
            "Groups - 2 -",
            "opengroup:Lead Er",
            "opengroup:Sum",
            "Players - 1 -",
            "chat:Solo",
        }, shape(Model.entries(rows, state)))
        Model.toggleSection(state, "group")
        assert.are.same({ "Groups - 2 +", "Players - 1 -", "chat:Solo" }, shape(Model.entries(rows, state)))
        assert.are.same({ "Players - 1 -", "chat:Solo" }, shape(Model.entries({ rows[1] }, state)))
        assert.is_false(Model.isFiltered(state))
    end)

    it("formats ages in seconds, minutes and hours", function()
        assert.are.equal("0s", Model.ageText(-3))
        assert.are.equal("59s", Model.ageText(59))
        assert.are.equal("1m", Model.ageText(60))
        assert.are.equal("59m", Model.ageText(3599))
        assert.are.equal("1h", Model.ageText(3600))
    end)
end)

describe("BrowserModel state", function()
    it("restores saved filters and ignores anything malformed", function()
        assert.are.same(Model.defaultState(), Model.restoreState(nil))
        assert.are.same(
            Model.defaultState(),
            Model.restoreState({ kind = "raid", role = "boss", sort = { column = "x" }, collapsed = "no" })
        )

        local state = Model.restoreState({
            activities = { 811, "x", 812 },
            role = "healer",
            fitsLevel = true,
            origins = { chat = false },
            text = "brd",
            sort = { column = "size", descending = false },
            collapsed = { player = true, group = "yes" },
        })

        assert.are.same({
            activities = { 811, 812 },
            role = "healer",
            fitsLevel = true,
            origins = { native = true, opengroup = true, chat = false, shard = true },
            text = "brd",
            sort = { column = "size", descending = true },
            collapsed = { group = false, player = true },
        }, state)
        assert.is_nil(Model.restoreState({ activities = {} }).activities)
        assert.is_false(Model.restoreState({ fitsLevel = false }).fitsLevel)
    end)

    it("knows when any filter is set", function()
        assert.is_false(Model.isFiltered(Model.defaultState()))
        for _, change in ipairs({
            function(s)
                s.activities = { 811 }
            end,
            function(s)
                s.role = "tank"
            end,
            function(s)
                s.fitsLevel = true
            end,
            function(s)
                s.origins.chat = false
            end,
            function(s)
                s.text = "x"
            end,
        }) do
            local state = Model.defaultState()
            change(state)
            assert.is_true(Model.isFiltered(state))
        end
    end)

    it("toggles activities and builds the activity menu from the catalog", function()
        local state = Model.defaultState()
        Model.toggleActivity(state, 811)
        Model.toggleActivity(state, 812)
        assert.is_true(Model.hasActivity(state, 811))
        assert.are.equal("2 activities", Model.activityLabel(state, catalog))
        Model.toggleActivity(state, 812)
        assert.are.equal("Blackrock Depths", Model.activityLabel(state, catalog))
        Model.toggleActivity(state, 811)
        assert.is_nil(state.activities)
        assert.is_false(Model.hasActivity(state, 811))
        assert.are.equal("Any activity", Model.activityLabel(state, catalog))

        local menu = Model.activityMenu(catalog)
        assert.are.same(
            { "Dungeons", "Raids", "Quests & Zones", "Battlegrounds", "Custom" },
            (function()
                local names = {}
                for index, category in ipairs(menu) do
                    names[index] = category.name
                end
                return names
            end)()
        )
        assert.are.equal(34, #menu[1].activities)
    end)

    it("suggests the dungeons and raids that suit the player's level", function()
        local function suited(level)
            local set = {}
            for _, id in ipairs(Model.suitableActivities(catalog, level)) do
                set[id] = true
            end
            return set
        end
        assert.is_true(suited(58)[811])
        assert.is_nil(suited(58)[838])
        assert.is_true(suited(60)[838])
        assert.is_nil(suited(58)[796])
        assert.is_nil(suited(20)[855])
        assert.are.same({}, Model.suitableActivities(catalog, nil))
    end)
end)

describe("BrowserModel details", function()
    local ctx = {
        player = { name = "Me", level = 57, className = "Priest" },
        isMe = function(name)
            return name == "Me"
        end,
        className = function(classFile)
            return ({ WARRIOR = "Warrior" })[classFile]
        end,
    }

    local function detailsFor(world)
        return Model.details(rowsFor(world)[1], ctx)
    end

    it("shows everything about a group and a whisper to ask for an invite", function()
        local world = newWorld()
        world.store:put(listing())
        world.store:put(listing({
            key = "native:7",
            source = "native",
            title = { status = "unavailable" },
            note = { status = "text", text = "native note" },
            where = { zone = "Searing Gorge" },
            freshness = { sentAt = START - 30, expiresAt = START + 300 },
        }))

        assert.are.same({
            heading = "Lead Er · level 58 · Warrior",
            activities = "Blackrock Depths (52-60)",
            activityGuessed = false,
            title = nil,
            notes = { "native note", "no skips\nMS>OS" },
            members = {},
            zone = "Searing Gorge",
            seen = { "Group Finder search, 30s ago, in Searing Gorge", "OpenGroup, 1m ago" },
            whisper = {
                enabled = true,
                target = "Lead Er",
                text = "Hi! I'd like to join your Blackrock Depths group. Level 57 Priest.",
            },
            invite = { enabled = false, reason = "Groups invite you: whisper the leader.", target = "Lead Er" },
        }, detailsFor(world))
    end)

    it("offers an invite to a player and says where each report came from", function()
        local world = newWorld()
        world.store:put(listing({
            key = "chat:Solo",
            source = "chat",
            kind = "player",
            owner = { name = "Solo" },
            activities = {},
            levelMin = 50,
            levelMax = 60,
            title = { status = "notProvided" },
            note = { status = "text", text = "LFG anything" },
            where = { shard = 12, channel = "LookingForGroup" },
            trust = { confirmed = false, hops = 1, via = "Re Porter" },
        }))

        local details = detailsFor(world)

        assert.are.equal("Solo", details.heading)
        assert.are.equal("Activity not stated", details.activities)
        assert.are.equal("Levels 50-60", details.levelRange)
        assert.are.same({ "Reported from shard 12 by Re Porter, 1m ago" }, details.seen)
        assert.are.equal("Hi! Would you like to join my group?", details.whisper.text)
        assert.are.same({ enabled = true, target = "Solo" }, details.invite)
    end)

    it("shows no message when there is none and never contacts the player themselves", function()
        local world = newWorld()
        world.store:put(listing({
            owner = { name = "Me" },
            kind = "player",
            title = { status = "notProvided" },
            note = { status = "empty" },
            trust = { confirmed = false, hops = 2, via = "Mid Dle" },
        }))

        local details = detailsFor(world)

        assert.are.same({}, details.notes)
        assert.are.same({ "OpenGroup, 1m ago, passed on by Mid Dle, not yet confirmed" }, details.seen)
        assert.are.equal("Hi! Would you like to join my group for Blackrock Depths?", details.whisper.text)
        assert.is_false(details.whisper.enabled)
        assert.are.equal("This is you.", details.whisper.reason)
        assert.are.equal("This is you.", details.invite.reason)

        for _, status in ipairs({ "notProvided", "unavailable" }) do
            world.store:put(listing({ note = { status = status }, owner = { name = "X" } }))
            assert.are.same({}, detailsFor(world).notes)
        end

        local same = newWorld()
        same.store:put(
            listing({ key = "native:3", source = "native", owner = { name = "Me" }, note = { status = "empty" } })
        )
        same.store:put(listing({
            key = "chat:Me",
            source = "chat",
            owner = { name = "Me" },
            note = { status = "text", text = "same" },
        }))
        same.store:put(listing({
            key = "relay:Me",
            source = "relay",
            owner = { name = "Me" },
            note = { status = "text", text = "same" },
        }))
        assert.are.same({ "same" }, detailsFor(same).notes)
    end)

    it("waits for a name before offering contact", function()
        local world = newWorld()
        world.store:put(listing({ key = "native:9", source = "native", owner = { level = 30 } }))

        local details = detailsFor(world)

        assert.are.equal("Name not loaded yet · level 30", details.heading)
        assert.is_false(details.whisper.enabled)
        assert.are.equal("The name has not loaded yet.", details.whisper.reason)
        assert.are.equal("Hi! I'd like to join your Blackrock Depths group. Level 57 Priest.", details.whisper.text)
    end)
end)

describe("BrowserModel status", function()
    it("explains an empty list", function()
        assert.is_nil(Model.emptyText(3, 1, {}, 0))
        assert.are.equal("1 listing hidden by your filters.", Model.emptyText(1, 0, {}, 0))
        assert.are.equal("4 listings hidden by your filters.", Model.emptyText(4, 0, {}, 0))
        assert.are.equal(
            "No listings yet.\nSearch the Group Finder below to list its groups.\nNo OpenGroup users heard yet.\n"
                .. "Group posts in LookingForGroup and Trade chat appear here as they are posted.",
            Model.emptyText(0, 0, { native = {} }, 0)
        )
        assert.are.equal(
            "No listings yet.\nGroup posts in LookingForGroup and Trade chat appear here as they are posted.",
            Model.emptyText(0, 0, { native = { searchedAt = START } }, 2)
        )
    end)

    it("summarises every source", function()
        assert.are.equal("Starting...", Model.statusText(nil, 0, START))
        local sources = {
            native = { searchedAt = START - 120, count = 34 },
            opengroup = { count = 2 },
            chat = { count = 12 },
            relay = { finder = 5, chat = 1 },
        }
        assert.are.equal(
            "Group Finder 34 (2m ago) · OpenGroup 3 users, 2 listed · Chat 12 · Other shards 5",
            Model.statusText(sources, 3, START)
        )
        sources.native = { paused = true }
        assert.is_truthy(Model.statusText(sources, 3, START):find("^Group Finder paused %(protected data%) · "))
        sources.native = {}
        assert.is_truthy(Model.statusText(sources, 0, START):find("^Group Finder not searched · "))
    end)
end)
