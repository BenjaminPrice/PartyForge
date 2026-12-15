local _, ns = ...

-- The player's specialization name ("Holy"), from the game's primary talent tree, or else the tree
-- with the most points spent. nil when the game doesn't say or no points are spent.
local Talents = { MAX_TREES = 4 }
ns.Talents = Talents

local function treeInfo(reader, index)
    local read = reader:call("C_SpecializationInfo", "GetSpecializationInfo", index)
    if read.status ~= ns.Access.AVAILABLE then
        return nil
    end
    local name, points = read.values[2], read.values[7]
    if type(name) ~= "string" or name == "" then
        return nil
    end
    return name, type(points) == "number" and points or 0
end

function Talents.spec(reader)
    local primary = reader:call("C_SpecializationInfo", "GetSpecialization")
    if primary.status == ns.Access.AVAILABLE and type(primary.value) == "number" and primary.value > 0 then
        local name, points = treeInfo(reader, primary.value)
        if name and points > 0 then
            return name
        end
    end
    local best, most = nil, 0
    for index = 1, Talents.MAX_TREES do
        local name, points = treeInfo(reader, index)
        if name and points > most then
            best, most = name, points
        end
    end
    return best
end
