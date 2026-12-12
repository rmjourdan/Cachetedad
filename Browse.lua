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

-- The client's item class for an item (instant data, no server query), cached once known.
function Browse.ItemClass(id)
	local c = classes[id]
	if c then return c end
	local instant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
	local _, label, _, _, _, classID = ns.Call(instant, id)
	label, classID = ns.Clean(label), ns.Clean(classID)
	if type(classID) == "number" and type(label) == "string" and label ~= "" then
		c = { id = classID, label = label }
		classes[id] = c
		return c
	end
	return { id = -1, label = L.CAT_OTHER }   -- not cached: the client may know it later
end

local function sync()
	local dirty = Index.TakeDirty()
	if dirty.all then profCache, itemCache = {}, nil; return end
	for gid in pairs(dirty) do
		if gid == "items" then itemCache = nil
		else
			local prof = gid:match("^p:(.+)$")
			if prof then profCache[prof] = nil end
		end
	end
end

local function profGroup(name)
	local g = profCache[name]
	if not g then
		g = { entries = {} }
		for _, e in pairs(Index.Professions()[name] or {}) do
			g.entries[#g.entries + 1] = { spell = e.spell, item = e.item, who = e.who }
		end
		profCache[name] = g
	end
	return g
end

local function itemGroups()
	if not itemCache then
		itemCache = {}
		for id, who in pairs(Index.Items()) do
			local c = Browse.ItemClass(id)
			local g = itemCache[c.id]
			if not g then g = { id = c.id, label = c.label, entries = {} }; itemCache[c.id] = g end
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

-- Item or spell names arrived: groups that sorted unnamed entries last sort again when shown.
function Browse.NamesChanged()
	for _, g in pairs(profCache) do if g.missing then g.sorted = false end end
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

-- state: { cat = nil | "p:<profession>" | "items" | "c:<classID>", member = key, online = bool,
--          open = { [groupID] = true } }
-- deps: { names = { item = fn, spell = fn }, online = fn(key) -> bool }
-- Rows: group { id, label, count, depth, open }; entry { item, spell, recipe, depth, people,
-- person (when only one) }; person { key, online, count, where, depth }.
function Browse.Rows(state, deps)
	sync()
	local rows, online, open = {}, deps.online, state.open or {}
	local cat = state.cat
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

	local names = {}
	for name in pairs(Index.Professions()) do names[#names + 1] = name end
	table.sort(names)
	for _, name in ipairs(names) do
		local gid = "p:" .. name
		if not cat or cat == gid then emitGroup(profGroup(name), gid, name, 0, true, cat == gid) end
	end

	if not cat or cat == "items" or cat:sub(1, 2) == "c:" then
		local list = {}
		for _, g in pairs(itemGroups()) do list[#list + 1] = g end
		table.sort(list, function(a, b) return a.label < b.label end)
		local header = { kind = "group", id = "items", label = L.CAT_ITEMS, count = 0, depth = 0 }
		header.open = cat ~= nil or open.items == true
		rows[#rows + 1] = header
		local at = #rows
		for _, g in ipairs(list) do
			local gid = "c:" .. g.id
			if not cat or cat == "items" or cat == gid then
				if header.open then
					header.count = header.count + emitGroup(g, gid, g.label, 1, false, cat == gid)
				else
					header.count = header.count + countPassing(g, state, online)
				end
			end
		end
		if header.count == 0 then table.remove(rows, at) end
	end
	return rows
end

-- Filter menus: categories present in the index, and the members who shared anything.
function Browse.Categories()
	sync()
	local out = {}
	local names = {}
	for name in pairs(Index.Professions()) do names[#names + 1] = name end
	table.sort(names)
	for _, name in ipairs(names) do out[#out + 1] = { value = "p:" .. name, label = name } end
	local list = {}
	for _, g in pairs(itemGroups()) do list[#list + 1] = g end
	if #list > 0 then
		out[#out + 1] = { value = "items", label = L.CAT_ITEMS }
		table.sort(list, function(a, b) return a.label < b.label end)
		for _, g in ipairs(list) do out[#out + 1] = { value = "c:" .. g.id, label = L.CAT_ITEMS .. ": " .. g.label } end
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
function Browse.Accept(r, state, online)
	if not passes(r.key, state, online) then return false end
	local cat = state.cat
	if not cat then return true end
	if r.kind == "craft" then
		local prof = Index.RecipeProf(Index.RecipeKey(r.spell, r.item))
		return prof ~= nil and cat == "p:" .. prof
	end
	if cat == "items" then return true end
	return cat == "c:" .. Browse.ItemClass(r.item).id
end

function Browse.Label(value, options, default)
	for _, o in ipairs(options) do if o.value == value then return o.label end end
	return default
end
