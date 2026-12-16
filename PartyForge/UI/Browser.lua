local _, ns = ...

-- Connects the browser window and the Options page to the game: /pf and /partyforge, the key binding,
-- saved window state, settings, and the player-initiated actions (Group Finder search, whisper, invite).
local Browser = {}
ns.Browser = Browser

local Player = ns.Player
local reader = ns.Access.new(_G)

local function preferences()
    return ns.Boot.preferences()
end

local skin = ns.Skin.new({
    global = function(name)
        return _G[name]
    end,
    look = function()
        local current = preferences()
        return current and current:sessionLook() or ns.Preferences.DEFAULT_LOOK
    end,
})
skin:registerEllesmere()

local function inCombat()
    return reader:call(nil, "InCombatLockdown").value == true
end

local function inInstance()
    return reader:call(nil, "IsInInstance").value == true
end

local function canSearch()
    local current = preferences()
    if current and not current:isOn("native") then
        return false, "Group Finder results are turned off in PartyForge settings."
    end
    if inCombat() then
        return false, "You can search again after combat."
    end
    if inInstance() then
        return false, "Searching is off inside instances."
    end
    return true
end

local function player()
    local class = reader:call(nil, "UnitClass", "player")
    return {
        name = Player.unitName(reader, "player"),
        level = Player.level(reader),
        className = class.status == ns.Access.AVAILABLE and class.values[1] or nil,
        spec = ns.Talents.spec(reader),
        roles = ns.Boot.myRoles(),
    }
end

local function className(classFile)
    local names = _G.LOCALIZED_CLASS_NAMES_MALE
    local name = type(names) == "table" and names[classFile]
    return type(name) == "string" and name or nil
end

local ORIGIN_SOURCES = { native = "native", opengroup = "opengroup", chat = "chat", shard = "relay" }

local function reload()
    local reloadUI = reader:lookup("C_UI", "Reload") or reader:lookup(nil, "ReloadUI")
    if reloadUI then
        reloadUI()
    end
end

local function confirm(request)
    StaticPopup_ShowCustomGenericConfirmation({
        text = request.text,
        acceptText = request.acceptText,
        cancelText = request.cancelText,
        callback = request.onAccept,
    })
end

local window = ns.BrowserWindow.new({
    store = function()
        return ns.Boot.discovery()
    end,
    sources = function()
        return ns.Boot.discoverySources()
    end,
    peerCount = function()
        local status = ns.Boot.status()
        return status and status.peerCount or 0
    end,
    catalog = function()
        return ns.Boot.catalog()
    end,
    player = player,
    isMe = function(name)
        local me = Player.unitName(reader, "player")
        return me ~= nil and Player.short(name) == Player.short(me)
    end,
    className = className,
    now = function()
        return time()
    end,
    saved = function()
        return ns.Boot.saved("browser")
    end,
    skin = skin,
    scale = function()
        local current = preferences()
        return current and current:scale() or ns.Preferences.DEFAULT_SCALE
    end,
    sourceOn = function(origin)
        local current = preferences()
        return current == nil or current:isOn(ORIGIN_SOURCES[origin])
    end,
    preferences = preferences,
    looks = function()
        return skin:availableLooks()
    end,
    knownPeerCount = function()
        return ns.Boot.knownPeerCount() or 0
    end,
    forgetPeers = function()
        ns.Boot.forgetPeers()
    end,
    confirm = confirm,
    reload = reload,
    canSearch = canSearch,
    search = function(categoryID)
        reader:call("C_LFGList", "Search", categoryID, 0, 0)
    end,
    whisperTemplate = function(kind)
        local current = preferences()
        return current and current:whisperTemplate(kind) or ns.WhisperTemplate.DEFAULTS[kind]
    end,
    whisper = function(name, text)
        ns.Whisper.open(reader, name, text)
    end,
    invite = function(name)
        reader:call("C_PartyInfo", "InviteUnit", name)
    end,
    ownListing = function()
        return ns.Boot.ownListing()
    end,
    joinAsks = function()
        return ns.Boot.joinAsks()
    end,
    queue = function()
        return {
            join = ns.Boot.joinQueue,
            leave = ns.Boot.leaveQueue,
            status = ns.Boot.queueStatus,
            matcher = ns.Boot.queueMatcher,
        }
    end,
})

local function readyAlert()
    local sounds = _G.SOUNDKIT
    if type(sounds) == "table" and sounds.READY_CHECK then
        reader:call(nil, "PlaySound", sounds.READY_CHECK, "Master")
    end
    reader:call(nil, "FlashClientIcon")
end

local readyDialog = ns.ReadyDialog.new({
    matcher = function()
        return ns.Boot.queueMatcher()
    end,
    catalog = function()
        return ns.Boot.catalog()
    end,
    skin = skin,
    alert = readyAlert,
})

-- Leaves the game's Options window, which would cover PartyForge's.
local function closeGameOptions()
    local panel = _G.SettingsPanel
    if type(panel) == "table" and panel:IsShown() and type(panel.Close) == "function" then
        panel:Close(true)
    end
end

function Browser.openSettings()
    if not ns.Boot.discovery() then
        return
    end
    window:showSettings()
end

local options = ns.OptionsPage.new({
    open = function()
        closeGameOptions()
        Browser.openSettings()
    end,
})

ns.Boot.whenStarted(function()
    options:register()
    ns.Boot.onQueueChange(function()
        readyDialog:refresh()
    end)
    C_Timer.NewTicker(ns.ReadyDialog.TICK, function()
        if readyDialog:isShown() then
            readyDialog:refresh()
        end
    end)
    preferences():subscribe(function(key)
        if key == "scale" then
            window:applyScale()
        end
        window:refresh()
    end)
end)

function Browser.toggle()
    if not ns.Boot.discovery() then
        return
    end
    window:toggle()
end

function Browser.isShown()
    return window:isShown()
end

function Browser.skinStatus()
    return skin:status()
end

local function command(input)
    local word = type(input) == "string" and input:lower():match("^%s*(%S*)") or ""
    if word == "reset" then
        window:resetPlacement()
        return
    end
    if word == "settings" or word == "options" then
        Browser.openSettings()
        return
    end
    Browser.toggle()
end

SLASH_PARTYFORGE1 = "/pf"
SLASH_PARTYFORGE2 = "/partyforge"
SlashCmdList.PARTYFORGE = command

BINDING_HEADER_PARTYFORGE = "PartyForge"
BINDING_NAME_PARTYFORGE_TOGGLE = "Toggle PartyForge"
