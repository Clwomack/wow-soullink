-- Project Income - shared UI building blocks, in the goblin-gold theme: dark leather panels, gold trim,
-- Friz Quadrata headings and Alegreya Sans text. Drawn with plain colour textures rather than atlas
-- names: an atlas this client lacks draws nothing at all, silently (see U.Segmented).
local ADDON, SW = ...
local U = {}
SW.UI = U

local function Hex(h)
    return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 }
end

-- The palette, each { r, g, b }.
U.T = {
    bg = Hex("15110C"),        -- the window
    panel = Hex("1E1912"),     -- cards, rows, the header band, tabs
    deep = Hex("0E0B07"),      -- wells: bar tracks, icon frames
    trim = Hex("8C6A1E"),      -- the window's gold rim, gold button edges
    trimSoft = Hex("5A4418"),  -- card and tab edges
    line = Hex("3A2C12"),      -- dividers
    gold = Hex("E2B23C"),      -- gold buttons, the selected tab
    goldHi = Hex("F5D36A"),    -- amounts of gold, the title
    goldText = Hex("E6B93F"),  -- headings, tab labels
    goldTop = Hex("C99A2E"),   -- the gold edge along a card's top
    shine = Hex("FBE7A3"),     -- the light line along a gold button's top
    text = Hex("F0E7D4"),      -- parchment: the text
    muted = Hex("B9AC91"),     -- secondary text
    ember = Hex("4A1710"),     -- the close button
    ink = Hex("1A1206"),       -- text on gold
    banner = Hex("2A2110"),    -- notes and totals
}
local T = U.T
U.MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"

function U.Color(tex, c, a)
    tex:SetColorTexture(c[1], c[2], c[3], a or 1)
end

-- Headings stay in the client's own Friz Quadrata, which has every alphabet the game does. Text is
-- Alegreya Sans (SIL Open Font License, Media\Fonts\OFL.txt), which has no Korean or Chinese, so
-- those clients keep the game's font for text as well.
local LATIN = not ({ koKR = true, zhCN = true, zhTW = true })[GetLocale()]
local HEAD = STANDARD_TEXT_FONT
local function Face(weight)
    return LATIN and (U.MEDIA .. "Fonts\\AlegreyaSans-" .. weight .. ".ttf") or STANDARD_TEXT_FONT
end

local function Font(name, file, size, color, shadow)
    local f = CreateFont("ProjectIncomeFont" .. name)
    f:SetFont(STANDARD_TEXT_FONT, size, "")   -- a face that is always there, should `file` not load
    f:SetFont(file, size, "")
    f:SetTextColor(color[1], color[2], color[3])
    if shadow ~= false then
        f:SetShadowColor(0, 0, 0, 0.85)
        f:SetShadowOffset(1, -1)
    end
    return f
end

-- Our fonts by the Blizzard names the window code asks for. The sizes keep each line about as wide
-- as it was in Blizzard's fonts, because the window's columns were measured in those.
U.FONT = {
    GameFontNormal = Font("Head", HEAD, 12, T.goldText),
    GameFontNormalLarge = Font("HeadLarge", HEAD, 16, T.goldText),
    GameFontNormalSmall = Font("Label", HEAD, 10, T.goldText),
    GameFontHighlight = Font("Body", Face("Regular"), 14, T.text),
    GameFontHighlightSmall = Font("BodySmall", Face("Regular"), 12, T.text),
    GameFontHighlightLarge = Font("Value", Face("Bold"), 17, T.goldHi),
    GameFontDisableSmall = Font("Muted", Face("Medium"), 12, T.muted),
}
U.FONT.Title = Font("Title", HEAD, 17, T.goldHi)
U.FONT.Button = Font("Button", HEAD, 11, T.ink, false)
U.FONT.ButtonOff = Font("ButtonOff", HEAD, 11, T.muted, false)
U.FONT.Tab = Font("Tab", HEAD, 12, T.goldText)
U.FONT.TabOn = Font("TabOn", HEAD, 12, T.ink, false)
U.FONT.Seg = Font("Seg", HEAD, 10, T.muted)
U.FONT.SegOn = Font("SegOn", HEAD, 10, T.ink, false)

--- Sets a FontString's font by Blizzard's name for it (mapped to ours) or by one of ours.
function U.SetFont(fs, name)
    fs:SetFontObject(U.FONT[name] or name)
end

--- A flat card on `f`: a fill and an even border, from plain textures. `fill` or `edge` may be nil
--- for none. The result's :SetColors(fill, edge) recolours it; .edges are top, bottom, left, right.
function U.Box(f, fill, edge, size, fillAlpha)
    local box = { edges = {} }
    if fill then
        box.fill = f:CreateTexture(nil, "BACKGROUND", nil, -8)
        box.fill:SetAllPoints()
    end
    if edge then
        size = size or 1
        local spots = { { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" },
                        { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }
        for i, s in ipairs(spots) do
            local t = f:CreateTexture(nil, "BORDER", nil, -8)
            t:SetPoint(s[1])
            t:SetPoint(s[2])
            if i <= 2 then t:SetHeight(size) else t:SetWidth(size) end
            box.edges[i] = t
        end
    end
    function box:SetColors(fillC, edgeC)
        if self.fill and fillC then U.Color(self.fill, fillC, fillAlpha) end
        if edgeC then
            for _, t in ipairs(self.edges) do U.Color(t, edgeC) end
        end
    end
    box:SetColors(fill, edge)
    return box
end

-- The template's close button, drawn as an ember-red square with a gold edge.
local function SkinClose(b)
    if not b then return end
    for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
        local t = b[get] and b[get](b)
        if t then t:SetAlpha(0) end
    end
    b:SetSize(22, 22)
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", -8, -8)
    U.Box(b, T.ember, T.goldTop, 1)
    local x = b:CreateFontString(nil, "OVERLAY")
    x:SetFont(HEAD, 12, "")
    x:SetTextColor(0.97, 0.85, 0.81)
    x:SetPoint("CENTER", 1, 0)
    x:SetText("X")
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.15)
end

function U.Window(name, parent, w, h, title)
    local f = CreateFrame("Frame", name, parent or UIParent, "SettingsFrameTemplate")
    f:SetSize(w, h)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    -- The template stays for its title and its close button, which other code reaches for; its
    -- bronze border is not drawn.
    for _, r in ipairs({ f.NineSlice:GetRegions() }) do
        if r:IsObjectType("Texture") then r:SetAlpha(0) end
    end
    if f.Bg then f.Bg:Hide() end
    -- the gold rim, with a black line inside it, as on the edge of a coin
    U.Box(f, T.bg, T.trim, 2)
    local rim = CreateFrame("Frame", nil, f)
    rim:SetPoint("TOPLEFT", 2, -2)
    rim:SetPoint("BOTTOMRIGHT", -2, 2)
    U.Box(rim, nil, { 0, 0, 0 }, 1)
    f.NineSlice.Text:SetFontObject(U.FONT.Title)
    f.NineSlice.Text:SetText(title or "")
    SkinClose(f.ClosePanelButton)
    return f
end

function U.Tabs(parent, items, onSelect)
    local ctl = { buttons = {} }
    local prev
    for _, item in ipairs(items) do
        local b = CreateFrame("Button", nil, parent)
        b:SetHeight(33)
        b.value = item.value
        -- open at the bottom, onto the page under it
        b.box = U.Box(b, T.panel, T.trimSoft, 1)
        b.box.edges[2]:Hide()
        b.Text = b:CreateFontString(nil, "OVERLAY")
        b.Text:SetPoint("CENTER", 0, -1)
        b.Text:SetFontObject(U.FONT.Tab)
        b.Text:SetText(item.label)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 0.85, 0.4, 0.1)
        function b:SetSelected(on)
            self.box:SetColors(on and T.gold or T.panel, on and T.goldTop or T.trimSoft)
            self.Text:SetFontObject(on and U.FONT.TabOn or U.FONT.Tab)
        end
        b:SetWidth(b.Text:GetStringWidth() + 28)
        if prev then b:SetPoint("TOPLEFT", prev, "TOPRIGHT", 3, 0) end
        b:SetScript("OnClick", function() ctl:Select(item.value, true) end)
        ctl.buttons[#ctl.buttons + 1] = b
        prev = b
    end
    function ctl:SetPoint(...) self.buttons[1]:SetPoint(...) end
    function ctl:Select(value, fire)
        self.value = value
        for _, b in ipairs(self.buttons) do b:SetSelected(b.value == value) end
        if fire and onSelect then onSelect(value) end
    end
    return ctl
end

function U.Text(parent, template, justify, wrap)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    U.SetFont(fs, template or "GameFontHighlightSmall")
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(wrap and true or false)
    return fs
end

-- A gold button with dark lettering and a light line along its top; a disabled one is a dark panel.
local function ButtonState(b)
    local on = b:IsEnabled()
    b.box:SetColors(on and T.gold or T.panel, on and T.trim or T.trimSoft)
    b.shine:SetShown(on and true or false)
end

function U.Button(parent, text, w, h)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w or 80, h or 22)
    b.box = U.Box(b, T.gold, T.trim, 1)
    b.shine = b:CreateTexture(nil, "BORDER")
    b.shine:SetPoint("TOPLEFT", 1, -1)
    b.shine:SetPoint("TOPRIGHT", -1, -1)
    b.shine:SetHeight(1)
    U.Color(b.shine, T.shine)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.14)
    b:SetNormalFontObject(U.FONT.Button)
    b:SetHighlightFontObject(U.FONT.Button)
    b:SetDisabledFontObject(U.FONT.ButtonOff)
    b:SetPushedTextOffset(0, -1)
    b:SetText(text)
    b.Text = b:GetFontString()
    b:HookScript("OnEnable", ButtonState)
    b:HookScript("OnDisable", ButtonState)
    return b
end

function U.Checkbox(parent, label)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    local l = cb:CreateFontString(nil, "ARTWORK")
    U.SetFont(l, "GameFontHighlight")
    l:SetPoint("LEFT", cb, "RIGHT", 3, 0)
    l:SetText(label)
    cb.label = l
    return cb
end

--- A small (i) that answers on hover. The settings page used to print two or three grey lines
--- under every switch - nine switches of that is a page you scroll past instead of reading.
--- Drawn with text rather than a texture on purpose: there is no (i) in this client's atlas table,
--- and the art files are not in our extract, so a texture name here could only be a guess.
function U.Info(parent, title, tip)
    local b = CreateFrame("Button", nil, parent)
    local fs = b:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    fs:SetPoint("CENTER")
    fs:SetText("|cff8a8a8a(|r|cffffd100i|r|cff8a8a8a)|r")
    b:SetSize((fs:GetStringWidth() or 12) + 4, 16)
    b.fs, b.title, b.tip = fs, title, tip
    b:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.title then GameTooltip:AddLine(self.title, 1, 0.82, 0.3) end
        GameTooltip:AddLine(self.tip, 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

-- Two or more choices in a row, like the Options panel's category list.
function U.Segmented(parent, items, width, onSelect)
    local ctl = CreateFrame("Frame", nil, parent)
    local segW = math.floor(width / #items)
    ctl:SetSize(segW * #items, 22)
    U.Box(ctl, T.panel, T.trimSoft, 1)
    ctl.buttons = {}
    for i, item in ipairs(items) do
        local b = CreateFrame("Button", nil, ctl)
        b:SetSize(segW - 2, 20)
        b:SetPoint("LEFT", (i - 1) * segW + 1, 0)
        -- A plain colour, not an atlas: an atlas that is missing in this client fails silently and
        -- the control then has no visible selection at all, which is how it shipped.
        b.bg = b:CreateTexture(nil, "BACKGROUND")
        b.bg:SetAllPoints()
        U.Color(b.bg, T.gold)
        b.edge = b:CreateTexture(nil, "ARTWORK")
        b.edge:SetPoint("TOPLEFT", 0, 0)
        b.edge:SetPoint("TOPRIGHT", 0, 0)
        b.edge:SetHeight(1)
        U.Color(b.edge, T.shine)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 0.85, 0.4, 0.12)
        local fs = b:CreateFontString(nil, "OVERLAY")
        fs:SetFontObject(U.FONT.Seg)
        fs:SetPoint("CENTER")
        fs:SetText(item.label)
        b.fs = fs
        b.value = item.value
        b:SetScript("OnClick", function() ctl:Select(item.value, true) end)
        if item.tooltip then
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                -- whatever the button says right now, and the reason it says it
                GameTooltip:AddLine(self.fs:GetText() or item.label, 1, 0.82, 0.3)
                GameTooltip:AddLine(self.altTooltip or item.tooltip, 0.85, 0.85, 0.85, true)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        ctl.buttons[i] = b
    end
    function ctl:Select(value, fire)
        self.value = value
        for _, b in ipairs(self.buttons) do
            local on = b.value == value
            b.bg:SetShown(on)
            b.edge:SetShown(on)
            -- dark on gold for the one you are using, muted on the panel for the one you are not.
            -- White against gold (GameFontHighlight against GameFontNormal) once read as two
            -- styles of label rather than on against off.
            b.fs:SetFontObject(on and U.FONT.SegOn or U.FONT.Seg)
            -- A font string takes its size from its text when the text is SET, not when the font
            -- changes: a label first drawn in the other font kept that width and was cut ("Goo" for
            -- Good, a pixel short). Setting the text again sizes it to the font it now has.
            local text = b.fs:GetText()
            b.fs:SetText("")
            b.fs:SetText(text)
        end
        if fire and onSelect then onSelect(value) end
    end
    ctl:Select(items[1].value)
    return ctl
end

function U.Heading(parent, text)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    U.SetFont(fs, "GameFontNormal")
    fs:SetText(text)
    local line = parent:CreateTexture(nil, "ARTWORK")
    U.Color(line, T.line)
    line:SetHeight(1)
    line:SetPoint("LEFT", fs, "RIGHT", 6, 0)
    line:SetPoint("RIGHT", parent, "RIGHT", -4, 0)
    fs.line = line
    return fs
end

-- A vertical scroll area; content goes on .child, whose height the caller sets after layout.
function U.Scroll(parent)
    local sf = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
    local child = CreateFrame("Frame", nil, sf)
    child:SetSize(1, 1)
    sf:SetScrollChild(child)
    sf:SetScript("OnSizeChanged", function(self, w) child:SetWidth(w) end)
    sf.child = child
    return sf
end

-- ---------------------------------------------------------------------------
-- Items and recipes
-- ---------------------------------------------------------------------------
function U.ItemName(id)
    return SW.ItemName(id)
end

function U.ItemIcon(id)
    return (C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or 134400
end

function U.ItemQualityColor(id)
    local q = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    return c and c.hex or "|cffffffff"
end

-- Spell names don't change once the client knows them, so they are remembered: the route and shopping
-- lists ask for every row on every refresh.
local spellNames = {}
function U.RecipeName(spell)
    local cached = spellNames[spell]
    if cached then return cached end
    local name = C_Spell.GetSpellName and C_Spell.GetSpellName(spell)
    if name then
        spellNames[spell] = name
        return name
    end
    return "recipe " .. spell
end

-- Icon of what a recipe makes (the enchant's spell icon for enchants).
function U.RecipeIcon(item, spell)
    if item and item > 0 then return U.ItemIcon(item) end
    return (spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(spell)) or 134400
end

function U.ItemLink(id)
    local _, link = C_Item.GetItemInfo(id)
    return link
end

-- Shift-click an item into chat (or any other modified click the game supports).
function U.HandleItemClick(id)
    local link = id and U.ItemLink(id)
    if link and IsModifiedClick() then HandleModifiedItemClick(link) return true end
end

-- Small icon button that shows an item's (or spell's) real tooltip and links on shift-click.
function U.IconButton(parent, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size, size)
    local t = b:CreateTexture(nil, "ARTWORK")
    t:SetAllPoints()
    t:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.tex = t
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.15)
    b:SetScript("OnEnter", function(self)
        if not self.item and not self.spell then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.item and self.item > 0 then GameTooltip:SetItemByID(self.item) else GameTooltip:SetSpellByID(self.spell) end
        if self.extra then self.extra(GameTooltip) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnClick", function(self)
        if self.item and self.item > 0 then U.HandleItemClick(self.item) end
    end)
    function b:Set(item, spell, extra)
        self.item, self.spell, self.extra = item, spell, extra
        if item or spell then self.tex:SetTexture(U.RecipeIcon(item, spell)) end
    end
    return b
end

-- Difficulty colours, as the profession window shows them.
U.COLOR = { orange = "ffff8040", yellow = "ffffff00", green = "ff40bf40", grey = "ff808080" }

function U.Colored(color, text)
    return "|c" .. (U.COLOR[color] or "ffffffff") .. text .. "|r"
end
