-- Missing recipes: what the client and, when installed, Polestar can tell about the recipes a
-- character still lacks. This file starts with the probe that shows what this client really
-- returns (/kht probe recetas), so the view is built on evidence.
local _, ns = ...
local L = ns.L
local Missing = {}
ns.Missing = Missing

local function raw(v)
	if ns.IsSecret(v) then return "secret" end
	local t = type(v)
	if t == "table" then
		local n = 0
		for _ in pairs(v) do n = n + 1 end
		return "table#" .. n
	end
	if t == "string" then return '"' .. v:gsub("|", "||"):gsub("\n", "\\n"):sub(1, 160) .. '"' end
	return tostring(v)
end

-- "k=v k=v" for a table's scalar fields, sorted, nested tables summarised.
local function fields(t)
	if type(t) ~= "table" then return raw(t) end
	local keys = {}
	for k in pairs(t) do keys[#keys + 1] = tostring(k) end
	table.sort(keys)
	local out = {}
	for _, k in ipairs(keys) do
		local v = t[k]
		if v == nil then v = t[tonumber(k)] end
		out[#out + 1] = k .. "=" .. raw(v)
	end
	return table.concat(out, " ")
end

-- Polestar, an optional addon: its global and its documented APIs, nil when missing.
function Missing.Polestar()
	local P = _G.Polestar
	if type(P) ~= "table" then return nil end
	return P
end

-- Codex loads on demand (Polestar's own Load); never from combat.
function Missing.Codex()
	local P = Missing.Polestar()
	local C = P and P.Codex
	if type(C) ~= "table" then return nil end
	if ns.Call(C.IsLoaded) then return C end
	if ns.Call(_G.InCombatLockdown) then return nil end
	if ns.Call(C.Load) then return C end
	return nil
end

-- /kht probe recetas: for the open profession window, what the client returns about learned
-- and unlearned recipes, and what Polestar knows. Printed and kept in CachetedadDB.probe so
-- it can be pasted or sent as the SavedVariables file.
function Missing.Probe()
	local lines = {}
	local function add(s) lines[#lines + 1] = s end
	local T = C_TradeSkillUI
	add(("probe recipes %s %s"):format(ns.VERSION, tostring(ns.Call(_G.GetLocale))))
	local apis = {}
	for _, name in ipairs({ "GetAllRecipeIDs", "GetFilteredRecipeIDs", "GetRecipeInfo", "GetRecipeSchematic",
		"GetRecipeSourceText", "GetRecipeRequirements", "GetRecipeItemLink", "GetRecipeLink", "GetCategoryInfo",
		"GetBaseProfessionInfo", "GetChildProfessionInfo", "GetProfessionInfoBySkillLineID" }) do
		apis[#apis + 1] = name .. "=" .. ((T and type(T[name]) == "function") and "y" or "n")
	end
	add("C_TradeSkillUI " .. table.concat(apis, " "))
	add(("classic GetNumTradeSkills=%s GetTradeSkillLine=%s GetNumCrafts=%s"):format(
		raw(ns.Call(_G.GetNumTradeSkills)), raw(ns.Call(_G.GetTradeSkillLine)), raw(ns.Call(_G.GetNumCrafts))))
	local base = T and ns.Call(T.GetBaseProfessionInfo)
	add("base " .. fields(base))
	local ids = T and (ns.Call(T.GetAllRecipeIDs) or {}) or {}
	local filtered = T and ns.Call(T.GetFilteredRecipeIDs)
	local learned, unlearned, other, firstLearned, firstUnlearned = 0, 0, 0, nil, {}
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		local info = ns.Call(T.GetRecipeInfo, id)
		if type(info) == "table" and info.learned == true then
			learned = learned + 1
			firstLearned = firstLearned or id
		elseif type(info) == "table" and info.learned == false then
			unlearned = unlearned + 1
			if #firstUnlearned < 3 then firstUnlearned[#firstUnlearned + 1] = id end
		else
			other = other + 1
		end
	end
	add(("recipes all=%d filtered=%s learned=%d unlearned=%d noinfo=%d"):format(type(ids) == "table" and #ids or 0,
		type(filtered) == "table" and tostring(#filtered) or raw(filtered), learned, unlearned, other))
	local sample = {}
	for _, id in ipairs(firstUnlearned) do sample[#sample + 1] = id end
	if firstLearned then sample[#sample + 1] = firstLearned end
	for _, id in ipairs(sample) do
		add(("recipe %d info: %s"):format(id, fields(ns.Call(T.GetRecipeInfo, id))))
		add(("recipe %d source: %s"):format(id, raw(ns.Call(T.GetRecipeSourceText, id))))
		local sch = ns.Call(T.GetRecipeSchematic, id, false)
		add(("recipe %d schematic: outputItemID=%s recipeType=%s"):format(id, raw(type(sch) == "table" and sch.outputItemID),
			raw(type(sch) == "table" and sch.recipeType)))
		local req = ns.Call(T.GetRecipeRequirements, id)
		if type(req) == "table" then
			local parts = {}
			for _, r in ipairs(req) do parts[#parts + 1] = fields(r) end
			add(("recipe %d requirements: %s"):format(id, table.concat(parts, " / ")))
		end
		add(("recipe %d links: item=%s recipe=%s"):format(id, raw(ns.Call(T.GetRecipeItemLink, id)), raw(ns.Call(T.GetRecipeLink, id))))
	end

	local P = Missing.Polestar()
	local navAPI = P and type(P.Nav) == "table" and P.Nav.API
	add(("polestar=%s nav.api=%s lookup.sources=%s"):format(P and "y" or "n", navAPI and tostring(navAPI.version) or "n",
		(P and type(P.Lookup) == "table" and type(P.Lookup.Sources) == "function") and "y" or "n"))
	local C = P and Missing.Codex()
	add("codex=" .. (C and "loaded" or "n"))
	local line = type(base) == "table" and (ns.Clean(base.professionID) or ns.Clean(base.skillLineID)) or nil
	if C and line then
		local prof = ns.Call(C.Profession, line)
		add(("codex profession %s: %s"):format(tostring(line), fields(prof)))
	end
	if C then
		for _, id in ipairs(firstUnlearned) do
			local items = ns.Call(C.RecipeItems, id)
			local trainers = ns.Call(C.RecipeTrainers, id)
			add(("codex recipe %d: items=%s trainers=%s"):format(id, fields(items), fields(trainers)))
			local item = type(items) == "table" and items[1]
			local rows = item and P.Lookup and ns.Call(P.Lookup.Sources, "recipe", item, true)
			if type(rows) == "table" and rows[1] then
				local r = rows[1]
				add(("codex recipe %d source[1] of %d: type=%s label=%s zone=%s map=%s x=%s y=%s available=%s why=%s"):format(id, #rows,
					raw(r.type), raw(r.label), raw(r.zone), raw(r.map), raw(r.x), raw(r.y), raw(r.available), raw(r.whyText)))
			end
		end
	end
	if learned + unlearned + other == 0 then add(L.PROBE_OPEN_WINDOW) end
	ns.db.probe = { at = ns.Now(), lines = lines }
	for _, s in ipairs(lines) do ns.Print(s) end
	ns.Print(L.PROBE_SAVED)
end

---------------------------------------------------------------------------
-- Capture: while a profession window is open, the recipes the client lists as not learned.
-- Kept per character in CachetedadDB.missing[charKey][profession] = { at, list = { { s, i, src } } }
-- (s spell/recipe id, i crafted item or 0, src the client's source text or nil). Local only:
-- nothing here is synced.
---------------------------------------------------------------------------
local MAX_MISSING = 800

local function plain(text)
	if type(text) ~= "string" or ns.IsSecret(text) then return nil end
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|n", " · "):gsub("|T.-|t", ""):gsub("%s+", " ")
	text = text:gsub("^%s+", ""):gsub("%s+$", "")
	return text ~= "" and text or nil
end

function Missing.Capture(prof)
	local T = C_TradeSkillUI
	if not (T and ns.db and ns.me and type(prof) == "string" and prof ~= "") then return end
	local ids = ns.Call(T.GetAllRecipeIDs)
	if type(ids) ~= "table" then return end
	local list = {}
	for _, id in ipairs(ids) do
		local info = ns.Call(T.GetRecipeInfo, id)
		if type(info) == "table" and info.learned == false and #list < MAX_MISSING then
			local sch = ns.Call(T.GetRecipeSchematic, id, false)
			local item = type(sch) == "table" and ns.Clean(sch.outputItemID) or 0
			list[#list + 1] = { s = id, i = type(item) == "number" and item or 0, src = plain(ns.Call(T.GetRecipeSourceText, id)) }
		end
	end
	ns.db.missing = ns.db.missing or {}
	local mine = ns.db.missing[ns.me.key] or {}
	ns.db.missing[ns.me.key] = mine
	-- an empty answer after a full one is a window still loading, not every recipe learned
	if #list == 0 and mine[prof] and #mine[prof].list > 0 then return end
	mine[prof] = { at = ns.Now(), list = list }
end

---------------------------------------------------------------------------
-- The list: client data first, Polestar (optional, read at runtime, never copied) for where
-- each recipe comes from and for the recipes the client does not list.
---------------------------------------------------------------------------
Missing.SOURCES = { "trainer", "vendor", "quest", "drop", "object", "craft", "other", "unknown" }
local ORDER = {}
for i, s in ipairs(Missing.SOURCES) do ORDER[s] = i end
local KNOWN_TYPES = { trainer = true, vendor = true, quest = true, drop = true, object = true, craft = true }

local function learnedSet(prof)
	local g = ns.GuildDB()
	local rec = g and ns.me and g.recs.r[ns.me.key]
	local set = {}
	for _, p in ipairs(rec and type(rec.d) == "table" and type(rec.d.pr) == "table" and rec.d.pr or {}) do
		if type(p) == "table" and p.n == prof and type(p.x) == "table" then
			for i = 1, #p.x - 1, 2 do
				if type(p.x[i]) == "number" and p.x[i] > 0 then set[p.x[i]] = true end
			end
		end
	end
	return set
end

local function lineOf(prof)
	for line, name in pairs(ns.Collect.SkillLines()) do if name == prof then return line end end
	return nil
end

local function rankOf(prof)
	for _, p in ipairs(ns.Collect.Professions()) do if p.n == prof then return p.r end end
	return nil
end

-- Polestar's recipe items for a skill line, when the client lists no missing recipes:
-- { { s = spell, item = recipe item } }. Cached per line for the session.
local codexByLine = {}
local function codexRecipes(C, line)
	if codexByLine[line] then return codexByLine[line] end
	local out = {}
	if type(C.Each) == "function" then
		ns.Call(C.Each, "recipe", function(id)
			local it = ns.Call(C.Item, id)
			if type(it) == "table" and it.reqSkill == line and type(it.spell) == "number" then
				out[#out + 1] = { s = it.spell, recipeItem = id }
			end
		end)
	end
	codexByLine[line] = out
	return out
end

local function bestRow(rows)
	if type(rows) ~= "table" then return nil end
	for _, r in ipairs(rows) do if type(r) == "table" and r.available ~= false then return r end end
	return type(rows[1]) == "table" and rows[1] or nil
end

local function fraction(v)
	if type(v) ~= "number" then return nil end
	if v > 1 then v = v / 100 end
	return (v >= 0 and v <= 1) and v or nil
end

-- Where a recipe comes from, from Polestar: fills e.type, e.where, e.map/x/y, e.available, e.why,
-- e.reqSkill, e.recipeItem.
local function enrich(e, P, C)
	local items = ns.Call(C.RecipeItems, e.s)
	e.recipeItem = e.recipeItem or (type(items) == "table" and items[1]) or nil
	local itemRec = e.recipeItem and ns.Call(C.Item, e.recipeItem)
	if type(itemRec) == "table" and type(itemRec.reqSkillRank) == "number" then e.reqSkill = itemRec.reqSkillRank end
	local trainers = ns.Call(C.RecipeTrainers, e.s)
	local row, kind
	if type(trainers) == "table" and trainers[1] and type(P.Lookup) == "table" then
		row = bestRow(ns.Call(P.Lookup.Sources, "npc", trainers[1], true))
		kind = "trainer"
		if not row then row = { label = ns.Call(C.Name, "npc", trainers[1]) } end
	end
	if not row and e.recipeItem and type(P.Lookup) == "table" then
		row = bestRow(ns.Call(P.Lookup.Sources, "recipe", e.recipeItem, true))
		kind = row and row.type
	end
	if not row then return end
	e.type = KNOWN_TYPES[kind] and kind or "other"
	local where = {}
	if type(row.label) == "string" and row.label ~= "" then where[#where + 1] = row.label end
	if type(row.zone) == "string" and row.zone ~= "" then where[#where + 1] = row.zone end
	if #where > 0 then e.where = table.concat(where, " - ") end
	e.map, e.x, e.y = type(row.map) == "number" and row.map or nil, fraction(row.x), fraction(row.y)
	if not (e.map and e.x and e.y) then e.map, e.x, e.y = nil, nil, nil end
	e.available = row.available
	e.why = type(row.whyText) == "string" and row.whyText or nil
end

local enriched = {}   -- spell -> Polestar's fields for it, this session
local ENRICHED = { "recipeItem", "reqSkill", "type", "where", "map", "x", "y", "available", "why" }

-- Recipe items are tradeable unless bind on pickup (client data, when the item is cached).
local function tradeable(item)
	if not item then return nil end
	local bind = select(14, ns.Call(_G.GetItemInfo, item))
	bind = ns.Clean(bind)
	if type(bind) ~= "number" then return nil end
	return bind ~= 1
end

-- Missing recipes of one of our professions, sorted learnable first:
-- { s, i, recipeItem, name?, type, where, map, x, y, reqSkill, available, why, tradeable,
--   learnable, crafters = { key... }, holders = { key... } }, plus how the list was built
-- ("client", "polestar" or nil when nothing is known).
function Missing.List(prof)
	local mine = ns.db and ns.me and ns.db.missing and ns.db.missing[ns.me.key]
	local client = mine and mine[prof]
	local P = Missing.Polestar()
	local C = P and Missing.Codex()
	local known = learnedSet(prof)
	local base, from = {}, nil
	if client and #client.list > 0 then
		from = "client"
		for _, m in ipairs(client.list) do
			if not known[m.s] then base[#base + 1] = { s = m.s, i = m.i ~= 0 and m.i or nil, src = m.src } end
		end
	elseif C then
		local line = lineOf(prof)
		if line then
			from = "polestar"
			for _, m in ipairs(codexRecipes(C, line)) do
				if not known[m.s] then base[#base + 1] = { s = m.s, recipeItem = m.recipeItem } end
			end
		end
	end
	local rank = rankOf(prof)
	local Index = ns.Index
	for _, e in ipairs(base) do
		if C then
			-- Polestar's answer per recipe is kept for the session: its route planner is not cheap
			-- and this list is rebuilt on every guild update while the tab is open
			local done = enriched[e.s]
			if not done then
				done = { s = e.s, recipeItem = e.recipeItem }
				enrich(done, P, C)
				enriched[e.s] = done
			end
			for _, k in ipairs(ENRICHED) do e[k] = done[k] end
		end
		e.type = e.type or "unknown"
		e.where = e.where or e.src
		e.tradeable = tradeable(e.recipeItem)
		e.learnable = e.available ~= false and (e.reqSkill == nil or (rank ~= nil and rank >= e.reqSkill))
		e.crafters, e.holders = {}, {}
		for key in pairs(Index.SpellCrafters(e.s) or {}) do
			if key ~= ns.me.key then e.crafters[#e.crafters + 1] = key end
		end
		for key in pairs(e.recipeItem and Index.Has(e.recipeItem) or {}) do
			if key ~= ns.me.key then e.holders[#e.holders + 1] = key end
		end
		table.sort(e.crafters)
		table.sort(e.holders)
	end
	return base, from
end

-- Sorted for display: learnable now first, then by source, required skill and name.
function Missing.Sort(list, nameOf)
	local names = {}
	for _, e in ipairs(list) do names[e] = (nameOf(e) or ""):lower() end
	table.sort(list, function(a, b)
		if a.learnable ~= b.learnable then return a.learnable end
		if a.type ~= b.type then return (ORDER[a.type] or 99) < (ORDER[b.type] or 99) end
		if (a.reqSkill or 9999) ~= (b.reqSkill or 9999) then return (a.reqSkill or 9999) < (b.reqSkill or 9999) end
		if names[a] ~= names[b] then return names[a] < names[b] end
		return a.s < b.s
	end)
	return list
end

function Missing.Filter(list, source)
	if not source then return list end
	local out = {}
	for _, e in ipairs(list) do if e.type == source then out[#out + 1] = e end end
	return out
end

-- Polestar travel (optional): only Polestar.Nav.API, and only when it is loaded.
function Missing.CanTravel()
	local P = Missing.Polestar()
	local api = P and type(P.Nav) == "table" and P.Nav.API
	return type(api) == "table" and type(api.Navigate) == "function"
end

function Missing.Travel(e, title)
	if not (Missing.CanTravel() and e and e.map and e.x and e.y) then return false end
	return ns.Call(_G.Polestar.Nav.API.Navigate, "Cachetedad", e.map, e.x, e.y, title) == true
end

-- Professions we can show: our primary ones.
function Missing.Professions()
	local out = {}
	for _, p in ipairs(ns.Collect.Professions()) do if not p.s then out[#out + 1] = p.n end end
	return out
end
