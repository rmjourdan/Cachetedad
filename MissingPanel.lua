-- "Missing recipes" tab: per profession, the recipes this character still lacks, grouped by what
-- they make, with where each one comes from, what it asks, whether the recipe can be traded and
-- who in the guild can already craft it or holds it. A search box narrows it down; with Polestar
-- installed, a row's Go button routes there through Polestar.Nav.API. Composition only: pieces
-- from Widgets.lua, colours and art from Theme.lua.
local _, ns = ...
local L = ns.L
local UI, Missing, F, Theme = ns.UI, ns.Missing, ns.Widgets, ns.Theme
local ART, SIZE = Theme.ART, Theme.SIZE

local list, srcBtn, hiddenBtn, status, empty, search, headers
local chips = {}
local query = ""
-- name (with the item icon in front), needs, source, where, trade, guild; then the Go button.
-- Guild gives its width to Where while nobody in the guild has any recipe of the visible list.
local COLS = { { key = "name", w = 190 }, { key = "info", w = 96 }, { key = "type", w = 58 },
	{ key = "where", w = 200 }, { key = "trade", w = 44 }, { key = "guild", w = 108 } }
local WHERE_W, GUILD_W, GO_X = 200, 108, 6 + 696
local CHIP_W = 180
local layout = 0   -- bumped when the column widths change; rows re-place their cells then
local TYPE_LABEL = {
	trainer = L.SRC_TRAINER, vendor = L.SRC_VENDOR, quest = L.SRC_QUEST, drop = L.SRC_DROP,
	object = L.SRC_OBJECT, craft = L.SRC_CRAFT, other = L.SRC_OTHER, unknown = L.SRC_UNKNOWN,
}
local MARK = Theme.Paint("*", "dim") .. " "   -- the mark leads, so a cut name keeps it; the accent is only for what is selected

-- before the character is known (no roster yet) the view still needs the saved state's shape
local fallback = { closed = {} }
local function state()
	local c = ns.db and ns.me and ns.db.chars[ns.me.key]
	if type(c) ~= "table" then return fallback end
	local m = ns.TableIn(c, "missing")   -- a saved branch of another type starts over
	ns.TableIn(m, "closed")
	return m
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
	return Theme.QualityHex(ns.Clean(q))
end

local function icon(e)
	local id = e.i or e.recipeItem
	local tex = id and select(5, ns.Call(C_Item and C_Item.GetItemInfoInstant or _G.GetItemInfoInstant, id))
	if not tex then tex = ns.Call(C_Spell and C_Spell.GetSpellTexture, e.s) end
	return ns.Clean(tex) or ART.unknown
end

local function guildText(e)
	if #e.crafters > 0 then return L.CAN_CRAFT:format(UI.NameOf(e.crafters[1])) end
	if #e.holders > 0 then return L.HAS_RECIPE:format(UI.NameOf(e.holders[1])) end
	return ""
end

local function rankOf(prof)
	for _, p in ipairs(ns.Collect.Professions()) do if p.n == prof then return p end end
end

-- What it asks, coloured: red what this character does not meet yet, grey the hints. The skill it
-- needs comes from Polestar's recipe item; without one it is not known (the quiet "?"), and the
-- client's grey level, when there is one, follows as a hint: it is not a requirement.
local function infoText(e, rank)
	local parts = {}
	if e.hidden == "unavailable" and not e.why then parts[#parts + 1] = Theme.Paint(L.NOT_FOR_YOU, "bad") end
	if e.reqSkill then
		parts[#parts + 1] = Theme.Paint(L.REQ_SKILL:format(e.reqSkill), (rank and rank >= e.reqSkill) and "soft" or "bad")
	else
		parts[#parts + 1] = F.Unknown()
		if e.trivial then parts[#parts + 1] = Theme.Paint(L.TRIVIAL_AT:format(e.trivial), "dim") end
	end
	if e.why then parts[#parts + 1] = Theme.Paint(e.why, e.available == false and "bad" or "soft") end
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
	local b = F.MeterChip(panel, CHIP_W, function(self)
		if self.prof then state().prof = self.prof; changed() end
	end)
	F.InStrip(b, panel.strip, 1, (i - 1) * (CHIP_W + SIZE.gap))
	return b
end

local function fillChips(selected)
	local profs = Missing.Professions()
	for i, b in ipairs(chips) do
		local p = profs[i] and rankOf(profs[i])
		b:SetShown(profs[i] ~= nil or i == 1)
		b.prof = profs[i]
		b:SetData(p and p.ic, profs[i] or L.NO_PROFESSION, p and ("%d/%d"):format(p.r or 0, p.m or 0) or "",
			(p and p.r and p.m and p.m > 0) and p.r / p.m or 0)
		local on = profs[i] ~= nil and profs[i] == selected
		F.Select(b, on)
		if on then UI.missing.profBtn = b end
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
	local closed = st.prof and type(st.closed[st.prof]) == "table" and st.closed[st.prof] or {}
	list:SetData(Missing.Rows(shown, closed, query ~= ""), st.reset)
	st.reset = nil
	headers.Update()
	local n = (st.source and (st.counts[st.source] or 0)) or #found   -- a source with no match left: 0
	srcBtn:SetText((st.source and TYPE_LABEL[st.source] or L.SRC_ALL) .. (" (%d)"):format(n or 0))
	hiddenBtn:SetText(st.hidden and L.HIDE_HIDDEN or L.SHOW_HIDDEN:format(variants + unavailable))
	hiddenBtn:SetOn(st.hidden)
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

-- The recipe's tooltip, then what the cells may have cut, then who in the guild can help.
local function recipeTip(self)
	local e = self.item
	if not e or e.kind == "group" then return false end
	if e.recipeItem then GameTooltip:SetItemByID(e.recipeItem)
	elseif e.i then GameTooltip:SetItemByID(e.i)
	elseif GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(e.s) end
	if e.twin then F.TipLine("* " .. L.TWIN, "accent", true) end
	if e.hidden == "variant" then F.TipLine("* " .. L.VARIANT, "accent", true) end
	local prof = rankOf(state().prof or "")
	local info = infoText(e, prof and prof.r)
	if info ~= "" then F.TipLine(L.COL_INFO .. ": " .. info, "accent", true) end
	F.TipLine(L.COL_WHERE .. ": " .. (e.where and Theme.Paint(e.where, "soft") or F.Unknown()), "accent", true)
	for _, key in ipairs(e.crafters) do F.TipLine(L.CAN_CRAFT:format(UI.NameOf(key)), "good") end
	for _, key in ipairs(e.holders) do F.TipLine(L.HAS_RECIPE:format(UI.NameOf(key)), "good") end
	if e.crafters[1] or e.holders[1] then F.TipLine(L.CLICK_WHISPER, "hint") end
end

-- One row: item icon · recipe name · needs · source · where · trade mark · guild · Go.
local function buildRow(parent)
	local row = F.Row(parent)
	F.GroupParts(row, 500)
	row.icon = F.RowIcon(row, SIZE.rowIcon, SIZE.gap)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.cells = {}
	for _, col in ipairs(COLS) do
		if col.key == "trade" then
			row.trade = F.NewIcon(row, 14)
			row.tradeUnknown = F.Text(row, "data", "LEFT", 14)
			row.tradeUnknown:SetText(F.Unknown())
		else
			row.cells[col.key] = F.Text(row, col.key == "type" and "label" or "data", "LEFT")
		end
	end
	row.go = F.Button(row, L.GO, 34, function(self)
		local e = self:GetParent().item
		if e and Missing.Travel(e, recipeName(e)) then UI.Sound("IG_MAINMENU_OPTION_CHECKBOX_ON") end
	end, 16)
	row.go:SetPoint("LEFT", row, "LEFT", GO_X, 0)
	row:SetScript("OnClick", function(self)
		local r = self.item
		if not r then return end
		if r.kind == "group" then
			local st = state()
			ns.TableIn(st.closed, st.prof)[r.id] = r.open or nil
			UI.Sound(r.open and "IG_MAINMENU_OPTION_CHECKBOX_OFF" or "IG_MAINMENU_OPTION_CHECKBOX_ON")
			UI.Refresh()
			return
		end
		whisperFor(r)
	end)
	F.HoverTip(row, recipeTip)
	return row
end

-- Place the cells for the current column widths (a hidden column has w = 0).
local function placeCells(row)
	local x = SIZE.pad
	for _, col in ipairs(COLS) do
		if col.key == "trade" then
			row.trade:ClearAllPoints()
			row.trade:SetPoint("LEFT", row, "LEFT", x + 12, 0)
			row.tradeUnknown:ClearAllPoints()
			row.tradeUnknown:SetPoint("LEFT", row, "LEFT", x + 16, 0)
		else
			local t, pad = row.cells[col.key], col.key == "name" and 20 or 0
			t:ClearAllPoints()
			t:SetPoint("LEFT", row, "LEFT", x + pad, 0)
			t:SetWidth(math.max(col.w - SIZE.gap - pad, 1))
		end
		x = x + col.w
	end
	row.layout = layout
end

-- One renderer per row type: a group head, a recipe.
local RENDER = {}
function RENDER.group(row, e)
	if row.layout ~= layout then placeCells(row) end
	row.icon:Hide()
	row.trade:Hide()
	row.tradeUnknown:Hide()
	row.go:Hide()
	for _, cell in pairs(row.cells) do cell:Hide() end
	F.ShowGroup(row, true, e.open, e.label, e.count, SIZE.pad)
end
function RENDER.row(row, e)
	if row.layout ~= layout then placeCells(row) end
	F.ShowGroup(row, false)
	row.icon:Show()
	for _, col in ipairs(COLS) do
		if row.cells[col.key] then row.cells[col.key]:SetShown(col.w > 0) end
	end
	local c = row.cells
	local name = recipeName(e) or Theme.Paint("spell:" .. e.s, "quiet")
	local hex = e.learnable and qualityHex(e.i)
	c.name:SetText(((e.twin or e.hidden == "variant") and MARK or "")
		.. (e.learnable and (hex and ("|c" .. hex .. name .. "|r") or name) or Theme.Paint(name, "light")))
	row.icon:SetTexture(icon(e))
	row.icon:SetDesaturated(not e.learnable)
	local prof = rankOf(state().prof or "")
	c.info:SetText(infoText(e, prof and prof.r))
	c.type:SetText((e.type and e.type ~= "unknown" and TYPE_LABEL[e.type]) or F.Unknown())
	c.where:SetText(e.where or F.Unknown())
	-- trade: a check or a cross from the recipe item's bind type; "?" when that is not known (no
	-- recipe item, or the client has not loaded it); nothing for a trainer recipe with no item
	row.trade:SetShown(e.tradeable ~= nil)
	row.trade:SetTexture(e.tradeable and ART.reached or ART.notReady)
	row.tradeUnknown:SetShown(e.tradeable == nil and (e.recipeItem ~= nil or e.type ~= "trainer"))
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
	local strip, body = f.strip, f.Inset
	panel.strip = strip
	-- strip line 1: the profession chips (primary professions only, two at most) and the status;
	-- line 2: search, source menu, show hidden
	for i = 1, 2 do chips[i] = chip(panel, i) end
	F.LabelAbove(chips[1], L.LABEL_PROF)
	status = F.Text(panel, "label", "LEFT", 310)
	status:SetPoint("TOPLEFT", strip, "TOPLEFT", 2 * (CHIP_W + SIZE.gap) + 8, -SIZE.labelRow - 8)
	local hover = CreateFrame("Frame", nil, panel)
	hover:SetAllPoints(status)
	F.HoverTip(hover, function()
		local lines = UI.missing.statusLines
		if not lines or #lines == 0 then return false end
		for _, line in ipairs(lines) do F.TipLine(line, "text", true) end
	end, "ANCHOR_BOTTOMLEFT")

	search = F.SearchBox(panel, "CachetedadMissingSearch", 200, L.MISSING_SEARCH_HINT, function(text)
		if text ~= query then query = text; changed() end
	end)
	F.InStrip(search, strip, 2, SIZE.pad)
	srcBtn = F.Dropdown(panel, L.SRC_ALL, 170, function(self)
		local st, opts = state(), {}
		for _, src in ipairs(Missing.SOURCES) do
			local n = st.counts and st.counts[src] or 0
			if n > 0 or st.source == src then opts[#opts + 1] = { value = src, label = ("%s (%d)"):format(TYPE_LABEL[src], n) } end
		end
		F.Choose(self, L.SRC_ALL, opts, function() return state().source end, function(v) state().source = v; changed() end)
	end)
	srcBtn:SetPoint("LEFT", search, "RIGHT", 10, 0)
	hiddenBtn = F.Toggle(panel, L.HIDE_HIDDEN, 140, function() state().hidden = not state().hidden or nil; changed() end)
	hiddenBtn:SetPoint("LEFT", srcBtn, "RIGHT", SIZE.gap, 0)
	F.LabelAbove(search, L.LABEL_SEARCH)
	F.LabelAbove(srcBtn, L.COL_SOURCE)
	F.LabelAbove(hiddenBtn, L.LABEL_SHOW)

	local labels = { name = L.COL_RECIPE, info = L.COL_INFO, type = L.COL_SOURCE, where = L.COL_WHERE, trade = L.COL_TRADE, guild = L.COL_GUILD }
	local cols = {}
	for i, col in ipairs(COLS) do cols[i] = { key = col.key, label = labels[col.key], w = col.w, sort = col.key ~= "trade" } end
	headers = F.Headers(panel, body, 10, -4, cols, {
		get = function() return state().sort, state().desc end,
		set = function(key)
			local st = state()
			if st.sort == key then st.desc = not st.desc or nil else st.sort, st.desc = key, nil end
			UI.Sound("IG_MAINMENU_OPTION_CHECKBOX_ON")
			UI.Refresh()
		end,
	})
	list = F.List(panel, "CachetedadMissingList", F.RowsIn(360), buildRow, RENDER)
	list.frame:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.gap, SIZE.listTop)
	list.frame:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SIZE.gap, SIZE.gap)
	empty = F.Empty(panel, body)   -- wraps: "open the profession window once..." runs past one line in Spanish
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
