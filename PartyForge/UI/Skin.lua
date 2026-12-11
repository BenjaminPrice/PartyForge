local _, ns = ...

-- Hands PartyForge's own frames to the user's UI suite to restyle: EllesmereUI through its skinning
-- API, otherwise ElvUI through its Skins module. Layout never depends on it. Any error from a suite
-- stops using that suite for the session and leaves frames in the default look.
local Skin = {
    ADDON = "PartyForge",
    ELLESMERE = {
        window = "Shell",
        inset = "Inset",
        button = "Button",
        closeButton = "CloseButton",
        editBox = "EditBox",
        checkbox = "Checkbox",
        dropdown = "Dropdown",
        scrollBar = "ScrollBar",
        sliderScrollBar = "ScrollBar",
    },
    ELVUI = {
        window = "HandlePortraitFrame",
        inset = "HandleInsetFrame",
        button = "HandleButton",
        closeButton = "HandleCloseButton",
        editBox = "HandleEditBox",
        checkbox = "HandleCheckBox",
        dropdown = "HandleDropDownBox",
        scrollBar = "HandleTrimScrollBar",
        sliderScrollBar = "HandleScrollBar",
    },
}
ns.Skin = Skin

local Methods = {}
Methods.__index = Methods

-- deps: global(name) -> value of a global variable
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

-- name, call(kind, frame) for the suite in use, or nil for the default look.
function Methods:adapter()
    local eui = self.ellesmere
    if eui and not self.failed.EllesmereUI and (type(eui.IsEnabled) ~= "function" or eui.IsEnabled()) then
        return "EllesmereUI",
            function(kind, frame)
                local primitive = eui[Skin.ELLESMERE[kind]]
                if type(primitive) == "function" then
                    primitive(frame)
                end
            end
    end
    local skins = not self.failed.ElvUI and elvuiSkins(self.deps.global)
    if skins then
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
    return nil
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

-- { suite = "EllesmereUI"|"ElvUI"|"default", lastError }
function Methods:status()
    local name = self:adapter()
    return { suite = name or "default", lastError = self.lastError }
end
