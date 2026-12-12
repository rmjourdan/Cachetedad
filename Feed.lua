-- "News" tab: the guild feed (level-ups, new epic items, boss kills, guild firsts) and two
-- achievement grids (levels 20-60 for the guild and each class, professions 150 / 225 / 300),
-- all derived from the records by Events.lua. A switch picks the view; the feed has a filter.
local _, ns = ...
local L = ns.L
local UI, Events = ns.UI, ns.Events

local view, kind = "feed", nil   -- view: "feed" | "levels" | "profs"; kind: feed filter
local list, kindBtn, counts, empty, grid, modeBtns
local KINDS = { level = { level = true, first = true }, item = { item = true }, kill = { kill = true } }
local ICONS = {
	level = "Interface\\Icons\\Spell_Holy_SurgeOfLight", first = "Interface\\Icons\\INV_Misc_Coin_01",
	firstProf = "Interface\\Icons\\INV_Misc_Coin_01", kill = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01",
	item = "Interface\\Icons\\INV_Misc_QuestionMark",
}
local MAX_FEED = 300
local GRID_ROWS, GRID_COLS = 14, 5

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

-- Everything the tab shows, computed together (the feed needs the grids for its firsts).
local function model()
	local g = ns.GuildDB()
	if not g then return nil end
	local now = ns.Now()
	local chars = Events.Chars(ns.Roster.Rows(), g.recs)
	local lv, pm, feed = Events.Facts(g.recs, chars, now)
	local names, lines = {}, {}
	local groups = ns.Professions.Build(ns.Roster.Rows(), g.recs, {}, {})
	for _, kindName in ipairs(ns.Professions.KINDS) do
		for _, e in ipairs(groups[kindName]) do
			if e.id and not names[e.id] then names[e.id] = e.name; lines[#lines + 1] = e.id end
		end
	end
	for _, p in ipairs(ns.Collect.Professions()) do if p.id then names[p.id] = p.n end end
	local levels = Events.LevelGrid(chars, lv)
	local profs = Events.ProfGrid(chars, pm, lines)
	return { now = now, chars = chars, levels = levels, profs = profs, profNames = names, feed = Events.Feed(feed, levels, profs) }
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
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(16, 16)
	row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.text = UI.Text(row, "GameFontHighlightSmall", "LEFT", 600)
	row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
	row.time = UI.Text(row, "GameFontHighlightSmall", "RIGHT", 90)
	row.time:SetTextColor(0.69, 0.69, 0.69)   -- readable on the striped and the hovered row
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
	row.icon:SetTexture(icon)
	row.text:SetText(lineText(e))
	row.time:SetText(when(e.at, current.now))
end

---------------------------------------------------------------------------
-- Achievement grid: one row per guild / class or profession, one cell per milestone
---------------------------------------------------------------------------
local function buildGrid(panel, f)
	local g = { rows = {}, heads = {} }
	for c = 1, GRID_COLS do
		local h = UI.Text(panel, "GameFontNormalSmall", "LEFT", 118)
		g.heads[c] = h
	end
	for r = 1, GRID_ROWS do
		local row = { cells = {} }
		row.label = UI.Text(panel, "GameFontNormal", "LEFT", 112)
		row.label:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", 10, -30 - (r - 1) * 25)
		for c = 1, GRID_COLS do
			local cell = CreateFrame("Frame", nil, panel)
			cell:SetHeight(22)
			cell.bg = cell:CreateTexture(nil, "BACKGROUND")
			cell.bg:SetAllPoints(cell)
			cell.bg:SetColorTexture(0, 0, 0, 0.35)
			cell.edge = cell:CreateTexture(nil, "ARTWORK")
			cell.edge:SetWidth(2)
			cell.edge:SetPoint("TOPLEFT", cell, "TOPLEFT", 0, 0)
			cell.edge:SetPoint("BOTTOMLEFT", cell, "BOTTOMLEFT", 0, 0)
			cell.edge:SetColorTexture(1, 0.82, 0, 0.9)
			cell.name = UI.Text(cell, "GameFontHighlightSmall", "LEFT")
			cell.name:SetPoint("TOPLEFT", cell, "TOPLEFT", 6, -1)
			cell.name:SetPoint("RIGHT", cell, "RIGHT", -4, 0)
			cell.sub = UI.Text(cell, "GameFontHighlightSmall", "LEFT")
			cell.sub:SetTextColor(0.69, 0.69, 0.69)
			cell.sub:SetPoint("BOTTOMLEFT", cell, "BOTTOMLEFT", 6, 1)
			cell.sub:SetPoint("RIGHT", cell, "RIGHT", -4, 0)
			-- a long name is cut by the cell: the tooltip has it whole
			cell:EnableMouse(true)
			cell:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:AddLine(self.name.text or self.name:GetText() or "", 1, 1, 1)
				local sub = self.sub.text or self.sub:GetText()
				if sub and sub ~= "" then GameTooltip:AddLine(sub, 0.69, 0.69, 0.69) end
				GameTooltip:Show()
			end)
			cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
			row.cells[c] = cell
		end
		g.rows[r] = row
	end
	return g
end

local function placeGrid(f, cols)
	local x0, w = 128, math.floor((790 - 140 - 26) / cols)
	for c = 1, GRID_COLS do
		local h = grid.heads[c]
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", x0 + (c - 1) * w + 6, -8)
		h:SetShown(c <= cols)
		for r, row in ipairs(grid.rows) do
			local cell = row.cells[c]
			cell:ClearAllPoints()
			cell:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", x0 + (c - 1) * w, -26 - (r - 1) * 25)
			cell:SetWidth(w - 4)
		end
	end
end

local function fillCell(cell, state, m)
	cell.edge:SetShown(state.state == "first")
	if state.state == "first" then
		cell.name:SetText(who(m.chars, state.key))
		cell.sub:SetText(when(state.at, m.now))
	elseif state.state == "reached" then
		cell.name:SetText(L.ACH_REACHED)
		cell.sub:SetText("")
	elseif state.state == "lead" then
		cell.name:SetText(who(m.chars, state.key))
		cell.sub:SetText(L.ACH_LEADS:format(state.v))
	else
		cell.name:SetText("|cff808080-|r")
		cell.sub:SetText("")
	end
end

local function fillGrid(f, m)
	local rows, steps, label
	if view == "levels" then
		rows, steps = m.levels, Events.LEVELS
		label = function(r) return r.class and UI.Colored(className(r.class), r.class) or L.ACH_GUILD end
	else
		rows, steps = m.profs, Events.PROF_STEPS
		label = function(r) return m.profNames[r.line] or ("#" .. r.line) end
	end
	placeGrid(f, #steps)
	for c = 1, GRID_COLS do
		grid.heads[c]:SetText(steps[c] and (view == "levels" and L.LEVEL_N:format(steps[c]) or tostring(steps[c])) or "")
	end
	local reached, open = 0, 0
	for i, row in ipairs(grid.rows) do
		local r = rows[i]
		row.label:SetShown(r ~= nil)
		row.label:SetText(r and label(r) or "")
		for c, cell in ipairs(row.cells) do
			local st = r and c <= #steps and r.cells[c]
			cell:SetShown(st and true or false)
			if st then
				fillCell(cell, st, m)
				if st.state == "first" or st.state == "reached" then reached = reached + 1 else open = open + 1 end
			end
		end
	end
	return reached, open
end

---------------------------------------------------------------------------
-- Tab
---------------------------------------------------------------------------
local function refresh(_, f)
	local m = model()
	if not m then return end
	current = m
	for k, b in pairs(modeBtns) do if k == view then b:LockHighlight() else b:UnlockHighlight() end end
	local isFeed = view == "feed"
	list.frame:SetShown(isFeed)
	kindBtn:SetShown(isFeed)
	for _, h in ipairs(grid.heads) do h:SetShown(not isFeed) end
	for _, row in ipairs(grid.rows) do
		row.label:SetShown(not isFeed)
		for _, cell in ipairs(row.cells) do cell:SetShown(not isFeed) end
	end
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
		local reached, open = fillGrid(f, m)
		counts:SetText(L.ACH_COUNTS:format(reached, open))
		empty:SetText("")
	end
	f.footer:SetText(L.FEED_FOOTER)
end

local function build(panel, f)
	modeBtns = {}
	local prev
	for _, mode in ipairs({ { "feed", L.NEWS_FEED }, { "levels", L.NEWS_LEVELS }, { "profs", L.NEWS_PROFS } }) do
		local b = UI.Button(panel, mode[2], 150, function() view = mode[1]; UI.Refresh() end)
		if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", f, "TOPLEFT", 70, -32) end
		modeBtns[mode[1]] = b
		prev = b
	end
	kindBtn = UI.Dropdown(panel, L.FEED_ALL, 140, function(self)
		local opts = {}
		for _, k in ipairs({ "level", "item", "kill" }) do opts[#opts + 1] = { value = k, label = L["FILTER_" .. k:upper()] } end
		UI.Choose(self, L.FEED_ALL, opts, function() return kind end, function(v) kind = v; UI.Refresh() end)
	end)
	kindBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -60)
	counts = UI.Text(panel, "GameFontNormalSmall", "LEFT", 400)
	counts:SetPoint("TOPLEFT", f, "TOPLEFT", 72, -66)
	list = UI.List(panel, "CachetedadFeedList", math.floor(380 / UI.ROW_H), buildRow, fillRow)
	list.frame:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", 4, -4)
	list.frame:SetPoint("BOTTOMRIGHT", f.Inset, "BOTTOMRIGHT", -4, 4)
	grid = buildGrid(panel, f)
	empty = UI.Text(panel, "GameFontDisable", "CENTER", 600)
	empty:SetWordWrap(true)
	empty:SetPoint("TOP", f.Inset, "TOP", 0, -60)
	UI.news = { list = list, kindBtn = kindBtn, counts = counts, empty = empty, grid = grid, modeBtns = modeBtns }
end

UI.AddPanel("news", L.TAB_NEWS, build, refresh)

ns.On("GET_ITEM_INFO_RECEIVED", function()
	if list and list.frame:IsVisible() then ns.Debounce("feed-items", 0.5, function() list:Refresh() end) end
end)

-- /kht novedades: open the tab.
ns.commands.novedades = function() UI.Open("news") end
ns.commands.news = ns.commands.novedades
