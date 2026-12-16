local GameWorld = require("support.game_world")
local FakeCatalog = require("support.fake_catalog")

local DEADMINES = 799
local ROLES = {
    tank = { tank = true, healer = false, damage = false },
    healer = { tank = false, healer = true, damage = false },
    dps = { tank = false, healer = false, damage = true },
}
local ORDER = {
    { "Ta", "Nk", ROLES.tank },
    { "He", "Al", ROLES.healer },
    { "Da", "One", ROLES.dps },
    { "Da", "Two", ROLES.dps },
    { "Da", "Three", ROLES.dps },
}

-- Five PartyForge users queue for Deadmines a second apart, so Ta Nk has waited longest.
local function five(world)
    local clients = {}
    for index, spec in ipairs(ORDER) do
        local client
        local alerts = { sounds = {}, flashes = 0 }
        client = world.client({
            first = spec[1],
            surname = spec[2],
            classRoles = spec[3],
            lfgList = FakeCatalog.lfgList(),
            ui = true,
            globals = {
                SOUNDKIT = { READY_CHECK = 8960 },
                PlaySound = function(sound, channel)
                    alerts.sounds[#alerts.sounds + 1] = { sound, channel }
                end,
                FlashClientIcon = function()
                    alerts.flashes = alerts.flashes + 1
                end,
            },
        })
        client.alerts = alerts
        clients[index] = client
    end
    world.loginAll()
    for _, client in ipairs(clients) do
        client.api().Queue.join({ DEADMINES })
        world.advance(1)
    end
    world.advance(2)
    return clients
end

local function dialog(client)
    return client.globals.PartyForgeReadyDialog
end

local function button(client, text)
    for _, found in ipairs(client.ui.all("UIPanelButtonTemplate")) do
        if found.parent == dialog(client) and found.text == text then
            return found
        end
    end
end

local function shown(client, text)
    local found = button(client, text)
    return found ~= nil and found:IsShown()
end

local function bar(client)
    for _, widget in ipairs(client.ui.created) do
        if widget.kind == "StatusBar" and widget.parent == dialog(client) then
            return widget
        end
    end
end

local function texts(client)
    local out = {}
    for _, widget in ipairs(client.ui.created) do
        local parent = widget.parent
        if
            (parent == dialog(client) or parent == bar(client))
            and widget.kind == "FontString"
            and widget.text ~= nil
        then
            out[#out + 1] = widget.text
        end
    end
    return out
end

local function hasText(client, wanted)
    for _, text in ipairs(texts(client)) do
        if text:find(wanted, 1, true) then
            return true
        end
    end
    return false
end

local function joinParty(clients)
    for _, client in ipairs(clients) do
        local units, party = {}, {}
        for _, other in ipairs(clients) do
            if other ~= client then
                local first, surname = other.fullName:match("^(%S+) (%S+)$")
                units["party" .. (#party + 1)] = { first = first, surname = surname }
                party[#party + 1] = { name = other.fullName }
            end
        end
        client.options.units, client.options.party, client.options.groupSize = units, party, 5
    end
    for _, client in ipairs(clients) do
        client.fire("GROUP_ROSTER_UPDATE")
    end
end

describe("Ready prompt", function()
    it("appears centred with the dungeon, role and group, and alerts once", function()
        local world = GameWorld.new()
        local clients = five(world)
        local he = clients[2]

        assert.is_true(dialog(he):IsShown())
        assert.are.same({ "CENTER", he.globals.UIParent }, { dialog(he).points[1][1], dialog(he).points[1][2] })
        assert.are.same({ { 8960, "Master" } }, he.alerts.sounds)
        assert.are.equal(1, he.alerts.flashes)
        assert.is_true(hasText(he, "Deadmines"))
        assert.is_true(hasText(he, "Your role: |A:groupfinder-icon-role-large-heal:16:16|a Healer"))
        assert.is_true(hasText(he, "Da Three"))
        assert.is_true(hasText(he, "Deciding..."))
        assert.is_true(shown(he, "Join") and shown(he, "Decline"))
        assert.is_false(dialog(he).CloseButton:IsShown())

        world.advance(10)
        assert.are.equal(1, #he.alerts.sounds)
        assert.is_true(bar(he):IsShown())
        assert.are.equal(60, bar(he).maxValue)
        assert.are.equal(48.5, bar(he).value)
        assert.is_true(hasText(he, "0:49"))
    end)

    it("uses the player's role names", function()
        local world = GameWorld.new()
        local clients = five(world)
        clients[3].ns.Boot.preferences():setRoleName("damage", "DPS")
        world.advance(1)

        assert.is_true(hasText(clients[3], "Your role: |A:groupfinder-icon-role-large-dps:16:16|a DPS"))
    end)

    it("waits for the others after Join and shows who has joined", function()
        local world = GameWorld.new()
        local clients = five(world)

        button(clients[2], "Join"):Click()
        world.advance(5)

        assert.is_true(hasText(clients[2], "Waiting for the others to join..."))
        assert.is_false(shown(clients[2], "Join") or shown(clients[2], "Decline"))
        assert.is_false(bar(clients[2]):IsShown())
        assert.is_true(hasText(clients[4], "Joined"))
    end)

    it("closes and leaves the queue on Decline", function()
        local world = GameWorld.new()
        local clients = five(world)

        button(clients[4], "Decline"):Click()

        assert.is_false(dialog(clients[4]):IsShown())
        assert.is_false(clients[4].api().Queue.status().queued)
    end)

    it("lets the leader invite everyone, then says the group is complete", function()
        local world = GameWorld.new()
        local clients = five(world)
        for index = 5, 1, -1 do
            button(clients[index], "Join"):Click()
            world.advance(1)
        end
        world.advance(5)

        assert.is_true(shown(clients[1], "Invite 4 players"))
        assert.is_true(hasText(clients[1], "You lead this group"))
        assert.is_false(shown(clients[2], "Invite 4 players"))
        assert.is_true(hasText(clients[2], "Ta Nk will invite you: accept the game's party invite."))
        assert.is_true(hasText(clients[2], "Not in your party yet: Ta Nk, Da One, Da Two, Da Three"))
        assert.is_true(dialog(clients[2]).CloseButton:IsShown())

        button(clients[1], "Invite 4 players"):Click()
        assert.are.same({ "He Al", "Da One", "Da Two", "Da Three" }, clients[1].ui.invites)

        joinParty(clients)
        world.advance(1)
        assert.is_true(hasText(clients[3], "Your group is complete."))
        button(clients[3], "Close"):Click()
        assert.is_false(dialog(clients[3]):IsShown())
        assert.is_true(dialog(clients[2]):IsShown())
    end)
end)
