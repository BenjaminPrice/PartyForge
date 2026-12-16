local _, ns = ...

local Boot = {
    SCHEMA = 1,
    PUMP_INTERVAL = 0.25,
    TICK_INTERVAL = 5,
    MATCH_INTERVAL = 1,
    NEARBY_INTERVAL = 2,
    GREET_DELAY = 10,
    FRIENDS_DELAY = 20,
    SHARD_RECHECK_DELAY = 3,
    OPENGROUP_ADDON = "OpenGroup",
}
ns.Boot = Boot

local Codec = ns.OpenGroupCodec
local Player = ns.Player
local reader = ns.Access.new(_G)
local frame = CreateFrame("Frame")
local node
local listings
local catalog = ns.Catalog.new({})
local discovery
local native
local chat
local relays
local ownPost
local preferences
local playerFaction
local sendQueue
local peerStore
local publisher
local finderListing
local ownListing
local joinAsks
local queueNetwork
local matcher
local active = {}
local started = false
local onStart = {}
local shardSeenInChat
local tokenCounter = 0
local failures = { count = 0 }
local queueListeners = {}

local function readable(...)
    for index = 1, select("#", ...) do
        if reader:isSecret((select(index, ...))) then
            return false
        end
    end
    return true
end

-- A table kept in PartyForgeDB between sessions; a database from another schema starts over.
local function savedSection(name)
    if type(PartyForgeDB) ~= "table" or PartyForgeDB.schema ~= Boot.SCHEMA then
        PartyForgeDB = { schema = Boot.SCHEMA }
    end
    if type(PartyForgeDB[name]) ~= "table" then
        PartyForgeDB[name] = {}
    end
    return PartyForgeDB[name]
end

local function savedPeers(faction)
    local peers = savedSection("peers")
    if type(peers[faction]) ~= "table" then
        peers[faction] = {}
    end
    return peers[faction]
end

-- The known users' table: the saved one while the player wants them remembered, otherwise one that
-- lasts only for the session. Turning remembering off removes every saved list.
local function peerTable(faction)
    if preferences:remembersPeers() then
        return savedPeers(faction)
    end
    PartyForgeDB.peers = nil
    return {}
end

local function isOn(source)
    return preferences ~= nil and preferences:isOn(source)
end

local function sendWhisper(target, message)
    node:noteSent(target)
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, Codec.PREFIX, message, "WHISPER", target)
    if not ok then
        return "error"
    end
    return result
end

local function broadcast(message, distribution)
    pcall(C_ChatInfo.SendAddonMessage, Codec.PREFIX, message, distribution)
end

local function sendAddon(prefix, message, distribution, target)
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, prefix, message, distribution, target)
    if not ok then
        return "error"
    end
    return result
end

local function queueWhisper(target, message)
    node:noteSent(target)
    return sendAddon(ns.QueueCodec.PREFIX, message, "WHISPER", target)
end

local function chatWindows()
    local windows = {}
    for index = 1, tonumber(_G.NUM_CHAT_WINDOWS) or 10 do
        windows[#windows + 1] = _G["ChatFrame" .. index]
    end
    return windows
end

local function groupDistribution()
    if (reader:call(nil, "GetNumGroupMembers").value or 0) <= 1 then
        return nil
    end
    return reader:call(nil, "IsInRaid").value == true and "RAID" or "PARTY"
end

local function newToken()
    tokenCounter = tokenCounter + 1
    return string.format("%x%x", tokenCounter, math.random(0x1000, 0xffff))
end

local missedPattern
local function missedName(text)
    if not missedPattern then
        local format = type(ERR_CHAT_PLAYER_NOT_FOUND_S) == "string" and ERR_CHAT_PLAYER_NOT_FOUND_S
            or "No player named '%s' is currently playing."
        missedPattern = "^" .. format:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$"
    end
    return text:match(missedPattern)
end

local function hideOwnMisses(_, _, text)
    if not node or type(text) ~= "string" then
        return false
    end
    local name = missedName(text)
    return name ~= nil and node:noteMissedWhisper(name)
end

local function addSystemFilter()
    local add = reader:lookup("ChatFrameUtil", "AddMessageEventFilter")
    if add then
        add("CHAT_MSG_SYSTEM", hideOwnMisses)
    end
end

local function registerPrefixes()
    for _, prefix in ipairs({ Codec.PREFIX, ns.QueueCodec.PREFIX }) do
        if reader:call("C_ChatInfo", "IsAddonMessagePrefixRegistered", prefix).value ~= true then
            C_ChatInfo.RegisterAddonMessagePrefix(prefix)
        end
    end
end

local function guarded(action, ...)
    local ok, message = pcall(action, ...)
    if not ok then
        failures.count = failures.count + 1
        failures.last = tostring(message)
    end
end

local function refreshShardSoon()
    guarded(node.refreshShard, node)
    C_Timer.After(Boot.SHARD_RECHECK_DELAY, function()
        guarded(node.refreshShard, node)
    end)
end

local function rebuildCatalog()
    catalog = ns.Catalog.new(ns.ActivitySource.read(reader))
end

local applyPreferences

local function start()
    preferences = ns.Preferences.new(savedSection("settings"))
    ns.RoleNames.use(function(role)
        return preferences:roleName(role)
    end)
    guarded(rebuildCatalog)
    local me = Player.unitName(reader, "player")
    local function isMe(name)
        return me ~= nil and Player.short(name) == Player.short(me)
    end
    local function now()
        return time()
    end
    local function clock()
        return GetTime()
    end
    local function isIgnored(name)
        return ns.Social.isIgnored(reader, Player.short(name))
    end
    local faction = Player.faction(reader) or "Unknown"
    playerFaction = faction

    local queue = ns.SendQueue.new({
        clock = clock,
        send = sendWhisper,
    })
    sendQueue = queue
    discovery = ns.DiscoveryStore.new({
        now = now,
        catalog = function()
            return catalog
        end,
    })
    native = ns.NativeSource.new({
        store = discovery,
        now = now,
        readAll = function()
            return ns.NativeResults.readAll(reader)
        end,
        readOne = function(id)
            return ns.NativeResults.readOne(reader, id)
        end,
    })
    chat = ns.ChatSource.new({
        store = discovery,
        now = now,
        catalog = function()
            return catalog
        end,
        level = function()
            return Player.level(reader)
        end,
    })
    relays = ns.RelaySource.new({ store = discovery, now = now, isMe = isMe, isIgnored = isIgnored })
    peerStore = ns.OpenGroupPeers.new(peerTable(faction), { now = now, short = Player.short, isMe = isMe })
    ownPost = function(author)
        return isMe(author) or isIgnored(author)
    end
    publisher = ns.OpenGroupPublisher.new({
        now = now,
        saved = savedSection("listing"),
        peers = peerStore,
        send = function(name, message)
            return node:send(name, message)
        end,
        silent = function()
            return node:silent()
        end,
        me = function()
            return me
        end,
        shard = function()
            return ns.Shard.read(reader, shardSeenInChat)
        end,
        party = function()
            return ns.Party.read(reader)
        end,
        excluded = isIgnored,
    })
    finderListing = ns.GroupFinderListing.new({ reader = reader, clock = clock })
    local openGroupLoaded = reader:call("C_AddOns", "IsAddOnLoaded", Boot.OPENGROUP_ADDON).value == true
    local fromOpenGroup = ns.OpenGroupSource.callbacks(discovery)
    listings = ns.OpenGroupListings.new({
        now = now,
        onChange = fromOpenGroup.onChange,
        onRemove = fromOpenGroup.onRemove,
    })
    node = ns.OpenGroupNode.new({
        now = now,
        clock = clock,
        queue = queue,
        budget = ns.InboundBudget.new({ clock = clock }),
        peers = peerStore,
        broadcast = broadcast,
        shard = function()
            return ns.Shard.read(reader, shardSeenInChat)
        end,
        level = function()
            return Player.level(reader)
        end,
        clientVersion = "PF-" .. tostring(ns.version),
        isMe = isMe,
        short = Player.short,
        isIgnored = isIgnored,
        inGuild = function()
            return reader:call(nil, "IsInGuild").value == true
        end,
        groupDistribution = groupDistribution,
        inCombat = function()
            return reader:call(nil, "InCombatLockdown").value == true
        end,
        newToken = newToken,
        random = math.random,
        listings = listings,
        own = publisher,
        asks = {
            onAsk = function(_, sender, data)
                joinAsks:onAsk(sender, data)
            end,
        },
        passive = openGroupLoaded,
        digests = {
            onFinderDigest = function(_, reporter, data)
                if isOn("relay") then
                    relays:onFinderDigest(reporter, data)
                end
            end,
            onChatDigest = function(_, reporter, data)
                if isOn("relay") then
                    relays:onChatDigest(reporter, data)
                end
            end,
        },
    })
    node:setEnabled(isOn("opengroup"))
    ownListing = ns.OwnListing.new({
        publisher = publisher,
        finder = finderListing,
        party = function()
            return ns.Party.read(reader)
        end,
        classRoles = function()
            return ns.Party.classRoles(reader)
        end,
        passive = function()
            return openGroupLoaded
        end,
        networkOn = function()
            return isOn("opengroup")
        end,
        inCombat = function()
            return reader:call(nil, "InCombatLockdown").value == true
        end,
        catalog = function()
            return catalog
        end,
    })
    joinAsks = ns.JoinAsks.new({
        now = now,
        send = function(name, message)
            return node:send(name, message)
        end,
        passive = function()
            return openGroupLoaded
        end,
        networkOn = function()
            return isOn("opengroup")
        end,
        me = function()
            local class = reader:call(nil, "UnitClass", "player")
            return {
                classFile = class.status == ns.Access.AVAILABLE and class.values[2] or nil,
                level = Player.level(reader) or 0,
                roles = Boot.myRoles(),
            }
        end,
        solo = function()
            return ns.Party.read(reader).size <= 1
        end,
        groupListed = function()
            local status = publisher:status()
            return status ~= nil and status.kind == "group"
        end,
        inGroup = function(name)
            return reader:call(nil, "UnitInParty", name).value == true
                or reader:call(nil, "UnitInParty", Player.short(name)).value == true
        end,
        invite = function(name)
            reader:call("C_PartyInfo", "InviteUnit", name)
        end,
        notify = function(text)
            reader:call(nil, "print", "|cffff9933PartyForge:|r " .. text)
        end,
        className = function(classFile)
            local names = _G.LOCALIZED_CLASS_NAMES_MALE
            local name = type(names) == "table" and names[classFile]
            return type(name) == "string" and name or nil
        end,
        short = Player.short,
    })
    local queueSends = ns.SendQueue.new({ clock = clock, send = queueWhisper })
    queueNetwork = ns.QueueNetwork.new({
        clock = clock,
        session = ns.QueueSession.new({
            clock = clock,
            newSession = function()
                return string.format("%04x%04x", math.random(0, 0xffff), math.random(0, 0xffff))
            end,
        }),
        board = ns.QueueBoard.new({ clock = clock }),
        budget = ns.InboundBudget.new({ clock = clock }),
        whisper = function(name, message)
            queueSends:enqueue(name, message, ns.SendQueue.SLOW)
        end,
        broadcast = function(message, distribution)
            sendAddon(ns.QueueCodec.PREFIX, message, distribution)
        end,
        channel = ns.QueueChannel.new({ reader = reader, sendAddon = sendAddon, chatWindows = chatWindows }),
        peers = function(max)
            local names = {}
            for _, name in ipairs(peerStore:recent(nil, true, isIgnored)) do
                local version = peerStore:get(name).version
                if #names < max and type(version) == "string" and version:sub(1, 3) == "PF-" then
                    names[#names + 1] = name
                end
            end
            return names
        end,
        groupDistribution = groupDistribution,
        inGuild = function()
            return reader:call(nil, "IsInGuild").value == true
        end,
        isMe = isMe,
        short = Player.short,
        relayOn = function()
            return isOn("opengroup")
        end,
        catalog = function()
            return catalog
        end,
        forming = function(data, sender)
            matcher:receive(data, sender)
        end,
    })
    matcher = ns.QueueMatcher.new({
        clock = clock,
        random = math.random,
        newMatch = function()
            return string.format("%04x%04x", math.random(0, 0xffff), math.random(0, 0xffff))
        end,
        me = function()
            return me
        end,
        short = Player.short,
        session = queueNetwork.deps.session,
        board = queueNetwork.deps.board,
        catalog = function()
            return catalog
        end,
        whisper = function(name, message)
            queueSends:enqueue(name, message, ns.SendQueue.PRIORITY)
        end,
        leaveQueue = function()
            queueNetwork:leave()
        end,
        invite = function(name)
            reader:call("C_PartyInfo", "InviteUnit", name)
        end,
        partyNames = function()
            local names = {}
            for index = 1, ns.Party.MAX_SIZE - 1 do
                names[#names + 1] = Player.unitName(reader, "party" .. index)
            end
            return names
        end,
        changed = function()
            for _, listener in ipairs(queueListeners) do
                guarded(listener)
            end
        end,
    })
    for _, source in ipairs(ns.Preferences.SOURCES) do
        active[source] = isOn(source)
    end
    preferences:subscribe(applyPreferences)

    registerPrefixes()
    addSystemFilter()
    C_Timer.NewTicker(Boot.PUMP_INTERVAL, function()
        guarded(queue.pump, queue)
        guarded(queueSends.pump, queueSends)
    end)
    C_Timer.NewTicker(Boot.TICK_INTERVAL, function()
        guarded(node.tick, node)
        guarded(publisher.partyChanged, publisher)
        guarded(publisher.tick, publisher)
        guarded(native.expire, native)
        guarded(chat.expire, chat)
        guarded(relays.expire, relays)
        guarded(queueNetwork.tick, queueNetwork)
    end)
    C_Timer.NewTicker(Boot.MATCH_INTERVAL, function()
        guarded(matcher.tick, matcher)
    end)
    C_Timer.NewTicker(Boot.NEARBY_INTERVAL, function()
        guarded(node.nearbyTick, node)
    end)
    C_Timer.After(Boot.GREET_DELAY, function()
        guarded(node.greetKnownPeers, node)
    end)
    C_Timer.After(Boot.FRIENDS_DELAY, function()
        guarded(function()
            node:greetFriends(ns.Social.onlineFriends(reader, faction))
        end)
    end)
    refreshShardSoon()
end

local function stopSource(source)
    if source == "native" then
        native:clear()
    elseif source == "chat" then
        chat:clear()
    elseif source == "relay" then
        relays:clear()
    elseif source == "opengroup" then
        publisher:drop()
        node:setEnabled(false)
        sendQueue:clear()
        listings:clear()
        discovery:removeSource(ns.OpenGroupSource.SOURCE)
    end
end

local function startSource(source)
    if source == "opengroup" then
        node:setEnabled(true)
        guarded(node.greetKnownPeers, node)
        refreshShardSoon()
    end
end

local function applySources()
    for _, source in ipairs(ns.Preferences.SOURCES) do
        local on = isOn(source)
        if on ~= active[source] then
            active[source] = on
            if on then
                startSource(source)
            else
                stopSource(source)
            end
        end
    end
end

local function applyRememberPeers()
    if preferences:remembersPeers() then
        savedSection("peers")[playerFaction] = peerStore:table()
    else
        PartyForgeDB.peers = nil
    end
end

applyPreferences = function(key)
    if key == "sources" then
        guarded(applySources)
    elseif key == "rememberPeers" then
        guarded(applyRememberPeers)
    end
end

local function onChannelMessage(event, ...)
    local channelName, channelBaseName = select(4, ...), select(9, ...)
    for _, name in ipairs({ channelName, channelBaseName }) do
        if readable(name) then
            local shard = ns.Shard.fromChannelName(name)
            if shard then
                local changed = shard ~= shardSeenInChat
                shardSeenInChat = shard
                if event == "CHAT_MSG_CHANNEL_NOTICE" or changed then
                    guarded(node.refreshShard, node)
                end
                return
            end
        end
    end
end

local handlers = {}

function handlers.CHAT_MSG_ADDON(prefix, message, distribution, sender)
    if not readable(prefix, message, distribution, sender) then
        return
    end
    if prefix == Codec.PREFIX then
        guarded(node.receive, node, message, distribution, sender)
    elseif prefix == ns.QueueCodec.PREFIX then
        guarded(queueNetwork.receive, queueNetwork, message, sender)
    end
end

local function partyChanged()
    guarded(publisher.partyChanged, publisher)
end

function handlers.GROUP_ROSTER_UPDATE()
    if ns.Party.read(reader).size > 1 and queueNetwork:isQueued() then
        Boot.leaveQueue()
    end
    guarded(matcher.partyChanged, matcher)
    guarded(node.greetGroup, node)
    partyChanged()
    refreshShardSoon()
end

handlers.PARTY_LEADER_CHANGED = partyChanged
handlers.PLAYER_ROLES_ASSIGNED = partyChanged

function handlers.LFG_LIST_ACTIVE_ENTRY_UPDATE()
    guarded(finderListing.onEntryUpdate, finderListing)
end

local function onActionRefused(addon)
    if readable(addon) then
        guarded(finderListing.onRefused, finderListing, addon)
    end
end
handlers.ADDON_ACTION_BLOCKED = onActionRefused
handlers.ADDON_ACTION_FORBIDDEN = onActionRefused

function handlers.LFG_LIST_SEARCH_RESULTS_RECEIVED()
    if isOn("native") then
        guarded(native.onResults, native)
    end
end

function handlers.LFG_LIST_SEARCH_RESULT_UPDATED(id)
    if readable(id) and isOn("native") then
        guarded(native.onUpdated, native, id)
    end
end

function handlers.LFG_LIST_SEARCH_FAILED()
    guarded(native.onFailed, native)
end

function handlers.LFG_LIST_AVAILABILITY_UPDATE()
    guarded(rebuildCatalog)
end

handlers.ZONE_CHANGED_NEW_AREA = refreshShardSoon
handlers.PLAYER_ENTERING_WORLD = refreshShardSoon
handlers.CHANNEL_UI_UPDATE = refreshShardSoon

local function classOf(guid)
    if reader:isSecret(guid) or type(guid) ~= "string" or guid == "" then
        return nil
    end
    local read = reader:call(nil, "GetPlayerInfoByGUID", guid)
    local classFile = read.status == ns.Access.AVAILABLE and read.values[2] or nil
    if type(classFile) ~= "string" or classFile == "" or reader:isSecret(classFile) then
        return nil
    end
    return classFile
end

local function onGroupPost(text, author, channelName, channelBaseName, guid)
    if not readable(text, author, channelName, channelBaseName) then
        return
    end
    local GroupChat = ns.GroupChat
    local watched = GroupChat.isWatchedChannel(channelBaseName) or GroupChat.isWatchedChannel(channelName)
    if not watched or not GroupChat.looksLikeGroupPost(text) then
        return
    end
    guarded(node.noteChatAuthor, node, author)
    if isOn("chat") and type(author) == "string" and author ~= "" and not ownPost(author) then
        guarded(chat.observe, chat, {
            text = text,
            author = author,
            channel = GroupChat.channelLabel(channelBaseName, channelName),
            classFile = classOf(guid),
        })
    end
end

function handlers.CHAT_MSG_CHANNEL(...)
    onChannelMessage("CHAT_MSG_CHANNEL", ...)
    local text, author = ...
    onGroupPost(text, author, select(4, ...), select(9, ...), select(12, ...))
end

function handlers.CHAT_MSG_CHANNEL_NOTICE(...)
    onChannelMessage("CHAT_MSG_CHANNEL_NOTICE", ...)
end

local function onWhisper(_, sender)
    if readable(sender) then
        guarded(node.noteWhisperPartner, node, sender)
    end
end
handlers.CHAT_MSG_WHISPER = onWhisper
handlers.CHAT_MSG_WHISPER_INFORM = onWhisper

local function onNearbyUnit(unit)
    if readable(unit) and type(unit) == "string" then
        guarded(function()
            node:noteNearby(Player.nearbyName(reader, unit))
        end)
    end
end

function handlers.UPDATE_MOUSEOVER_UNIT()
    onNearbyUnit("mouseover")
end

handlers.NAME_PLATE_UNIT_ADDED = onNearbyUnit

function handlers.WHO_LIST_UPDATE()
    guarded(function()
        node:noteWhoResults(ns.Social.whoNames(reader))
    end)
end

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        start()
        for name in pairs(handlers) do
            if not pcall(frame.RegisterEvent, frame, name) then
                failures.count = failures.count + 1
                failures.last = "cannot register " .. name
            end
        end
        frame:UnregisterEvent("PLAYER_LOGIN")
        started = true
        for _, fn in ipairs(onStart) do
            guarded(fn)
        end
        onStart = {}
    elseif node and handlers[event] then
        handlers[event](...)
    end
end)
frame:RegisterEvent("PLAYER_LOGIN")

function Boot.status()
    if not node then
        return nil
    end
    local status = node:status()
    status.failures = { count = failures.count, last = failures.last }
    status.ownListing = ownListing:status()
    status.joinAsks = joinAsks:status()
    status.spec = ns.Talents.spec(reader)
    return status
end

-- The saved table for one part of PartyForge, such as "browser".
function Boot.saved(name)
    return savedSection(name)
end

-- The activity catalog; empty before login.
function Boot.catalog()
    return catalog
end

-- The discovery store; nil before login.
function Boot.discovery()
    return discovery
end

-- Per-source state; nil before login.
function Boot.discoverySources()
    if not discovery then
        return nil
    end
    local sources = {
        native = native:status(),
        opengroup = { count = discovery:countSource(ns.OpenGroupSource.SOURCE) },
        chat = chat:status(),
        relay = relays:status(),
    }
    for name, status in pairs(sources) do
        status.off = not isOn(name)
    end
    return sources
end

-- Runs fn once PartyForge has started after login (straight away if it already has).
function Boot.whenStarted(fn)
    if started then
        guarded(fn)
    else
        onStart[#onStart + 1] = fn
    end
end

-- The player's settings; nil before login.
function Boot.preferences()
    return preferences
end

-- The player's own listing (OwnListing); nil before login.
function Boot.ownListing()
    return ownListing
end

-- Asking to join groups and the requests others send (JoinAsks); nil before login.
function Boot.joinAsks()
    return joinAsks
end

-- The role bits the player would fill: the roles of their saved listing their class can play, else
-- every role their class can play; 0 when the game doesn't say.
function Boot.myRoles()
    if not ownListing then
        return 0
    end
    local draft = savedSection("browser").draft
    local _, bits = ownListing:playableRoles(type(draft) == "table" and draft or {})
    if bits > 0 then
        return bits
    end
    local classRoles = ns.Party.classRoles(reader)
    if not classRoles then
        return 0
    end
    local _, all = ownListing:playableRoles({ roles = classRoles })
    return all
end

-- How many OpenGroup users PartyForge knows; nil before login.
function Boot.knownPeerCount()
    return peerStore and peerStore:count()
end

-- Forgets every known OpenGroup user, saved or not. PartyForge learns them again as they are heard.
function Boot.forgetPeers()
    if peerStore then
        peerStore:clear()
    end
end

-- What a public chat line would become as a listing, read with the current catalog and level.
function Boot.parsePost(text)
    return ns.ChatPost.parse(text, catalog, Player.level(reader))
end

function Boot.listings()
    if not listings then
        return nil
    end
    return listings:snapshot()
end

function Boot.ping(name)
    if not node then
        return nil
    end
    return node:ping(name)
end

local ROLE_BITS = { { "tank", ns.Party.TANK }, { "healer", ns.Party.HEALER }, { "damage", ns.Party.DAMAGE } }
local QUEUE_ROLES = { tank = "tank", healer = "healer", damage = "dps" }

-- The queue's roles from a { tank, healer, damage } choice the player's class can play, or from the
-- roles the player would fill when no choice is given.
local function queueRoles(chosen)
    local roles, any = {}, false
    local bits = chosen == nil and Boot.myRoles() or 0
    for _, pair in ipairs(ROLE_BITS) do
        local role = pair[1]
        local wanted
        if chosen then
            wanted = chosen[role] == true and ownListing:canPlay(role)
        else
            wanted = bits % (pair[2] * 2) >= pair[2]
        end
        if wanted then
            roles[QUEUE_ROLES[role]], any = true, true
        end
    end
    return any and roles or nil
end

-- Joins (or changes) the queue alone for the given activities, as the chosen roles ({ tank, healer,
-- damage }) or, without a choice, the roles the player would fill. Returns true, or false and a reason.
function Boot.joinQueue(activities, chosen)
    if not queueNetwork then
        return false, "not started"
    end
    if ns.Party.read(reader).size > 1 then
        return false, "only solo players can queue for now"
    end
    if type(activities) ~= "table" or #activities == 0 then
        return false, "no activities"
    end
    for _, id in ipairs(activities) do
        if not ns.Composer.queueable(catalog, id) then
            return false, "not a five-player dungeon: " .. tostring(id)
        end
    end
    local roles = queueRoles(chosen)
    local me = Player.unitName(reader, "player")
    if not roles or not me then
        return false, "no roles"
    end
    local members = { { name = me, roles = roles } }
    local announced
    if queueNetwork:isQueued() then
        announced = queueNetwork:change(activities, members)
    else
        announced = queueNetwork:join(activities, members)
    end
    if not announced then
        return false, "cannot announce"
    end
    return true
end

function Boot.leaveQueue()
    if queueNetwork then
        guarded(matcher.queueLeft, matcher)
        guarded(queueNetwork.leave, queueNetwork)
    end
end

-- The group being formed for the player, for the screens; nil when there is none or before login.
function Boot.queueMatcher()
    return matcher
end

-- listener() runs whenever the queue or a group being formed changes.
function Boot.onQueueChange(listener)
    queueListeners[#queueListeners + 1] = listener
end

-- Snapshot copy of the queue (own entry, entries heard, counts, channel, match preview); nil before login.
function Boot.queueStatus()
    if not queueNetwork then
        return nil
    end
    local status = queueNetwork:status()
    status.channel = queueNetwork.deps.channel:status()
    return status
end
