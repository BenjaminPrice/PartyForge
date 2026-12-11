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
    OpenGroup = {
        -- Snapshot copy of the OpenGroup node; nil before login.
        status = ns.Boot.status,
        -- Copies of the OpenGroup listings heard, newest first; nil before login.
        listings = ns.Boot.listings,
        -- Sends an OpenGroup ping (diagnostics); returns the token or nil.
        ping = ns.Boot.ping,
    },
}
