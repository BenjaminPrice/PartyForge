local _, ns = ...

-- Turns OpenGroup listings into normalized discovery listings.
local OpenGroupSource = {
    SOURCE = "opengroup",
    SUMMON_CATEGORY = 90001,
    BATTLEGROUND_OFFER_CATEGORY = 90002,
    BATTLEGROUND_WANT_CATEGORY = 90003,
}
ns.OpenGroupSource = OpenGroupSource

local Codec = ns.OpenGroupCodec

local ROLE_BITS = { tank = 1, healer = 2, damage = 4 }
local SPOT_ROLES = { [0] = "any", [1] = "tank", [2] = "healer", [4] = "damage" }

local function kindOf(listing)
    if listing.category == OpenGroupSource.SUMMON_CATEGORY then
        return "summon"
    elseif listing.category == OpenGroupSource.BATTLEGROUND_OFFER_CATEGORY then
        return "bgOffer"
    elseif listing.category == OpenGroupSource.BATTLEGROUND_WANT_CATEGORY then
        return "bgWant"
    elseif listing.size > 1 then
        return "group"
    end
    return "player"
end

-- need bits: for a group the roles it still needs, for a player the roles they play.
-- No bits set means the listing did not say.
function OpenGroupSource.rolesFrom(bits)
    local roles = {}
    if not bits or bits == 0 then
        return roles
    end
    for role, bit in pairs(ROLE_BITS) do
        roles[role] = bits % (bit * 2) >= bit
    end
    return roles
end

local function text(value)
    if value == nil then
        return { status = "notProvided" }
    elseif value == "" then
        return { status = "empty" }
    end
    return { status = "text", text = value }
end

local function positive(value)
    if type(value) == "number" and value > 0 then
        return value
    end
    return nil
end

local function spotsFrom(spots)
    if not spots or #spots == 0 then
        return nil
    end
    local out = {}
    for index, spot in ipairs(spots) do
        out[index] = { role = SPOT_ROLES[spot.role], classFile = spot.class, levelMin = spot.min, levelMax = spot.max }
    end
    return out
end

local function membersFrom(members)
    if not members then
        return nil
    end
    local out = {}
    for index, member in ipairs(members) do
        out[index] = { classFile = member.class, roles = OpenGroupSource.rolesFrom(member.role) }
    end
    return out
end

function OpenGroupSource.key(leader)
    return OpenGroupSource.SOURCE .. ":" .. leader
end

-- listing: a listing held by OpenGroupListings (decoded L1 plus got, via, unconfirmed).
function OpenGroupSource.normalize(listing)
    local activities = {}
    for index, id in ipairs(listing.activities) do
        activities[index] = id
    end
    local kind = kindOf(listing)
    return {
        key = OpenGroupSource.key(listing.leader),
        source = OpenGroupSource.SOURCE,
        owner = {
            name = listing.leader,
            classFile = listing.class ~= "" and listing.class or nil,
            level = positive(listing.level),
        },
        kind = kind,
        activities = activities,
        category = positive(listing.category),
        questID = positive(listing.quest),
        size = listing.size,
        roles = OpenGroupSource.rolesFrom(listing.need),
        spots = spotsFrom(listing.spots),
        members = membersFrom(listing.members),
        title = text(listing.title),
        note = text(listing.note),
        price = kind == "summon" and positive(listing.price) or nil,
        where = { shard = positive(listing.shard) },
        freshness = { sentAt = listing.got, expiresAt = listing.got + Codec.MAX_AGE },
        trust = { confirmed = not listing.unconfirmed, hops = listing.hops, via = listing.via },
        reachability = { contact = "whisper", structuredRequest = false },
    }
end

-- Wires OpenGroupListings changes into a discovery store.
function OpenGroupSource.callbacks(store)
    return {
        onChange = function(listing)
            store:put(OpenGroupSource.normalize(listing))
        end,
        onRemove = function(leader)
            store:remove(OpenGroupSource.key(leader))
        end,
    }
end
