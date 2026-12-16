local _, ns = ...

-- The words PartyForge uses for the three roles, on its screens and in whispers. The player picks one
-- of the common terms or types their own in settings.
local RoleNames = {
    ROLES = { "tank", "healer", "damage" },
    PRESETS = {
        tank = { "Tank", "Tanking", "Tanker", "Prot" },
        healer = { "Healer", "Heals", "Heal", "Healing" },
        damage = { "Damage", "DPS", "Damage dealer" },
    },
    MAX_LETTERS = 20,
}
ns.RoleNames = RoleNames

-- The queue's role words map onto these.
local ALIASES = { dps = "damage" }

local resolve

-- chosen(role) -> the player's word for a role, or nil for the default.
function RoleNames.use(chosen)
    resolve = chosen
end

function RoleNames.default(role)
    role = ALIASES[role] or role
    local presets = RoleNames.PRESETS[role]
    return presets and presets[1] or nil
end

function RoleNames.name(role)
    role = ALIASES[role] or role
    return (resolve and resolve(role)) or RoleNames.default(role)
end

function RoleNames.isRole(role)
    return RoleNames.PRESETS[role] ~= nil
end

function RoleNames.isPreset(role, text)
    for _, preset in ipairs(RoleNames.PRESETS[role] or {}) do
        if preset == text then
            return true
        end
    end
    return false
end

-- A typed name made safe to show: no escape codes or line breaks, spaces trimmed, at most MAX_LETTERS.
function RoleNames.clean(text)
    if type(text) ~= "string" then
        return ""
    end
    text = text:gsub("[|%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    return text:sub(1, RoleNames.MAX_LETTERS)
end
