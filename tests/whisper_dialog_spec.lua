local GameWorld = require("support.game_world")
local Upstream = require("support.opengroup_upstream")
local FakeCatalog = require("support.fake_catalog")
local FakeSettings = require("support.fake_settings")

local function login()
    local world = GameWorld.new()
    local ji = world.client({
        first = "Ji",
        surname = "Unit",
        lfgList = FakeCatalog.lfgList(),
        ui = true,
        finder = {},
        level = 57,
        classRoles = { tank = false, healer = true, damage = false },
        spec = { { "Discipline", 5 }, { "Holy", 31 } },
    })
    world.loginAll()
    return world, ji
end

local function openDialog(client)
    FakeSettings.control(FakeSettings.page(client.settings, "PartyForge"), "Whisper messages").click()
    return client.globals.PartyForgeWhisperDialog
end

local function childrenOf(client, frame, kind, template)
    local found = {}
    for _, widget in ipairs(client.ui.created) do
        if widget.parent == frame and widget.kind == kind and (template == nil or widget.template == template) then
            found[#found + 1] = widget
        end
    end
    return found
end

local function boxes(client, dialog)
    return childrenOf(client, dialog, "EditBox", "InputBoxTemplate")
end

local function previews(client, dialog)
    local found = {}
    for _, text in ipairs(childrenOf(client, dialog, "FontString")) do
        if (text.text or ""):find("^Preview: ") then
            found[#found + 1] = text.text
        end
    end
    return found
end

local function button(client, dialog, label)
    for _, widget in ipairs(childrenOf(client, dialog, "Button", "UIPanelButtonTemplate")) do
        if widget.text == label then
            return widget
        end
    end
end

local function listGroup(client)
    client.fire(
        "CHAT_MSG_ADDON",
        "OpenGroup",
        Upstream.listing({
            leader = "Bo Dax",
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
            note = "",
        }),
        "WHISPER",
        "Bo Dax"
    )
end

local function whisperCard(client, leader)
    client.globals.SlashCmdList.PARTYFORGE("")
    for _, frame in ipairs(client.ui.all("WowScrollBoxList")[1].rowFrames or {}) do
        if frame.row and frame.row.listings[1].owner.name == leader then
            frame.whisper:Click()
            return client.ui.whispers[#client.ui.whispers].text
        end
    end
end

describe("Whisper messages dialog", function()
    it("opens from settings with each message, previewed with the player's details", function()
        local _, ji = login()
        local dialog = openDialog(ji)

        assert.is_true(dialog:IsShown())
        assert.are.equal("Whisper messages", dialog.title)
        local edit = boxes(ji, dialog)
        assert.are.equal(ji.ns.WhisperTemplate.DEFAULTS.ask, edit[1]:GetText())
        assert.are.equal(ji.ns.WhisperTemplate.DEFAULTS.invite, edit[2]:GetText())
        assert.are.same({
            "Preview: Hi! I'd like to join your Blackrock Depths group. Level 57 Holy Priest (Healer).",
            "Preview: Hi! Would you like to join my group for Blackrock Depths?",
        }, previews(ji, dialog))

        edit[1]:SetText("Hey {leader}, {me} here[ as {roles}]!")
        assert.are.equal("Preview: Hey Bo, Ji Unit here as Healer!", previews(ji, dialog)[1])
    end)

    it("saves new wording for the card's whisper, and Cancel and Reset keep or restore the default", function()
        local world, ji = login()
        listGroup(ji)
        world.advance(1)
        local dialog = openDialog(ji)

        boxes(ji, dialog)[1]:SetText("{leader}, room for a {spec} {class}[ ({roles})]? {activity}")
        button(ji, dialog, "Save"):Click()
        assert.is_false(dialog:IsShown())
        assert.are.equal("Bo Dax, room for a Holy Priest (Healer)? Blackrock Depths", whisperCard(ji, "Bo Dax"))

        openDialog(ji)
        boxes(ji, dialog)[1]:SetText("changed")
        button(ji, dialog, "Cancel"):Click()
        assert.are.equal("{leader}, room for a {spec} {class}[ ({roles})]? {activity}", ji.db().settings.whispers.ask)

        openDialog(ji)
        button(ji, dialog, "Reset"):Click()
        button(ji, dialog, "Save"):Click()
        assert.is_nil(ji.db().settings.whispers.ask)
        assert.are.equal(
            "Hi! I'd like to join your Blackrock Depths group. Level 57 Holy Priest (Healer).",
            whisperCard(ji, "Bo Dax")
        )
    end)
end)
