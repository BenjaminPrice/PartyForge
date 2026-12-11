local loader = require("support.addon_loader")
local secret = require("support.secret")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Access, Player, Shard, Social = ns.Access, ns.Player, ns.Shard, ns.Social

local function readerFor(env, secrets)
    return Access.new(secret.env(secrets or {}, env))
end

describe("Shard", function()
    it("reads the number after a world channel name", function()
        assert.are.equal(47, Shard.fromChannelName("Trade 47"))
        assert.are.equal(12, Shard.fromChannelName("2. LookingForGroup 12"))
        assert.are.equal(3, Shard.fromChannelName("General - Elwynn Forest 3"))
        assert.is_nil(Shard.fromChannelName("MyGuildChannel 5"))
        assert.is_nil(Shard.fromChannelName("Trade"))
        assert.is_nil(Shard.fromChannelName("Trade 0"))
        assert.is_nil(Shard.fromChannelName("Trade 100000"))
        assert.is_nil(Shard.fromChannelName(nil))
    end)

    it("prefers the channel list", function()
        local reader = readerFor({
            GetChannelList = function()
                return 1, "General - Elwynn Forest 47", false, 2, "Trade 47", false
            end,
        })

        assert.are.equal(47, Shard.read(reader, 9))
    end)

    it("falls back to channel slots, including the instance id", function()
        local reader = readerFor({
            GetChannelList = function()
                return 1, "Custom", false
            end,
            GetChannelName = function(slot)
                if slot == 2 then
                    return 2, "Trade", 31
                end
                return 0, nil
            end,
        })

        assert.are.equal(31, Shard.read(reader))
    end)

    it("uses the number seen in chat, then 0, when channels are unreadable", function()
        local hidden = secret.new()
        local reader = readerFor({
            GetChannelList = function()
                return 1, hidden, false
            end,
            GetChannelName = function()
                return 1, hidden, 4
            end,
        }, { [hidden] = true })

        assert.are.equal(8, Shard.read(reader, 8))
        assert.are.equal(0, Shard.read(reader))
    end)
end)

describe("Player", function()
    it("joins the two parts of a Forever name", function()
        local reader = readerFor({
            UnitName = function()
                return "Ji", "Unit"
            end,
        })

        assert.are.equal("Ji Unit", Player.unitName(reader, "player"))
    end)

    it("keeps a name that already has both parts", function()
        local reader = readerFor({
            UnitName = function()
                return "Ji Unit", nil
            end,
        })

        assert.are.equal("Ji Unit", Player.unitName(reader, "player"))
    end)

    it("returns nil for unreadable names", function()
        local hidden = secret.new()
        local reader = readerFor({
            UnitName = function()
                return hidden
            end,
        }, { [hidden] = true })

        assert.is_nil(Player.unitName(reader, "mouseover"))
    end)

    it("strips a realm suffix", function()
        assert.are.equal("Ji Unit", Player.short("Ji Unit-Forever"))
        assert.are.equal("Ji Unit", Player.short("Ji Unit"))
        assert.is_nil(Player.short(nil))
    end)

    it("reads level and faction with safe defaults", function()
        local reader = readerFor({
            UnitLevel = function()
                return 42
            end,
            UnitFactionGroup = function()
                return "Horde"
            end,
        })
        assert.are.equal(42, Player.level(reader))
        assert.are.equal("Horde", Player.faction(reader))

        local empty = readerFor({})
        assert.are.equal(0, Player.level(empty))
        assert.is_nil(Player.faction(empty))
    end)
end)

describe("Social", function()
    local function friendsEnv(overrides)
        local env = {
            WOW_PROJECT_ID = 1,
            C_FriendList = {
                GetNumFriends = function()
                    return 3
                end,
                GetFriendInfoByIndex = function(index)
                    return ({
                        { name = "Online Friend", connected = true },
                        { name = "Offline Friend", connected = false },
                        { name = "", connected = true },
                    })[index]
                end,
                IsIgnored = function(name)
                    return name == "Pest"
                end,
            },
            BNGetNumFriends = function()
                return 4
            end,
            C_BattleNet = {
                GetFriendAccountInfo = function(index)
                    local games = {
                        {
                            isOnline = true,
                            clientProgram = "WoW",
                            characterName = "Bnet Pal",
                            realmName = "Forever One",
                            factionName = "Horde",
                            wowProjectID = 1,
                        },
                        {
                            isOnline = true,
                            clientProgram = "WoW",
                            characterName = "Enemy",
                            factionName = "Alliance",
                            wowProjectID = 1,
                        },
                        {
                            isOnline = true,
                            clientProgram = "WoW",
                            characterName = "Retail",
                            factionName = "Horde",
                            wowProjectID = 2,
                        },
                        { isOnline = true, clientProgram = "App" },
                    }
                    return { gameAccountInfo = games[index] }
                end,
            },
        }
        for key, value in pairs(overrides or {}) do
            env[key] = value
        end
        return env
    end

    it("lists online friends and same game, same faction Battle.net friends", function()
        local names = Social.onlineFriends(readerFor(friendsEnv()), "Horde")

        assert.are.same({ "Online Friend", "Bnet Pal-ForeverOne" }, names)
    end)

    it("returns nothing when the friend APIs are missing", function()
        assert.are.same({}, Social.onlineFriends(readerFor({}), "Horde"))
    end)

    it("reports ignored players", function()
        local reader = readerFor(friendsEnv())

        assert.is_true(Social.isIgnored(reader, "Pest"))
        assert.is_false(Social.isIgnored(reader, "Friend"))
        assert.is_false(Social.isIgnored(readerFor({}), "Pest"))
    end)
end)

describe("Nearby players", function()
    local function unitEnv(overrides)
        local units = {
            player = { first = "Me", surname = "Self", faction = "Horde", isPlayer = true },
            mouseover = { first = "Ji", surname = "Unit", faction = "Horde", isPlayer = true },
        }
        local env = {
            UnitName = function(unit)
                return units[unit] and units[unit].first, units[unit] and units[unit].surname
            end,
            UnitFactionGroup = function(unit)
                return units[unit] and units[unit].faction
            end,
            UnitIsPlayer = function(unit)
                return units[unit] ~= nil and units[unit].isPlayer
            end,
            UnitIsUnit = function(a, b)
                return a == b
            end,
            IsInInstance = function()
                return false
            end,
        }
        for key, value in pairs(overrides or {}) do
            if units[key] then
                for field, item in pairs(value) do
                    units[key][field] = item
                end
            else
                env[key] = value
            end
        end
        return env
    end

    it("names a real player of our faction outside instances", function()
        assert.are.equal("Ji Unit", Player.nearbyName(readerFor(unitEnv()), "mouseover"))
    end)

    it("skips ourselves, creatures, the other faction and instances", function()
        assert.is_nil(Player.nearbyName(readerFor(unitEnv()), "player"))
        assert.is_nil(Player.nearbyName(readerFor(unitEnv({ mouseover = { isPlayer = false } })), "mouseover"))
        assert.is_nil(Player.nearbyName(readerFor(unitEnv({ mouseover = { faction = "Alliance" } })), "mouseover"))
        local inside = unitEnv({
            IsInInstance = function()
                return true, "party"
            end,
        })
        assert.is_nil(Player.nearbyName(readerFor(inside), "mouseover"))
        assert.is_nil(Player.nearbyName(readerFor(unitEnv()), "nameplate9"))
    end)

    it("skips names it cannot read", function()
        local hidden = secret.new()
        local env = unitEnv({ mouseover = { first = hidden } })

        assert.is_nil(Player.nearbyName(readerFor(env, { [hidden] = true }), "mouseover"))
    end)
end)

describe("Who results", function()
    it("lists readable names from the current /who results, at most fifty", function()
        local hidden = secret.new()
        local reader = readerFor({
            C_FriendList = {
                GetNumWhoResults = function()
                    return 60, 60
                end,
                GetWhoInfo = function(index)
                    if index == 2 then
                        return { fullName = hidden }
                    end
                    if index == 3 then
                        return { fullName = "" }
                    end
                    return { fullName = "Who " .. index }
                end,
            },
        }, { [hidden] = true })

        local names = Social.whoNames(reader)

        assert.are.equal(48, #names)
        assert.are.equal("Who 1", names[1])
        assert.are.equal("Who 4", names[2])
        assert.are.same({}, Social.whoNames(readerFor({})))
    end)
end)
