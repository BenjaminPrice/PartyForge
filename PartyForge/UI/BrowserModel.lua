local _, ns = ...

-- What the browser window shows, worked out from discovery listings: filter state, cards (one per
-- group however many sources reported it) under Groups and Players headers, details of a card, and
-- the status and empty-list text. No frames here.
local BrowserModel = {
    ORIGINS = { "native", "opengroup", "chat", "shard" },
    ORIGIN_NAMES = { native = "Group Finder", opengroup = "OpenGroup", chat = "Chat", shard = "Other shards" },
    SECTIONS = { "group", "player" },
    SECTION_NAMES = { group = "Groups", player = "Players" },
    SECTION_OF = { group = "group", summon = "group", bgOffer = "group", player = "player", bgWant = "player" },
    SORTS = {
        { column = "age", label = "Newest first", descending = false },
        { column = "name", label = "Name", descending = false },
        { column = "activity", label = "Activity", descending = false },
        { column = "size", label = "Largest group", descending = true },
    },
    MEMBER_ROLES = { TANK = "tank", HEALER = "healer", DAMAGER = "damage" },
    ROLES = { "tank", "healer", "damage" },
    ROLE_LETTERS = { tank = "T", healer = "H", damage = "D" },
    ROLE_NAMES = { tank = "tank", healer = "healer", damage = "damage" },
    KIND_ACTIVITY = {
        summon = "Summon",
        bgOffer = "Battleground queue offer",
        bgWant = "Battleground queue wanted",
    },
    INVITES_YOU = { group = true, summon = true, bgOffer = true },
}
ns.BrowserModel = BrowserModel

local ROLES = BrowserModel.ROLES

function BrowserModel.defaultState()
    return {
        activities = nil,
        role = nil,
        origins = { native = true, opengroup = true, chat = true, shard = true },
        text = "",
        sort = { column = "age", descending = false },
        collapsed = { group = false, player = false },
    }
end

local function sortFor(column)
    for _, sort in ipairs(BrowserModel.SORTS) do
        if sort.column == column then
            return sort
        end
    end
    return nil
end

local function isRole(value)
    return value == "tank" or value == "healer" or value == "damage"
end

-- A usable state from whatever was saved; anything unrecognised falls back to the default.
function BrowserModel.restoreState(saved)
    local state = BrowserModel.defaultState()
    if type(saved) ~= "table" then
        return state
    end
    if type(saved.activities) == "table" then
        local ids = {}
        for _, id in ipairs(saved.activities) do
            if type(id) == "number" then
                ids[#ids + 1] = id
            end
        end
        state.activities = #ids > 0 and ids or nil
    end
    state.role = isRole(saved.role) and saved.role or nil
    if type(saved.origins) == "table" then
        for _, origin in ipairs(BrowserModel.ORIGINS) do
            state.origins[origin] = saved.origins[origin] ~= false
        end
    end
    state.text = type(saved.text) == "string" and saved.text or ""
    local sort = type(saved.sort) == "table" and sortFor(saved.sort.column)
    if sort then
        state.sort = { column = sort.column, descending = sort.descending }
    end
    if type(saved.collapsed) == "table" then
        for _, section in ipairs(BrowserModel.SECTIONS) do
            state.collapsed[section] = saved.collapsed[section] == true
        end
    end
    return state
end

function BrowserModel.isFiltered(state)
    for _, origin in ipairs(BrowserModel.ORIGINS) do
        if not state.origins[origin] then
            return true
        end
    end
    return state.activities ~= nil or state.role ~= nil or state.text ~= ""
end

-- Filters the store applies; the rest (origins, text) are applied to its result.
function BrowserModel.storeFilter(state)
    return { activities = state.activities, role = state.role }
end

-- "shard" for anything reported from another shard; otherwise the listing's source.
function BrowserModel.originOf(listing)
    if listing.source == "relay" or (listing.source == "chat" and (listing.trust.hops or 0) > 0) then
        return "shard"
    end
    return listing.source
end

function BrowserModel.badge(listing)
    local origin = BrowserModel.originOf(listing)
    if origin == "native" then
        return "GF"
    elseif origin == "opengroup" then
        return "OG"
    elseif origin == "chat" then
        return "Chat"
    end
    local shard = listing.where and listing.where.shard
    return shard and ("Shard " .. tostring(shard)) or "Other shard"
end

local function textOf(field)
    return field and field.status == "text" and field.text or nil
end

local function contains(haystack, needle)
    return type(haystack) == "string" and haystack:lower():find(needle, 1, true) ~= nil
end

local function matchesText(listing, needle)
    if needle == "" then
        return true
    end
    if contains(listing.owner.name, needle) or contains(textOf(listing.title), needle) then
        return true
    end
    if contains(textOf(listing.note), needle) then
        return true
    end
    for _, info in ipairs(listing.activityInfo) do
        if contains(info.name, needle) then
            return true
        end
    end
    return false
end

local function firstHand(listing)
    return (listing.trust.hops or 0) == 0
end

-- First-hand before reported, then newest, then by key.
local function preferred(a, b)
    if firstHand(a) ~= firstHand(b) then
        return firstHand(a)
    end
    if a.freshness.sentAt ~= b.freshness.sentAt then
        return a.freshness.sentAt > b.freshness.sentAt
    end
    return a.key < b.key
end

local function groupRelated(listings)
    local byKey = {}
    for _, listing in ipairs(listings) do
        byKey[listing.key] = listing
    end
    local placed, groups = {}, {}
    for _, listing in ipairs(listings) do
        if not placed[listing.key] then
            local group, pending = {}, { listing }
            placed[listing.key] = true
            while #pending > 0 do
                local current = table.remove(pending)
                group[#group + 1] = current
                for _, key in ipairs(current.related or {}) do
                    if byKey[key] and not placed[key] then
                        placed[key] = true
                        pending[#pending + 1] = byKey[key]
                    end
                end
            end
            table.sort(group, preferred)
            groups[#groups + 1] = group
        end
    end
    return groups
end

function BrowserModel.ageText(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    if seconds < 60 then
        return seconds .. "s"
    elseif seconds < 3600 then
        return math.floor(seconds / 60) .. "m"
    end
    return math.floor(seconds / 3600) .. "h"
end

local function activityText(listing)
    local names = {}
    for index, info in ipairs(listing.activityInfo) do
        names[index] = info.name
    end
    if #names > 0 then
        return table.concat(names, ", ")
    end
    return BrowserModel.KIND_ACTIVITY[listing.kind] or "Activity not stated"
end

local function fullSize(listing)
    local size
    for _, info in ipairs(listing.activityInfo) do
        if not info.size or (size and size ~= info.size) then
            return nil
        end
        size = info.size
    end
    return size
end

local function sizeText(listing, guessed)
    if listing.kind == "player" then
        return ""
    end
    local mark = guessed and "?" or ""
    if not listing.size then
        local full = fullSize(listing)
        return full and ("?/" .. full) or "?"
    end
    local full = fullSize(listing)
    return (full and (listing.size .. "/" .. full) or tostring(listing.size)) .. mark
end

-- roles: the roles marked true; unknown when no role is stated at all.
local function roleSummary(listing, guessed)
    local list, stated = {}, false
    for _, role in ipairs(ROLES) do
        local value = listing.roles and listing.roles[role]
        if value ~= nil then
            stated = true
        end
        if value == true then
            list[#list + 1] = role
        end
    end
    local letters = {}
    for index, role in ipairs(list) do
        letters[index] = BrowserModel.ROLE_LETTERS[role]
    end
    local text = stated and table.concat(letters, " ") or "?"
    if guessed then
        text = text .. "?"
    end
    return list, text, not stated
end

local function guessedField(listing, field)
    return listing.guessed ~= nil and listing.guessed[field] == true
end

local function headline(listing)
    local line = textOf(listing.title) or textOf(listing.note)
    return line and (line:match("^[^\n]*")) or nil
end

-- A member's one role: the game's assigned role, or the only role an advert gives; nil otherwise.
local function memberRole(member)
    local assigned = BrowserModel.MEMBER_ROLES[member.assignedRole]
    if assigned or not member.roles then
        return assigned
    end
    local only
    for _, role in ipairs(ROLES) do
        if member.roles[role] then
            only = only == nil and role or false
        end
    end
    return only or nil
end

-- Members per role when the source lists members with roles; nil otherwise.
local function roleCounts(listing)
    if not listing.members or #listing.members == 0 then
        return nil
    end
    local counts = { tank = 0, healer = 0, damage = 0 }
    for _, member in ipairs(listing.members) do
        local role = memberRole(member)
        if not role then
            return nil
        end
        counts[role] = counts[role] + 1
    end
    return counts
end

local function badgesOf(group)
    local seen, order = {}, {}
    local rank = { native = 1, opengroup = 2, chat = 3, shard = 4 }
    local sorted = {}
    for index, listing in ipairs(group) do
        sorted[index] = listing
    end
    table.sort(sorted, function(a, b)
        local left, right = rank[BrowserModel.originOf(a)], rank[BrowserModel.originOf(b)]
        if left ~= right then
            return left < right
        end
        return a.key < b.key
    end)
    for _, listing in ipairs(sorted) do
        local badge = BrowserModel.badge(listing)
        if not seen[badge] then
            seen[badge] = true
            order[#order + 1] = badge
        end
    end
    return order
end

local function rowOf(group)
    local primary = group[1]
    local rolesGuessed = guessedField(primary, "roles")
    local roles, rolesText, rolesUnknown = roleSummary(primary, rolesGuessed)
    local uncertain = primary.uncertain or {}
    local age = primary.freshness.age or 0
    for _, listing in ipairs(group) do
        age = math.min(age, listing.freshness.age or age)
    end
    return {
        key = primary.key,
        listings = group,
        kind = primary.kind,
        name = primary.owner.name,
        classFile = primary.owner.classFile,
        level = primary.owner.level,
        activity = activityText(primary),
        activityGuessed = guessedField(primary, "activities"),
        line = headline(primary),
        roles = roles,
        rolesText = rolesText,
        rolesUncertain = rolesGuessed or rolesUnknown or uncertain.role == true,
        size = sizeText(primary, guessedField(primary, "size")),
        sizeValue = primary.kind ~= "player" and primary.size or nil,
        badges = table.concat(badgesOf(group), "+"),
        badgeList = badgesOf(group),
        section = BrowserModel.SECTION_OF[primary.kind] or "group",
        roleCounts = roleCounts(primary),
        zone = primary.where and primary.where.zone,
        age = age,
        ageText = BrowserModel.ageText(age),
    }
end

local SORT_VALUES = {
    name = function(row)
        return (row.name or ""):lower()
    end,
    activity = function(row)
        return row.activity:lower()
    end,
    size = function(row)
        return row.sizeValue or -1
    end,
    age = function(row)
        return row.age
    end,
}

local function sortRows(rows, sort)
    local value = SORT_VALUES[sort.column] or SORT_VALUES.age
    table.sort(rows, function(a, b)
        local left, right = value(a), value(b)
        if left ~= right then
            if sort.descending then
                return left > right
            end
            return left < right
        end
        return a.key < b.key
    end)
end

-- listings: the store's list for storeFilter(state). Returns the rows to show.
function BrowserModel.rows(listings, state)
    local needle = (state.text or ""):lower():match("^%s*(.-)%s*$")
    local kept = {}
    for _, listing in ipairs(listings) do
        if state.origins[BrowserModel.originOf(listing)] and matchesText(listing, needle) then
            kept[#kept + 1] = listing
        end
    end
    local rows = {}
    for index, group in ipairs(groupRelated(kept)) do
        rows[index] = rowOf(group)
    end
    sortRows(rows, state.sort)
    return rows
end

-- Why a row's values may be incomplete, for its tooltip.
function BrowserModel.rowHints(row)
    local primary, hints = row.listings[1], {}
    if row.activityGuessed then
        hints[#hints + 1] = "Activity guessed from the post's wording."
    end
    if guessedField(primary, "roles") then
        hints[#hints + 1] = "Roles guessed from class names in the post."
    elseif row.rolesText == "?" then
        hints[#hints + 1] = "Roles not stated."
    end
    if guessedField(primary, "size") then
        hints[#hints + 1] = "Group size guessed from the post."
    end
    if not firstHand(primary) then
        hints[#hints + 1] = "Reported by another player, not seen by you."
    end
    return hints
end

function BrowserModel.setSort(state, column)
    local sort = sortFor(column) or BrowserModel.SORTS[1]
    state.sort = { column = sort.column, descending = sort.descending }
end

function BrowserModel.sortLabel(state)
    return (sortFor(state.sort.column) or BrowserModel.SORTS[1]).label
end

-- The list as shown: a header per section with its count, then its cards unless it is collapsed.
-- Sections without cards are left out.
function BrowserModel.entries(rows, state)
    local bySection = {}
    for _, row in ipairs(rows) do
        local list = bySection[row.section] or {}
        bySection[row.section] = list
        list[#list + 1] = row
    end
    local out = {}
    for _, section in ipairs(BrowserModel.SECTIONS) do
        local list = bySection[section]
        if list then
            local collapsed = state.collapsed[section] == true
            out[#out + 1] = {
                header = true,
                section = section,
                label = string.format("%s - %d", BrowserModel.SECTION_NAMES[section], #list),
                collapsed = collapsed,
            }
            if not collapsed then
                for _, row in ipairs(list) do
                    out[#out + 1] = row
                end
            end
        end
    end
    return out
end

function BrowserModel.toggleSection(state, section)
    state.collapsed[section] = not state.collapsed[section]
end

function BrowserModel.toggleActivity(state, id)
    local ids, found = {}, false
    for _, current in ipairs(state.activities or {}) do
        if current == id then
            found = true
        else
            ids[#ids + 1] = current
        end
    end
    if not found then
        ids[#ids + 1] = id
    end
    state.activities = #ids > 0 and ids or nil
end

function BrowserModel.hasActivity(state, id)
    for _, current in ipairs(state.activities or {}) do
        if current == id then
            return true
        end
    end
    return false
end

-- Categories with their activities for the activity menu:
-- { { id, name, activities = { { id, name, levelMin, levelMax } } } }.
function BrowserModel.activityMenu(catalog)
    local byCategory = {}
    for _, activity in ipairs(catalog:list()) do
        local list = byCategory[activity.categoryID] or {}
        byCategory[activity.categoryID] = list
        list[#list + 1] =
            { id = activity.id, name = activity.name, levelMin = activity.levelMin, levelMax = activity.levelMax }
    end
    local menu = {}
    for _, category in ipairs(catalog:categories()) do
        if byCategory[category.id] then
            menu[#menu + 1] = { id = category.id, name = category.name, activities = byCategory[category.id] }
        end
    end
    return menu
end

-- Dungeons and raids whose suggested levels include the player's level.
function BrowserModel.suitableActivities(catalog, level)
    local ids = {}
    if not level then
        return ids
    end
    for _, activity in ipairs(catalog:list()) do
        local kind = activity.kind == "dungeon" or activity.kind == "raid"
        if
            kind
            and activity.levelMin
            and activity.levelMax
            and level >= activity.levelMin
            and level <= activity.levelMax
        then
            ids[#ids + 1] = activity.id
        end
    end
    return ids
end

-- "52-60", "52+" or nil, from an activity's suggested levels.
function BrowserModel.levelText(activity)
    if not activity.levelMin then
        return nil
    elseif activity.levelMax and activity.levelMax ~= activity.levelMin then
        return string.format("%d-%d", activity.levelMin, activity.levelMax)
    end
    return activity.levelMax and tostring(activity.levelMin) or (activity.levelMin .. "+")
end

function BrowserModel.activityLabel(state, catalog)
    local ids = state.activities or {}
    if #ids == 0 then
        return "Any activity"
    elseif #ids == 1 then
        return catalog:name(ids[1])
    end
    return #ids .. " activities"
end

local function levels(info)
    if info.levelMin and info.levelMax then
        return string.format("%s (%d-%d)", info.name, info.levelMin, info.levelMax)
    end
    return info.name
end

local function seenLine(listing)
    local origin = BrowserModel.originOf(listing)
    local age = BrowserModel.ageText(listing.freshness.age)
    local where = listing.where or {}
    if origin == "native" then
        local zone = where.zone and (", in " .. where.zone) or ""
        return string.format("Group Finder search, %s ago%s", age, zone)
    elseif origin == "opengroup" then
        local via = listing.trust.via and (", passed on by " .. listing.trust.via) or ""
        local confirmed = listing.trust.confirmed and "" or ", not yet confirmed"
        return string.format("OpenGroup, %s ago%s%s", age, via, confirmed)
    elseif origin == "chat" then
        return string.format("%s chat, %s ago", where.channel or "Public", age)
    end
    local shard = where.shard and ("shard " .. tostring(where.shard)) or "another shard"
    local via = listing.trust.via and (" by " .. listing.trust.via) or ""
    return string.format("Reported from %s%s, %s ago", shard, via, age)
end

local ROLE_BITS = { tank = 1, healer = 2, damage = 4 }

-- Role bits from a listing's roles set.
function BrowserModel.roleBits(roles)
    local bits = 0
    for role, bit in pairs(ROLE_BITS) do
        if type(roles) == "table" and roles[role] then
            bits = bits + bit
        end
    end
    return bits
end

-- Which whisper a listing gets: asking to join it, or inviting its player.
function BrowserModel.whisperKind(listing)
    return BrowserModel.INVITES_YOU[listing.kind] and "ask" or "invite"
end

-- WhisperTemplate values for whispering this listing's owner.
function BrowserModel.whisperValues(listing, player)
    local info = listing.activityInfo[1]
    local values = {
        activity = info and info.name,
        level = player.level,
        spec = player.spec,
        class = player.className,
        me = player.name and ns.Player.short(player.name),
    }
    if BrowserModel.whisperKind(listing) == "ask" then
        values.leader = listing.owner.name and ns.Player.short(listing.owner.name)
        local offered = ns.JoinAsks.offeredRoles(player.roles or 0, BrowserModel.roleBits(listing.roles))
        values.roles = ns.JoinAsks.rolesText(offered)
    end
    return values
end

local function whisperText(listing, ctx)
    local kind = BrowserModel.whisperKind(listing)
    local template = ctx.whisperTemplate and ctx.whisperTemplate(kind) or ns.WhisperTemplate.DEFAULTS[kind]
    return ns.WhisperTemplate.render(template, BrowserModel.whisperValues(listing, ctx.player or {}))
end

-- ctx: { player = { name, level, className, spec, roles (role bits) }, isMe(name) -> bool,
-- whisperTemplate(kind) -> the player's wording (WhisperTemplate),
-- className(classFile) -> string|nil, canAsk() -> ok, reason, askedAt(name) -> time|nil }
function BrowserModel.details(row, ctx)
    local primary = row.listings[1]
    local name = primary.owner.name
    local who = { name or "Name not loaded yet" }
    if primary.owner.level then
        who[#who + 1] = "level " .. primary.owner.level
    end
    local className = primary.owner.classFile and ctx.className(primary.owner.classFile)
    if className then
        who[#who + 1] = className
    end
    local activities = {}
    for index, info in ipairs(primary.activityInfo) do
        activities[index] = levels(info)
    end
    local notes, seenNotes = {}, {}
    for _, listing in ipairs(row.listings) do
        local text = textOf(listing.note)
        if text and not seenNotes[text] then
            seenNotes[text] = true
            notes[#notes + 1] = text
        end
    end
    local seen = {}
    for index, listing in ipairs(row.listings) do
        seen[index] = seenLine(listing)
    end
    local members = {}
    for index, member in ipairs(primary.members or {}) do
        members[index] = { classFile = member.classFile, level = member.level, role = memberRole(member) }
    end
    local reason
    if not name then
        reason = "The name has not loaded yet."
    elseif ctx.isMe(name) then
        reason = "This is you."
    end
    local inviteReason = reason
        or (not (row.kind == "player" or row.kind == "bgWant") and "Groups invite you: whisper the leader.")
        or nil
    return {
        heading = table.concat(who, " · "),
        activities = #activities > 0 and table.concat(activities, ", ") or activityText(primary),
        activityGuessed = row.activityGuessed,
        levelRange = primary.levelMin and string.format("Levels %d-%d", primary.levelMin, primary.levelMax) or nil,
        title = textOf(primary.title),
        notes = notes,
        members = members,
        zone = primary.where and primary.where.zone,
        seen = seen,
        whisper = {
            enabled = reason == nil,
            reason = reason,
            target = name,
            text = whisperText(primary, ctx),
        },
        invite = { enabled = inviteReason == nil, reason = inviteReason, target = name },
        ask = BrowserModel.askEntry(row, primary, name, reason, ctx),
    }
end

-- Ask to join, for OpenGroup groups only; nil for other listings.
function BrowserModel.askEntry(row, primary, name, reason, ctx)
    if row.kind ~= "group" or primary.source ~= ns.OpenGroupSource.SOURCE or not ctx.canAsk then
        return nil
    end
    local ok, blocked = ctx.canAsk()
    reason = reason or (not ok and blocked) or nil
    return {
        enabled = reason == nil,
        reason = reason,
        target = name,
        need = BrowserModel.roleBits(primary.roles),
        askedAt = name and ctx.askedAt(name) or nil,
    }
end

-- total: listings before any filter; shown: rows after filters; sources: Discovery.sources();
-- peerCount: known OpenGroup users.
function BrowserModel.emptyText(total, shown, sources, peerCount)
    if shown > 0 then
        return nil
    end
    if total > 0 then
        return string.format("%d listing%s hidden by your filters.", total, total == 1 and "" or "s")
    end
    local hints = { "No listings yet." }
    local native = sources and sources.native
    if not (native and native.searchedAt) then
        hints[#hints + 1] = "Search the Group Finder below to list its groups."
    end
    if (peerCount or 0) == 0 then
        hints[#hints + 1] = "No OpenGroup users heard yet."
    end
    hints[#hints + 1] = "Group posts in LookingForGroup and Trade chat appear here as they are posted."
    return table.concat(hints, "\n")
end

function BrowserModel.statusText(sources, peerCount, now)
    if not sources then
        return "Starting..."
    end
    local native = sources.native or {}
    local finder
    if native.off then
        finder = "Group Finder off"
    elseif native.paused then
        finder = "Group Finder paused (protected data)"
    elseif native.searchedAt then
        finder =
            string.format("Group Finder %d (%s ago)", native.count or 0, BrowserModel.ageText(now - native.searchedAt))
    else
        finder = "Group Finder not searched"
    end
    local opengroup = sources.opengroup or {}
    local network = opengroup.off and "OpenGroup off"
        or string.format("OpenGroup %d users, %d listed", peerCount or 0, opengroup.count or 0)
    local chat = sources.chat or {}
    local relay = sources.relay or {}
    return string.format(
        "%s · %s · %s · %s",
        finder,
        network,
        chat.off and "Chat off" or ("Chat " .. (chat.count or 0)),
        relay.off and "Other shards off" or ("Other shards " .. (relay.finder or 0))
    )
end
