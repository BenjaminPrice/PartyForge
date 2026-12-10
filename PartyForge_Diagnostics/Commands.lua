local addonName, ns = ...

local reader = PartyForge.Access.new(_G)
local frame = CreateFrame("Frame")
local log
local nativeCaptureEnabled = false

local function report(message)
    print("PartyForge Diagnostics: " .. message)
end

local function buildLabel()
    local read = reader:call(nil, "GetBuildInfo")
    if read.status ~= PartyForge.Access.AVAILABLE then
        return read.status
    end
    return tostring(read.values[1]) .. " (" .. tostring(read.values[2]) .. ")"
end

local function record(test, data)
    log:add({ time = time(), build = buildLabel(), test = test, data = data })
end

local function setNativeCapture(enabled)
    nativeCaptureEnabled = enabled
    if enabled then
        frame:RegisterEvent("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        report("native capture on; search in the group browser to record results")
    else
        frame:UnregisterEvent("LFG_LIST_SEARCH_RESULTS_RECEIVED")
        report("native capture off")
    end
end

local function captureNative(test)
    local data = ns.NativeCapture.capture(reader)
    record(test, data)
    report(
        string.format("%s recorded (%d captured, search %s)", test, data.results and #data.results or 0, data.search)
    )
end

local commands = {
    inventory = function()
        record("inventory", PartyForge.Capabilities.inventory(reader))
        report("inventory recorded")
    end,
    native = function(argument)
        if argument == "on" or argument == "off" then
            setNativeCapture(argument == "on")
        elseif argument == "snapshot" then
            captureNative("native-snapshot")
        else
            report("usage: /pfdiag native on|off|snapshot")
        end
    end,
    status = function()
        report(
            string.format(
                "%d/%d entries, native capture %s",
                log:count(),
                log.capacity,
                nativeCaptureEnabled and "on" or "off"
            )
        )
    end,
    clear = function()
        log:clear()
        report("log cleared")
    end,
}

frame:SetScript("OnEvent", function(_, event, loadedName)
    if event == "ADDON_LOADED" and loadedName == addonName then
        if type(PartyForgeDiagnosticsDB) ~= "table" then
            PartyForgeDiagnosticsDB = {}
        end
        log = ns.Log.attach(PartyForgeDiagnosticsDB)
        frame:UnregisterEvent("ADDON_LOADED")
    elseif event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
        captureNative("native")
    end
end)
frame:RegisterEvent("ADDON_LOADED")

SLASH_PARTYFORGEDIAG1 = "/pfdiag"
SlashCmdList.PARTYFORGEDIAG = function(input)
    local command, argument = (input or ""):lower():match("^%s*(%S*)%s*(%S*)")
    local handler = commands[command]
    if handler then
        handler(argument)
    else
        report("commands: inventory, native on|off|snapshot, status, clear")
    end
end
