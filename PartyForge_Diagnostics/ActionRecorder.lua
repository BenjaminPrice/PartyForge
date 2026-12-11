local _, ns = ...

local ActionRecorder = {
    WINDOW = 5,
    MAX_EVENTS = 40,
}
ns.ActionRecorder = ActionRecorder

local Methods = {}
Methods.__index = Methods

-- deps: now(), after(seconds, fn), record(test, data)
function ActionRecorder.new(deps)
    return setmetatable({ deps = deps, active = nil, sequence = 0 }, Methods)
end

function Methods:begin(action, variant)
    self:flush()
    self.sequence = self.sequence + 1
    local id = self.sequence
    self.active = {
        id = id,
        action = action,
        variant = variant,
        startedAt = self.deps.now(),
        events = {},
    }
    self.deps.after(ActionRecorder.WINDOW, function()
        if self.active and self.active.id == id then
            self:flush()
        end
    end)
    return id
end

function Methods:called(id, ok, message)
    local active = self.active
    if not active or active.id ~= id then
        return
    end
    active.calledAtMs = math.floor((self.deps.now() - active.startedAt) * 1000 + 0.5)
    active.ok = ok
    active.error = message
end

function Methods:observe(event, fields)
    local active = self.active
    if not active then
        return false
    end
    if #active.events < ActionRecorder.MAX_EVENTS then
        active.events[#active.events + 1] = {
            event = event,
            atMs = math.floor((self.deps.now() - active.startedAt) * 1000 + 0.5),
            fields = fields,
        }
    end
    return true
end

function Methods:flush()
    local active = self.active
    if not active then
        return
    end
    self.active = nil
    self.deps.record("party-action", {
        action = active.action,
        variant = active.variant,
        calledAtMs = active.calledAtMs,
        ok = active.ok,
        error = active.error,
        events = active.events,
    })
end
