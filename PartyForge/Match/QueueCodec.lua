local _, ns = ...

-- PartyForge's own queue messages, on their own addon prefix so OpenGroup never sees them.
--   Q1;hops;session;revision;waited;activityID,...;Name:thd,...   a queue entry; the first member owns it
--   Q0;hops;session;revision;owner                                  the entry left the queue
-- hops is 0 from the owner and 1 when passed on. Roles: t tank, h healer, d DPS.
-- Forming a group, whispered between the group's builder and each player:
--   R1;match;session;revision;activityID;role    hold this queue entry for the group
--   R2;match;ok|busy|gone                         the answer
--   G1;match;activityID;Name:role:state,...       the group (a ready prompt the first time it arrives);
--                                                 state: w waiting, a joined, v finding a replacement
--   G2;match;yes|no                               the player's answer to the ready prompt
--   K1;match;leader                               everyone joined; the leader invites
--   Z1;match                                      the group is off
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

local ROLE_OF, CODE_OF = {}, {}
for _, pair in ipairs(QueueCodec.ROLE_CODES) do
    ROLE_OF[pair[2]] = pair[1]
    CODE_OF[pair[1]] = pair[2]
end
local STATE_CODES = { waiting = "w", joined = "a", vacant = "v" }
local STATE_OF = { w = "waiting", a = "joined", v = "vacant" }
local ANSWERS = { ok = true, busy = true, gone = true }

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

local function validMatch(match)
    return type(match) == "string" and #match <= QueueCodec.MAX_SESSION and match:match("^%x+$") ~= nil
end

local function fitting(message)
    return #message <= QueueCodec.MAX_BYTES and message or nil
end

-- { match, session, revision, activity, role }
function encode.reserve(data)
    local valid = validMatch(data.match)
        and validSession(data.session)
        and count(data.revision)
        and count(data.activity)
        and CODE_OF[data.role]
    if not valid then
        return nil
    end
    return table.concat({ "R1", data.match, data.session, data.revision, data.activity, CODE_OF[data.role] }, ";")
end

-- { match, answer = "ok"|"busy"|"gone" }
function encode.reserved(data)
    if not validMatch(data.match) or not ANSWERS[data.answer] then
        return nil
    end
    return "R2;" .. data.match .. ";" .. data.answer
end

-- { match, activity, roster = { { name, role, state = "waiting"|"joined"|"vacant" } } }
function encode.group(data)
    if not validMatch(data.match) or not count(data.activity) or type(data.roster) ~= "table" then
        return nil
    end
    local parts = {}
    for _, member in ipairs(data.roster) do
        if not validName(member.name) or not CODE_OF[member.role] or not STATE_CODES[member.state] then
            return nil
        end
        parts[#parts + 1] = member.name .. ":" .. CODE_OF[member.role] .. ":" .. STATE_CODES[member.state]
    end
    if #parts == 0 or #parts > QueueCodec.MAX_MEMBERS then
        return nil
    end
    return fitting(table.concat({ "G1", data.match, data.activity, table.concat(parts, ",") }, ";"))
end

-- { match, yes = boolean }
function encode.answer(data)
    if not validMatch(data.match) or type(data.yes) ~= "boolean" then
        return nil
    end
    return "G2;" .. data.match .. ";" .. (data.yes and "yes" or "no")
end

-- { match, leader }
function encode.commit(data)
    if not validMatch(data.match) or not validName(data.leader) then
        return nil
    end
    return fitting("K1;" .. data.match .. ";" .. data.leader)
end

-- { match }
function encode.release(data)
    if not validMatch(data.match) then
        return nil
    end
    return "Z1;" .. data.match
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

local function decodeReserve(fields)
    local data = {
        kind = "reserve",
        match = fields[2],
        session = fields[3],
        revision = number(fields[4]),
        activity = number(fields[5]),
        role = ROLE_OF[fields[6] or ""],
    }
    local valid = #fields == 6
        and validMatch(data.match)
        and validSession(data.session)
        and data.revision
        and data.activity
        and data.role
    return valid and data or nil
end

local function decodeReserved(fields)
    if #fields ~= 3 or not validMatch(fields[2]) or not ANSWERS[fields[3]] then
        return nil
    end
    return { kind = "reserved", match = fields[2], answer = fields[3] }
end

local function decodeGroup(fields)
    local activity = number(fields[3])
    if #fields ~= 4 or not validMatch(fields[2]) or not activity then
        return nil
    end
    local roster = {}
    for _, text in ipairs(split(fields[4], ",")) do
        local name, role, state = text:match("^([^:]+):([thd]):([wav])$")
        if not name or #roster >= QueueCodec.MAX_MEMBERS then
            return nil
        end
        roster[#roster + 1] = { name = name, role = ROLE_OF[role], state = STATE_OF[state] }
    end
    return { kind = "group", match = fields[2], activity = activity, roster = roster }
end

local function decodeAnswer(fields)
    if #fields ~= 3 or not validMatch(fields[2]) or (fields[3] ~= "yes" and fields[3] ~= "no") then
        return nil
    end
    return { kind = "answer", match = fields[2], yes = fields[3] == "yes" }
end

local function decodeCommit(fields)
    if #fields ~= 3 or not validMatch(fields[2]) or not validName(fields[3]) then
        return nil
    end
    return { kind = "commit", match = fields[2], leader = fields[3] }
end

local function decodeRelease(fields)
    if #fields ~= 2 or not validMatch(fields[2]) then
        return nil
    end
    return { kind = "release", match = fields[2] }
end

local DECODERS = {
    Q1 = decodeAnnounce,
    Q0 = decodeWithdraw,
    R1 = decodeReserve,
    R2 = decodeReserved,
    G1 = decodeGroup,
    G2 = decodeAnswer,
    K1 = decodeCommit,
    Z1 = decodeRelease,
}

-- A decoded message, or nil when it isn't one of ours or is malformed.
function QueueCodec.decode(message)
    if type(message) ~= "string" or #message > QueueCodec.MAX_BYTES then
        return nil
    end
    local fields = split(message, ";")
    local decoder = DECODERS[fields[1]]
    return decoder and decoder(fields) or nil
end
