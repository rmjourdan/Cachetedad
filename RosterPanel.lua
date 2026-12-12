-- Members tab: the guild roster with what each one shared (spec, item level, professions, data
-- freshness, last seen), filters and sortable columns. Click opens the character page
-- (Character.lua), right click whispers.
local _, ns = ...
local L = ns.L
local UI, Roster = ns.UI, ns.Roster

local filter = { text = "", mode = "all", sort = "name", desc = false }
local list, counts, search, classBtn, specBtn, profBtn, modeBtns
local allRows = {}

local COLS = {
	{ key = "name", label = L.COL_CHAR, w = 165 },
	{ key = "rank", label = L.COL_RANK, w = 100 },
	{ key = "spec", label = L.COL_SPEC, w = 95 },
	{ key = "level", label = L.COL_LEVEL, w = 30, justify = "CENTER" },
	{ key = "ilvl", label = L.COL_ILVL, w = 42, justify = "CENTER" },
	{ key = "prof", label = L.COL_PROFS, w = 150 },
	{ key = "data", label = L.COL_DATA, w = 46, justify = "CENTER" },
	{ key = "seen", label = L.COL_SEEN, w = 100 },
}
local DAY = 86400
local DOT_GREEN, DOT_YELLOW, DOT_GRAY = "Interface\\COMMON\\Indicator-Green", "Interface\\COMMON\\Indicator-Yellow", "Interface\\COMMON\\Indicator-Gray"

local function freshDot(tex, at, now)
	if type(at) ~= "number" then tex:SetTexture(DOT_GRAY); tex:SetAlpha(0.35); return end
	local age = now - at
	tex:SetTexture(age < DAY and DOT_GREEN or age < 7 * DAY and DOT_YELLOW or DOT_GRAY)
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
	for mode, b in pairs(modeBtns) do
		if mode == filter.mode then b:LockHighlight() else b:UnlockHighlight() end
	end
	f.footer:SetText(L.CLICK_ROW)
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

local function rowTip(row)
	local d = row.item
	if not d then return end
	local now = ns.Now()
	local g = ns.GuildDB()
	local data = ns.Character.Data(g, d.key)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:AddDoubleLine(UI.Colored(d.display or d.key, d.class), d.ilvl and L.ILVL_N:format(("%.1f"):format(d.ilvl)) or "", 1, 1, 1, 1, 1, 1)
	GameTooltip:AddLine(ns.Character.Summary(d, data), 1, 1, 1)
	GameTooltip:AddLine(d.main and L.ALT_OF:format(d.mainName or "?") or (d.rank or ""), 0.6, 0.6, 0.6)
	if d.online and d.zone and d.zone ~= "" then GameTooltip:AddLine(L.ZONE_NOW:format(d.zone), 0.25, 1, 0.25) end
	if d.note and d.note ~= "" then GameTooltip:AddLine(L.NOTE_LINE:format(d.note), 0.8, 0.8, 0.8) end
	if not d.hasAddon then
		GameTooltip:AddLine(L.DATA_NO_ADDON, 0.6, 0.6, 0.6)
	else
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L.DATA_HEAD:upper(), 0.6, 0.6, 0.6)
		local function age(label, text, at)
			GameTooltip:AddDoubleLine(text and (label .. ": " .. text) or label, type(at) == "number" and UI.Ago(now - at) or L.DATA_NONE, 0.9, 0.9, 0.9, 0.7, 0.7, 0.7)
		end
		for _, l in ipairs(ns.Character.DataLines(g, d)) do age(l[1], l[2], l[3]) end
		age(L.DATA_INVENTORY, nil, d.fresh.i)
		age(L.DATA_BANK, nil, d.fresh.k)
		age(L.DATA_RECIPES, nil, d.fresh.r)
		if d.version then GameTooltip:AddLine(L.VERSION_LINE:format(d.version), 0.6, 0.6, 0.6) end
	end
	GameTooltip:AddLine(L.CLICK_ROW, 0.4, 0.8, 1)
	GameTooltip:Show()
end

local function buildRow(parent)
	local row = CreateFrame("Button", nil, parent)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	local x = 6
	local cells = {}
	for _, col in ipairs(COLS) do
		if col.key == "prof" then
			row.profs = {}
			for i = 1, 2 do
				local icon = row:CreateTexture(nil, "ARTWORK")
				icon:SetSize(14, 14)
				icon:SetPoint("LEFT", row, "LEFT", x + (i - 1) * 75, 0)
				local t = UI.Text(row, "GameFontHighlightSmall", "LEFT", 55)
				t:SetPoint("LEFT", icon, "RIGHT", 4, 0)
				row.profs[i] = { icon = icon, text = t }
			end
		elseif col.key == "data" then
			row.dots = {}
			for i = 1, 3 do
				local dot = row:CreateTexture(nil, "ARTWORK")
				dot:SetSize(10, 10)
				dot:SetPoint("LEFT", row, "LEFT", x + 6 + (i - 1) * 11, 0)
				row.dots[i] = dot
			end
		else
			local t = UI.Text(row, col.key == "name" and "GameFontNormalSmall" or "GameFontHighlightSmall", col.justify or "LEFT", col.w - 4)
			t:SetPoint("LEFT", row, "LEFT", x, 0)
			cells[col.key] = t
		end
		x = x + col.w
	end
	row.cells = cells
	row:SetScript("OnEnter", rowTip)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row:SetScript("OnClick", function(self, button)
		if not self.item then return end
		if button == "RightButton" then UI.Whisper(self.item.whisper); return end
		GameTooltip:Hide()
		ns.Character.Open(self.item.key, function() return list.data end)
	end)
	return row
end

local function fillRow(row, d)
	local now = ns.Now()
	local cells = row.cells
	local surname = d.surname ~= "" and (" |cff9d9d9d" .. d.surname .. "|r") or ""
	cells.name:SetText(UI.Colored(d.first, d.class) .. surname)
	cells.rank:SetText(d.main and L.ALT_OF:format(d.mainName or "?") or (d.rank or ""))
	cells.spec:SetText(d.spec or (d.hasAddon and "" or L.UNKNOWN))
	cells.level:SetText(d.level or "")
	cells.ilvl:SetText(d.ilvl and ("%.1f"):format(d.ilvl) or L.UNKNOWN)
	for i = 1, 2 do
		local p, slot = d.profs[i], row.profs[i]
		if p then
			slot.icon:SetTexture(p.ic or "Interface\\Icons\\INV_Misc_QuestionMark")
			slot.icon:Show()
			slot.text:SetText(p.r or L.UNKNOWN)
		else
			slot.icon:Hide()
			slot.text:SetText(i == 1 and not d.hasAddon and L.UNKNOWN or "")
		end
	end
	freshDot(row.dots[1], d.fresh.p, now)
	freshDot(row.dots[2], d.fresh.i, now)
	freshDot(row.dots[3], d.fresh.r, now)
	cells.seen:SetText(d.online and ("|cff40ff40" .. L.ONLINE .. "|r") or UI.Ago(d.seen))
end

local function build(panel, f)
	-- Everything of the list lives in one view, so the character page can take its place.
	local view = CreateFrame("Frame", nil, panel)
	view:SetAllPoints(panel)
	ns.Character.Build(panel, f, view)
	panel = view
	search = UI.SearchBox(panel, "CachetedadRosterSearch", 180, function(text)
		if text ~= filter.text then filter.text = text; changed() end
	end)
	search:SetPoint("TOPLEFT", f, "TOPLEFT", 70, -33)
	if search.Instructions then search.Instructions:SetText(L.ROSTER_SEARCH_HINT) end

	classBtn = UI.Button(panel, L.ALL_CLASSES, 125, function(self)
		UI.Choose(self, L.ALL_CLASSES, options("class"), function() return filter.class end, function(v)
			filter.class = v
			filter.className = nil
			for _, o in ipairs(options("class")) do if o.value == v then filter.className = o.label end end
			changed()
		end)
	end)
	classBtn:SetPoint("LEFT", search, "RIGHT", 10, 0)
	specBtn = UI.Button(panel, L.ALL_SPECS, 125, function(self)
		UI.Choose(self, L.ALL_SPECS, options("spec"), function() return filter.spec end, function(v) filter.spec = v; changed() end)
	end)
	specBtn:SetPoint("LEFT", classBtn, "RIGHT", 4, 0)
	profBtn = UI.Button(panel, L.ALL_PROFS, 140, function(self)
		UI.Choose(self, L.ALL_PROFS, options("prof"), function() return filter.prof end, function(v) filter.prof = v; changed() end)
	end)
	profBtn:SetPoint("LEFT", specBtn, "RIGHT", 4, 0)

	counts = UI.Text(panel, "GameFontNormalSmall", "LEFT")
	counts:SetPoint("TOPLEFT", f, "TOPLEFT", 72, -66)

	modeBtns = {}
	local prev
	for _, m in ipairs({ { "mains", L.MODE_MAINS }, { "online", L.MODE_ONLINE }, { "all", L.MODE_ALL } }) do
		local b = UI.Button(panel, m[2], 76, function() filter.mode = m[1]; changed() end)
		if prev then b:SetPoint("RIGHT", prev, "LEFT", -2, 0) else b:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -60) end
		modeBtns[m[1]] = b
		prev = b
	end

	-- Column headers: click sorts, a second click reverses.
	local x = 10
	for _, col in ipairs(COLS) do
		local h = CreateFrame("Button", nil, panel)
		h:SetSize(col.w, 18)
		h:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", x - 4, -4)
		h:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		local t = UI.Text(h, "GameFontNormalSmall", col.justify or "LEFT", col.w - 4)
		t:SetPoint("LEFT", h, "LEFT", 4, 0)
		t:SetText(col.label)
		h:SetScript("OnClick", function()
			if filter.sort == col.key then filter.desc = not filter.desc else filter.sort, filter.desc = col.key, false end
			UI.Refresh()
		end)
		x = x + col.w
	end

	local n = math.floor(360 / UI.ROW_H)   -- inset height (388) minus the header row
	list = UI.List(panel, "CachetedadRosterList", n, buildRow, fillRow)
	list.frame:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", 4, -24)
	list.frame:SetPoint("BOTTOMRIGHT", f.Inset, "BOTTOMRIGHT", -4, 4)
	UI.roster = { view = panel, search = search, classBtn = classBtn, specBtn = specBtn, profBtn = profBtn, modeBtns = modeBtns, list = list, filter = filter }
end

UI.AddPanel("roster", L.TAB_ROSTER, build, refresh)
