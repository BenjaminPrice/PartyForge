local _, ns = ...

-- Public chat lines that advertise a group or ask for one: whether a line is a group post, and
-- whether it seeks players for a group or a group for a player. Nothing about the line is kept.
local GroupChat = {}
ns.GroupChat = GroupChat

local CHANNELS = { "^lookingforgroup", "^lfg", "^trade", "^general", "^world" }

local SALES = {
    "wts",
    "wtb",
    "wtt",
    "lfw",
    "selling",
    "buying",
    "boosts?",
    "boosting",
    "carry",
    "carries",
    "recruit",
    "recruiting",
    "lf guild",
    "lfguild",
    "guild lf",
    "apply",
}
local SERVICES = {
    "summons?",
    "portals?",
    "port",
    "enchanter",
    "enchanting",
    "enchants",
    "crafter",
    "crafting",
    "guild",
}
local TANK_WORDS = { "tanks?", "tnk", "mt", "prot", "tanque" }
local HEALER_WORDS =
    { "heals?", "healers?", "healz", "heala", "hps", "resto", "heiler", "soigneur", "sanador", "curandero" }
local DAMAGE_WORDS = { "dps", "dd", "rdps", "mdps", "casters?", "melee", "ranged", "damage", "dmg" }
local ROLE_WORDS = {}
for _, list in ipairs({ TANK_WORDS, HEALER_WORDS, DAMAGE_WORDS }) do
    for _, word in ipairs(list) do
        ROLE_WORDS[#ROLE_WORDS + 1] = word
    end
end
GroupChat.ROLE_WORDS = { tank = TANK_WORDS, healer = HEALER_WORDS, damage = DAMAGE_WORDS }
local CLASS_WORDS = {
    "priest",
    "druid",
    "shaman",
    "shammy",
    "paladin",
    "pala",
    "pally",
    "mage",
    "lock",
    "warlock",
    "hunter",
    "hunt",
    "rogue",
    "warrior",
}
local SEEKING_PLAYER = { "lfg", "lf group", "lf grp", "lf party", "looking for group", "looking for a group" }
local SEEKING_MORE = { "lfm", "lf more", "looking for more" }
local SEEK_WORDS = { "suche", "suchen", "cherche", "recherche", "busco", "buscamos", "procuro" }
local GROUP_WORDS = { "gruppe", "grp", "groupe", "grupo", "group", "gruppo" }

local function has(text, pattern)
    return text:find("%f[%w]" .. pattern .. "%f[^%w]") ~= nil
end

local function any(text, patterns)
    for _, pattern in ipairs(patterns) do
        if has(text, pattern) then
            return true
        end
    end
    return false
end

-- Strips links, colours and textures so only the words remain.
function GroupChat.plain(text)
    return (
        text:gsub("|cn[^:|]*:", "")
            :gsub("|c%x%x%x%x%x%x%x%x", "")
            :gsub("|r", "")
            :gsub("|H.-|h(.-)|h", "%1")
            :gsub("|T.-|t", "")
            :gsub("{.-}", "")
            :gsub("[%[%]]", " ")
            :gsub("%s+", " ")
            :gsub("^ ", "")
            :gsub(" $", "")
    )
end

-- Whole-word match; pattern is a Lua pattern without anchors.
function GroupChat.has(text, pattern)
    return has(text, pattern)
end

-- "LF2M", "LFM1", "need 2 more", "3 more"
local function asksForCount(text)
    return text:find("lf%s?%dm%f[^%w]")
        or text:find("lfm%s?%d%f[^%d]")
        or text:find("lf%d%f[^%d]")
        or text:find("need %d more")
        or text:find("%f[%w]%d more%f[^%w]")
        or text:find("need %d%f[^%w]")
end

local function asksForClass(text)
    for _, class in ipairs(CLASS_WORDS) do
        if has(text, "lf " .. class) or has(text, "need " .. class) then
            return true
        end
    end
    return false
end

-- "LookingForGroup" from "LookingForGroup 47" or "2. LookingForGroup - City"; nil when unknown.
function GroupChat.channelLabel(baseName, name)
    local label = type(baseName) == "string" and baseName ~= "" and baseName or name
    if type(label) ~= "string" then
        return nil
    end
    label = label:gsub("^%d+%.%s*", ""):gsub("%s+%-.*$", ""):gsub("%s*%d+$", "")
    return label ~= "" and label or nil
end

function GroupChat.isWatchedChannel(name)
    if type(name) ~= "string" then
        return false
    end
    local base = name:gsub("^%d+%.%s*", ""):lower()
    for _, pattern in ipairs(CHANNELS) do
        if base:find(pattern) then
            return true
        end
    end
    return false
end

-- "player" for someone seeking a group, "group" for a group seeking players, nil for anything else.
function GroupChat.classify(text)
    if type(text) ~= "string" or #text < 3 then
        return nil
    end
    local words = " " .. GroupChat.plain(text):lower() .. " "
    if any(words, SALES) then
        return nil
    end
    local roleWanted = has(words, "lf") and any(words, ROLE_WORDS) and words:find("lf%s+%a") ~= nil
    local seeking = any(words, SEEK_WORDS)
    local forPlayer = any(words, SEEKING_PLAYER) or (seeking and any(words, GROUP_WORDS))
    local forGroup = any(words, SEEKING_MORE)
        or asksForCount(words) ~= nil
        or roleWanted
        or asksForClass(words)
        or seeking
        or any(words, { "need", "needs" })
        or words:find("%d%s*/%s*%d") ~= nil
    if not forPlayer and not forGroup then
        return nil
    end
    local kind = forPlayer and "player" or "group"
    local clear = forPlayer
        or any(words, SEEKING_MORE)
        or asksForCount(words) ~= nil
        or roleWanted
        or asksForClass(words)
        or seeking
    if clear or (not any(words, SERVICES) and any(words, ROLE_WORDS)) then
        return kind
    end
    return nil
end

function GroupChat.looksLikeGroupPost(text)
    return GroupChat.classify(text) ~= nil
end
