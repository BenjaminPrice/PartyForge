std = "lua51"
max_line_length = 120
exclude_files = { "dist/", ".git/", "tests/fixtures/" }

files["PartyForge/"] = {
    read_globals = { "C_AddOns" },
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
