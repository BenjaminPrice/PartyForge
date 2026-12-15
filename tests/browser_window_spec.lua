local GameWorld = require("support.game_world")
local FakeCatalog = require("support.fake_catalog")
local FakeUI = require("support.fake_ui")

local function newClient(options)
    local world = GameWorld.new()
    local fields = {
        first = "Ji",
        surname = "Unit",
        level = 57,
        lfgList = FakeCatalog.lfgList(),
        ui = true,
    }
    for key, value in pairs(options or {}) do
        fields[key] = value
    end
    local client = world.client(fields)
    client.world = world
    return client
end

local function login(options)
    local client = newClient(options)
    client.world.loginAll()
    return client
end

local function slash(client, input)
    client.globals.SlashCmdList.PARTYFORGE(input or "")
end

local function say(client, text, author, channel)
    channel = channel or "LookingForGroup 47"
    client.fire("CHAT_MSG_CHANNEL", text, author, "", "2. " .. channel, "", "", 0, 2, channel, 0, 1, "")
end

local function window(client)
    return client.ui.named("PartyForgeBrowserFrame")
end

-- The list's frames in order: section headers (with .entry) and cards (with .row).
local function entries(client)
    local out = {}
    for _, box in ipairs(client.ui.all("WowScrollBoxList")) do
        box:ForEachFrame(function(frame)
            out[#out + 1] = frame
        end)
    end
    return out
end

local function cards(client)
    local out = {}
    for _, frame in ipairs(entries(client)) do
        if frame.row then
            out[#out + 1] = frame
        end
    end
    return out
end

local function headers(client)
    local out = {}
    for _, frame in ipairs(entries(client)) do
        if frame.entry then
            out[#out + 1] = frame.label.text
        end
    end
    return out
end

local function cardTexts(card)
    return {
        name = card.name.text,
        activity = card.activity.text,
        footer = card.footer.text,
        roles = card.roles.text,
        size = card.size.text,
        badges = card.badges.text,
    }
end

local function names(client)
    local out = {}
    for index, card in ipairs(cards(client)) do
        out[index] = card.row.name
    end
    return out
end

local function button(client, text)
    return client.ui.find("UIPanelButtonTemplate", text)
end

local function dropdowns(client)
    local list = client.ui.all("WowStyle1DropdownTemplate")
    return { activity = list[1], role = list[2], sources = list[3], category = list[4], sort = list[5] }
end

-- Whether a texture on parent is filled with color.
local function hasColor(client, parent, color)
    for _, widget in ipairs(client.ui.created) do
        if widget.parent == parent and widget.kind == "Texture" and widget.color then
            local same = true
            for index = 1, 4 do
                same = same and widget.color[index] == color[index]
            end
            if same then
                return true
            end
        end
    end
    return false
end

local function fontTexts(client)
    local texts = {}
    for _, widget in ipairs(client.ui.created) do
        if widget.kind == "FontString" and widget.text then
            texts[#texts + 1] = widget.text
        end
    end
    return table.concat(texts, "\n")
end

describe("Browser window", function()
    it("opens only after login, from /pf, and closes again", function()
        local client = newClient()
        slash(client)
        assert.is_nil(window(client))
        assert.is_false(client.api().UI.isShown())

        client.world.loginAll()
        slash(client)

        local frame = window(client)
        assert.is_true(frame:IsShown())
        assert.is_true(client.api().UI.isShown())
        assert.are.equal("PartyForge", frame.title)
        assert.is_true(frame.portraitHidden)
        assert.are.same({ "PartyForgeBrowserFrame" }, client.globals.UISpecialFrames)
        for _, check in ipairs(client.ui.all("UICheckButtonTemplate")) do
            assert.is_not_nil(check.role)
        end
        assert.are.same(
            { { "TOPLEFT", frame, "TOPLEFT", 12, -60 } },
            client.ui.all("WowStyle1DropdownTemplate")[5].points
        )
        client.api().UI.toggle()
        assert.is_false(frame:IsShown())
        slash(client, "  ")
        assert.is_true(frame:IsShown())
    end)

    it("explains an empty list and every source's state", function()
        local client = login()
        slash(client)

        local joined = fontTexts(client)
        assert.is_truthy(joined:find("No listings yet.", 1, true))
        assert.is_truthy(joined:find("No OpenGroup users heard yet.", 1, true))
        assert.is_truthy(joined:find("Group Finder not searched", 1, true))
        assert.are.same({}, entries(client))
    end)

    it("shows chat posts as cards under a Groups header and whispers the poster", function()
        local client = login()
        slash(client)

        say(client, "LFM BRD need heals", "Lead Er")
        client.world.advance(1)

        assert.are.same({ "Groups - 1" }, headers(client))
        local card = cards(client)[1]
        assert.are.same({
            name = "Lead Er",
            activity = "Blackrock Depths",
            footer = "|cffc8c8c8LFM BRD need heals|r",
            roles = "|cff9d9d9dNeeds |r|A:groupfinder-icon-role-large-heal:18:18|a",
            size = "?/5",
            badges = "|cffffb84dChat|r|cff9d9d9d  ·  |r1s",
        }, cardTexts(card))
        assert.is_false(card.invite:IsShown())
        assert.is_true(card.whisper:IsEnabled())

        card.whisper:Click()
        assert.are.same(
            { { name = "Lead Er", text = "Hi! I'd like to join your Blackrock Depths group. Level 57 Priest." } },
            client.ui.whispers
        )
        card.whisper:fire("OnEnter")
        assert.are.equal("Opens a whisper you can edit; nothing is sent until you press Enter.", client.ui.tooltip[1])
    end)

    it("shows a card's details beside the window while it is hovered", function()
        local client = login()
        slash(client)
        say(client, "LFM strat need priest", "Lead Er")
        client.world.advance(1)

        local card = cards(client)[1]
        card:fire("OnEnter")

        local tooltip = client.ui.tooltip
        assert.are.equal(card, tooltip.owner)
        assert.are.same({ "TOPLEFT", window(client), "TOPRIGHT", 4, 0 }, tooltip.point)
        assert.are.equal("Lead Er", tooltip[1])
        local joined = table.concat(tooltip, "\n")
        assert.is_truthy(joined:find('"LFM strat need priest"', 1, true))
        assert.is_truthy(joined:find("LookingForGroup chat, 1s ago", 1, true))
        assert.is_truthy(joined:find("Roles guessed from class names in the post.", 1, true))
        assert.is_truthy(joined:find("(guessed from the post)", 1, true))
        card:fire("OnLeave")
        assert.are.same({}, client.ui.tooltip)
    end)

    it("never whispers or invites the player themselves", function()
        local client = login()
        slash(client)
        client.ns.Boot.discovery():put({
            key = "native:1",
            source = "native",
            owner = { name = "Ji Unit" },
            kind = "player",
            activities = { 811 },
            roles = {},
            title = { status = "unavailable" },
            note = { status = "empty" },
            where = { zone = "Orgrimmar" },
            freshness = { sentAt = 1000, expiresAt = 1300 },
            trust = { confirmed = true, hops = 0 },
            reachability = { contact = "whisper", structuredRequest = false },
        })
        client.world.advance(1)

        local card = cards(client)[1]
        assert.are.equal("|cff9d9d9dLeader zone: Orgrimmar|r", card.footer.text)
        card.whisper:Click()
        card.invite:Click()

        assert.is_false(card.whisper:IsEnabled())
        assert.is_false(card.invite:IsEnabled())
        assert.are.same({}, client.ui.whispers)
        assert.are.same({}, client.ui.invites)
        card.whisper:fire("OnEnter")
        assert.are.equal("This is you.", client.ui.tooltip[1])
    end)

    it("shows the roles a solo Group Finder player queued for, not member counts", function()
        local client = login()
        slash(client)
        client.ns.Boot.discovery():put({
            key = "native:5",
            source = "native",
            owner = { name = "Manek Mabak", classFile = "PRIEST", level = 19 },
            kind = "player",
            activities = { 811 },
            size = 1,
            roles = { tank = false, healer = true, damage = true },
            members = { { classFile = "PRIEST", level = 19 } },
            title = { status = "unavailable" },
            note = { status = "empty" },
            where = { zone = "Undercity" },
            freshness = { sentAt = 1000, expiresAt = 1300 },
            trust = { confirmed = true, hops = 0 },
            reachability = { contact = "whisper", structuredRequest = false },
        })
        client.world.advance(1)

        local card = cards(client)[1]
        assert.are.equal(
            "|cff9d9d9dPlays |r|A:groupfinder-icon-role-large-heal:18:18|a |A:groupfinder-icon-role-large-dps:18:18|a",
            card.roles.text
        )
        card:fire("OnEnter")
        local joined = table.concat(client.ui.tooltip, "\n")
        assert.is_truthy(
            joined:find(
                "|cffffd100Queued as:|r |A:groupfinder-icon-role-large-heal:14:14|a Healer, "
                    .. "|A:groupfinder-icon-role-large-dps:14:14|a Damage",
                1,
                true
            )
        )
        assert.is_nil(joined:find("Members:", 1, true))
        assert.are.equal("Priest | 19", client.ui.tooltip[2])
    end)

    it("invites a player looking for a group, only when clicked", function()
        local client = login()
        slash(client)
        say(client, "LFG BRD, 58 priest healer", "Solo Healer")
        client.world.advance(1)

        assert.are.same({ "Players - 1" }, headers(client))
        local card = cards(client)[1]
        assert.is_true(card.invite:IsShown())
        assert.are.same({}, client.ui.invites)
        card.invite:Click()

        assert.are.same({ "Solo Healer" }, client.ui.invites)
        assert.are.same({}, client.ui.whispers)
        card.invite:fire("OnEnter")
        assert.are.equal("Invites this player to your group.", client.ui.tooltip[1])
    end)

    it("collapses a section and remembers it", function()
        local client = login()
        slash(client)
        say(client, "LFM BRD need heals", "Lead Er")
        say(client, "LFG scholo tank", "Solo Tank")
        client.world.advance(1)
        assert.are.same({ "Groups - 1", "Players - 1" }, headers(client))

        entries(client)[1]:Click()

        assert.are.same({ "Groups - 1", "Players - 1" }, headers(client))
        assert.are.same({ "Solo Tank" }, names(client))
        assert.are.equal("+", entries(client)[1].sign.text)
        assert.is_true(client.db().browser.filters.collapsed.group)
        assert.is_false(button(client, "Reset"):IsEnabled())

        client.ui.find("SearchBoxTemplate"):SetText("tank")
        button(client, "Reset"):Click()
        assert.are.same({ "Solo Tank" }, names(client))
        assert.is_true(client.db().browser.filters.collapsed.group)
    end)

    it("filters by role, activity, source and text, and resets them", function()
        local client = login()
        slash(client)
        say(client, "LFM BRD need heals", "Lead Er")
        say(client, "LFG scholo tank", "Solo Tank")
        say(client, "LFM strat ud need tank", "Strat Lead")
        client.world.advance(1)
        assert.are.equal(3, #cards(client))
        local menus = dropdowns(client)

        FakeUI.choose(FakeUI.entry(FakeUI.menu(menus.role), "Tank"))
        assert.are.equal(2, #cards(client))
        assert.are.equal("Tank", menus.role.text)
        assert.is_true(FakeUI.selected(FakeUI.entry(FakeUI.menu(menus.role), "Tank")))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(menus.role), "Any role"))

        local brd = FakeUI.entry(FakeUI.menu(menus.activity), "Dungeons", "Blackrock Depths")
        assert.are.equal("Blackrock Depths  |cff9d9d9d52-60|r", brd.text)
        FakeUI.choose(brd)
        assert.are.same({ "Lead Er" }, names(client))
        assert.are.equal("Blackrock Depths", menus.activity.text)
        FakeUI.choose(FakeUI.entry(FakeUI.menu(menus.activity), "Any activity"))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(menus.activity), "Suitable for my level"))
        assert.are.same({ "Lead Er" }, names(client))
        assert.is_false(FakeUI.selected(FakeUI.entry(FakeUI.menu(menus.activity), "Dungeons", "Scholomance")))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(menus.activity), "Any activity"))
        assert.is_nil(client.db().browser.filters.activities)

        FakeUI.choose(FakeUI.entry(FakeUI.menu(menus.sources), "Chat"))
        assert.are.equal(0, #cards(client))
        assert.are.equal("Sources: 3", menus.sources.text)
        assert.is_truthy(fontTexts(client):find("3 listings hidden by your filters.", 1, true))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(menus.sources), "Chat"))

        client.ui.find("SearchBoxTemplate"):SetText("strat")
        assert.are.same({ "Strat Lead" }, names(client))
        assert.is_true(button(client, "Reset"):IsEnabled())

        button(client, "Reset"):Click()
        assert.are.equal(3, #cards(client))
        assert.are.equal("", client.ui.find("SearchBoxTemplate").text)
        assert.is_false(button(client, "Reset"):IsEnabled())
    end)

    it("sorts from the sort menu", function()
        local client = login()
        slash(client)
        say(client, "LFM BRD need heals", "Bee Lead")
        client.world.advance(2)
        say(client, "LFM scholo need heals", "Ant Lead")
        client.world.advance(2)
        local sort = dropdowns(client).sort
        assert.are.same({ "Ant Lead", "Bee Lead" }, names(client))
        assert.are.equal("Sort: Newest first", sort.text)

        FakeUI.choose(FakeUI.entry(FakeUI.menu(sort), "Name"))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(sort), "Activity"))

        assert.are.equal("Sort: Activity", sort.text)
        assert.are.same({ "Bee Lead", "Ant Lead" }, names(client))
        assert.are.equal("activity", client.db().browser.filters.sort.column)
    end)

    it("restores saved filters and placement, and /pf reset centres the window", function()
        local client = login({
            savedVariables = {
                schema = 1,
                browser = {
                    filters = { text = "tank" },
                    placement = { x = 120, y = -40, width = 900, height = 650 },
                },
            },
        })
        say(client, "LFG scholo tank", "Solo Tank")
        say(client, "LFG scholo heals", "Solo Heals")
        slash(client)

        local frame = window(client)
        assert.are.same({ { "CENTER", client.globals.UIParent, "CENTER", 120, -40 } }, frame.points)
        assert.are.equal(900, frame.width)
        assert.are.equal("tank", client.ui.find("SearchBoxTemplate").text)
        assert.are.same({ "Solo Tank" }, names(client))

        frame.centerX, frame.centerY = 700, 300
        frame.scripts.OnDragStop(frame)
        assert.are.same({ x = 200, y = -100, width = 900, height = 650 }, client.db().browser.placement)

        slash(client, "reset")
        assert.is_nil(client.db().browser.placement)
        assert.are.same({ { "CENTER", client.globals.UIParent, "CENTER", 0, 0 } }, frame.points)
        assert.are.equal(860, frame.width)
    end)

    it("ignores a saved placement that is off the screen or too small", function()
        local client = login({
            savedVariables = { schema = 1, browser = { placement = { x = 1 / 0, y = 0, width = 100, height = 600 } } },
        })
        slash(client)

        local frame = window(client)
        assert.are.same({ { "CENTER", client.globals.UIParent, "CENTER", 0, 0 } }, frame.points)
        assert.are.equal(860, frame.width)
        assert.are.equal(600, frame.height)
    end)

    it("gives the search box the width the rest of the top row leaves", function()
        local client = login()
        slash(client)
        local search = client.ui.find("SearchBoxTemplate")
        assert.are.equal(860 - 24 - 6 - (160 + 100 + 120 + 64 + 110 + 76) - 36 - 12, search.width)

        window(client):SetSize(820, 600)
        assert.are.equal(120, search.width)
    end)

    it("searches the Group Finder only from a click and never in combat", function()
        local client = login()
        slash(client)
        local search = button(client, "Search")
        local category = dropdowns(client).category

        assert.are.equal("Dungeons", category.text)
        search:Click()
        FakeUI.choose(FakeUI.entry(FakeUI.menu(category), "Raids"))
        search:Click()
        assert.are.same({ { 2, 0, 0 }, { 114, 0, 0 } }, client.ui.searches)
        assert.are.equal(114, client.db().browser.searchCategory)

        client.options.inCombat = true
        client.world.advance(1)
        assert.is_false(search:IsEnabled())
        search:Click()
        assert.are.equal(2, #client.ui.searches)
        search:fire("OnEnter")
        assert.are.equal("You can search again after combat.", client.ui.tooltip[1])

        client.options.inCombat, client.options.inInstance = false, true
        search:fire("OnEnter")
        assert.are.equal("Searching is off inside instances.", client.ui.tooltip[1])
    end)
end)

describe("Browser window skins", function()
    it("hands its frames to ElvUI when it is loaded", function()
        local calls = {}
        local skins = {}
        for _, handler in ipairs({
            "HandlePortraitFrame",
            "HandleButton",
            "HandleDropDownBox",
            "HandleEditBox",
            "HandleTab",
        }) do
            skins[handler] = function(_, frame)
                calls[handler] = (calls[handler] or 0) + 1
                assert.is_table(frame)
            end
        end
        local engine = {
            Initialized = true,
            GetModule = function()
                return skins
            end,
        }
        local client = login({ globals = { ElvUI = { engine } } })

        slash(client)
        say(client, "LFM BRD need heals", "Lead Er")
        client.world.advance(1)

        assert.are.equal(1, calls.HandlePortraitFrame)
        assert.are.equal(3, calls.HandleEditBox)
        assert.are.equal(6, calls.HandleDropDownBox)
        assert.are.equal(17, calls.HandleButton)
        assert.are.equal(2, calls.HandleTab)
        assert.are.same({ look = "auto", suite = "ElvUI" }, client.api().UI.skin())
    end)

    it("draws the PartyForge look over the game's template art", function()
        local client = login({ savedVariables = { schema = 1, settings = { look = "partyforge" } } })
        slash(client)
        say(client, "LFM BRD need heals", "Lead Er")
        client.world.advance(1)
        local Look = client.ns.ForgeLook

        local frame = window(client)
        assert.is_false(frame.NineSlice:IsShown())
        assert.is_false(frame.Bg:IsShown())
        assert.is_false(frame.Inset.NineSlice:IsShown())
        local search = button(client, "Search")
        assert.is_false(search.Left:IsShown())
        assert.is_true(hasColor(client, search, Look.ACCENT))
        assert.is_false(client.ui.find("SearchBoxTemplate").Middle:IsShown())
        assert.is_false(dropdowns(client).role.Background:IsShown())
        local reset = button(client, "Reset")
        reset:fire("OnEnter")
        assert.is_false(hasColor(client, reset, Look.CONTROL_EDGE))
        reset:fire("OnLeave")
        assert.is_true(hasColor(client, reset, Look.CONTROL_EDGE))

        local card = cards(client)[1]
        card:fire("OnEnter")
        assert.are.same(Look.PALETTE.cardHover, card.edges[1].color)
        card:fire("OnLeave")
        assert.are.same(Look.PALETTE.cardBorder, card.edges[1].color)
        local browse, listing = client.globals.PartyForgeBrowserFrameTab1, client.globals.PartyForgeBrowserFrameTab2
        assert.are.equal(0, browse.Left.alpha)
        assert.are.equal(0, listing.MiddleActive.alpha)
        assert.are.equal(browse.selectedTextY, browse.deselectedTextY)
        assert.is_false(browse.forgePlate.top:IsShown())
        assert.are.same(Look.WINDOW, browse.forgePlate.base.color)
        assert.is_true(listing.forgePlate.top:IsShown())
        assert.are.same(Look.TAB_IDLE, listing.forgePlate.base.color)
        listing:Click()
        assert.is_true(browse.forgePlate.top:IsShown())
        assert.are.same(Look.TAB_IDLE, browse.forgePlate.base.color)
        assert.is_false(listing.forgePlate.top:IsShown())
        browse:Click()
        assert.are.equal("|cffffcf99Groups - 1|r", headers(client)[1])
        assert.is_true(hasColor(client, entries(client)[1], Look.PALETTE.headerAccent))
        assert.is_false(hasColor(client, cards(client)[1], Look.PALETTE.headerAccent))
        assert.are.same({ look = "partyforge", suite = "PartyForge" }, client.api().UI.skin())
    end)

    it("keeps the game's look and colours with the Forever look, even with a suite loaded", function()
        local calls = 0
        local engine = {
            Initialized = true,
            GetModule = function()
                return setmetatable({}, {
                    __index = function()
                        return function()
                            calls = calls + 1
                        end
                    end,
                })
            end,
        }
        local client = login({
            globals = { ElvUI = { engine } },
            savedVariables = { schema = 1, settings = { look = "forever" } },
        })
        slash(client)
        say(client, "LFM BRD need heals", "Lead Er")
        client.world.advance(1)

        assert.are.equal(0, calls)
        assert.is_true(window(client).NineSlice:IsShown())
        assert.are.equal("Groups - 1", headers(client)[1])
        assert.are.same(client.ns.BrowserWindow.COLORS.cardBorder, cards(client)[1].edges[1].color)
        assert.are.same({ look = "forever", suite = "Forever" }, client.api().UI.skin())
    end)

    it("registers with EllesmereUI and uses it once it calls back", function()
        local shells, callback = 0, nil
        local suite = {
            RegisterSkin = function(name, fn)
                assert.are.equal("PartyForge", name)
                callback = fn
                return true
            end,
        }
        local client = login({ globals = { EllesmereUI = suite } })
        callback({
            Shell = function()
                shells = shells + 1
            end,
        })

        slash(client)

        assert.are.equal(1, shells)
        assert.are.same({ look = "auto", suite = "EllesmereUI" }, client.api().UI.skin())
    end)
end)
