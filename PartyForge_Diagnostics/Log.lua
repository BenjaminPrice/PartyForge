local _, ns = ...

local Log = { CAPACITY = 200 }
ns.Log = Log

local Methods = {}
Methods.__index = Methods

function Log.attach(db, capacity)
    if type(db.entries) ~= "table" then
        db.entries = {}
    end
    return setmetatable({ entries = db.entries, capacity = capacity or Log.CAPACITY }, Methods)
end

function Methods:add(entry)
    local entries = self.entries
    entries[#entries + 1] = entry
    while #entries > self.capacity do
        table.remove(entries, 1)
    end
end

function Methods:count()
    return #self.entries
end

function Methods:clear()
    for index = #self.entries, 1, -1 do
        self.entries[index] = nil
    end
end
