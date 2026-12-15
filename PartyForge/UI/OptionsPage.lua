local _, ns = ...

-- PartyForge's page under Options > AddOns: settings live on the Settings tab of PartyForge's window,
-- and this page leads there for players who look for them in the game's Options.
local OptionsPage = {
    NAME = "PartyForge",
    ROW = "PartyForge settings",
    BUTTON = "Open",
    TOOLTIP = "PartyForge's settings are on the Settings tab of its window (/pf settings).",
}
ns.OptionsPage = OptionsPage

local Methods = {}
Methods.__index = Methods

-- deps: open() shows the Settings tab
function OptionsPage.new(deps)
    return setmetatable({ deps = deps }, Methods)
end

-- Adds the page; once, after login.
function Methods:register()
    if self.category then
        return
    end
    local category, layout = Settings.RegisterVerticalLayoutCategory(OptionsPage.NAME)
    layout:AddInitializer(CreateSettingsButtonInitializer(OptionsPage.ROW, OptionsPage.BUTTON, function()
        self.deps.open()
    end, OptionsPage.TOOLTIP, true))
    Settings.RegisterAddOnCategory(category)
    self.category = category
end
