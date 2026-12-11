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

local function rows(client)
    local out = {}
    for _, box in ipairs(client.ui.all("WowScrollBoxList")) do
        box:ForEachFrame(function(row)
            out[#out + 1] = row
        end)
    end
    return out
end

local function cellTexts(row)
    local out = {}
    for key, cell in pairs(row.cells) do
        out[key] = cell.text
    end
    out.line = row.line.text
    return out
end

local function button(client, text)
    return client.ui.find("UIPanelButtonTemplate", text)
end

local function dropdowns(client)
    return client.ui.all("WowStyle1DropdownTemplate")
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
        client.api().UI.toggle()
        assert.is_false(frame:IsShown())
        slash(client, "  ")
        assert.is_true(frame:IsShown())
    end)

    it("explains an empty list and every source's state", function()
        local client = login()
        slash(client)

        local texts = {}
        for _, widget in ipairs(client.ui.created) do
            if widget.kind == "FontString" and widget.text then
                texts[#texts + 1] = widget.text
            end
        end
        local joined = table.concat(texts, "\n")
        assert.is_truthy(joined:find("No listings yet.", 1, true))
        assert.is_truthy(joined:find("No OpenGroup users heard yet.", 1, true))
        assert.is_truthy(joined:find("Group Finder not searched", 1, true))
        assert.is_truthy(joined:find("Select a listing to see its details.", 1, true))
        assert.are.same({}, rows(client))
    end)

    it("shows chat posts as they arrive and offers to whisper the poster", function()
        local client = login()
        slash(client)

        say(client, "LFM BRD need heals", "Lead Er")
        client.world.advance(1)

        local list = rows(client)
        assert.are.equal(1, #list)
        assert.are.same({
            level = "",
            name = "Lead Er",
            activity = "Blackrock Depths",
            roles = "|A:groupfinder-icon-role-micro-heal:12:12|aH",
            size = "?/5",
            source = "Chat",
            age = "1s",
            line = "LFM BRD need heals",
        }, cellTexts(list[1]))

        local whisper, invite = button(client, "Whisper..."), button(client, "Invite")
        assert.is_false(whisper:IsEnabled())
        whisper:Click()
        assert.are.same({}, client.ui.whispers)
        list[1]:Click()

        assert.is_true(list[1].selectedTexture:IsShown())
        assert.is_true(whisper:IsEnabled())
        assert.is_false(invite:IsEnabled())
        whisper:Click()
        invite:Click()
        assert.are.same(
            { { name = "Lead Er", text = "Hi! I'd like to join your Blackrock Depths group. Level 57 Priest." } },
            client.ui.whispers
        )
        assert.are.same({}, client.ui.invites)
        invite:fire("OnEnter")
        assert.are.same({ "Groups invite you: whisper the leader." }, { client.ui.tooltip[1] })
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
            where = {},
            freshness = { sentAt = 1000, expiresAt = 1300 },
            trust = { confirmed = true, hops = 0 },
            reachability = { contact = "whisper", structuredRequest = false },
        })
        client.world.advance(1)

        rows(client)[1]:Click()
        button(client, "Whisper..."):Click()
        button(client, "Invite"):Click()

        assert.is_false(button(client, "Whisper..."):IsEnabled())
        assert.are.same({}, client.ui.whispers)
        assert.are.same({}, client.ui.invites)
        button(client, "Whisper..."):fire("OnEnter")
        assert.are.equal("This is you.", client.ui.tooltip[1])
    end)

    it("invites a player looking for a group, only when clicked", function()
        local client = login()
        slash(client)
        say(client, "LFG BRD, 58 priest healer", "Solo Healer")
        client.world.advance(1)

        rows(client)[1]:Click()
        assert.are.same({}, client.ui.invites)
        button(client, "Invite"):Click()

        assert.are.same({ "Solo Healer" }, client.ui.invites)
        assert.are.same({}, client.ui.whispers)
    end)

    it("filters by kind, role, activity and text, remembers the filters and resets them", function()
        local client = login()
        slash(client)
        say(client, "LFM BRD need heals", "Lead Er")
        say(client, "LFG scholo tank", "Solo Tank")
        say(client, "LFM strat ud need tank", "Strat Lead")
        client.world.advance(1)
        assert.are.equal(3, #rows(client))

        button(client, "Players"):Click()
        assert.are.equal(1, #rows(client))
        assert.is_true(button(client, "Players").highlighted)
        assert.are.equal("player", client.db().browser.filters.kind)
        button(client, "All"):Click()

        local activity, role, sources = dropdowns(client)[1], dropdowns(client)[2], dropdowns(client)[3]
        FakeUI.choose(FakeUI.entry(FakeUI.menu(role), "Tank"))
        assert.are.equal(2, #rows(client))
        assert.are.equal("Tank", role.text)
        assert.is_true(FakeUI.selected(FakeUI.entry(FakeUI.menu(role), "Tank")))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(role), "Any role"))

        FakeUI.choose(FakeUI.entry(FakeUI.menu(activity), "Dungeons", "Blackrock Depths"))
        assert.are.equal(1, #rows(client))
        assert.are.equal("Blackrock Depths", activity.text)
        assert.is_true(FakeUI.selected(FakeUI.entry(FakeUI.menu(activity), "Dungeons", "Blackrock Depths")))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(activity), "Any activity"))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(activity), "Suitable for my level"))
        assert.are.same({ "Lead Er" }, { rows(client)[1].cells.name.text, rows(client)[2] })
        assert.is_true(FakeUI.selected(FakeUI.entry(FakeUI.menu(activity), "Dungeons", "Blackrock Depths")))
        assert.is_false(FakeUI.selected(FakeUI.entry(FakeUI.menu(activity), "Dungeons", "Scholomance")))
        FakeUI.choose(FakeUI.entry(FakeUI.menu(activity), "Any activity"))
        assert.is_nil(client.db().browser.filters.activities)

        FakeUI.choose(FakeUI.entry(FakeUI.menu(sources), "Chat"))
        assert.are.equal(0, #rows(client))
        assert.are.equal("Sources: 3", sources.text)
        FakeUI.choose(FakeUI.entry(FakeUI.menu(sources), "Chat"))

        client.ui.find("SearchBoxTemplate"):SetText("strat")
        assert.are.equal(1, #rows(client))
        assert.is_true(button(client, "Reset"):IsEnabled())

        button(client, "Reset"):Click()
        assert.are.equal(3, #rows(client))
        assert.are.equal("", client.ui.find("SearchBoxTemplate").text)
        assert.is_false(button(client, "Reset"):IsEnabled())
        assert.are.equal("all", client.db().browser.filters.kind)
    end)

    it("restores saved filters and placement, and /pf reset centres the window", function()
        local client = login({
            savedVariables = {
                schema = 1,
                browser = {
                    filters = { kind = "player", text = "tank" },
                    placement = { x = 120, y = -40, width = 900, height = 600 },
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
        assert.are.equal(1, #rows(client))

        frame.centerX, frame.centerY = 700, 300
        frame.scripts.OnDragStop(frame)
        assert.are.same({ x = 200, y = -100, width = 900, height = 600 }, client.db().browser.placement)

        slash(client, "reset")
        assert.is_nil(client.db().browser.placement)
        assert.are.same({ { "CENTER", client.globals.UIParent, "CENTER", 0, 0 } }, frame.points)
        assert.are.equal(760, frame.width)
    end)

    it("ignores a saved placement that is off the screen or too small", function()
        local client = login({
            savedVariables = { schema = 1, browser = { placement = { x = 1 / 0, y = 0, width = 100, height = 600 } } },
        })
        slash(client)

        local frame = window(client)
        assert.are.same({ { "CENTER", client.globals.UIParent, "CENTER", 0, 0 } }, frame.points)
        assert.are.equal(760, frame.width)
        assert.are.equal(520, frame.height)
    end)

    it("searches the Group Finder only from a click and never in combat", function()
        local client = login()
        slash(client)
        local search = button(client, "Search")
        local category = dropdowns(client)[4]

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

    it("sorts by a column when its header is clicked", function()
        local client = login()
        slash(client)
        say(client, "LFM BRD need heals", "Bee Lead")
        client.world.advance(2)
        say(client, "LFM scholo need heals", "Ant Lead")
        client.world.advance(1)
        assert.are.equal("Ant Lead", rows(client)[1].cells.name.text)

        local nameHeader
        for _, widget in ipairs(client.ui.created) do
            if widget.label and widget.label.text == "Name" then
                nameHeader = widget
            end
        end
        nameHeader:Click()
        nameHeader:Click()

        assert.are.equal("Name v", nameHeader.label.text)
        assert.are.equal("Bee Lead", rows(client)[1].cells.name.text)
    end)
end)

describe("Browser window layout", function()
    it("gives the activity column what the fixed columns leave", function()
        local Window = newClient().ns.BrowserWindow

        local columns = Window.layout(700)

        assert.are.same({ x = 0, width = 24 }, columns.level)
        assert.are.same({ x = 30, width = 112 }, columns.name)
        assert.are.same({ x = 148, width = 278 }, columns.activity)
        assert.are.equal(700, columns.age.x + columns.age.width)
        assert.are.equal(80, Window.layout(100).activity.width)
    end)
end)

describe("Browser window skins", function()
    it("hands its frames to ElvUI when it is loaded", function()
        local calls = {}
        local skins = {}
        for _, handler in ipairs({ "HandlePortraitFrame", "HandleButton", "HandleDropDownBox", "HandleEditBox" }) do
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

        assert.are.equal(1, calls.HandlePortraitFrame)
        assert.are.equal(1, calls.HandleEditBox)
        assert.are.equal(4, calls.HandleDropDownBox)
        assert.are.equal(7, calls.HandleButton)
        assert.are.same({ suite = "ElvUI" }, client.api().UI.skin())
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
        assert.are.same({ suite = "EllesmereUI" }, client.api().UI.skin())
    end)
end)
