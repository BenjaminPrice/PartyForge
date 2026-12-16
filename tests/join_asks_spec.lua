local GameWorld = require("support.game_world")
local FakeCatalog = require("support.fake_catalog")
local FakeUI = require("support.fake_ui")
local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local JoinAsks = ns.JoinAsks

local HOLY = { { "Discipline", 5 }, { "Holy", 31 }, { "Shadow", 0 } }

-- bo leads a listed group of two; ji, a solo Priest, browses it. Both run PartyForge in one guild.
local function setup(jiOptions, boOptions)
    local world = GameWorld.new()
    local ji = {
        first = "Ji",
        surname = "Unit",
        guild = "Forge",
        lfgList = FakeCatalog.lfgList(),
        ui = true,
        finder = {},
        level = 57,
        classRoles = { tank = false, healer = true, damage = true },
        spec = HOLY,
    }
    for key, value in pairs(jiOptions or {}) do
        ji[key] = value
    end
    local bo = {
        first = "Bo",
        surname = "Dax",
        guild = "Forge",
        lfgList = FakeCatalog.lfgList(),
        ui = true,
        finder = {},
        class = "WARRIOR",
        role = "TANK",
        groupSize = 2,
        party = { { name = "Pal Ly", class = "MAGE" } },
    }
    for key, value in pairs(boOptions or {}) do
        bo[key] = value
    end
    local jiClient, boClient = world.client(ji), world.client(bo)
    world.loginAll()
    world.advance(15)
    return world, jiClient, boClient
end

local function button(client, text)
    return client.ui.find("UIPanelButtonTemplate", text)
end

local function tab(client, id)
    return client.globals["PartyForgeBrowserFrameTab" .. id]
end

local function postGroup(world, client)
    client.globals.SlashCmdList.PARTYFORGE("")
    tab(client, 2):Click()
    local dropdown = client.ui.all("WowStyle1DropdownTemplate")[6]
    local dungeons = FakeUI.entry(FakeUI.menu(dropdown), "Dungeons")
    for _, entry in ipairs(dungeons.entries) do
        if entry.text:find("^Blackrock Depths") then
            FakeUI.choose(entry)
        end
    end
    button(client, "Post"):Click()
    world.advance(2)
end

local function cardOf(client, leader)
    client.globals.SlashCmdList.PARTYFORGE("")
    for _, frame in ipairs(client.ui.all("WowScrollBoxList")[1].rowFrames or {}) do
        if frame.row and frame.row.listings[1].owner.name == leader then
            return frame
        end
    end
end

local function tooltipOf(client, widget)
    widget:fire("OnEnter")
    return client.ui.tooltip
end

local function askRows(client)
    local rows = {}
    for _, widget in ipairs(client.ui.created) do
        if widget.ask and widget:IsShown() then
            rows[#rows + 1] = widget
        end
    end
    return rows
end

describe("Ask to join", function()
    it("asks an OpenGroup group with class, level and roles, and opens a whisper saying so", function()
        local world, ji, bo = setup()
        postGroup(world, bo)

        local card = cardOf(ji, "Bo Dax")
        assert.is_not_nil(card)
        assert.are.equal("Ask to join", card.invite.text)
        card.invite:Click()
        world.advance(2)

        assert.are.same({
            {
                name = "Bo Dax",
                text = "Hi! I'd like to join your Blackrock Depths group. Level 57 Holy Priest (Healer or Damage).",
            },
        }, ji.ui.whispers)
        assert.are.equal("Asked", cardOf(ji, "Bo Dax").invite.text)
        assert.are.equal("You asked 2s ago; click to ask again.", tooltipOf(ji, card.invite)[1])

        assert.are.equal(
            "|cffff9933PartyForge:|r Ji Unit (57 Priest, Healer or Damage) asks to join. /pf to answer.",
            bo.printed[#bo.printed]
        )
        local asks = bo.ns.Boot.joinAsks():list()
        assert.are.equal(1, #asks)
        assert.are.equal(6, asks[1].need)

        local printed = #bo.printed
        card.invite:Click()
        world.advance(2)
        assert.are.equal(printed, #bo.printed)
        assert.are.equal(2, #ji.ui.whispers)
    end)

    it("offers the roles of the player's saved listing first", function()
        local world, ji, bo = setup()
        ji.db().browser = { draft = { activities = {}, title = "", note = "", roles = { healer = true } } }
        postGroup(world, bo)

        cardOf(ji, "Bo Dax").invite:Click()
        world.advance(2)

        assert.is_truthy(ji.ui.whispers[1].text:find("Level 57 Holy Priest (Healer).", 1, true))
    end)

    it("opens no whisper when the request could not be sent", function()
        local world, ji, bo = setup()
        postGroup(world, bo)
        ji.ns.Boot.joinAsks().deps.send = function()
            return false
        end

        cardOf(ji, "Bo Dax").invite:Click()

        assert.are.same({}, ji.ui.whispers)
        assert.are.equal("Ask to join", cardOf(ji, "Bo Dax").invite.text)
    end)

    it("keeps Invite on a player's OpenGroup listing", function()
        local world, ji, bo = setup(nil, { groupSize = 0, party = nil, class = "WARRIOR" })
        bo.globals.SlashCmdList.PARTYFORGE("")
        tab(bo, 2):Click()
        local dropdown = bo.ui.all("WowStyle1DropdownTemplate")[6]
        FakeUI.choose(FakeUI.entry(FakeUI.menu(dropdown), "Custom").entries[1])
        bo.ui.all("UICheckButtonTemplate")[3]:Click()
        button(bo, "Post"):Click()
        world.advance(2)

        local card = cardOf(ji, "Bo Dax")
        assert.are.equal("Invite", card.invite.text)
        card.invite:Click()
        assert.are.same({ "Bo Dax" }, ji.ui.invites)
    end)

    it("offers only the roles the group needs when the player fills one of them", function()
        local world, ji, bo = setup(nil, { party = { { name = "Pal Ly", class = "PRIEST", role = "HEALER" } } })
        postGroup(world, bo)

        cardOf(ji, "Bo Dax").invite:Click()
        world.advance(2)

        assert.is_truthy(ji.ui.whispers[1].text:find("Level 57 Holy Priest (Damage).", 1, true))
        assert.are.equal(4, bo.ns.Boot.joinAsks():list()[1].need)
    end)

    it("lets the leader invite or dismiss from the listing tab, which counts who is waiting", function()
        local world, ji, bo = setup()
        postGroup(world, bo)
        cardOf(ji, "Bo Dax").invite:Click()
        world.advance(2)

        world.advance(bo.ns.BrowserWindow.AGE_REFRESH_TICKS)
        assert.are.equal("Edit Listing (1)", tab(bo, 2):GetText())
        local rows = askRows(bo)
        assert.are.equal(1, #rows)
        local Panel = bo.ns.ListingPanel
        local below = Panel.STRIP_HEIGHT + Panel.STRIP_GAP + Panel.ASK_HEADER + Panel.ASK_ROW + Panel.STRIP_GAP
        assert.are.equal(-(30 + below), button(bo, "Update").parent.points[1][5])
        assert.is_truthy(rows[1].text.text:find("Ji Unit", 1, true))
        assert.is_truthy(rows[1].text.text:find("Priest", 1, true))

        rows[1].invite:Click()
        assert.are.same({ "Ji Unit" }, bo.ui.invites)
        assert.is_truthy(askRows(bo)[1].text.text:find("invited", 1, true))

        askRows(bo)[1].dismiss:Click()
        assert.are.equal(0, #askRows(bo))
        assert.are.equal("Edit Listing", tab(bo, 2):GetText())
    end)

    it("drops a request after ten minutes, once the player joins, and when the group is delisted", function()
        local world, ji, bo = setup()
        postGroup(world, bo)
        cardOf(ji, "Bo Dax").invite:Click()
        world.advance(2)
        local asks = bo.ns.Boot.joinAsks()

        world.advance(JoinAsks.ASK_KEEP)
        assert.are.equal(0, #asks:list())

        cardOf(ji, "Bo Dax").invite:Click()
        world.advance(2)
        assert.are.equal(1, #asks:list())
        table.insert(bo.options.party, { name = "Ji Unit", class = "PRIEST" })
        assert.are.equal(0, #asks:list())
        table.remove(bo.options.party)

        cardOf(ji, "Bo Dax").invite:Click()
        world.advance(2)
        assert.are.equal(1, #asks:list())
        button(bo, "Delist"):Click()
        assert.are.equal(0, #asks:list())
    end)

    it("ignores requests while the player has no group listed", function()
        local world, ji, bo = setup()
        postGroup(world, bo)
        button(bo, "Delist"):Click()
        world.advance(2)

        bo.ns.Boot.joinAsks():onAsk("Ji Unit", { class = "PRIEST", level = 57, need = 2 })
        assert.are.equal(0, #bo.ns.Boot.joinAsks():list())
        assert.are.equal(0, #bo.printed)
        assert.is_nil(cardOf(ji, "Bo Dax"))
    end)

    it("says why asking is off", function()
        local world, ji, bo = setup()
        postGroup(world, bo)
        local asks = ji.ns.Boot.joinAsks()

        ji.options.groupSize, ji.options.party = 2, { { name = "Kin Do" } }
        local card = cardOf(ji, "Bo Dax")
        assert.is_false(card.invite:IsEnabled())
        assert.are.equal(JoinAsks.REASONS.inGroup, tooltipOf(ji, card.invite)[1])
        assert.is_false(asks:ask("Bo Dax", 2))

        ji.options.groupSize, ji.options.party = nil, nil
        ji.ns.Boot.preferences():setSource("opengroup", false)
        assert.are.same({ false, JoinAsks.REASONS.networkOff }, { asks:canAsk() })
    end)

    it("leaves asking to OpenGroup when it is installed", function()
        local _, ji = setup({ openGroupLoaded = true })
        assert.are.same({ false, JoinAsks.REASONS.openGroup }, { ji.ns.Boot.joinAsks():canAsk() })
    end)

    it("keeps Invite for players and nothing extra for other groups", function()
        local world, ji = setup()
        ji.globals.SlashCmdList.PARTYFORGE("")
        local channel = "LookingForGroup 47"
        local line = { "LFM BRD need heals", "Lead Er", "", "2. " .. channel, "", "", 0, 2, channel, 0, 1, "" }
        ji.fire("CHAT_MSG_CHANNEL", unpack(line))
        world.advance(1)

        local card = cardOf(ji, "Lead Er")
        assert.is_false(card.invite:IsShown())
    end)
end)

describe("Whisper", function()
    -- A whisper-window addon: it closes the chat box and focuses its own input box, which it empties.
    local function whisperWindow(client)
        local box = client.globals.CreateFrame("EditBox")
        local open = client.globals.ChatFrameUtil.SendTellWithMessage
        client.globals.ChatFrameUtil.SendTellWithMessage = function(...)
            open(...)
            box:SetText("")
            client.ui.focus = box
        end
        return box
    end

    it("moves the text into a whisper window that took the whisper", function()
        local world, ji = setup()
        local box = whisperWindow(ji)
        local text = "Hi! I'd like to join your group."

        ji.ns.Whisper.open(ji.ns.Access.new(ji.globals), "Bo Dax", text)
        assert.are.equal("", box:GetText())
        world.advance(1)

        assert.are.equal(text, box:GetText())
    end)

    it("leaves the chat box and a box the player already typed in alone", function()
        local world, ji = setup()
        local reader = ji.ns.Access.new(ji.globals)
        ji.ns.Whisper.open(reader, "Bo Dax", "Hi!")
        world.advance(1)
        assert.are.equal("Hi!", ji.ui.chatBox.text)

        local box = whisperWindow(ji)
        ji.ns.Whisper.open(reader, "Bo Dax", "Hi!")
        box:SetText("hello")
        world.advance(1)
        assert.are.equal("hello", box:GetText())
    end)
end)

describe("Spec", function()
    local function reader(trees)
        return ns.Access.new(trees and GameWorld.talents(trees) or {})
    end

    it("names the talent tree with the most points spent", function()
        assert.are.equal("Holy", ns.Talents.spec(reader(HOLY)))
        assert.are.equal("Shadow", ns.Talents.spec(reader({ { "Holy", 3 }, { "Shadow", 20 } })))
    end)

    it("says nothing without points, without a talent config or without the API", function()
        assert.is_nil(ns.Talents.spec(reader({ { "Holy", 0 }, { "Shadow", 0 } })))
        local api = GameWorld.talents(HOLY)
        api.C_SpecializationInfo.GetCombatConfigIDForSpecGroup = function() end
        assert.is_nil(ns.Talents.spec(ns.Access.new(api)))
        assert.is_nil(ns.Talents.spec(reader(nil)))
    end)
end)

describe("Offered roles", function()
    it("narrows to what the group needs, or keeps all when none match", function()
        assert.are.equal(2, JoinAsks.offeredRoles(6, 3))
        assert.are.equal(6, JoinAsks.offeredRoles(6, 1))
        assert.are.equal(6, JoinAsks.offeredRoles(6, 0))
        assert.are.equal("Tank or Damage", JoinAsks.rolesText(5))
        assert.is_nil(JoinAsks.rolesText(0))
    end)
end)
