local function load()
    local chunk = assert(loadfile("tests/fixtures/opengroup/Proto.lua"))
    setfenv(chunk, setmetatable({}, { __index = _G }))
    return chunk()
end

return load()
