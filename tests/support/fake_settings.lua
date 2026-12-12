-- The game's Settings API (Options > AddOns pages), its generic confirmation popup and UI reload, as
-- far as PartyForge uses them. Records what is registered so tests can read the page and change
-- values the way the Options window does. Wrong types and unknown calls fail.
local FakeSettings = {}

local VAR_TYPES = { Boolean = "boolean", String = "string", Number = "number" }

local function newCategory(record, name)
    local category = { name = name, id = #record.categories + 1, controls = {}, settings = {} }
    function category.GetID()
        return category.id
    end
    record.categories[#record.categories + 1] = category
    return category
end

local function addControl(category, control)
    function control.SetParentInitializer(_, parent, predicate)
        assert(type(parent) == "table" and type(predicate) == "function", "parent initializer and predicate")
        control.parent, control.predicate = parent, predicate
    end
    category.controls[#category.controls + 1] = control
    return control
end

local function newSetting(variable, varType, name, default, get, set)
    local setting = { variable = variable, varType = varType, name = name, default = default }
    function setting.GetValue()
        return get()
    end
    function setting.SetValue(_, value)
        assert(type(value) == varType, "setting " .. variable .. " expects a " .. varType)
        set(value)
    end
    function setting.GetVariableType()
        return varType
    end
    return setting
end

function FakeSettings.install(globals)
    local record = { categories = {}, opened = {}, popups = {}, reloads = 0 }
    local Settings = { VarType = VAR_TYPES }

    function Settings.RegisterVerticalLayoutCategory(name)
        local category = newCategory(record, name)
        local layout = {
            AddInitializer = function(_, initializer)
                addControl(category, initializer)
            end,
        }
        return category, layout
    end

    function Settings.RegisterAddOnCategory(category)
        category.registered = true
    end

    function Settings.RegisterProxySetting(category, variable, varType, name, default, get, set)
        assert(type(variable) == "string" and not category.settings[variable], "unique variable name")
        assert(type(default) == varType, "default matches the variable type")
        assert(type(get) == "function" and type(set) == "function", "proxy accessors")
        local setting = newSetting(variable, varType, name, default, get, set)
        category.settings[variable] = setting
        return setting
    end

    function Settings.CreateCheckbox(category, setting, tooltip)
        assert(setting:GetVariableType() == "boolean")
        return addControl(category, { kind = "checkbox", name = setting.name, setting = setting, tooltip = tooltip })
    end

    function Settings.CreateDropdown(category, setting, options, tooltip)
        assert(type(options) == "function")
        return addControl(category, {
            kind = "dropdown",
            name = setting.name,
            setting = setting,
            options = options,
            tooltip = tooltip,
        })
    end

    function Settings.CreateSlider(category, setting, options, tooltip)
        assert(setting:GetVariableType() == "number" and options ~= nil)
        return addControl(category, {
            kind = "slider",
            name = setting.name,
            setting = setting,
            options = options,
            tooltip = tooltip,
        })
    end

    function Settings.CreateSliderOptions(minValue, maxValue, step)
        return {
            minValue = minValue,
            maxValue = maxValue,
            step = step,
            SetLabelFormatter = function(self, _, formatter)
                self.formatter = formatter
            end,
        }
    end

    function Settings.CreateControlTextContainer()
        local data = {}
        return {
            Add = function(_, value, label)
                data[#data + 1] = { value = value, label = label }
            end,
            GetData = function()
                return data
            end,
        }
    end

    function Settings.OpenToCategory(id)
        record.opened[#record.opened + 1] = id
    end

    globals.Settings = Settings
    globals.CreateSettingsListSectionHeaderInitializer = function(name)
        return { kind = "header", name = name }
    end
    globals.CreateSettingsButtonInitializer = function(name, buttonText, click, tooltip)
        assert(type(click) == "function")
        return { kind = "button", name = name, buttonText = buttonText, click = click, tooltip = tooltip }
    end
    globals.MinimalSliderWithSteppersMixin = { Label = { Right = 2 } }
    globals.StaticPopup_ShowCustomGenericConfirmation = function(data)
        assert(type(data.text) == "string" and type(data.callback) == "function")
        record.popups[#record.popups + 1] = data
    end
    globals.C_UI = {
        Reload = function()
            record.reloads = record.reloads + 1
        end,
    }
    return record
end

-- The registered page with this name.
function FakeSettings.page(record, name)
    for _, category in ipairs(record.categories) do
        if category.name == name then
            return category
        end
    end
    return nil
end

-- The control (or section header) labelled name.
function FakeSettings.control(page, name)
    for _, control in ipairs(page.controls) do
        if control.name == name then
            return control
        end
    end
    error("no control named " .. name)
end

-- "kind:name" for every row, in order.
function FakeSettings.rows(page)
    local rows = {}
    for index, control in ipairs(page.controls) do
        rows[index] = control.kind .. ":" .. control.name
    end
    return rows
end

-- Whether a control can be changed: its parent's predicate, when it has one.
function FakeSettings.isEnabled(control)
    return control.predicate == nil or control.predicate() == true
end

return FakeSettings
