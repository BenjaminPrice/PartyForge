local _, ns = ...

-- The player's own listing on the OpenGroup network, sent the way OpenGroup sends its own: to a
-- rotating set of live users every ANNOUNCE_EVERY seconds, to each user who greets us, and as a
-- delist to the most recent users. Every post, change and delist takes a new sequence number, kept
-- between sessions. Party changes are sent at most once per CHANGE_GAP seconds, and the listing is
-- withdrawn when it no longer describes the player: a solo player joins a group, or a group's
-- leader changes, it fills up or it breaks up.
local Publisher = {
    ANNOUNCE_EVERY = 90,
    ANNOUNCE_PEERS = 25,
    DELIST_PEERS = 40,
    CHANGE_GAP = 45,
    MAX_SEQ = 2 ^ 31 - 1,
}
ns.OpenGroupPublisher = Publisher

local Codec = ns.OpenGroupCodec
local Party = ns.Party

local Methods = {}
Methods.__index = Methods

-- deps:
--   now(); saved (table kept between sessions); peers (OpenGroupPeers); send(name, message) -> sent
--   silent() -> true while nothing may be sent; me() -> the player's full name; shard()
--   party() -> Party.read(); excluded(name) -> true for players never to send to
function Publisher.new(deps)
    return setmetatable({ deps = deps, rotation = 1 }, Methods)
end

function Methods:nextSeq()
    local saved = self.deps.saved
    local seq = tonumber(saved.seq)
    if not seq or seq ~= seq or seq < 0 or seq >= Publisher.MAX_SEQ then
        seq = 0
    end
    saved.seq = math.floor(seq) + 1
    return saved.seq
end

-- The listing as it would be sent now.
function Methods:build()
    local listing, party = self.listing, self.deps.party()
    local me = party.members[1]
    return {
        leader = self.deps.me(),
        seq = listing.seq,
        shard = self.deps.shard(),
        level = me.level,
        size = party.size,
        age = 0,
        hops = 0,
        class = me.class or "",
        need = listing.kind == "player" and listing.roles or Party.openRoles(party.members),
        category = listing.category,
        activities = listing.activities,
        title = listing.title,
        note = listing.note,
        members = party.size > 1 and party.members or nil,
    }
end

function Methods:contents()
    local built = self:build()
    built.seq = 0
    return Codec.encode.listing(built)
end

function Methods:sendAll(names, message)
    local sent = 0
    for _, name in ipairs(names) do
        if self.deps.send(name, message) then
            sent = sent + 1
        end
    end
    return sent
end

-- The next ANNOUNCE_PEERS live users in name order, carrying on from the last round.
function Methods:announce()
    local now = self.deps.now()
    self.announcedAt = now
    if self.deps.silent() then
        return 0
    end
    local names = self.deps.peers:recent(nil, true, self.deps.excluded)
    table.sort(names)
    local count = math.min(Publisher.ANNOUNCE_PEERS, #names)
    local chosen = {}
    for _ = 1, count do
        self.rotation = (self.rotation - 1) % #names + 1
        chosen[#chosen + 1] = names[self.rotation]
        self.rotation = self.rotation + 1
    end
    local message = Codec.encode.listing(self:build())
    self.reached = self:sendAll(chosen, message)
    return self.reached
end

function Methods:changed()
    self.listing.seq = self:nextSeq()
    self.listing.changedAt = self.deps.now()
    self.listing.sentContents = self:contents()
    self.pending = false
    return self:announce()
end

-- draft: { activities, category, title, note, roles (role bits) }. Solo players list themselves,
-- party leaders their group. Returns how many users it was sent to.
function Methods:post(draft)
    local party = self.deps.party()
    self.listing = {
        kind = party.size > 1 and "group" or "player",
        activities = draft.activities or {},
        category = draft.category or 0,
        title = Codec.clean(draft.title, Codec.TITLE_LENGTH),
        note = Codec.clean(draft.note, Codec.NOTE_LENGTH),
        roles = draft.roles or 0,
        postedAt = self.listing and self.listing.postedAt or self.deps.now(),
    }
    return self:changed()
end

-- Sends a delist to the most recent users; returns whether there was a listing.
function Methods:delist()
    if not self.listing then
        return false
    end
    self.listing = nil
    self.pending = false
    local message = Codec.encode.delist(self.deps.me(), self:nextSeq())
    if not self.deps.silent() then
        self:sendAll(self.deps.peers:recent(Publisher.DELIST_PEERS, true, self.deps.excluded), message)
    end
    return true
end

-- Forgets the listing without sending anything; users drop it when it stops being refreshed.
function Methods:drop()
    self.listing = nil
    self.pending = false
end

local function stillFits(kind, party)
    if kind == "player" then
        return party.size <= 1
    end
    return party.size > 1 and party.size < Party.MAX_SIZE and party.isLeader and not party.inRaid
end

-- Call when the party, roles, leader or level may have changed.
function Methods:partyChanged()
    local listing = self.listing
    if not listing then
        return
    end
    if not stillFits(listing.kind, self.deps.party()) then
        self:delist()
        return
    end
    if self:contents() == listing.sentContents then
        self.pending = false
        return
    end
    if self.deps.now() - listing.changedAt >= Publisher.CHANGE_GAP then
        self:changed()
    else
        self.pending = true
    end
end

function Methods:tick()
    local listing = self.listing
    if not listing then
        return
    end
    local now = self.deps.now()
    if self.pending and now - listing.changedAt >= Publisher.CHANGE_GAP then
        self:changed()
    elseif now - self.announcedAt >= Publisher.ANNOUNCE_EVERY then
        self:announce()
    end
end

-- The listing for a user who has just greeted us, or nil.
function Methods:message()
    if not self.listing or self.deps.silent() then
        return nil
    end
    return Codec.encode.listing(self:build())
end

-- nil when not listed.
function Methods:status()
    local listing = self.listing
    if not listing then
        return nil
    end
    local built = self:build()
    return {
        kind = listing.kind,
        activities = { unpack(listing.activities) },
        title = listing.title,
        note = listing.note,
        need = built.need,
        size = built.size,
        seq = listing.seq,
        postedAt = listing.postedAt,
        announcedAt = self.announcedAt,
        reached = self.reached or 0,
    }
end
