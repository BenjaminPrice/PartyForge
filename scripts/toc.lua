local toc = {}

function toc.parse(text)
    local metadata, files = {}, {}
    for line in (text .. "\n"):gmatch("([^\r\n]*)\r?\n") do
        local key, value = line:match("^##%s*([^:]+):%s*(.-)%s*$")
        if key then
            metadata[key] = value
        elseif not line:match("^%s*$") and not line:match("^#") then
            files[#files + 1] = (line:gsub("^%s+", ""):gsub("%s+$", ""):gsub("\\", "/"))
        end
    end
    return { metadata = metadata, files = files }
end

function toc.read(path)
    local handle = assert(io.open(path, "rb"))
    local text = handle:read("*a")
    handle:close()
    return toc.parse(text)
end

function toc.packageFiles(addonName)
    local manifest = toc.read(addonName .. "/" .. addonName .. ".toc")
    local files = { addonName .. "/" .. addonName .. ".toc" }
    for _, file in ipairs(manifest.files) do
        files[#files + 1] = addonName .. "/" .. file
    end
    local bindings = io.open(addonName .. "/Bindings.xml", "r")
    if bindings then
        bindings:close()
        files[#files + 1] = addonName .. "/Bindings.xml"
    end
    return files
end

return toc
