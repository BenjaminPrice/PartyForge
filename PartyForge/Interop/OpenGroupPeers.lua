local _, ns = ...

local Peers = {
    KEEP_SECONDS = 7 * 24 * 3600,
    MAX = 600,
    OFFLINE_SECONDS = 600,
    SHARE_RECENT_SECONDS = 2 * 24 * 3600,
    SHARE_CANDIDATES = 60,
}
ns.OpenGroupPeers = Peers

local Methods = {}
Methods.__index = Methods

local function validEntry(name, entry)
    return type(name) == "string"
        and name ~= ""
        and type(entry) == "table"
        and type(entry.shard) == "number"
        and type(entry.level) == "number"
        and type(entry.seen) == "number"
        and (entry.version == nil or type(entry.version) == "string")
end

-- saved: the per-faction table persisted in SavedVariables; invalid entries are removed.
-- deps: now() wall-clock seconds, short(name), isMe(name)
function Peers.new(saved, deps)
    for name, entry in pairs(saved) do
        if not validEntry(name, entry) or deps.isMe(name) then
            saved[name] = nil
        end
    end
    return setmetatable({ saved = saved, deps = deps, offline = {} }, Methods)
end

function Methods:get(name)
    return self.saved[name]
end

function Methods:add(name, shard, level, version)
    local entry = self.saved[name] or { shard = 0, level = 0 }
    entry.shard = shard or entry.shard
    entry.level = level or entry.level
    entry.seen = self.deps.now()
    if version and version ~= "" then
        entry.version = version
    end
    self.saved[name] = entry
    self.offline[name] = nil
    return entry
end

function Methods:touch(name)
    local entry = self.saved[name]
    if entry then
        entry.seen = self.deps.now()
    end
end

function Methods:markOffline(shortName)
    local marked = false
    for name in pairs(self.saved) do
        if self.deps.short(name) == shortName then
            self.offline[name] = self.deps.now()
            marked = true
        end
    end
    return marked
end

function Methods:isLive(name)
    local since = self.offline[name]
    return self.saved[name] ~= nil and not (since and self.deps.now() - since < Peers.OFFLINE_SECONDS)
end

-- Forgets every known user, here and in the saved table.
function Methods:clear()
    for name in pairs(self.saved) do
        self.saved[name] = nil
    end
    self.offline = {}
end

-- The table holding the known users; PartyForgeDB keeps it only while the player wants them remembered.
function Methods:table()
    return self.saved
end

function Methods:count()
    local total = 0
    for _ in pairs(self.saved) do
        total = total + 1
    end
    return total
end

-- Names, most recently heard first. excluded(name) drops a name (e.g. ignored players).
function Methods:recent(max, liveOnly, excluded)
    local list = {}
    for name, entry in pairs(self.saved) do
        if (not liveOnly or self:isLive(name)) and not (excluded and excluded(name)) then
            list[#list + 1] = { name = name, seen = entry.seen }
        end
    end
    table.sort(list, function(a, b)
        if a.seen ~= b.seen then
            return a.seen > b.seen
        end
        return a.name < b.name
    end)
    local names = {}
    for index = 1, math.min(max or #list, #list) do
        names[index] = list[index].name
    end
    return names
end

-- Peers worth introducing to `to`: live, heard within two days, other shards first.
function Methods:shareList(to, toShard, max, excluded)
    local far, near = {}, {}
    local now = self.deps.now()
    for _, name in ipairs(self:recent(Peers.SHARE_CANDIDATES, true, excluded)) do
        local entry = self.saved[name]
        if name ~= to and now - entry.seen < Peers.SHARE_RECENT_SECONDS then
            local bucket = entry.shard ~= toShard and far or near
            bucket[#bucket + 1] = { name = name, shard = entry.shard }
        end
    end
    local out = {}
    for _, bucket in ipairs({ far, near }) do
        for _, peer in ipairs(bucket) do
            if #out < max then
                out[#out + 1] = peer
            end
        end
    end
    return out
end

function Methods:prune()
    local now = self.deps.now()
    for name, entry in pairs(self.saved) do
        if now - entry.seen > Peers.KEEP_SECONDS then
            self.saved[name] = nil
            self.offline[name] = nil
        end
    end
    if self:count() > Peers.MAX then
        local keep = {}
        for _, name in ipairs(self:recent(Peers.MAX)) do
            keep[name] = true
        end
        for name in pairs(self.saved) do
            if not keep[name] then
                self.saved[name] = nil
                self.offline[name] = nil
            end
        end
    end
end
