local _, ns = ...

-- PartyForge's own look ("Ember"): flat charcoal panels with one-pixel edges and an ember accent.
-- It hides the template art of PartyForge's own frames and draws plain colours in its place; game
-- fonts, icons and class colours are left alone.
local ForgeLook = {
    PALETTE = {
        card = { 0.110, 0.098, 0.082, 0.96 },
        cardBorder = { 0.227, 0.192, 0.157, 1 },
        cardHover = { 0.784, 0.392, 0.165, 1 },
        header = { 0.165, 0.114, 0.078, 0.98 },
        headerBorder = { 0.227, 0.184, 0.145, 1 },
        headerAccent = { 0.784, 0.392, 0.165, 1 },
        headerText = "|cffffcf99",
    },
    WINDOW = { 0.078, 0.071, 0.063, 0.95 },
    TITLE = { 0.122, 0.102, 0.086, 1 },
    EDGE = { 0.227, 0.184, 0.145, 1 },
    INSET = { 0.063, 0.055, 0.047, 0.6 },
    CONTROL = { 0.063, 0.055, 0.047, 1 },
    CONTROL_EDGE = { 0.290, 0.243, 0.200, 1 },
    ACCENT = { 0.784, 0.392, 0.165, 1 },
    TITLE_HEIGHT = 22,
    TAB_IDLE = { 0.047, 0.043, 0.039, 0.95 },
    TAB_OVERLAP = 4,
    TAB_BOTTOM = 9,
    TAB_TEXT_Y = 6,
}
ns.ForgeLook = ForgeLook

local function hide(frame, keys)
    for _, key in ipairs(keys) do
        local region = frame[key]
        if region then
            region:Hide()
        end
    end
end

local function fill(frame, color, layer, sublevel)
    local texture = frame:CreateTexture(nil, layer or "BACKGROUND", nil, sublevel)
    texture:SetColorTexture(unpack(color))
    return texture
end

-- One-pixel edges around frame, returned so their colour can change on hover.
local function outline(frame, color)
    local edges = {}
    for index, points in ipairs({
        { "TOPLEFT", "TOPRIGHT" },
        { "BOTTOMLEFT", "BOTTOMRIGHT" },
        { "TOPLEFT", "BOTTOMLEFT" },
        { "TOPRIGHT", "BOTTOMRIGHT" },
    }) do
        local edge = fill(frame, color, "BORDER")
        edge:SetPoint(points[1], frame, points[1], 0, 0)
        edge:SetPoint(points[2], frame, points[2], 0, 0)
        if index <= 2 then
            edge:SetHeight(1)
        else
            edge:SetWidth(1)
        end
        edges[index] = edge
    end
    return edges
end

local function recolor(edges, color)
    for _, edge in ipairs(edges) do
        edge:SetColorTexture(unpack(color))
    end
end

local function panel(frame, background, border)
    local base = fill(frame, background)
    base:SetAllPoints(frame)
    return outline(frame, border)
end

local function hoverEdges(frame, edges, normal)
    frame:HookScript("OnEnter", function()
        recolor(edges, ForgeLook.ACCENT)
    end)
    frame:HookScript("OnLeave", function()
        recolor(edges, normal)
    end)
end

local Paint = {}

function Paint.window(frame)
    hide(frame, { "NineSlice", "Bg", "TopTileStreaks" })
    panel(frame, ForgeLook.WINDOW, ForgeLook.EDGE)
    local title = fill(frame, ForgeLook.TITLE, "BACKGROUND", 1)
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    title:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
    title:SetHeight(ForgeLook.TITLE_HEIGHT)
end

function Paint.inset(frame)
    hide(frame, { "NineSlice", "Bg" })
    panel(frame, ForgeLook.INSET, ForgeLook.EDGE)
end

local function flatButton(button, background, border)
    hide(button, { "Left", "Middle", "Right" })
    local highlight = button:GetHighlightTexture()
    if highlight then
        highlight:SetColorTexture(1, 1, 1, 0.06)
    end
    return panel(button, background, border)
end

function Paint.button(button)
    hoverEdges(button, flatButton(button, ForgeLook.CONTROL, ForgeLook.CONTROL_EDGE), ForgeLook.CONTROL_EDGE)
end

function Paint.primaryButton(button)
    flatButton(button, ForgeLook.ACCENT, ForgeLook.ACCENT)
end

function Paint.editBox(box)
    hide(box, { "Left", "Middle", "Right" })
    local edges = panel(box, ForgeLook.CONTROL, ForgeLook.CONTROL_EDGE)
    hoverEdges(box, edges, ForgeLook.CONTROL_EDGE)
end

function Paint.dropdown(dropdown)
    hide(dropdown, { "Background" })
    local edges = panel(dropdown, ForgeLook.CONTROL, ForgeLook.CONTROL_EDGE)
    hoverEdges(dropdown, edges, ForgeLook.CONTROL_EDGE)
end

-- A plate reaching up over the window's bottom edge. The open tab, which the game disables, takes
-- the window's colour without a top edge so it joins the window; the others are darker. The text
-- keeps one place in both states.
function Paint.tab(tab)
    for _, texture in ipairs(tab.TabTextures or {}) do
        texture:SetAlpha(0)
    end
    local plate = CreateFrame("Frame", nil, tab)
    plate:SetPoint("TOPLEFT", tab, "TOPLEFT", 2, ForgeLook.TAB_OVERLAP)
    plate:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", -2, ForgeLook.TAB_BOTTOM)
    plate:SetFrameLevel(math.max(0, tab:GetFrameLevel() - 1))
    local base = fill(plate, ForgeLook.TAB_IDLE)
    base:SetAllPoints(plate)
    local top = outline(plate, ForgeLook.EDGE)[1]
    tab.selectedTextY = ForgeLook.TAB_TEXT_Y
    tab.deselectedTextY = ForgeLook.TAB_TEXT_Y
    local function show(open)
        base:SetColorTexture(unpack(open and ForgeLook.WINDOW or ForgeLook.TAB_IDLE))
        top:SetShown(not open)
    end
    show(not tab:IsEnabled())
    tab.forgePlate = { base = base, top = top }
    tab:HookScript("OnDisable", function()
        show(true)
    end)
    tab:HookScript("OnEnable", function()
        show(false)
    end)
end

-- kind: a Skin kind; kinds without a painter keep the game's look.
function ForgeLook.paint(kind, frame)
    local painter = Paint[kind]
    if painter then
        painter(frame)
    end
end
