local _, ns = ...

-- Reads a public group post: what it is for, which activities, roles, group size and levels.
-- Anything inferred rather than stated is listed in `guessed`.
local ChatPost = {
    MAX_TEXT = 255,
    MAX_PHRASE_WORDS = 5,
    LEVEL_SLACK = 5,
    RAID_SIZES = { [5] = true, [10] = true, [20] = true, [40] = true },
}
ns.ChatPost = ChatPost

local GroupChat = ns.GroupChat
local Catalog = ns.Catalog

local CLASS_ROLES = {
    priest = "healer",
    druid = "healer",
    shaman = "healer",
    shammy = "healer",
    paladin = "healer",
    pala = "healer",
    pally = "healer",
    mage = "damage",
    lock = "damage",
    warlock = "damage",
    hunter = "damage",
    hunt = "damage",
    rogue = "damage",
}
local ROLES = { "tank", "healer", "damage" }

-- Drops a trailing partial UTF-8 character left by cutting at a byte count.
local function cut(text, bytes)
    if #text <= bytes then
        return text
    end
    local out = text:sub(1, bytes)
    local lead = out:find("[\192-\255][\128-\191]*$")
    if lead then
        local width = out:byte(lead) >= 240 and 4 or out:byte(lead) >= 224 and 3 or 2
        if #out - lead + 1 < width then
            out = out:sub(1, lead - 1)
        end
    end
    return out
end

local function fitsLevel(activity, level)
    if not activity or not activity.levelMin or not activity.levelMax then
        return true
    end
    return level >= activity.levelMin - ChatPost.LEVEL_SLACK and level <= activity.levelMax + ChatPost.LEVEL_SLACK
end

-- Longest phrases first; words inside a matched phrase are not matched again, so "sm cath" means
-- only the Cathedral. A phrase that means several activities keeps those that suit the reader's level.
local function findActivities(text, catalog, level)
    local words = {}
    for word in Catalog.normalize(text):gmatch("%S+") do
        words[#words + 1] = word
    end
    local used, found, seen, guessed = {}, {}, {}, false
    for length = math.min(ChatPost.MAX_PHRASE_WORDS, #words), 1, -1 do
        for first = 1, #words - length + 1 do
            local free = true
            for index = first, first + length - 1 do
                free = free and not used[index]
            end
            local ids = free and catalog:byAlias(table.concat(words, " ", first, first + length - 1)) or {}
            if #ids > 0 then
                for index = first, first + length - 1 do
                    used[index] = true
                end
                if #ids > 1 and level then
                    local suited = {}
                    for _, id in ipairs(ids) do
                        if fitsLevel(catalog:get(id), level) then
                            suited[#suited + 1] = id
                        end
                    end
                    if #suited > 0 then
                        ids = suited
                    end
                end
                guessed = guessed or #ids > 1
                for _, id in ipairs(ids) do
                    if not seen[id] then
                        seen[id] = true
                        found[#found + 1] = id
                    end
                end
            end
        end
    end
    return found, guessed
end

local function anyWord(text, list)
    for _, word in ipairs(list) do
        if GroupChat.has(text, word) then
            return true
        end
    end
    return false
end

-- Stated roles are true and the rest false; roles guessed from a class name are true and the
-- rest unknown; no roles at all stays unknown.
local function findRoles(text)
    local roles, stated = {}, false
    for _, role in ipairs(ROLES) do
        if anyWord(text, GroupChat.ROLE_WORDS[role]) then
            roles[role] = true
            stated = true
        end
    end
    if not stated and (GroupChat.has(text, "need all") or GroupChat.has(text, "all roles")) then
        roles = { tank = true, healer = true, damage = true }
        stated = true
    end
    if stated then
        for _, role in ipairs(ROLES) do
            roles[role] = roles[role] == true
        end
        return roles, false
    end
    local guessed = false
    for class, role in pairs(CLASS_ROLES) do
        if GroupChat.has(text, class .. "s?") then
            roles[role] = true
            guessed = true
        end
    end
    return roles, guessed
end

-- "need 2 more", "LF1M", "LF2", "LFM1": how many players a group still wants (1-4).
local function stillWanted(text)
    local count = text:match("lf%s?(%d)%s?m%f[^%w]")
        or text:match("lfm%s?(%d)%f[^%d]")
        or text:match("lf(%d)%f[^%d]")
        or text:match("need (%d) more")
        or text:match("%f[%w](%d) more%f[^%w]")
        or text:match("need (%d)%f[^%w]")
    count = tonumber(count)
    return count and count >= 1 and count <= 4 and count or nil
end

local function activitySize(catalog, activities)
    local size
    for _, id in ipairs(activities) do
        local activity = catalog:get(id)
        if not activity or not activity.size or (size and size ~= activity.size) then
            return nil
        end
        size = activity.size
    end
    return size
end

local function groupSize(text, catalog, activities)
    local have, of = text:match("(%d+)%s*/%s*(%d+)")
    have, of = tonumber(have), tonumber(of)
    if have and ChatPost.RAID_SIZES[of] and have >= 1 and have < of then
        return have, false
    end
    local wanted = stillWanted(text)
    if wanted then
        local full = activitySize(catalog, activities)
        return (full or 5) - wanted, full == nil
    end
    return nil, false
end

local function levelRange(text)
    local low, high = text:match("%f[%d](%d%d)%s*%-%s*(%d%d)%f[^%d]")
    if not low then
        low = text:match("%f[%d](%d%d)%+") or text:match("lvl%s*(%d%d)%f[^%d]") or text:match("level%s*(%d%d)%f[^%d]")
        high = low and 60
    end
    low, high = tonumber(low), tonumber(high)
    if not low or low < 1 or low > 60 or high < low or high > 60 then
        return nil, nil
    end
    return low, high
end

-- text: the chat line; catalog: a Catalog; level: the reader's level or nil.
-- Returns { kind, activities, roles, size, levelMin, levelMax, text, guessed } or nil.
function ChatPost.parse(text, catalog, level)
    local kind = GroupChat.classify(text)
    if not kind then
        return nil
    end
    local shown = GroupChat.plain(text)
    local words = " " .. shown:lower() .. " "
    local activities, activitiesGuessed = findActivities(shown, catalog, level)
    local roles, rolesGuessed = findRoles(words)
    local size, sizeGuessed = 1, false
    if kind == "group" then
        size, sizeGuessed = groupSize(words, catalog, activities)
    end
    local levelMin, levelMax = levelRange(words)
    return {
        kind = kind,
        activities = activities,
        roles = roles,
        size = size,
        levelMin = levelMin,
        levelMax = levelMax,
        text = cut(shown, ChatPost.MAX_TEXT),
        guessed = { activities = activitiesGuessed, roles = rolesGuessed, size = sizeGuessed },
    }
end
