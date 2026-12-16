local _, ns = ...

-- The player's PartyForge settings, kept in PartyForgeDB.settings. Anything missing or invalid reads
-- as its default. The look in use is fixed for the session; a new choice takes effect after a reload.
local Preferences = {
    LOOKS = { "auto", "forever", "partyforge", "ellesmere", "elvui" },
    LOOK_NAMES = {
        auto = "Automatic",
        forever = "Forever",
        partyforge = "PartyForge",
        ellesmere = "EllesmereUI",
        elvui = "ElvUI",
    },
    SOURCES = { "native", "opengroup", "chat", "relay" },
    SCALE_MIN = 0.7,
    SCALE_MAX = 1.3,
    SCALE_STEP_PERCENT = 5,
    DEFAULT_LOOK = "auto",
    DEFAULT_SCALE = 1,
}
ns.Preferences = Preferences

local Methods = {}
Methods.__index = Methods

local function isLook(value)
    for _, look in ipairs(Preferences.LOOKS) do
        if look == value then
            return true
        end
    end
    return false
end

local function roundedScale(value)
    if type(value) ~= "number" or value ~= value then
        return nil
    end
    local clamped = math.max(Preferences.SCALE_MIN, math.min(Preferences.SCALE_MAX, value))
    local step = Preferences.SCALE_STEP_PERCENT
    return math.floor(clamped * 100 / step + 0.5) * step / 100
end

-- saved: the table kept between sessions; it is corrected in place.
function Preferences.new(saved)
    if not isLook(saved.look) then
        saved.look = Preferences.DEFAULT_LOOK
    end
    saved.scale = roundedScale(saved.scale) or Preferences.DEFAULT_SCALE
    if type(saved.sources) ~= "table" then
        saved.sources = {}
    end
    for _, source in ipairs(Preferences.SOURCES) do
        saved.sources[source] = saved.sources[source] ~= false
    end
    saved.rememberPeers = saved.rememberPeers ~= false
    if type(saved.whispers) ~= "table" then
        saved.whispers = {}
    end
    for kind, text in pairs(saved.whispers) do
        if not ns.WhisperTemplate.isKind(kind) or type(text) ~= "string" or text == "" then
            saved.whispers[kind] = nil
        end
    end
    if type(saved.roleNames) ~= "table" then
        saved.roleNames = {}
    end
    for role, text in pairs(saved.roleNames) do
        local name = ns.RoleNames.clean(text)
        saved.roleNames[role] = (ns.RoleNames.isRole(role) and name ~= "") and name or nil
    end
    return setmetatable({ saved = saved, session = saved.look, listeners = {} }, Methods)
end

-- fn(key) after any change; key is "look", "scale", "sources", "rememberPeers", "whispers" or "roleNames".
function Methods:subscribe(fn)
    self.listeners[#self.listeners + 1] = fn
end

function Methods:changed(key)
    for _, fn in ipairs(self.listeners) do
        fn(key)
    end
end

function Methods:look()
    return self.saved.look
end

-- The look chosen when the session started.
function Methods:sessionLook()
    return self.session
end

function Methods:setLook(look)
    if not isLook(look) or look == self.saved.look then
        return false
    end
    self.saved.look = look
    self:changed("look")
    return true
end

function Methods:scale()
    return self.saved.scale
end

function Methods:setScale(value)
    local scale = roundedScale(value)
    if not scale or scale == self.saved.scale then
        return false
    end
    self.saved.scale = scale
    self:changed("scale")
    return true
end

-- The player's choice for a source, as ticked in settings.
function Methods:source(name)
    return self.saved.sources[name] == true
end

-- Whether a source is collecting: other shards' groups arrive through the OpenGroup network.
function Methods:isOn(name)
    if name == "relay" and not self:source("opengroup") then
        return false
    end
    return self:source(name)
end

function Methods:setSource(name, on)
    if self.saved.sources[name] == nil or self.saved.sources[name] == (on == true) then
        return false
    end
    self.saved.sources[name] = on == true
    self:changed("sources")
    return true
end

function Methods:remembersPeers()
    return self.saved.rememberPeers
end

function Methods:setRememberPeers(on)
    if self.saved.rememberPeers == (on == true) then
        return false
    end
    self.saved.rememberPeers = on == true
    self:changed("rememberPeers")
    return true
end

-- The player's wording for a whisper (WhisperTemplate.KINDS), or the default.
function Methods:whisperTemplate(kind)
    return self.saved.whispers[kind] or ns.WhisperTemplate.DEFAULTS[kind]
end

-- An empty text or the default's own wording keeps the default.
function Methods:setWhisperTemplate(kind, text)
    if not ns.WhisperTemplate.isKind(kind) or type(text) ~= "string" then
        return false
    end
    local custom = (text ~= "" and text ~= ns.WhisperTemplate.DEFAULTS[kind]) and text or nil
    if custom == self.saved.whispers[kind] then
        return false
    end
    self.saved.whispers[kind] = custom
    self:changed("whispers")
    return true
end

-- The player's word for a role (RoleNames.ROLES), or the default.
function Methods:roleName(role)
    return self.saved.roleNames[role] or ns.RoleNames.default(role)
end

-- An empty name or the default keeps the default.
function Methods:setRoleName(role, text)
    if not ns.RoleNames.isRole(role) then
        return false
    end
    local name = ns.RoleNames.clean(text)
    local custom = (name ~= "" and name ~= ns.RoleNames.default(role)) and name or nil
    if custom == self.saved.roleNames[role] then
        return false
    end
    self.saved.roleNames[role] = custom
    self:changed("roleNames")
    return true
end

-- Puts every setting back to its default; true when the look changed.
function Methods:restoreDefaults()
    local lookChanged = self:setLook(Preferences.DEFAULT_LOOK)
    self:setScale(Preferences.DEFAULT_SCALE)
    for _, source in ipairs(Preferences.SOURCES) do
        self:setSource(source, true)
    end
    self:setRememberPeers(true)
    for _, kind in ipairs(ns.WhisperTemplate.KINDS) do
        self:setWhisperTemplate(kind, "")
    end
    for _, role in ipairs(ns.RoleNames.ROLES) do
        self:setRoleName(role, "")
    end
    return lookChanged
end
