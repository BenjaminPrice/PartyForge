local _, ns = ...

-- PartyForge's page under Options > AddOns, built with the game's own Settings controls. Every control
-- reads and writes Preferences; the Options window's Defaults button goes through the same setters.
local OptionsPage = {
    NAME = "PartyForge",
    SCALE_PERCENT_MIN = 70,
    SCALE_PERCENT_MAX = 130,
    SCALE_PERCENT_STEP = 5,
    SOURCE_LABELS = {
        native = "Group Finder results",
        opengroup = "OpenGroup network",
        chat = "Group posts in public chat",
        relay = "Groups from other shards",
    },
    SOURCE_TOOLTIPS = {
        native = "Off: the Search button is disabled and the game's Group Finder results are not listed.",
        opengroup = "Off: PartyForge stops taking part in the OpenGroup network. It sends nothing, "
            .. "passes nothing on and lists no OpenGroup groups.",
        chat = "Lists group posts from LookingForGroup and Trade chat.",
        relay = "Lists groups that OpenGroup users report from other shards. Needs the OpenGroup network.",
    },
}
ns.OptionsPage = OptionsPage

local Preferences = ns.Preferences

local Methods = {}
Methods.__index = Methods

-- deps:
--   preferences() -> Preferences; looks() -> look ids that can be chosen now
--   resetWindow(); knownPeerCount() -> number; forgetPeers()
--   confirm({ text, acceptText, cancelText, onAccept }); reload(); editWhispers()
function OptionsPage.new(deps)
    return setmetatable({ deps = deps }, Methods)
end

local function variable(name)
    return "PARTYFORGE_" .. name:upper()
end

function Methods:lookOptions()
    local container = Settings.CreateControlTextContainer()
    local listed = {}
    local current = self.deps.preferences():look()
    for _, look in ipairs(self.deps.looks()) do
        container:Add(look, Preferences.LOOK_NAMES[look])
        listed[look] = true
    end
    if not listed[current] then
        container:Add(current, Preferences.LOOK_NAMES[current])
    end
    return container:GetData()
end

function Methods:offerReload()
    local preferences = self.deps.preferences()
    if preferences:look() == preferences:sessionLook() then
        return
    end
    self.deps.confirm({
        text = "Reload the interface to use the new PartyForge look?",
        acceptText = "Reload now",
        cancelText = "Later",
        onAccept = self.deps.reload,
    })
end

function Methods:addAppearance(category, layout)
    local preferences = self.deps.preferences
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Appearance"))
    local look = Settings.RegisterProxySetting(
        category,
        variable("look"),
        Settings.VarType.String,
        "Look",
        Preferences.DEFAULT_LOOK,
        function()
            return preferences():look()
        end,
        function(value)
            if preferences():setLook(value) then
                self:offerReload()
            end
        end
    )
    Settings.CreateDropdown(category, look, function()
        return self:lookOptions()
    end, "Automatic uses EllesmereUI, then ElvUI, then the game's look. A new look applies after a reload.")

    local scale = Settings.RegisterProxySetting(
        category,
        variable("scale"),
        Settings.VarType.Number,
        "Window scale",
        Preferences.DEFAULT_SCALE * 100,
        function()
            return math.floor(preferences():scale() * 100 + 0.5)
        end,
        function(value)
            preferences():setScale(value / 100)
        end
    )
    local options = Settings.CreateSliderOptions(
        OptionsPage.SCALE_PERCENT_MIN,
        OptionsPage.SCALE_PERCENT_MAX,
        OptionsPage.SCALE_PERCENT_STEP
    )
    options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value)
        return string.format("%d%%", value)
    end)
    Settings.CreateSlider(category, scale, options, "The size of PartyForge's window, on top of the game's UI scale.")

    layout:AddInitializer(CreateSettingsButtonInitializer("Window position and size", "Reset", function()
        self.deps.resetWindow()
    end, "Moves the window back to the middle of the screen at its default size.", true))
end

function Methods:addSources(category, layout)
    local preferences = self.deps.preferences
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Sources"))
    local initializers = {}
    for _, source in ipairs(Preferences.SOURCES) do
        local setting = Settings.RegisterProxySetting(
            category,
            variable("source_" .. source),
            Settings.VarType.Boolean,
            OptionsPage.SOURCE_LABELS[source],
            true,
            function()
                return preferences():source(source)
            end,
            function(value)
                preferences():setSource(source, value)
            end
        )
        initializers[source] = Settings.CreateCheckbox(category, setting, OptionsPage.SOURCE_TOOLTIPS[source])
    end
    initializers.relay:SetParentInitializer(initializers.opengroup, function()
        return preferences():source("opengroup")
    end)
end

function Methods:addWhispers(layout)
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Whispers"))
    layout:AddInitializer(CreateSettingsButtonInitializer("Whisper messages", "Edit…", function()
        self.deps.editWhispers()
    end, "Reword the whispers PartyForge writes for you when you ask to join a group or invite a player.", true))
end

function Methods:addPrivacy(category, layout)
    local preferences = self.deps.preferences
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Privacy"))
    local remember = Settings.RegisterProxySetting(
        category,
        variable("remember_peers"),
        Settings.VarType.Boolean,
        "Remember OpenGroup users between sessions",
        true,
        function()
            return preferences():remembersPeers()
        end,
        function(value)
            preferences():setRememberPeers(value)
        end
    )
    Settings.CreateCheckbox(
        category,
        remember,
        "Keeps the names, shards and levels of OpenGroup users PartyForge has heard, for up to a week, "
            .. "so it can reach them again next time. Off: the saved list is removed and nothing is saved."
    )
    layout:AddInitializer(CreateSettingsButtonInitializer("Known OpenGroup users", "Forget all", function()
        self:confirmForget()
    end, "Forgets every OpenGroup user PartyForge knows. It learns them again as it hears them.", true))
end

function Methods:confirmForget()
    local count = self.deps.knownPeerCount()
    self.deps.confirm({
        text = string.format("Forget all %d known OpenGroup users?", count),
        acceptText = "Forget",
        cancelText = "Cancel",
        onAccept = self.deps.forgetPeers,
    })
end

-- Adds the page; once, after login.
function Methods:register()
    if self.category then
        return
    end
    local category, layout = Settings.RegisterVerticalLayoutCategory(OptionsPage.NAME)
    self:addAppearance(category, layout)
    self:addSources(category, layout)
    self:addWhispers(layout)
    self:addPrivacy(category, layout)
    Settings.RegisterAddOnCategory(category)
    self.category = category
end

function Methods:open()
    if self.category then
        Settings.OpenToCategory(self.category:GetID())
    end
end
