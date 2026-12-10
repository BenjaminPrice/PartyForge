local function escaped()
    error("secret value escaped", 2)
end

local secret = {}

function secret.new()
    return setmetatable({}, {
        __tostring = escaped,
        __concat = escaped,
        __index = escaped,
        __newindex = escaped,
        __len = escaped,
        __lt = escaped,
        __le = escaped,
        __call = escaped,
    })
end

function secret.env(secrets, base)
    local env = base or {}
    env.issecretvalue = function(value)
        return secrets[value] == true
    end
    return env
end

function secret.contains(value, target, seen)
    if rawequal(value, target) then
        return true
    end
    if type(value) ~= "table" or getmetatable(value) then
        return false
    end
    seen = seen or {}
    if seen[value] then
        return false
    end
    seen[value] = true
    for key, item in pairs(value) do
        if secret.contains(key, target, seen) or secret.contains(item, target, seen) then
            return true
        end
    end
    return false
end

return secret
