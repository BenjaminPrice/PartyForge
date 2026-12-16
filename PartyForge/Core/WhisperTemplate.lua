local _, ns = ...

-- The whisper messages players can reword in settings. {token} inserts a value; text in [brackets] is
-- dropped when a token inside it has no value. Unknown tokens stay as typed. Runs of spaces collapse
-- and spaces before punctuation go.
local WhisperTemplate = {
    KINDS = { "ask", "invite" },
    NAMES = { ask = "Asking to join a group", invite = "Inviting a player" },
    DEFAULTS = {
        ask = "Hi! I'd like to join your {activity} group. Level {level} {spec} {class}[ ({roles})].",
        invite = "Hi! Would you like to join my group[ for {activity}]?",
    },
    TOKENS = { "activity", "leader", "level", "spec", "class", "roles", "me" },
    TOKEN_HELP = {
        activity = "the activity",
        leader = "the group's leader (asking only)",
        level = "your level",
        spec = "your spec",
        class = "your class",
        roles = "the roles you would fill (asking only)",
        me = "your name",
    },
    MAX_LETTERS = 255,
}
ns.WhisperTemplate = WhisperTemplate

local known = {}
for _, token in ipairs(WhisperTemplate.TOKENS) do
    known[token] = true
end

local function valueOf(values, token)
    local value = values[token]
    if value == nil then
        return ""
    end
    return tostring(value)
end

local function fill(text, values)
    local missing = false
    local filled = text:gsub("{(%w+)}", function(token)
        if not known[token] then
            return nil
        end
        local value = valueOf(values, token)
        if value == "" then
            missing = true
        end
        return value
    end)
    return filled, missing
end

function WhisperTemplate.isKind(kind)
    return WhisperTemplate.DEFAULTS[kind] ~= nil
end

-- values: { activity, leader, level, spec, class, roles, me }; nil or "" for unknown values.
function WhisperTemplate.render(template, values)
    local optional = template:gsub("%[([^%[%]]*)%]", function(inner)
        local filled, missing = fill(inner, values)
        return missing and "" or filled
    end)
    local text = fill(optional, values)
    text = text:gsub("%s+", " "):gsub(" ([%.,!%?%)])", "%1")
    return (text:gsub("^ ", ""):gsub(" $", ""))
end
