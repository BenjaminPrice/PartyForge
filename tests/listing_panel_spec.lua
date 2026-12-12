local GameWorld = require("support.game_world")
local FakeCatalog = require("support.fake_catalog")
local FakeUI = require("support.fake_ui")
local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Panel = ns.ListingPanel

-- ji has the window open; bo, a guildmate running PartyForge, sees what ji lists.
local function setup(options)
    local world = GameWorld.new()
    local fields = { guild = "Forge", lfgList = FakeCatalog.lfgList(), ui = true, finder = {}, level = 57 }
    for key, value in pairs(options or {}) do
        fields[key] = value
    end
    fields.first, fields.surname = "Ji", "Unit"
    local ji = world.client(fields)
    local bo = world.client({ first = "Bo", surname = "Dax", guild = "Forge", lfgList = FakeCatalog.lfgList() })
    world.loginAll()
    world.advance(15)
    ji.globals.SlashCmdList.PARTYFORGE("")
    return world, ji, bo
end

local function button(client, text)
    return client.ui.find("UIPanelButtonTemplate", text)
end

local function boxes(client)
    local found = client.ui.all("InputBoxTemplate")
    return found[1], found[2]
end

local function list(client)
    return client.ui.all("WowScrollBoxList")[1]
end

local function roleChecks(client)
    local out = {}
    for _, check in ipairs(client.ui.all("UICheckButtonTemplate")) do
        out[check.role] = check
    end
    return out
end

local function activityDropdown(client)
    return client.ui.all("WowStyle1DropdownTemplate")[6]
end

local function chooseActivity(client, category, name)
    FakeUI.choose(FakeUI.entry(FakeUI.menu(activityDropdown(client)), category, name))
end

local function tooltipOf(client, widget)
    widget:fire("OnEnter")
    return client.ui.tooltip
end

local function strip(client)
    return button(client, "Delist").parent
end

local function fillSolo(client)
    button(client, "My listing"):Click()
    chooseActivity(client, "Dungeons", "Blackrock Depths")
    roleChecks(client).healer:Click()
    local title, note = boxes(client)
    title:type("Healer LF BRD")
    note:type("No rush, know the place")
end

describe("My listing editor", function()
    it("takes the list's place until it is cancelled", function()
        local _, ji = setup()

        button(ji, "My listing"):Click()

        assert.is_false(list(ji):IsShown())
        local editor = button(ji, "Post").parent
        assert.is_true(editor:IsShown())
        assert.are.equal("Choose activities", activityDropdown(ji).text)
        button(ji, "Cancel"):Click()
        assert.is_false(editor:IsShown())
        assert.is_true(list(ji):IsShown())
    end)

    it("greys out the roles the player's class can't play", function()
        local _, ji = setup({ class = "MAGE", classRoles = { tank = false, healer = false, damage = true } })

        button(ji, "My listing"):Click()

        local checks = roleChecks(ji)
        assert.is_false(checks.tank:IsEnabled())
        assert.is_true(checks.tank.icon.desaturated)
        assert.is_false(checks.healer:IsEnabled())
        assert.is_true(checks.damage:IsEnabled())
        assert.is_false(checks.damage.icon.desaturated)
        checks.tank:Click()
        assert.is_false(checks.tank:GetChecked())
    end)

    it("explains why Post is off until the listing is complete", function()
        local _, ji = setup()
        button(ji, "My listing"):Click()
        local post = button(ji, "Post")

        assert.is_false(post:IsEnabled())
        assert.are.equal("Choose an activity or write a title.", tooltipOf(ji, post)[1])
        chooseActivity(ji, "Dungeons", "Blackrock Depths")
        assert.are.equal("Choose at least one role.", tooltipOf(ji, post)[1])
        roleChecks(ji).damage:Click()
        assert.is_true(post:IsEnabled())
        assert.are.equal("Lists you on the OpenGroup network and in the game's Group Finder.", tooltipOf(ji, post)[1])
    end)

    it("offers at most three activities", function()
        local _, ji = setup()
        button(ji, "My listing"):Click()
        for _, name in ipairs({ "Blackrock Depths", "Lower Blackrock Spire", "Dire Maul (East)" }) do
            chooseActivity(ji, "Dungeons", name)
        end

        local entry = FakeUI.entry(FakeUI.menu(activityDropdown(ji)), "Dungeons", "Dire Maul (West)")
        assert.is_false(entry.enabled)
        assert.are.same({ "Up to three activities." }, FakeUI.entryTooltip(entry))
        assert.are.equal("Blackrock Depths, Lower Blackrock Spire, Dire Maul (East)", activityDropdown(ji).text)
    end)

    it("counts letters and keeps title and note to OpenGroup's limits", function()
        local _, ji = setup()
        button(ji, "My listing"):Click()
        local title, note = boxes(ji)

        title:type("Healer LF BRD")
        note:type(string.rep("x", 70))

        assert.are.equal("13/40", title.counter.text)
        assert.are.equal("60/60", note.counter.text)
    end)

    it("says where the note shows", function()
        local _, ji = setup()
        button(ji, "My listing"):Click()

        local help
        for _, widget in ipairs(ji.ui.created) do
            if widget.normalTexture == Panel.HELP_ICON then
                help = widget
            end
        end

        local tooltip = tooltipOf(ji, help)
        assert.are.same(Panel.NOTE_HELP, { tooltip[1], tooltip[2], tooltip[3] })
    end)

    it("posts to OpenGroup and the game's Group Finder, then shows what is listed above the list", function()
        local world, ji, bo = setup()
        fillSolo(ji)

        button(ji, "Post"):Click()
        world.advance(1)
        ji.globals.SlashCmdList.PARTYFORGE("")
        ji.globals.SlashCmdList.PARTYFORGE("")

        local listing = bo.api().Discovery.get("opengroup:Ji Unit")
        assert.are.equal("No rush, know the place", listing.note.text)
        assert.are.equal("CreateListing", ji.options.finder.calls[#ji.options.finder.calls].kind)
        assert.is_true(list(ji):IsShown())
        local text = ""
        for _, widget in ipairs(ji.ui.created) do
            if widget.kind == "FontString" and widget.parent == strip(ji) then
                text = widget.text
            end
        end
        assert.is_truthy(text:find("Healer LF BRD", 1, true))
        assert.is_truthy(text:find("OpenGroup: sent to 1 user, 1s ago", 1, true))
        assert.is_truthy(text:find("Group Finder: listed", 1, true))
        assert.is_true(strip(ji):IsShown())
        assert.are.equal(-(90 + Panel.STRIP_HEIGHT), list(ji).points[1][5])
    end)

    it("reopens with what was posted and delists from both", function()
        local world, ji, bo = setup()
        fillSolo(ji)
        button(ji, "Post"):Click()
        world.advance(1)

        button(ji, "Edit"):Click()
        local title = boxes(ji)
        assert.are.equal("Healer LF BRD", title:GetText())
        assert.are.equal("Blackrock Depths", activityDropdown(ji).text)
        assert.is_true(roleChecks(ji).healer:GetChecked())
        assert.are.equal("Update", button(ji, "Update").text)
        button(ji, "Cancel"):Click()

        button(ji, "Delist"):Click()
        world.advance(1)
        ji.globals.SlashCmdList.PARTYFORGE("")
        ji.globals.SlashCmdList.PARTYFORGE("")

        assert.is_nil(bo.api().Discovery.get("opengroup:Ji Unit"))
        assert.are.equal("RemoveListing", ji.options.finder.calls[#ji.options.finder.calls].kind)
        assert.is_false(strip(ji):IsShown())
        assert.are.equal(-90, list(ji).points[1][5])
    end)

    it("lists a group without a roles choice", function()
        local _, ji = setup({ groupSize = 3, party = { { class = "WARRIOR", role = "TANK" }, { class = "MAGE" } } })

        button(ji, "My listing"):Click()

        assert.is_false(roleChecks(ji).tank.parent:IsShown())
        local heading
        for _, widget in ipairs(ji.ui.created) do
            if widget.kind == "FontString" and widget.text == "Recruiting for your group (3/5)" then
                heading = widget
            end
        end
        assert.is_not_nil(heading)
        chooseActivity(ji, "Dungeons", "Blackrock Depths")
        assert.is_true(button(ji, "Post"):IsEnabled())
    end)

    it("leaves posting to OpenGroup when it is installed", function()
        local _, ji = setup({ openGroupLoaded = true })
        fillSolo(ji)

        assert.is_false(button(ji, "Post"):IsEnabled())
        assert.are.equal(
            "OpenGroup is installed: post your listing in OpenGroup.",
            tooltipOf(ji, button(ji, "Post"))[1]
        )
    end)
end)

describe("Listing activities", function()
    local catalog = ns.Catalog.new(ns.ActivitySource.read(ns.Access.new({ C_LFGList = FakeCatalog.lfgList() })))

    it("takes up to three from one category; another category starts over", function()
        local draft = Panel.emptyDraft()
        for _, id in ipairs({ 811, 812, 813, 814 }) do
            Panel.toggleActivity(draft, id, catalog)
        end
        assert.are.same({ 811, 812, 813 }, draft.activities)
        assert.is_false(Panel.canAddActivity(draft, 814, catalog))
        assert.is_true(Panel.canAddActivity(draft, 838, catalog))

        Panel.toggleActivity(draft, 812, catalog)
        assert.are.same({ 811, 813 }, draft.activities)
        Panel.toggleActivity(draft, 838, catalog)
        assert.are.same({ 838 }, draft.activities)
        assert.are.equal("Onyxia's Lair", Panel.activitiesText(draft.activities, catalog))
    end)

    it("keeps only valid saved drafts", function()
        local draft = Panel.copyDraft({ activities = { 811, "x", 812, 813, 814 }, title = 4, roles = { tank = true } })
        assert.are.same({ activities = { 811, 812, 813 }, title = "", note = "", roles = { tank = true } }, draft)
        assert.are.same(Panel.emptyDraft(), Panel.copyDraft("bad"))
    end)
end)
