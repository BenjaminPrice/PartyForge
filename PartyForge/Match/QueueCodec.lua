local _, ns = ...

-- PartyForge's own queue messages, on their own addon prefix so OpenGroup never sees them.
--   Q1;hops;session;revision;waited;activityID,...;Name:thd,...   a queue entry; the first member owns it
--   Q0;hops;session;revision;owner                                  the entry left the queue
-- hops is 0 from the owner and 1 when passed on. Roles: t tank, h healer, d DPS.
local QueueCodec = {
    PREFIX = "PartyForgeQ",
    MAX_BYTES = 255,
    MAX_HOPS = 1,
    MAX_ACTIVITIES = 12,
    MAX_MEMBERS = 5,
    MAX_SESSION = 16,
    ROLE_CODES = { { "tank", "t" }, { "healer", "h" }, { "dps", "d" } },
}
ns.QueueCodec = QueueCodec

local ROLE_OF = {}
for _, pair in ipairs(QueueCodec.ROLE_CODES) do
    ROLE_OF[pair[2]] = pair[1]
end

local function validName(name)
    return type(name) == "string" and name ~= "" and not name:find("[;,:|]")
end

local function validSession(session)
    return type(session) == "string" and #session <= QueueCodec.MAX_SESSION and session:match("^%x+$") ~= nil
end

local function count(value)
    return type(value) == "number" and value >= 0 and value == math.floor(value)
end

local function rolesCode(roles)
    local code = ""
    for _, pair in ipairs(QueueCodec.ROLE_CODES) do
        if type(roles) == "table" and roles[pair[1]] == true then
            code = code .. pair[2]
        end
    end
    return code
end

local function validHeader(entry)
    return count(entry.hops)
        and entry.hops <= QueueCodec.MAX_HOPS
        and validSession(entry.session)
        and count(entry.revision)
        and entry.revision > 0
end

local encode = {}
QueueCodec.encode = encode

-- entry: { hops, session, revision, waited, activities, members = { { name, roles } } }; nil if it can't be sent.
function encode.announce(entry)
    if not validHeader(entry) or not count(entry.waited) then
        return nil
    end
    local activities, members = {}, {}
    if type(entry.activities) ~= "table" or #entry.activities == 0 then
        return nil
    end
    if #entry.activities > QueueCodec.MAX_ACTIVITIES then
        return nil
    end
    for _, id in ipairs(entry.activities) do
        if not count(id) or id == 0 then
            return nil
        end
        activities[#activities + 1] = tostring(id)
    end
    if type(entry.members) ~= "table" or #entry.members == 0 or #entry.members > QueueCodec.MAX_MEMBERS then
        return nil
    end
    for _, member in ipairs(entry.members) do
        local code = rolesCode(member.roles)
        if not validName(member.name) or code == "" then
            return nil
        end
        members[#members + 1] = member.name .. ":" .. code
    end
    local message = table.concat({
        "Q1",
        entry.hops,
        entry.session,
        entry.revision,
        entry.waited,
        table.concat(activities, ","),
        table.concat(members, ","),
    }, ";")
    return #message <= QueueCodec.MAX_BYTES and message or nil
end

-- entry: { hops, session, revision, owner }
function encode.withdraw(entry)
    if not validHeader(entry) or not validName(entry.owner) then
        return nil
    end
    local message = table.concat({ "Q0", entry.hops, entry.session, entry.revision, entry.owner }, ";")
    return #message <= QueueCodec.MAX_BYTES and message or nil
end

local function number(text)
    if type(text) ~= "string" or not text:match("^%d+$") or #text > 9 then
        return nil
    end
    return tonumber(text)
end

local function split(text, separator)
    local parts = {}
    for part in (text .. separator):gmatch("([^" .. separator .. "]*)" .. separator) do
        parts[#parts + 1] = part
    end
    return parts
end

local function header(fields)
    local entry = { hops = number(fields[2]), session = fields[3], revision = number(fields[4]) }
    return validHeader(entry) and entry or nil
end

local function decodeAnnounce(fields)
    local entry = header(fields)
    if not entry or #fields ~= 7 then
        return nil
    end
    entry.kind = "announce"
    entry.waited = number(fields[5])
    if not entry.waited then
        return nil
    end
    entry.activities = {}
    for _, text in ipairs(split(fields[6], ",")) do
        local id = number(text)
        if not id or id == 0 or #entry.activities >= QueueCodec.MAX_ACTIVITIES then
            return nil
        end
        entry.activities[#entry.activities + 1] = id
    end
    entry.members = {}
    for _, text in ipairs(split(fields[7], ",")) do
        local name, code = text:match("^([^:]+):([thd]+)$")
        if not name or #entry.members >= QueueCodec.MAX_MEMBERS then
            return nil
        end
        local roles = {}
        for letter in code:gmatch(".") do
            roles[ROLE_OF[letter]] = true
        end
        entry.members[#entry.members + 1] = { name = name, roles = roles }
    end
    entry.owner = entry.members[1].name
    return entry
end

local function decodeWithdraw(fields)
    local entry = header(fields)
    if not entry or #fields ~= 5 or not validName(fields[5]) then
        return nil
    end
    entry.kind = "withdraw"
    entry.owner = fields[5]
    return entry
end

-- A decoded message, or nil when it isn't one of ours or is malformed.
function QueueCodec.decode(message)
    if type(message) ~= "string" or #message > QueueCodec.MAX_BYTES then
        return nil
    end
    local fields = split(message, ";")
    if fields[1] == "Q1" then
        return decodeAnnounce(fields)
    elseif fields[1] == "Q0" then
        return decodeWithdraw(fields)
    end
    return nil
end
