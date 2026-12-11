local _, ns = ...

local Player = {}
ns.Player = Player

local function readable(read)
    return read.status == ns.Access.AVAILABLE
end

-- Forever names have two parts ("First Surname") and UnitName returns the second part where
-- other clients return the realm.
function Player.unitName(reader, unit)
    local read = reader:call(nil, "UnitName", unit)
    if not readable(read) or type(read.values[1]) ~= "string" or read.values[1] == "" then
        return nil
    end
    local first, second = read.values[1], read.values[2]
    if first:find(" ", 1, true) or type(second) ~= "string" or second == "" then
        return first
    end
    return first .. " " .. second
end

function Player.short(name)
    if type(name) ~= "string" then
        return nil
    end
    return name:match("^([^%-]+)") or name
end

function Player.level(reader)
    local read = reader:call(nil, "UnitLevel", "player")
    if readable(read) and type(read.value) == "number" then
        return read.value
    end
    return 0
end

function Player.faction(reader)
    local read = reader:call(nil, "UnitFactionGroup", "player")
    if readable(read) and type(read.value) == "string" then
        return read.value
    end
    return nil
end
