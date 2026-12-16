local _, ns = ...

local SendQueue = {
    CAPACITY = 8,
    REFILL_PER_SECOND = 1,
    MAX_PRIORITY = 200,
    MAX_SLOW = 300,
    THROTTLE_PAUSE = 1,
    PRIORITY = "priority",
    SLOW = "slow",
}
ns.SendQueue = SendQueue

-- Enum.SendAddonMessageResult values that mean "try again shortly".
local THROTTLED = { [3] = true, [8] = true }

local Methods = {}
Methods.__index = Methods

-- deps: clock() seconds, send(target, message) -> Enum.SendAddonMessageResult or boolean
function SendQueue.new(deps)
    return setmetatable({
        deps = deps,
        tokens = SendQueue.CAPACITY,
        updated = deps.clock(),
        pausedUntil = nil,
        lanes = { [SendQueue.PRIORITY] = {}, [SendQueue.SLOW] = {} },
        stats = { sent = 0, refused = 0, overflow = 0, throttled = 0 },
    }, Methods)
end

-- send: optional replacement for deps.send for this message (another prefix shares the same budget).
function Methods:enqueue(target, message, lane, send)
    lane = lane or SendQueue.PRIORITY
    local items = self.lanes[lane]
    local limit = lane == SendQueue.SLOW and SendQueue.MAX_SLOW or SendQueue.MAX_PRIORITY
    if #items >= limit then
        self.stats.overflow = self.stats.overflow + 1
        return false
    end
    items[#items + 1] = { target = target, message = message, send = send }
    return true
end

function Methods:clear()
    self.lanes = { [SendQueue.PRIORITY] = {}, [SendQueue.SLOW] = {} }
end

function Methods:size()
    return #self.lanes[SendQueue.PRIORITY] + #self.lanes[SendQueue.SLOW]
end

function Methods:refill(now)
    self.tokens = math.min(SendQueue.CAPACITY, self.tokens + (now - self.updated) * SendQueue.REFILL_PER_SECOND)
    self.updated = now
end

function Methods:nextLane()
    if #self.lanes[SendQueue.PRIORITY] > 0 then
        return self.lanes[SendQueue.PRIORITY]
    end
    if #self.lanes[SendQueue.SLOW] > 0 then
        return self.lanes[SendQueue.SLOW]
    end
    return nil
end

local function succeeded(result)
    return result == nil or result == true or result == 0
end

function Methods:pump()
    local now = self.deps.clock()
    self:refill(now)
    if self.pausedUntil and now < self.pausedUntil then
        return
    end
    self.pausedUntil = nil
    while self.tokens >= 1 do
        local lane = self:nextLane()
        if not lane then
            return
        end
        local item = table.remove(lane, 1)
        self.tokens = self.tokens - 1
        local result = (item.send or self.deps.send)(item.target, item.message)
        if succeeded(result) then
            self.stats.sent = self.stats.sent + 1
        elseif THROTTLED[result] then
            self.stats.throttled = self.stats.throttled + 1
            table.insert(lane, 1, item)
            self.pausedUntil = now + SendQueue.THROTTLE_PAUSE
            return
        else
            self.stats.refused = self.stats.refused + 1
            self.lastRefusal = tostring(result)
        end
    end
end
