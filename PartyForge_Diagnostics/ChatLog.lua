local _, ns = ...

-- Recent LookingForGroup and Trade lines with what PartyForge's parser made of them, for tuning the
-- parser on real chat. Authors are never kept.
local ChatLog = {
    CAPACITY = 200,
    MAX_TEXT = 255,
    CHANNELS = { "^lookingforgroup", "^lfg", "^trade" },
}
ns.ChatLog = ChatLog

local Methods = {}
Methods.__index = Methods

function ChatLog.attach(db)
    if type(db.chatlog) ~= "table" or type(db.chatlog.lines) ~= "table" then
        db.chatlog = { lines = {} }
    end
    return setmetatable({ lines = db.chatlog.lines, enabled = false }, Methods)
end

function ChatLog.wanted(channel)
    if type(channel) ~= "string" then
        return false
    end
    local label = channel:gsub("^%d+%.%s*", ""):lower()
    for _, pattern in ipairs(ChatLog.CHANNELS) do
        if label:find(pattern) then
            return true
        end
    end
    return false
end

local function summary(post)
    if not post then
        return nil
    end
    return {
        kind = post.kind,
        activities = post.activities,
        roles = post.roles,
        size = post.size,
        levelMin = post.levelMin,
        levelMax = post.levelMax,
        guessed = post.guessed,
    }
end

-- line: { at, channel, text }; parse(text) -> post or nil.
function Methods:add(line, parse)
    if not self.enabled or not ChatLog.wanted(line.channel) or type(line.text) ~= "string" then
        return false
    end
    local lines = self.lines
    lines[#lines + 1] = {
        at = line.at,
        channel = (line.channel:gsub("^%d+%.%s*", ""):gsub("%s+%-.*$", ""):gsub("%s*%d+$", "")),
        text = line.text:sub(1, ChatLog.MAX_TEXT),
        got = summary(parse(line.text)),
    }
    while #lines > ChatLog.CAPACITY do
        table.remove(lines, 1)
    end
    return true
end

function Methods:count()
    return #self.lines
end

function Methods:clear()
    for index = #self.lines, 1, -1 do
        self.lines[index] = nil
    end
end
