-- "Who has it" tab. Empty box: browse everything the guild shared, grouped by profession and
-- item class (Browse.lua). Typed text or a Shift-clicked link: flat search results. The filter
-- row (category, member, online only) applies to both; groups opened and filters persist per
-- character. Click a group to open it, a person to whisper them.
local _, ns = ...
local L = ns.L
local UI, Index, Roster, Browse = ns.UI, ns.Index, ns.Roster, ns.Browse

local list, box, empty, status, catBtn, memberBtn, onlineBtn
local query = ""
local reset = true
local seen = {}   -- key -> seconds since last online, from the roster, per refresh
local INDENT = 12
local ITEM_X = 86   -- left edge of the item column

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

-- Browse state (groups opened, filters) saved per character.
local fallback = { open = {} }
local function state()
	local c = ns.db and ns.me and ns.db.chars[ns.me.key]
	if not c then return fallback end
	c.browse = c.browse or { open = {} }
	c.browse.open = c.browse.open or {}
	return c.browse
end
UI.BrowseState = state

local names = { item = itemName, spell = spellName }

local function refresh(_, f)
	local st = state()
	-- a saved category that no longer exists (profession dropped, items gone) would hide everything
	local cats = Browse.Categories(names)
	if st.cat and Browse.Label(st.cat, cats, nil) == nil then st.cat = nil end
	seen = {}
	for _, row in ipairs(Roster.Rows()) do seen[row.key] = row.seen end
	local q = Index.ParseQuery(query)
	if q then
		local results, missing = Index.Search(q, names, Roster.IsOnline)
		local kept = {}
		for _, r in ipairs(results) do
			if Browse.Accept(r, st, Roster.IsOnline, names) then kept[#kept + 1] = r end
		end
		list:SetData(kept, reset)
		-- results hidden by a filter are not "nobody has it"
		empty:SetText(#kept == 0 and (#results > 0 and L.BROWSE_NONE or L.SEARCH_NONE) or "")
		f.footer:SetText(L.SEARCH_FOOTER)
		-- Names of items never seen on this client load later: search again when they arrive.
		UI.waitingNames = missing > 0
	else
		local rows = Browse.Rows(st, { names = names, online = Roster.IsOnline })
		list:SetData(rows, reset)
		local filtered = st.cat or st.member or st.online
		empty:SetText(#rows == 0 and (filtered and L.BROWSE_NONE or L.BROWSE_EMPTY) or "")
		f.footer:SetText(L.BROWSE_FOOTER)
		UI.waitingNames = false
	end
	reset = false
	catBtn:SetText(st.cat and Browse.Label(st.cat, cats, L.CAT_ALL) or L.CAT_ALL)
	memberBtn:SetText(st.member and UI.NameOf(st.member) or L.MEMBER_ALL)
	if st.online then onlineBtn:LockHighlight() else onlineBtn:UnlockHighlight() end
	-- Our own recipes: how many each profession shared, or what to do when none was scanned yet.
	if ns.Collect.RecipesMissing() then status:SetText("|cffffb040" .. L.OPEN_PROFESSION .. "|r")
	else status:SetText(ns.Collect.RecipeStatus(true)) end
end

local function filtered()
	reset = true
	UI.Refresh()
end

local TOGGLE_OPEN, TOGGLE_CLOSED = "Interface\\Buttons\\UI-MinusButton-Up", "Interface\\Buttons\\UI-PlusButton-Up"

local function keyOf(r)
	return r and (r.key or (r.person and r.person.key))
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
	row.toggle = row:CreateTexture(nil, "ARTWORK")
	row.toggle:SetSize(14, 14)
	row.head = UI.Text(row, "GameFontNormal", "LEFT", 600)
	row.head:SetPoint("LEFT", row.toggle, "RIGHT", 4, 0)
	row:SetScript("OnClick", function(self)
		local r = self.item
		if not r then return end
		if r.kind == "group" then
			local open = state().open
			open[r.id] = not r.open or nil
			UI.Sound(r.open and "IG_MAINMENU_OPTION_CHECKBOX_OFF" or "IG_MAINMENU_OPTION_CHECKBOX_ON")
			UI.Refresh()
			return
		end
		local key = keyOf(r)
		if not key then return end   -- an entry with several people: they are the rows below
		local rr = rowFor(key)
		UI.Whisper((rr and rr.whisper) or ns.members[key] or UI.NameOf(key))
	end)
	row:SetScript("OnEnter", function(self)
		local r = self.item
		if not r or r.kind == "group" then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if r.item then GameTooltip:SetItemByID(r.item)
		elseif r.spell and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(r.spell) end
		if keyOf(r) then GameTooltip:AddLine(L.CLICK_WHISPER, 0.4, 0.8, 1) end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

local function tagOf(kinds)
	if not kinds then return "" end
	local parts = {}
	for i, k in ipairs(kinds) do parts[i] = TAGS[k] or "" end
	return table.concat(parts, "/")
end

local function stateText(key, online)
	if online then return "|cff40ff40" .. L.ONLINE .. "|r" end
	return UI.Ago(seen[key])
end

local function nameText(r)
	local name = r.item and itemName(r.item) or (r.spell and spellName(r.spell)) or nil
	local _, link = r.item and ns.Call(_G.GetItemInfo, r.item)
	return ns.Clean(link) or name or ("|cff808080" .. (r.item and ("item:" .. r.item) or ("spell:" .. tostring(r.spell))) .. "|r")
end

local function who(key) return UI.Colored(UI.NameOf(key), classOf(key)) end

local function fillRow(row, r)
	local c = row.cells
	local group = r.kind == "group"
	for _, cell in pairs(c) do cell:SetShown(not group) end
	row.toggle:SetShown(group)
	row.head:SetShown(group)
	c.item:SetPoint("LEFT", row, "LEFT", ITEM_X + math.max(0, (r.depth or 1) - 1) * INDENT, 0)
	if group then
		row.toggle:SetPoint("LEFT", row, "LEFT", 6 + r.depth * INDENT * 2, 0)
		row.toggle:SetTexture(r.open and TOGGLE_OPEN or TOGGLE_CLOSED)
		row.head:SetText(("%s (%d)"):format(r.label, r.count))
	elseif r.kind == "entry" then
		local p = r.person
		c.tag:SetText(p and tagOf(p.where) or "")
		c.item:SetText(nameText(r))
		c.who:SetText(p and who(p.key) or ("|cff9d9d9d" .. L.N_MEMBERS:format(#r.people) .. "|r"))
		c.count:SetText(r.count > 0 and r.count or "")
		c.state:SetText(p and stateText(p.key, p.online) or "")
	elseif r.kind == "person" then
		c.tag:SetText(tagOf(r.where))
		c.item:SetText("")
		c.who:SetText(who(r.key))
		c.count:SetText(r.count > 0 and r.count or "")
		c.state:SetText(stateText(r.key, r.online))
	else   -- typed-search result
		c.tag:SetText(TAGS[r.kind] or "")
		c.item:SetText(nameText(r))
		c.who:SetText(who(r.key))
		c.count:SetText(r.count > 0 and r.count or "")
		c.state:SetText(stateText(r.key, r.online))
	end
end

local function build(panel, f)
	box = UI.SearchBox(panel, "CachetedadItemSearch", 260, function(text)
		if text ~= query then query = text; filtered() end
	end)
	box:SetPoint("TOPLEFT", f, "TOPLEFT", 70, -33)
	if box.Instructions then box.Instructions:SetText(L.SEARCH_HINT) end
	catBtn = UI.Button(panel, L.CAT_ALL, 150, function(self)
		UI.Choose(self, L.CAT_ALL, Browse.Categories(names), function() return state().cat end,
			function(v) state().cat = v; filtered() end)
	end)
	catBtn:SetPoint("LEFT", box, "RIGHT", 10, 0)
	memberBtn = UI.Button(panel, L.MEMBER_ALL, 140, function(self)
		UI.Choose(self, L.MEMBER_ALL, Browse.Members(UI.NameOf), function() return state().member end,
			function(v) state().member = v; filtered() end)
	end)
	memberBtn:SetPoint("LEFT", catBtn, "RIGHT", 4, 0)
	onlineBtn = UI.Button(panel, L.MODE_ONLINE, 84, function()
		local st = state()
		st.online = not st.online or nil
		filtered()
	end)
	onlineBtn:SetPoint("LEFT", memberBtn, "RIGHT", 4, 0)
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
	UI.search = { box = box, list = list, empty = empty, status = status, catBtn = catBtn, memberBtn = memberBtn, onlineBtn = onlineBtn }
end

UI.AddPanel("search", L.TAB_SEARCH, build, refresh)

-- /kht buscar <text or link>: open the tab with that search.
function UI.SearchFor(text)
	UI.Open("search")
	if box then box:SetText(text or ""); query = text or ""; filtered() end
end
ns.commands.buscar = function(rest) UI.SearchFor(rest) end
ns.commands.search = ns.commands.buscar

-- Item data arrives after the client asked the server for it. Search mode searches again (the
-- name decides the match); browse mode only refills the visible rows, and groups that sorted
-- unnamed items last sort again on the next refresh.
ns.On("GET_ITEM_INFO_RECEIVED", function()
	if UI.waitingNames then ns.Debounce("names", 0.5, UI.Refresh); return end
	Browse.NamesChanged()
	if list and list.frame:IsVisible() then ns.Debounce("names", 0.5, function() list:Refresh() end) end
end)
