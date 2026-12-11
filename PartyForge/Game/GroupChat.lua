local _, ns = ...

-- Public chat lines that advertise a group or ask for one. Only decides whether a line looks like
-- a group post; nothing about the line is kept.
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
local ROLE_WORDS = {
    "tanks?",
    "tnk",
    "mt",
    "prot",
    "heals?",
    "healers?",
    "healz",
    "resto",
    "dps",
    "rdps",
    "mdps",
    "casters?",
    "melee",
    "ranged",
    "dmg",
}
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
local function plain(text)
    return (
        text:gsub("|c%x%x%x%x%x%x%x%x", "")
            :gsub("|r", "")
            :gsub("|H.-|h(.-)|h", "%1")
            :gsub("|T.-|t", "")
            :gsub("{.-}", "")
            :gsub("[%[%]]", " ")
            :gsub("%s+", " ")
    )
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

function GroupChat.looksLikeGroupPost(text)
    if type(text) ~= "string" or #text < 3 then
        return false
    end
    local words = " " .. plain(text):lower() .. " "
    if any(words, SALES) then
        return false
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
        return false
    end
    local clear = forPlayer
        or any(words, SEEKING_MORE)
        or asksForCount(words) ~= nil
        or roleWanted
        or asksForClass(words)
        or seeking
    if clear then
        return true
    end
    return not any(words, SERVICES) and any(words, ROLE_WORDS)
end
