local _, ns = ...

local InboundBudget = {
    CAPACITY = 20,
    REFILL_PER_SECOND = 1,
    IDLE_FORGET = 120,
}
ns.InboundBudget = InboundBudget

local Methods = {}
Methods.__index = Methods

-- deps: clock() seconds
function InboundBudget.new(deps)
    return setmetatable({ deps = deps, senders = {} }, Methods)
end

function Methods:spend(sender)
    local now = self.deps.clock()
    local entry = self.senders[sender]
    if not entry then
        entry = { tokens = InboundBudget.CAPACITY, updated = now }
        self.senders[sender] = entry
    end
    local refill = (now - entry.updated) * InboundBudget.REFILL_PER_SECOND
    entry.tokens = math.min(InboundBudget.CAPACITY, entry.tokens + refill)
    entry.updated = now
    if entry.tokens < 1 then
        return false
    end
    entry.tokens = entry.tokens - 1
    return true
end

function Methods:prune()
    local now = self.deps.clock()
    for sender, entry in pairs(self.senders) do
        if now - entry.updated > InboundBudget.IDLE_FORGET then
            self.senders[sender] = nil
        end
    end
end
