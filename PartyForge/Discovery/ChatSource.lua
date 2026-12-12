local _, ns = ...

-- Group posts from public chat channels as discovery listings: one per author, replaced by their
-- next group post and gone KEEP_SECONDS after it.
local ChatSource = {
    SOURCE = "chat",
    KEEP_SECONDS = 600,
}
ns.ChatSource = ChatSource

local ChatPost = ns.ChatPost

local Methods = {}
Methods.__index = Methods

-- deps: store (DiscoveryStore); now(); catalog() -> Catalog; level() -> number|nil
function ChatSource.new(deps)
    return setmetatable({ deps = deps, postedAt = {} }, Methods)
end

function ChatSource.key(author)
    return ChatSource.SOURCE .. ":" .. author
end

function ChatSource.normalize(post, line, postedAt)
    return {
        key = ChatSource.key(line.author),
        source = ChatSource.SOURCE,
        owner = { name = line.author, classFile = line.classFile },
        kind = post.kind,
        activities = post.activities,
        size = post.size,
        levelMin = post.levelMin,
        levelMax = post.levelMax,
        roles = post.roles,
        guessed = post.guessed,
        title = { status = "notProvided" },
        note = { status = "text", text = post.text },
        where = { channel = line.channel },
        freshness = { sentAt = postedAt, expiresAt = postedAt + ChatSource.KEEP_SECONDS },
        trust = { confirmed = true, hops = 0 },
        reachability = { contact = "whisper", structuredRequest = false },
    }
end

-- line: { text, author, channel (base name), classFile? }. Returns whether it became a listing.
function Methods:observe(line)
    local post = ChatPost.parse(line.text, self.deps.catalog(), self.deps.level())
    if not post then
        return false
    end
    local postedAt = self.deps.now()
    local listing = ChatSource.normalize(post, line, postedAt)
    self.postedAt[listing.key] = postedAt
    self.deps.store:put(listing)
    return true
end

function Methods:expire()
    local now = self.deps.now()
    for key, postedAt in pairs(self.postedAt) do
        if now - postedAt >= ChatSource.KEEP_SECONDS then
            self.postedAt[key] = nil
            self.deps.store:remove(key)
        end
    end
end

-- Removes the posts this source listed, leaving posts relayed from other shards.
function Methods:clear()
    for key in pairs(self.postedAt) do
        local stored = self.deps.store:get(key)
        if stored and stored.trust.hops == 0 then
            self.deps.store:remove(key)
        end
    end
    self.postedAt = {}
end

-- count includes posts relayed from other shards.
function Methods:status()
    return { count = self.deps.store:countSource(ChatSource.SOURCE) }
end
