-- A simulated game for PartyForge clients: shared clock and timers, frames and events, and an
-- addon-message network that routes whispers and guild/party broadcasts between clients.
local loader = require("support.addon_loader")
local FakeUI = require("support.fake_ui")
local FakeSettings = require("support.fake_settings")

local GameWorld = {}

local NOT_FOUND = "No player named '%s' is currently playing."

local function short(name)
    return name and (name:match("^([^%-]+)") or name)
end

local function newFrame(client)
    local frame = { events = {}, client = client }
    function frame.RegisterEvent(self, event)
        self.events[event] = true
    end
    function frame.UnregisterEvent(self, event)
        self.events[event] = nil
    end
    function frame.SetScript(self, _, handler)
        self.onEvent = handler
    end
    client.frames[#client.frames + 1] = frame
    return frame
end

-- party1.. from options.party; groupSize stays whatever the test set.
local function partyMember(options, unit)
    local index = type(unit) == "string" and tonumber(unit:match("^party(%d)$"))
    return index and (options.party or {})[index] or nil
end

-- The game's own listing calls on a client's C_LFGList, answering through events as the game does.
local function installFinder(world, client, lfgList, finder)
    finder.calls, finder.active, finder.roles = {}, false, { tank = false, healer = false, dps = false }
    local function answer(event, ...)
        local args = { ... }
        world.schedule(0.2, function()
            client.fire(event, unpack(args))
        end)
    end
    local function listing(kind)
        return function(data)
            finder.calls[#finder.calls + 1] = { kind = kind, data = data }
            if finder.refuse then
                answer("ADDON_ACTION_BLOCKED", "PartyForge", "C_LFGList." .. kind .. "()")
                return
            end
            finder.active = kind ~= "RemoveListing"
            finder.data = finder.active and data or nil
            answer("LFG_LIST_ACTIVE_ENTRY_UPDATE")
        end
    end
    lfgList.CreateListing = listing("CreateListing")
    lfgList.UpdateListing = listing("UpdateListing")
    lfgList.RemoveListing = listing("RemoveListing")
    lfgList.HasActiveEntryInfo = function()
        return finder.active
    end
    return {
        GetRoles = function()
            return finder.roles
        end,
        SetRoles = function(roles)
            finder.calls[#finder.calls + 1] = { kind = "SetRoles", data = roles }
            finder.roles = roles
            return true
        end,
    }
end

-- Forever's talent API for one active spec group whose talent tree has the given groups
-- ({ { displayName, pointsSpent }, ... }).
function GameWorld.talents(trees)
    local CONFIG, TREE = 70, 700
    return {
        C_SpecializationInfo = {
            GetActiveSpecGroup = function()
                return 1
            end,
            GetCombatConfigIDForSpecGroup = function(group)
                return group == 1 and CONFIG or nil
            end,
        },
        C_Traits = {
            GetConfigInfo = function(configID)
                return configID == CONFIG and { ID = CONFIG, treeIDs = { TREE } } or nil
            end,
            GetGroupDisplayInfoByTreeID = function(treeID)
                local groups = {}
                for index, tree in ipairs(treeID == TREE and trees or {}) do
                    groups[index] = { groupID = 10 + index, treeID = TREE, orderIndex = index, displayName = tree[1] }
                end
                return groups
            end,
            GetGroupCurrencyInfo = function(configID, groupIDs)
                local infos = {}
                for _, groupID in ipairs(configID == CONFIG and groupIDs or {}) do
                    local tree = trees[groupID - 10]
                    infos[#infos + 1] = { traitNodeGroupID = groupID, currencyInfos = { { spent = tree[2] } } }
                end
                return infos
            end,
        },
    }
end

function GameWorld.new()
    -- channelsDeliver = false: addon messages sent on custom channels report success but reach no one.
    local world = { clock = 1000, timers = {}, clients = {}, external = {}, log = {}, channelsDeliver = true }

    local function schedule(seconds, callback, interval)
        world.timers[#world.timers + 1] = { at = world.clock + seconds, callback = callback, interval = interval }
    end
    world.schedule = schedule

    function world.advance(seconds)
        local target = world.clock + seconds
        while true do
            local nextTimer
            for _, timer in ipairs(world.timers) do
                if timer.at <= target and (not nextTimer or timer.at < nextTimer.at) then
                    nextTimer = timer
                end
            end
            if not nextTimer then
                break
            end
            world.clock = nextTimer.at
            if nextTimer.interval then
                nextTimer.at = nextTimer.at + nextTimer.interval
            else
                for index, timer in ipairs(world.timers) do
                    if timer == nextTimer then
                        table.remove(world.timers, index)
                        break
                    end
                end
            end
            nextTimer.callback()
        end
        world.clock = target
    end

    function world.find(name)
        for _, client in ipairs(world.clients) do
            if short(client.fullName) == short(name) then
                return client
            end
        end
        return nil
    end

    local function deliver(client, prefix, message, distribution, sender)
        if client.prefixes[prefix] then
            client.fire("CHAT_MSG_ADDON", prefix, message, distribution, sender)
        end
    end

    local function route(from, prefix, message, distribution, target)
        world.log[#world.log + 1] =
            { from = from.fullName, to = target, distribution = distribution, message = message }
        if distribution == "WHISPER" then
            local client = world.find(target)
            if client then
                deliver(client, prefix, message, "WHISPER", from.fullName)
            elseif world.external[short(target)] then
                world.external[short(target)](message, from.fullName, from)
            else
                schedule(0.1, function()
                    from.system(NOT_FOUND:format(short(target)))
                end)
            end
            return
        end
        if distribution == "CHANNEL" then
            local channel = from.channelByIndex[target]
            for _, client in ipairs(world.clients) do
                if channel and world.channelsDeliver and client.joined[channel] then
                    deliver(client, prefix, message, "CHANNEL", from.fullName)
                end
            end
            return
        end
        for _, client in ipairs(world.clients) do
            if client ~= from then
                local reached = (distribution == "GUILD" and client.guild and client.guild == from.guild)
                    or (
                        (distribution == "PARTY" or distribution == "RAID")
                        and client.group
                        and client.group == from.group
                    )
                if reached then
                    deliver(client, prefix, message, distribution, from.fullName)
                end
            end
        end
    end

    -- options: first, surname, level, faction, guild, group, groupSize, raid, channels,
    -- savedVariables, openGroupLoaded, friends, ignored, secrets, sendResult,
    -- units ({ [token] = { first, surname, faction, isPlayer } }), inInstance, inCombat, who (names),
    -- guids ({ [guid] = classFile }),
    -- lfgList (a C_LFGList table), ui (true: the frame API for windows, see FakeUI),
    -- globals (extra globals, such as other addons),
    -- class (the player's class file, PRIEST unless given), role (TANK, HEALER, DAMAGER or NONE),
    -- classRoles ({ tank, healer, damage }: what UnitGetAvailableRoles returns; nothing when absent),
    -- leader (false: another member leads), party ({ { class, level, role } } for party1..),
    -- finder (the game's own listing calls: { refuse = true } makes the game refuse them)
    -- spec ({ { treeName, pointsSpent }, ... }: the active talent config's trees; no talent API when nil)
    -- channelJoin (false: joining custom channels fails)
    -- Options are read live, so a test can change them after login.
    function world.client(options)
        local client = {
            fullName = options.first .. " " .. options.surname,
            guild = options.guild,
            group = options.group,
            frames = {},
            prefixes = {},
            filters = {},
            hidden = {},
            shown = {},
            printed = {},
            joined = {},
            channelByIndex = {},
            chatWindows = {},
        }
        for index = 1, 2 do
            client.chatWindows[index] = {
                removed = {},
                RemoveChannel = function(self, name)
                    self.removed[#self.removed + 1] = name
                end,
            }
        end
        local secrets = options.secrets or {}
        local globals = loader.partyForgeGlobals({
            PartyForgeDB = options.savedVariables,
            CreateFrame = function()
                return newFrame(client)
            end,
            time = function()
                return math.floor(world.clock)
            end,
            GetTime = function()
                return world.clock
            end,
            issecretvalue = function(value)
                return secrets[value] == true
            end,
            ERR_CHAT_PLAYER_NOT_FOUND_S = NOT_FOUND,
            C_Timer = {
                After = function(seconds, callback)
                    schedule(seconds, callback)
                end,
                NewTicker = function(seconds, callback)
                    schedule(seconds, callback, seconds)
                end,
            },
            C_AddOns = {
                GetAddOnMetadata = function()
                    return "0.0.0-dev"
                end,
                IsAddOnLoaded = function(name)
                    return name == "OpenGroup" and options.openGroupLoaded == true
                end,
            },
            C_ChatInfo = {
                IsAddonMessagePrefixRegistered = function(prefix)
                    return client.prefixes[prefix] == true
                end,
                RegisterAddonMessagePrefix = function(prefix)
                    client.prefixes[prefix] = true
                    return 0
                end,
                SendAddonMessage = function(prefix, message, distribution, target)
                    route(client, prefix, message, distribution, target)
                    return options.sendResult or 0
                end,
            },
            C_LFGList = options.lfgList,
            ChatFrameUtil = {
                AddMessageEventFilter = function(event, callback)
                    client.filters[event] = client.filters[event] or {}
                    table.insert(client.filters[event], callback)
                end,
            },
            UnitName = function(unit)
                if unit == "player" then
                    return options.first, options.surname
                end
                local other = (options.units or {})[unit]
                if other then
                    return other.first, other.surname
                end
                return nil
            end,
            UnitLevel = function(unit)
                local member = unit ~= "player" and partyMember(options, unit)
                if member then
                    return member.level or 60
                end
                return options.level or 60
            end,
            UnitClass = function(unit)
                local member = unit ~= "player" and partyMember(options, unit)
                local class = member and member.class or options.class or "PRIEST"
                return class:sub(1, 1) .. class:sub(2):lower(), class, 1
            end,
            UnitExists = function(unit)
                return unit == "player" or partyMember(options, unit) ~= nil
            end,
            UnitGroupRolesAssigned = function(unit)
                local member = unit ~= "player" and partyMember(options, unit)
                if member then
                    return member.role or "NONE"
                end
                return options.role or "NONE"
            end,
            UnitIsGroupLeader = function()
                return options.leader ~= false
            end,
            C_SpecializationInfo = options.spec and GameWorld.talents(options.spec).C_SpecializationInfo,
            C_Traits = options.spec and GameWorld.talents(options.spec).C_Traits,
            UnitInParty = function(name)
                for _, member in ipairs(options.party or {}) do
                    if member.name == name then
                        return true
                    end
                end
                return false
            end,
            print = function(text)
                client.printed[#client.printed + 1] = text
            end,
            UnitGetAvailableRoles = function()
                local roles = options.classRoles
                if roles then
                    return roles.tank, roles.healer, roles.damage
                end
            end,
            GetPlayerInfoByGUID = function(guid)
                local classFile = (options.guids or {})[guid]
                if classFile then
                    return classFile:lower(), classFile
                end
                return nil
            end,
            UnitFactionGroup = function(unit)
                local other = (options.units or {})[unit]
                if other then
                    return other.faction or "Horde"
                end
                return options.faction or "Horde"
            end,
            UnitIsPlayer = function(unit)
                local other = (options.units or {})[unit]
                return unit == "player" or (other ~= nil and other.isPlayer ~= false)
            end,
            UnitIsUnit = function(a, b)
                return a == b
            end,
            IsInInstance = function()
                return options.inInstance == true
            end,
            InCombatLockdown = function()
                return options.inCombat == true
            end,
            GetChannelList = function()
                return unpack(options.channels or { 1, "General - Orgrimmar 47", false, 2, "Trade 47", false })
            end,
            GetChannelName = function(name)
                local index = type(name) == "string" and client.joined[name]
                if index then
                    return index, name
                end
                return 0, nil
            end,
            JoinTemporaryChannel = function(name)
                if options.channelJoin ~= false and not client.joined[name] then
                    local index = 5
                    while client.channelByIndex[index] do
                        index = index + 1
                    end
                    client.joined[name], client.channelByIndex[index] = index, name
                end
            end,
            LeaveChannelByName = function(name)
                local index = client.joined[name]
                if index then
                    client.joined[name], client.channelByIndex[index] = nil, nil
                end
            end,
            NUM_CHAT_WINDOWS = 2,
            ChatFrame1 = client.chatWindows[1],
            ChatFrame2 = client.chatWindows[2],
            GetNumGroupMembers = function()
                return options.groupSize or 0
            end,
            IsInRaid = function()
                return options.raid == true
            end,
            IsInGuild = function()
                return options.guild ~= nil
            end,
            C_FriendList = {
                GetNumFriends = function()
                    return #(options.friends or {})
                end,
                GetFriendInfoByIndex = function(index)
                    return { name = options.friends[index], connected = true }
                end,
                IsIgnored = function(name)
                    return (options.ignored or {})[name] == true
                end,
                GetNumWhoResults = function()
                    return #(options.who or {}), #(options.who or {})
                end,
                GetWhoInfo = function(index)
                    return { fullName = options.who[index] }
                end,
            },
        })
        if options.finder then
            globals.C_LFGList = globals.C_LFGList or {}
            globals.C_LFGListRoles = installFinder(world, client, globals.C_LFGList, options.finder)
        end
        client.settings = FakeSettings.install(globals)
        for key, value in pairs(options.globals or {}) do
            globals[key] = value
        end
        if options.ui then
            client.ui = FakeUI.install(globals, function()
                return newFrame(client)
            end)
        end
        globals._G = globals
        client.globals = globals
        client.ns, client.env = loader.load("PartyForge", globals)
        client.options = options

        function client.fire(event, ...)
            for _, frame in ipairs(client.frames) do
                if frame.events[event] then
                    frame.onEvent(frame, event, ...)
                end
            end
        end

        function client.system(text)
            for _, filter in ipairs(client.filters.CHAT_MSG_SYSTEM or {}) do
                if filter(nil, "CHAT_MSG_SYSTEM", text) then
                    client.hidden[#client.hidden + 1] = text
                    return
                end
            end
            client.shown[#client.shown + 1] = text
        end

        function client.db()
            return client.env.PartyForgeDB
        end

        function client.api()
            return client.env.PartyForge
        end

        world.clients[#world.clients + 1] = client
        return client
    end

    function world.loginAll()
        for _, client in ipairs(world.clients) do
            client.fire("PLAYER_LOGIN")
        end
    end

    function world.sentBy(name, distribution)
        local out = {}
        for _, entry in ipairs(world.log) do
            if entry.from == name and (not distribution or entry.distribution == distribution) then
                out[#out + 1] = entry
            end
        end
        return out
    end

    return world
end

return GameWorld
