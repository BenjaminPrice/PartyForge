std = "lua51"
max_line_length = 120
exclude_files = { "dist/", ".git/" }

files["PartyForge/"] = {
    read_globals = { "C_AddOns" },
}

files["tests/"] = {
    std = "+busted",
}
