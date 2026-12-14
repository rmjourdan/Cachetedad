-- "Who has it" tab. Empty box: browse everything the guild shared, grouped by profession and
-- item class (Browse.lua). Typed text or a Shift-clicked link: flat search results. The filter
-- row (category, member, online only) applies to both; groups opened and filters persist per
-- character. Click a group to open it, a person to whisper them. Rows follow the shared grammar:
-- icon · name · tag · who · count · when. Composition only: pieces from Widgets.lua, colours and
-- art from Theme.lua.
local _, ns = ...
local L = ns.L
local UI, Index, Roster, Browse, F, Theme = ns.UI, ns.Index, ns.Roster, ns.Browse, ns.Widgets, ns.Theme
local SIZE = Theme.SIZE

local list, box, empty, status, catBtn, memberBtn, onlineBtn
local query = ""
local reset = true
local seen = {}   -- key -> seconds since last online, from the roster, per refresh
local searched     -- the text search and filters the list shows the result of
local searchFooter -- and the footer that result wrote
local afterCombat  -- a text search was not run again in combat: run it when combat ends
local INDENT = 12

-- icon slot, item, tag, who, count, when
local COLS = { { "icon", 20 }, { "item", 240 }, { "tag", 80 }, { "who", 190 }, { "count", 50 }, { "state", 120 } }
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
	if type(c) ~= "table" then return fallback end
	ns.TableIn(ns.TableIn(c, "browse"), "open")
	return c.browse
end
UI.BrowseState = state

local names = { item = itemName, spell = spellName }

local function refresh(_, f)
	local st = state()
	-- a saved category that no longer exists (profession dropped, items gone) would hide everything
	local cats = Browse.Categories(names)
	if st.cat and Browse.Label(st.cat, cats, nil) == nil then st.cat = nil end
	-- and a member filter whose member left the menu (gone from the guild, or another guild's)
	if st.member and not Index.Contributors()[st.member] then st.member = nil end
	seen = {}
	for _, row in ipairs(Roster.Rows()) do seen[row.key] = row.seen end
	local q = Index.ParseQuery(query)
	-- A text search reads every item's name: in combat it is not run again for an update that is
	-- not the player's (a record, the roster, item data); the result shown stays until combat ends.
	local sig = q and q.text and table.concat({ query, tostring(st.cat), tostring(st.member), tostring(st.online) }, "\001")
	if sig and sig == searched and ns.Call(_G.InCombatLockdown) then
		afterCombat = true
		f.footer:SetText(searchFooter)
	elseif q then
		searched = sig
		local kept, missing, total, matched = Index.Search(q, names, Roster.IsOnline,
			function(r) return Browse.Accept(r, st, Roster.IsOnline, names) end)
		list:SetData(kept, reset)
		-- results hidden by a filter are not "nobody has it"
		empty:SetText(#kept == 0 and (matched > 0 and L.BROWSE_NONE or L.SEARCH_NONE) or "")
		searchFooter = total > #kept and (L.SEARCH_FOOTER .. "  -  " .. L.SEARCH_MORE:format(#kept, total)) or L.SEARCH_FOOTER
		f.footer:SetText(searchFooter)
		-- Names of items never seen on this client load later: search again when they arrive.
		UI.waitingNames = missing > 0
	elseif not sig then
		searched = nil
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
	onlineBtn:SetOn(st.online)
	-- Our own recipes: how many each profession shared, or what to do when none was scanned yet.
	if ns.Collect.RecipesMissing() then status:SetText(Theme.Paint(L.OPEN_PROFESSION, "warn"))
	else status:SetText(ns.Collect.RecipeStatus(true)) end
end

local function filtered()
	reset = true
	UI.Refresh()
end

local function keyOf(r)
	return r and (r.key or (r.person and r.person.key))
end

local function itemIcon(r)
	local tex
	if r.item then tex = select(5, ns.Call(C_Item and C_Item.GetItemInfoInstant or _G.GetItemInfoInstant, r.item)) end
	if not tex and r.spell then tex = ns.Call(C_Spell and C_Spell.GetSpellTexture, r.spell) end
	return ns.Clean(tex)
end

local function whisperTip(self)
	local r = self.item
	if not r or r.kind == "group" then return false end
	if r.item then GameTooltip:SetItemByID(r.item)
	elseif r.spell and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(r.spell) end
	if keyOf(r) then F.TipLine(L.CLICK_WHISPER, "hint") end
end

local function buildRow(parent)
	local row = F.Row(parent)
	row.cells = {}
	local x = SIZE.pad
	for _, col in ipairs(COLS) do
		local key, w = col[1], col[2]
		if key == "icon" then
			row.icon = F.RowIcon(row, SIZE.rowIcon, x)
		else
			row.cells[key] = F.Cell(row, key == "tag" and "label" or "data", key == "count" and "CENTER" or "LEFT", x, w - SIZE.gap)
		end
		x = x + w
	end
	F.GroupParts(row, 600)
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
	F.HoverTip(row, whisperTip)
	return row
end

local function tagOf(kinds)
	if not kinds then return "" end
	local parts = {}
	for i, k in ipairs(kinds) do parts[i] = TAGS[k] or "" end
	return table.concat(parts, "/")
end

local function stateText(key, online)
	if online then return Theme.Paint(L.ONLINE, "good") end
	return UI.Ago(seen[key])
end

local function nameText(r)
	local name = r.item and itemName(r.item) or (r.spell and spellName(r.spell)) or nil
	local _, link = r.item and ns.Call(_G.GetItemInfo, r.item)
	return ns.Clean(link) or name or Theme.Paint(r.item and ("item:" .. r.item) or ("spell:" .. tostring(r.spell)), "quiet")
end

local function who(key) return Theme.PaintClass(UI.NameOf(key), classOf(key)) end

-- Shows the cells of a person / item row (not a group), the item's icon and name indented by depth.
local function asLine(row, r, withItem)
	F.ShowGroup(row, false)
	for _, cell in pairs(row.cells) do cell:Show() end
	local indent = math.max(0, (r.depth or 1) - 1) * INDENT
	row.icon:ClearAllPoints()
	row.icon:SetPoint("LEFT", row, "LEFT", SIZE.pad + indent, 0)
	row.cells.item:ClearAllPoints()
	row.cells.item:SetPoint("LEFT", row, "LEFT", SIZE.pad + COLS[1][2] + indent, 0)
	local tex = withItem and itemIcon(r)
	if tex then F.Icon(row.icon, tex) else row.icon:Hide() end
end

-- One renderer per row type.
local RENDER = {}
function RENDER.group(row, r)
	for _, cell in pairs(row.cells) do cell:Hide() end
	row.icon:Hide()
	F.ShowGroup(row, true, r.open, r.label, r.count, SIZE.pad + r.depth * INDENT * 2)
end
function RENDER.entry(row, r)   -- an item or recipe; its holder inline when only one
	asLine(row, r, true)
	local p, c = r.person, row.cells
	c.tag:SetText(p and tagOf(p.where) or "")
	c.item:SetText(nameText(r))
	c.who:SetText(p and who(p.key) or Theme.Paint(L.N_MEMBERS:format(#r.people), "dim"))
	c.count:SetText(r.count > 0 and r.count or "")
	c.state:SetText(p and stateText(p.key, p.online) or "")
end
function RENDER.person(row, r)   -- one holder under an entry
	asLine(row, r, false)
	local c = row.cells
	c.tag:SetText(tagOf(r.where))
	c.item:SetText("")
	c.who:SetText(who(r.key))
	c.count:SetText(r.count > 0 and r.count or "")
	c.state:SetText(stateText(r.key, r.online))
end
function RENDER.row(row, r)   -- a typed-search result
	asLine(row, r, true)
	local c = row.cells
	c.tag:SetText(TAGS[r.kind] or "")
	c.item:SetText(nameText(r))
	c.who:SetText(who(r.key))
	c.count:SetText(r.count > 0 and r.count or "")
	c.state:SetText(stateText(r.key, r.online))
end

local function build(panel, f)
	local strip, body = f.strip, f.Inset
	-- strip line 1: the search box and the filters; line 2: our shared recipes
	box = F.SearchBox(panel, "CachetedadItemSearch", 260, L.SEARCH_HINT, function(text)
		if text ~= query then query = text; filtered() end
	end)
	F.InStrip(box, strip, 1, 0)
	catBtn = F.Dropdown(panel, L.CAT_ALL, 150, function(self)
		F.Choose(self, L.CAT_ALL, Browse.Categories(names), function() return state().cat end,
			function(v) state().cat = v; filtered() end)
	end)
	catBtn:SetPoint("LEFT", box, "RIGHT", 10, 0)
	memberBtn = F.Dropdown(panel, L.MEMBER_ALL, 140, function(self)
		F.Choose(self, L.MEMBER_ALL, Browse.Members(UI.NameOf), function() return state().member end,
			function(v) state().member = v; filtered() end)
	end)
	memberBtn:SetPoint("LEFT", catBtn, "RIGHT", SIZE.gap, 0)
	onlineBtn = F.Toggle(panel, L.MODE_ONLINE, 84, function()
		local st = state()
		st.online = not st.online or nil
		filtered()
	end)
	onlineBtn:SetPoint("LEFT", memberBtn, "RIGHT", SIZE.gap, 0)
	F.LabelAbove(box, L.LABEL_SEARCH)
	F.LabelAbove(catBtn, L.LABEL_CATEGORY)
	F.LabelAbove(memberBtn, L.LABEL_MEMBER)
	F.LabelAbove(onlineBtn, L.LABEL_SHOW)
	status = F.Text(panel, "label", "LEFT", 680)
	F.InStripText(status, strip, 2, 2)

	local labels = { icon = "", tag = "", item = L.TAB_SEARCH, who = L.COL_CHAR, count = "#", state = L.COL_SEEN }
	local cols = {}
	for i, col in ipairs(COLS) do cols[i] = { key = col[1], label = labels[col[1]], w = col[2], justify = col[1] == "count" and "CENTER" or nil } end
	F.Headers(panel, body, 10, -4, cols)
	list = F.List(panel, "CachetedadItemList", F.RowsIn(360), buildRow, RENDER)
	list.frame:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.gap, SIZE.listTop)
	list.frame:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SIZE.gap, SIZE.gap)
	empty = F.Empty(panel, body)
	UI.search = { box = box, list = list, empty = empty, status = status, catBtn = catBtn, memberBtn = memberBtn, onlineBtn = onlineBtn }
end

UI.AddPanel("search", L.TAB_SEARCH, build, refresh)

-- /kht buscar <text or link>: open the tab with that search.
function UI.SearchFor(text)
	UI.Open("search")
	if box then box:SetText(text or ""); query = text or ""; filtered() end
end
ns.commands.buscar = function(rest) UI.SearchFor(rest) end
ns.On("PLAYER_REGEN_ENABLED", function()
	if afterCombat then afterCombat = false; searched = nil; UI.Refresh() end
end)
-- Another guild: nothing of the old one stays on screen or clickable, in combat too. The next
-- refresh searches the new guild's records.
ns.On("HMD_GUILD", function()
	searched, searchFooter, afterCombat = nil, nil, false
	if list then list:SetData({}, true) end
end)
ns.commands.search = ns.commands.buscar

-- Item data arrives after the client asked the server for it. The browse groups learn it first
-- (an item whose class just arrived regroups them; groups that sorted unnamed items last sort
-- again), whatever the panel shows. Then search mode searches again (the name decides the match)
-- and browse mode refills the visible rows. The merged events run one refresh: a full one when
-- any of them needed it.
local regroup = false   -- an item of the merged events regrouped the groups
local research = false  -- a search of the merged events was waiting for names
ns.On("GET_ITEM_INFO_RECEIVED", function()
	regroup = Browse.NamesChanged() or regroup
	research = UI.waitingNames or research
	if research or (list and list.frame:IsVisible()) then
		ns.Debounce("names", 0.5, function()
			if regroup or research then regroup, research = false, false; UI.Refresh() else list:Refresh() end
		end)
	end
end)
