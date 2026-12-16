local _, ns = ...

-- Tells other PartyForge users about the player's queue entry and keeps the board of theirs.
-- Announcements go to recently heard PartyForge users, the party, the guild and the hidden queue
-- channel, again every ANNOUNCE_EVERY seconds while queued. First-hand news is passed on once to a few
-- PartyForge users: a new or changed entry or a withdrawal straight away, a repeated entry at most
-- every RELAY_EVERY seconds so passed-on copies stay fresher than the board's time limit.
local QueueNetwork = {
    ANNOUNCE_EVERY = 60,
    ANNOUNCE_TARGETS = 20,
    RELAY_TARGETS = 5,
    RELAY_EVERY = 120,
}
ns.QueueNetwork = QueueNetwork

local Codec = ns.QueueCodec

local Methods = {}
Methods.__index = Methods

-- deps:
--   clock() seconds; session (QueueSession); board (QueueBoard); budget (InboundBudget)
--   whisper(name, message) queues an addon whisper; broadcast(message, distribution) for PARTY/RAID/GUILD
--   channel: QueueChannel (join, leave, send)
--   peers(max) -> PartyForge users' names, most recently heard first
--   groupDistribution() -> "PARTY"|"RAID"|nil; inGuild() -> boolean
--   isMe(name); short(name); relayOn() -> whether passing others' entries on is allowed
--   catalog() for the match preview; forming(data, sender) takes the messages that form a group
function QueueNetwork.new(deps)
    return setmetatable({
        deps = deps,
        stats = { sent = 0, received = 0, relayed = 0, dropped = {} },
    }, Methods)
end

function Methods:drop(reason)
    self.stats.dropped[reason] = (self.stats.dropped[reason] or 0) + 1
end

function Methods:sendEverywhere(message)
    for _, name in ipairs(self.deps.peers(QueueNetwork.ANNOUNCE_TARGETS)) do
        self.deps.whisper(name, message)
        self.stats.sent = self.stats.sent + 1
    end
    local group = self.deps.groupDistribution()
    if group then
        self.deps.broadcast(message, group)
    end
    if self.deps.inGuild() then
        self.deps.broadcast(message, "GUILD")
    end
    self.deps.channel:send(Codec.PREFIX, message)
end

function Methods:announce()
    local announcement = self.deps.session:announcement()
    local message = announcement and Codec.encode.announce(announcement)
    if not message then
        return false
    end
    self:sendEverywhere(message)
    self.announcedAt = self.deps.clock()
    return true
end

function Methods:isQueued()
    return self.deps.session:isQueued()
end

-- Whether an entry fits in a message for as long as it could stay queued.
local function fits(activities, members)
    return Codec.encode.announce({
        hops = Codec.MAX_HOPS,
        session = string.rep("f", Codec.MAX_SESSION),
        revision = 999999999,
        waited = 999999999,
        activities = activities,
        members = members,
    }) ~= nil
end

-- members: { { name, roles } }, the player first. Returns false, changing nothing, for an entry that
-- can't be announced.
function Methods:join(activities, members)
    if not fits(activities, members) then
        return false
    end
    self.deps.session:join(activities, members)
    self.deps.channel:join()
    return self:announce()
end

function Methods:change(activities, members)
    if not fits(activities, members) then
        return false
    end
    self.deps.session:change(activities, members)
    return self:announce()
end

function Methods:leave()
    local withdraw = self.deps.session:leave()
    if withdraw then
        self:sendEverywhere(Codec.encode.withdraw(withdraw))
    end
    self.deps.channel:leave()
end

function Methods:relay(entry, sender, message)
    local sent = 0
    for _, name in ipairs(self.deps.peers(QueueNetwork.ANNOUNCE_TARGETS)) do
        if sent >= QueueNetwork.RELAY_TARGETS then
            return
        end
        local short = self.deps.short(name)
        if short ~= self.deps.short(sender) and short ~= self.deps.short(entry.owner) then
            self.deps.whisper(name, message)
            sent = sent + 1
            self.stats.relayed = self.stats.relayed + 1
        end
    end
end

function Methods:accept(entry, sender)
    if entry.hops == 0 and self.deps.short(sender) ~= self.deps.short(entry.owner) then
        self:drop("not owner")
        return
    end
    if self.deps.isMe(entry.owner) then
        self:drop("own")
        return
    end
    local board, pass = self.deps.board, false
    local firstHand = entry.hops == 0 and self.deps.relayOn()
    if entry.kind == "announce" then
        local result = board:apply(entry)
        if result == "new" or result == "updated" or result == "repeated" then
            local every = result == "repeated" and QueueNetwork.RELAY_EVERY or 0
            pass = firstHand and board:relayDue(entry.owner, every)
        else
            self:drop(result)
        end
    else
        pass = board:withdraw(entry) and firstHand
    end
    if pass then
        entry.hops = 1
        local encode = entry.kind == "announce" and Codec.encode.announce or Codec.encode.withdraw
        local message = encode(entry)
        if message then
            self:relay(entry, sender, message)
        end
    end
end

function Methods:receive(message, sender)
    if type(sender) ~= "string" or self.deps.isMe(sender) then
        return
    end
    if not self.deps.budget:spend(sender) then
        self:drop("budget")
        return
    end
    local entry = Codec.decode(message)
    if not entry then
        self:drop("malformed")
        return
    end
    self.stats.received = self.stats.received + 1
    if entry.kind == "announce" or entry.kind == "withdraw" then
        self:accept(entry, sender)
    else
        self.deps.forming(entry, sender)
    end
end

function Methods:tick()
    self.deps.board:expire()
    self.deps.budget:prune()
    if self.announcedAt and self.deps.clock() - self.announcedAt >= QueueNetwork.ANNOUNCE_EVERY then
        self:announce()
    end
end

-- The group the match engine would pick from what has been heard, the player's entry included.
function Methods:preview()
    local entries = self.deps.board:list()
    local own = self.deps.session:entry()
    if own then
        entries[#entries + 1] = own
    end
    return ns.Composer.find(entries, self.deps.catalog())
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

function Methods:status()
    local session = self.deps.session
    local own = session:announcement()
    local entries = self.deps.board:list()
    for _, entry in ipairs(entries) do
        entry.waited = math.floor(self.deps.clock() - entry.since)
    end
    return {
        queued = session:isQueued(),
        session = own and own.session,
        revision = own and own.revision,
        waited = own and own.waited,
        activities = own and own.activities,
        roles = own and own.members[1].roles,
        entries = entries,
        stats = copy(self.stats),
        preview = self:preview(),
    }
end
