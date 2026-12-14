-- Index: who has each item (bags, bank, worn) and who crafts it, updated per character when its
-- record arrives (no full rebuilds), so tooltip lookups are one table read. Search by item,
-- recipe or name. Pure except the name lookups injected by the panel.
local _, ns = ...
local L = ns.L
local Index = {}
ns.Index = Index

local has = {}       -- itemID -> { [key] = { b, k, e } }
local crafts = {}    -- itemID -> { [key] = recipeID }
local spells = {}    -- recipeID -> { [key] = true }   (every recipe, enchants included)
local spellItem = {} -- recipeID -> crafted itemID (0 for enchants)
local contrib = {}   -- key -> { i = { itemIDs }, r = { recipeIDs } } to undo a character's entries
local tipCache = {}  -- itemID -> { have, craft } | false
-- profession name -> { [rkey] = { spell, item, who = { [key] = true } } }; rkey is the spell id,
-- or -itemID for a recipe the client gave no spell for. Feeds the browse tree.
local profs = {}
local catNames = {}   -- trade-skill category id -> name as some member's client gave it
local dirty = { all = true } -- browse groups to rebuild: "p:<profession>" or "items" -> true

function Index.Clear()
	has, crafts, spells, spellItem, contrib, tipCache = {}, {}, {}, {}, {}, {}
	profs, catNames, dirty = {}, {}, { all = true }
end

-- A positive whole id, or nil: NaN, infinite, fractional or negative ids from a peer are none.
local function id(v)
	v = ns.Finite(v)
	return v and v > 0 and v == math.floor(v) and v or nil
end

function Index.RecipeKey(spell, item)
	if id(spell) then return spell end
	if id(item) then return -item end
	return nil
end

local function remove(key, coll)
	local c = contrib[key]
	if not (c and c[coll]) then return end
	if coll == "i" then
		for _, id in ipairs(c.i) do
			local t = has[id]
			if t then t[key] = nil; if next(t) == nil then has[id] = nil end end
		end
	else
		for _, rid in ipairs(c.r) do
			local s = spells[rid]
			if s then s[key] = nil; if next(s) == nil then spells[rid] = nil end end
		end
		for _, item in ipairs(c.ri or {}) do
			local t = crafts[item]
			if t then
				local rid = t[key]
				t[key] = nil
				if next(t) == nil then crafts[item] = nil end
				-- the spell's output mapping lasts while some crafter still gives that output
				if rid and rid > 0 and spellItem[rid] == item then
					local live = false
					for _, r in pairs(crafts[item] or {}) do if r == rid then live = true; break end end
					if not live then spellItem[rid] = nil end
				end
			end
		end
		for _, pr in ipairs(c.rp or {}) do
			local group = profs[pr[1]]
			local e = group and group[pr[2]]
			if e then
				e.who[key] = nil
				if next(e.who) == nil then group[pr[2]] = nil end
				if next(group) == nil then profs[pr[1]] = nil end
			end
			dirty["p:" .. pr[1]] = true
		end
		c.ri, c.rp = nil, nil
	end
	c[coll] = nil
end

local function addFlat(key, list, field, ids)
	if type(list) ~= "table" then return end
	for i = 1, #list - 1, 2 do
		local item, n = id(list[i]), ns.Finite(list[i + 1])
		if item and n then
			local t = has[item]
			if not t then t = {}; has[item] = t end
			local e = t[key]
			if not e then e = { b = 0, k = 0, e = 0 }; t[key] = e; ids[#ids + 1] = item end
			e[field] = e[field] + n
		end
	end
end

-- Replaces a character's entries for coll ("i" or "r") with those of rec (nil removes them).
function Index.Update(coll, key, rec)
	if coll ~= "i" and coll ~= "r" then return end
	if not ns.Roster.IsMember(key) then rec = nil end   -- a member who left is not shown (Roster.lua)
	remove(key, coll)
	tipCache = {}
	if coll == "i" then dirty.items = true end
	local d = rec and type(rec.d) == "table" and rec.d
	if not d then return end
	contrib[key] = contrib[key] or {}
	if coll == "i" then
		local ids = {}
		addFlat(key, d.b, "b", ids)
		addFlat(key, d.k, "k", ids)
		addFlat(key, d.e, "e", ids)
		contrib[key].i = ids
	else
		-- A recipe is { spellID or 0, crafted itemID or 0 }: the classic window may give no spell id.
		local rids, items, rp = {}, {}, {}
		for _, p in ipairs(type(d.pr) == "table" and d.pr or {}) do
			local x = type(p) == "table" and type(p.x) == "table" and p.x or {}
			local pname = type(p) == "table" and type(p.n) == "string" and p.n ~= "" and p.n or nil
			local group = pname and profs[pname]
			if pname and not group then group = {}; profs[pname] = group end
			if pname then dirty["p:" .. pname] = true end
			-- 0.1.4 records: c[j] = category id of recipe j, cn = { id, name, ... }
			local cats = type(p) == "table" and type(p.c) == "table" and p.c or nil
			local cn = type(p) == "table" and type(p.cn) == "table" and p.cn or {}
			for j = 1, #cn - 1, 2 do
				if id(cn[j]) and type(cn[j + 1]) == "string" and not catNames[cn[j]] then catNames[cn[j]] = cn[j + 1] end
			end
			for i = 1, #x - 1, 2 do
				local rid, item = id(x[i]) or 0, id(x[i + 1]) or 0   -- an unusable id is an unknown one
				local rkey = group and Index.RecipeKey(rid, item)
				if rkey then
					local e = group[rkey]
					if not e then
						e = { spell = type(rid) == "number" and rid > 0 and rid or nil, item = type(item) == "number" and item > 0 and item or nil, who = {} }
						group[rkey] = e
					end
					local cat = cats and cats[(i + 1) / 2]
					if not e.cat and id(cat) then e.cat = cat end
					if not e.who[key] then e.who[key] = true; rp[#rp + 1] = { pname, rkey } end
				end
				if type(rid) == "number" and rid > 0 then
					spells[rid] = spells[rid] or {}
					if not spells[rid][key] then rids[#rids + 1] = rid end
					spells[rid][key] = true
				end
				if type(item) == "number" and item > 0 then
					if type(rid) == "number" and rid > 0 then spellItem[rid] = item end
					crafts[item] = crafts[item] or {}
					if not crafts[item][key] then items[#items + 1] = item end
					crafts[item][key] = type(rid) == "number" and rid or 0
				end
			end
		end
		contrib[key].r, contrib[key].ri, contrib[key].rp = rids, items, rp
	end
end

function Index.Rebuild(recs)
	Index.Clear()
	for key, rec in pairs(recs.i) do Index.Update("i", key, rec) end
	for key, rec in pairs(recs.r) do Index.Update("r", key, rec) end
end

-- Set of character keys holding an item (roster item filter).
function Index.Holders(itemID)
	local out = {}
	for key in pairs(has[itemID] or {}) do out[key] = true end
	return out
end

function Index.Has(itemID) return has[itemID] end
function Index.Items() return has end
function Index.Professions() return profs end
function Index.CategoryName(id) return catNames[id] end

-- Characters that shared anything: { [key] = true }.
function Index.Contributors()
	local out = {}
	for key, c in pairs(contrib) do if c.i or (c.r and (#c.r > 0 or #(c.ri or {}) > 0)) then out[key] = true end end
	return out
end

-- Browse groups changed since the last call ("all" after a rebuild); clears the set.
function Index.TakeDirty()
	local d = dirty
	dirty = {}
	return d
end
function Index.Crafters(itemID) return crafts[itemID] end
function Index.SpellCrafters(spell) return spells[spell] end

---------------------------------------------------------------------------
-- Tooltip lines, cached per item until the next index, record or roster change
---------------------------------------------------------------------------
local MAX_NAMES = 4

-- people: array of { name, online (a boolean: the comparator needs one), n }; online first, then most,
-- then name.
local function joinNames(people, withCount)
	table.sort(people, function(a, b)
		if a.online ~= b.online then return a.online end
		if (a.n or 0) ~= (b.n or 0) then return (a.n or 0) > (b.n or 0) end
		return a.name < b.name
	end)
	local parts = {}
	for i = 1, math.min(#people, MAX_NAMES) do
		local p = people[i]
		parts[i] = (withCount and p.n > 1) and ("%s (%d)"):format(p.name, p.n) or p.name
	end
	local s = table.concat(parts, ", ")
	if #people > MAX_NAMES then s = s .. " " .. ("(+%d)"):format(#people - MAX_NAMES) end
	return s
end

-- nameOf(key) -> short name; online(key) -> bool; skip = our own key, left out of "Lo tienen".
function Index.TooltipLines(itemID, nameOf, online, skip)
	local cached = tipCache[itemID]
	if cached ~= nil then return cached end
	local have, craft
	local t = has[itemID]
	if t then
		local people = {}
		for key, e in pairs(t) do
			if key ~= skip then people[#people + 1] = { name = nameOf(key), online = online(key) and true or false, n = e.b + e.k + e.e } end
		end
		if #people > 0 then have = L.TIP_HAVE:format(joinNames(people, true)) end
	end
	local c = crafts[itemID]
	if c then
		local people = {}
		for key in pairs(c) do   -- our own recipes count here: "can I craft it?" is the question
			people[#people + 1] = { name = nameOf(key), online = online(key) and true or false, n = 0 }
		end
		if #people > 0 then craft = L.TIP_CRAFT:format(joinNames(people, false)) end
	end
	cached = (have or craft) and { have = have, craft = craft } or false
	tipCache[itemID] = cached
	return cached
end

---------------------------------------------------------------------------
-- Search
---------------------------------------------------------------------------
-- "|Hitem:123|h" -> { item = 123 }; "|Henchant:456|h" / "|Hspell:456" -> { spell = 456 }; else text.
function Index.ParseQuery(text)
	if type(text) ~= "string" then return nil end
	local item = text:match("|Hitem:(%d+)") or text:match("^item:(%d+)")
	if item then return { item = tonumber(item) } end
	local spell = text:match("|Henchant:(%d+)") or text:match("|Hspell:(%d+)")
	if spell then return { spell = tonumber(spell) } end
	local t = ns.Fold((text:gsub("^%s+", ""):gsub("%s+$", "")))
	if #t < 2 then return nil end
	return { text = t }
end

local MAX_RESULTS = 200

-- names: { item = fn(id) -> name|nil, spell = fn(id) -> name|nil }; online(key) -> bool;
-- accept(r) -> bool, the panel's filters (optional), applied before the cut so a filtered match
-- past the first MAX_RESULTS rows is kept. Returns results { kind = "has"|"bank"|"worn"|"craft",
-- key, item, spell, count, online }, the number of ids whose name was not loaded yet, how many
-- results passed the filters (more than shown when cut) and how many matched before them.
function Index.Search(q, names, online, accept)
	local out, missing = {}, 0
	local function addItem(id)
		for key, e in pairs(has[id] or {}) do
			if e.b > 0 then out[#out + 1] = { kind = "has", key = key, item = id, count = e.b } end
			if e.k > 0 then out[#out + 1] = { kind = "bank", key = key, item = id, count = e.k } end
			if e.e > 0 then out[#out + 1] = { kind = "worn", key = key, item = id, count = e.e } end
		end
		for key, rid in pairs(crafts[id] or {}) do out[#out + 1] = { kind = "craft", key = key, item = id, spell = rid > 0 and rid or nil, count = 0 } end
	end
	-- the spell's crafted item (holders and crafters) when known, plus its crafters whose client
	-- gave no output for it
	local function addSpell(rid)
		local item, covered = spellItem[rid], {}
		if item and item > 0 then
			for key, r in pairs(crafts[item] or {}) do if r == rid then covered[key] = true end end
			addItem(item)
		end
		for key in pairs(spells[rid] or {}) do
			if not covered[key] then out[#out + 1] = { kind = "craft", key = key, spell = rid, count = 0 } end
		end
	end
	if not q then return out, 0, 0, 0 end
	if q.item then addItem(q.item)
	elseif q.spell then addSpell(q.spell)
	elseif q.text then
		local seen = {}
		local function match(name) return type(name) == "string" and ns.Fold(name):find(q.text, 1, true) ~= nil end
		for id in pairs(has) do
			local name = names.item(id)
			if name == nil then missing = missing + 1 elseif match(name) then seen[id] = true; addItem(id) end
		end
		for id in pairs(crafts) do
			if not seen[id] then
				local name = names.item(id)
				if name == nil then missing = missing + 1 elseif match(name) then seen[id] = true; addItem(id) end
			end
		end
		for rid in pairs(spells) do
			if (spellItem[rid] or 0) == 0 and match(names.spell(rid)) then addSpell(rid) end
		end
	end
	for _, r in ipairs(out) do r.online = online(r.key) and true or false end
	local matched = #out
	if accept then
		local kept = {}
		for _, r in ipairs(out) do if accept(r) then kept[#kept + 1] = r end end
		out = kept
	end
	local total = #out
	local order = { has = 1, worn = 2, bank = 3, craft = 4 }
	table.sort(out, function(a, b)
		if a.online ~= b.online then return a.online end
		if (a.item or 0) ~= (b.item or 0) then return (a.item or 0) < (b.item or 0) end
		if a.kind ~= b.kind then return order[a.kind] < order[b.kind] end
		if a.count ~= b.count then return a.count > b.count end
		return a.key < b.key
	end)
	while #out > MAX_RESULTS do out[#out] = nil end
	return out, missing, total, matched
end

-- Keep the index in step with the records: after a guild change it holds the new guild's records
-- (none while there is no guild), never the old one's.
ns.On("HMD_GUILD", function(_, was)
	if not was then return end   -- the first read at login: HMD_READY builds it
	local g = ns.GuildDB()
	Index.Rebuild(g and g.recs or { i = {}, r = {} })
end)
ns.On("HMD_READY", function()
	local g = ns.GuildDB()
	if g then Index.Rebuild(g.recs) end
end)
ns.On("HMD_RECORD", function(coll, key)
	tipCache = {}   -- a profile carries the name a tooltip shows
	local g = ns.GuildDB()
	if g then Index.Update(coll, key, g.recs[coll][key]) end
end)
-- who is online (the tooltip's order) and who is listed come from the roster
ns.On("HMD_ROSTER", function() tipCache = {} end)
-- a settled roster changed who is a member: the index holds current members only
ns.On("HMD_MEMBERS", function()
	local g = ns.GuildDB()
	if g then Index.Rebuild(g.recs) end
end)
