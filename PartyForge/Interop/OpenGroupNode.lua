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
}
ns.OpenGroupNode = Node

local Codec = ns.OpenGroupCodec
local SendQueue = ns.SendQueue

local GROUP_DISTRIBUTIONS = { GUILD = true, PARTY = true, RAID = true }

local Methods = {}
Methods.__index = Methods

-- deps:
--   now() wall-clock seconds; clock() precise seconds
--   queue (SendQueue); budget (InboundBudget); peers (OpenGroupPeers)
--   broadcast(message, distribution); shard(); level(); clientVersion
--   isMe(name); short(name); isIgnored(name); inGuild(); groupDistribution() -> "PARTY"|"RAID"|nil
--   newToken(); passive (true when OpenGroup itself is loaded: listen only)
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
        stats = { received = 0, malformed = 0, overBudget = 0, ignored = 0, kinds = {}, probes = {} },
    }, Methods)
end

function Methods:send(target, message, lane)
    if self.deps.passive or not message or type(target) ~= "string" or target == "" or self.deps.isMe(target) then
        return false
    end
    return self.deps.queue:enqueue(target, message, lane)
end

function Methods:broadcast(message, distribution)
    if self.deps.passive then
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
    if self.deps.passive or type(name) ~= "string" or name == "" then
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
    self:sharePeers(sender, data.shard)
end

function handlers:A1(data, sender)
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

function Methods:receive(message, distribution, sender)
    if type(message) ~= "string" or type(sender) ~= "string" or sender == "" or self.deps.isMe(sender) then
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
        handler(self, data, sender)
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
    if self.deps.passive or type(name) ~= "string" or name == "" then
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
        shard = self.deps.shard(),
        peerCount = self.deps.peers:count(),
        peers = peers,
        queued = queue:size(),
        sent = copy(queue.stats),
        lastRefusal = queue.lastRefusal,
        received = copy(self.stats),
        pings = copy(self.pingResults),
    }
end
