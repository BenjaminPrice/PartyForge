local _, ns = ...

-- Asking to join OpenGroup groups, both ways. Asking sends the leader OpenGroup's join request: the
-- player's class, level and roles. While the player's group is listed, the requests others send are
-- kept for ASK_KEEP seconds to answer with an invite; inviting is always the leader's own click.
local JoinAsks = {
    ASK_KEEP = 600,
    REASONS = {
        openGroup = "OpenGroup is installed: ask from OpenGroup.",
        networkOff = "The OpenGroup network is turned off in PartyForge settings.",
        inGroup = "You are already in a group.",
    },
}
ns.JoinAsks = JoinAsks

local Codec = ns.OpenGroupCodec
local Party = ns.Party

local Methods = {}
Methods.__index = Methods

-- deps:
--   now(); send(name, message) -> sent; passive() -> OpenGroup is loaded; networkOn()
--   me() -> { classFile, level, roles (role bits the player would fill) }; solo() -> not in a group
--   groupListed() -> the player's group is listed on OpenGroup; inGroup(name) -> already in the party
--   invite(name); notify(text); className(classFile) -> string|nil; short(name)
function JoinAsks.new(deps)
    return setmetatable({ deps = deps, asks = {}, asked = {} }, Methods)
end

local function hasBit(bits, bit)
    return bits % (bit * 2) >= bit
end

-- The roles to offer a group: those the player fills that the group needs, else all they fill.
function JoinAsks.offeredRoles(mine, need)
    local both = 0
    for _, bit in ipairs({ Party.TANK, Party.HEALER, Party.DAMAGE }) do
        if hasBit(mine, bit) and hasBit(need or 0, bit) then
            both = both + bit
        end
    end
    return both > 0 and both or mine
end

local ROLE_BITS = { { Party.TANK, "tank" }, { Party.HEALER, "healer" }, { Party.DAMAGE, "damage" } }

-- "Tank or Healer" in the player's role names, or nil for no roles.
function JoinAsks.rolesText(bits)
    local names = {}
    for _, entry in ipairs(ROLE_BITS) do
        if hasBit(bits or 0, entry[1]) then
            names[#names + 1] = ns.RoleNames.name(entry[2])
        end
    end
    return #names > 0 and table.concat(names, " or ") or nil
end

-- ok, reason: whether the player can ask a group now.
function Methods:canAsk()
    if self.deps.passive() then
        return false, JoinAsks.REASONS.openGroup
    end
    if not self.deps.networkOn() then
        return false, JoinAsks.REASONS.networkOff
    end
    if not self.deps.solo() then
        return false, JoinAsks.REASONS.inGroup
    end
    return true
end

-- From the Ask to join click. need: the role bits the group needs. Returns whether it was sent.
function Methods:ask(leader, need)
    if not self:canAsk() then
        return false
    end
    local me = self.deps.me()
    local message = Codec.encode.joinRequest(me.classFile, me.level, JoinAsks.offeredRoles(me.roles, need))
    if not self.deps.send(leader, message) then
        return false
    end
    self.asked[self.deps.short(leader)] = self.deps.now()
    return true
end

-- When the player last asked this leader, or nil.
function Methods:askedAt(leader)
    return self.asked[self.deps.short(leader)]
end

function Methods:describe(ask)
    local parts = { tostring(ask.level) }
    local className = ask.class and self.deps.className(ask.class)
    if className then
        parts[#parts + 1] = " " .. className
    end
    local roles = JoinAsks.rolesText(ask.need)
    if roles then
        parts[#parts + 1] = ", " .. roles
    end
    return table.concat(parts)
end

-- A join request that arrived from sender; kept only while the player's group is listed.
function Methods:onAsk(sender, data)
    if not self.deps.groupListed() then
        return
    end
    local isNew = self.asks[sender] == nil
    local ask = { name = sender, class = data.class, level = data.level, need = data.need, at = self.deps.now() }
    self.asks[sender] = ask
    if isNew then
        local who = self.deps.short(sender)
        self.deps.notify(string.format("%s (%s) asks to join. /pf to answer.", who, self:describe(ask)))
    end
end

-- Waiting requests, newest first. Drops old ones, those who joined, and all once the group isn't
-- listed.
function Methods:list()
    if not self.deps.groupListed() then
        self.asks = {}
        return {}
    end
    local now, out = self.deps.now(), {}
    for name, ask in pairs(self.asks) do
        if now - ask.at >= JoinAsks.ASK_KEEP or self.deps.inGroup(name) then
            self.asks[name] = nil
        else
            out[#out + 1] = ask
        end
    end
    table.sort(out, function(a, b)
        if a.at ~= b.at then
            return a.at > b.at
        end
        return a.name < b.name
    end)
    return out
end

function Methods:dismiss(name)
    self.asks[name] = nil
end

-- From the Invite click on a request.
function Methods:invite(name)
    local ask = self.asks[name]
    if ask then
        ask.invitedAt = self.deps.now()
        self.deps.invite(name)
    end
end

function Methods:status()
    local count = 0
    for _ in pairs(self.asks) do
        count = count + 1
    end
    local asked = 0
    for _ in pairs(self.asked) do
        asked = asked + 1
    end
    return { waiting = count, asked = asked }
end
