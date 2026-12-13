-- Theme: what Cachetedad's window is painted with, named by what each thing is for. The widget
-- factory (Widgets.lua) and the panels ask for a role: Theme.Color("dim"), Theme.Font("label"),
-- Theme.ART.online, Theme.SIZE.row. No other file writes a colour number, a font object or an art
-- path of its own. One look today, the classic one (the client's own art, gold and white); a skin
-- later replaces these tables and nothing in the panels.
local _, ns = ...
local Theme = {}
ns.Theme = Theme

---------------------------------------------------------------------------
-- Colours { r, g, b [, a] }: five neutrals, one accent, three states, the click hint and the
-- progress blue, plus the surfaces. Values are the ones the 0.3.x window painted by hand.
---------------------------------------------------------------------------
local PALETTE = {
	-- neutrals, light to dark
	text = { 1, 1, 1 },                -- data
	soft = { 0.9, 0.9, 0.9 },          -- data lines inside tooltips, requirements met
	light = { 0.75, 0.75, 0.75 },      -- names of recipes this character cannot learn yet
	dim = { 0.69, 0.69, 0.69 },        -- second-rank text: surnames, times, tooltip footnotes
	quiet = { 0.5, 0.5, 0.5 },         -- needs no attention: "reached", the unknown dash
	-- the accent marks only what is selected (and a recorded first)
	accent = { 1, 0.82, 0 },
	-- states, one meaning each everywhere
	good = { 0.25, 1, 0.25 },          -- online, can craft it, enchanted
	warn = { 1, 0.69, 0.25 },          -- something to do first
	bad = { 1, 0.35, 0.35 },           -- not met
	hint = { 0.4, 0.8, 1 },            -- what a click does
	progress = { 0.1, 0.45, 0.95 },    -- every bar
	-- surfaces
	fill = { 0.05, 0.05, 0.05, 0.9 },  -- a box's floor
	fillFirst = { 0.16, 0.12, 0.02, 0.9 },
	fillQuiet = { 0, 0, 0, 0.35 },
	rim = { 0.45, 0.45, 0.45, 1 },
	rimQuiet = { 0.3, 0.3, 0.3, 0.6 },
	barBed = { 0, 0, 0, 0.45 },        -- under a bar's fill
	stripe = { 1, 1, 1, 0.05 },        -- every other list row
	hover = { 1, 1, 1, 0.1 },          -- under the mouse: the surface one step lighter, never the accent
	hairline = { 1, 0.82, 0, 0.25 },   -- under column heads, after section labels
}
Theme.PALETTE = PALETTE

-- A box is one of these looks: { floor colour, rim colour }.
Theme.SURFACES = {
	plain = { "fill", "rim" },
	selected = { "fill", "accent" },
	first = { "fillFirst", "accent" },
	quiet = { "fillQuiet", "rimQuiet" },
}

local function rgba(role)
	local c = PALETTE[role] or PALETTE.text
	return c[1], c[2], c[3], c[4] or 1
end
Theme.RGBA = rgba

-- r, g, b of a role: for SetTextColor, SetStatusBarColor and tooltip lines.
function Theme.RGB(role)
	local r, g, b = rgba(role)
	return r, g, b
end
Theme.Color = Theme.RGB

local function byte(v) return math.floor(v * 255 + 0.5) end

-- "ffrrggbb" of a role, for |c escapes.
function Theme.Hex(role)
	local r, g, b = rgba(role)
	return ("ff%02x%02x%02x"):format(byte(r), byte(g), byte(b))
end

-- text wrapped in a role's colour escape.
function Theme.Paint(text, role)
	return "|c" .. Theme.Hex(role) .. tostring(text) .. "|r"
end

-- A class's colour (the client's table), else the accent.
function Theme.ClassRGB(class)
	local c = class and C_ClassColor and ns.Call(C_ClassColor.GetClassColor, class)
	if not c and class and RAID_CLASS_COLORS then c = RAID_CLASS_COLORS[class] end
	if c and c.r then return c.r, c.g, c.b end
	return Theme.RGB("accent")
end

function Theme.PaintClass(text, class)
	local r, g, b = Theme.ClassRGB(class)
	return ("|cff%02x%02x%02x%s|r"):format(byte(r), byte(g), byte(b), tostring(text))
end

-- An item quality's "ffrrggbb" from the client; epic purple when the client does not say.
Theme.EPIC_HEX = "ffa335ee"
function Theme.QualityHex(quality)
	if type(quality) ~= "number" then return nil end
	local _, _, _, hex = ns.Call(C_Item and C_Item.GetItemQualityColor or _G.GetItemQualityColor, quality)
	return type(hex) == "string" and hex or nil
end

function Theme.QualityRGB(quality)
	local hex = Theme.QualityHex(quality)
	if not hex or #hex ~= 8 then return Theme.RGB("rim") end
	return tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255, tonumber(hex:sub(7, 8), 16) / 255
end

---------------------------------------------------------------------------
-- Fonts: one per role, each a copy of a game font (CreateFont + CopyFontObject) so text can be
-- scaled without touching the game's own UI. The names carry the Cachetedad prefix; the taint
-- test lists every one.
---------------------------------------------------------------------------
local FONT_BASE = {
	huge = "GameFontNormalHuge",       -- the one big thing on a page: a name, an item level
	title = "GameFontNormalLarge",     -- a panel's title
	number = "GameFontHighlightLarge", -- a strip's big number, a key stat
	head = "GameFontNormal",           -- group heads and grid row labels (gold)
	body = "GameFontHighlight",        -- a summary line
	label = "GameFontNormalSmall",     -- small gold: names, column heads, button text
	data = "GameFontHighlightSmall",   -- small white: cell data
	caption = "GameFontDisableSmall",  -- small grey: section labels, counts, footers
	empty = "GameFontDisable",         -- "nothing here" messages
}
Theme.FONT_BASE = FONT_BASE
local fonts = {}

local function fontName(role) return "CachetedadFont" .. role:sub(1, 1):upper() .. role:sub(2) end
Theme.FontName = fontName

local function scaleFont(role)
	local copy, base = fonts[role], _G[FONT_BASE[role]]
	if not (copy and base and base.GetFont and copy.SetFont) then return end
	local path, size, flags = base:GetFont()
	if path and size then copy:SetFont(path, size * Theme.Setting("textScale"), flags or "") end
end

-- The font object for a role (made on first use); the game's own when CreateFont is missing.
function Theme.Font(role)
	if not FONT_BASE[role] then role = "data" end
	if fonts[role] then return fonts[role] end
	local base = _G[FONT_BASE[role]]
	if type(CreateFont) == "function" then
		local copy = CreateFont(fontName(role))
		if copy and copy.CopyFontObject and base then copy:CopyFontObject(base) end
		fonts[role] = copy
		if Theme.Setting("textScale") ~= 1 then scaleFont(role) end
		return copy
	end
	fonts[role] = base
	return base
end

---------------------------------------------------------------------------
-- Display settings, saved under CachetedadDB.settings.display (only once one is changed), and
-- painters: a colour fixed when a widget is made registers how to paint it, so a new setting or
-- a skin repaints it without rebuilding anything. Colours that follow a selection are painted
-- on each refresh instead.
---------------------------------------------------------------------------
local DEFAULTS = { textScale = 1 }
local repaints = {}

function Theme.Setting(key)
	local display = ns.db and ns.db.settings and ns.db.settings.display
	local v = type(display) == "table" and display[key] or nil
	if type(v) ~= type(DEFAULTS[key]) then return DEFAULTS[key] end
	return v
end

function Theme.SetSetting(key, value)
	if not (ns.db and ns.db.settings) then return end
	ns.db.settings.display = ns.db.settings.display or {}
	ns.db.settings.display[key] = value
	Theme.Repaint()
end

function Theme.OnRepaint(paint)
	table.insert(repaints, paint)
	paint()
end

function Theme.Repaint()
	for role in pairs(fonts) do scaleFont(role) end
	for i = 1, #repaints do repaints[i]() end
end

function Theme.PainterCount() return #repaints end

---------------------------------------------------------------------------
-- Art: the client's own files by name (classic files first; an atlas only as a checked second
-- choice, since Forever redrew many atlases under their old names).
---------------------------------------------------------------------------
Theme.ART = {
	portrait = "Interface\\Icons\\INV_Misc_GroupNeedMore",
	guild = "Interface\\Icons\\INV_Misc_GroupNeedMore",
	classes = "Interface\\TargetingFrame\\UI-Classes-Circles",
	classAtlas = "groupfinder-icon-class-%s",
	first = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1",
	reached = "Interface\\RaidFrame\\ReadyCheck-Ready",
	notReady = "Interface\\RaidFrame\\ReadyCheck-NotReady",
	online = "Interface\\COMMON\\Indicator-Green",
	away = "Interface\\COMMON\\Indicator-Yellow",
	offline = "Interface\\COMMON\\Indicator-Gray",
	bar = "Interface\\TargetingFrame\\UI-StatusBar",
	unknown = "Interface\\Icons\\INV_Misc_QuestionMark",
	emptySlot = "Interface\\PaperDoll\\UI-Backpack-EmptySlot",
	lit = "Interface\\QuestFrame\\UI-QuestTitleHighlight",   -- what is selected (hover is a colour)
	sortArrow = "Interface\\Buttons\\UI-SortArrow",
	menuArrow = "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up",
	groupOpen = "Interface\\Buttons\\UI-MinusButton-Up",
	groupClosed = "Interface\\Buttons\\UI-PlusButton-Up",
	boxFloor = "Interface\\Tooltips\\UI-Tooltip-Background",
	boxRim = "Interface\\Tooltips\\UI-Tooltip-Border",
	feedLevel = "Interface\\Icons\\Spell_Holy_SurgeOfLight",
	feedFirst = "Interface\\Icons\\INV_Misc_Coin_01",
	feedKill = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01",
	ringRim = "Interface\\Minimap\\MiniMap-TrackingBorder",
	ringFace = "Interface\\Minimap\\UI-Minimap-Background",
	ringHover = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight",
	errors = "Interface\\Icons\\INV_Misc_Note_01",   -- the error list's portrait
}

---------------------------------------------------------------------------
-- Sizes. Rows, heads and controls keep one height each on every tab; gaps are 2 / 4 / 6.
---------------------------------------------------------------------------
Theme.SIZE = {
	windowW = 790, windowH = 522,
	row = 18,            -- every list row
	head = 18,           -- column heads
	control = 20,        -- buttons, menus, search boxes, chips
	tallControl = 26,    -- a chip with a bar under its text
	gap = 4, gapSmall = 2, pad = 6,
	rowIcon = 16, classIcon = 14, mark = 12, dot = 10, stripIcon = 20,
	-- the window: the body (inset) every list lives in, the strip above it, the footer. The strip
	-- has two lines, each a 12 px row for the small labels and a 20 px row for the controls.
	bodyTop = -108, bodyLeft = 4, bodyRight = -6, bodyBottom = 26,
	stripLeft = 70, stripRight = -10, stripTop = -30, line = 40, labelRow = 12,
	footerX = 12, footerY = 8,
	listTop = -24,       -- a list starts under its column heads
}

-- The box backdrop, made of the tooltip's own floor and rim.
Theme.BACKDROP = { bgFile = Theme.ART.boxFloor, edgeFile = Theme.ART.boxRim,
	tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } }
