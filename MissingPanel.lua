-- "Missing recipes" tab: per profession, the recipes this character still lacks, grouped by what
-- they make, with where each one comes from, what it asks, whether the recipe can be traded and
-- who in the guild can already craft it or holds it. A search box narrows it down; with Polestar
-- installed, a row's Go button routes there through Polestar.Nav.API.
local _, ns = ...
local L = ns.L
local UI, Missing = ns.UI, ns.Missing

local list, srcBtn, hiddenBtn, status, empty, search, headers
local chips = {}
local query = ""
-- name (with the item icon in front), needs, source, where, trade, guild; then the Go button.
-- Guild gives its width to Where while nobody in the guild has any recipe of the visible list.
local COLS = { { key = "name", w = 190 }, { key = "info", w = 96 }, { key = "type", w = 58 },
	{ key = "where", w = 200 }, { key = "trade", w = 44 }, { key = "guild", w = 108 } }
local WHERE_W, GUILD_W, GO_X = 200, 108, 6 + 696
local layout = 0   -- bumped when the column widths change; rows re-place their cells then
local TYPE_LABEL = {
	trainer = L.SRC_TRAINER, vendor = L.SRC_VENDOR, quest = L.SRC_QUEST, drop = L.SRC_DROP,
	object = L.SRC_OBJECT, craft = L.SRC_CRAFT, other = L.SRC_OTHER, unknown = L.SRC_UNKNOWN,
}
-- Every colour reads on the striped and the hovered row: red and the greys stay above 0.69 lightness.
local RED, GREY, WHITE, DIM = "|cffff5a5a", "|cffb0b0b0", "|cffe6e6e6", "|cffc0c0c0"
local DASH, MARK = "|cff808080-|r", "|cffffd100*|r "   -- the mark leads, so a cut name keeps it
local TOGGLE_OPEN, TOGGLE_CLOSED = "Interface\\Buttons\\UI-MinusButton-Up", "Interface\\Buttons\\UI-PlusButton-Up"
local TRADE_YES, TRADE_NO = "Interface\\RaidFrame\\ReadyCheck-Ready", "Interface\\RaidFrame\\ReadyCheck-NotReady"
local BAR = "Interface\\TargetingFrame\\UI-StatusBar"

local fallback = {}
local function state()
	local c = ns.db and ns.me and ns.db.chars[ns.me.key]
	if not c then return fallback end
	c.missing = c.missing or {}
	c.missing.closed = c.missing.closed or {}
	return c.missing
end

local function itemName(id)
	local name = ns.Call(C_Item and C_Item.GetItemNameByID, id)
	if name == nil then name = ns.Call(_G.GetItemInfo, id) end
	return ns.Clean(name)
end

local function recipeName(e)
	return e.name or Missing.SpellName(e.s) or (e.i and itemName(e.i)) or (e.recipeItem and itemName(e.recipeItem))
end
local names = { item = itemName, spell = Missing.SpellName }

-- Item names, quality and bind types come back empty until the client has the item: ask for it,
-- and GET_ITEM_INFO_RECEIVED below fills the rows in. Once per item, so one that never loads
-- cannot keep the tab refreshing.
local asked = {}
local function wantItem(id)
	if id and not asked[id] and not itemName(id) then
		asked[id] = true
		ns.Call(C_Item and C_Item.RequestLoadItemDataByID, id)
	end
end

local function qualityHex(item)
	local q = item and select(3, ns.Call(_G.GetItemInfo, item))
	q = ns.Clean(q)
	if type(q) ~= "number" then return nil end
	local _, _, _, hex = ns.Call(C_Item and C_Item.GetItemQualityColor or _G.GetItemQualityColor, q)
	return type(hex) == "string" and hex or nil
end

local function icon(e)
	local id = e.i or e.recipeItem
	local tex = id and select(5, ns.Call(C_Item and C_Item.GetItemInfoInstant or _G.GetItemInfoInstant, id))
	if not tex then tex = ns.Call(C_Spell and C_Spell.GetSpellTexture, e.s) end
	return ns.Clean(tex) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function guildText(e)
	if #e.crafters > 0 then return L.CAN_CRAFT:format(UI.NameOf(e.crafters[1])) end
	if #e.holders > 0 then return L.HAS_RECIPE:format(UI.NameOf(e.holders[1])) end
	return ""
end

local function rankOf(prof)
	for _, p in ipairs(ns.Collect.Professions()) do if p.n == prof then return p end end
end

-- What it asks, coloured: red what this character does not meet yet, grey the hints.
local function infoText(e, rank)
	local parts = {}
	if e.hidden == "unavailable" and not e.why then parts[#parts + 1] = RED .. L.NOT_FOR_YOU .. "|r" end
	if e.reqSkill then
		parts[#parts + 1] = ((rank and rank >= e.reqSkill) and WHITE or RED) .. L.REQ_SKILL:format(e.reqSkill) .. "|r"
	elseif e.trivial then parts[#parts + 1] = GREY .. L.TRIVIAL_AT:format(e.trivial) .. "|r" end
	if e.why then parts[#parts + 1] = (e.available == false and RED or WHITE) .. e.why .. "|r" end
	return table.concat(parts, ", ")
end

local function changed()
	state().reset = true
	UI.Refresh()
end

---------------------------------------------------------------------------
-- Profession chips: icon, name, skill and a skill bar; the selected one has a gold border.
---------------------------------------------------------------------------
local function chip(panel, i)
	-- the name and the skill share the top line, the bar has the bottom one to itself
	local b = UI.Button(panel, "", 180, function(self)
		if self.prof then state().prof = self.prof; changed() end
	end)
	b:SetHeight(30)
	b:SetPoint("TOPLEFT", panel:GetParent(), "TOPLEFT", 70 + (i - 1) * 184, -30)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetSize(20, 20)
	b.icon:SetPoint("LEFT", b, "LEFT", 6, 0)
	b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	b.skill = UI.Text(b, "GameFontHighlightSmall", "RIGHT", 52)
	b.skill:SetPoint("TOPRIGHT", b, "TOPRIGHT", -8, -5)
	b.label = UI.Text(b, "GameFontNormalSmall", "LEFT", 180 - 30 - 8 - 52 - 4)
	b.label:SetPoint("TOPLEFT", b, "TOPLEFT", 30, -5)
	b.bar = CreateFrame("StatusBar", nil, b)
	b.bar:SetHeight(3)
	b.bar:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 30, 6)
	b.bar:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -8, 6)
	b.bar:SetStatusBarTexture(BAR)
	b.bar:SetStatusBarColor(0.1, 0.45, 0.95)
	b.bar:SetMinMaxValues(0, 1)
	local bg = b.bar:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b.bar)
	bg:SetColorTexture(0, 0, 0, 0.5)
	return b
end

local function fillChips(selected)
	local profs = Missing.Professions()
	for i, b in ipairs(chips) do
		local p = profs[i] and rankOf(profs[i])
		b:SetShown(profs[i] ~= nil or i == 1)
		b.prof = profs[i]
		b.label:SetText(profs[i] or L.NO_PROFESSION)
		b.icon:SetTexture(p and p.ic or "Interface\\Icons\\INV_Misc_QuestionMark")
		b.skill:SetText(p and ("%d/%d"):format(p.r or 0, p.m or 0) or "")
		b.bar:SetValue((p and p.r and p.m and p.m > 0) and p.r / p.m or 0)
		if profs[i] and profs[i] == selected then
			b:LockHighlight()
			UI.Box(b, 1, 0.82, 0)
			UI.missing.profBtn = b
		else
			b:UnlockHighlight()
			UI.Box(b)
		end
	end
	if not selected then UI.missing.profBtn = chips[1] end
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
local function refresh(_, f)
	local st = state()
	local profs = Missing.Professions()
	local valid = false
	for _, n in ipairs(profs) do if n == st.prof then valid = true end end
	if not valid then st.prof = profs[1] end
	fillChips(st.prof)
	local rows, from, pending = {}, nil, 0
	if st.prof then rows, from, pending = Missing.List(st.prof) end
	local total, variants, unavailable = 0, 0, 0
	for _, e in ipairs(rows) do
		if e.hidden == "variant" then variants = variants + 1
		elseif e.hidden == "unavailable" then unavailable = unavailable + 1
		else total = total + 1 end
	end
	-- source counts follow the search and hidden filters, not the source filter itself
	local found = Missing.Search(Missing.Filter(rows, nil, st.hidden), query, recipeName)
	st.counts = Missing.SourceCounts(found)
	local shown = Missing.Filter(found, st.source, true)
	Missing.Group(shown, names)
	Missing.Sort(shown, recipeName, st.sort, st.desc)
	local guild = false
	for _, e in ipairs(shown) do if e.crafters[1] or e.holders[1] then guild = true; break end end
	local gw = guild and GUILD_W or 0
	if COLS[6].w ~= gw then
		COLS[6].w, COLS[4].w = gw, WHERE_W + GUILD_W - gw
		headers.cols[6].w, headers.cols[4].w = COLS[6].w, COLS[4].w
		headers.Relayout()
		layout = layout + 1
	end
	local closed = st.prof and st.closed[st.prof] or {}
	list:SetData(Missing.Rows(shown, closed, query ~= ""), st.reset)
	st.reset = nil
	headers.Update()
	local n = st.source and st.counts[st.source] or #found
	srcBtn:SetText((st.source and TYPE_LABEL[st.source] or L.SRC_ALL) .. (" (%d)"):format(n or 0))
	hiddenBtn:SetText(st.hidden and L.HIDE_HIDDEN or L.SHOW_HIDDEN:format(variants + unavailable))
	if st.hidden then hiddenBtn:LockHighlight() else hiddenBtn:UnlockHighlight() end
	-- one short line; the detail waits in the status tooltip (UI.missing.statusLines)
	local text, lines, hidden = "", {}, variants + unavailable
	if not st.prof then text = L.NO_PROFESSION
	elseif from ~= nil then
		text = hidden > 0 and L.MISSING_SHORT_HIDDEN:format(total, hidden) or L.MISSING_SHORT:format(total)
		lines[#lines + 1] = L.MISSING_COUNT:format(total, from == "client" and L.FROM_CLIENT or L.FROM_POLESTAR)
		if hidden > 0 then lines[#lines + 1] = L.MISSING_HIDDEN:format(hidden, variants, unavailable) end
	end
	-- Polestar is read a few recipes at a time; the rest on the next refresh
	if pending > 0 then
		text = text .. "..."
		lines[#lines + 1] = L.POLESTAR_READING:format(pending)
		ns.Debounce("missing-polestar", 0.1, UI.Refresh)
	end
	if not Missing.Polestar() then lines[#lines + 1] = L.POLESTAR_HINT end
	if from ~= nil then lines[#lines + 1] = L.UNKNOWN_TIP end
	status:SetText(text)
	UI.missing.statusLines = lines
	local none = query ~= "" and L.MISSING_SEARCH_NONE or L.MISSING_NONE
	empty:SetText((st.prof and from == nil) and L.MISSING_NO_DATA or (#shown == 0 and from ~= nil) and none or "")
	f.footer:SetText(L.MISSING_FOOTER)
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function whisperFor(e)
	local key = e and (e.crafters[1] or e.holders[1])
	if not key then return end
	local row
	for _, r in ipairs(ns.Roster.Rows()) do if r.key == key then row = r end end
	UI.Whisper((row and row.whisper) or ns.members[key] or UI.NameOf(key))
end

local function buildRow(parent)
	local row = CreateFrame("Button", nil, parent)
	row:RegisterForClicks("LeftButtonUp")
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	-- a faint gold band marks group headers
	row.band = row:CreateTexture(nil, "BACKGROUND")
	row.band:SetAllPoints(row)
	row.band:SetColorTexture(1, 0.82, 0, 0.08)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(16, 16)
	row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.cells = {}
	for _, col in ipairs(COLS) do
		if col.key == "trade" then
			row.trade = row:CreateTexture(nil, "ARTWORK")
			row.trade:SetSize(14, 14)
		else
			row.cells[col.key] = UI.Text(row, col.key == "type" and "GameFontNormalSmall" or "GameFontHighlightSmall", "LEFT")
		end
	end
	row.toggle = row:CreateTexture(nil, "ARTWORK")
	row.toggle:SetSize(14, 14)
	row.toggle:SetPoint("LEFT", row, "LEFT", 6, 0)
	row.head = UI.Text(row, "GameFontNormal", "LEFT", 500)
	row.head:SetPoint("LEFT", row.toggle, "RIGHT", 6, 0)
	row.go = UI.Button(row, L.GO, 34, function(self)
		local e = self:GetParent().item
		if e and Missing.Travel(e, recipeName(e)) then UI.Sound("IG_MAINMENU_OPTION_CHECKBOX_ON") end
	end)
	row.go:SetHeight(16)
	row.go:SetPoint("LEFT", row, "LEFT", GO_X, 0)
	row:SetScript("OnClick", function(self)
		local r = self.item
		if not r then return end
		if r.kind == "group" then
			local st = state()
			st.closed[st.prof] = st.closed[st.prof] or {}
			st.closed[st.prof][r.id] = r.open or nil
			UI.Sound(r.open and "IG_MAINMENU_OPTION_CHECKBOX_OFF" or "IG_MAINMENU_OPTION_CHECKBOX_ON")
			UI.Refresh()
			return
		end
		whisperFor(r)
	end)
	row:SetScript("OnEnter", function(self)
		local e = self.item
		if not e or e.kind == "group" then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if e.recipeItem then GameTooltip:SetItemByID(e.recipeItem)
		elseif e.i then GameTooltip:SetItemByID(e.i)
		elseif GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(e.s) end
		-- the cells cut long text: the tooltip always has it whole
		if e.twin then GameTooltip:AddLine("* " .. L.TWIN, 1, 0.82, 0, true) end
		if e.hidden == "variant" then GameTooltip:AddLine("* " .. L.VARIANT, 1, 0.82, 0, true) end
		local prof = rankOf(state().prof or "")
		local info = infoText(e, prof and prof.r)
		if info ~= "" then GameTooltip:AddLine(L.COL_INFO .. ": " .. info, 1, 0.82, 0, true) end
		GameTooltip:AddLine(L.COL_WHERE .. ": " .. WHITE .. (e.where or "-") .. "|r", 1, 0.82, 0, true)
		for _, key in ipairs(e.crafters) do GameTooltip:AddLine(L.CAN_CRAFT:format(UI.NameOf(key)), 0.4, 1, 0.4) end
		for _, key in ipairs(e.holders) do GameTooltip:AddLine(L.HAS_RECIPE:format(UI.NameOf(key)), 0.4, 1, 0.4) end
		if e.crafters[1] or e.holders[1] then GameTooltip:AddLine(L.CLICK_WHISPER, 0.4, 0.8, 1) end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

-- Place the cells for the current column widths (a hidden column has w = 0).
local function placeCells(row)
	local x = 6
	for _, col in ipairs(COLS) do
		if col.key == "trade" then
			row.trade:ClearAllPoints()
			row.trade:SetPoint("LEFT", row, "LEFT", x + 12, 0)
		else
			local t, pad = row.cells[col.key], col.key == "name" and 20 or 0
			t:ClearAllPoints()
			t:SetPoint("LEFT", row, "LEFT", x + pad, 0)
			t:SetWidth(math.max(col.w - 4 - pad, 1))
		end
		x = x + col.w
	end
	row.layout = layout
end

local function fillRow(row, e)
	if row.layout ~= layout then placeCells(row) end
	local group = e.kind == "group"
	row.band:SetShown(group)
	row.toggle:SetShown(group)
	row.head:SetShown(group)
	row.icon:SetShown(not group)
	for _, col in ipairs(COLS) do
		if row.cells[col.key] then row.cells[col.key]:SetShown(not group and col.w > 0) end
	end
	if group then
		row.trade:Hide()
		row.go:Hide()
		row.toggle:SetTexture(e.open and TOGGLE_OPEN or TOGGLE_CLOSED)
		row.head:SetText(("%s %s(%d)|r"):format(e.label, GREY, e.count))
		return
	end
	local c = row.cells
	local name = recipeName(e) or ("|cff808080spell:" .. e.s .. "|r")
	local hex = e.learnable and qualityHex(e.i)
	c.name:SetText(((e.twin or e.hidden == "variant") and MARK or "")
		.. (e.learnable and (hex and ("|c" .. hex .. name .. "|r") or name) or (DIM .. name .. "|r")))
	row.icon:SetTexture(icon(e))
	row.icon:SetDesaturated(not e.learnable)
	local prof = rankOf(state().prof or "")
	c.info:SetText(infoText(e, prof and prof.r))
	c.type:SetText((e.type and e.type ~= "unknown" and TYPE_LABEL[e.type]) or DASH)
	c.where:SetText(e.where or DASH)
	row.trade:SetShown(e.tradeable ~= nil)
	row.trade:SetTexture(e.tradeable and TRADE_YES or TRADE_NO)
	c.guild:SetText(guildText(e))
	row.go:SetShown(Missing.CanTravel() and e.map ~= nil)
	wantItem(e.recipeItem)
	wantItem(e.i)
end

---------------------------------------------------------------------------
-- Build
---------------------------------------------------------------------------
local function build(panel, f)
	UI.missing = {}
	for i = 1, 2 do chips[i] = chip(panel, i) end   -- primary professions only (two at most)
	status = UI.Text(panel, "GameFontNormalSmall", "LEFT", 310)
	status:SetWordWrap(false)
	status:SetPoint("TOPLEFT", f, "TOPLEFT", 446, -40)
	local tip = CreateFrame("Frame", nil, panel)
	tip:SetAllPoints(status)
	tip:EnableMouse(true)
	tip:SetScript("OnEnter", function(self)
		local lines = UI.missing.statusLines
		if not lines or #lines == 0 then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
		for _, line in ipairs(lines) do GameTooltip:AddLine(line, 1, 1, 1, true) end
		GameTooltip:Show()
	end)
	tip:SetScript("OnLeave", function() GameTooltip:Hide() end)

	search = UI.SearchBox(panel, "CachetedadMissingSearch", 200, function(text)
		if text ~= query then query = text; changed() end
	end)
	search:SetPoint("TOPLEFT", f, "TOPLEFT", 76, -64)
	if search.Instructions then search.Instructions:SetText(L.MISSING_SEARCH_HINT) end
	srcBtn = UI.Dropdown(panel, L.SRC_ALL, 170, function(self)
		local st, opts = state(), {}
		for _, s in ipairs(Missing.SOURCES) do
			local n = st.counts and st.counts[s] or 0
			if n > 0 or st.source == s then opts[#opts + 1] = { value = s, label = ("%s (%d)"):format(TYPE_LABEL[s], n) } end
		end
		UI.Choose(self, L.SRC_ALL, opts, function() return state().source end, function(v) state().source = v; changed() end)
	end)
	srcBtn:SetPoint("LEFT", search, "RIGHT", 10, 0)
	hiddenBtn = UI.Button(panel, L.HIDE_HIDDEN, 140, function() state().hidden = not state().hidden or nil; changed() end)
	hiddenBtn:SetPoint("LEFT", srcBtn, "RIGHT", 4, 0)

	local labels = { name = L.COL_RECIPE, info = L.COL_INFO, type = L.COL_SOURCE, where = L.COL_WHERE, trade = L.COL_TRADE, guild = L.COL_GUILD }
	local cols = {}
	for i, col in ipairs(COLS) do cols[i] = { key = col.key, label = labels[col.key], w = col.w, sort = col.key ~= "trade" } end
	headers = UI.Headers(panel, f.Inset, 10, -4, cols, {
		get = function() return state().sort, state().desc end,
		set = function(key)
			local st = state()
			if st.sort == key then st.desc = not st.desc or nil else st.sort, st.desc = key, nil end
		end,
	})
	list = UI.List(panel, "CachetedadMissingList", math.floor(360 / UI.ROW_H), buildRow, fillRow)
	list.frame:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", 4, -24)
	list.frame:SetPoint("BOTTOMRIGHT", f.Inset, "BOTTOMRIGHT", -4, 4)
	empty = UI.Text(panel, "GameFontDisable", "CENTER", 600)
	empty:SetWordWrap(true)   -- "open the profession window once..." runs past one line in Spanish
	empty:SetPoint("TOP", f.Inset, "TOP", 0, -60)
	local m = UI.missing
	m.list, m.profBtn, m.chips, m.srcBtn, m.hiddenBtn, m.status, m.empty, m.search, m.headers =
		list, chips[1], chips, srcBtn, hiddenBtn, status, empty, search, headers
end

UI.AddPanel("missing", L.TAB_MISSING, build, refresh)

ns.On("GET_ITEM_INFO_RECEIVED", function()
	if list and list.frame:IsVisible() then ns.Debounce("missing-items", 0.5, UI.Refresh) end
end)

-- /kht faltan: open the tab.
ns.commands.faltan = function() UI.Open("missing") end
ns.commands.missing = ns.commands.faltan
