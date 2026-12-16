local GameWorld = require("support.game_world")
local FakeCatalog = require("support.fake_catalog")
local FakeUI = require("support.fake_ui")

local DEADMINES, ULDAMAN, UBRS = 799, 807, 837
local ROLES = {
    tank = { tank = true, healer = false, damage = false },
    hybrid = { tank = true, healer = false, damage = true },
    dps = { tank = false, healer = false, damage = true },
}

-- Ji (level 25, can tank or deal damage) has the window open on the Dungeon Finder tab.
local function setup()
    local world = GameWorld.new()
    local ji = world.client({
        first = "Ji",
        surname = "Unit",
        level = 25,
        classRoles = ROLES.hybrid,
        lfgList = FakeCatalog.lfgList(),
        ui = true,
    })
    local bo = world.client({
        first = "Bo",
        surname = "Dax",
        guild = "Forge",
        classRoles = ROLES.tank,
        lfgList = FakeCatalog.lfgList(),
    })
    ji.options.guild = "Forge"
    world.loginAll()
    ji.globals.SlashCmdList.PARTYFORGE("")
    ji.globals.PartyForgeBrowserFrameTab3:Click()
    return world, ji, bo
end

local function button(client, text)
    return client.ui.find("UIPanelButtonTemplate", text)
end

local function dungeonList(client)
    for _, box in ipairs(client.ui.all("WowScrollBoxList")) do
        local first = box.rowFrames and box.rowFrames[1]
        if first and first.check and first.check.activityID then
            return box
        end
    end
end

local function shownDungeons(client)
    local ids = {}
    for _, row in ipairs(dungeonList(client).rowFrames) do
        ids[row.check.activityID] = row.name.text
    end
    return ids
end

local function dungeonCheck(client, id)
    for _, row in ipairs(dungeonList(client).rowFrames) do
        if row.check.activityID == id then
            return row.check
        end
    end
end

local function roleCheck(client, role)
    for _, check in ipairs(client.ui.all("UICheckButtonTemplate")) do
        if check.role == role and check:IsVisible() then
            return check
        end
    end
end

local function showDropdown(client)
    for _, dropdown in ipairs(client.ui.all("WowStyle1DropdownTemplate")) do
        if dropdown.text and (dropdown.text:find("For your level", 1, true) or dropdown.text == "All dungeons") then
            return dropdown
        end
    end
end

local function hasText(client, wanted)
    for _, widget in ipairs(client.ui.created) do
        if widget.kind == "FontString" and widget.text and widget.text:find(wanted, 1, true) then
            if widget:IsVisible() then
                return true
            end
        end
    end
    return false
end

describe("Dungeon Finder tab", function()
    it("lists the five-player dungeons for the player's level, or all of them", function()
        local _, ji = setup()

        assert.are.equal("For your level (25)", showDropdown(ji).text)
        local shown = shownDungeons(ji)
        assert.are.equal("Deadmines", shown[DEADMINES])
        assert.is_nil(shown[ULDAMAN])

        FakeUI.choose(FakeUI.entry(FakeUI.menu(showDropdown(ji)), "All dungeons"))

        shown = shownDungeons(ji)
        assert.are.equal("Uldaman", shown[ULDAMAN])
        assert.is_nil(shown[UBRS])
        assert.is_true(ji.ns.Boot.saved("browser").queue.showAll)
    end)

    it("greys out roles the class can't play and needs a role and a dungeon to join", function()
        local _, ji = setup()

        assert.is_false(roleCheck(ji, "healer"):IsEnabled())
        assert.is_false(button(ji, "Join Queue"):IsEnabled())
        roleCheck(ji, "tank"):Click()
        assert.is_false(button(ji, "Join Queue"):IsEnabled())
        dungeonCheck(ji, DEADMINES):Click()

        assert.is_true(button(ji, "Join Queue"):IsEnabled())
        assert.is_true(hasText(ji, "1 dungeon"))
    end)

    it("joins the queue and shows what for, as what, how long and who else is queued", function()
        local world, ji, bo = setup()
        bo.api().Queue.join({ DEADMINES })
        world.advance(2)

        roleCheck(ji, "tank"):Click()
        roleCheck(ji, "damage"):Click()
        dungeonCheck(ji, DEADMINES):Click()
        button(ji, "Join Queue"):Click()
        world.advance(65)

        local status = ji.api().Queue.status()
        assert.is_true(status.queued)
        assert.are.same({ tank = true, dps = true }, status.roles)
        assert.is_true(hasText(ji, "In the queue: Deadmines"))
        assert.is_true(hasText(ji, "As: Tank, Damage"))
        assert.is_true(hasText(ji, "Waiting 1:05"))
        assert.is_true(hasText(ji, "1 Tank · 0 Healer · 0 Damage"))

        button(ji, "Leave Queue"):Click()

        assert.is_false(ji.api().Queue.status().queued)
        assert.is_true(button(ji, "Join Queue"):IsVisible())
    end)
    it("doesn't count saved roles the class can't play or dungeons the queue doesn't take", function()
        local _, ji = setup()
        ji.ns.Boot.saved("browser").queue = { roles = { healer = true }, activities = { [UBRS] = true } }
        ji.globals.PartyForgeBrowserFrameTab1:Click()
        ji.globals.PartyForgeBrowserFrameTab3:Click()

        assert.is_true(hasText(ji, "0 dungeons"))
        dungeonCheck(ji, DEADMINES):Click()
        assert.is_true(hasText(ji, "1 dungeon"))
        assert.is_false(button(ji, "Join Queue"):IsEnabled())
    end)
end)
