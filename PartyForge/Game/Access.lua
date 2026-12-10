local _, ns = ...

local Access = {
    AVAILABLE = "AVAILABLE",
    NIL = "NIL",
    SECRET = "SECRET",
    MISSING = "MISSING",
    ERROR = "ERROR",
}
ns.Access = Access

local Reader = {}
Reader.__index = Reader

function Access.new(env)
    return setmetatable({ env = env }, Reader)
end

local function pack(...)
    return { n = select("#", ...), ... }
end

local function result(status, values, message)
    return {
        status = status,
        value = values and values[1],
        values = values,
        message = message,
    }
end

function Reader:isSecret(value)
    local env = self.env
    if env.issecretvalue and env.issecretvalue(value) then
        return true
    end
    if env.canaccessvalue and not env.canaccessvalue(value) then
        return true
    end
    if type(value) == "table" then
        if env.issecrettable and env.issecrettable(value) then
            return true
        end
        if env.canaccesstable and not env.canaccesstable(value) then
            return true
        end
    end
    return false
end

function Reader:lookup(namespace, name)
    local container = self.env
    if namespace then
        container = self.env[namespace]
        if type(container) ~= "table" then
            return nil
        end
    end
    local fn = container[name]
    if type(fn) ~= "function" then
        return nil
    end
    return fn
end

function Reader:has(namespace, name)
    return self:lookup(namespace, name) ~= nil
end

function Reader:call(namespace, name, ...)
    local fn = self:lookup(namespace, name)
    if not fn then
        return result(Access.MISSING)
    end

    local returned = pack(pcall(fn, ...))
    if not returned[1] then
        local message = returned[2]
        return result(Access.ERROR, nil, type(message) == "string" and message or nil)
    end

    local values = { n = returned.n - 1 }
    for index = 1, values.n do
        local value = returned[index + 1]
        if self:isSecret(value) then
            return result(Access.SECRET)
        end
        values[index] = value
    end

    if values[1] == nil then
        return result(Access.NIL)
    end
    return result(Access.AVAILABLE, values)
end

function Reader:field(tbl, key)
    if self:isSecret(tbl) then
        return result(Access.SECRET)
    end
    if type(tbl) ~= "table" then
        return result(Access.NIL)
    end

    local ok, value = pcall(function()
        return tbl[key]
    end)
    if not ok then
        return result(Access.ERROR, nil, type(value) == "string" and value or nil)
    end
    if self:isSecret(value) then
        return result(Access.SECRET)
    end
    if value == nil then
        return result(Access.NIL)
    end
    return result(Access.AVAILABLE, { n = 1, value })
end
