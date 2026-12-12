-- "Missing recipes" tab: per profession, the recipes this character still lacks, where each one
-- comes from, what it asks, and who in the guild can already craft it or holds the recipe.
-- With Polestar installed, a row's Go button routes there through Polestar.Nav.API.
local _, ns = ...
local L = ns.L
local UI, Missing = ns.UI, ns.Missing

local list, profBtn, srcBtn, hiddenBtn, status, empty
local COLS = { { "name", 190 }, { "type", 70 }, { "where", 190 }, { "info", 110 }, { "guild", 140 } }
local TYPE_LABEL = {
	trainer = L.SRC_TRAINER, vendor = L.SRC_VENDOR, quest = L.SRC_QUEST, drop = L.SRC_DROP,
	object = L.SRC_OBJECT, craft = L.SRC_CRAFT, other = L.SRC_OTHER, unknown = L.SRC_UNKNOWN,
}

local fallback = {}
local function state()
	local c = ns.db and ns.me and ns.db.chars[ns.me.key]
	if not c then return fallback end
	c.missing = c.missing or {}
	return c.missing
end

local function itemName(id)
	local name = ns.Call(C_Item and C_Item.GetItemNameByID, id)
	if name == nil then name = ns.Call(_G.GetItemInfo, id) end
	return ns.Clean(name)
end

local function spellName(id)
	local name = ns.Call(C_Spell and C_Spell.GetSpellName, id)
	if name == nil then name = ns.Call(_G.GetSpellInfo, id) end
	return ns.Clean(name)
end

local function recipeName(e)
	return e.name or spellName(e.s) or (e.i and itemName(e.i)) or (e.recipeItem and itemName(e.recipeItem))
end

-- Item names and bind types come back empty until the client has the item: ask for it, and
-- GET_ITEM_INFO_RECEIVED below fills the rows in. Once per item, so one that never loads cannot
-- keep the tab refreshing.
local asked = {}
local function wantItem(id)
	if id and not asked[id] and not itemName(id) then
		asked[id] = true
		ns.Call(C_Item and C_Item.RequestLoadItemDataByID, id)
	end
end

local function guildText(e)
	if #e.crafters > 0 then return L.CAN_CRAFT:format(UI.NameOf(e.crafters[1])) end
	if #e.holders > 0 then return L.HAS_RECIPE:format(UI.NameOf(e.holders[1])) end
	return ""
end

local function infoText(e)
	local parts = {}
	if e.hidden == "variant" then parts[#parts + 1] = L.VARIANT end
	if e.twin then parts[#parts + 1] = L.TWIN end
	if e.hidden == "unavailable" and not e.why then parts[#parts + 1] = L.NOT_FOR_YOU end
	if e.reqSkill then parts[#parts + 1] = L.REQ_SKILL:format(e.reqSkill)
	elseif e.trivial then parts[#parts + 1] = L.TRIVIAL_AT:format(e.trivial) end
	if e.why then parts[#parts + 1] = e.why end
	if e.tradeable == true then parts[#parts + 1] = L.TRADEABLE elseif e.tradeable == false then parts[#parts + 1] = L.SOULBOUND end
	return table.concat(parts, ", ")
end

local function refresh(_, f)
	local st = state()
	local profs = Missing.Professions()
	local valid = false
	for _, n in ipairs(profs) do if n == st.prof then valid = true end end
	if not valid then st.prof = profs[1] end
	local rows, from, pending = {}, nil, 0
	if st.prof then rows, from, pending = Missing.List(st.prof) end
	local total, variants, unavailable = 0, 0, 0
	for _, e in ipairs(rows) do
		if e.hidden == "variant" then variants = variants + 1
		elseif e.hidden == "unavailable" then unavailable = unavailable + 1
		else total = total + 1 end
	end
	rows = Missing.Filter(rows, st.source, st.hidden)
	Missing.Sort(rows, recipeName)
	list:SetData(rows, st.reset)
	st.reset = nil
	profBtn:SetText(st.prof or L.NO_PROFESSION)
	srcBtn:SetText(st.source and TYPE_LABEL[st.source] or L.SRC_ALL)
	hiddenBtn:SetText(st.hidden and L.HIDE_HIDDEN or L.SHOW_HIDDEN:format(variants + unavailable))
	local text
	if not st.prof then text = L.NO_PROFESSION
	elseif from == nil then text = L.MISSING_NO_DATA
	else
		text = L.MISSING_COUNT:format(total, from == "client" and L.FROM_CLIENT or L.FROM_POLESTAR)
		if variants + unavailable > 0 then text = text .. " " .. L.MISSING_HIDDEN:format(variants + unavailable, variants, unavailable) end
	end
	-- Polestar is read a few recipes at a time; the rest on the next refresh
	if pending > 0 then
		text = text .. " " .. L.POLESTAR_READING:format(pending)
		ns.Debounce("missing-polestar", 0.1, UI.Refresh)
	end
	if not Missing.Polestar() then text = text .. "  |cff9d9d9d" .. L.POLESTAR_HINT .. "|r" end
	status:SetText(text)
	empty:SetText((#rows == 0 and from ~= nil) and L.MISSING_NONE or "")
	f.footer:SetText(L.MISSING_FOOTER)
end

local function changed()
	state().reset = true
	UI.Refresh()
end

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
	row.cells = {}
	local x = 6
	for _, col in ipairs(COLS) do
		local t = UI.Text(row, col[1] == "type" and "GameFontNormalSmall" or "GameFontHighlightSmall", "LEFT", col[2] - 4)
		t:SetPoint("LEFT", row, "LEFT", x, 0)
		row.cells[col[1]] = t
		x = x + col[2]
	end
	row.go = UI.Button(row, L.GO, 40, function(self)
		local e = self:GetParent().item
		if e and Missing.Travel(e, recipeName(e)) then UI.Sound("IG_MAINMENU_OPTION_CHECKBOX_ON") end
	end)
	row.go:SetHeight(16)
	row.go:SetPoint("LEFT", row, "LEFT", x, 0)
	row:SetScript("OnClick", function(self) whisperFor(self.item) end)
	row:SetScript("OnEnter", function(self)
		local e = self.item
		if not e then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if e.recipeItem then GameTooltip:SetItemByID(e.recipeItem)
		elseif GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(e.s) end
		if e.where then GameTooltip:AddLine(e.where, 1, 1, 1, true) end
		for _, key in ipairs(e.crafters) do GameTooltip:AddLine(L.CAN_CRAFT:format(UI.NameOf(key)), 0.4, 1, 0.4) end
		for _, key in ipairs(e.holders) do GameTooltip:AddLine(L.HAS_RECIPE:format(UI.NameOf(key)), 0.4, 1, 0.4) end
		if e.crafters[1] or e.holders[1] then GameTooltip:AddLine(L.CLICK_WHISPER, 0.4, 0.8, 1) end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

local function fillRow(row, e)
	local c = row.cells
	local name = recipeName(e) or ("|cff808080spell:" .. e.s .. "|r")
	c.name:SetText(e.learnable and name or ("|cff9d9d9d" .. name .. "|r"))
	c.type:SetText(TYPE_LABEL[e.type] or "")
	c.where:SetText(e.where or L.SRC_UNKNOWN)
	c.info:SetText(infoText(e))
	c.guild:SetText(guildText(e))
	row.go:SetShown(Missing.CanTravel() and e.map ~= nil)
	wantItem(e.recipeItem)
	if not e.name then wantItem(e.i) end
end

local function build(panel, f)
	profBtn = UI.Button(panel, L.NO_PROFESSION, 160, function(self)
		local opts = {}
		for _, n in ipairs(Missing.Professions()) do opts[#opts + 1] = { value = n, label = n } end
		UI.Choose(self, opts[1] and opts[1].label or L.NO_PROFESSION, opts, function() return state().prof end,
			function(v) state().prof = v; changed() end)
	end)
	profBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 70, -32)
	srcBtn = UI.Button(panel, L.SRC_ALL, 130, function(self)
		local opts = {}
		for _, s in ipairs(Missing.SOURCES) do opts[#opts + 1] = { value = s, label = TYPE_LABEL[s] } end
		UI.Choose(self, L.SRC_ALL, opts, function() return state().source end, function(v) state().source = v; changed() end)
	end)
	srcBtn:SetPoint("LEFT", profBtn, "RIGHT", 4, 0)
	hiddenBtn = UI.Button(panel, L.HIDE_HIDDEN, 130, function() state().hidden = not state().hidden or nil; changed() end)
	hiddenBtn:SetPoint("LEFT", srcBtn, "RIGHT", 4, 0)
	status = UI.Text(panel, "GameFontNormalSmall", "LEFT", 700)
	status:SetPoint("TOPLEFT", f, "TOPLEFT", 72, -66)
	local headers = { name = L.COL_RECIPE, type = L.COL_SOURCE, where = L.COL_WHERE, info = L.COL_INFO, guild = L.COL_GUILD }
	local x = 10
	for _, col in ipairs(COLS) do
		local t = UI.Text(panel, "GameFontNormalSmall", "LEFT", col[2] - 4)
		t:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", x, -8)
		t:SetText(headers[col[1]])
		x = x + col[2]
	end
	list = UI.List(panel, "CachetedadMissingList", math.floor(360 / UI.ROW_H), buildRow, fillRow)
	list.frame:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", 4, -24)
	list.frame:SetPoint("BOTTOMRIGHT", f.Inset, "BOTTOMRIGHT", -4, 4)
	empty = UI.Text(panel, "GameFontDisable", "CENTER", 600)
	empty:SetPoint("TOP", f.Inset, "TOP", 0, -60)
	UI.missing = { list = list, profBtn = profBtn, srcBtn = srcBtn, hiddenBtn = hiddenBtn, status = status, empty = empty }
end

UI.AddPanel("missing", L.TAB_MISSING, build, refresh)

ns.On("GET_ITEM_INFO_RECEIVED", function()
	if list and list.frame:IsVisible() then ns.Debounce("missing-items", 0.5, UI.Refresh) end
end)

-- /kht faltan: open the tab.
ns.commands.faltan = function() UI.Open("missing") end
ns.commands.missing = ns.commands.faltan
