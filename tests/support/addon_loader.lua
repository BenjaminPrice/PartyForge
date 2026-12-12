local toc = require("toc")

local loader = {}

function loader.load(addonName, globals)
    local manifest = toc.read(addonName .. "/" .. addonName .. ".toc")
    if not getmetatable(globals) then
        setmetatable(globals, { __index = _G })
    end
    local env = setmetatable({}, { __index = globals })
    local ns = {}
    for _, file in ipairs(manifest.files) do
        local chunk = assert(loadfile(addonName .. "/" .. file))
        setfenv(chunk, env)
        chunk(addonName, ns)
    end
    return ns, env, manifest
end

local function inertFrame()
    return {
        RegisterEvent = function() end,
        UnregisterEvent = function() end,
        SetScript = function() end,
    }
end

function loader.partyForgeGlobals(overrides)
    local globals = {
        C_AddOns = {
            GetAddOnMetadata = function()
                return "0.0.0-test"
            end,
        },
        CreateFrame = inertFrame,
        SlashCmdList = {},
    }
    for key, value in pairs(overrides or {}) do
        globals[key] = value
    end
    return globals
end

return loader
