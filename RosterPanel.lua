-- Members tab: the guild roster with what each one shared (spec, item level, professions, data
-- freshness, last seen), filters and sortable columns. Click opens the character page
-- (CharacterPanel.lua), right click whispers. Composition only: pieces from Widgets.lua, colours
-- and art from Theme.lua.
local _, ns = ...
local L = ns.L
local UI, Roster, F, Theme = ns.UI, ns.Roster, ns.Widgets, ns.Theme
local ART, SIZE = Theme.ART, Theme.SIZE

local filter = { text = "", mode = "all", sort = "name", desc = false }
local list, counts, search, classBtn, specBtn, profBtn, modeChips, headers
local allRows = {}

local COLS = {
	{ key = "name", label = L.COL_CHAR, w = 165 },
	{ key = "rank", label = L.COL_RANK, w = 96 },
	{ key = "spec", label = L.COL_SPEC, w = 95 },
	{ key = "level", label = L.COL_LEVEL, w = 34, justify = "CENTER" },
	{ key = "ilvl", label = L.COL_ILVL, w = 42, justify = "CENTER" },
	{ key = "prof", label = L.COL_PROFS, w = 150 },
	{ key = "data", label = L.COL_DATA, w = 46, justify = "CENTER" },
	{ key = "seen", label = L.COL_SEEN, w = 100 },
}
local DAY = 86400
local MODE_W = 76

-- Freshness dot: green under a day, yellow under a week, grey after; faint grey without data.
local function freshDot(tex, at, now)
	if type(at) ~= "number" then tex:SetTexture(ART.offline); tex:SetAlpha(0.35); return end
	local age = now - at
	tex:SetTexture(age < DAY and ART.online or age < 7 * DAY and ART.away or ART.offline)
	tex:SetAlpha(1)
end

local function itemIdFrom(text)
	return tonumber(text:match("|Hitem:(%d+)")) or tonumber(text:match("^item:(%d+)"))
end

local function refresh(_, f)
	allRows = Roster.Rows()
	local c = Roster.Counts(allRows)
	counts:SetText(L.COUNTS:format(c.chars, c.online, c.addon, c.recipes))
	local id = itemIdFrom(filter.text)
	local spec = {}
	for k, v in pairs(filter) do spec[k] = v end
	spec.has = id and ns.Index and ns.Index.Holders(id) or (id and {}) or nil
	local rows = Roster.Filter(allRows, spec)
	Roster.Sort(rows, filter.sort, filter.desc)
	list:SetData(rows, filter.reset)
	filter.reset = nil
	classBtn:SetText(filter.className or L.ALL_CLASSES)
	specBtn:SetText(filter.spec or L.ALL_SPECS)
	profBtn:SetText(filter.prof or L.ALL_PROFS)
	modeChips.Select(filter.mode)
	headers.Update()
	if not ns.Character.Shown() then f.footer:SetText(L.CLICK_ROW) end   -- the page writes its own
	ns.Character.Refresh()
end

local function changed()
	filter.reset = true
	UI.Refresh()
end

-- Distinct values present in the roster, for the filter menus.
local function options(field)
	local seen, out = {}, {}
	for _, row in ipairs(allRows) do
		if field == "prof" then
			for _, p in ipairs(row.profs) do
				if not seen[p.n] then seen[p.n] = true; out[#out + 1] = { value = p.n, label = p.n } end
			end
		else
			local v = row[field]
			if v and not seen[v] then
				seen[v] = true
				out[#out + 1] = { value = v, label = field == "class" and (row.className or v) or v }
			end
		end
	end
	table.sort(out, function(a, b) return a.label < b.label end)
	return out
end

-- The member's card: who, where, and how old each part of their data is.
local function memberTip(row)
	local d = row.item
	if not d then return false end
	local now = ns.Now()
	local g = ns.GuildDB()
	local data = ns.Character.Data(g, d.key)
	F.TipPair(Theme.PaintClass(d.display or d.key, d.class), d.ilvl and L.ILVL_N:format(("%.1f"):format(d.ilvl)) or "")
	F.TipLine(ns.Character.Summary(d, data), "text")
	F.TipLine(d.main and L.ALT_OF:format(d.mainName or "?") or (d.rank or ""), "dim")
	if d.online and d.zone and d.zone ~= "" then F.TipLine(L.ZONE_NOW:format(d.zone), "good") end
	if d.note and d.note ~= "" then F.TipLine(L.NOTE_LINE:format(d.note), "soft") end
	if not d.hasAddon then
		F.TipLine(L.DATA_NO_ADDON, "dim")
	else
		F.TipLine(" ")
		F.TipLine(F.Caps(L.DATA_HEAD), "dim")
		local function age(label, text, at)
			F.TipPair(text and (label .. ": " .. text) or label, type(at) == "number" and UI.Ago(now - at) or L.DATA_NONE, "soft", "dim")
		end
		for _, l in ipairs(ns.Character.DataLines(g, d)) do age(l[1], l[2], l[3]) end
		age(L.DATA_INVENTORY, nil, d.fresh.i)
		age(L.DATA_BANK, nil, d.fresh.k)
		age(L.DATA_RECIPES, nil, d.fresh.r)
		if d.version then F.TipLine(L.VERSION_LINE:format(d.version), "dim") end
	end
	F.TipLine(L.CLICK_ROW, "hint")
end

-- One row: class icon · name and surname · rank · spec · level · item level · two professions ·
-- three freshness dots · online dot and last seen.
local function buildRow(parent)
	local row = F.Row(parent, true)
	local x = SIZE.pad
	local cells = {}
	for _, col in ipairs(COLS) do
		if col.key == "prof" then
			row.profs = {}
			for i = 1, 2 do
				local icon = F.RowIcon(row, SIZE.classIcon, x + (i - 1) * 75)
				local t = F.Text(row, "data", "LEFT", 55)
				t:SetPoint("LEFT", icon, "RIGHT", SIZE.gap, 0)
				row.profs[i] = { icon = icon, text = t }
			end
		elseif col.key == "data" then
			row.dots = {}
			for i = 1, 3 do row.dots[i] = F.RowIcon(row, SIZE.dot, x + SIZE.pad + (i - 1) * (SIZE.dot + 1)) end
		elseif col.key == "name" then
			row.class = F.RowIcon(row, SIZE.classIcon, x)
			cells.name = F.Text(row, "label", "LEFT", col.w - 22)
			cells.name:SetPoint("LEFT", row.class, "RIGHT", SIZE.gap, 0)
		elseif col.key == "seen" then
			row.online = F.RowIcon(row, SIZE.dot, x)
			row.online:SetTexture(ART.online)
			cells.seen = F.Text(row, "data", "LEFT", col.w - 18)
			cells.seen:SetPoint("LEFT", row.online, "RIGHT", SIZE.gap, 0)
		else
			cells[col.key] = F.Cell(row, "data", col.justify, x, col.w - SIZE.gap)
		end
		x = x + col.w
	end
	row.cells = cells
	F.HoverTip(row, memberTip)
	row:SetScript("OnClick", function(self, button)
		if not self.item then return end
		if button == "RightButton" then UI.Whisper(self.item.whisper); return end
		F.TipHide()
		ns.Character.Open(self.item.key, function() return list.data end)
	end)
	return row
end

local function fillRow(row, d)
	local now = ns.Now()
	local cells = row.cells
	F.ClassIcon(row.class, d.class)
	cells.name:SetText(Theme.PaintClass(d.first, d.class) .. (d.surname ~= "" and Theme.Paint(" " .. d.surname, "dim") or ""))
	cells.rank:SetText(d.main and L.ALT_OF:format(d.mainName or F.Unknown()) or (d.rank or ""))
	cells.spec:SetText(d.spec or (d.hasAddon and "" or F.Unknown()))
	cells.level:SetText(d.level or "")
	cells.ilvl:SetText(d.ilvl and ("%.1f"):format(d.ilvl) or F.Unknown())
	for i = 1, 2 do
		local p, slot = d.profs[i], row.profs[i]
		if p then
			F.Icon(slot.icon, p.ic)
			slot.text:SetText(p.r or F.Unknown())
		else
			slot.icon:Hide()
			slot.text:SetText(i == 1 and not d.hasAddon and F.Unknown() or "")
		end
	end
	freshDot(row.dots[1], d.fresh.p, now)
	freshDot(row.dots[2], d.fresh.i, now)
	freshDot(row.dots[3], d.fresh.r, now)
	row.online:SetShown(d.online and true or false)
	cells.seen:SetText(d.online and Theme.Paint(L.ONLINE, "good") or UI.Ago(d.seen))
end

local function build(panel, f)
	-- Everything of the list lives in one view, so the character page can take its place.
	local view = CreateFrame("Frame", nil, panel)
	view:SetAllPoints(panel)
	ns.Character.Build(panel, f, view)
	panel = view
	local strip = f.strip
	-- strip line 1: search and the three filter menus
	search = F.SearchBox(panel, "CachetedadRosterSearch", 180, L.ROSTER_SEARCH_HINT, function(text)
		if text ~= filter.text then filter.text = text; changed() end
	end)
	F.InStrip(search, strip, 1, 0)
	classBtn = F.Dropdown(panel, L.ALL_CLASSES, 125, function(self)
		F.Choose(self, L.ALL_CLASSES, options("class"), function() return filter.class end, function(v)
			filter.class = v
			filter.className = nil
			for _, o in ipairs(options("class")) do if o.value == v then filter.className = o.label end end
			changed()
		end)
	end)
	classBtn:SetPoint("LEFT", search, "RIGHT", 10, 0)
	specBtn = F.Dropdown(panel, L.ALL_SPECS, 125, function(self)
		F.Choose(self, L.ALL_SPECS, options("spec"), function() return filter.spec end, function(v) filter.spec = v; changed() end)
	end)
	specBtn:SetPoint("LEFT", classBtn, "RIGHT", SIZE.gap, 0)
	profBtn = F.Dropdown(panel, L.ALL_PROFS, 140, function(self)
		F.Choose(self, L.ALL_PROFS, options("prof"), function() return filter.prof end, function(v) filter.prof = v; changed() end)
	end)
	profBtn:SetPoint("LEFT", specBtn, "RIGHT", SIZE.gap, 0)
	F.LabelAbove(search, L.LABEL_SEARCH)
	F.LabelAbove(classBtn, L.LABEL_CLASS)
	F.LabelAbove(specBtn, L.COL_SPEC)
	F.LabelAbove(profBtn, L.LABEL_PROF)

	-- strip line 2: counts on the left, All / Online / Mains on the right
	counts = F.Text(panel, "label", "LEFT")
	F.InStripText(counts, strip, 2, 2)
	modeChips = F.Chips(panel, { { "all", L.MODE_ALL }, { "online", L.MODE_ONLINE }, { "mains", L.MODE_MAINS } }, MODE_W,
		function(mode) filter.mode = mode; changed() end)
	F.InStrip(modeChips.first, strip, 2, 2 * (MODE_W + SIZE.gap), true)   -- the last chip ends at the strip's edge
	F.LabelAbove(modeChips.first, L.LABEL_SHOW)

	-- body: column heads (click sorts, a second click reverses) and the list
	local body = f.Inset
	headers = F.Headers(panel, body, 10, -4, COLS, {
		get = function() return filter.sort, filter.desc end,
		set = function(key)
			if filter.sort == key then filter.desc = not filter.desc else filter.sort, filter.desc = key, false end
			UI.Sound("IG_MAINMENU_OPTION_CHECKBOX_ON")
			UI.Refresh()
		end,
	})
	list = F.List(panel, "CachetedadRosterList", F.RowsIn(360), buildRow, fillRow)
	list.frame:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.gap, SIZE.listTop)
	list.frame:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SIZE.gap, SIZE.gap)
	UI.roster = { view = panel, search = search, classBtn = classBtn, specBtn = specBtn, profBtn = profBtn, modeBtns = modeChips.buttons,
		list = list, filter = filter, counts = counts }
end

-- The list uses both strip lines; the character page only its first (Back, previous / next).
UI.AddPanel("roster", L.TAB_ROSTER, build, refresh, function() return ns.Character.Shown() and 1 or 2 end)
