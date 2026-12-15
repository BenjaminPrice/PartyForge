std = "lua51"
max_line_length = 120
exclude_files = { "dist/", ".git/", "tests/fixtures/" }

files["PartyForge/"] = {
    read_globals = { "C_AddOns", "C_ChatInfo", "C_Timer", "CreateFrame", "GetTime", "time", "ERR_CHAT_PLAYER_NOT_FOUND_S" },
}

files["PartyForge/Core/Boot.lua"] = {
    globals = { "PartyForgeDB" },
}

files["PartyForge/UI/BrowserWindow.lua"] = {
    read_globals = {
        "UIParent",
        "UISpecialFrames",
        "GameTooltip",
        "CreateAtlasMarkup",
        "RAID_CLASS_COLORS",
        "CreateScrollBoxListLinearView",
        "ScrollUtil",
        "ButtonFrameTemplate_HidePortrait",
        "PanelTemplates_SetNumTabs",
        "PanelTemplates_SetTab",
        "PanelTemplates_TabResize",
        "CreateDataProvider",
        "ScrollBoxConstants",
    },
}

files["PartyForge/UI/WhisperDialog.lua"] = {
    read_globals = { "UIParent", "UISpecialFrames", "ButtonFrameTemplate_HidePortrait" },
}

files["PartyForge/UI/OptionsPage.lua"] = {
    read_globals = {
        "Settings",
        "CreateSettingsListSectionHeaderInitializer",
        "CreateSettingsButtonInitializer",
        "MinimalSliderWithSteppersMixin",
    },
}

files["PartyForge/UI/Browser.lua"] = {
    read_globals = { "StaticPopup_ShowCustomGenericConfirmation" },
    globals = {
        "SLASH_PARTYFORGE1",
        "SLASH_PARTYFORGE2",
        "SlashCmdList",
        "BINDING_HEADER_PARTYFORGE",
        "BINDING_NAME_PARTYFORGE_TOGGLE",
    },
}

files["PartyForge/Core/PublicApi.lua"] = {
    globals = { "PartyForge" },
}

files["PartyForge_Diagnostics/"] = {
    read_globals = {
        "PartyForge",
        "CreateFrame",
        "time",
        "GetTimePreciseSec",
        "C_ChatInfo",
        "C_Timer",
        "UIParent",
        "UISpecialFrames",
    },
    globals = { "PartyForgeDiagnosticsDB", "SLASH_PARTYFORGEDIAG1", "SlashCmdList" },
}

files["tests/"] = {
    std = "+busted",
}
