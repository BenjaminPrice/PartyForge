local _, ns = ...

-- Connects the browser window to the game: /pf and /partyforge, the key binding, saved window state,
-- and the player-initiated actions (Group Finder search, whisper, invite).
local Browser = {}
ns.Browser = Browser

local Player = ns.Player
local reader = ns.Access.new(_G)

local skin = ns.Skin.new({
    global = function(name)
        return _G[name]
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
    }
end

local function className(classFile)
    local names = _G.LOCALIZED_CLASS_NAMES_MALE
    local name = type(names) == "table" and names[classFile]
    return type(name) == "string" and name or nil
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
    canSearch = canSearch,
    search = function(categoryID)
        reader:call("C_LFGList", "Search", categoryID, 0, 0)
    end,
    whisper = function(name, text)
        reader:call("ChatFrameUtil", "SendTellWithMessage", name, text)
    end,
    invite = function(name)
        reader:call("C_PartyInfo", "InviteUnit", name)
    end,
})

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
    Browser.toggle()
end

SLASH_PARTYFORGE1 = "/pf"
SLASH_PARTYFORGE2 = "/partyforge"
SlashCmdList.PARTYFORGE = command

BINDING_HEADER_PARTYFORGE = "PartyForge"
BINDING_NAME_PARTYFORGE_TOGGLE = "Toggle PartyForge"
