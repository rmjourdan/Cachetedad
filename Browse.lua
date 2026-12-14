-- Browse: what the "Who has it" tab shows with an empty search box. Everything the guild shared,
-- grouped by profession (recipes) and by the client's item class (bags, bank, worn), flattened
-- into rows for the virtualized list. A group's entries are rebuilt only when the index marks
-- that group dirty, and sorted only while the group is open; names are read again at render
-- time, so item data that arrives late fills rows in without a rebuild.
local _, ns = ...
local L = ns.L
local Browse = {}
ns.Browse = Browse

local Index = ns.Index
local profCache = {}   -- profession -> { entries, sorted, missing }
local itemCache        -- classID -> { id, label, entries, sorted, missing }
local classes = {}     -- itemID -> { id, label }
local unresolved = {}  -- itemID -> true: grouped as "Other" (or by its recipe's name) for want of class data

-- The client's instant data for an item (no server query), cached once known:
-- { id = classID, label = class name, sub = subclassID, subLabel, slot = equip slot token }.
local function instant(id)
	local c = classes[id]
	if c then return c end
	local fn = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
	local _, label, subLabel, slot, _, classID, subID = ns.Call(fn, id)
	label, subLabel, slot = ns.Clean(label), ns.Clean(subLabel), ns.Clean(slot)
	classID, subID = ns.Clean(classID), ns.Clean(subID)
	if type(classID) == "number" and type(label) == "string" and label ~= "" then
		c = { id = classID, label = label, sub = type(subID) == "number" and subID or nil,
			subLabel = type(subLabel) == "string" and subLabel ~= "" and subLabel or nil,
			slot = type(slot) == "string" and slot ~= "" and slot or nil }
		classes[id] = c
		return c
	end
	return nil   -- not cached: the client may know it later
end

function Browse.ItemClass(id)
	return instant(id) or { id = -1, label = L.CAT_OTHER }
end

-- Robes and chests are the same piece.
local SAME_SLOT = { INVTYPE_ROBE = "INVTYPE_CHEST" }

-- Subgroup of a recipe inside its profession: a stable key (the same on every client, whatever
-- its language) and a label for this client. Sources, best first:
--   1. "cat:<id>"  the trade-skill category the crafter's client published (0.1.4 records)
--   2. "slot:<INVTYPE_x>" or "class:<classID>:<subclassID>"  from the crafted item
--   3. "name:<prefix>"  an enchant with no item: its spell name before " - " or ":" (this
--      client's language only, so every row on this client agrees)
--   4. "other"
function Browse.RecipeKind(e, names)
	if e.cat then
		local T = C_TradeSkillUI
		local ci = T and ns.Call(T.GetCategoryInfo, e.cat)
		local label = type(ci) == "table" and ns.Clean(ci.name) or nil
		if type(label) ~= "string" or label == "" then label = Index.CategoryName(e.cat) end
		return "cat:" .. e.cat, label or L.CAT_OTHER
	end
	local c = e.item and instant(e.item)
	if c then
		if c.slot and c.slot ~= "INVTYPE_NON_EQUIP_IGNORE" and c.slot ~= "INVTYPE_NON_EQUIP" then
			local slot = SAME_SLOT[c.slot] or c.slot
			local label = _G[slot]
			return "slot:" .. slot, type(label) == "string" and label or (slot:gsub("^INVTYPE_", ""))
		end
		return "class:" .. c.id .. ":" .. tostring(c.sub or 0), c.subLabel or c.label
	end
	local spell = not e.item and e.spell and names.spell(e.spell)
	if type(spell) == "string" then
		local cut = spell:find(" %- ") or spell:find(":")
		if cut and cut > 1 then
			local prefix = spell:sub(1, cut - 1):gsub("%s+$", "")
			return "name:" .. prefix:lower(), prefix
		end
	end
	return "other", L.CAT_OTHER
end

-- The group for a kind in a map keyed by label, so two kinds that read the same (an item
-- subclass "Other" and the fallback, or two classes' "Other" subclasses) are one group. Its id
-- is "other" / -1 when the fallback is among them, else the smallest key, whatever the order
-- the entries come in (ids are saved: open / closed groups, the category filter).
local function isOther(id) return id == "other" or id == -1 end
-- Listed after every other group: the fallback, or a group the client itself calls "Other".
function Browse.IsLast(g) return isOther(g.id) or g.label == L.CAT_OTHER end
function Browse.GroupFor(map, key, label)
	local g = map[label]
	if not g then
		g = { id = key, label = label, entries = {} }
		map[label] = g
	elseif not isOther(g.id) and (isOther(key) or key < g.id) then
		g.id = key
	end
	return g
end

local function sync()
	local dirty = Index.TakeDirty()
	if dirty.all then profCache, itemCache, unresolved = {}, nil, {}; return end
	for gid in pairs(dirty) do
		if gid == "items" then itemCache = nil
		else
			local prof = gid:match("^p:(.+)$")
			if prof then profCache[prof] = nil end
		end
	end
end

-- A profession's recipes split into subgroups: { [label] = { id = key, label, entries } }.
local function profGroups(name, names)
	local subs = profCache[name]
	if not subs then
		subs = {}
		for _, e in pairs(Index.Professions()[name] or {}) do
			if not e.cat and e.item and not instant(e.item) then unresolved[e.item] = true end
			local g = Browse.GroupFor(subs, Browse.RecipeKind(e, names))
			g.entries[#g.entries + 1] = { spell = e.spell, item = e.item, who = e.who }
		end
		profCache[name] = subs
	end
	return subs
end

local function itemGroups()
	if not itemCache then
		itemCache = {}
		for id, who in pairs(Index.Items()) do
			local c = Browse.ItemClass(id)
			if c.id == -1 then unresolved[id] = true end
			local g = Browse.GroupFor(itemCache, c.id, c.label)
			g.entries[#g.entries + 1] = { item = id, who = who }
		end
	end
	return itemCache
end

local function entryName(e, names)
	return (e.item and names.item(e.item)) or (e.spell and names.spell(e.spell)) or nil
end

-- Sorted by name; entries whose name is not loaded yet go last, by id, until names arrive.
local function sortGroup(g, names)
	if g.sorted then return end
	local key, missing = {}, false
	for _, e in ipairs(g.entries) do
		local n = entryName(e, names)
		key[e] = type(n) == "string" and n:lower() or nil
		if not key[e] then missing = true end
	end
	table.sort(g.entries, function(a, b)
		local ka, kb = key[a], key[b]
		if (ka ~= nil) ~= (kb ~= nil) then return ka ~= nil end
		if ka and ka ~= kb then return ka < kb end
		return (a.item or a.spell or 0) < (b.item or b.spell or 0)
	end)
	g.sorted, g.missing = true, missing
end

-- Item or spell names arrived: groups that sorted unnamed entries last sort again when shown, and
-- when an item grouped for want of class data now has it, the groups are built again (the item
-- leaves "Other"). Returns true then: the visible rows need a new model, not just a repaint.
function Browse.NamesChanged()
	local regroup = false
	for id in pairs(unresolved) do
		if instant(id) then unresolved[id] = nil; regroup = true end
	end
	if regroup then profCache, itemCache = {}, nil; return true end
	for _, subs in pairs(profCache) do
		for _, g in pairs(subs) do if g.missing then g.sorted = false end end
	end
	for _, g in pairs(itemCache or {}) do if g.missing then g.sorted = false end end
end

local function passes(key, state, online)
	if state.member and key ~= state.member then return false end
	if state.online and not online(key) then return false end
	return true
end

local function where(v)
	local out = {}
	if v.b > 0 then out[#out + 1] = "has" end
	if v.k > 0 then out[#out + 1] = "bank" end
	if v.e > 0 then out[#out + 1] = "worn" end
	return out
end

local function people(e, recipe, state, online)
	local out = {}
	for key, v in pairs(e.who) do
		if passes(key, state, online) then
			out[#out + 1] = { kind = "person", key = key, online = online(key) and true or false,
				count = recipe and 0 or (v.b + v.k + v.e), where = recipe and { "craft" } or where(v),
				item = e.item, spell = e.spell }
		end
	end
	table.sort(out, function(a, b)
		if a.online ~= b.online then return a.online end
		if a.count ~= b.count then return a.count > b.count end
		return a.key < b.key
	end)
	return out
end

local function countPassing(g, state, online)
	if not (state.member or state.online) then return #g.entries end
	local n = 0
	for _, e in ipairs(g.entries) do
		for key in pairs(e.who) do
			if passes(key, state, online) then n = n + 1; break end
		end
	end
	return n
end

-- Subgroups sorted by label, "Other" last.
local function ordered(subs)
	local list = {}
	for _, g in pairs(subs) do list[#list + 1] = g end
	table.sort(list, function(a, b)
		local oa, ob = Browse.IsLast(a), Browse.IsLast(b)
		if oa ~= ob then return ob end
		return a.label < b.label
	end)
	return list
end

local function professionNames()
	local out = {}
	for name in pairs(Index.Professions()) do out[#out + 1] = name end
	table.sort(out)
	return out
end

-- The category filter: nil, "p:<profession>", "p:<profession>/<subgroup key>", "items" or
-- "c:<classID>". Returns the top-level group it selects and the subgroup, if any.
local function parseCat(cat)
	if not cat then return nil end
	if cat == "items" then return "items" end
	if cat:sub(1, 2) == "c:" then return "items", cat end
	local prof, sub = cat:match("^p:([^/]+)/(.+)$")
	if prof then return "p:" .. prof, "p:" .. prof .. "/" .. sub end
	return cat
end

-- state: { cat = see parseCat, member = key, online = bool, open = { [groupID] = true } }
-- deps: { names = { item = fn, spell = fn }, online = fn(key) -> bool }
-- Rows: group { id, label, count, depth, open }; entry { item, spell, recipe, depth, people,
-- person (when only one) }; person { key, online, count, where, depth }.
-- Each profession and "Items" is a top-level group whose subgroups hold the entries.
function Browse.Rows(state, deps)
	sync()
	local rows, online, open = {}, deps.online, state.open or {}
	local top, onlySub = parseCat(state.cat)
	local function emitGroup(g, gid, label, depth, recipe, forced)
		local count = countPassing(g, state, online)
		if count == 0 then return 0 end
		local isOpen = forced or open[gid] == true
		rows[#rows + 1] = { kind = "group", id = gid, label = label, count = count, depth = depth, open = isOpen }
		if not isOpen then return count end
		sortGroup(g, deps.names)
		for _, e in ipairs(g.entries) do
			local ps = people(e, recipe, state, online)
			if #ps > 0 then
				local total = 0
				for _, p in ipairs(ps) do total = total + p.count end
				local row = { kind = "entry", item = e.item, spell = e.spell, recipe = recipe, depth = depth + 1,
					people = ps, count = total, online = ps[1].online }
				rows[#rows + 1] = row
				if #ps == 1 then row.person = ps[1]
				else
					for _, p in ipairs(ps) do p.depth = depth + 2; rows[#rows + 1] = p end
				end
			end
		end
		return count
	end
	-- A top-level group with subgroups; subID(g) gives each subgroup's id.
	local function emitParent(gid, label, subs, subID, recipe)
		if top and top ~= gid then return end
		local header = { kind = "group", id = gid, label = label, count = 0, depth = 0 }
		header.open = top == gid or open[gid] == true
		rows[#rows + 1] = header
		local at = #rows
		for _, g in ipairs(ordered(subs)) do
			local sid = subID(g)
			if not onlySub or onlySub == sid then
				if header.open then
					header.count = header.count + emitGroup(g, sid, g.label, 1, recipe, onlySub == sid)
				else
					header.count = header.count + countPassing(g, state, online)
				end
			end
		end
		if header.count == 0 then table.remove(rows, at) end
	end

	for _, name in ipairs(professionNames()) do
		local gid = "p:" .. name
		emitParent(gid, name, profGroups(name, deps.names), function(g) return gid .. "/" .. g.id end, true)
	end
	emitParent("items", L.CAT_ITEMS, itemGroups(), function(g) return "c:" .. g.id end, false)
	return rows
end

-- Filter menu: one submenu per profession (the whole profession, then each subgroup) and one
-- for items (all, then each class). Leaves carry `full`, the text the button shows.
function Browse.Categories(names)
	sync()
	names = names or { item = function() return nil end, spell = function() return nil end }
	local out = {}
	for _, name in ipairs(professionNames()) do
		local children = { { value = "p:" .. name, label = L.CAT_WHOLE, full = name } }
		for _, g in ipairs(ordered(profGroups(name, names))) do
			children[#children + 1] = { value = "p:" .. name .. "/" .. g.id, label = g.label, full = name .. ": " .. g.label }
		end
		out[#out + 1] = { label = name, children = children }
	end
	local list = ordered(itemGroups())
	if #list > 0 then
		local children = { { value = "items", label = L.CAT_WHOLE, full = L.CAT_ITEMS } }
		for _, g in ipairs(list) do
			children[#children + 1] = { value = "c:" .. g.id, label = g.label, full = L.CAT_ITEMS .. ": " .. g.label }
		end
		out[#out + 1] = { label = L.CAT_ITEMS, children = children }
	end
	return out
end

function Browse.Members(nameOf)
	local out = {}
	for key in pairs(Index.Contributors()) do out[#out + 1] = { value = key, label = nameOf(key) } end
	table.sort(out, function(a, b) return a.label < b.label end)
	return out
end

-- Whether a typed-search result passes the filters (the same filters apply to both modes).
function Browse.Accept(r, state, online, names)
	if not passes(r.key, state, online) then return false end
	local cat = state.cat
	if not cat then return true end
	if r.kind == "craft" then
		-- the profession this crafter published the recipe under (two members may file the same
		-- recipe under two languages' names: each one stays under its own)
		local top, sub = parseCat(cat)
		local prof = top and top:match("^p:(.+)$")
		local rkey = Index.RecipeKey(r.spell, r.item)
		local e = prof and rkey and Index.Professions()[prof] and Index.Professions()[prof][rkey]
		if not (e and e.who[r.key]) then return false end
		if not sub then return true end
		-- the subgroup the recipe is shown in (several kinds can share it, Browse.GroupFor)
		local key, label = Browse.RecipeKind(e, names)
		local g = profGroups(prof, names)[label]
		return sub == "p:" .. prof .. "/" .. (g and g.id or key)
	end
	if cat == "items" then return true end
	local c = Browse.ItemClass(r.item)
	local g = itemGroups()[c.label]
	return cat == "c:" .. (g and g.id or c.id)
end

function Browse.Label(value, options, default)
	for _, o in ipairs(ns.Widgets.Leaves(options)) do if o.value == value then return o.full or o.label end end
	return default
end
