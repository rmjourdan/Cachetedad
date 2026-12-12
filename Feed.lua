-- "News" tab: the guild feed (level-ups, new epic items, boss kills, guild firsts) and two
-- achievement grids (levels 20-60 for the guild and each class, professions 150 / 225 / 300),
-- all derived from the records by Events.lua. A switch picks the view; the feed has a filter.
local _, ns = ...
local L = ns.L
local UI, Events = ns.UI, ns.Events

local view, kind = "feed", nil   -- view: "feed" | "levels" | "profs"; kind: feed filter
local list, kindBtn, counts, empty, grid, chips, feedView, gridView, strip, legend, insetRef
local KINDS = { level = { level = true, first = true }, item = { item = true }, kill = { kill = true } }
local ICONS = {
	level = "Interface\\Icons\\Spell_Holy_SurgeOfLight", first = "Interface\\Icons\\INV_Misc_Coin_01",
	firstProf = "Interface\\Icons\\INV_Misc_Coin_01", kill = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01",
	item = "Interface\\Icons\\INV_Misc_QuestionMark",
}
local MAX_FEED = 300
local GRID_ROWS, GRID_COLS = 14, 5

-- Layout of the grid views inside the inset (790 x 500 window: the inset is 780 x 388).
local INSET_W, INSET_H = 780, 388
local STRIP_H, HEADS_Y, ROWS_Y, LEGEND_H = 40, -54, -72, 24
local LABEL_W = 152
local FEED_ROW_H = 22

-- Row pitch for n grid rows: as tall as the room allows (taller rows on a small guild), 20 to 32.
local function pitch(n)
	local room = INSET_H + ROWS_Y - LEGEND_H
	return math.max(20, math.min(32, math.floor(room / math.max(n, 1))))
end

local function className(class)
	local t = _G.LOCALIZED_CLASS_NAMES_MALE
	return (type(t) == "table" and type(t[class]) == "string") and t[class] or class
end

local function when(at, now)
	if now - at < 2 * 86400 then return UI.Ago(now - at) end
	return date and date("%d/%m", at) or ""
end

local function who(chars, key)
	local c = chars[key]
	local first = ns.SplitName(c and c.name or key)
	return UI.Colored(first, c and c.class)
end

local function model()
	local g = ns.GuildDB()
	if not g then return nil end
	local now = ns.Now()
	local chars = Events.Chars(ns.Roster.Rows(), g.recs)
	local lv, pm, feed = Events.Facts(g.recs, chars, now)
	local names, lines, icons = {}, {}, {}
	local groups = ns.Professions.Build(ns.Roster.Rows(), g.recs, {}, {})
	for _, kindName in ipairs(ns.Professions.KINDS) do
		for _, e in ipairs(groups[kindName]) do
			if e.id and not names[e.id] then names[e.id] = e.name; icons[e.id] = e.icon; lines[#lines + 1] = e.id end
		end
	end
	for _, p in ipairs(ns.Collect.Professions()) do
		if p.id then names[p.id] = p.n; icons[p.id] = icons[p.id] or p.ic end
	end
	local levels = Events.LevelGrid(chars, lv)
	local profs = Events.ProfGrid(chars, pm, lines)
	return { now = now, chars = chars, levels = levels, profs = profs, profNames = names, profIcons = icons, feed = Events.Feed(feed, levels, profs) }
end

---------------------------------------------------------------------------
-- Feed rows
---------------------------------------------------------------------------
local asked = {}
local function itemText(id)
	local name, _, q = ns.Call(_G.GetItemInfo, id)
	name, q = ns.Clean(name), ns.Clean(q)
	if not name and not asked[id] then asked[id] = true; ns.Call(C_Item and C_Item.RequestLoadItemDataByID, id) end
	local _, _, _, hex = ns.Call(C_Item and C_Item.GetItemQualityColor or _G.GetItemQualityColor, type(q) == "number" and q or 4)
	return "|c" .. (type(hex) == "string" and hex or "ffa335ee") .. (name or ("item:" .. id)) .. "|r"
end

local current
local function lineText(e)
	local m = current
	local name = who(m.chars, e.key)
	if e.kind == "level" then return L.FEED_LEVEL:format(name, e.v) end
	if e.kind == "item" then return L.FEED_ITEM:format(name, itemText(e.v)) end
	if e.kind == "kill" then return L.FEED_KILL:format(name, e.x or ("#" .. e.v)) end
	if e.kind == "firstProf" then return L.FEED_FIRST_PROF:format(m.profNames[e.line] or ("#" .. e.line), e.v, name) end
	if e.class then return L.FEED_FIRST_CLASS:format(UI.Colored(className(e.class), e.class), e.v, name) end
	return L.FEED_FIRST_GUILD:format(e.v, name)
end

local function buildRow(parent)
	local row = CreateFrame("Button", nil, parent)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.icon = UI.NewIcon(row, 18)
	row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)
	row.class = UI.NewIcon(row, 14)
	row.class:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
	row.text = UI.Text(row, "GameFontHighlightSmall", "LEFT", 560)
	row.text:SetPoint("LEFT", row.class, "RIGHT", 6, 0)
	row.time = UI.Text(row, "GameFontHighlightSmall", "RIGHT", 90)
	row.time:SetTextColor(UI.GREY[1], UI.GREY[2], UI.GREY[3])
	row.time:SetPoint("RIGHT", row, "RIGHT", -6, 0)
	row:SetScript("OnEnter", function(self)
		local e = self.item
		if not (e and e.kind == "item") then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(e.v)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

local function fillRow(row, e)
	local icon = ICONS[e.kind]
	if e.kind == "item" then icon = select(5, ns.Call(C_Item and C_Item.GetItemInfoInstant or _G.GetItemInfoInstant, e.v)) or icon end
	UI.Icon(row.icon, icon)
	local c = current.chars[e.key]
	UI.ClassIcon(row.class, c and c.class)
	row.text:SetText(lineText(e))
	row.time:SetText(when(e.at, current.now))
end

---------------------------------------------------------------------------
-- Achievement grid: one row per guild / class or profession, one framed cell per milestone
---------------------------------------------------------------------------
local function cellTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(self.name.text or self.name:GetText() or "", 1, 1, 1)
	local sub = self.sub.text or self.sub:GetText()
	if sub and sub ~= "" then GameTooltip:AddLine(sub, UI.GREY[1], UI.GREY[2], UI.GREY[3]) end
	if self.progress then GameTooltip:AddLine(self.progress, UI.SKILL[1] + 0.3, UI.SKILL[2] + 0.3, 1) end
	GameTooltip:Show()
end

local function buildGrid(parent)
	local g = { rows = {}, heads = {} }
	for c = 1, GRID_COLS do g.heads[c] = UI.Text(parent, "GameFontNormalSmall", "LEFT", 110) end
	for r = 1, GRID_ROWS do
		local row = { cells = {} }
		row.band = parent:CreateTexture(nil, "BACKGROUND")
		row.band:SetColorTexture(1, 1, 1, r % 2 == 1 and UI.ZEBRA or 0)
		row.icon = UI.NewIcon(parent, 18)
		row.label = UI.Text(parent, "GameFontNormal", "LEFT", LABEL_W - 36)
		for c = 1, GRID_COLS do
			local cell = UI.Panel(parent)
			cell.mark = UI.NewIcon(cell, 12)
			cell.mark:SetPoint("LEFT", cell, "LEFT", 6, 0)
			cell.name = UI.Text(cell, "GameFontHighlightSmall", "LEFT")
			cell.sub = UI.Text(cell, "GameFontHighlightSmall", "LEFT")
			cell.sub:SetTextColor(UI.GREY[1], UI.GREY[2], UI.GREY[3])
			cell.bar = UI.Bar(cell, 24, 4)   -- beside the "leads at" text, so it never covers a line
			cell.bar:SetPoint("LEFT", cell.sub, "RIGHT", 4, 0)
			-- a long name is cut by the cell: the tooltip has it whole
			cell:EnableMouse(true)
			cell:SetScript("OnEnter", cellTooltip)
			cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
			row.cells[c] = cell
		end
		g.rows[r] = row
	end
	return g
end

-- Places n rows of cols cells at the pitch that fills the inset.
local function placeGrid(inset, n, cols)
	local p = pitch(n)
	local w = math.floor((INSET_W - LABEL_W - 8) / cols)
	grid.pitch, grid.twoLines = p, p >= 26
	for c = 1, GRID_COLS do
		local h = grid.heads[c]
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", inset, "TOPLEFT", LABEL_W + (c - 1) * w + 6, HEADS_Y)
		h:SetWidth(w - 10)
	end
	for r, row in ipairs(grid.rows) do
		local y = ROWS_Y - (r - 1) * p
		row.band:ClearAllPoints()
		row.band:SetPoint("TOPLEFT", inset, "TOPLEFT", 4, y + 1)
		row.band:SetPoint("TOPRIGHT", inset, "TOPRIGHT", -4, y + 1)
		row.band:SetHeight(p)
		row.icon:ClearAllPoints()
		row.icon:SetPoint("LEFT", inset, "TOPLEFT", 10, y - (p - 3) / 2)
		row.label:ClearAllPoints()
		row.label:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
		for c, cell in ipairs(row.cells) do
			cell:ClearAllPoints()
			cell:SetPoint("TOPLEFT", inset, "TOPLEFT", LABEL_W + (c - 1) * w, y)
			cell:SetSize(w - 4, p - 3)
		end
	end
end

-- One cell: a recorded first is framed in gold with a star, the date under the name; "reached"
-- is quiet (dim box, check mark, grey); a leader gets a short progress bar after "leads at N".
local function fillCell(cell, state, m, n)
	local mark = state.state == "first" and UI.ART.first or state.state == "reached" and UI.ART.reached or nil
	cell.mark:SetShown(mark ~= nil)
	if mark then cell.mark:SetTexture(mark); cell.mark:SetAlpha(state.state == "reached" and 0.6 or 1) end
	-- Widths are set, not derived from anchors, so the fit check can measure them.
	local x = mark and 22 or 7
	local barRoom = state.state == "lead" and 29 or 0   -- the bar (24) and its gap
	local hasSub = state.state == "first" or state.state == "lead"
	local w = cell:GetWidth()
	local subW = grid.twoLines and (w - x - 5 - barRoom) or 86
	cell.name:ClearAllPoints()
	cell.sub:ClearAllPoints()
	cell.sub:SetWidth(math.max(subW, 1))
	if grid.twoLines and hasSub then
		cell.name:SetPoint("TOPLEFT", cell, "TOPLEFT", x, -4)
		cell.name:SetWidth(math.max(w - x - 5, 1))
		cell.sub:SetPoint("TOPLEFT", cell.name, "BOTTOMLEFT", 0, -1)
		cell.sub:SetJustifyH("LEFT")
	else   -- one line: centred, the sub (if any) right-aligned before the bar
		cell.name:SetPoint("LEFT", cell, "LEFT", x, 1)
		cell.name:SetWidth(math.max(w - x - 5 - (hasSub and (subW + 4 + barRoom) or 0), 1))
		cell.sub:SetPoint("RIGHT", cell, "RIGHT", -5 - barRoom, 1)
		cell.sub:SetJustifyH("RIGHT")
	end
	cell.name:SetTextColor(1, 1, 1)
	cell.progress = nil
	cell.bar:Hide()
	if state.state == "first" then
		UI.Box(cell, 1, 0.82, 0)
		cell:SetBackdropColor(0.16, 0.12, 0.02, 0.9)
		cell.name:SetText(who(m.chars, state.key))
		cell.sub:SetText(when(state.at, m.now))
	elseif state.state == "lead" then
		UI.Box(cell)
		cell.name:SetText(who(m.chars, state.key))
		cell.sub:SetText(L.ACH_LEADS:format(state.v))
		cell.progress = ("%d / %d"):format(state.v, n)
		cell.bar:SetValue(math.min(1, state.v / n))
		cell.bar:Show()
	else
		UI.Box(cell, 0.3, 0.3, 0.3, 0.6)
		cell:SetBackdropColor(0, 0, 0, 0.35)
		cell.name:SetTextColor(UI.QUIET[1], UI.QUIET[2], UI.QUIET[3])
		cell.name:SetText(state.state == "reached" and L.ACH_REACHED or "-")
		cell.sub:SetText("")
	end
end

local function fillGrid(inset, m)
	local rows, steps
	if view == "levels" then rows, steps = m.levels, Events.LEVELS else rows, steps = m.profs, Events.PROF_STEPS end
	local n = math.min(#rows, GRID_ROWS)
	placeGrid(inset, n, #steps)
	for c = 1, GRID_COLS do
		grid.heads[c]:SetShown(steps[c] ~= nil)
		grid.heads[c]:SetText(steps[c] and (view == "levels" and L.LEVEL_N:format(steps[c]) or tostring(steps[c])) or "")
	end
	local firsts, reached, open = 0, 0, 0
	for i, row in ipairs(grid.rows) do
		local r = rows[i]
		local shown = i <= n
		row.band:SetShown(shown)
		row.icon:SetShown(shown)
		row.label:SetShown(shown)
		if shown and view == "levels" then
			if r.class then UI.ClassIcon(row.icon, r.class) else UI.Icon(row.icon, UI.ART.guild) end
			row.label:SetText(r.class and UI.Colored(className(r.class), r.class) or L.ACH_GUILD)
		elseif shown then
			UI.Icon(row.icon, m.profIcons[r.line])
			row.label:SetText(m.profNames[r.line] or ("#" .. r.line))
		end
		for c, cell in ipairs(row.cells) do
			local st = shown and c <= #steps and r.cells[c]
			cell:SetShown(st and true or false)
			if st then
				fillCell(cell, st, m, steps[c])
				if st.state == "first" then firsts = firsts + 1
				elseif st.state == "reached" then reached = reached + 1
				else open = open + 1 end
			end
		end
	end
	return firsts, reached, open
end

---------------------------------------------------------------------------
-- Summary strip (counts and the latest firsts) and the legend under the grid
---------------------------------------------------------------------------
local function buildStrip(parent, inset)
	local s = UI.Panel(parent)
	s:SetPoint("TOPLEFT", inset, "TOPLEFT", 6, -6)
	s:SetPoint("TOPRIGHT", inset, "TOPRIGHT", -6, -6)
	s:SetHeight(STRIP_H)
	s.stats = {}
	for i, label in ipairs({ L.ACH_STAT_FIRSTS, L.ACH_STAT_REACHED, L.ACH_STAT_OPEN }) do
		local v = UI.Text(s, "GameFontHighlightLarge", "RIGHT", 30)
		v:SetPoint("LEFT", s, "LEFT", 8 + (i - 1) * 104, 0)
		local t = UI.Text(s, "GameFontDisableSmall", "LEFT", 64)
		t:SetPoint("LEFT", v, "RIGHT", 5, 0)
		t:SetText(label)
		s.stats[i] = { value = v, label = t }
	end
	s.stats[1].value:SetTextColor(1, 0.82, 0)
	s.latestLabel = UI.Text(s, "GameFontDisableSmall", "LEFT", 52)
	s.latestLabel:SetPoint("LEFT", s, "LEFT", 322, 0)
	s.latestLabel:SetText(L.ACH_LATEST)
	s.none = UI.Text(s, "GameFontDisableSmall", "LEFT", 300)
	s.none:SetPoint("LEFT", s.latestLabel, "RIGHT", 6, 0)
	s.none:SetText(L.ACH_LATEST_NONE)
	s.latest = {}
	for i = 1, 3 do
		local e = {}
		e.icon = UI.NewIcon(s, 20)
		e.icon:SetPoint("LEFT", s, "LEFT", 378 + (i - 1) * 130, 0)
		e.name = UI.Text(s, "GameFontHighlightSmall", "LEFT", 104)
		e.name:SetPoint("TOPLEFT", e.icon, "TOPRIGHT", 4, 1)
		e.sub = UI.Text(s, "GameFontHighlightSmall", "LEFT", 104)
		e.sub:SetTextColor(UI.GREY[1], UI.GREY[2], UI.GREY[3])
		e.sub:SetPoint("BOTTOMLEFT", e.icon, "BOTTOMRIGHT", 4, -1)
		s.latest[i] = e
	end
	return s
end

-- "Level 40 · 12/11" or "225 · 12/11": always the short date, it has to fit 104 px.
local function latestSub(e)
	local day = date and date("%d/%m", e.at) or ""
	return (e.kind == "first" and L.LEVEL_N:format(e.v) or tostring(e.v)) .. " · " .. day
end

local function fillStrip(m, firsts, reached, open)
	for i, v in ipairs({ firsts, reached, open }) do strip.stats[i].value:SetText(tostring(v)) end
	local want = view == "levels" and "first" or "firstProf"
	local shown, seen = 0, {}
	for _, e in ipairs(m.feed) do
		local id = e.key .. ":" .. e.v .. ":" .. tostring(e.line)
		if e.kind == want and not seen[id] and shown < 3 then
			seen[id] = true
			shown = shown + 1
			local slot = strip.latest[shown]
			if want == "first" then
				local c = m.chars[e.key]
				UI.ClassIcon(slot.icon, c and c.class)
			else
				UI.Icon(slot.icon, m.profIcons[e.line])   -- the icon names the profession
			end
			slot.sub:SetText(latestSub(e))
			slot.name:SetText(who(m.chars, e.key))
		end
	end
	for i, slot in ipairs(strip.latest) do
		slot.name:SetShown(i <= shown)
		slot.sub:SetShown(i <= shown)
		if i > shown then slot.icon:Hide() end
	end
	strip.none:SetShown(shown == 0)
end

local function buildLegend(parent, inset)
	local items = {}
	local x = 10
	for i, text in ipairs({ L.ACH_LEGEND_FIRST, L.ACH_LEGEND_REACHED, L.ACH_LEGEND_LEAD, L.ACH_LEGEND_NONE }) do
		local key
		if i == 4 then
			key = UI.Text(parent, "GameFontHighlightSmall", "CENTER", 12)
			key:SetText("-")
			key:SetTextColor(UI.QUIET[1], UI.QUIET[2], UI.QUIET[3])
		elseif i == 3 then
			key = UI.Bar(parent, 14, 4)
			key:SetValue(0.6)
		else
			key = UI.NewIcon(parent, 12)
			key:SetTexture(i == 1 and UI.ART.first or UI.ART.reached)
			if i == 2 then key:SetAlpha(0.6) end
		end
		key:SetPoint("BOTTOMLEFT", inset, "BOTTOMLEFT", x, 8)
		local t = UI.Text(parent, "GameFontHighlightSmall", "LEFT", 150)
		t:SetTextColor(UI.GREY[1], UI.GREY[2], UI.GREY[3])
		t:SetPoint("LEFT", key, "RIGHT", 5, 0)
		t:SetText(text)
		items[i] = { key = key, text = t }
		x = x + 186
	end
	return items
end

---------------------------------------------------------------------------
-- Tab
---------------------------------------------------------------------------
local function refresh(_, f)
	local m = model()
	if not m then return end
	current = m
	chips.Select(view)
	local isFeed = view == "feed"
	feedView:SetShown(isFeed)
	gridView:SetShown(not isFeed)
	if isFeed then
		local rows = {}
		for _, e in ipairs(m.feed) do
			if (not kind or KINDS[kind][e.kind]) and #rows < MAX_FEED then rows[#rows + 1] = e end
		end
		list:SetData(rows)
		kindBtn:SetText(kind and L["FILTER_" .. kind:upper()] or L.FEED_ALL)
		counts:SetText(L.FEED_COUNT:format(#rows))
		empty:SetText(#rows == 0 and L.FEED_NONE or "")
	else
		fillStrip(m, fillGrid(f.Inset, m))
		counts:SetText("")
		empty:SetText("")
	end
	f.footer:SetText(L.FEED_FOOTER)
end

local function build(panel, f)
	chips = UI.Chips(panel, { { "feed", L.NEWS_FEED }, { "levels", L.NEWS_LEVELS }, { "profs", L.NEWS_PROFS } }, 150,
		function(key) view = key; UI.Sound("IG_MAINMENU_OPTION_CHECKBOX_ON"); UI.Refresh() end)
	chips.first:SetPoint("TOPLEFT", f, "TOPLEFT", 70, -32)
	counts = UI.Text(panel, "GameFontNormalSmall", "LEFT", 400)
	counts:SetPoint("TOPLEFT", f, "TOPLEFT", 72, -66)

	feedView = CreateFrame("Frame", nil, panel)
	feedView:SetAllPoints(panel)
	kindBtn = UI.Dropdown(feedView, L.FEED_ALL, 140, function(self)
		local opts = {}
		for _, k in ipairs({ "level", "item", "kill" }) do opts[#opts + 1] = { value = k, label = L["FILTER_" .. k:upper()] } end
		UI.Choose(self, L.FEED_ALL, opts, function() return kind end, function(v) kind = v; UI.Refresh() end)
	end)
	kindBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -60)
	UI.Headers(feedView, f.Inset, 10, -4, { { key = "event", label = L.COL_EVENT, w = 640 },
		{ key = "when", label = L.COL_WHEN, w = 100, justify = "RIGHT" } })
	list = UI.List(feedView, "CachetedadFeedList", math.floor((INSET_H - 30) / FEED_ROW_H), buildRow, fillRow, FEED_ROW_H)
	list.frame:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", 4, -26)
	list.frame:SetPoint("BOTTOMRIGHT", f.Inset, "BOTTOMRIGHT", -4, 4)
	empty = UI.Text(feedView, "GameFontDisable", "CENTER", 600)
	empty:SetWordWrap(true)
	empty:SetPoint("TOP", f.Inset, "TOP", 0, -60)

	gridView = CreateFrame("Frame", nil, panel)
	gridView:SetAllPoints(panel)
	insetRef = f.Inset
	strip = buildStrip(gridView, f.Inset)
	grid = buildGrid(gridView)
	legend = buildLegend(gridView, f.Inset)
	UI.news = { list = list, kindBtn = kindBtn, counts = counts, empty = empty, grid = grid, modeBtns = chips.buttons,
		strip = strip, legend = legend, feedView = feedView, gridView = gridView, pitch = pitch,
		place = function(n, cols) placeGrid(insetRef, n, cols) end, fillCell = fillCell, latestSub = latestSub,
		layout = { insetH = INSET_H, rowsY = ROWS_Y, legendH = LEGEND_H, rows = GRID_ROWS } }
end

UI.AddPanel("news", L.TAB_NEWS, build, refresh)

ns.On("GET_ITEM_INFO_RECEIVED", function()
	if list and list.frame:IsVisible() then ns.Debounce("feed-items", 0.5, function() list:Refresh() end) end
end)

-- /kht novedades: open the tab.
ns.commands.novedades = function() UI.Open("news") end
ns.commands.news = ns.commands.novedades
