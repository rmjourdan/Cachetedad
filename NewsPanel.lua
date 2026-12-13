-- "News" tab: the guild feed (level-ups, new epic items, boss kills, guild firsts) and two
-- achievement grids (levels 20-60 for the guild and each class, professions 150 / 225 / 300),
-- all derived from the records by Events.lua. A switch picks the view; the feed has a filter.
-- Composition only: pieces from Widgets.lua, colours and art from Theme.lua.
local _, ns = ...
local L = ns.L
local UI, Events, F, Theme = ns.UI, ns.Events, ns.Widgets, ns.Theme
local ART, SIZE = Theme.ART, Theme.SIZE

local view, kind = "feed", nil   -- view: "feed" | "levels" | "profs"; kind: feed filter
local list, kindBtn, counts, empty, grid, chips, feedView, gridView, strip, legend, insetRef
local KINDS = { level = { level = true, first = true }, item = { item = true }, kill = { kill = true } }
local ICONS = { level = ART.feedLevel, first = ART.feedFirst, firstProf = ART.feedFirst, kill = ART.feedKill, item = ART.unknown }
local MAX_FEED = 300
local GRID_ROWS, GRID_COLS = 14, 5

-- Layout inside the body: 780 wide; 388 tall for the feed (its strip has two lines: the count and
-- the filter), 428 for the grids (one line: the view switch).
local INSET_W = SIZE.windowW - SIZE.bodyLeft + SIZE.bodyRight
local INSET_H = SIZE.windowH + F.BodyTop(2) - SIZE.bodyBottom
local GRID_H = SIZE.windowH + F.BodyTop(1) - SIZE.bodyBottom
local STRIP_H, HEADS_Y, ROWS_Y, LEGEND_H = 40, -54, -72, 24
local LABEL_W = 152

-- Row pitch for n grid rows: as tall as the room allows (taller rows on a small guild), 20 to 32.
local function pitch(n)
	local room = GRID_H + ROWS_Y - LEGEND_H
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
	return Theme.PaintClass(first, c and c.class)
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
	return "|c" .. (Theme.QualityHex(type(q) == "number" and q or 4) or Theme.EPIC_HEX) .. (name or ("item:" .. id)) .. "|r"
end

local current
local function lineText(e)
	local m = current
	local name = who(m.chars, e.key)
	if e.kind == "level" then return L.FEED_LEVEL:format(name, e.v) end
	if e.kind == "item" then return L.FEED_ITEM:format(name, itemText(e.v)) end
	if e.kind == "kill" then return L.FEED_KILL:format(name, e.x or ("#" .. e.v)) end
	if e.kind == "firstProf" then return L.FEED_FIRST_PROF:format(m.profNames[e.line] or ("#" .. e.line), e.v, name) end
	if e.class then return L.FEED_FIRST_CLASS:format(Theme.PaintClass(className(e.class), e.class), e.v, name) end
	return L.FEED_FIRST_GUILD:format(e.v, name)
end

-- One row: type icon · class icon · what happened · when.
local function buildRow(parent)
	local row = F.Row(parent)
	row.icon = F.RowIcon(row, SIZE.rowIcon, SIZE.pad)
	row.class = F.NewIcon(row, SIZE.classIcon)
	row.class:SetPoint("LEFT", row.icon, "RIGHT", SIZE.pad, 0)
	row.text = F.Text(row, "data", "LEFT", 560)
	row.text:SetPoint("LEFT", row.class, "RIGHT", SIZE.pad, 0)
	row.time = F.Text(row, "data", "RIGHT", 90)
	F.Tint(row.time, "dim")
	row.time:SetPoint("RIGHT", row, "RIGHT", -SIZE.pad, 0)
	F.HoverTip(row, function(self)
		local e = self.item
		if not (e and e.kind == "item") then return false end
		GameTooltip:SetItemByID(e.v)
	end)
	return row
end

local function fillRow(row, e)
	local icon = ICONS[e.kind]
	if e.kind == "item" then icon = select(5, ns.Call(C_Item and C_Item.GetItemInfoInstant or _G.GetItemInfoInstant, e.v)) or icon end
	F.Icon(row.icon, icon)
	local c = current.chars[e.key]
	F.ClassIcon(row.class, c and c.class)
	row.text:SetText(lineText(e))
	row.time:SetText(when(e.at, current.now))
end

---------------------------------------------------------------------------
-- Achievement grid: one row per guild / class or profession, one framed cell per milestone
---------------------------------------------------------------------------
local function cellTooltip(self)
	F.TipLine(self.name.text or self.name:GetText() or "", "text")
	local sub = self.sub.text or self.sub:GetText()
	if sub and sub ~= "" then F.TipLine(sub, "dim") end
	if self.progress then F.TipLine(self.progress, "hint") end
end

local function buildGrid(parent)
	local g = { rows = {}, heads = {} }
	for c = 1, GRID_COLS do g.heads[c] = F.Text(parent, "label", "LEFT", 110) end
	for r = 1, GRID_ROWS do
		local row = { cells = {} }
		row.band = parent:CreateTexture(nil, "BACKGROUND")   -- every other grid row a shade lighter
		Theme.OnRepaint(function() row.band:SetColorTexture(Theme.RGBA("stripe")) end)
		row.band:SetAlpha(r % 2 == 1 and 1 or 0)
		row.icon = F.NewIcon(parent, 18)
		row.label = F.Text(parent, "head", "LEFT", LABEL_W - 36)
		for c = 1, GRID_COLS do
			local cell = F.Box(parent)
			cell.mark = F.NewIcon(cell, SIZE.mark)
			cell.mark:SetPoint("LEFT", cell, "LEFT", SIZE.pad, 0)
			cell.name = F.Text(cell, "data", "LEFT")
			cell.sub = F.Text(cell, "data", "LEFT")
			F.Tint(cell.sub, "dim")
			cell.bar = F.Bar(cell, 24, 4, nil, "rimQuiet")   -- beside "leads at", so it never covers a line; a visible track
			cell.bar:SetPoint("LEFT", cell.sub, "RIGHT", SIZE.gap, 0)
			-- a long name is cut by the cell: the tooltip has it whole
			F.HoverTip(cell, cellTooltip)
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
	-- a leader's or a first's two lines only when both fit inside the cell's rim (3 px a side):
	-- two lines of the data font (its size, scaled), 1 px apart
	local _, size = Theme.Font("data"):GetFont()
	grid.pitch, grid.twoLines = p, p - 3 >= 2 * (size or 10) + 7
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
	local mark = state.state == "first" and ART.first or state.state == "reached" and ART.reached or nil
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
	if grid.twoLines and hasSub then   -- two lines centred on the cell's middle
		cell.name:SetPoint("BOTTOMLEFT", cell, "LEFT", x, 1)
		cell.name:SetWidth(math.max(w - x - 5, 1))
		cell.sub:SetPoint("TOPLEFT", cell.name, "BOTTOMLEFT", 0, -1)
		cell.sub:SetJustifyH("LEFT")
	else   -- one line: centred, the sub (if any) right-aligned before the bar
		cell.name:SetPoint("LEFT", cell, "LEFT", x, 1)
		cell.name:SetWidth(math.max(w - x - 5 - (hasSub and (subW + 4 + barRoom) or 0), 1))
		cell.sub:SetPoint("RIGHT", cell, "RIGHT", -5 - barRoom, 1)
		cell.sub:SetJustifyH("RIGHT")
	end
	F.Tint(cell.name, "text")
	cell.progress = nil
	cell.bar:Hide()
	if state.state == "first" then
		F.SetSurface(cell, "first")
		cell.name:SetText(who(m.chars, state.key))
		cell.sub:SetText(when(state.at, m.now))
	elseif state.state == "lead" then
		F.SetSurface(cell, "plain")
		cell.name:SetText(who(m.chars, state.key))
		cell.sub:SetText(L.ACH_LEADS:format(state.v))
		cell.progress = ("%d / %d"):format(state.v, n)
		cell.bar:SetValue(math.min(1, state.v / n))
		cell.bar:Show()
	else
		F.SetSurface(cell, "quiet")
		F.Tint(cell.name, "quiet")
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
			if r.class then F.ClassIcon(row.icon, r.class) else F.Icon(row.icon, ART.guild) end
			row.label:SetText(r.class and Theme.PaintClass(className(r.class), r.class) or L.ACH_GUILD)
		elseif shown then
			F.Icon(row.icon, m.profIcons[r.line])
			row.label:SetText(m.profNames[r.line] or Theme.Paint("#" .. r.line, "quiet"))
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
	local s = F.Box(parent)
	s:SetPoint("TOPLEFT", inset, "TOPLEFT", 6, -6)
	s:SetPoint("TOPRIGHT", inset, "TOPRIGHT", -6, -6)
	s:SetHeight(STRIP_H)
	s.stats = {}
	for i, label in ipairs({ L.ACH_STAT_FIRSTS, L.ACH_STAT_REACHED, L.ACH_STAT_OPEN }) do
		local v = F.Text(s, "number", "RIGHT", 30)
		v:SetPoint("LEFT", s, "LEFT", 8 + (i - 1) * 104, 0)
		local t = F.Text(s, "caption", "LEFT", 64)
		t:SetPoint("LEFT", v, "RIGHT", 5, 0)
		t:SetText(label)
		s.stats[i] = { value = v, label = t }
	end
	F.Tint(s.stats[1].value, "accent")   -- firsts: the accent, as a first's cell
	s.latestLabel = F.Text(s, "caption", "LEFT", 52)
	s.latestLabel:SetPoint("LEFT", s, "LEFT", 322, 0)
	s.latestLabel:SetText(L.ACH_LATEST)
	s.none = F.Text(s, "caption", "LEFT", 300)
	s.none:SetPoint("LEFT", s.latestLabel, "RIGHT", 6, 0)
	s.none:SetText(L.ACH_LATEST_NONE)
	s.latest = {}
	for i = 1, 3 do
		local e = {}
		e.icon = F.NewIcon(s, SIZE.stripIcon)
		e.icon:SetPoint("LEFT", s, "LEFT", 378 + (i - 1) * 130, 0)
		e.name = F.Text(s, "data", "LEFT", 104)
		e.name:SetPoint("TOPLEFT", e.icon, "TOPRIGHT", 4, 1)
		e.sub = F.Text(s, "data", "LEFT", 104)
		F.Tint(e.sub, "dim")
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
				F.ClassIcon(slot.icon, c and c.class)
			else
				F.Icon(slot.icon, m.profIcons[e.line])   -- the icon names the profession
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
			key = F.Text(parent, "data", "CENTER", 12)
			key:SetText("-")
			F.Tint(key, "quiet")
		elseif i == 3 then
			key = F.Bar(parent, 14, 4, nil, "rimQuiet")
			key:SetValue(0.6)
		else
			key = F.NewIcon(parent, SIZE.mark)
			key:SetTexture(i == 1 and ART.first or ART.reached)
			if i == 2 then key:SetAlpha(0.6) end
		end
		-- every key centred on one line, so the texts beside them share a baseline whatever the
		-- key's height (a 4 px bar, a 12 px icon)
		key:SetPoint("LEFT", inset, "BOTTOMLEFT", x, 14)
		local t = F.Text(parent, "data", "LEFT", 150)
		F.Tint(t, "dim")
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
	local top, body = f.strip, f.Inset   -- the window's filter strip (strip is the summary strip)
	-- strip line 1: Feed / Level firsts / Profession firsts; line 2: the count and the feed filter
	chips = F.Chips(panel, { { "feed", L.NEWS_FEED }, { "levels", L.NEWS_LEVELS }, { "profs", L.NEWS_PROFS } }, 150,
		function(key) view = key; UI.Sound("IG_MAINMENU_OPTION_CHECKBOX_ON"); UI.Refresh() end)
	F.InStrip(chips.first, top, 1, 0)
	F.LabelAbove(chips.first, L.LABEL_VIEW)
	counts = F.Text(panel, "label", "LEFT", 400)
	F.InStripText(counts, top, 2, 2)

	feedView = CreateFrame("Frame", nil, panel)
	feedView:SetAllPoints(panel)
	kindBtn = F.Dropdown(feedView, L.FEED_ALL, 140, function(self)
		local opts = {}
		for _, k in ipairs({ "level", "item", "kill" }) do opts[#opts + 1] = { value = k, label = L["FILTER_" .. k:upper()] } end
		F.Choose(self, L.FEED_ALL, opts, function() return kind end, function(v) kind = v; UI.Refresh() end)
	end)
	F.InStrip(kindBtn, top, 2, 0, true)
	F.LabelAbove(kindBtn, L.LABEL_FILTER)
	F.Headers(feedView, body, 10, -4, { { key = "event", label = L.COL_EVENT, w = 640 },
		{ key = "when", label = L.COL_WHEN, w = 100, justify = "RIGHT" } })
	list = F.List(feedView, "CachetedadFeedList", F.RowsIn(INSET_H - 30), buildRow, fillRow)
	list.frame:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.gap, SIZE.listTop)
	list.frame:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SIZE.gap, SIZE.gap)
	empty = F.Empty(feedView, body)

	gridView = CreateFrame("Frame", nil, panel)
	gridView:SetAllPoints(panel)
	insetRef = body
	strip = buildStrip(gridView, body)
	grid = buildGrid(gridView)
	legend = buildLegend(gridView, body)
	UI.news = { list = list, kindBtn = kindBtn, counts = counts, empty = empty, grid = grid, modeBtns = chips.buttons,
		strip = strip, legend = legend, feedView = feedView, gridView = gridView, pitch = pitch,
		place = function(n, cols) placeGrid(insetRef, n, cols) end, fillCell = fillCell, latestSub = latestSub,
		layout = { insetH = GRID_H, rowsY = ROWS_Y, legendH = LEGEND_H, rows = GRID_ROWS } }
end

-- The feed uses both strip lines (count, filter); the grids only the view switch.
UI.AddPanel("news", L.TAB_NEWS, build, refresh, function() return view == "feed" and 2 or 1 end)

ns.On("GET_ITEM_INFO_RECEIVED", function()
	if list and list.frame:IsVisible() then ns.Debounce("feed-items", 0.5, function() list:Refresh() end) end
end)

-- /kht novedades: open the tab.
ns.commands.novedades = function() UI.Open("news") end
ns.commands.news = ns.commands.novedades
