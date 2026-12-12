local _, ns = ...

local Listings = {
    MAX = 300,
    MAX_AGE = ns.OpenGroupCodec.MAX_AGE,
    MAX_HOPS = 2,
    REFRESH_GAP = 45,
    CONFIRM_WAIT = 60,
    VERIFY_FORGET = 1800,
}
ns.OpenGroupListings = Listings

local Methods = {}
Methods.__index = Methods

-- deps: now() wall-clock seconds; onChange(listing) and onRemove(leader), both optional
function Listings.new(deps)
    return setmetatable({
        deps = deps,
        onChange = deps.onChange or function() end,
        onRemove = deps.onRemove or function() end,
        items = {},
        directAt = {},
        verifyAt = {},
        stats = { stored = 0, stale = 0, delisted = 0, expired = 0, unconfirmedDropped = 0 },
    }, Methods)
end

function Methods:get(leader)
    return self.items[leader]
end

-- Forgets every listing without announcing removals.
function Methods:clear()
    self.items, self.directAt, self.verifyAt = {}, {}, {}
end

function Methods:count()
    local total = 0
    for _ in pairs(self.items) do
        total = total + 1
    end
    return total
end

local function isNewer(held, listing)
    return held == nil or listing.seq > held.seq
end

-- The same listing sent again by its leader, at least REFRESH_GAP after the copy we hold.
local function isRefresh(held, listing, now)
    return held ~= nil and listing.seq == held.seq and (now - listing.age) > held.got + Listings.REFRESH_GAP
end

function Methods:evictOldest()
    local oldest
    for leader, item in pairs(self.items) do
        if not oldest or item.got < self.items[oldest].got then
            oldest = leader
        end
    end
    self.items[oldest] = nil
    self.onRemove(oldest)
end

-- A decoded L1 listing whose leader is already resolved (the sender when hops is 0).
-- Returns the stored listing (nil when stale) and whether the leader should be asked to confirm.
function Methods:observe(listing, via)
    local now = self.deps.now()
    local leader = listing.leader
    local held = self.items[leader]
    if listing.hops == 0 and held and held.unconfirmed and listing.seq >= held.seq then
        held.unconfirmed = nil
        self.directAt[leader], self.verifyAt[leader] = now, nil
        self.onChange(held)
    end
    if not (isNewer(held, listing) or isRefresh(held, listing, now)) then
        self.stats.stale = self.stats.stale + 1
        return nil, false
    end
    listing.got = now - listing.age
    listing.via = via
    local askLeader = false
    if listing.hops == 0 then
        self.directAt[leader], self.verifyAt[leader] = now, nil
    elseif not (self.directAt[leader] and now - self.directAt[leader] < Listings.MAX_AGE) then
        listing.unconfirmed = true
        if not self.verifyAt[leader] then
            self.verifyAt[leader] = now
            askLeader = true
        end
    end
    self.items[leader] = listing
    self.onChange(listing)
    self.stats.stored = self.stats.stored + 1
    if not held and self:count() > Listings.MAX then
        self:evictOldest()
    end
    return listing, askLeader
end

-- A U1 delist; the held listing is looked up by leader, then by sender. Returns the removed listing.
function Methods:remove(leader, seq, sender)
    local held = self.items[leader] or self.items[sender]
    if not held or seq < held.seq then
        return nil
    end
    self.items[held.leader] = nil
    self.onRemove(held.leader)
    self.stats.delisted = self.stats.delisted + 1
    return held
end

-- A copy for passing on: one more hop (at most MAX_HOPS), age counted from when the leader last sent it.
function Methods:forwardCopy(listing)
    local out = {}
    for key, value in pairs(listing) do
        out[key] = value
    end
    out.age = self.deps.now() - listing.got
    out.hops = math.min(Listings.MAX_HOPS, listing.hops + 1)
    out.got, out.via, out.unconfirmed = nil, nil, nil
    return out
end

local function newestFirst(items)
    local list = {}
    for _, item in pairs(items) do
        list[#list + 1] = item
    end
    table.sort(list, function(a, b)
        if a.got ~= b.got then
            return a.got > b.got
        end
        return a.leader < b.leader
    end)
    return list
end

-- Up to max listings younger than MAX_AGE, newest first, not led by `except`.
function Methods:fresh(max, except)
    local now = self.deps.now()
    local out = {}
    for _, item in ipairs(newestFirst(self.items)) do
        if #out >= max then
            break
        end
        if now - item.got < Listings.MAX_AGE and item.leader ~= except then
            out[#out + 1] = item
        end
    end
    return out
end

function Methods:expire()
    local now = self.deps.now()
    for leader, item in pairs(self.items) do
        if now - item.got > Listings.MAX_AGE then
            self.items[leader] = nil
            self.stats.expired = self.stats.expired + 1
            self.onRemove(leader)
        end
    end
    for leader, asked in pairs(self.verifyAt) do
        local item = self.items[leader]
        if item and item.unconfirmed and now - asked > Listings.CONFIRM_WAIT then
            self.items[leader] = nil
            self.stats.unconfirmedDropped = self.stats.unconfirmedDropped + 1
            self.onRemove(leader)
        end
        if now - asked > Listings.VERIFY_FORGET then
            self.verifyAt[leader] = nil
        end
    end
    for leader, at in pairs(self.directAt) do
        if now - at >= Listings.MAX_AGE then
            self.directAt[leader] = nil
        end
    end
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

-- Copies, newest first; age is seconds since the leader last sent the listing.
-- title and note are nil when the sender left the field out, "" when it was empty.
function Methods:snapshot(max)
    local now = self.deps.now()
    local out = {}
    for _, item in ipairs(newestFirst(self.items)) do
        if max and #out >= max then
            break
        end
        local entry = copy(item)
        entry.age = now - item.got
        entry.got = nil
        entry.unconfirmed = item.unconfirmed == true
        out[#out + 1] = entry
    end
    return out
end
