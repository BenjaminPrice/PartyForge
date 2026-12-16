local _, ns = ...

-- Opens a whisper to `name` in the chat box, holding `text` for the player to edit and send.
-- Whisper-window addons such as WIM take the whisper into their own window and drop the text, so
-- when an empty input box holds the focus shortly after, the text goes there.
local Whisper = { HANDOFF_DELAY = 0.2 }
ns.Whisper = Whisper

local function emptyFocus(reader)
    local focus = reader:call(nil, "GetCurrentKeyBoardFocus").value
    if type(focus) ~= "table" or type(focus.GetText) ~= "function" or type(focus.SetText) ~= "function" then
        return nil
    end
    local current = focus:GetText()
    if current ~= nil and current ~= "" then
        return nil
    end
    return focus
end

function Whisper.open(reader, name, text)
    local opened = reader:call("ChatFrameUtil", "SendTellWithMessage", name, text).status
    if (opened ~= ns.Access.AVAILABLE and opened ~= ns.Access.NIL) or text == nil or text == "" then
        return
    end
    reader:call("C_Timer", "After", Whisper.HANDOFF_DELAY, function()
        local focus = emptyFocus(reader)
        if focus then
            focus:SetText(text)
        end
    end)
end
