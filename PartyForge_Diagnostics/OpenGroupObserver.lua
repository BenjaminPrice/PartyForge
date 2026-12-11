local _, ns = ...

local OpenGroupObserver = {
    PREFIX = "OpenGroup",
    MAX_TAGS = 32,
}
ns.OpenGroupObserver = OpenGroupObserver

local Methods = {}
Methods.__index = Methods

-- deps: now(), record(test, data)
function OpenGroupObserver.new(deps)
    return setmetatable({ deps = deps, enabled = false }, Methods)
end

function Methods:start()
    self.enabled = true
    self.startedAt = self.deps.now()
    self.counts = {}
    self.tagCount = 0
    self.total = 0
end

function Methods:tagFor(text, secret)
    if secret then
        return "secret"
    end
    local tag = type(text) == "string" and text:match("^(%w%w?)") or nil
    if not tag then
        return "other"
    end
    if not self.counts[tag] and self.tagCount >= OpenGroupObserver.MAX_TAGS then
        return "other"
    end
    return tag
end

function Methods:receive(text, distribution, secret)
    if not self.enabled then
        return
    end
    local tag = self:tagFor(text, secret)
    local count = self.counts[tag]
    if not count then
        count = { messages = 0, bytes = 0, distributions = {} }
        self.counts[tag] = count
        self.tagCount = self.tagCount + 1
    end
    count.messages = count.messages + 1
    if not secret and type(text) == "string" then
        count.bytes = count.bytes + #text
    end
    if type(distribution) == "string" and not secret then
        count.distributions[distribution] = (count.distributions[distribution] or 0) + 1
    end
    self.total = self.total + 1
end

function Methods:stop()
    if not self.enabled then
        return nil
    end
    self.enabled = false
    local summary = {
        seconds = math.floor(self.deps.now() - self.startedAt + 0.5),
        messages = self.total,
        counts = self.counts,
    }
    self.deps.record("opengroup", summary)
    return summary
end
