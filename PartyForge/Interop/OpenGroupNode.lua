local _, ns = ...

local Node = {
    ANSWER_GAP = 30,
    PROBE_GAP = 1800,
    SHARE_PEERS = 20,
    PROBES_PER_INTRODUCTION = 20,
    LOGIN_HELLO_PEERS = 20,
    SHARD_HELLO_PEERS = 15,
    SHARD_HELLO_GAP = 30,
    GROUP_HELLO_GAP = 30,
    MISS_WINDOW = 30,
    MAX_PENDING_PINGS = 20,
    MAX_PING_RESULTS = 10,
    RELAY_TARGETS = 3,
    KNOWN_LISTINGS_ON_HELLO = 5,
    NEARBY_QUEUE = 30,
    WHO_PROBES = 15,
}
ns.OpenGroupNode = Node

local Codec = ns.OpenGroupCodec
local SendQueue = ns.SendQueue
local Listings = ns.OpenGroupListings

local GROUP_DISTRIBUTIONS = { GUILD = true, PARTY = true, RAID = true }

local Methods = {}
Methods.__index = Methods

-- deps:
--   now() wall-clock seconds; clock() precise seconds
--   queue (SendQueue); budget (InboundBudget); peers (OpenGroupPeers); listings (OpenGroupListings)
--   broadcast(message, distribution); shard(); level(); clientVersion
--   isMe(name); short(name); isIgnored(name); inGuild(); groupDistribution() -> "PARTY"|"RAID"|nil
--   inCombat(); newToken(); random(n) -> 1..n; passive (true when OpenGroup itself is loaded: listen only)
--   digests (optional): onFinderDigest(reporter, data), onChatDigest(reporter, data)
--   own (optional): message() -> the player's own listing to send, or nil
--   asks (optional): onAsk(sender, data) for join requests
function Node.new(deps)
    return setmetatable({
        deps = deps,
        probed = {},
        answeredAt = {},
        sentTo = {},
        pings = {},
        pingResults = {},
        lastShard = nil,
        shardToldAt = nil,
        groupHelloAt = nil,
        nearbyQueue = {},
        nearbyAsked = {},
        stats = { received = 0, malformed = 0, overBudget = 0, ignored = 0, relayed = 0, kinds = {}, probes = {} },
    }, Methods)
end

-- Listen only while OpenGroup itself is loaded; nothing at all while the player has turned it off.
function Methods:silent()
    return self.deps.passive or self.off == true
end

-- on: false stops every send and ignores everything received until it is turned back on.
function Methods:setEnabled(on)
    self.off = not on
end

function Methods:send(target, message, lane)
    if self:silent() or not message or type(target) ~= "string" or target == "" or self.deps.isMe(target) then
        return false
    end
    return self.deps.queue:enqueue(target, message, lane)
end

function Methods:broadcast(message, distribution)
    if self:silent() then
        return false
    end
    self.deps.broadcast(message, distribution)
    return true
end

function Methods:helloMessage()
    return Codec.encode.hello(self.deps.shard(), self.deps.level(), self.deps.clientVersion)
end

function Methods:answerMessage()
    return Codec.encode.answer(self.deps.shard(), self.deps.level(), self.deps.clientVersion)
end

function Methods:noteSent(target)
    self.sentTo[self.deps.short(target)] = self.deps.now()
end

-- A hello to someone who may run OpenGroup; only OpenGroup users answer.
function Methods:probe(name, reason)
    if self:silent() or type(name) ~= "string" or name == "" then
        return false
    end
    if self.deps.peers:get(name) or self.deps.isMe(name) or self.deps.isIgnored(name) then
        return false
    end
    local now = self.deps.now()
    local at = self.probed[name]
    if at and now - at < Node.PROBE_GAP then
        return false
    end
    self.probed[name] = now
    self.stats.probes[reason] = (self.stats.probes[reason] or 0) + 1
    return self:send(name, self:helloMessage(), SendQueue.SLOW)
end

function Methods:excluded()
    return function(name)
        return self.deps.isIgnored(name)
    end
end

function Methods:sharePeers(to, toShard)
    local list = self.deps.peers:shareList(to, toShard, Node.SHARE_PEERS, self:excluded())
    for first = 1, #list, Codec.MAX_PEERS do
        local chunk = {}
        for index = first, math.min(#list, first + Codec.MAX_PEERS - 1) do
            chunk[#chunk + 1] = list[index]
        end
        self:send(to, Codec.encode.peers(chunk))
    end
end

-- Live peers to pass a listing or delist to: other shards than the listing's first, never the sender
-- or the leader, shuffled within each group.
function Methods:relayTargets(listing, sender)
    local far, near = {}, {}
    for _, name in ipairs(self.deps.peers:recent(ns.OpenGroupPeers.MAX, true, self:excluded())) do
        if name ~= sender and name ~= listing.leader then
            local group = self.deps.peers:get(name).shard ~= listing.shard and far or near
            group[#group + 1] = name
        end
    end
    local out = {}
    for _, group in ipairs({ far, near }) do
        table.sort(group)
        for index = #group, 2, -1 do
            local swap = self.deps.random(index)
            group[index], group[swap] = group[swap], group[index]
        end
        for _, name in ipairs(group) do
            if #out >= Node.RELAY_TARGETS then
                return out
            end
            out[#out + 1] = name
        end
    end
    return out
end

function Methods:relay(message, listing, sender)
    for _, name in ipairs(self:relayTargets(listing, sender)) do
        if self:send(name, message) then
            self.stats.relayed = self.stats.relayed + 1
        end
    end
end

function Methods:sendKnownListings(to)
    local listings = self.deps.listings
    for _, listing in ipairs(listings:fresh(Node.KNOWN_LISTINGS_ON_HELLO, to)) do
        self:send(to, Codec.encode.listing(listings:forwardCopy(listing)))
    end
end

function Methods:sendOwnListing(to)
    local message = self.deps.own and self.deps.own:message()
    if message then
        self:send(to, message)
    end
end

function Methods:learnPeer(sender, data)
    local isNew = self.deps.peers:get(sender) == nil
    self.deps.peers:add(sender, data.shard, data.level, data.clientVersion)
    self.probed[sender] = nil
    return isNew
end

local handlers = {}

function handlers:H1(data, sender)
    self:learnPeer(sender, data)
    local now = self.deps.now()
    local answered = self.answeredAt[sender]
    if answered and now - answered < Node.ANSWER_GAP then
        return
    end
    self.answeredAt[sender] = now
    self:send(sender, self:answerMessage())
    self:sendOwnListing(sender)
    self:sendKnownListings(sender)
    self:sharePeers(sender, data.shard)
end

function handlers:A1(data, sender)
    self:sendOwnListing(sender)
    if self:learnPeer(sender, data) then
        self:sharePeers(sender, data.shard)
    end
end

function handlers:X1(data, sender)
    self.deps.peers:touch(sender)
    local probed = 0
    for _, peer in ipairs(data.peers) do
        if probed >= Node.PROBES_PER_INTRODUCTION then
            return
        end
        if self:probe(peer.name, "introduced") then
            probed = probed + 1
        end
    end
end

function handlers:P1(data, sender)
    self:send(sender, Codec.encode.pong(data.token, self.deps.shard()))
end

function handlers:Q1(data, sender)
    local ping = self.pings[data.token]
    if ping then
        self.pings[data.token] = nil
        self.pingResults[#self.pingResults + 1] =
            { name = sender, shard = data.shard, seconds = self.deps.clock() - ping.at }
        if #self.pingResults > Node.MAX_PING_RESULTS then
            table.remove(self.pingResults, 1)
        end
    end
    self.deps.peers:add(sender, data.shard)
end

function handlers:L1(listing, sender)
    if self.deps.peers:get(sender) then
        self.deps.peers:touch(sender)
    else
        self.deps.peers:add(sender)
    end
    if self.deps.isMe(listing.leader) or self.deps.isIgnored(listing.leader) then
        return
    end
    -- From the leader: the name the game reports for the sender is the reliable spelling.
    if listing.hops == 0 then
        listing.leader = sender
    end
    local stored, askLeader = self.deps.listings:observe(listing, sender)
    if askLeader then
        self:send(stored.leader, self:helloMessage(), SendQueue.SLOW)
    end
    if stored and stored.hops < Listings.MAX_HOPS then
        self:relay(Codec.encode.listing(self.deps.listings:forwardCopy(stored)), stored, sender)
    end
end

-- Digests come from reporters on other shards; the player's own shard is seen first-hand.
local function fromOtherShard(self, data, sender)
    if not self.deps.digests or not self.deps.peers:get(sender) then
        return false
    end
    self.deps.peers:touch(sender)
    return data.shard > 0 and data.shard ~= self.deps.shard()
end

function handlers:F1(data, sender)
    if fromOtherShard(self, data, sender) then
        self.deps.digests:onFinderDigest(sender, data)
    end
end

function handlers:C1(data, sender)
    if fromOtherShard(self, data, sender) then
        self.deps.digests:onChatDigest(sender, data)
    end
end

function handlers:J1(data, sender)
    if self.deps.asks then
        self.deps.asks:onAsk(sender, data)
    end
end

function handlers:U1(data, sender, message)
    local removed = self.deps.listings:remove(data.leader, data.seq, sender)
    if removed and data.seq > 0 then
        self:relay(message, removed, sender)
    end
end

function Methods:receive(message, distribution, sender)
    if self.off or type(message) ~= "string" or type(sender) ~= "string" or sender == "" or self.deps.isMe(sender) then
        return
    end
    if GROUP_DISTRIBUTIONS[distribution] then
        if message:sub(1, 3) ~= "H1;" then
            return
        end
    elseif distribution ~= "WHISPER" then
        return
    end
    if self.deps.isIgnored(sender) then
        self.stats.ignored = self.stats.ignored + 1
        return
    end
    if not self.deps.budget:spend(sender) then
        self.stats.overBudget = self.stats.overBudget + 1
        return
    end
    local kind, data = Codec.decode(message)
    if not kind then
        self.stats.malformed = self.stats.malformed + 1
        return
    end
    self.stats.received = self.stats.received + 1
    self.stats.kinds[kind] = (self.stats.kinds[kind] or 0) + 1
    local handler = handlers[kind]
    if handler then
        handler(self, data, sender, message)
    end
end

function Methods:greetKnownPeers()
    for _, name in ipairs(self.deps.peers:recent(Node.LOGIN_HELLO_PEERS, false, self:excluded())) do
        self:send(name, self:helloMessage())
    end
    if self.deps.inGuild() then
        self:broadcast(self:helloMessage(), "GUILD")
    end
    self:greetGroup()
end

function Methods:greetGroup()
    local distribution = self.deps.groupDistribution()
    if not distribution then
        return false
    end
    local now = self.deps.now()
    if self.groupHelloAt and now - self.groupHelloAt < Node.GROUP_HELLO_GAP then
        return false
    end
    self.groupHelloAt = now
    return self:broadcast(self:helloMessage(), distribution)
end

function Methods:greetFriends(names)
    local probed = 0
    for _, name in ipairs(names) do
        if self:probe(name, "friend") then
            probed = probed + 1
        end
    end
    return probed
end

function Methods:noteWhisperPartner(name)
    return self:probe(name, "whisper")
end

-- The author of a group post in a public channel.
function Methods:noteChatAuthor(name)
    return self:probe(name, "chat")
end

-- Names from the player's own /who results.
function Methods:noteWhoResults(names)
    local probed = 0
    for _, name in ipairs(names) do
        if probed >= Node.WHO_PROBES then
            break
        end
        if self:probe(name, "who") then
            probed = probed + 1
        end
    end
    return probed
end

-- A player seen nearby (mouseover or nameplate): queued, asked at most once per session.
function Methods:noteNearby(name)
    if self:silent() or type(name) ~= "string" or name == "" then
        return false
    end
    if self.deps.peers:get(name) or self.nearbyAsked[name] or self.deps.isMe(name) then
        return false
    end
    for _, queued in ipairs(self.nearbyQueue) do
        if queued == name then
            return false
        end
    end
    self.nearbyQueue[#self.nearbyQueue + 1] = name
    if #self.nearbyQueue > Node.NEARBY_QUEUE then
        table.remove(self.nearbyQueue, 1)
    end
    return true
end

-- Says hello to the next queued nearby player; call every couple of seconds.
function Methods:nearbyTick()
    if self.deps.inCombat() then
        return false
    end
    while #self.nearbyQueue > 0 do
        local name = table.remove(self.nearbyQueue, 1)
        if not self.deps.peers:get(name) and not self.nearbyAsked[name] then
            self.nearbyAsked[name] = true
            if self:probe(name, "nearby") then
                return true
            end
        end
    end
    return false
end

-- Call when the shard may have changed; tells recent peers our new shard.
function Methods:refreshShard()
    local shard = self.deps.shard()
    if shard <= 0 or shard == self.lastShard then
        return false
    end
    local previous = self.lastShard
    self.lastShard = shard
    local now = self.deps.now()
    if previous and previous > 0 and not (self.shardToldAt and now - self.shardToldAt < Node.SHARD_HELLO_GAP) then
        self.shardToldAt = now
        for _, name in ipairs(self.deps.peers:recent(Node.SHARD_HELLO_PEERS, true, self:excluded())) do
            self:send(name, self:helloMessage(), SendQueue.SLOW)
        end
    end
    return true
end

-- A "No player named X" system line: true when it answers a whisper of ours (hide it).
function Methods:noteMissedWhisper(name)
    local short = self.deps.short(name)
    local at = short and self.sentTo[short]
    if not at or self.deps.now() - at > Node.MISS_WINDOW then
        return false
    end
    self.deps.peers:markOffline(short)
    return true
end

function Methods:ping(name)
    if self:silent() or type(name) ~= "string" or name == "" then
        return nil
    end
    local token = self.deps.newToken()
    local count = 0
    for _ in pairs(self.pings) do
        count = count + 1
    end
    if count >= Node.MAX_PENDING_PINGS then
        return nil
    end
    self.pings[token] = { to = name, at = self.deps.clock() }
    self:send(name, Codec.encode.ping(token))
    return token
end

local function forgetOlderThan(map, now, seconds, field)
    for key, value in pairs(map) do
        local at = field and value[field] or value
        if now - at > seconds then
            map[key] = nil
        end
    end
end

function Methods:tick()
    local now = self.deps.now()
    self.deps.peers:prune()
    self.deps.budget:prune()
    self.deps.listings:expire()
    forgetOlderThan(self.answeredAt, now, 2 * Node.ANSWER_GAP)
    forgetOlderThan(self.sentTo, now, Node.MISS_WINDOW)
    forgetOlderThan(self.probed, now, Node.PROBE_GAP)
    forgetOlderThan(self.pings, self.deps.clock(), Node.MISS_WINDOW, "at")
end

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for key, item in pairs(value) do
        out[key] = copy(item)
    end
    return out
end

function Methods:status(maxPeers)
    local queue = self.deps.queue
    local peers = {}
    for _, name in ipairs(self.deps.peers:recent(maxPeers or 10)) do
        local entry = self.deps.peers:get(name)
        peers[#peers + 1] = {
            name = name,
            shard = entry.shard,
            level = entry.level,
            seen = entry.seen,
            version = entry.version,
            live = self.deps.peers:isLive(name),
        }
    end
    return {
        passive = self.deps.passive == true,
        enabled = not self.off,
        shard = self.deps.shard(),
        peerCount = self.deps.peers:count(),
        peers = peers,
        queued = queue:size(),
        sent = copy(queue.stats),
        lastRefusal = queue.lastRefusal,
        received = copy(self.stats),
        pings = copy(self.pingResults),
        nearbyQueued = #self.nearbyQueue,
        listingCount = self.deps.listings:count(),
        listingStats = copy(self.deps.listings.stats),
    }
end
