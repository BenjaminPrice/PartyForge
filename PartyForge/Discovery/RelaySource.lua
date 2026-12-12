local _, ns = ...

-- Digests OpenGroup reporters send from other shards: their Group Finder groups (F1) and their
-- LookingForGroup posts (C1). Everything here is second-hand. A reporter's finished digest
-- replaces what it sent before; entries also leave once they are older than their keep time.
-- Relayed posts share the chat source's keys: a post seen first-hand is never overwritten, and
-- a first-hand post that arrives later replaces a relayed one.
local RelaySource = {
    SOURCE = "relay",
    FINDER_KEEP_SECONDS = 300,
}
ns.RelaySource = RelaySource

local ChatSource = ns.ChatSource
local OpenGroupSource = ns.OpenGroupSource

local Methods = {}
Methods.__index = Methods

-- deps: store (DiscoveryStore); now(); isMe(name); isIgnored(name)
function RelaySource.new(deps)
    return setmetatable({ deps = deps, held = {}, pending = {} }, Methods)
end

function RelaySource.key(leader)
    return RelaySource.SOURCE .. ":" .. leader
end

local function kindOf(size)
    return size > 1 and "group" or "player"
end

local function finderListing(item, reporter, shard, sentAt)
    local activities = {}
    if item.activity > 0 then
        activities[1] = item.activity
    end
    for _, id in ipairs(item.moreActivities) do
        activities[#activities + 1] = id
    end
    return {
        key = RelaySource.key(item.leader),
        source = RelaySource.SOURCE,
        owner = { name = item.leader },
        kind = kindOf(item.size),
        activities = activities,
        size = item.size,
        roles = OpenGroupSource.rolesFrom(item.need),
        title = { status = "unavailable" },
        note = { status = "unavailable" },
        where = { shard = shard },
        freshness = { sentAt = sentAt, expiresAt = sentAt + RelaySource.FINDER_KEEP_SECONDS },
        trust = { confirmed = false, hops = 1, via = reporter },
        reachability = { contact = "whisper", structuredRequest = false },
    }
end

local function chatListing(item, reporter, shard, sentAt)
    return {
        key = ChatSource.key(item.author),
        source = ChatSource.SOURCE,
        owner = { name = item.author },
        kind = kindOf(item.size),
        activities = item.activity > 0 and { item.activity } or {},
        size = item.size,
        roles = OpenGroupSource.rolesFrom(item.need),
        title = { status = "notProvided" },
        note = { status = "text", text = item.text },
        where = { shard = shard, channel = "LookingForGroup" },
        freshness = { sentAt = sentAt, expiresAt = sentAt + ChatSource.KEEP_SECONDS },
        trust = { confirmed = false, hops = 1, via = reporter },
        reachability = { contact = "whisper", structuredRequest = false },
    }
end

-- Whether the store still holds this module's copy of key (not a first-hand entry put over it).
function Methods:holds(key)
    local entry = self.held[key]
    local stored = entry and self.deps.store:get(key)
    return stored ~= nil and stored.trust.hops == 1 and stored.trust.via == entry.reporter
end

function Methods:drop(key)
    if self:holds(key) then
        self.deps.store:remove(key)
    end
    self.held[key] = nil
end

-- Removes every listing this source put in the store.
function Methods:clear()
    for key in pairs(self.held) do
        self:drop(key)
    end
    self.pending = {}
end

function Methods:accept(listing, reporter, digestKind)
    local current = self.deps.store:get(listing.key)
    if current and current.trust.hops == 0 then
        return false
    end
    if self.held[listing.key] and not self:holds(listing.key) then
        self.held[listing.key] = nil
    end
    self.deps.store:put(listing)
    self.held[listing.key] = { reporter = reporter, kind = digestKind, expiresAt = listing.freshness.expiresAt }
    return true
end

-- The last part of a reporter's digest: its entries of that kind not in this digest are gone.
function Methods:finishDigest(reporter, digestKind, seen)
    for key, entry in pairs(self.held) do
        if entry.reporter == reporter and entry.kind == digestKind and not seen[key] then
            self:drop(key)
        end
    end
end

function Methods:receive(reporter, data, digestKind, build, nameOf)
    local pendingKey = digestKind .. ":" .. reporter
    local pending = self.pending[pendingKey]
    if not pending or pending.digest ~= data.digest then
        pending = { digest = data.digest, seen = {} }
        self.pending[pendingKey] = pending
    end
    local now = self.deps.now()
    for _, item in ipairs(data.items) do
        local name = nameOf(item)
        if not self.deps.isMe(name) and not self.deps.isIgnored(name) then
            local listing = build(item, reporter, data.shard, now - item.age)
            if self:accept(listing, reporter, digestKind) then
                pending.seen[listing.key] = true
            end
        end
    end
    if data.part == data.parts then
        self:finishDigest(reporter, digestKind, pending.seen)
        self.pending[pendingKey] = nil
    end
end

-- data: decoded F1 from a reporter on another shard.
function Methods:onFinderDigest(reporter, data)
    self:receive(reporter, data, "finder", finderListing, function(item)
        return item.leader
    end)
end

-- data: decoded C1 from a reporter on another shard.
function Methods:onChatDigest(reporter, data)
    self:receive(reporter, data, "chat", chatListing, function(item)
        return item.author
    end)
end

function Methods:expire()
    local now = self.deps.now()
    for key, entry in pairs(self.held) do
        if now >= entry.expiresAt then
            self:drop(key)
        end
    end
end

function Methods:status()
    local out = { finder = 0, chat = 0 }
    for key, entry in pairs(self.held) do
        if self:holds(key) then
            out[entry.kind] = out[entry.kind] + 1
        end
    end
    return out
end
