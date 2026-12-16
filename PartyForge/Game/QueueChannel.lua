local _, ns = ...

-- The hidden custom channel queued PartyForge players share. Joined only while queued and removed
-- from every chat window, so its traffic never shows in chat.
local QueueChannel = {
    NAME = "PartyForgeQueue",
}
ns.QueueChannel = QueueChannel

local Methods = {}
Methods.__index = Methods

-- deps: reader (Access), sendAddon(prefix, message, distribution, target) -> result, chatWindows() -> frames
function QueueChannel.new(deps)
    return setmetatable({ deps = deps, reader = deps.reader, stats = { sent = 0, failed = 0 } }, Methods)
end

function Methods:index()
    local read = self.reader:call(nil, "GetChannelName", QueueChannel.NAME)
    local id = read.status == ns.Access.AVAILABLE and read.values[1]
    return type(id) == "number" and id > 0 and id or nil
end

-- Removes the channel from the chat windows once per joined channel number.
function Methods:hide()
    local id = self:index()
    if not id or id == self.hiddenAt then
        return
    end
    self.hiddenAt = id
    for _, window in ipairs(self.deps.chatWindows()) do
        if type(window) == "table" and type(window.RemoveChannel) == "function" then
            pcall(window.RemoveChannel, window, QueueChannel.NAME)
        end
    end
end

function Methods:join()
    self.wanted = true
    if self:index() then
        self:hide()
        return
    end
    local joined = self.reader:call(nil, "JoinTemporaryChannel", QueueChannel.NAME)
    if joined.status ~= ns.Access.AVAILABLE and joined.status ~= ns.Access.NIL then
        self.reader:call(nil, "JoinChannelByName", QueueChannel.NAME)
    end
    self:hide()
end

function Methods:leave()
    self.wanted = false
    self.hiddenAt = nil
    if self:index() then
        self.reader:call(nil, "LeaveChannelByName", QueueChannel.NAME)
    end
end

-- Sends on the channel; false when not joined (yet) or the game refuses.
function Methods:send(prefix, message)
    local id = self:index()
    if not id then
        self.stats.failed = self.stats.failed + 1
        self.stats.lastFailure = "not joined"
        return false
    end
    self:hide()
    local result = self.deps.sendAddon(prefix, message, "CHANNEL", id)
    if result == nil or result == true or result == 0 then
        self.stats.sent = self.stats.sent + 1
        return true
    end
    self.stats.failed = self.stats.failed + 1
    self.stats.lastFailure = tostring(result)
    return false
end

function Methods:status()
    return {
        name = QueueChannel.NAME,
        index = self:index(),
        wanted = self.wanted == true,
        sent = self.stats.sent,
        failed = self.stats.failed,
        lastFailure = self.stats.lastFailure,
    }
end
