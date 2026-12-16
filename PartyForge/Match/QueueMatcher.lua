local _, ns = ...

-- Turns a group the match engine finds into a party, between queued PartyForge users.
--
-- Only the longest-waiting player's client builds a group (it is the "builder"). It holds every other
-- player's queue entry (a player is held by at most one group), then shows everyone a ready prompt
-- with READY_SECONDS to Join or Decline, counted from when the prompt appears. A decline, or no answer,
-- takes that player out of the queue; players who joined keep their place while the slot is offered
-- to the next player in the queue, for up to REFILL_SECONDS from the first prompt. When everyone has
-- joined, the builder leads and invites; nobody joins a party before everyone has said yes.
local Matcher = {
    READY_SECONDS = 60,
    DELIVERY_MARGIN = 10,
    HOLD_SECONDS = 10,
    LEASE_SECONDS = 20,
    REFILL_SECONDS = 120,
    SHARE_EVERY = 3,
    WAIT_AFTER_JOIN = 150,
    BACKOFF_MIN = 5,
    BACKOFF_MAX = 15,
}
ns.QueueMatcher = Matcher

local Codec = ns.QueueCodec

local Methods = {}
Methods.__index = Methods

-- deps:
--   clock() seconds; random(min, max) integer; newMatch() -> hex string
--   me() -> the player's name; short(name)
--   session (QueueSession); board (QueueBoard); catalog()
--   whisper(name, message) on the queue prefix; leaveQueue() takes the player out of the queue
--   invite(name) a party invite (from a click); partyNames() -> names in the player's party
--   changed() the matcher's view changed (screens redraw; a new prompt plays its sound)
function Matcher.new(deps)
    return setmetatable({ deps = deps, backoffUntil = 0 }, Methods)
end

local function sameName(self, a, b)
    return a ~= nil and b ~= nil and self.deps.short(a) == self.deps.short(b)
end

function Methods:send(name, kind, data)
    local message = Codec.encode[kind](data)
    if message then
        self.deps.whisper(name, message)
    end
end

function Methods:changed()
    self.deps.changed()
end

-- Whether the player is building a group or has a part in one (phase "held", "prompt", "joined",
-- "forming" or "complete").
function Methods:isBusy()
    return self.part ~= nil or self.build ~= nil
end

local function memberOf(roster, self, name)
    for _, member in ipairs(roster) do
        if sameName(self, member.name, name) then
            return member
        end
    end
    return nil
end

-- Builder ----------------------------------------------------------------------------------------

local function rosterOf(build)
    local roster = {}
    for index, slot in ipairs(build.slots) do
        local state = "waiting"
        if slot.state == "joined" then
            state = "joined"
        elseif slot.state ~= "prompted" then
            state = "vacant"
        end
        roster[index] = { name = slot.name, role = slot.role, state = state }
    end
    return roster
end

-- Sends one player the group as it stands; the first time, that is their ready prompt.
function Methods:shareWith(slot)
    local build = self.build
    local data = { match = build.id, activity = build.activity, roster = rosterOf(build) }
    if slot.isMe then
        self:onGroup(data, self.deps.me())
    else
        self:send(slot.name, "group", data)
    end
end

-- The group changed: the builder's own view at once, everyone else's with the next share.
function Methods:groupChanged()
    self.build.dirty = true
    for _, slot in ipairs(self.build.slots) do
        if slot.isMe and (slot.state == "prompted" or slot.state == "joined") then
            self:shareWith(slot)
        end
    end
end

-- Tells every other prompted or joined player how the group stands, at most every SHARE_EVERY seconds.
function Methods:shareGroup(now)
    local build = self.build
    if not build.dirty or (build.sharedAt and now - build.sharedAt < Matcher.SHARE_EVERY) then
        return
    end
    build.dirty, build.sharedAt = false, now
    for _, slot in ipairs(build.slots) do
        if not slot.isMe and (slot.state == "prompted" or slot.state == "joined") then
            self:shareWith(slot)
        end
    end
end

function Methods:promptSlot(slot)
    slot.state, slot.promptedAt = "prompted", self.deps.clock()
    self:shareWith(slot)
    self:groupChanged()
end

function Methods:hold(slot, entry)
    slot.name, slot.state, slot.heldAt, slot.declined = entry.id, "holding", self.deps.clock(), nil
    slot.isMe = sameName(self, entry.id, self.deps.me())
    if slot.isMe then
        slot.state = "held"
        self.part = { match = self.build.id, builder = self.deps.me(), phase = "held", role = slot.role }
        return
    end
    self:send(entry.id, "reserve", {
        match = self.build.id,
        session = entry.session,
        revision = entry.revision,
        activity = self.build.activity,
        role = slot.role,
    })
end

function Methods:startBuild(found)
    local entries = {}
    for _, entry in ipairs(self.deps.board:list()) do
        entries[entry.id] = entry
    end
    local me = self.deps.session:entry()
    entries[me.id] = me
    self.build = { id = self.deps.newMatch(), activity = found.activity, slots = {}, tried = {} }
    for index, id in ipairs(found.entries) do
        local slot = { role = found.roles[id] }
        self.build.slots[index] = slot
        self.build.tried[id] = true
        self:hold(slot, entries[id])
    end
    self:changed()
end

-- Ends the builder's group. Joined players stay queued; held players are let go.
function Methods:endBuild()
    local build = self.build
    self.build = nil
    for _, slot in ipairs(build.slots) do
        if not slot.isMe and slot.name and not slot.declined then
            self:send(slot.name, "release", { match = build.id })
        end
    end
    if self.part and self.part.match == build.id and self.part.phase ~= "forming" then
        self.part = nil
    end
    self.backoffUntil = self.deps.clock() + self.deps.random(Matcher.BACKOFF_MIN, Matcher.BACKOFF_MAX)
    self:changed()
end

local function allIn(build, state)
    for _, slot in ipairs(build.slots) do
        if slot.state ~= state then
            return false
        end
    end
    return true
end

function Methods:prompt()
    local build = self.build
    build.readyAt = self.deps.clock()
    for _, slot in ipairs(build.slots) do
        slot.state, slot.promptedAt = "prompted", build.readyAt
    end
    for _, slot in ipairs(build.slots) do
        self:shareWith(slot)
    end
    build.sharedAt = build.readyAt
end

-- The oldest queued player not yet tried who wants the activity and plays the role.
function Methods:replacement(role)
    local build = self.build
    for _, entry in ipairs(self.deps.board:list()) do
        local member = entry.members[1]
        local fits = #entry.members == 1 and member.roles[role] == true and not build.tried[entry.id]
        if fits then
            for _, id in ipairs(entry.activities) do
                if id == build.activity then
                    return entry
                end
            end
        end
    end
    return nil
end

function Methods:refill()
    local build = self.build
    for _, slot in ipairs(build.slots) do
        if slot.state == "vacant" then
            local entry = self:replacement(slot.role)
            if entry then
                build.tried[entry.id] = true
                self:hold(slot, entry)
            end
        end
    end
end

function Methods:commit()
    local build = self.build
    build.committed = true
    for _, slot in ipairs(build.slots) do
        if slot.isMe then
            self:onCommit({ match = build.id, leader = self.deps.me() }, self.deps.me())
        else
            self:send(slot.name, "commit", { match = build.id, leader = self.deps.me() })
        end
    end
    self.build = nil
end

function Methods:builderTick(now)
    local build = self.build
    for _, slot in ipairs(build.slots) do
        if slot.state == "holding" and now - slot.heldAt > Matcher.HOLD_SECONDS then
            slot.state = build.readyAt and "vacant" or "failed"
        elseif slot.state == "prompted" and now - slot.promptedAt > Matcher.READY_SECONDS + Matcher.DELIVERY_MARGIN then
            slot.state = "vacant"
            self:groupChanged()
        end
    end
    if not build.readyAt then
        for _, slot in ipairs(build.slots) do
            if slot.state == "failed" then
                return self:endBuild()
            end
        end
        if allIn(build, "held") then
            self:prompt()
        end
        return
    end
    if allIn(build, "joined") then
        return self:commit()
    end
    if now - build.readyAt > Matcher.REFILL_SECONDS then
        return self:endBuild()
    end
    self:refill()
    self:shareGroup(now)
end

function Methods:onReserved(data, sender)
    local build = self.build
    if not build or build.id ~= data.match then
        return
    end
    for _, slot in ipairs(build.slots) do
        if slot.state == "holding" and sameName(self, slot.name, sender) then
            if data.answer ~= "ok" then
                slot.state = build.readyAt and "vacant" or "failed"
            elseif build.readyAt then
                self:promptSlot(slot)
            else
                slot.state = "held"
            end
        end
    end
    self:tick()
end

function Methods:onAnswer(data, sender)
    local build = self.build
    if not build or build.id ~= data.match then
        return
    end
    for _, slot in ipairs(build.slots) do
        local answering = slot.state == "prompted" or (slot.state == "joined" and not data.yes)
        if answering and sameName(self, slot.name, sender) then
            if data.yes then
                slot.state = "joined"
            else
                slot.state, slot.declined = "vacant", true
            end
            self:groupChanged()
        end
    end
    self:tick()
end

-- Player ----------------------------------------------------------------------------------------

function Methods:onReserve(data, sender)
    local session = self.deps.session
    local answer = "ok"
    if not session:isQueued() or session.session ~= data.session then
        answer = "gone"
    elseif self:isBusy() then
        answer = "busy"
    end
    if answer == "ok" then
        self.part = {
            match = data.match,
            builder = sender,
            phase = "held",
            role = data.role,
            heldUntil = self.deps.clock() + Matcher.LEASE_SECONDS,
        }
        self:changed()
    end
    self:send(sender, "reserved", { match = data.match, answer = answer })
end

function Methods:fromBuilder(data, sender)
    local part = self.part
    return part ~= nil and part.match == data.match and sameName(self, part.builder, sender)
end

function Methods:onGroup(data, sender)
    if not self:fromBuilder(data, sender) then
        return
    end
    local part = self.part
    local mine = memberOf(data.roster, self, self.deps.me())
    if not mine then
        return
    end
    part.activity, part.roster, part.role = data.activity, data.roster, mine.role
    if part.phase == "held" then
        part.phase, part.shownAt, part.heldUntil = "prompt", self.deps.clock(), nil
        self.alert = true
    end
    self:changed()
end

-- The player's click on Join (true) or Decline (false).
function Methods:respond(yes)
    local part = self.part
    if not part or part.phase ~= "prompt" then
        return
    end
    if yes then
        part.phase, part.joinedAt = "joined", self.deps.clock()
    end
    self:answer(yes)
end

-- Sends the player's answer. A no ends the player's part (and a group the player builds) and takes
-- the player out of the queue.
function Methods:answer(yes)
    local part = self.part
    local building = self.build ~= nil and self.build.id == part.match
    if building and not yes then
        self:endBuild()
    elseif building then
        self:onAnswer({ match = part.match, yes = true }, self.deps.me())
    else
        self:send(part.builder, "answer", { match = part.match, yes = yes })
    end
    if not yes then
        self.part = nil
        self.deps.leaveQueue()
    end
    self:changed()
end

function Methods:onCommit(data, sender)
    if not self:fromBuilder(data, sender) or self.part.phase ~= "joined" then
        return
    end
    local part = self.part
    part.phase, part.leader = "forming", data.leader
    self.deps.leaveQueue()
    self:changed()
end

function Methods:onRelease(data, sender)
    if self:fromBuilder(data, sender) and self.part.phase ~= "forming" then
        self.part = nil
        self:changed()
    end
end

-- The leader's click on Invite: invites everyone in the group not yet in the party.
function Methods:inviteAll()
    local part = self.part
    if not part or part.phase ~= "forming" or not sameName(self, part.leader, self.deps.me()) then
        return
    end
    for _, name in ipairs(self:missing()) do
        self.deps.invite(name)
    end
end

-- Group members not yet in the player's party.
function Methods:missing()
    local part, out = self.part, {}
    if not part or not part.roster then
        return out
    end
    local inParty = {}
    for _, name in ipairs(self.deps.partyNames()) do
        inParty[self.deps.short(name)] = true
    end
    for _, member in ipairs(part.roster) do
        if not inParty[self.deps.short(member.name)] and not sameName(self, member.name, self.deps.me()) then
            out[#out + 1] = member.name
        end
    end
    return out
end

-- The party changed: a forming group is complete once everyone is in it.
function Methods:partyChanged()
    local part = self.part
    if part and part.phase == "forming" and #self:missing() == 0 then
        part.phase = "complete"
        self:changed()
    end
end

-- The player closed the finished or forming group's window.
function Methods:dismiss()
    if self.part and (self.part.phase == "forming" or self.part.phase == "complete") then
        self.part = nil
        self:changed()
    end
end

-- The player left the queue (or joined a party) before the group was complete.
function Methods:queueLeft()
    local part = self.part
    if part and (part.phase == "held" or part.phase == "prompt" or part.phase == "joined") then
        self:answer(false)
    elseif self.build then
        self:endBuild()
    end
end

-- Both ----------------------------------------------------------------------------------------

function Methods:partTick(now)
    local part = self.part
    if part.phase == "held" and part.heldUntil and now > part.heldUntil then
        self.part = nil
        self:changed()
    elseif part.phase == "prompt" and now - part.shownAt > Matcher.READY_SECONDS then
        self:answer(false)
    elseif part.phase == "joined" and now - part.joinedAt > Matcher.WAIT_AFTER_JOIN then
        self.part = nil
        self:changed()
    end
end

function Methods:tick()
    local now = self.deps.clock()
    if self.build then
        self:builderTick(now)
    end
    if self.part then
        self:partTick(now)
    end
    if self:isBusy() or not self.deps.session:isQueued() or now < self.backoffUntil then
        return
    end
    local entries = self.deps.board:list()
    local own = self.deps.session:entry()
    entries[#entries + 1] = own
    local found = ns.Composer.find(entries, self.deps.catalog())
    if found and #found.entries > 1 and found.entries[1] == own.id then
        self:startBuild(found)
        self:tick()
    end
end

local HANDLERS = {
    reserve = Methods.onReserve,
    reserved = Methods.onReserved,
    group = Methods.onGroup,
    answer = Methods.onAnswer,
    commit = Methods.onCommit,
    release = Methods.onRelease,
}

-- data: a decoded forming message whispered by sender. Returns whether it was one.
function Methods:receive(data, sender)
    local handler = HANDLERS[data.kind]
    if not handler then
        return false
    end
    handler(self, data, sender)
    return true
end

-- True once after a ready prompt appears, for its sound.
function Methods:takeAlert()
    local alert = self.alert == true
    self.alert = nil
    return alert
end

-- What the screens show: nil, or { phase, activity, role, roster, secondsLeft, leader, isLeader,
-- missing }.
function Methods:view()
    local part = self.part
    if not part or part.phase == "held" then
        return nil
    end
    local view = {
        phase = part.phase,
        activity = part.activity,
        role = part.role,
        roster = part.roster,
        leader = part.leader,
        isLeader = part.leader ~= nil and sameName(self, part.leader, self.deps.me()),
    }
    if part.phase == "prompt" then
        view.secondsLeft = math.max(0, Matcher.READY_SECONDS - (self.deps.clock() - part.shownAt))
    end
    if part.phase == "forming" or part.phase == "complete" then
        view.missing = self:missing()
    end
    return view
end
