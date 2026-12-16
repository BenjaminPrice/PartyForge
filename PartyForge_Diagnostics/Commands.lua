local addonName, ns = ...

local reader = PartyForge.Access.new(_G)
local frame = CreateFrame("Frame")
local log, ping, opengroup, recorder, panel, chatlog
local nativeCaptureEnabled = false
local searchTrial
local nonceCounter = 0

local GROUP_DISTRIBUTIONS = { party = "PARTY", raid = "RAID", guild = "GUILD" }

local function report(message)
    print("PartyForge Diagnostics: " .. message)
end

local function now()
    return GetTimePreciseSec()
end

local function isSecret(value)
    return reader:isSecret(value)
end

local function buildLabel()
    local read = reader:call(nil, "GetBuildInfo")
    if read.status ~= PartyForge.Access.AVAILABLE then
        return read.status
    end
    return tostring(read.values[1]) .. " (" .. tostring(read.values[2]) .. ")"
end

local function record(test, data)
    log:add({ time = time(), build = buildLabel(), test = test, data = data })
end

local function sendAddonMessage(prefix, message, distribution, target)
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, prefix, message, distribution, target)
    if not ok then
        return "error"
    end
    return result
end

local function registerPrefix(prefix)
    if not C_ChatInfo.IsAddonMessagePrefixRegistered(prefix) then
        C_ChatInfo.RegisterAddonMessagePrefix(prefix)
    end
end

local function setNativeCapture(enabled)
    nativeCaptureEnabled = enabled
    if enabled then
        frame:RegisterEvent("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        report("native capture on; search in the group browser to record results")
    else
        if not searchTrial then
            frame:UnregisterEvent("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        end
        report("native capture off")
    end
end

local function captureNative(test)
    local data = ns.NativeCapture.capture(reader)
    record(test, data)
    report(
        string.format("%s recorded (%d captured, search %s)", test, data.results and #data.results or 0, data.search)
    )
end

local function performPartyAction(action, variant, target)
    ns.PartyActions.perform({ env = _G, recorder = recorder, after = C_Timer.After }, action, variant, target)
    panel.setLast("Last: " .. action.label .. (variant == "timer" and " in 1s" or ""))
end

local function openPartyPanel()
    if not panel then
        panel = ns.PartyPanel.create({
            createFrame = CreateFrame,
            parent = UIParent,
            specialFrames = UISpecialFrames,
            perform = performPartyAction,
            report = report,
        })
        for event in pairs(ns.PartyEvents.FIELDS) do
            frame:RegisterEvent(event)
        end
        frame:RegisterEvent("PLAYER_REGEN_DISABLED")
    end
    panel.toggle()
end

local function onPartyEvent(event, ...)
    local fields = ns.PartyEvents.extract(isSecret, event, ...)
    if not ns.PartyEvents.concernsUs(event, fields) then
        return
    end
    if event == "GROUP_ROSTER_UPDATE" then
        fields.groupSize = reader:call(nil, "GetNumGroupMembers").value
    end

    local observed = recorder:observe(event, fields)
    if not observed and ns.PartyEvents.recordedOutsideActions(event) then
        record("party-event", { event = event, fields = fields })
    end

    if event == "PARTY_INVITE_REQUEST" then
        panel.setInvite(
            string.format(
                "Pending invite from %s (cross-shard: %s)",
                tostring(fields.name),
                tostring(fields.isCrossShard)
            )
        )
    elseif event == "PARTY_INVITE_CANCEL" or event == "GROUP_ROSTER_UPDATE" then
        panel.setInvite(nil)
    end
    if observed then
        panel.setLast("Last event: " .. event)
    end
end

local function onAddonMessage(prefix, text, distribution, sender)
    if isSecret(prefix) then
        return
    end
    if prefix == ns.OpenGroupObserver.PREFIX then
        opengroup:receive(text, distribution, isSecret(text) or isSecret(distribution))
    elseif prefix == ns.Ping.PREFIX and not (isSecret(text) or isSecret(sender) or isSecret(distribution)) then
        ping:receive(text, distribution, sender)
    end
end

local OG_PEERS_SHOWN = 5
local OG_LISTINGS_SHOWN = 5

local function describePeer(peer)
    return string.format(
        "  %s: shard %d, level %d, %s%s",
        peer.name,
        peer.shard,
        peer.level,
        peer.version or "version unknown",
        peer.live and "" or ", offline"
    )
end

local function describeListing(listing)
    local what = listing.title
    if not what or what == "" then
        what = "activity " .. tostring(listing.activities[1] or "?")
    end
    return string.format(
        "  %s: %s, shard %d, %d in group, %ds old, %d hops%s",
        listing.leader,
        what,
        listing.shard,
        listing.size,
        listing.age,
        listing.hops,
        listing.unconfirmed and ", unconfirmed" or ""
    )
end

local PROBE_REASONS = { "introduced", "friend", "whisper", "nearby", "chat", "who" }

local function describeProbes(status)
    local parts = {}
    for _, reason in ipairs(PROBE_REASONS) do
        parts[#parts + 1] = string.format("%d %s", status.received.probes[reason] or 0, reason)
    end
    return string.format(
        "  hellos to possible users: %s; %d nearby waiting",
        table.concat(parts, ", "),
        status.nearbyQueued
    )
end

local function describeOwnListing(own)
    local finder = own and own.finder or {}
    local game = string.format(
        "Group Finder %s%s",
        finder.listed and "listed" or "not listed",
        (finder.result and finder.result ~= "listed") and (" (" .. finder.result .. ")") or ""
    )
    local network = own and own.network
    if not network then
        return "  own listing: not on OpenGroup; " .. game
    end
    return string.format(
        "  own listing: %s, seq %d, %d activities, sent to %d users; %s",
        network.kind,
        network.seq,
        #network.activities,
        network.reached,
        game
    )
end

local function describeJoinAsks(asks, spec)
    return string.format(
        "  asking to join: %d waiting for you, %d groups asked; your spec reads as %s",
        asks.waiting,
        asks.asked,
        spec or "unknown"
    )
end

local function reportNode(status, listings)
    report(
        string.format(
            "OpenGroup network%s: shard %d, %d peers, %d listings, %d queued",
            status.passive and " (listening only: OpenGroup is loaded)" or "",
            status.shard,
            status.peerCount,
            status.listingCount,
            status.queued
        )
    )
    report(
        string.format(
            "  sent %d, refused %d, throttled %d, dropped %d; received %d, malformed %d, over budget %d, errors %d",
            status.sent.sent,
            status.sent.refused,
            status.sent.throttled,
            status.sent.overflow,
            status.received.received,
            status.received.malformed,
            status.received.overBudget,
            status.failures.count
        )
    )
    report(describeProbes(status))
    report(describeOwnListing(status.ownListing))
    if status.joinAsks then
        report(describeJoinAsks(status.joinAsks, status.spec))
    end
    local counts = status.listingStats
    report(
        string.format(
            "  listings: %d kept, %d stale, %d relayed, %d delisted, %d expired, %d unconfirmed dropped",
            counts.stored,
            counts.stale,
            status.received.relayed,
            counts.delisted,
            counts.expired,
            counts.unconfirmedDropped
        )
    )
    for index = 1, math.min(OG_PEERS_SHOWN, #status.peers) do
        report(describePeer(status.peers[index]))
    end
    for index = 1, math.min(OG_LISTINGS_SHOWN, #listings) do
        report(describeListing(listings[index]))
    end
    for _, reply in ipairs(status.pings) do
        report(string.format("  ping reply from %s on shard %d in %.1fs", reply.name, reply.shard, reply.seconds))
    end
end

local function textLength(text)
    return text and #text or nil
end

-- OpenGroup users are not testers: the log keeps their shard, level and version, not their names,
-- and the shape of their listings, not who leads them or what the title and note say.
local function withoutNames(status, listings)
    local peers = {}
    for index, peer in ipairs(status.peers) do
        peers[index] = { shard = peer.shard, level = peer.level, version = peer.version, live = peer.live }
    end
    status.peers = peers
    local network = status.ownListing and status.ownListing.network
    if network then
        network.titleLength, network.noteLength = textLength(network.title), textLength(network.note)
        network.title, network.note = nil, nil
    end
    status.listings = {}
    for index, listing in ipairs(listings) do
        status.listings[index] = {
            shard = listing.shard,
            category = listing.category,
            activityCount = #listing.activities,
            size = listing.size,
            need = listing.need,
            hops = listing.hops,
            age = listing.age,
            unconfirmed = listing.unconfirmed,
            titleLength = textLength(listing.title),
            noteLength = textLength(listing.note),
        }
    end
    return status
end

local function openGroupNode(argument)
    local status = PartyForge.OpenGroup.status()
    if not status then
        report("OpenGroup network not started yet")
        return
    end
    local action, target = argument:match("^(%S*)%s*(.-)$")
    action = action:lower()
    if action == "" then
        reportNode(status, PartyForge.OpenGroup.listings())
    elseif action == "log" then
        record("opengroup-node", withoutNames(status, PartyForge.OpenGroup.listings()))
        report("OpenGroup network snapshot recorded")
    elseif action == "ping" and target ~= "" then
        local token = PartyForge.OpenGroup.ping(target)
        report(token and ("OpenGroup ping sent to " .. target .. "; check /pfdiag og") or "ping not sent")
    else
        report("usage: /pfdiag og [log|ping <Name>]")
    end
end

local QUEUE_SHOWN = 10
local QUEUE_ROLES = { "tank", "healer", "dps" }

local function queueRoles(roles)
    local named = {}
    for _, role in ipairs(QUEUE_ROLES) do
        if roles and roles[role] then
            named[#named + 1] = role
        end
    end
    return table.concat(named, "/")
end

local function activityNames(ids)
    local names = {}
    for index, id in ipairs(ids or {}) do
        names[index] = PartyForge.Catalog.name(id)
    end
    return table.concat(names, ", ")
end

local function describeDropped(dropped)
    local reasons = {}
    for reason in pairs(dropped) do
        reasons[#reasons + 1] = reason
    end
    table.sort(reasons)
    for index, reason in ipairs(reasons) do
        reasons[index] = string.format("%d %s", dropped[reason], reason)
    end
    return #reasons > 0 and table.concat(reasons, ", ") or "none"
end

local function reportQueue(status)
    if status.queued then
        report(
            string.format(
                "Queue: queued for %s as %s (waited %ds, revision %d)",
                activityNames(status.activities),
                queueRoles(status.roles),
                status.waited,
                status.revision
            )
        )
    else
        report("Queue: not queued")
    end
    local channel = status.channel
    report(
        string.format(
            "  channel %s: %s; sent %d, failed %d%s",
            channel.name,
            channel.index and ("joined as " .. channel.index) or "not joined",
            channel.sent,
            channel.failed,
            channel.lastFailure and (" (last: " .. channel.lastFailure .. ")") or ""
        )
    )
    local stats = status.stats
    report(
        string.format(
            "  whispers sent %d, received %d, passed on %d; dropped: %s",
            stats.sent,
            stats.received,
            stats.relayed,
            describeDropped(stats.dropped)
        )
    )
    report(string.format("  heard %d queued players", #status.entries))
    for index = 1, math.min(QUEUE_SHOWN, #status.entries) do
        local entry = status.entries[index]
        local member = entry.members[1]
        report(
            string.format(
                "  %s: %s; %s; waited %ds",
                entry.id,
                activityNames(entry.activities),
                queueRoles(member.roles),
                entry.waited
            )
        )
    end
    local preview = status.preview
    if not preview then
        report("  match preview: no complete group yet")
        return
    end
    local members = {}
    for _, name in ipairs(preview.entries) do
        members[#members + 1] = string.format("%s (%s)", name, preview.roles[name] or "?")
    end
    report("  match preview: " .. PartyForge.Catalog.name(preview.activity) .. ": " .. table.concat(members, ", "))
end

-- Queued players may not be testers: the log keeps what they queued for, not their names.
local function queueWithoutNames(status)
    local entries = {}
    for index, entry in ipairs(status.entries) do
        entries[index] = {
            activities = entry.activities,
            roles = queueRoles(entry.members[1].roles),
            size = #entry.members,
            waited = entry.waited,
        }
    end
    local preview = status.preview
    return {
        queued = status.queued,
        activities = status.activities,
        roles = queueRoles(status.roles),
        waited = status.waited,
        revision = status.revision,
        channel = status.channel,
        stats = status.stats,
        entries = entries,
        preview = preview and { activity = preview.activity, entries = #preview.entries } or nil,
    }
end

local function queueIds(text)
    local ids = {}
    for word in text:gmatch("[^,]+") do
        word = word:match("^%s*(.-)%s*$")
        local id = tonumber(word) or PartyForge.Catalog.byAlias(word)[1]
        if not id then
            return nil, word
        end
        ids[#ids + 1] = id
    end
    return ids
end

local function queueCommand(argument)
    local status = PartyForge.Queue.status()
    if not status then
        report("queue not started yet")
        return
    end
    local action, rest = argument:match("^(%S*)%s*(.-)$")
    action = action:lower()
    if action == "" then
        reportQueue(status)
    elseif action == "join" and rest ~= "" then
        local ids, unknown = queueIds(rest)
        if not ids then
            report("unknown activity: " .. unknown)
            return
        end
        local ok, reason = PartyForge.Queue.join(ids)
        report(ok and ("queued for " .. activityNames(ids)) or ("not queued: " .. tostring(reason)))
    elseif action == "leave" then
        PartyForge.Queue.leave()
        report("left the queue")
    elseif action == "log" then
        record("queue", queueWithoutNames(status))
        report("queue snapshot recorded")
    else
        report("usage: /pfdiag queue [join <dungeon or id>, ...|leave|log]")
    end
end

local DISCOVERY_SHOWN = 10
local ROLE_ORDER = { "tank", "healer", "damage" }

local function rolesText(roles)
    local named = {}
    for _, role in ipairs(ROLE_ORDER) do
        if roles[role] then
            named[#named + 1] = role
        end
    end
    return #named > 0 and table.concat(named, ", ") or "not stated"
end

local function activitiesText(listing)
    local names = {}
    for _, info in ipairs(listing.activityInfo) do
        names[#names + 1] = info.name
    end
    return #names > 0 and table.concat(names, ", ") or "no activity"
end

local function messageText(field)
    if field.status == "text" then
        return '"' .. field.text .. '"'
    end
    return field.status == "empty" and "empty" or "not provided"
end

local function describeDiscovered(listing)
    local wants = listing.kind == "player" and "plays" or "needs"
    return string.format(
        "  %s: %s, %s, %s %s; title %s; note %s; %ds old, %s",
        listing.owner.name,
        listing.kind,
        activitiesText(listing),
        wants,
        rolesText(listing.roles),
        messageText(listing.title),
        messageText(listing.note),
        listing.freshness.age,
        listing.trust.confirmed and listing.source or (listing.source .. ", unconfirmed")
    )
end

-- The shape of each listing for the log: no owner, relay or text.
local function discoveredShape(listing)
    local ids = {}
    for index, info in ipairs(listing.activityInfo) do
        ids[index] = info.id
    end
    return {
        source = listing.source,
        kind = listing.kind,
        activities = ids,
        size = listing.size,
        roles = listing.roles,
        titleStatus = listing.title.status,
        titleLength = textLength(listing.title.text),
        noteStatus = listing.note.status,
        noteLength = textLength(listing.note.text),
        age = listing.freshness.age,
        confirmed = listing.trust.confirmed,
        hops = listing.trust.hops,
    }
end

local function reportSources()
    local sources = PartyForge.Discovery.sources()
    if not sources then
        return
    end
    local native = sources.native
    local state = "no search yet"
    if native.searchedAt then
        state = string.format("%d from a search %ds ago", native.count, time() - native.searchedAt)
    end
    report(
        string.format(
            "native: %s%s, %d failed searches; opengroup: %d; chat: %d; from other shards: %d groups, %d posts",
            state,
            native.paused and " (paused: results unreadable here)" or "",
            native.failures,
            sources.opengroup.count,
            sources.chat.count,
            sources.relay.finder,
            sources.relay.chat
        )
    )
end

local function discovered(argument)
    local listings = PartyForge.Discovery.list()
    if argument:lower() == "log" then
        local shapes = {}
        for index, listing in ipairs(listings) do
            shapes[index] = discoveredShape(listing)
        end
        record("discovery", {
            revision = PartyForge.Discovery.revision(),
            sources = PartyForge.Discovery.sources(),
            listings = shapes,
        })
        report(string.format("%d listings recorded", #listings))
        return
    end
    report(string.format("%d listings", #listings))
    reportSources()
    for index = 1, math.min(DISCOVERY_SHOWN, #listings) do
        report(describeDiscovered(listings[index]))
    end
end

local SEARCH_WATCH_SECONDS = 5
local SEARCH_EVENTS = { "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "LFG_LIST_SEARCH_FAILED" }
local SEARCH_TRIAL_EVENTS = {
    ADDON_ACTION_BLOCKED = true,
    ADDON_ACTION_FORBIDDEN = true,
    LFG_LIST_SEARCH_FAILED = true,
    LFG_LIST_SEARCH_RESULTS_RECEIVED = true,
}

local function finishSearchTrial()
    local trial = searchTrial
    searchTrial = nil
    for _, event in ipairs(SEARCH_EVENTS) do
        frame:UnregisterEvent(event)
    end
    if not nativeCaptureEnabled then
        frame:UnregisterEvent("LFG_LIST_SEARCH_RESULTS_RECEIVED")
    end
    record("native-search", trial)
    report(
        string.format(
            "search test: call %s, %s%s, %d blocked",
            trial.call,
            trial.outcome,
            trial.results and string.format(" (%d results)", trial.results) or "",
            #trial.blocked
        )
    )
end

-- Calls the game's Group Finder search from a slash command (a key press) and records whether the
-- game ran it, refused it or blamed an addon.
local function searchTest(argument)
    if searchTrial then
        report("a search test is already running")
        return
    end
    local categoryID = tonumber(argument) or 2
    searchTrial = { category = categoryID, blocked = {}, outcome = "no answer" }
    for _, event in ipairs(SEARCH_EVENTS) do
        frame:RegisterEvent(event)
    end
    frame:RegisterEvent("LFG_LIST_SEARCH_RESULTS_RECEIVED")
    local call = reader:call("C_LFGList", "Search", categoryID, 0, 0)
    searchTrial.call = call.status == PartyForge.Access.ERROR and "error"
        or call.status == PartyForge.Access.MISSING and "missing"
        or "made"
    searchTrial.error = call.message
    C_Timer.After(SEARCH_WATCH_SECONDS, finishSearchTrial)
    report(string.format("searching category %d; result in %d seconds", categoryID, SEARCH_WATCH_SECONDS))
end

local function onSearchEvent(event, ...)
    if event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
        searchTrial.outcome = "results"
        local results = reader:call("C_LFGList", "GetSearchResults")
        searchTrial.results = type(results.value) == "number" and results.value or nil
    elseif event == "LFG_LIST_SEARCH_FAILED" then
        searchTrial.outcome = "failed"
    else
        local addon, action = ...
        searchTrial.blocked[#searchTrial.blocked + 1] = {
            event = event,
            addon = type(addon) == "string" and addon or nil,
            action = type(action) == "string" and action or nil,
        }
    end
end

local function setChatLog(argument)
    argument = argument:lower()
    if argument == "on" then
        chatlog.enabled = true
        frame:RegisterEvent("CHAT_MSG_CHANNEL")
        report("chat log on: LookingForGroup and Trade lines are kept with what the parser read, without names")
    elseif argument == "off" then
        chatlog.enabled = false
        frame:UnregisterEvent("CHAT_MSG_CHANNEL")
        report(string.format("chat log off (%d lines kept)", chatlog:count()))
    else
        report("usage: /pfdiag chatlog on|off")
    end
end

local function onChannelLine(text, channelName, channelBaseName)
    if isSecret(text) or isSecret(channelName) or isSecret(channelBaseName) then
        return
    end
    local channel = type(channelBaseName) == "string" and channelBaseName ~= "" and channelBaseName or channelName
    chatlog:add({ at = time(), channel = channel, text = text }, PartyForge.Discovery.parsePost)
end

local commands = {
    chatlog = setChatLog,
    catalog = function()
        local data = ns.CatalogCapture.capture(reader)
        record("catalog", data)
        report(ns.CatalogCapture.summary(data))
    end,
    inventory = function()
        record("inventory", PartyForge.Capabilities.inventory(reader))
        report("inventory recorded")
    end,
    native = function(argument)
        argument = argument:lower()
        if argument == "on" or argument == "off" then
            setNativeCapture(argument == "on")
        elseif argument == "snapshot" then
            captureNative("native-snapshot")
        else
            report("usage: /pfdiag native on|off|snapshot")
        end
    end,
    ping = function(argument)
        local distribution = GROUP_DISTRIBUTIONS[argument:lower()]
        if distribution then
            ping:probe(distribution, nil)
        elseif argument ~= "" then
            ping:probe("WHISPER", argument)
        else
            report("usage: /pfdiag ping <Name>|party|raid|guild")
        end
    end,
    party = openPartyPanel,
    og = openGroupNode,
    queue = queueCommand,
    listings = discovered,
    search = searchTest,
    opengroup = function(argument)
        argument = argument:lower()
        if argument == "on" then
            registerPrefix(ns.OpenGroupObserver.PREFIX)
            opengroup:start()
            report("OpenGroup observation on")
        elseif argument == "off" then
            local summary = opengroup:stop()
            report(
                summary and string.format("OpenGroup observation recorded (%d messages)", summary.messages)
                    or "OpenGroup observation was not on"
            )
        else
            report("usage: /pfdiag opengroup on|off")
        end
    end,
    status = function()
        report(
            string.format(
                "%d/%d entries, native capture %s, OpenGroup observation %s, chat log %s (%d lines)",
                log:count(),
                log.capacity,
                nativeCaptureEnabled and "on" or "off",
                opengroup.enabled and "on" or "off",
                chatlog.enabled and "on" or "off",
                chatlog:count()
            )
        )
    end,
    clear = function()
        log:clear()
        chatlog:clear()
        report("log cleared")
    end,
}

local function initialize()
    if type(PartyForgeDiagnosticsDB) ~= "table" then
        PartyForgeDiagnosticsDB = {}
    end
    log = ns.Log.attach(PartyForgeDiagnosticsDB)
    chatlog = ns.ChatLog.attach(PartyForgeDiagnosticsDB)
    ping = ns.Ping.new({
        now = now,
        after = C_Timer.After,
        send = function(distribution, target, message)
            return sendAddonMessage(ns.Ping.PREFIX, message, distribution, target)
        end,
        newNonce = function()
            nonceCounter = nonceCounter + 1
            return string.format("%x%x", nonceCounter, math.random(0x1000, 0xffff))
        end,
        record = record,
        report = report,
    })
    opengroup = ns.OpenGroupObserver.new({ now = now, record = record })
    recorder = ns.ActionRecorder.new({ now = now, after = C_Timer.After, record = record })
    registerPrefix(ns.Ping.PREFIX)
    frame:RegisterEvent("CHAT_MSG_ADDON")
end

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == addonName then
            initialize()
            frame:UnregisterEvent("ADDON_LOADED")
        end
    elseif searchTrial and SEARCH_TRIAL_EVENTS[event] then
        onSearchEvent(event, ...)
        if event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" and nativeCaptureEnabled then
            captureNative("native")
        end
    elseif event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
        captureNative("native")
    elseif event == "CHAT_MSG_CHANNEL" then
        local text, _, _, channelName = ...
        onChannelLine(text, channelName, select(9, ...))
    elseif event == "CHAT_MSG_ADDON" then
        onAddonMessage(...)
    elseif event == "PLAYER_REGEN_DISABLED" then
        panel.hide()
    elseif ns.PartyEvents.FIELDS[event] then
        onPartyEvent(event, ...)
    end
end)
frame:RegisterEvent("ADDON_LOADED")

SLASH_PARTYFORGEDIAG1 = "/pfdiag"
SlashCmdList.PARTYFORGEDIAG = function(input)
    local command, argument = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    local handler = commands[command:lower()]
    if handler then
        handler(argument)
    else
        report(
            "commands: catalog, chatlog on|off, inventory, listings, native on|off|snapshot, ping, party, og, "
                .. "opengroup on|off, queue, search [category], status, clear"
        )
    end
end
