local harness = require("support.diagnostics_harness")

describe("PartyForge Diagnostics commands", function()
    it("registers /pfdiag, its ping prefix and saved variables on load", function()
        local world = harness.new()

        assert.are.equal("/pfdiag", world.env.SLASH_PARTYFORGEDIAG1)
        assert.are.same({ entries = {}, chatlog = { lines = {} } }, world.db())
        assert.is_nil(world.eventFrame.events.ADDON_LOADED)
        assert.is_true(world.prefixes.PFDiag)
        assert.is_nil(world.prefixes.OpenGroup)
    end)

    it("replaces corrupt saved variables", function()
        assert.are.same({ entries = {}, chatlog = { lines = {} } }, harness.new({ savedVariables = "corrupt" }).db())
    end)

    it("keeps existing entries", function()
        local world = harness.new({ savedVariables = { entries = { { test = "inventory" } } } })

        world.slash("status")

        assert.are.equal(
            "PartyForge Diagnostics: 1/200 entries, native capture off, OpenGroup observation off, "
                .. "chat log off (0 lines)",
            world.lastPrinted()
        )
    end)

    it("records an inventory entry", function()
        local world = harness.new()

        world.slash("inventory")

        local entry = world.entries("inventory")[1]
        assert.are.equal(1000, entry.time)
        assert.are.equal("1.60.1 (71346)", entry.build)
        assert.are.equal(16001, entry.data.build.interface)
    end)

    it("captures native results only while enabled", function()
        local world = harness.new()
        assert.is_nil(world.eventFrame.events.LFG_LIST_SEARCH_RESULTS_RECEIVED)

        world.slash("NATIVE ON")
        world.fire("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        assert.are.equal(0, world.entries("native")[1].data.totalResults)

        world.slash("native off")
        assert.is_nil(world.eventFrame.events.LFG_LIST_SEARCH_RESULTS_RECEIVED)
    end)

    it("records a native snapshot on demand without enabling event capture", function()
        local world = harness.new()

        world.slash("native snapshot")

        assert.are.equal(1, #world.entries("native-snapshot"))
        assert.is_nil(world.eventFrame.events.LFG_LIST_SEARCH_RESULTS_RECEIVED)
        assert.are.equal(
            "PartyForge Diagnostics: native-snapshot recorded (0 captured, search AVAILABLE)",
            world.lastPrinted()
        )
    end)

    it("clears entries and explains unknown commands", function()
        local world = harness.new()
        world.slash("inventory")

        world.slash("clear")
        world.slash("bogus")
        world.slash("native maybe")
        world.slash("ping")

        assert.are.same({}, world.db().entries)
        assert.are.equal(
            "PartyForge Diagnostics: commands: catalog, chatlog on|off, inventory, listings, native on|off|snapshot, "
                .. "ping, party, og, opengroup on|off, queue, search [category], status, clear",
            world.printed[3]
        )
        assert.are.equal("PartyForge Diagnostics: usage: /pfdiag native on|off|snapshot", world.printed[4])
        assert.are.equal("PartyForge Diagnostics: usage: /pfdiag ping <Name>|party|raid|guild", world.printed[5])
    end)
end)

describe("ping", function()
    it("whispers a probe and records replies with round-trip time, keeping the target's case", function()
        local world = harness.new()

        world.slash("ping Tester")
        local sent = world.sent[1]
        assert.are.same({ "PFDiag", "WHISPER", "Tester" }, { sent.prefix, sent.distribution, sent.target })
        local nonce = sent.message:match("^P;(%w+)$")
        assert.is_truthy(nonce)

        world.advance(0.25)
        world.fire("CHAT_MSG_ADDON", "PFDiag", "R;" .. nonce, "WHISPER", "Tester")
        world.advance(5)

        assert.are.same({
            distribution = "WHISPER",
            target = "Tester",
            result = 0,
            replies = { { from = "Tester", distribution = "WHISPER", roundTripMs = 250 } },
        }, world.entries("ping")[1].data)
        assert.are.equal("PartyForge Diagnostics: ping WHISPER Tester: send result 0, 1 replies", world.lastPrinted())
    end)

    it("pings group distributions and ignores its own echo", function()
        local world = harness.new()

        world.slash("ping guild")
        local nonce = world.sent[1].message:match("^P;(%w+)$")
        world.fire("CHAT_MSG_ADDON", "PFDiag", "P;" .. nonce, "GUILD", "Me")
        world.fire("CHAT_MSG_ADDON", "PFDiag", "R;" .. nonce, "WHISPER", "Guildie")
        world.advance(5)

        assert.are.equal(1, #world.sent)
        assert.are.equal("GUILD", world.sent[1].distribution)
        assert.is_nil(world.sent[1].target)
        assert.are.equal(1, #world.entries("ping")[1].data.replies)
    end)

    it("answers probes from others once per interval and records them", function()
        local world = harness.new()

        world.fire("CHAT_MSG_ADDON", "PFDiag", "P;abc1", "PARTY", "Friend")
        world.fire("CHAT_MSG_ADDON", "PFDiag", "P;abc2", "PARTY", "Friend")
        world.advance(2)
        world.fire("CHAT_MSG_ADDON", "PFDiag", "P;abc3", "WHISPER", "Friend")

        assert.are.equal(2, #world.sent)
        assert.are.same(
            { prefix = "PFDiag", message = "R;abc1", distribution = "WHISPER", target = "Friend" },
            world.sent[1]
        )
        assert.are.equal("R;abc3", world.sent[2].message)
        assert.are.same(
            { from = "Friend", distribution = "PARTY", replyResult = 0 },
            world.entries("ping-received")[1].data
        )
    end)

    it("ignores malformed, oversized and unexpected messages", function()
        local world = harness.new()

        for _, text in ipairs({ "P;", "X;abc", "P;a-b", "P;" .. string.rep("a", 17), "R;unknown" }) do
            world.fire("CHAT_MSG_ADDON", "PFDiag", text, "WHISPER", "Stranger")
        end

        assert.are.same({}, world.sent)
        assert.are.same({}, world.db().entries)
    end)

    it("limits outgoing probes to the burst size", function()
        local world = harness.new()

        for _ = 1, 7 do
            world.slash("ping party")
        end

        assert.are.equal(5, #world.sent)
        assert.are.equal("PartyForge Diagnostics: ping skipped: sending too fast", world.lastPrinted())
        world.advance(1)
        world.slash("ping party")
        assert.are.equal(6, #world.sent)
    end)

    it("records failed sends", function()
        local world = harness.new({ sendResult = 11 })

        world.slash("ping party")
        world.advance(5)

        assert.are.equal(11, world.entries("ping")[1].data.result)
    end)
end)

describe("party panel", function()
    it("opens on demand, registers party events and hides in combat", function()
        local world = harness.new()
        assert.is_nil(world.eventFrame.events.PARTY_INVITE_REQUEST)

        world.slash("party")

        assert.is_true(world.eventFrame.events.PARTY_INVITE_REQUEST)
        assert.is_true(world.eventFrame.events.PLAYER_REGEN_DISABLED)
        assert.are.same({ "PartyForgeDiagnosticsPartyPanel" }, world.globals.UISpecialFrames)
        local panel = world.frameNamed("PartyForgeDiagnosticsPartyPanel")
        assert.is_true(panel:IsShown())

        world.fire("PLAYER_REGEN_DISABLED")
        assert.is_false(panel:IsShown())
    end)

    it("invites the typed target from a click and records the resulting events", function()
        local world = harness.new({ groupSize = 2 })
        world.slash("party")
        for _, frame in ipairs(world.frames) do
            if frame.kind == "EditBox" then
                frame.text = "Tester"
            end
        end

        world.button("Invite"):Click()
        world.advance(0.4)
        world.fire("GROUP_ROSTER_UPDATE")
        world.fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "Foo()")
        world.advance(5)

        assert.are.same({ name = "InviteUnit", args = { "Tester" } }, world.calls[1])
        local data = world.entries("party-action")[1].data
        assert.are.equal("invite", data.action)
        assert.are.equal("click", data.variant)
        assert.is_true(data.ok)
        assert.are.equal(0, data.calledAtMs)
        assert.are.same({ { event = "GROUP_ROSTER_UPDATE", atMs = 400, fields = { groupSize = 2 } } }, data.events)
    end)

    it("requires a target for invites", function()
        local world = harness.new()
        world.slash("party")

        world.button("Invite"):Click()

        assert.are.same({}, world.calls)
        assert.are.equal("PartyForge Diagnostics: enter a target name first", world.lastPrinted())
    end)

    it("runs timer variants one second later and records blocked actions", function()
        local world = harness.new()
        world.slash("party")

        world.button("Accept invite in 1s"):Click()
        assert.are.same({}, world.calls)
        world.advance(1)
        assert.are.same({ name = "AcceptGroup", args = {} }, world.calls[1])
        world.fire("ADDON_ACTION_BLOCKED", "PartyForge_Diagnostics", "AcceptGroup()")
        world.advance(5)

        local data = world.entries("party-action")[1].data
        assert.are.equal("timer", data.variant)
        assert.are.equal(1000, data.calledAtMs)
        assert.are.same({
            event = "ADDON_ACTION_BLOCKED",
            atMs = 1000,
            fields = { addon = "PartyForge_Diagnostics", ["function"] = "AcceptGroup()" },
        }, data.events[1])
    end)

    it("records errors raised by actions", function()
        local world = harness.new()
        world.slash("party")

        world.button("Decline invite"):Click()
        world.advance(5)

        local data = world.entries("party-action")[1].data
        assert.is_false(data.ok)
        assert.is_truthy(data.error:find("blocked", 1, true))
    end)

    it("flushes the previous action when a new one starts", function()
        local world = harness.new()
        world.slash("party")

        world.button("Role: Tank"):Click()
        world.button("Answer not ready"):Click()
        world.advance(5)

        local actions = world.entries("party-action")
        assert.are.equal("tank", actions[1].data.action)
        assert.are.equal("notready", actions[2].data.action)
        assert.are.same({ name = "UnitSetRole", args = { "player", "TANK" } }, world.calls[1])
        assert.are.same({ name = "ConfirmReadyCheck", args = { false } }, world.calls[2])
    end)

    it("records incoming invites and ready checks outside actions, with names", function()
        local world = harness.new()
        world.slash("party")

        world.fire("PARTY_INVITE_REQUEST", "Leader", true, false, true, true, false, false, "Player-1-ABC")
        world.fire("READY_CHECK_CONFIRM", "party2", false)
        world.fire("GROUP_ROSTER_UPDATE")

        local events = world.entries("party-event")
        assert.are.equal(2, #events)
        assert.are.same({
            name = "Leader",
            isTank = true,
            isHealer = false,
            isDamage = true,
            isNativeRealm = true,
            isCrossShard = false,
            allowMultipleRoles = false,
        }, events[1].data.fields)
        assert.are.same({ unit = "party2", isReady = false }, events[2].data.fields)
    end)
end)

describe("OpenGroup observation", function()
    it("counts message types, sizes and distributions without content or senders", function()
        local world = harness.new()

        world.slash("opengroup on")
        assert.is_true(world.prefixes.OpenGroup)
        world.fire("CHAT_MSG_ADDON", "OpenGroup", "L1;Leader;3;secret note", "WHISPER", "Leader")
        world.fire("CHAT_MSG_ADDON", "OpenGroup", "H1;1;60;0.6.3", "GUILD", "Someone")
        world.fire("CHAT_MSG_ADDON", "OpenGroup", "H1;2;60;0.6.3", "WHISPER", "Other")
        world.fire("CHAT_MSG_ADDON", "OpenGroup", ";;", "WHISPER", "Other")
        world.advance(30)
        world.slash("opengroup off")

        local data = world.entries("opengroup")[1].data
        assert.are.equal(30, data.seconds)
        assert.are.equal(4, data.messages)
        assert.are.same({ messages = 1, bytes = 23, distributions = { WHISPER = 1 } }, data.counts.L1)
        assert.are.same({ messages = 2, bytes = 26, distributions = { GUILD = 1, WHISPER = 1 } }, data.counts.H1)
        assert.are.equal(1, data.counts.other.messages)
        assert.are.equal("PartyForge Diagnostics: OpenGroup observation recorded (4 messages)", world.lastPrinted())
    end)

    it("ignores OpenGroup messages while off", function()
        local world = harness.new()

        world.fire("CHAT_MSG_ADDON", "OpenGroup", "H1;1", "WHISPER", "Someone")
        world.slash("opengroup off")

        assert.are.same({}, world.db().entries)
        assert.are.equal("PartyForge Diagnostics: OpenGroup observation was not on", world.lastPrinted())
    end)

    it("bounds the number of distinct message types", function()
        local observer = harness.new().ns.OpenGroupObserver.new({
            now = function()
                return 0
            end,
            record = function() end,
        })
        observer:start()

        for index = 1, 40 do
            observer:receive(string.format("%02d;x", index), "WHISPER", false)
        end
        observer:receive("hidden", nil, true)

        assert.are.equal(34, observer.tagCount)
        assert.are.equal(8, observer.counts.other.messages)
        assert.are.same({ messages = 1, bytes = 0, distributions = {} }, observer.counts.secret)
    end)
end)

describe("Bucket", function()
    it("refills over time up to capacity", function()
        local bucket = harness.new().ns.Bucket.new(2, 1, 0)

        assert.is_true(bucket:take(0))
        assert.is_true(bucket:take(0))
        assert.is_false(bucket:take(0.5))
        assert.is_true(bucket:take(1))
        assert.is_true(bucket:take(10))
        assert.is_true(bucket:take(10))
        assert.is_false(bucket:take(10))
    end)
end)

describe("Diagnostics log", function()
    it("defaults to 200 entries", function()
        assert.are.equal(200, harness.new().ns.Log.CAPACITY)
    end)

    it("drops the oldest entries beyond capacity", function()
        local db = {}
        local log = harness.new().ns.Log.attach(db, 3)

        for index = 1, 5 do
            log:add({ index = index })
        end

        assert.are.same({ { index = 3 }, { index = 4 }, { index = 5 } }, db.entries)
        assert.are.equal(3, log:count())
    end)
end)

describe("OpenGroup network readout", function()
    local function status()
        return {
            passive = false,
            shard = 47,
            peerCount = 2,
            queued = 1,
            peers = {
                { name = "Og User", shard = 12, level = 58, seen = 1, version = "0.6.3-beta", live = true },
                { name = "Gone User", shard = 3, level = 60, seen = 1, live = false },
            },
            sent = { sent = 4, refused = 1, throttled = 0, overflow = 0 },
            received = { received = 6, malformed = 1, overBudget = 0, relayed = 3, probes = { nearby = 2, chat = 1 } },
            nearbyQueued = 4,
            failures = { count = 0 },
            pings = { { name = "Partner", shard = 12, seconds = 0.42 } },
            listingCount = 2,
            listingStats = { stored = 4, stale = 1, delisted = 1, expired = 0, unconfirmedDropped = 1 },
            ownListing = {
                network = {
                    kind = "player",
                    seq = 7,
                    activities = { 811 },
                    title = "Heal BRD",
                    note = "no rush",
                    reached = 3,
                },
                finder = { listed = false, result = "refused", ours = false },
            },
            joinAsks = { waiting = 1, asked = 2 },
            spec = "Holy",
        }
    end

    local function listings()
        return {
            {
                leader = "Og Lead",
                shard = 12,
                size = 2,
                need = 5,
                age = 30,
                hops = 0,
                category = 2,
                activities = { 1234 },
                title = "Scholo",
                note = "need heals",
                unconfirmed = false,
            },
            {
                leader = "Far Lead",
                shard = 3,
                size = 1,
                need = 7,
                age = 5,
                hops = 1,
                category = 2,
                activities = { 99, 100 },
                title = "",
                unconfirmed = true,
            },
        }
    end

    local function withNode(world, pinged)
        world.globals.PartyForge.OpenGroup = {
            status = status,
            listings = listings,
            ping = function(name)
                pinged[#pinged + 1] = name
                return "token"
            end,
        }
    end

    it("says when the network has not started", function()
        local world = harness.new()

        world.slash("og")

        assert.are.equal("PartyForge Diagnostics: OpenGroup network not started yet", world.lastPrinted())
    end)

    it("prints counts, peers and ping replies", function()
        local world = harness.new()
        withNode(world, {})

        world.slash("og")

        assert.are.same({
            "PartyForge Diagnostics: OpenGroup network: shard 47, 2 peers, 2 listings, 1 queued",
            "PartyForge Diagnostics:   sent 4, refused 1, throttled 0, dropped 0; "
                .. "received 6, malformed 1, over budget 0, errors 0",
            "PartyForge Diagnostics:   hellos to possible users: 0 introduced, 0 friend, 0 whisper, 2 nearby, "
                .. "1 chat, 0 who; 4 nearby waiting",
            "PartyForge Diagnostics:   own listing: player, seq 7, 1 activities, sent to 3 users; "
                .. "Group Finder not listed (refused)",
            "PartyForge Diagnostics:   asking to join: 1 waiting for you, 2 groups asked; your spec reads as Holy",
            "PartyForge Diagnostics:   listings: 4 kept, 1 stale, 3 relayed, 1 delisted, 0 expired, "
                .. "1 unconfirmed dropped",
            "PartyForge Diagnostics:   Og User: shard 12, level 58, 0.6.3-beta",
            "PartyForge Diagnostics:   Gone User: shard 3, level 60, version unknown, offline",
            "PartyForge Diagnostics:   Og Lead: Scholo, shard 12, 2 in group, 30s old, 0 hops",
            "PartyForge Diagnostics:   Far Lead: activity 99, shard 3, 1 in group, 5s old, 1 hops, unconfirmed",
            "PartyForge Diagnostics:   ping reply from Partner on shard 12 in 0.4s",
        }, world.printed)
    end)

    it("logs a snapshot without OpenGroup users' names or listing text", function()
        local world = harness.new()
        withNode(world, {})

        world.slash("og log")

        local entry = world.entries("opengroup-node")[1]
        assert.are.equal(2, entry.data.peerCount)
        assert.are.same({ shard = 12, level = 58, version = "0.6.3-beta", live = true }, entry.data.peers[1])
        assert.is_nil(entry.data.peers[1].name)
        assert.are.same({
            shard = 12,
            category = 2,
            activityCount = 1,
            size = 2,
            need = 5,
            hops = 0,
            age = 30,
            unconfirmed = false,
            titleLength = 6,
            noteLength = 10,
        }, entry.data.listings[1])
        assert.is_nil(entry.data.listings[2].noteLength)
        local own = entry.data.ownListing.network
        assert.is_nil(own.title)
        assert.is_nil(own.note)
        assert.are.equal(8, own.titleLength)
        assert.are.equal(7, own.noteLength)
        assert.are.equal(0, entry.data.listings[2].titleLength)
    end)

    it("pings a named player and explains usage", function()
        local world = harness.new()
        local pinged = {}
        withNode(world, pinged)

        world.slash("og ping Og User")
        world.slash("og ping")

        assert.are.same({ "Og User" }, pinged)
        assert.are.equal("PartyForge Diagnostics: usage: /pfdiag og [log|ping <Name>]", world.lastPrinted())
    end)
end)

local function containsText(value, text)
    if type(value) == "string" then
        return value:find(text, 1, true) ~= nil
    end
    if type(value) == "table" then
        for key, item in pairs(value) do
            if containsText(key, text) or containsText(item, text) then
                return true
            end
        end
    end
    return false
end

describe("Discovery readout", function()
    local function listings()
        return {
            {
                key = "opengroup:Og Lead",
                source = "opengroup",
                owner = { name = "Og Lead" },
                kind = "group",
                activityInfo = { { id = 811, name = "Blackrock Depths" } },
                size = 4,
                roles = { tank = false, healer = true, damage = false },
                title = { status = "empty" },
                note = { status = "text", text = "last spot" },
                freshness = { age = 12 },
                trust = { confirmed = true, hops = 0 },
            },
            {
                key = "opengroup:Solo Guy",
                source = "opengroup",
                owner = { name = "Solo Guy" },
                kind = "player",
                activityInfo = {},
                size = 1,
                roles = {},
                title = { status = "text", text = "Anything" },
                note = { status = "notProvided" },
                freshness = { age = 40 },
                trust = { confirmed = false, hops = 1, via = "Relay Er" },
            },
        }
    end

    local function withDiscovery(world)
        world.globals.PartyForge.Discovery = {
            list = listings,
            revision = function()
                return 7
            end,
            sources = function()
                return {
                    native = { searchedAt = 970, count = 3, paused = true, failures = 1 },
                    opengroup = { count = 2 },
                    chat = { count = 4 },
                    relay = { finder = 5, chat = 1 },
                }
            end,
        }
    end

    it("prints each listing with its roles, title and note", function()
        local world = harness.new()
        withDiscovery(world)

        world.slash("listings")

        assert.are.same({
            "PartyForge Diagnostics: 2 listings",
            "PartyForge Diagnostics: native: 3 from a search 30s ago (paused: results unreadable here), "
                .. "1 failed searches; opengroup: 2; chat: 4; from other shards: 5 groups, 1 posts",
            'PartyForge Diagnostics:   Og Lead: group, Blackrock Depths, needs healer; title empty; note "last spot"; '
                .. "12s old, opengroup",
            'PartyForge Diagnostics:   Solo Guy: player, no activity, plays not stated; title "Anything"; '
                .. "note not provided; 40s old, opengroup, unconfirmed",
        }, world.printed)
    end)

    it("logs listing shapes without names or text", function()
        local world = harness.new()
        withDiscovery(world)

        world.slash("listings log")

        local entry = world.entries("discovery")[1].data
        assert.are.equal(7, entry.revision)
        assert.are.same({ searchedAt = 970, count = 3, paused = true, failures = 1 }, entry.sources.native)
        assert.are.same({
            source = "opengroup",
            kind = "group",
            activities = { 811 },
            size = 4,
            roles = { tank = false, healer = true, damage = false },
            titleStatus = "empty",
            noteStatus = "text",
            noteLength = 9,
            age = 12,
            confirmed = true,
            hops = 0,
        }, entry.listings[1])
        assert.is_false(containsText(world.db(), "Og Lead"))
        assert.is_false(containsText(world.db(), "Relay Er"))
        assert.is_false(containsText(world.db(), "last spot"))
    end)
end)

describe("Group Finder search test", function()
    local function withSearch(world, behaviour)
        world.searches = {}
        world.globals.C_LFGList.Search = function(...)
            world.searches[#world.searches + 1] = { ... }
            if behaviour == "error" then
                error("blocked by the game")
            end
        end
        world.globals.C_LFGList.GetSearchResults = function()
            return 2, { 11, 12 }
        end
    end

    it("searches the dungeon category by default and records results", function()
        local world = harness.new()
        withSearch(world)

        world.slash("search")
        world.fire("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        world.advance(5)

        assert.are.same({ { 2, 0, 0 } }, world.searches)
        local entry = world.entries("native-search")[1].data
        assert.are.same({ category = 2, call = "made", outcome = "results", results = 2, blocked = {} }, entry)
        assert.are.equal(
            "PartyForge Diagnostics: search test: call made, results (2 results), 0 blocked",
            world.lastPrinted()
        )
        assert.are.equal(0, #world.entries("native"))
    end)

    it("records blocked actions, failures and call errors for a chosen category", function()
        local world = harness.new()
        withSearch(world, "error")

        world.slash("search 114")
        world.fire("ADDON_ACTION_BLOCKED", "PartyForge_Diagnostics", "C_LFGList.Search()")
        world.fire("LFG_LIST_SEARCH_FAILED")
        world.advance(5)

        local entry = world.entries("native-search")[1].data
        assert.are.equal(114, entry.category)
        assert.are.equal("error", entry.call)
        assert.is_truthy(entry.error:find("blocked by the game", 1, true))
        assert.are.equal("failed", entry.outcome)
        assert.are.same({
            { event = "ADDON_ACTION_BLOCKED", addon = "PartyForge_Diagnostics", action = "C_LFGList.Search()" },
        }, entry.blocked)
    end)

    it("waits for an answer, runs one test at a time and stops listening afterwards", function()
        local world = harness.new()
        withSearch(world)

        world.slash("search")
        world.slash("search")
        assert.are.equal("PartyForge Diagnostics: a search test is already running", world.lastPrinted())
        world.advance(4.9)
        assert.are.equal(0, #world.entries("native-search"))
        world.advance(0.2)

        assert.are.equal("no answer", world.entries("native-search")[1].data.outcome)
        for _, event in ipairs({
            "ADDON_ACTION_BLOCKED",
            "ADDON_ACTION_FORBIDDEN",
            "LFG_LIST_SEARCH_FAILED",
            "LFG_LIST_SEARCH_RESULTS_RECEIVED",
        }) do
            assert.is_nil(world.eventFrame.events[event], event)
        end
        assert.are.equal(1, #world.searches)
    end)

    it("still captures native results during a test when capture is on", function()
        local world = harness.new()
        withSearch(world)

        world.slash("native on")
        world.slash("search")
        world.fire("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        world.advance(5)
        world.fire("LFG_LIST_SEARCH_RESULTS_RECEIVED")

        assert.are.equal(2, #world.entries("native"))
        assert.are.equal("results", world.entries("native-search")[1].data.outcome)
    end)
end)

describe("Chat log", function()
    local function channelLine(world, text, author, channel)
        world.fire("CHAT_MSG_CHANNEL", text, author, "", "2. " .. channel, "", "", 0, 2, channel)
    end

    it("keeps LookingForGroup and Trade lines with what the parser read, without authors", function()
        local world = harness.new()
        world.slash("chatlog on")

        channelLine(world, "LFM BRD 3/5 need heals", "Lead Er", "LookingForGroup 47")
        channelLine(world, "WTS bags", "Sell Er", "Trade - English")
        channelLine(world, "LFM BRD need tank", "Gen Er", "General 47")
        world.slash("chatlog off")

        local lines = world.db().chatlog.lines
        assert.are.equal(2, #lines)
        assert.are.same({
            at = 1000,
            channel = "LookingForGroup",
            text = "LFM BRD 3/5 need heals",
            got = {
                kind = "group",
                activities = {},
                roles = { tank = false, healer = true, damage = false },
                size = 3,
                guessed = { activities = false, roles = false, size = false },
            },
        }, lines[1])
        assert.are.same({ at = 1000, channel = "Trade", text = "WTS bags" }, lines[2])
        assert.is_false(containsText(world.db(), "Lead Er"))
        assert.are.equal("PartyForge Diagnostics: chat log off (2 lines kept)", world.lastPrinted())
        assert.is_nil(world.eventFrame.events.CHAT_MSG_CHANNEL)
    end)

    it("keeps the newest 200 lines, cut to 255 bytes, and clears with the log", function()
        local world = harness.new()
        world.slash("chatlog on")

        for index = 1, 201 do
            channelLine(world, "line " .. index .. " " .. string.rep("x", 300), "Some One", "Trade 47")
        end

        local lines = world.db().chatlog.lines
        assert.are.equal(200, #lines)
        assert.is_truthy(lines[1].text:find("^line 2 "))
        assert.are.equal(255, #lines[1].text)
        world.slash("clear")
        assert.are.same({}, world.db().chatlog.lines)
    end)

    it("skips hidden lines and explains usage", function()
        local hidden = require("support.secret").new()
        local world = harness.new({
            globals = {
                issecretvalue = function(value)
                    return value == hidden
                end,
            },
        })
        world.slash("chatlog on")

        channelLine(world, hidden, "Some One", "Trade 47")
        world.slash("chatlog")

        assert.are.same({}, world.db().chatlog.lines)
        assert.are.equal("PartyForge Diagnostics: usage: /pfdiag chatlog on|off", world.lastPrinted())
    end)
end)

describe("/pfdiag queue", function()
    local NAMES = { [799] = "Deadmines", [807] = "Uldaman" }

    local function status(queued)
        return {
            queued = queued,
            session = queued and "ab" or nil,
            revision = queued and 2 or nil,
            waited = queued and 42 or nil,
            activities = queued and { 799, 807 } or nil,
            roles = queued and { tank = true, dps = true } or nil,
            channel = {
                name = "PartyForgeQueue",
                index = queued and 5 or nil,
                sent = 3,
                failed = 1,
                lastFailure = "9",
            },
            stats = { sent = 4, received = 6, relayed = 2, dropped = { malformed = 1, ["not owner"] = 2 } },
            entries = {
                {
                    id = "He Al",
                    since = 900,
                    waited = 100,
                    activities = { 799 },
                    members = { { name = "He Al", roles = { healer = true } } },
                },
            },
            preview = queued and {
                activity = 799,
                entries = { "Ji Unit", "He Al" },
                roles = { ["Ji Unit"] = "tank", ["He Al"] = "healer" },
            } or nil,
        }
    end

    local function withQueue(world, queued, joins)
        world.globals.PartyForge.Catalog = {
            name = function(id)
                return NAMES[id] or ("Unknown activity " .. id)
            end,
            byAlias = function(text)
                return text:lower() == "dm" and { 799, 813 } or {}
            end,
        }
        world.globals.PartyForge.Queue = {
            status = function()
                return status(queued)
            end,
            join = function(ids)
                joins[#joins + 1] = ids
                if ids[1] == 1 then
                    return false, "no roles"
                end
                return true
            end,
            leave = function()
                joins[#joins + 1] = "leave"
            end,
        }
    end

    it("says when the queue has not started", function()
        local world = harness.new()

        world.slash("queue")

        assert.are.equal("PartyForge Diagnostics: queue not started yet", world.lastPrinted())
    end)

    it("prints the player's place, the channel, counts, players heard and the match preview", function()
        local world = harness.new()
        withQueue(world, true, {})

        world.slash("queue")

        assert.are.same({
            "PartyForge Diagnostics: Queue: queued for Deadmines, Uldaman as tank/dps (waited 42s, revision 2)",
            "PartyForge Diagnostics:   channel PartyForgeQueue: joined as 5; sent 3, failed 1 (last: 9)",
            "PartyForge Diagnostics:   whispers sent 4, received 6, passed on 2; dropped: 1 malformed, 2 not owner",
            "PartyForge Diagnostics:   heard 1 queued players",
            "PartyForge Diagnostics:   He Al: Deadmines; healer; waited 100s",
            "PartyForge Diagnostics:   match preview: Deadmines: Ji Unit (tank), He Al (healer)",
        }, world.printed)
    end)

    it("prints an empty queue", function()
        local world = harness.new()
        withQueue(world, false, {})

        world.slash("queue")

        assert.are.equal("PartyForge Diagnostics: Queue: not queued", world.printed[1])
        assert.are.equal(
            "PartyForge Diagnostics:   channel PartyForgeQueue: not joined; sent 3, failed 1 (last: 9)",
            world.printed[2]
        )
        assert.are.equal("PartyForge Diagnostics:   match preview: no complete group yet", world.lastPrinted())
    end)

    it("joins by id or dungeon name, leaves, and explains usage", function()
        local world = harness.new()
        local joins = {}
        withQueue(world, false, joins)

        world.slash("queue join 807, dm")
        assert.are.equal("PartyForge Diagnostics: queued for Uldaman, Deadmines", world.lastPrinted())
        world.slash("queue join 1")
        assert.are.equal("PartyForge Diagnostics: not queued: no roles", world.lastPrinted())
        world.slash("queue join nowhere")
        assert.are.equal("PartyForge Diagnostics: unknown activity: nowhere", world.lastPrinted())
        world.slash("queue leave")
        assert.are.equal("PartyForge Diagnostics: left the queue", world.lastPrinted())
        world.slash("queue join")
        assert.are.equal(
            "PartyForge Diagnostics: usage: /pfdiag queue [join <dungeon or id>, ...|leave|log]",
            world.lastPrinted()
        )

        assert.are.same({ { 807, 799 }, { 1 }, "leave" }, joins)
    end)

    it("logs the queue without other players' names", function()
        local world = harness.new()
        withQueue(world, true, {})

        world.slash("queue log")

        local entry = world.entries("queue")[1]
        assert.are.same({ { activities = { 799 }, roles = "healer", size = 1, waited = 100 } }, entry.data.entries)
        assert.are.same({ activity = 799, entries = 2 }, entry.data.preview)
        assert.are.equal("tank/dps", entry.data.roles)
        assert.is_false(containsText(entry.data, "He Al"))
        assert.is_false(containsText(entry.data, "Ji Unit"))
    end)
end)
