-- A C_LFGList that serves the catalog captured from the live client.
local fixture = dofile("tests/fixtures/forever_catalog.lua")

local FakeCatalog = { fixture = fixture }

function FakeCatalog.lfgList()
    local categories = {}
    for _, category in ipairs(fixture.categories) do
        categories[category.id] = category
    end
    return {
        GetAvailableCategories = function()
            local ids = {}
            for _, category in ipairs(fixture.categories) do
                ids[#ids + 1] = category.id
            end
            return ids
        end,
        GetLfgCategoryInfo = function(id)
            return categories[id] and { name = categories[id].name }
        end,
        GetAvailableActivities = function(id)
            return categories[id] and categories[id].activities or {}
        end,
        GetActivityInfoTable = function(id)
            return fixture.activities[id]
        end,
    }
end

return FakeCatalog
