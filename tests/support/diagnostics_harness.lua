local loader = require("support.addon_loader")

local harness = {}

local function noop() end

local FrameMethods = {}

function FrameMethods:SetScript(name, handler)
    self.scripts[name] = handler
end

function FrameMethods:GetScript(name)
    return self.scripts[name]
end

function FrameMethods:RegisterEvent(event)
    self.events[event] = true
end

function FrameMethods:UnregisterEvent(event)
    self.events[event] = nil
end

function FrameMethods:Show()
    self.shown = true
end

function FrameMethods:Hide()
    self.shown = false
end

function FrameMethods:IsShown()
    return self.shown
end

function FrameMethods:SetShown(shown)
    self.shown = shown and true or false
end

function FrameMethods:SetText(text)
    self.text = text
end

function FrameMethods:GetText()
    return self.text
end

function FrameMethods:Click()
    self.scripts.OnClick(self)
end

local function newFrame(world, kind, name)
    local frame = setmetatable({ kind = kind, name = name, scripts = {}, events = {}, shown = true }, {
        __index = function(_, key)
            if FrameMethods[key] then
                return FrameMethods[key]
            end
            if type(key) == "string" and key:match("^%u") then
                return noop
            end
            return nil
        end,
    })
    world.frames[#world.frames + 1] = frame
    if kind ~= "FontString" then
        function frame.CreateFontString()
            return newFrame(world, "FontString")
        end
        frame.TitleText = newFrame(world, "FontString")
    end
    return frame
end

function harness.new(options)
    options = options or {}
    local world = { frames = {}, clock = 100, timers = {}, sent = {}, printed = {}, prefixes = {}, calls = {} }

    local function track(name, ...)
        world.calls[#world.calls + 1] = { name = name, args = { ... } }
    end

    local globals = {
        PartyForgeDiagnosticsDB = options.savedVariables,
        SlashCmdList = {},
        UIParent = {},
        UISpecialFrames = {},
        CreateFrame = function(kind, name)
            return newFrame(world, kind, name)
        end,
        time = function()
            return 1000
        end,
        print = function(message)
            world.printed[#world.printed + 1] = message
        end,
        GetTimePreciseSec = function()
            return world.clock
        end,
        GetNumGroupMembers = function()
            return options.groupSize or 0
        end,
        GetBuildInfo = function()
            return "1.60.1", "71346", "Dec  7 2026", 16001
        end,
        C_Timer = {
            After = function(seconds, callback)
                world.timers[#world.timers + 1] = { at = world.clock + seconds, callback = callback }
            end,
        },
        C_ChatInfo = {
            InChatMessagingLockdown = function()
                return false
            end,
            IsAddonMessagePrefixRegistered = function(prefix)
                return world.prefixes[prefix] == true
            end,
            RegisterAddonMessagePrefix = function(prefix)
                world.prefixes[prefix] = true
                return 0
            end,
            SendAddonMessage = function(prefix, message, distribution, target)
                world.sent[#world.sent + 1] = {
                    prefix = prefix,
                    message = message,
                    distribution = distribution,
                    target = target,
                }
                return options.sendResult or 0
            end,
        },
        C_LFGList = {
            GetSearchResults = function()
                return 0, {}
            end,
        },
        C_PartyInfo = {
            InviteUnit = function(name)
                track("InviteUnit", name)
            end,
            LeaveParty = function()
                track("LeaveParty")
            end,
        },
        DoReadyCheck = function()
            track("DoReadyCheck")
        end,
        ConfirmReadyCheck = function(ready)
            track("ConfirmReadyCheck", ready)
        end,
        UnitSetRole = function(unit, role)
            track("UnitSetRole", unit, role)
        end,
        AcceptGroup = function()
            track("AcceptGroup")
        end,
        DeclineGroup = function()
            error("blocked")
        end,
    }
    for key, value in pairs(options.globals or {}) do
        globals[key] = value
    end

    local _, partyForgeEnv = loader.load("PartyForge", loader.partyForgeGlobals())
    globals.PartyForge = partyForgeEnv.PartyForge
    globals._G = globals

    local ns, env = loader.load("PartyForge_Diagnostics", globals)
    world.ns, world.env, world.globals = ns, env, globals
    world.eventFrame = world.frames[1]

    function world.fire(event, ...)
        local eventFrame = world.eventFrame
        assert(eventFrame.events[event], "event not registered: " .. event)
        eventFrame.scripts.OnEvent(eventFrame, event, ...)
    end

    function world.slash(input)
        globals.SlashCmdList.PARTYFORGEDIAG(input)
    end

    function world.advance(seconds)
        world.clock = world.clock + seconds
        local due = {}
        for index = #world.timers, 1, -1 do
            if world.timers[index].at <= world.clock then
                table.insert(due, 1, table.remove(world.timers, index))
            end
        end
        for _, timer in ipairs(due) do
            timer.callback()
        end
    end

    function world.db()
        return env.PartyForgeDiagnosticsDB
    end

    function world.entries(test)
        local found = {}
        for _, entry in ipairs(world.db().entries) do
            if entry.test == test then
                found[#found + 1] = entry
            end
        end
        return found
    end

    function world.lastPrinted()
        return world.printed[#world.printed]
    end

    function world.frameNamed(name)
        for _, frame in ipairs(world.frames) do
            if frame.name == name then
                return frame
            end
        end
        error("no frame named " .. name)
    end

    function world.button(label)
        for _, frame in ipairs(world.frames) do
            if frame.kind == "Button" and frame.text == label then
                return frame
            end
        end
        error("no button labelled " .. label)
    end

    world.fire("ADDON_LOADED", "PartyForge_Diagnostics")
    return world
end

return harness
