local _, ns = ...

-- Normalized listings from every source, one entry per source observation. Nothing is merged
-- across sources and nothing is saved; entries from different sources that look like the same
-- group are linked through `related`.
local Store = {
    MAX = 500,
}
ns.DiscoveryStore = Store

local Methods = {}
Methods.__index = Methods

-- deps: now() wall-clock seconds; catalog() -> Catalog
function Store.new(deps)
    return setmetatable({
        deps = deps,
        items = {},
        count = 0,
        changes = 0,
        listeners = {},
        listenerErrors = 0,
    }, Methods)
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

function Methods:changed()
    self.changes = self.changes + 1
    for _, listener in ipairs(self.listeners) do
        if not pcall(listener, self.changes) then
            self.listenerErrors = self.listenerErrors + 1
        end
    end
end

-- fn(revision) runs after every change.
function Methods:subscribe(fn)
    self.listeners[#self.listeners + 1] = fn
end

function Methods:revision()
    return self.changes
end

function Methods:dropOldest()
    local oldestKey
    for key, item in pairs(self.items) do
        if not oldestKey or item.freshness.sentAt < self.items[oldestKey].freshness.sentAt then
            oldestKey = key
        end
    end
    self.items[oldestKey] = nil
    self.count = self.count - 1
end

function Methods:put(listing)
    if not self.items[listing.key] then
        self.count = self.count + 1
    end
    self.items[listing.key] = copy(listing)
    if self.count > Store.MAX then
        self:dropOldest()
    end
    self:changed()
end

function Methods:removeSource(source)
    local removed = false
    for key, item in pairs(self.items) do
        if item.source == source then
            self.items[key] = nil
            self.count = self.count - 1
            removed = true
        end
    end
    if removed then
        self:changed()
    end
end

function Methods:countSource(source)
    local total = 0
    for _, item in pairs(self.items) do
        if item.source == source then
            total = total + 1
        end
    end
    return total
end

function Methods:remove(key)
    if not self.items[key] then
        return false
    end
    self.items[key] = nil
    self.count = self.count - 1
    self:changed()
    return true
end

-- The name without a realm suffix, lowercased; nil when unknown.
local function identity(name)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    return (name:match("^([^%-]+)") or name):lower()
end

local function shareActivity(a, b)
    for _, left in ipairs(a.activities) do
        for _, right in ipairs(b.activities) do
            if left == right then
                return true
            end
        end
    end
    return false
end

-- Keys of entries from other sources with the same leader and a shared activity.
function Methods:relatedKeys(item)
    local name = identity(item.owner.name)
    local out = {}
    if not name then
        return out
    end
    for key, other in pairs(self.items) do
        if other.source ~= item.source and identity(other.owner.name) == name and shareActivity(item, other) then
            out[#out + 1] = key
        end
    end
    table.sort(out)
    return out
end

-- Names and kinds of the listing's activities from the current catalog, and related entries.
function Methods:describe(item)
    local catalog = self.deps.catalog()
    local out = copy(item)
    out.freshness.age = self.deps.now() - item.freshness.sentAt
    out.related = self:relatedKeys(item)
    out.activityInfo = {}
    for index, id in ipairs(item.activities) do
        local known = catalog:get(id)
        out.activityInfo[index] = {
            id = id,
            name = catalog:name(id),
            kind = known and known.kind,
            known = known ~= nil,
            levelMin = known and known.levelMin,
            levelMax = known and known.levelMax,
            size = known and known.size,
        }
    end
    return out
end

function Methods:get(key)
    local item = self.items[key]
    return item and self:describe(item)
end

local function anyActivity(listing, wanted)
    for _, id in ipairs(listing.activities) do
        if wanted[id] then
            return true
        end
    end
    return false
end

-- true when the level fits a known range, nil when no activity has a known range.
-- A level range the listing states wins over its activities' suggested ranges.
local function levelFits(listing, level)
    if listing.levelMin and listing.levelMax then
        return level >= listing.levelMin and level <= listing.levelMax
    end
    local known = false
    for _, info in ipairs(listing.activityInfo) do
        if info.levelMin and info.levelMax then
            known = true
            if level >= info.levelMin and level <= info.levelMax then
                return true
            end
        end
    end
    if known then
        return false
    end
    return nil
end

local function toSet(list)
    if not list then
        return nil
    end
    local set = {}
    for _, value in ipairs(list) do
        set[value] = true
    end
    return set
end

-- filter (all optional): kinds, activities (ids), sources: lists; role: "tank"|"healer"|"damage";
-- level: number; confirmedOnly: boolean. Entries included only because a role or level range is
-- unknown or guessed carry uncertain.role / uncertain.level. Newest first.
function Methods:list(filter)
    filter = filter or {}
    local kinds, activities, sources = toSet(filter.kinds), toSet(filter.activities), toSet(filter.sources)
    local out = {}
    for _, item in pairs(self.items) do
        local keep = (not kinds or kinds[item.kind])
            and (not sources or sources[item.source])
            and (not activities or anyActivity(item, activities))
            and (not filter.confirmedOnly or item.trust.confirmed)
        local listing = keep and self:describe(item)
        if listing and filter.role then
            local value = item.roles[filter.role]
            if value == false then
                listing = nil
            elseif value == nil or (item.guessed and item.guessed.roles) then
                listing.uncertain = listing.uncertain or {}
                listing.uncertain.role = true
            end
        end
        if listing and filter.level then
            local fits = levelFits(listing, filter.level)
            if fits == false then
                listing = nil
            elseif fits == nil then
                listing.uncertain = listing.uncertain or {}
                listing.uncertain.level = true
            end
        end
        if listing then
            out[#out + 1] = listing
        end
    end
    table.sort(out, function(a, b)
        if a.freshness.sentAt ~= b.freshness.sentAt then
            return a.freshness.sentAt > b.freshness.sentAt
        end
        return a.key < b.key
    end)
    return out
end

function Methods:size()
    return self.count
end
