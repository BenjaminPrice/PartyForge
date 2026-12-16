local GameWorld = require("support.game_world")
local Upstream = require("support.opengroup_upstream")
local FakeCatalog = require("support.fake_catalog")
local FakeSettings = require("support.fake_settings")
local FakeUI = require("support.fake_ui")

local function player(first, surname, options)
    options = options or {}
    options.first, options.surname = first, surname
    options.ui = true
    options.lfgList = options.lfgList or FakeCatalog.lfgList()
    return options
end

local function page(client)
    return FakeSettings.page(client.settings, "PartyForge")
end

local function window(client)
    return client.ui.named("PartyForgeBrowserFrame")
end

-- Opens PartyForge's window on its Settings tab.
local function openSettings(client)
    client.globals.SlashCmdList.PARTYFORGE("settings")
end

local function check(client, label)
    openSettings(client)
    for _, widget in ipairs(client.ui.all("UICheckButtonTemplate")) do
        if widget.label and widget.label.text == label then
            return widget
        end
    end
    error("no checkbox " .. label)
end

local function set(client, label, on)
    local box = check(client, label)
    if box:GetChecked() ~= on then
        box:Click()
    end
end

local function button(client, text)
    openSettings(client)
    return client.ui.find("UIPanelButtonTemplate", text)
end

local function slider(client)
    openSettings(client)
    return client.ui.all("MinimalSliderWithSteppersTemplate")[1]
end

local function lookMenu(client)
    openSettings(client)
    for _, dropdown in ipairs(client.ui.all("WowStyle1DropdownTemplate")) do
        local menu = FakeUI.menu(dropdown)
        if menu.entries[1] and menu.entries[1].text == "Automatic" then
            return menu, dropdown
        end
    end
    error("no look menu")
end

local function lookNames(client)
    local names = {}
    for index, entry in ipairs((lookMenu(client)).entries) do
        names[index] = entry.data .. "=" .. entry.text .. (FakeUI.selected(entry) and "*" or "")
    end
    return names
end

local function chooseLook(client, name)
    FakeUI.choose(FakeUI.entry(lookMenu(client), name))
end

local function fontText(client, pattern)
    for _, widget in ipairs(client.ui.created) do
        if widget.kind == "FontString" and (widget.text or ""):find(pattern) then
            return widget.text
        end
    end
end

local function whisperBoxes(client)
    openSettings(client)
    local boxes = {}
    for _, box in ipairs(client.ui.all("InputBoxTemplate")) do
        if box.letters == nil and box.maxLetters == client.ns.WhisperTemplate.MAX_LETTERS then
            boxes[#boxes + 1] = box
        end
    end
    return boxes
end

local function previews(client)
    local found = {}
    for _, widget in ipairs(client.ui.created) do
        if widget.kind == "FontString" and (widget.text or ""):find("^Preview: ") then
            found[#found + 1] = widget.text
        end
    end
    return found
end

local function say(client, text, author)
    client.fire("CHAT_MSG_CHANNEL", text, author, "", "2. LookingForGroup 47", "", "", 0, 2, "LookingForGroup 47")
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

describe("Settings tab", function()
    it("leaves a page under AddOns that opens the Settings tab", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit"))
        assert.is_nil(page(ji))
        world.loginAll()
        local closed = 0
        ji.globals.SettingsPanel = {
            IsShown = function()
                return true
            end,
            Close = function(_, skipTransition)
                assert.is_true(skipTransition)
                closed = closed + 1
            end,
        }

        assert.is_true(page(ji).registered)
        assert.are.same({ "button:PartyForge settings" }, FakeSettings.rows(page(ji)))
        FakeSettings.control(page(ji), "PartyForge settings").click()

        assert.are.equal(1, closed)
        assert.is_true(window(ji):IsShown())
        assert.are.equal(4, window(ji).selectedTab)
        assert.are.equal(0, ji.api().OpenGroup.status().failures.count)
    end)

    it("opens from /pf settings, /pf options, the public API and the window's gear", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit"))
        world.loginAll()

        for _, open in ipairs({
            function()
                ji.globals.SlashCmdList.PARTYFORGE("settings")
            end,
            function()
                ji.globals.SlashCmdList.PARTYFORGE(" OPTIONS ")
            end,
            ji.api().UI.openSettings,
        }) do
            open()
            assert.is_true(window(ji):IsShown())
            assert.are.equal(4, window(ji).selectedTab)
            window(ji):Hide()
        end
        openSettings(ji)
        assert.are.equal("Dungeon Finder", ji.globals.PartyForgeBrowserFrameTab3:GetText())
        assert.are.equal("Settings", ji.globals.PartyForgeBrowserFrameTab4:GetText())

        local gear
        for _, widget in ipairs(ji.ui.created) do
            if widget.normalAtlas == "GM-icon-settings" then
                gear = widget
            end
        end
        gear:Click()
        assert.are.equal(1, window(ji).selectedTab)
        gear:Click()
        assert.are.equal(4, window(ji).selectedTab)
        gear:fire("OnEnter")
        assert.are.equal(window(ji), gear.parent)
        assert.are.equal(510, gear:GetFrameLevel())
        assert.is_true(gear:GetFrameLevel() > window(ji).NineSlice:GetFrameLevel())
        assert.are.equal("PartyForge settings", ji.ui.tooltip[1])
    end)

    it("lists the looks that can be used now and asks to reload for a new one", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", { globals = { ElvUI = { {} } } }))
        world.loginAll()

        assert.are.same({ "auto=Automatic*", "forever=Forever", "partyforge=PartyForge", "elvui=ElvUI" }, lookNames(ji))
        chooseLook(ji, "PartyForge")

        assert.are.equal("partyforge", ji.db().settings.look)
        assert.are.equal("auto", ji.api().UI.skin().look)
        assert.are.equal("PartyForge", select(2, lookMenu(ji)).text)
        local popup = ji.settings.popups[1]
        assert.are.same(
            { "Reload the interface to use the new PartyForge look?", "Reload now", "Later" },
            { popup.text, popup.acceptText, popup.cancelText }
        )
        assert.are.equal(0, ji.settings.reloads)
        popup.callback()
        assert.are.equal(1, ji.settings.reloads)

        chooseLook(ji, "Automatic")
        assert.are.equal(1, #ji.settings.popups)
    end)

    it("still lists a saved look whose suite is no longer loaded", function()
        local world = GameWorld.new()
        local ji =
            world.client(player("Ji", "Unit", { savedVariables = { schema = 1, settings = { look = "elvui" } } }))
        world.loginAll()

        local names = lookNames(ji)
        assert.are.equal("elvui=ElvUI*", names[#names])
        assert.are.equal("Forever", ji.api().UI.skin().suite)
    end)

    it("scales the window once the slider is let go, steps at once, and resets its placement", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            savedVariables = { schema = 1, browser = { placement = { x = 100, y = 50, width = 900, height = 650 } } },
        }))
        world.loginAll()
        local scale = slider(ji)
        local frame = window(ji)
        assert.are.equal(1, frame.scale)
        assert.are.same({ 100, 70, 130, 12 }, { scale:GetValue(), scale.minValue, scale.maxValue, scale.steps })

        scale.dragging = true
        scale:SetValue(90)
        assert.are.equal(1, frame.scale)
        scale:drag(85)
        assert.are.equal(0.85, frame.scale)
        assert.are.equal(0.85, ji.db().settings.scale)
        assert.are.equal("85%", scale:label())
        scale:SetValue(95)
        assert.are.equal(0.95, ji.db().settings.scale)

        button(ji, "Reset position"):Click()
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
        local relayCheck = check(ji, "Groups from other shards")
        assert.is_true(relayCheck:IsEnabled())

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
        assert.is_false(relayCheck:IsEnabled())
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
        assert.is_false(check(ji, "OpenGroup network"):GetChecked())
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

        assert.is_truthy(fontText(ji, "^Known OpenGroup users: 1$"))
        button(ji, "Forget all"):Click()
        local popup = ji.settings.popups[1]
        assert.are.same(
            { "Forget all 1 known OpenGroup users?", "Forget", "Cancel" },
            { popup.text, popup.acceptText, popup.cancelText }
        )
        assert.are.equal(1, ji.api().OpenGroup.status().peerCount)
        popup.callback()
        assert.are.equal(0, ji.api().OpenGroup.status().peerCount)
        assert.are.same({}, ji.db().peers.Horde)
        assert.is_truthy(fontText(ji, "^Known OpenGroup users: 0$"))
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

    it("puts every setting back with Restore defaults, offering a reload for the look", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            savedVariables = {
                schema = 1,
                settings = {
                    look = "forever",
                    scale = 1.2,
                    sources = { native = false, opengroup = false, chat = false, relay = false },
                    rememberPeers = false,
                    whispers = { ask = "Hey {leader}" },
                    roleNames = { damage = "DPS", tank = "Meat" },
                },
            },
        }))
        world.loginAll()
        assert.are.equal("Hey {leader}", whisperBoxes(ji)[1]:GetText())

        button(ji, "Restore defaults"):Click()
        local popup = ji.settings.popups[1]
        assert.are.same(
            { "Restore all PartyForge settings to their defaults?", "Restore", "Cancel" },
            { popup.text, popup.acceptText, popup.cancelText }
        )
        popup.callback()

        assert.are.same({
            look = "auto",
            scale = 1,
            sources = { native = true, opengroup = true, chat = true, relay = true },
            rememberPeers = true,
            whispers = {},
            roleNames = {},
        }, ji.db().settings)
        assert.is_true(ji.api().OpenGroup.status().enabled)
        assert.are.equal("Reload the interface to use the new PartyForge look?", ji.settings.popups[2].text)
        assert.are.equal(ji.ns.WhisperTemplate.DEFAULTS.ask, whisperBoxes(ji)[1]:GetText())
        assert.is_true(check(ji, "OpenGroup network"):GetChecked())
        assert.are.equal(100, slider(ji):GetValue())
    end)
end)

describe("Whisper messages in settings", function()
    local function login()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", {
            level = 57,
            classRoles = { tank = false, healer = true, damage = false },
            spec = { { "Discipline", 5 }, { "Holy", 31 } },
        }))
        world.loginAll()
        return world, ji
    end

    local function whisperCard(client, leader)
        client.globals.SlashCmdList.PARTYFORGE("settings")
        client.globals.PartyForgeBrowserFrameTab1:Click()
        for _, frame in ipairs(client.ui.all("WowScrollBoxList")[1].rowFrames or {}) do
            if frame.row and frame.row.listings[1].owner.name == leader then
                frame.whisper:Click()
                return client.ui.whispers[#client.ui.whispers].text
            end
        end
    end

    it("shows each message with a preview in the player's details, saving as the player types", function()
        local world, ji = login()
        ogListing(ji, "Og Lead")
        world.advance(1)
        local boxes = whisperBoxes(ji)

        assert.are.equal(ji.ns.WhisperTemplate.DEFAULTS.ask, boxes[1]:GetText())
        assert.are.equal(ji.ns.WhisperTemplate.DEFAULTS.invite, boxes[2]:GetText())
        assert.are.same({
            "Preview: Hi! I'd like to join your Blackrock Depths group. Level 57 Holy Priest (Healer).",
            "Preview: Hi! Would you like to join my group for Blackrock Depths?",
        }, previews(ji))
        assert.is_truthy(fontText(ji, "{leader} the group's leader %(asking only%)"))

        boxes[1]:SetText("{leader}, room for a {spec} {class}[ ({roles})]? {activity} {me}")
        assert.are.equal("Preview: Bo, room for a Holy Priest (Healer)? Blackrock Depths Ji Unit", previews(ji)[1])
        assert.are.equal(
            "{leader}, room for a {spec} {class}[ ({roles})]? {activity} {me}",
            ji.db().settings.whispers.ask
        )
        assert.are.equal(
            "Og Lead, room for a Holy Priest (Healer)? Blackrock Depths Ji Unit",
            whisperCard(ji, "Og Lead")
        )

        whisperBoxes(ji)[1]:SetText("")
        world.advance(10)
        assert.are.equal("", whisperBoxes(ji)[1]:GetText())
        assert.is_nil(ji.db().settings.whispers.ask)

        boxes[1]:SetText("changed")
        local resets = {}
        for _, widget in ipairs(ji.ui.all("UIPanelButtonTemplate")) do
            if widget.text == "Reset" then
                resets[#resets + 1] = widget
            end
        end
        assert.are.equal(3, #resets)
        resets[2]:Click()
        assert.are.equal(ji.ns.WhisperTemplate.DEFAULTS.ask, boxes[1]:GetText())
        assert.is_nil(ji.db().settings.whispers.ask)
    end)
end)

describe("Browser window with settings", function()
    it("shows sources turned off in settings as unavailable in its filter", function()
        local world = GameWorld.new()
        local ji = world.client(player("Ji", "Unit", { ui = true }))
        world.loginAll()
        ji.globals.SlashCmdList.PARTYFORGE("")
        local sources = ji.ui.all("WowStyle1DropdownTemplate")[3]
        local function statusText(client)
            client.globals.SlashCmdList.PARTYFORGE("settings")
            return fontText(client, "^Group Finder.* · ")
        end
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

    describe("role names", function()
        local function roleMenus(client)
            openSettings(client)
            local menus = {}
            for _, dropdown in ipairs(client.ui.all("WowStyle1DropdownTemplate")) do
                local menu = FakeUI.menu(dropdown)
                local first = menu.entries[1] and menu.entries[1].text
                if first == "Tank" or first == "Healer" or first == "Damage" then
                    menus[first] = { menu = menu, dropdown = dropdown }
                end
            end
            return menus
        end

        local function customBox(client, dropdown)
            for _, box in ipairs(client.ui.all("InputBoxTemplate")) do
                local point = box.points[1]
                if box.maxLetters == client.ns.RoleNames.MAX_LETTERS and point and point[2] == dropdown then
                    return box
                end
            end
        end

        local function entry(menu, text)
            for _, item in ipairs(menu.entries) do
                if item.text == text then
                    return item
                end
            end
        end

        it("offers the usual terms and a custom name for each role", function()
            local world = GameWorld.new()
            local ji = world.client(player("Ji", "Unit"))
            world.loginAll()

            local menus = roleMenus(ji)
            local texts = {}
            for _, item in ipairs(menus.Damage.menu.entries) do
                texts[#texts + 1] = item.text
            end
            assert.are.same({ "Damage", "DPS", "Damage dealer", "Custom..." }, texts)
            assert.are.equal("Damage", menus.Damage.dropdown.text)
            assert.is_false(customBox(ji, menus.Damage.dropdown):IsShown())
        end)

        it("uses the chosen names in the whisper preview, the role filter and the listing tab", function()
            local world = GameWorld.new()
            local ji = world.client(player("Ji", "Unit", {
                classRoles = { tank = false, healer = true, damage = true },
            }))
            world.loginAll()

            local menus = roleMenus(ji)
            FakeUI.choose(entry(menus.Healer.menu, "Heals"))
            FakeUI.choose(entry(menus.Damage.menu, "DPS"))

            assert.are.same({ healer = "Heals", damage = "DPS" }, ji.db().settings.roleNames)
            assert.are.equal("DPS", roleMenus(ji).Damage.dropdown.text)
            assert.truthy(previews(ji)[1]:find("(Heals or DPS)", 1, true))
            assert.are.equal("Heals", ji.ns.RoleNames.name("healer"))
            assert.are.equal("DPS", ji.ns.RoleNames.name("dps"))
        end)

        it("takes a custom name typed into its box and restores the default", function()
            local world = GameWorld.new()
            local ji = world.client(player("Ji", "Unit"))
            world.loginAll()

            local menus = roleMenus(ji)
            FakeUI.choose(entry(menus.Tank.menu, "Custom..."))
            local box = customBox(ji, menus.Tank.dropdown)
            assert.is_true(box:IsShown())
            assert.are.equal("Tank", box:GetText())
            box:SetText("  Meat|cffff0000 Shield  ")

            assert.are.equal("Meatcffff0000 Shield", ji.db().settings.roleNames.tank)
            assert.are.equal("Custom...", roleMenus(ji).Tank.dropdown.text)
            box:SetText("")
            assert.is_nil(ji.db().settings.roleNames.tank)
            FakeUI.choose(entry(menus.Tank.menu, "Prot"))
            assert.is_false(box:IsShown())
            assert.are.equal("Prot", ji.db().settings.roleNames.tank)
        end)

        it("shows a saved name that isn't one of the usual terms as custom", function()
            local world = GameWorld.new()
            local ji = world.client(player("Ji", "Unit", {
                savedVariables = { schema = 1, settings = { roleNames = { damage = "Pew pew", bogus = "x" } } },
            }))
            world.loginAll()

            local menus = roleMenus(ji)
            assert.are.equal("Custom...", menus.Damage.dropdown.text)
            assert.are.equal("Pew pew", customBox(ji, menus.Damage.dropdown):GetText())
            assert.is_nil(ji.db().settings.roleNames.bogus)
        end)
    end)
end)
