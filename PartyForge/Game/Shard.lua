local _, ns = ...

-- The shard number is the one the game appends to the world channels ("Trade 47").
local Shard = {
    MAX = 99999,
    CHANNEL_SLOTS = 10,
}
ns.Shard = Shard

local SHARD_CHANNELS = { "^Trade", "^LookingForGroup", "^LFG", "^General", "^Local" }

local function number(value)
    value = tonumber(value)
    if not value or value ~= value or value < 1 or value > Shard.MAX then
        return nil
    end
    return math.floor(value)
end

function Shard.isShardChannel(name)
    if type(name) ~= "string" then
        return false
    end
    name = name:gsub("^%d+%.%s*", "")
    for _, pattern in ipairs(SHARD_CHANNELS) do
        if name:find(pattern) then
            return true
        end
    end
    return false
end

function Shard.fromChannelName(name)
    if not Shard.isShardChannel(name) then
        return nil
    end
    return number(name:match("%s(%d+)%s*$"))
end

local function fromChannelList(reader, available)
    local read = reader:call(nil, "GetChannelList")
    if read.status ~= available then
        return nil
    end
    for index = 2, read.values.n, 3 do
        local shard = Shard.fromChannelName(read.values[index])
        if shard then
            return shard
        end
    end
    return nil
end

local function fromChannelSlots(reader, available)
    for slot = 1, Shard.CHANNEL_SLOTS do
        local read = reader:call(nil, "GetChannelName", slot)
        if read.status == available and Shard.isShardChannel(read.values[2]) then
            local shard = Shard.fromChannelName(read.values[2]) or number(read.values[3])
            if shard then
                return shard
            end
        end
    end
    return nil
end

-- Returns the shard number, or 0 when the client does not expose one (OpenGroup's "unknown").
function Shard.read(reader, seenInChat)
    local available = ns.Access.AVAILABLE
    return fromChannelList(reader, available) or fromChannelSlots(reader, available) or seenInChat or 0
end
