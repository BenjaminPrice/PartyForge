local GameWorld = require("support.game_world")
local Upstream = require("support.opengroup_upstream")
local FakeCatalog = require("support.fake_catalog")
local FakeSettings = require("support.fake_settings")
local FakeUI = require("support.fake_ui")

local function player(first, surname, options)
    options = options or {}
    options.first, options.surname = first, surname
    options.lfgList = options.lfgList or FakeCatalog.lfgList()
    return options
end

local function page(client)
    return FakeSettings.page(client.settings, "PartyForge")
end

local function control(client, name)
    return FakeSettings.control(page(client), name)
end

local function set(client, name, value)
    control(client, name).setting:SetValue(value)
end

local function value(client, name)
    return control(client, name).setting:GetValue()
end

local function say(client, text, author)
    client.fire("CHAT_MSG_CHANNEL", text, author, "", "2. LookingForGroup 47", "", "", 0, 2, "LookingForGroup 47")
end

local function statusText(client)
    local found
    for _, widget in ipairs(client.ui.created) do
        if widget.kind == "FontString" and (widget.text or ""):find("^Group Finder") then
            found = widget.text
        end
    end
    return found
end

local function ogListing(client, leader)
    client.fire(
        "CHAT_MSG_ADDON",
        "OpenGroup",
        Upstream.listing({
            leader = leader,
            seq = 1,
            shard = 47,
            level = 55,
            size = 3,
            age = 0,
            hops = 0,
            class = "WARRIOR",
            need = 2,
            cat = 2,
            acts = { 811 },
            title = "",
            note = "need heals",
        }),
        "WHISPER",
        leader
    )
end

local function relayed(client)
    local function whisper(message)
        client.fire("CHAT_MSG_ADDON", "OpenGroup", message, "WHISPER", "Re Porter")
    end
    whisper(Upstream.hello(12, 60))
    for _, message in
        ipairs(Upstream.finderDigest(12, 1, { { leader = "Far Lead", act = 811, size = 3, need = 2, age = 0 } }))
    do
        whisper(message)
    end
    for _, message in
        ipairs(Upstream.chatDigest(12, 1, {
            { leader = "Far Poster", age = 0, act = 811, need = 2, size = 3, text = "LFM BRD need heals" },
        }))
    do
        whisper(message)
    end
end

describe("Options page", function()
    it("appears under AddOns after login with every setting in its section", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit"))
        assert.is_nil(page(ji))

        world.loginAll()

        assert.is_true(page(ji).registered)
        assert.are.same({
            "header:Appearance",
            "dropdown:Look",
            "slider:Window scale",
            "button:Window position and size",
            "header:Sources",
            "checkbox:Group Finder results",
            "checkbox:OpenGroup network",
            "checkbox:Group posts in public chat",
            "checkbox:Groups from other shards",
            "header:Whispers",
            "button:Whisper messages",
            "header:Privacy",
            "checkbox:Remember OpenGroup users between sessions",
            "button:Known OpenGroup users",
        }, FakeSettings.rows(page(ji)))
        assert.are.equal(1, #ji.settings.categories)
        assert.are.equal(0, ji.api().OpenGroup.status().failures.count)
    end)

    it("opens from /pf settings, /pf options and the public API", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit"))
        world.loginAll()

        ji.globals.SlashCmdList.PARTYFORGE("settings")
        ji.globals.SlashCmdList.PARTYFORGE(" OPTIONS ")
        ji.api().UI.openSettings()

        local id = page(ji).id
        assert.are.same({ id, id, id }, ji.settings.opened)
    end)

    it("lists the looks that can be used now and asks to reload for a new one", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", { globals = { ElvUI = { {} } } }))
        world.loginAll()
        local look = control(ji, "Look")

        local labels = {}
        for index, option in ipairs(look.options()) do
            labels[index] = option.value .. "=" .. option.label
        end
        assert.are.same({ "auto=Automatic", "forever=Forever", "partyforge=PartyForge", "elvui=ElvUI" }, labels)
        assert.are.equal("auto", value(ji, "Look"))

        set(ji, "Look", "partyforge")

        assert.are.equal("partyforge", ji.db().settings.look)
        assert.are.equal("auto", ji.api().UI.skin().look)
        local popup = ji.settings.popups[1]
        assert.are.same(
            { "Reload the interface to use the new PartyForge look?", "Reload now", "Later" },
            { popup.text, popup.acceptText, popup.cancelText }
        )
        assert.are.equal(0, ji.settings.reloads)
        popup.callback()
        assert.are.equal(1, ji.settings.reloads)

        set(ji, "Look", "auto")
        assert.are.equal(1, #ji.settings.popups)
    end)

    it("still lists a saved look whose suite is no longer loaded", function()
        local world = GameWorld.new()
        local ji =
            world.client(player("Ji", "Unit", { savedVariables = { schema = 1, settings = { look = "elvui" } } }))
        world.loginAll()

        local options = control(ji, "Look").options()

        assert.are.same({ value = "elvui", label = "ElvUI" }, options[#options])
        assert.are.equal("Forever", ji.api().UI.skin().suite)
    end)

    it("scales the window and resets its placement", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            ui = true,
            savedVariables = { schema = 1, browser = { placement = { x = 100, y = 50, width = 900, height = 650 } } },
        }))
        world.loginAll()
        ji.globals.SlashCmdList.PARTYFORGE("")
        local frame = ji.ui.named("PartyForgeBrowserFrame")
        assert.are.equal(1, frame.scale)
        assert.are.equal(100, value(ji, "Window scale"))

        set(ji, "Window scale", 85)
        control(ji, "Window position and size").click()

        assert.are.equal(0.85, frame.scale)
        assert.are.equal(0.85, ji.db().settings.scale)
        assert.are.equal("85%", control(ji, "Window scale").options.formatter(85))
        assert.are.same({ 70, 130, 5 }, {
            control(ji, "Window scale").options.minValue,
            control(ji, "Window scale").options.maxValue,
            control(ji, "Window scale").options.step,
        })
        assert.is_nil(ji.db().browser.placement)
        assert.are.equal(860, frame.width)
    end)

    it("stops listing chat posts while chat is off, keeping posts from other shards", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit"))
        world.loginAll()
        say(ji, "LFM BRD need heals", "Lead Er")
        relayed(ji)
        assert.is_not_nil(ji.api().Discovery.get("chat:Lead Er"))

        set(ji, "Group posts in public chat", false)
        say(ji, "LFM strat need tank", "Strat Lead")

        assert.is_nil(ji.api().Discovery.get("chat:Lead Er"))
        assert.is_nil(ji.api().Discovery.get("chat:Strat Lead"))
        assert.are.equal("Re Porter", ji.api().Discovery.get("chat:Far Poster").trust.via)
        assert.is_true(ji.api().Discovery.sources().chat.off)
        assert.is_false(ji.db().settings.sources.chat)

        set(ji, "Group posts in public chat", true)
        say(ji, "LFM strat need tank", "Strat Lead")
        assert.is_not_nil(ji.api().Discovery.get("chat:Strat Lead"))
    end)

    it("ignores the Group Finder while it is off and disables the Search button", function()
        local world = GameWorld.new()
        local lfgList = FakeCatalog.lfgList()
        local ji = world.client(player("Ji", "Unit", { ui = true, lfgList = lfgList }))
        world.loginAll()
        ji.globals.SlashCmdList.PARTYFORGE("")
        local search = ji.ui.find("UIPanelButtonTemplate", "Search")

        ji.fire("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        assert.is_not_nil(ji.api().Discovery.sources().native.searchedAt)

        set(ji, "Group Finder results", false)
        search:Click()
        ji.fire("LFG_LIST_SEARCH_RESULTS_RECEIVED")

        assert.are.same({}, ji.ui.searches)
        assert.is_true(ji.api().Discovery.sources().native.off)
        assert.is_nil(ji.api().Discovery.sources().native.searchedAt)
        search:fire("OnEnter")
        assert.are.equal("Group Finder results are turned off in PartyForge settings.", ji.ui.tooltip[1])
        world.advance(1)
        assert.is_false(search:IsEnabled())

        set(ji, "Group Finder results", true)
        world.advance(1)
        assert.is_true(search:IsEnabled())
    end)

    it("sends nothing on the OpenGroup network while it is off", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            guild = "Forge",
            savedVariables = { schema = 1, peers = { Horde = { ["Bo Dax"] = { shard = 3, level = 50, seen = 1 } } } },
        }))
        world.client(player("Bo", "Dax", { guild = "Forge" }))
        world.loginAll()
        ogListing(ji, "Og Lead")
        relayed(ji)
        assert.is_not_nil(ji.api().Discovery.get("opengroup:Og Lead"))
        local relayControl = control(ji, "Groups from other shards")
        assert.is_true(FakeSettings.isEnabled(relayControl))

        set(ji, "OpenGroup network", false)
        world.advance(60)
        say(ji, "LFM BRD need heals", "Chat Lead")
        ji.fire("GROUP_ROSTER_UPDATE")
        ji.fire("CHAT_MSG_WHISPER", "hi", "Whis Perer")
        ogListing(ji, "New Lead")
        relayed(ji)
        world.advance(60)

        assert.are.same({}, world.sentBy("Ji Unit"))
        assert.is_nil(ji.api().Discovery.get("opengroup:Og Lead"))
        assert.is_nil(ji.api().Discovery.get("opengroup:New Lead"))
        assert.is_nil(ji.api().Discovery.get("relay:Far Lead"))
        assert.is_nil(ji.api().Discovery.get("chat:Far Poster"))
        assert.is_not_nil(ji.api().Discovery.get("chat:Chat Lead"))
        assert.is_false(ji.api().OpenGroup.status().enabled)
        assert.are.equal(0, ji.api().OpenGroup.status().listingCount)
        assert.are.same({}, ji.api().OpenGroup.listings())
        assert.is_false(FakeSettings.isEnabled(relayControl))
        assert.is_true(ji.api().Discovery.sources().relay.off)

        set(ji, "OpenGroup network", true)
        world.advance(1)

        local greeted = {}
        for _, entry in ipairs(world.sentBy("Ji Unit", "WHISPER")) do
            greeted[entry.to] = true
        end
        assert.is_true(greeted["Bo Dax"])
        assert.are.equal(1, #world.sentBy("Ji Unit", "GUILD"))
        assert.is_true(ji.api().OpenGroup.status().enabled)
    end)

    it("stops listing other shards' groups while they are off", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit"))
        world.loginAll()
        relayed(ji)
        assert.is_not_nil(ji.api().Discovery.get("relay:Far Lead"))

        set(ji, "Groups from other shards", false)
        relayed(ji)

        assert.is_nil(ji.api().Discovery.get("relay:Far Lead"))
        assert.is_nil(ji.api().Discovery.get("chat:Far Poster"))
        assert.is_true(ji.api().OpenGroup.status().enabled)
    end)

    it("starts with sources off when they were turned off last session", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            guild = "Forge",
            savedVariables = { schema = 1, settings = { sources = { opengroup = false, chat = false } } },
        }))
        world.loginAll()
        world.advance(30)
        say(ji, "LFM BRD need heals", "Lead Er")

        assert.are.same({}, world.sentBy("Ji Unit"))
        assert.is_nil(ji.api().Discovery.get("chat:Lead Er"))
        assert.is_false(value(ji, "OpenGroup network"))
    end)

    it("keeps known users only while asked to, and forgets them on request", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            savedVariables = {
                schema = 1,
                peers = {
                    Horde = { ["Bo Dax"] = { shard = 3, level = 50, seen = 1 } },
                    Alliance = { ["Al Ly"] = { shard = 3, level = 50, seen = 1 } },
                },
            },
        }))
        world.loginAll()
        assert.are.equal(1, ji.api().OpenGroup.status().peerCount)

        set(ji, "Remember OpenGroup users between sessions", false)
        assert.is_nil(ji.db().peers)
        assert.are.equal(1, ji.api().OpenGroup.status().peerCount)

        set(ji, "Remember OpenGroup users between sessions", true)
        assert.are.same(
            { "Bo Dax" },
            (function()
                local names = {}
                for name in pairs(ji.db().peers.Horde) do
                    names[#names + 1] = name
                end
                return names
            end)()
        )

        control(ji, "Known OpenGroup users").click()
        local popup = ji.settings.popups[1]
        assert.are.same(
            { "Forget all 1 known OpenGroup users?", "Forget", "Cancel" },
            { popup.text, popup.acceptText, popup.cancelText }
        )
        assert.are.equal(1, ji.api().OpenGroup.status().peerCount)
        popup.callback()
        assert.are.equal(0, ji.api().OpenGroup.status().peerCount)
        assert.are.same({}, ji.db().peers.Horde)
    end)

    it("does not save known users at all when remembering was off", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            guild = "Forge",
            savedVariables = {
                schema = 1,
                settings = { rememberPeers = false },
                peers = { Horde = { ["Bo Dax"] = { shard = 3, level = 50, seen = 1 } } },
            },
        }))
        world.client(player("Bo", "Dax", { guild = "Forge" }))
        world.loginAll()
        world.advance(15)

        assert.is_nil(ji.db().peers)
        assert.is_true(ji.api().OpenGroup.status().peerCount >= 1)
    end)

    it("puts every setting back with the Options window's Defaults", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            savedVariables = {
                schema = 1,
                settings = {
                    look = "forever",
                    scale = 1.2,
                    sources = { native = false, opengroup = false, chat = false, relay = false },
                    rememberPeers = false,
                },
            },
        }))
        world.loginAll()

        for _, category in ipairs(ji.settings.categories) do
            for _, setting in pairs(category.settings) do
                setting:SetValue(setting.default)
            end
        end

        assert.are.same({
            look = "auto",
            scale = 1,
            sources = { native = true, opengroup = true, chat = true, relay = true },
            rememberPeers = true,
            whispers = {},
        }, ji.db().settings)
        assert.is_true(ji.api().OpenGroup.status().enabled)
    end)
end)

describe("Browser window with settings", function()
    it("opens the Options page from its gear button", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", { ui = true }))
        world.loginAll()
        ji.globals.SlashCmdList.PARTYFORGE("")
        local frame = ji.ui.named("PartyForgeBrowserFrame")
        local gear
        for _, widget in ipairs(ji.ui.created) do
            if widget.normalAtlas == "GM-icon-settings" then
                gear = widget
            end
        end

        gear:Click()
        gear:fire("OnEnter")

        assert.are.equal(frame, gear.parent)
        assert.are.equal(510, gear:GetFrameLevel())
        assert.is_true(gear:GetFrameLevel() > frame.NineSlice:GetFrameLevel())
        assert.are.same({ page(ji).id }, ji.settings.opened)
        assert.are.equal("PartyForge settings", ji.ui.tooltip[1])
    end)

    it("shows sources turned off in settings as unavailable in its filter", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", { ui = true }))
        world.loginAll()
        ji.globals.SlashCmdList.PARTYFORGE("")
        local sources = ji.ui.all("WowStyle1DropdownTemplate")[3]
        for _, name in ipairs({ "Group Finder", "OpenGroup", "Chat", "Other shards" }) do
            assert.is_nil(FakeUI.entry(FakeUI.menu(sources), name).enabled)
        end
        set(ji, "Groups from other shards", false)
        assert.is_false(FakeUI.entry(FakeUI.menu(sources), "Other shards").enabled)
        assert.is_nil(FakeUI.entry(FakeUI.menu(sources), "OpenGroup").enabled)
        set(ji, "Groups from other shards", true)
        set(ji, "OpenGroup network", false)
        say(ji, "LFM BRD need heals", "Lead Er")
        world.advance(1)
        local menu = FakeUI.menu(sources)

        local chat = FakeUI.entry(menu, "Chat")
        local opengroup = FakeUI.entry(menu, "OpenGroup")
        local shards = FakeUI.entry(menu, "Other shards")

        assert.is_nil(chat.enabled)
        assert.is_false(opengroup.enabled)
        assert.is_false(shards.enabled)
        assert.are.same({ "Turned off in PartyForge settings." }, FakeUI.entryTooltip(opengroup))
        assert.has_error(function()
            FakeUI.choose(opengroup)
        end)
        local status = statusText(ji)
        assert.are.equal("Group Finder not searched · OpenGroup off · Chat 1 · Other shards off", status)
        set(ji, "Group posts in public chat", false)
        set(ji, "Group Finder results", false)
        assert.are.equal("Group Finder off · OpenGroup off · Chat off · Other shards off", statusText(ji))
    end)
end)
