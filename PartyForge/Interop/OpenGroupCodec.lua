local _, ns = ...

local Codec = {
    PREFIX = "OpenGroup",
    PROTOCOL_LEVEL = "0.6.2",
    MAX_LENGTH = 250,
    MAX_RECEIVED_LENGTH = 255,
    NAME_LENGTH = 48,
    TITLE_LENGTH = 40,
    NOTE_LENGTH = 60,
    VERSION_LENGTH = 16,
    TOKEN_LENGTH = 16,
    CLASS_LENGTH = 12,
    CHAT_TEXT_LENGTH = 100,
    MAX_AGE = 300,
    MAX_ACTIVITIES = 8,
    MAX_SPOTS = 4,
    MAX_MEMBERS = 5,
    MAX_PEERS = 10,
    MAX_DIGEST_ITEMS = 60,
    MAX_CHAT_ITEMS = 30,
    MAX_EXTRA_ACTIVITIES = 3,
    MAX_PRICE = 100000000,
    MAX_QUEST = 10000000,
    SUMMON_CATEGORY = 90001,
    ROLE = { ANY = 0, TANK = 1, HEALER = 2, DAMAGE = 4 },
}
ns.OpenGroupCodec = Codec

local MAX_ID = 2 ^ 31

local SPOT_CLASSES = {
    WARRIOR = true,
    PALADIN = true,
    DRUID = true,
    PRIEST = true,
    SHAMAN = true,
    HUNTER = true,
    ROGUE = true,
    MAGE = true,
    WARLOCK = true,
}

local CLASS_CODE = {
    WARRIOR = "Wa",
    PALADIN = "Pa",
    HUNTER = "Hu",
    ROGUE = "Ro",
    PRIEST = "Pr",
    SHAMAN = "Sh",
    MAGE = "Ma",
    WARLOCK = "Wl",
    DRUID = "Dr",
    DEATHKNIGHT = "Dk",
}
local CODE_CLASS = {}
for class, code in pairs(CLASS_CODE) do
    CODE_CLASS[code] = class
end

local ROLE_LETTER = { [0] = "A", [1] = "T", [2] = "H", [4] = "D" }
local LETTER_ROLE = { A = 0, T = 1, H = 2, D = 4 }

local function isContinuation(byte)
    return byte ~= nil and byte >= 0x80 and byte < 0xC0
end

-- At most length bytes, never ending inside a UTF-8 character.
local function cut(text, length)
    if #text <= length then
        return text
    end
    local stop = length
    if isContinuation(text:byte(stop + 1)) then
        while stop > 0 and isContinuation(text:byte(stop)) do
            stop = stop - 1
        end
        stop = stop - 1
    end
    return text:sub(1, stop)
end

local function clean(text, length)
    if type(text) ~= "string" then
        return ""
    end
    text = text:gsub("[;|\r\n]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return cut(text, length)
end

local function cleanClass(text)
    return (clean(text, Codec.CLASS_LENGTH):upper():gsub("[^A-Z]", ""))
end

local function int(value, low, high)
    local number = tonumber(value)
    if not number or number ~= number or number == math.huge or number == -math.huge then
        return nil
    end
    number = math.floor(number)
    if number < low or number > high then
        return nil
    end
    return number
end

local function split(message)
    local fields = {}
    for field in (message .. ";"):gmatch("([^;]*);") do
        fields[#fields + 1] = field
    end
    return fields
end

Codec.clean = clean

local function activitiesText(activities)
    local out = {}
    for _, id in ipairs(type(activities) == "table" and activities or {}) do
        local number = int(id, 1, MAX_ID)
        if number and #out < Codec.MAX_ACTIVITIES then
            out[#out + 1] = tostring(number)
        end
    end
    return table.concat(out, ",")
end

local function activitiesParse(text)
    local out = {}
    if type(text) ~= "string" then
        return out
    end
    for value in text:gmatch("[^,]+") do
        local number = int(value, 1, MAX_ID)
        if number and #out < Codec.MAX_ACTIVITIES then
            out[#out + 1] = number
        end
    end
    return out
end

-- Open spots: { role = 0 any | 1 tank | 2 healer | 4 damage, class = "HUNTER" | nil, min, max }

local function spot(role, class, min, max)
    local result = { role = LETTER_ROLE[ROLE_LETTER[role or 0] or "A"] }
    class = cleanClass(class or "")
    if SPOT_CLASSES[class] then
        result.class = class
    end
    result.min, result.max = int(min, 1, 200), int(max, 1, 200)
    if result.min and result.max and result.min > result.max then
        result.min, result.max = result.max, result.min
    end
    return result
end

local function spotsText(spots)
    local out = {}
    for _, item in ipairs(type(spots) == "table" and spots or {}) do
        if #out >= Codec.MAX_SPOTS then
            break
        end
        local normalized = spot(item.role, item.class, item.min, item.max)
        out[#out + 1] = string.format(
            "%s/%s/%s/%s",
            ROLE_LETTER[normalized.role],
            normalized.class or "",
            normalized.min or "",
            normalized.max or ""
        )
    end
    return table.concat(out, ",")
end

local function spotsParse(text)
    local out = {}
    if type(text) ~= "string" then
        return out
    end
    for item in text:gmatch("[^,]+") do
        local letter, class, min, max = item:match("^(%a)/(%a*)/(%d*)/(%d*)$")
        if letter and LETTER_ROLE[letter:upper()] and #out < Codec.MAX_SPOTS then
            out[#out + 1] = spot(LETTER_ROLE[letter:upper()], class, min, max)
        end
    end
    return out
end

-- Members: class code and role bits, leader first, "Wa1,Pr2"

local function membersText(members)
    local out = {}
    for _, member in ipairs(type(members) == "table" and members or {}) do
        if #out >= Codec.MAX_MEMBERS then
            break
        end
        out[#out + 1] = (CLASS_CODE[member.class or ""] or "?") .. (int(member.role, 0, 7) or 0)
    end
    return table.concat(out, ",")
end

local function membersParse(text)
    local out = {}
    for entry in (text or ""):gmatch("[^,]+") do
        local code, role = entry:match("^(%?)(%d)$")
        if not code then
            code, role = entry:match("^(%a%a)(%d)$")
        end
        if code and #out < Codec.MAX_MEMBERS then
            out[#out + 1] = { class = CODE_CLASS[code], role = int(role, 0, 7) or 0 }
        end
    end
    if #out == 0 then
        return nil
    end
    return out
end

local function listingFields(listing)
    local base = string.format(
        "%s;%d;%d;%d;%d;%d;%d;%s;%d;%d;%s;%d;%d;%s;%s",
        clean(listing.leader, Codec.NAME_LENGTH),
        listing.seq or 0,
        listing.shard or 0,
        listing.level or 0,
        listing.size or 1,
        math.floor(listing.age or 0),
        listing.hops or 0,
        clean(listing.class, Codec.CLASS_LENGTH):upper(),
        listing.need or 0,
        math.max(0, int(listing.category, 0, 99999) or 0),
        activitiesText(listing.activities),
        int(listing.price, 0, Codec.MAX_PRICE) or 0,
        int(listing.quest, 0, Codec.MAX_QUEST) or 0,
        clean(listing.title, Codec.TITLE_LENGTH),
        clean(listing.note, Codec.NOTE_LENGTH)
    )
    local spots = spotsText(listing.spots)
    local members = membersText(listing.members)
    local tail = ""
    if spots ~= "" or members ~= "" then
        tail = ";" .. spots .. (members ~= "" and (";" .. members) or "")
    end
    local message = "L1;" .. base
    if #message + #tail > Codec.MAX_LENGTH then
        message = cut(message, Codec.MAX_LENGTH - #tail)
    end
    return (message .. tail):sub(4)
end

local function helloFields(shard, level, clientVersion)
    return string.format(
        "%d;%d;%s;%s",
        shard or 0,
        level or 0,
        Codec.PROTOCOL_LEVEL,
        clean(clientVersion, Codec.VERSION_LENGTH)
    )
end

Codec.encode = {}

function Codec.encode.hello(shard, level, clientVersion)
    return "H1;" .. helloFields(shard, level, clientVersion)
end

function Codec.encode.answer(shard, level, clientVersion)
    return "A1;" .. helloFields(shard, level, clientVersion)
end

function Codec.encode.peers(peers)
    local message = "X1;"
    local count = 0
    for _, peer in ipairs(peers) do
        local name = clean(peer.name, Codec.NAME_LENGTH):gsub("[:,]", "")
        local entry = string.format("%s%s:%d", count > 0 and "," or "", name, int(peer.shard, 0, 99999) or 0)
        if name ~= "" and count < Codec.MAX_PEERS and #message + #entry <= Codec.MAX_LENGTH then
            message = message .. entry
            count = count + 1
        end
    end
    if count == 0 then
        return nil
    end
    return message
end

function Codec.encode.ping(token)
    return "P1;" .. clean(token, Codec.TOKEN_LENGTH)
end

function Codec.encode.pong(token, shard)
    return string.format("Q1;%s;%d", clean(token, Codec.TOKEN_LENGTH), shard or 0)
end

function Codec.encode.listing(listing)
    return "L1;" .. listingFields(listing)
end

function Codec.encode.delist(leader, seq)
    return string.format("U1;%s;%d", clean(leader, Codec.NAME_LENGTH), seq or 0)
end

function Codec.encode.joinRequest(class, level, need)
    return string.format("J1;%s;%d;%d", cleanClass(class or ""), int(level, 0, 200) or 0, int(need, 0, 7) or 0)
end

function Codec.encode.partyListing(listing)
    return "G1;" .. listingFields(listing)
end

function Codec.encode.partyDelist(seq)
    return string.format("G0;%d", int(seq, 0, MAX_ID) or 0)
end

function Codec.encode.partyListingRequest()
    return "GQ"
end

local decoders = {}

local function decodeHello(fields)
    local shard, level = int(fields[2], 0, 99999), int(fields[3], 0, 200)
    if not shard or not level then
        return nil
    end
    local protocol = clean(fields[4] or "", Codec.VERSION_LENGTH)
    local client = clean(fields[5] or "", Codec.VERSION_LENGTH)
    return {
        shard = shard,
        level = level,
        protocolVersion = protocol,
        clientVersion = client ~= "" and client or protocol,
    }
end
decoders.H1 = decodeHello
decoders.A1 = decodeHello

function decoders.X1(fields)
    local peers = {}
    for entry in (fields[2] or ""):gmatch("[^,]+") do
        local name, shard = entry:match("^(.+):(%d+)$")
        name = clean(name, Codec.NAME_LENGTH)
        shard = int(shard, 0, 99999)
        if name ~= "" and shard and #peers < Codec.MAX_PEERS then
            peers[#peers + 1] = { name = name, shard = shard }
        end
    end
    if #peers == 0 then
        return nil
    end
    return { peers = peers }
end

function decoders.P1(fields)
    if not fields[2] or fields[2] == "" then
        return nil
    end
    return { token = clean(fields[2], Codec.TOKEN_LENGTH) }
end

function decoders.Q1(fields)
    local shard = int(fields[3], 0, 99999)
    if not fields[2] or fields[2] == "" or not shard then
        return nil
    end
    return { token = clean(fields[2], Codec.TOKEN_LENGTH), shard = shard }
end

local function optionalText(value, length)
    if value == nil then
        return nil
    end
    return clean(value, length)
end

function decoders.L1(fields)
    local listing = {
        leader = clean(fields[2], Codec.NAME_LENGTH),
        seq = int(fields[3], 0, MAX_ID),
        shard = int(fields[4], 0, 99999),
        level = int(fields[5], 0, 200),
        size = int(fields[6], 1, 40),
        age = int(fields[7], 0, 86400),
        hops = int(fields[8], 0, 10),
        class = cleanClass(fields[9]),
        need = int(fields[10], 0, 7),
        category = int(fields[11], 0, 99999),
        activities = activitiesParse(fields[12]),
        price = int(fields[13], 0, Codec.MAX_PRICE),
        quest = int(fields[14], 0, Codec.MAX_QUEST),
        title = optionalText(fields[15], Codec.TITLE_LENGTH),
        note = optionalText(fields[16], Codec.NOTE_LENGTH),
        spots = spotsParse(fields[17]),
        members = membersParse(fields[18]),
    }
    local title = listing.title or ""
    if not listing.price or not listing.quest then
        return nil
    end
    if listing.quest > 0 and title == "" then
        return nil
    end
    if listing.category == Codec.SUMMON_CATEGORY and (title == "" or listing.class ~= "WARLOCK") then
        return nil
    end
    if listing.leader == "" or (title == "" and #listing.activities == 0) then
        return nil
    end
    for _, key in ipairs({ "seq", "shard", "level", "size", "age", "hops", "need", "category" }) do
        if not listing[key] then
            return nil
        end
    end
    if listing.age > Codec.MAX_AGE then
        return nil
    end
    return listing
end

function decoders.U1(fields)
    local leader, seq = clean(fields[2], Codec.NAME_LENGTH), int(fields[3], 0, MAX_ID)
    if leader == "" or not seq then
        return nil
    end
    return { leader = leader, seq = seq }
end

function decoders.J1(fields)
    local level, need = int(fields[3], 0, 200), int(fields[4], 0, 7)
    if not level or not need then
        return nil
    end
    return { class = cleanClass(fields[2]), level = level, need = need }
end

function decoders.I1(fields)
    return { title = clean(fields[2], Codec.TITLE_LENGTH) }
end

function decoders.G0(fields)
    return { seq = int(fields[2], 0, MAX_ID) or 0 }
end

function decoders.GQ()
    return {}
end

local function digestHeader(fields)
    local shard, digest = int(fields[2], 0, 99999), int(fields[3], 0, MAX_ID)
    local part, parts = int(fields[4], 1, 99), int(fields[5], 1, 99)
    if not (shard and digest and part and parts and part <= parts) then
        return nil
    end
    return { shard = shard, digest = digest, part = part, parts = parts, items = {} }
end

function decoders.F1(fields)
    local result = digestHeader(fields)
    if not result then
        return nil
    end
    local items = result.items
    for entry in (fields[6] or ""):gmatch("[^,]+") do
        local leader, activity, size, need, age = entry:match("^([^/]+)/(%d+)/(%d+)/(%d+)/(%d+)$")
        leader = clean(leader, Codec.NAME_LENGTH)
        activity, size = int(activity, 0, MAX_ID), int(size, 1, 40)
        need, age = int(need, 0, 7), int(age, 0, 86400)
        if leader ~= "" and activity and size and need and age and #items < Codec.MAX_DIGEST_ITEMS then
            items[#items + 1] =
                { leader = leader, activity = activity, size = size, need = need, age = age, moreActivities = {} }
        end
    end
    for entry in (fields[7] or ""):gmatch("[^,]+") do
        local index, list = entry:match("^(%d+):([%d%.]+)$")
        local item = index and items[tonumber(index)]
        if item then
            for value in list:gmatch("%d+") do
                value = int(value, 1, MAX_ID)
                if value and #item.moreActivities < Codec.MAX_EXTRA_ACTIVITIES then
                    item.moreActivities[#item.moreActivities + 1] = value
                end
            end
        end
    end
    return result
end

function decoders.C1(fields)
    local result = digestHeader(fields)
    if not result then
        return nil
    end
    local items = result.items
    for entry in (fields[6] or ""):gmatch("[^~]+") do
        local author, age, activity, need, size, text = entry:match("^([^%^]+)%^(%d+)%^(%d+)%^(%d+)%^(%d+)%^(.+)$")
        author, text = clean(author, Codec.NAME_LENGTH), clean(text, Codec.CHAT_TEXT_LENGTH)
        age, activity = int(age, 0, 86400), int(activity, 0, MAX_ID)
        need, size = int(need, 0, 7), int(size, 1, 40)
        if author ~= "" and text ~= "" and age and activity and need and size and #items < Codec.MAX_CHAT_ITEMS then
            items[#items + 1] =
                { author = author, age = age, activity = activity, need = need, size = size, text = text }
        end
    end
    return result
end

function decoders.R1(fields)
    return {
        groups = int(fields[2], 0, 999) or 0,
        sources = (fields[3] or ""):match("^[fct]+$") or "fc",
    }
end

function Codec.decode(message)
    if type(message) ~= "string" or #message > Codec.MAX_RECEIVED_LENGTH then
        return nil
    end
    local fields = split(message)
    local kind = fields[1]
    if kind == "G1" then
        fields[1] = "L1"
        local listing = decoders.L1(fields)
        if not listing then
            return nil
        end
        return "G1", listing
    end
    local decoder = decoders[kind]
    if not decoder then
        return nil
    end
    local data = decoder(fields)
    if not data then
        return nil
    end
    return kind, data
end
