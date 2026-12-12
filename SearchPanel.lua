-- "Who has it" tab: search an item or recipe by name or Shift-click; rows say who has it (bags,
-- bank, worn) or crafts it, online first. Click a row to whisper that person.
local _, ns = ...
local L = ns.L
local UI, Index, Roster = ns.UI, ns.Index, ns.Roster

local list, box, empty, status
local query = ""

local COLS = { { "tag", 80 }, { "item", 250 }, { "who", 200 }, { "count", 50 }, { "state", 120 } }
local TAGS = { has = L.TAG_HAS, bank = L.TAG_BANK, worn = L.TAG_WORN, craft = L.TAG_CRAFTS }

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

local function rowFor(key)
	for _, row in ipairs(Roster.Rows()) do if row.key == key then return row end end
end

function UI.NameOf(key)
	local g = ns.GuildDB()
	local p = g and g.recs.p[key]
	local display = p and type(p.d) == "table" and p.d.n
	if not display then
		for _, m in ipairs(Roster.members) do if m.key == key then display = m.display end end
	end
	if not display and ns.me and key == ns.me.key then display = ns.me.display end
	if not display and ns.members[key] then display = select(2, ns.NameKey(ns.members[key])) end
	return (ns.SplitName(display or key))
end

local function classOf(key)
	local g = ns.GuildDB()
	local p = g and g.recs.p[key]
	if p and type(p.d) == "table" and p.d.c then return p.d.c end
	for _, m in ipairs(Roster.members) do if m.key == key then return m.class end end
end

local function refresh(_, f)
	local q = Index.ParseQuery(query)
	local results, missing = Index.Search(q, { item = itemName, spell = spellName }, Roster.IsOnline)
	list:SetData(results, true)
	empty:SetText(q == nil and L.SEARCH_EMPTY or (#results == 0 and L.SEARCH_NONE) or "")
	-- Our own recipes: how many each profession shared, or what to do when none was scanned yet.
	if ns.Collect.RecipesMissing() then status:SetText("|cffffb040" .. L.OPEN_PROFESSION .. "|r")
	else status:SetText(ns.Collect.RecipeStatus(true)) end
	f.footer:SetText(L.SEARCH_FOOTER)
	-- Names of items never seen on this client load later: search again when they arrive.
	UI.waitingNames = missing > 0
end

local function buildRow(parent)
	local row = CreateFrame("Button", nil, parent)
	row:RegisterForClicks("LeftButtonUp")
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.cells = {}
	local x = 6
	for _, col in ipairs(COLS) do
		local key, w = col[1], col[2]
		local font = key == "tag" and "GameFontNormalSmall" or "GameFontHighlightSmall"
		local t = UI.Text(row, font, key == "count" and "CENTER" or "LEFT", w - 4)
		t:SetPoint("LEFT", row, "LEFT", x, 0)
		row.cells[key] = t
		x = x + w
	end
	row:SetScript("OnClick", function(self)
		local r = self.item and rowFor(self.item.key)
		UI.Whisper((r and r.whisper) or (self.item and ns.members[self.item.key]) or (self.item and UI.NameOf(self.item.key)))
	end)
	row:SetScript("OnEnter", function(self)
		local r = self.item
		if not r then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if r.item then GameTooltip:SetItemByID(r.item)
		elseif r.spell and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(r.spell) end
		GameTooltip:AddLine(L.CLICK_WHISPER, 0.4, 0.8, 1)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

local function fillRow(row, r)
	local c = row.cells
	c.tag:SetText(TAGS[r.kind] or "")
	local name = r.item and itemName(r.item) or (r.spell and spellName(r.spell)) or "?"
	local _, link = r.item and ns.Call(_G.GetItemInfo, r.item)
	c.item:SetText(ns.Clean(link) or name or "?")
	c.who:SetText(UI.Colored(UI.NameOf(r.key), classOf(r.key)))
	c.count:SetText(r.count > 0 and r.count or "")
	c.state:SetText(r.online and ("|cff40ff40" .. L.ONLINE .. "|r") or "")
end

local function build(panel, f)
	box = UI.SearchBox(panel, "CachetedadItemSearch", 320, function(text)
		if text ~= query then query = text; UI.Refresh() end
	end)
	box:SetPoint("TOPLEFT", f, "TOPLEFT", 70, -33)
	if box.Instructions then box.Instructions:SetText(L.SEARCH_HINT) end
	local headers = { tag = "", item = L.TAB_SEARCH, who = L.COL_CHAR, count = "#", state = L.COL_SEEN }
	local x = 10
	for _, col in ipairs(COLS) do
		local t = UI.Text(panel, "GameFontNormalSmall", col[1] == "count" and "CENTER" or "LEFT", col[2] - 4)
		t:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", x, -8)
		t:SetText(headers[col[1]])
		x = x + col[2]
	end
	list = UI.List(panel, "CachetedadItemList", math.floor(360 / UI.ROW_H), buildRow, fillRow)
	list.frame:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", 4, -24)
	list.frame:SetPoint("BOTTOMRIGHT", f.Inset, "BOTTOMRIGHT", -4, 4)
	empty = UI.Text(panel, "GameFontDisable", "CENTER", 600)
	empty:SetWordWrap(true)
	empty:SetPoint("TOP", f.Inset, "TOP", 0, -60)
	status = UI.Text(panel, "GameFontNormalSmall", "LEFT", 680)
	status:SetPoint("TOPLEFT", f, "TOPLEFT", 72, -66)
	UI.search = { box = box, list = list, empty = empty, status = status }
end

UI.AddPanel("search", L.TAB_SEARCH, build, refresh)

-- /kht buscar <text or link>: open the tab with that search.
function UI.SearchFor(text)
	UI.Open("search")
	if box then box:SetText(text or ""); query = text or ""; UI.Refresh() end
end
ns.commands.buscar = function(rest) UI.SearchFor(rest) end
ns.commands.search = ns.commands.buscar

ns.On("GET_ITEM_INFO_RECEIVED", function()
	if UI.waitingNames then ns.Debounce("names", 0.5, UI.Refresh) end
end)
