local _, ns = ...

-- The activities the client offers, keyed by native activity id, with a kind, size, level range and
-- the names players use for them. Built from ActivitySource.read; holds no hard-coded activities.
local Catalog = {
    MATCHABLE_SIZES = { [5] = true, [10] = true },
}
ns.Catalog = Catalog

local KIND_BY_CATEGORY = { [2] = "dungeon", [114] = "raid", [116] = "zone", [118] = "battleground", [120] = "custom" }

local KIND_BY_CATEGORY_NAME = {
    { pattern = "dungeon", kind = "dungeon" },
    { pattern = "raid", kind = "raid" },
    { pattern = "battleground", kind = "battleground" },
    { pattern = "quest", kind = "zone" },
    { pattern = "custom", kind = "custom" },
}

-- English shorthand players use in chat, by native activity id.
local ALIASES = {
    [796] = { "wc" },
    [797] = { "scholo", "scholomance" },
    [798] = { "rfc" },
    [799] = { "dm", "vc", "deadmines" },
    [800] = { "sfk" },
    [801] = { "bfd" },
    [803] = { "gnomer", "gnome" },
    [804] = { "rfk" },
    [805] = { "sm", "sm gy", "smgy", "gy", "graveyard", "scarlet", "scarlet monastery" },
    [806] = { "rfd" },
    [807] = { "ulda", "uld" },
    [808] = { "zf", "zul farrak", "zulfarrak" },
    [809] = { "mara" },
    [810] = { "st", "sunken", "temple of atal hakkar" },
    [811] = { "brd" },
    [812] = { "lbrs", "brs", "blackrock spire" },
    [813] = { "dm", "dm e", "dme", "dm east", "dire maul", "dire maul east" },
    [814] = { "dm", "dm w", "dmw", "dm west", "dire maul", "dire maul west" },
    [815] = { "dm", "dm n", "dmn", "dm north", "tribute", "dire maul", "dire maul north" },
    [816] = { "strat", "strat live", "live strat", "strat main", "stratholme" },
    [827] = { "sm", "sm arm", "smarm", "armory", "arm", "scarlet", "scarlet monastery" },
    [828] = { "sm", "sm cath", "smcath", "cath", "cathedral", "scarlet", "scarlet monastery" },
    [829] = { "sm", "sm lib", "smlib", "lib", "library", "scarlet", "scarlet monastery" },
    [837] = { "ubrs", "brs", "blackrock spire" },
    [838] = { "ony", "onyxia" },
    [1603] = { "strat", "strat ud", "ud strat", "strat dead", "dead strat", "service gate", "stratholme" },
}

local Methods = {}
Methods.__index = Methods

-- Lowercase words separated by single spaces; apostrophes are dropped, other punctuation splits words.
function Catalog.normalize(text)
    if type(text) ~= "string" then
        return ""
    end
    return (text:lower():gsub("'", ""):gsub("[%c%p]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

local function kindOf(category)
    local kind = KIND_BY_CATEGORY[category and category.id]
    if kind then
        return kind
    end
    local name = Catalog.normalize(category and category.name)
    for _, entry in ipairs(KIND_BY_CATEGORY_NAME) do
        if name:find(entry.pattern, 1, true) then
            return entry.kind
        end
    end
    return "other"
end

local function positive(value)
    if type(value) == "number" and value > 0 then
        return value
    end
    return nil
end

local function addAlias(index, alias, id)
    alias = Catalog.normalize(alias)
    if alias == "" then
        return
    end
    local ids = index[alias] or {}
    for _, existing in ipairs(ids) do
        if existing == id then
            return
        end
    end
    ids[#ids + 1] = id
    index[alias] = ids
end

-- source: ActivitySource.read result.
function Catalog.new(source)
    local categories = {}
    for _, category in ipairs(source.categories or {}) do
        categories[category.id] = category
    end
    local catalog = setmetatable({ items = {}, aliasIndex = {}, categoryList = {} }, Methods)
    for _, category in ipairs(source.categories or {}) do
        catalog.categoryList[#catalog.categoryList + 1] = {
            id = category.id,
            name = category.name or ("Category " .. tostring(category.id)),
            kind = kindOf(category),
        }
    end
    for _, info in ipairs(source.activities or {}) do
        local category = categories[info.categoryID] or { id = info.categoryID }
        local shortName = info.shortName ~= "" and info.shortName or info.fullName
        local activity = {
            id = info.id,
            name = info.fullName,
            shortName = shortName,
            kind = kindOf(category),
            categoryID = info.categoryID,
            groupID = positive(info.groupFinderActivityGroupID),
            size = positive(info.maxNumPlayers),
            levelMin = positive(info.minLevelSuggestion),
            levelMax = positive(info.maxLevelSuggestion),
            mapID = positive(info.mapID),
            difficultyID = positive(info.difficultyID),
            aliases = {},
        }
        for _, alias in ipairs(ALIASES[info.id] or {}) do
            activity.aliases[#activity.aliases + 1] = alias
        end
        catalog.items[info.id] = activity
        addAlias(catalog.aliasIndex, info.fullName, info.id)
        addAlias(catalog.aliasIndex, shortName, info.id)
        for _, alias in ipairs(activity.aliases) do
            addAlias(catalog.aliasIndex, alias, info.id)
        end
    end
    for _, ids in pairs(catalog.aliasIndex) do
        table.sort(ids)
    end
    return catalog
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

function Methods:get(id)
    return copy(self.items[id])
end

function Methods:count()
    local total = 0
    for _ in pairs(self.items) do
        total = total + 1
    end
    return total
end

-- Activities of one kind (all when kind is nil), by level then name.
function Methods:list(kind)
    local out = {}
    for _, activity in pairs(self.items) do
        if kind == nil or activity.kind == kind then
            out[#out + 1] = copy(activity)
        end
    end
    table.sort(out, function(a, b)
        if (a.levelMin or 0) ~= (b.levelMin or 0) then
            return (a.levelMin or 0) < (b.levelMin or 0)
        end
        return a.name < b.name
    end)
    return out
end

-- The client's categories in the order it lists them: { id, name, kind }.
function Methods:categories()
    return copy(self.categoryList)
end

function Methods:name(id)
    local activity = self.items[id]
    if activity then
        return activity.name
    end
    return "Unknown activity " .. tostring(id)
end

-- Every activity a word or phrase may mean ("dm" means several), sorted by id.
function Methods:byAlias(text)
    return copy(self.aliasIndex[Catalog.normalize(text)] or {})
end

-- Whether automatic matchmaking may use the activity: known dungeons of five or ten players.
function Methods:matchable(id)
    local activity = self.items[id]
    return activity ~= nil and activity.kind == "dungeon" and Catalog.MATCHABLE_SIZES[activity.size] == true
end
