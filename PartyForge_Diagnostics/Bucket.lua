local _, ns = ...

local Bucket = {}
ns.Bucket = Bucket

local Methods = {}
Methods.__index = Methods

function Bucket.new(capacity, refillPerSecond, now)
    return setmetatable({ capacity = capacity, rate = refillPerSecond, tokens = capacity, updated = now }, Methods)
end

function Methods:take(now)
    self.tokens = math.min(self.capacity, self.tokens + (now - self.updated) * self.rate)
    self.updated = now
    if self.tokens < 1 then
        return false
    end
    self.tokens = self.tokens - 1
    return true
end
