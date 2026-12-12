local _, ns = ...

-- Styles PartyForge's own frames in the look the player chose for the session: the game's own,
-- PartyForge's, or the user's UI suite (EllesmereUI through its skinning API, ElvUI through its Skins
-- module). Automatic uses EllesmereUI, then ElvUI, then the game's look. Layout never depends on it.
-- Any error from a look stops using it for the session and leaves frames in the game's look.
local Skin = {
    ADDON = "PartyForge",
    ELLESMERE = {
        window = "Shell",
        inset = "Inset",
        button = "Button",
        primaryButton = "Button",
        closeButton = "CloseButton",
        editBox = "EditBox",
        checkbox = "Checkbox",
        dropdown = "Dropdown",
        scrollBar = "ScrollBar",
    },
    ELVUI = {
        window = "HandlePortraitFrame",
        inset = "HandleInsetFrame",
        button = "HandleButton",
        primaryButton = "HandleButton",
        closeButton = "HandleCloseButton",
        editBox = "HandleEditBox",
        checkbox = "HandleCheckBox",
        dropdown = "HandleDropDownBox",
        scrollBar = "HandleTrimScrollBar",
    },
}
ns.Skin = Skin

local Methods = {}
Methods.__index = Methods

-- deps: global(name) -> value of a global variable; look() -> the session's look (Preferences.LOOKS)
function Skin.new(deps)
    return setmetatable({ deps = deps, applied = {}, failed = {} }, Methods)
end

-- Registers with EllesmereUI when it is loaded; it calls back at login if the user allows skinning.
function Methods:registerEllesmere()
    local suite = self.deps.global("EllesmereUI")
    if type(suite) ~= "table" or type(suite.RegisterSkin) ~= "function" then
        return false
    end
    local ok = pcall(suite.RegisterSkin, Skin.ADDON, function(api)
        self.ellesmere = api
        for _, entry in ipairs(self.applied) do
            self:paint(entry.kind, entry.frame)
        end
    end)
    return ok
end

local function elvuiSkins(global)
    local suite = global("ElvUI")
    local engine = type(suite) == "table" and suite[1]
    if type(engine) ~= "table" or not engine.Initialized or type(engine.GetModule) ~= "function" then
        return nil
    end
    local ok, skins = pcall(engine.GetModule, engine, "Skins", true)
    return ok and type(skins) == "table" and skins or nil
end

local function ellesmereAdapter(self)
    local eui = self.ellesmere
    if not eui or self.failed.EllesmereUI or (type(eui.IsEnabled) == "function" and not eui.IsEnabled()) then
        return nil
    end
    return "EllesmereUI",
        function(kind, frame)
            local primitive = eui[Skin.ELLESMERE[kind]]
            if type(primitive) == "function" then
                primitive(frame)
            end
        end
end

local function elvuiAdapter(self)
    local skins = not self.failed.ElvUI and elvuiSkins(self.deps.global)
    if not skins then
        return nil
    end
    return "ElvUI",
        function(kind, frame)
            local handler = skins[Skin.ELVUI[kind]]
            if type(handler) ~= "function" then
                return
            end
            if kind == "dropdown" then
                handler(skins, frame, frame:GetWidth())
            else
                handler(skins, frame)
            end
        end
end

local function forgeAdapter(self)
    if self.failed.PartyForge then
        return nil
    end
    return "PartyForge", ns.ForgeLook.paint
end

-- name, call(kind, frame) for the look in use, or nil for the game's own look.
function Methods:adapter()
    local look = self.deps.look()
    if look == "partyforge" then
        return forgeAdapter(self)
    elseif look == "ellesmere" then
        return ellesmereAdapter(self)
    elseif look == "elvui" then
        return elvuiAdapter(self)
    elseif look == "auto" then
        local name, call = ellesmereAdapter(self)
        if name then
            return name, call
        end
        return elvuiAdapter(self)
    end
    return nil
end

-- The looks the player can choose now: suites only while they are loaded.
function Methods:availableLooks()
    local looks = { "auto", "forever", "partyforge" }
    local eui = self.deps.global("EllesmereUI")
    if type(eui) == "table" and type(eui.RegisterSkin) == "function" then
        looks[#looks + 1] = "ellesmere"
    end
    local elvui = self.deps.global("ElvUI")
    if type(elvui) == "table" and type(elvui[1]) == "table" then
        looks[#looks + 1] = "elvui"
    end
    return looks
end

-- Colours for cards and section headers, or nil to use the window's own.
function Methods:palette()
    local name = self:adapter()
    return name == "PartyForge" and ns.ForgeLook.PALETTE or nil
end

function Methods:paint(kind, frame)
    local name, call = self:adapter()
    if not name then
        return
    end
    local ok, message = pcall(call, kind, frame)
    if not ok then
        self.failed[name] = true
        self.lastError = name .. ": " .. tostring(message)
    end
end

-- kind: one of the keys of Skin.ELVUI.
function Methods:apply(kind, frame)
    if not frame or not Skin.ELVUI[kind] then
        return
    end
    self.applied[#self.applied + 1] = { kind = kind, frame = frame }
    self:paint(kind, frame)
end

-- { look = the session's look, suite = "EllesmereUI"|"ElvUI"|"PartyForge"|"Forever", lastError }
function Methods:status()
    local name = self:adapter()
    return { look = self.deps.look(), suite = name or "Forever", lastError = self.lastError }
end
