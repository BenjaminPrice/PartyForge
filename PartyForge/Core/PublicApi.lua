local _, ns = ...

PartyForge = {
    version = ns.version,
    Access = ns.Access,
    Capabilities = ns.Capabilities,
    OpenGroup = {
        -- Snapshot copy of the OpenGroup node; nil before login.
        status = ns.Boot.status,
        -- Copies of the OpenGroup listings heard, newest first; nil before login.
        listings = ns.Boot.listings,
        -- Sends an OpenGroup ping (diagnostics); returns the token or nil.
        ping = ns.Boot.ping,
    },
}
