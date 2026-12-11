local _, ns = ...

local Ping = {
    PREFIX = "PFDiag",
    TIMEOUT = 5,
    REPLY_INTERVAL = 2,
    BURST = 5,
    PER_SECOND = 1,
    MAX_NONCE_LENGTH = 16,
}
ns.Ping = Ping

local Methods = {}
Methods.__index = Methods

function Ping.encode(kind, nonce)
    return kind .. ";" .. nonce
end

function Ping.decode(text)
    if type(text) ~= "string" or #text > Ping.MAX_NONCE_LENGTH + 2 then
        return nil
    end
    local kind, nonce = text:match("^([PR]);(%w+)$")
    return kind, nonce
end

-- deps: now(), after(seconds, fn), send(distribution, target, message) -> result,
-- newNonce(), record(test, data), report(message)
function Ping.new(deps)
    return setmetatable({
        deps = deps,
        pending = {},
        lastReply = {},
        bucket = ns.Bucket.new(Ping.BURST, Ping.PER_SECOND, deps.now()),
    }, Methods)
end

function Methods:probe(distribution, target)
    local deps = self.deps
    if not self.bucket:take(deps.now()) then
        deps.report("ping skipped: sending too fast")
        return
    end

    local nonce = deps.newNonce()
    local probe = { distribution = distribution, target = target, sentAt = deps.now(), replies = {} }
    self.pending[nonce] = probe
    probe.result = deps.send(distribution, target, Ping.encode("P", nonce))
    deps.after(Ping.TIMEOUT, function()
        self:finish(nonce)
    end)
end

function Methods:finish(nonce)
    local probe = self.pending[nonce]
    if not probe then
        return
    end
    self.pending[nonce] = nil
    self.deps.record("ping", {
        distribution = probe.distribution,
        target = probe.target,
        result = probe.result,
        replies = probe.replies,
    })
    self.deps.report(
        string.format(
            "ping %s%s: send result %s, %d replies",
            probe.distribution,
            probe.target and (" " .. probe.target) or "",
            tostring(probe.result),
            #probe.replies
        )
    )
end

function Methods:forgetStaleReplies(now)
    for sender, repliedAt in pairs(self.lastReply) do
        if now - repliedAt >= Ping.REPLY_INTERVAL then
            self.lastReply[sender] = nil
        end
    end
end

function Methods:answer(nonce, distribution, sender)
    if self.pending[nonce] then
        return
    end
    local now = self.deps.now()
    self:forgetStaleReplies(now)
    if self.lastReply[sender] then
        return
    end
    self.lastReply[sender] = now
    local result = self.deps.send("WHISPER", sender, Ping.encode("R", nonce))
    self.deps.record("ping-received", { from = sender, distribution = distribution, replyResult = result })
end

function Methods:collect(nonce, distribution, sender)
    local probe = self.pending[nonce]
    if not probe then
        return
    end
    probe.replies[#probe.replies + 1] = {
        from = sender,
        distribution = distribution,
        roundTripMs = math.floor((self.deps.now() - probe.sentAt) * 1000 + 0.5),
    }
end

function Methods:receive(text, distribution, sender)
    local kind, nonce = Ping.decode(text)
    if kind == "P" then
        self:answer(nonce, distribution, sender)
    elseif kind == "R" then
        self:collect(nonce, distribution, sender)
    end
end
