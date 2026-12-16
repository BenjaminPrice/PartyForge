local _, ns = ...

PartyForge = {
    version = ns.version,
    Access = ns.Access,
    Capabilities = ns.Capabilities,
    -- Activities the game offers, by native activity id; tables returned are copies.
    Catalog = {
        get = function(id)
            return ns.Boot.catalog():get(id)
        end,
        list = function(kind)
            return ns.Boot.catalog():list(kind)
        end,
        name = function(id)
            return ns.Boot.catalog():name(id)
        end,
        byAlias = function(text)
            return ns.Boot.catalog():byAlias(text)
        end,
        matchable = function(id)
            return ns.Boot.catalog():matchable(id)
        end,
    },
    -- Listings from every source, normalized; tables returned are copies. Empty/0 before login.
    Discovery = {
        list = function(filter)
            local store = ns.Boot.discovery()
            return store and store:list(filter) or {}
        end,
        get = function(key)
            local store = ns.Boot.discovery()
            return store and store:get(key)
        end,
        revision = function()
            local store = ns.Boot.discovery()
            return store and store:revision() or 0
        end,
        -- { native = { searchedAt, count, paused, failures }, opengroup = { count }, chat = { count },
        --   relay = { finder, chat } (entries relayed from other shards) }; nil before login.
        sources = ns.Boot.discoverySources,
        -- { kind, activities, roles, size, levelMin, levelMax, text, guessed } or nil.
        parsePost = ns.Boot.parsePost,
    },
    -- The browser window; the key binding calls toggle.
    UI = {
        toggle = ns.Browser.toggle,
        isShown = ns.Browser.isShown,
        openSettings = ns.Browser.openSettings,
        -- { look, suite = "EllesmereUI"|"ElvUI"|"PartyForge"|"Forever", lastError }
        skin = ns.Browser.skinStatus,
    },
    Queue = {
        -- Joins (or changes) the queue alone for activity ids; returns true, or false and a reason.
        join = ns.Boot.joinQueue,
        leave = ns.Boot.leaveQueue,
        -- Snapshot copy: queued, session, revision, waited, activities, roles, entries heard, stats, channel,
        -- preview (the group the match engine would pick); nil before login.
        status = ns.Boot.queueStatus,
    },
    OpenGroup = {
        -- Snapshot copy of the OpenGroup node; nil before login.
        status = ns.Boot.status,
        -- Copies of the OpenGroup listings heard, newest first; nil before login.
        listings = ns.Boot.listings,
        -- Sends an OpenGroup ping (diagnostics); returns the token or nil.
        ping = ns.Boot.ping,
    },
}
