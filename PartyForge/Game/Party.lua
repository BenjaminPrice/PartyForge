local _, ns = ...

-- The player's party as a listing needs it: size, leadership, and each member's class, level and
-- assigned role, the player first.
local Party = {
    MAX_SIZE = 5,
    ROLE_BITS = { TANK = 1, HEALER = 2, DAMAGER = 4 },
    TANK = 1,
    HEALER = 2,
    DAMAGE = 4,
    SLOTS = { tank = 1, healer = 1, damage = 3 },
}
ns.Party = Party

local function value(reader, name, ...)
    local read = reader:call(nil, name, ...)
    if read.status ~= ns.Access.AVAILABLE then
        return nil
    end
    return read.value, read.values
end

local function member(reader, unit)
    local _, classValues = value(reader, "UnitClass", unit)
    local class = classValues and classValues[2]
    local level = value(reader, "UnitLevel", unit)
    local role = value(reader, "UnitGroupRolesAssigned", unit)
    return {
        class = type(class) == "string" and class or nil,
        level = type(level) == "number" and level or 0,
        role = Party.ROLE_BITS[role] or 0,
    }
end

function Party.read(reader)
    local size = math.max(1, value(reader, "GetNumGroupMembers") or 0)
    local inRaid = value(reader, "IsInRaid") == true
    local party = {
        size = size,
        inRaid = inRaid,
        isLeader = size <= 1 or value(reader, "UnitIsGroupLeader", "player") == true,
        members = { member(reader, "player") },
    }
    if not inRaid then
        for index = 1, math.min(size, Party.MAX_SIZE) - 1 do
            local unit = "party" .. index
            if value(reader, "UnitExists", unit) == true then
                party.members[#party.members + 1] = member(reader, unit)
            end
        end
    end
    return party
end

-- The roles the player's class can play, or nil when the game doesn't say.
function Party.classRoles(reader)
    local read = reader:call(nil, "UnitGetAvailableRoles", "player")
    if read.status ~= ns.Access.AVAILABLE or read.values.n < 3 then
        return nil
    end
    local tank, healer, damage = read.values[1], read.values[2], read.values[3]
    if type(tank) ~= "boolean" or type(healer) ~= "boolean" or type(damage) ~= "boolean" then
        return nil
    end
    return { tank = tank, healer = healer, damage = damage }
end

-- Role bits a group still needs in a one tank, one healer, three damage party. Members without an
-- assigned role count as damage, as the game's Group Finder does.
function Party.openRoles(members)
    local filled = { tank = 0, healer = 0, damage = 0 }
    for _, entry in ipairs(members) do
        if entry.role == Party.TANK then
            filled.tank = filled.tank + 1
        elseif entry.role == Party.HEALER then
            filled.healer = filled.healer + 1
        else
            filled.damage = filled.damage + 1
        end
    end
    local need = 0
    if filled.tank < Party.SLOTS.tank then
        need = need + Party.TANK
    end
    if filled.healer < Party.SLOTS.healer then
        need = need + Party.HEALER
    end
    if filled.damage < Party.SLOTS.damage then
        need = need + Party.DAMAGE
    end
    return need
end
