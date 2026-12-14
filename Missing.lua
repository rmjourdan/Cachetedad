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
	add("child " .. fields(T and ns.Call(T.GetChildProfessionInfo)))
	local profName, profLine, via = ns.Collect.OpenProfession()
	add(("open profession name=%s line=%s via=%s"):format(raw(profName), raw(profLine), tostring(via)))
	local skill = {}
	for line, n in pairs(ns.Collect.SkillLines()) do
		skill[#skill + 1] = line .. "=" .. raw(n)
		if line == profLine then add(("by skill line %d: %s"):format(line, fields(T and ns.Call(T.GetProfessionInfoBySkillLineID, line)))) end
	end
	table.sort(skill)
	add("skill lines " .. table.concat(skill, " "))
	add("enum difficulty " .. fields(Enum and Enum.TradeskillRelativeDifficulty))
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
	-- what could make the unlearned total larger than what this character can learn
	local rank
	for _, p in ipairs(ns.Collect.Professions()) do if p.n == profName then rank = p.r end end
	local learnedNames, seen, asLearned, twice, noPrefix, grey, diff = {}, {}, 0, 0, 0, 0, {}
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		local info = ns.Call(T.GetRecipeInfo, id)
		if type(info) == "table" and info.learned == true then learnedNames[tostring(info.name)] = true end
	end
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		local info = ns.Call(T.GetRecipeInfo, id)
		if type(info) == "table" and info.learned == false then
			local n = tostring(info.name)
			if learnedNames[n] then asLearned = asLearned + 1 elseif seen[n] then twice = twice + 1 end
			seen[n] = true
			local link = ns.Call(T.GetRecipeLink, id)
			if type(profName) == "string" and type(link) == "string" and not link:find("[" .. profName .. ": ", 1, true) then noPrefix = noPrefix + 1 end
			local d = tostring(info.relativeDifficulty)
			diff[d] = (diff[d] or 0) + 1
			if type(info.maxTrivialLevel) == "number" and rank and info.maxTrivialLevel <= rank then grey = grey + 1 end
		end
	end
	local hist = {}
	for d, c in pairs(diff) do hist[#hist + 1] = d .. "=" .. c end
	table.sort(hist)
	add(("same name as learned=%d same name twice=%d no profession prefix=%d"):format(asLearned, twice, noPrefix))
	add(("difficulty %s grey<=skill=%d skill=%s"):format(table.concat(hist, " "), grey, raw(rank)))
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
	if C and profLine then add(("codex profession %d: %s"):format(profLine, fields(ns.Call(C.Profession, profLine)))) end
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
			for _, npc in ipairs(type(trainers) == "table" and trainers or {}) do
				local tr = P.Lookup and ns.Call(P.Lookup.Sources, "npc", npc, true)
				local n, ok = 0, 0
				for _, r in ipairs(type(tr) == "table" and tr or {}) do
					n = n + 1
					if type(r) == "table" and r.available ~= false then ok = ok + 1 end
				end
				local r = type(tr) == "table" and type(tr[1]) == "table" and tr[1] or {}
				add(("trainer %d rows=%d available=%d first: type=%s label=%s zone=%s why=%s"):format(npc, n, ok, raw(r.type), raw(r.label),
					raw(r.zone), raw(r.whyText)))
			end
		end
	end
	-- the list as the tab builds it, Polestar read in full: how many rows it hides and why
	if profName then
		Missing.Capture(profName)
		local hv, hu = 0, 0
		for _, e in ipairs((Missing.List(profName, math.huge))) do
			if e.hidden == "variant" then hv = hv + 1 elseif e.hidden == "unavailable" then hu = hu + 1 end
		end
		add(("hidden variant=%d unavailable=%d"):format(hv, hu))
	end
	if learned + unlearned + other == 0 then add(L.PROBE_OPEN_WINDOW) end
	ns.db.probe = { at = ns.Now(), lines = lines }
	for _, s in ipairs(lines) do ns.Print(s) end
	ns.Print(L.PROBE_SAVED)
end

---------------------------------------------------------------------------
-- Capture: while a profession window is open, the recipes the client lists as not learned.
-- Kept per character in CachetedadDB.missing[charKey][profession] = { at, list = { { s, i, src, n, t, v } } }
-- (s spell/recipe id, i crafted item or 0, src the client's source text or nil, n the client's
-- recipe name, t its grey (maxTrivialLevel) skill, v = 1 when a learned recipe has the same name
-- (a variant), w = 1 when another unlearned recipe has the same name: which of the two this
-- character can learn is unknown, so both stay shown, c its trade-skill category id (0.3.2)).
-- 0.2.0 entries have only s, i, src: Missing.List works the names out again from spell names.
-- Local only: nothing here is synced.
---------------------------------------------------------------------------
local MAX_MISSING = 800

local function named(v)
	v = ns.Clean(v)
	return (type(v) == "string" and v ~= "") and v or nil
end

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
	local list, infos, learnedNames, unlearnedNames, answered = {}, {}, {}, {}, {}
	for _, id in ipairs(ids) do
		local info = ns.Call(T.GetRecipeInfo, id)
		if type(info) == "table" and type(info.learned) == "boolean" then answered[id] = true end
		if type(info) == "table" then
			infos[#infos + 1] = { id, info }
			local n = named(info.name)
			if n and info.learned == true then learnedNames[n] = true end
			if n and info.learned == false then unlearnedNames[n] = (unlearnedNames[n] or 0) + 1 end
		end
	end
	local mine = ns.TableIn(ns.TableIn(ns.db, "missing"), ns.me.key)
	local prev = type(mine[prof]) == "table" and type(mine[prof].list) == "table" and mine[prof].list or nil
	-- a recipe this read did not answer for (not listed, or no learned / not learned yet: the id
	-- list may be short, the window still loading) keeps what the last read said about it, and
	-- comes first, so a partial answer never drops a row, not even at the cap
	for _, e in ipairs(prev or {}) do
		if type(e) == "table" and not answered[e.s] and #list < MAX_MISSING then list[#list + 1] = e end
	end
	-- what this read could not say about a recipe (no schematic, no name, ...) comes from the
	-- last read of the same spell, so a partial answer never turns a known output into 0
	local was = {}
	for _, e in ipairs(prev or {}) do if type(e) == "table" and e.s ~= nil then was[e.s] = e end end
	for _, p in ipairs(infos) do
		local id, info = p[1], p[2]
		if info.learned == false and #list < MAX_MISSING then
			local sch = ns.Call(T.GetRecipeSchematic, id, false)
			local item = type(sch) == "table" and ns.Clean(sch.outputItemID) or 0
			local n, t = named(info.name), ns.Clean(info.maxTrivialLevel)
			local c = ns.Clean(info.categoryID)
			local o = was[id] or {}
			item = type(item) == "number" and item > 0 and item or (type(o.i) == "number" and o.i) or 0
			list[#list + 1] = { s = id, i = item, src = plain(ns.Call(T.GetRecipeSourceText, id)) or o.src,
				n = n or o.n, t = type(t) == "number" and t > 0 and t or o.t, v = (n and learnedNames[n]) and 1 or (not n and o.v) or nil,
				w = (n and not learnedNames[n] and unlearnedNames[n] > 1) and 1 or (not n and o.w) or nil,
				c = type(c) == "number" and c > 0 and c or o.c }
		end
	end
	-- an empty answer after a full one is a window still loading, not every recipe learned
	if #list == 0 and prev and #prev > 0 then return end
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

-- Spell names from the client, cached for the session (recipe ids are spell ids).
local spellNames = {}
function Missing.SpellName(id)
	local n = spellNames[id]
	if n == nil then
		n = ns.Call(C_Spell and C_Spell.GetSpellName, id)
		if n == nil then n = ns.Call(_G.GetSpellInfo, id) end
		n = ns.Clean(n)
		n = (type(n) == "string" and n ~= "") and n or false
		if n then spellNames[id] = n end
	end
	return n or nil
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
		-- several trainers (one per faction, say): the first one available to this character wins
		kind = "trainer"
		local first
		for _, npc in ipairs(trainers) do
			local r = bestRow(ns.Call(P.Lookup.Sources, "npc", npc, true))
			if r and r.available ~= false then row = r; break end
			first = first or r
		end
		if not row and first and first.available == false then e.trainersOff = true end
		row = row or first or { label = ns.Call(C.Name, "npc", trainers[1]) }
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
local ENRICHED = { "recipeItem", "reqSkill", "type", "where", "map", "x", "y", "available", "why", "trainersOff" }

-- Recipe items are tradeable unless bind on pickup (client data, when the item is cached).
local function tradeable(item)
	if not item then return nil end
	local bind = select(14, ns.Call(_G.GetItemInfo, item))
	bind = ns.Clean(bind)
	if type(bind) ~= "number" then return nil end
	return bind ~= 1
end

-- How sure we are this character can learn it now: 1 yes (Polestar's required skill is met, or
-- the client's grey level is within the skill, which is above any requirement), 3 no (skill too
-- low, or Polestar says no source is available to us), 2 unknown.
local function tier(e, rank)
	if e.available == false then return 3 end
	if e.reqSkill then return (rank and rank >= e.reqSkill) and 1 or 3 end
	if e.trivial and rank and rank >= e.trivial then return 1 end
	return 2
end

-- Polestar's answers cost a route lookup each: at most this many new ones per call.
local BUDGET = 40

-- Missing recipes of one of our professions:
-- { s, i, recipeItem, name, trivial, type, where, map, x, y, reqSkill, available, why, tradeable,
--   tier, learnable, hidden ("variant" / "unavailable" / nil), crafters = { key... },
--   holders = { key... } }, how the list was built ("client", "polestar" or nil when nothing is
-- known) and how many recipes still wait for Polestar (call again).
function Missing.List(prof, budget)
	local mine = ns.db and ns.me and ns.db.missing and ns.db.missing[ns.me.key]
	local client = type(mine) == "table" and type(mine[prof]) == "table" and type(mine[prof].list) == "table" and mine[prof] or nil
	local P = Missing.Polestar()
	local C = P and Missing.Codex()
	local known = learnedSet(prof)
	local base, from = {}, nil
	if client and #client.list > 0 then
		from = "client"
		for _, m in ipairs(client.list) do
			if not known[m.s] then
				base[#base + 1] = { s = m.s, i = m.i ~= 0 and m.i or nil, src = m.src, name = m.n, trivial = m.t, variant = m.v,
					twin = m.w, cat = m.c }
			end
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
	-- Variants and twins from names, so a capture made before 0.2.1 (no names) or while the window
	-- was still loading hides the same recipes a fresh one would.
	local learnedNames, counts = {}, {}
	for spell in pairs(known) do
		local n = Missing.SpellName(spell)
		if n then learnedNames[n] = true end
	end
	for _, e in ipairs(base) do
		e.name = e.name or Missing.SpellName(e.s)
		if e.name then counts[e.name] = (counts[e.name] or 0) + 1 end
	end
	for _, e in ipairs(base) do
		if e.name and learnedNames[e.name] then e.variant = e.variant or 1 end
		if e.name and not e.variant and counts[e.name] > 1 then e.twin = e.twin or 1 end
	end
	local rank = rankOf(prof)
	local Index = ns.Index
	local left, pending = budget or BUDGET, 0
	for _, e in ipairs(base) do
		if C then
			-- Polestar's answer per recipe is kept for the session: its route planner is not cheap
			-- and this list is rebuilt on every guild update while the tab is open
			local done = enriched[e.s]
			if not done and left > 0 then
				left = left - 1
				done = { s = e.s, recipeItem = e.recipeItem }
				enrich(done, P, C)
				enriched[e.s] = done
			end
			if done then
				for _, k in ipairs(ENRICHED) do e[k] = done[k] end
			else
				pending = pending + 1
			end
		end
		e.type = e.type or "unknown"
		e.where = e.where or e.src
		e.tradeable = tradeable(e.recipeItem)
		e.tier = tier(e, rank)
		e.learnable = e.tier < 3
		-- hidden only on a clear signal: a learned recipe has the name, or every trainer that teaches
		-- it is unavailable to us (another faction's); a reputation- or level-gated source stays shown
		e.hidden = (e.variant and "variant") or (e.trainersOff and "unavailable") or nil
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
	return base, from, pending
end

-- Sorted for display: learnable now first, then unknown, then not yet; inside each, by source,
-- required skill (else grey level) and name. col ("name", "type", "where", "info", "guild")
-- sorts by that column first, desc reverses it.
function Missing.Sort(list, nameOf, col, desc)
	local names = {}
	for _, e in ipairs(list) do names[e] = (nameOf(e) or ""):lower() end
	local function skill(e) return e.reqSkill or e.trivial or 9999 end
	local function help(e) return #e.crafters + #e.holders end
	local by = {
		name = function(a, b) return names[a] < names[b] end,
		type = function(a, b) return (ORDER[a.type] or 99) < (ORDER[b.type] or 99) end,
		where = function(a, b) return (a.where or "~"):lower() < (b.where or "~"):lower() end,
		info = function(a, b) return skill(a) < skill(b) end,
		guild = function(a, b) return help(a) > help(b) end,
	}
	local first = by[col]
	table.sort(list, function(a, b)
		if first then
			local x, y = first(a, b), first(b, a)
			if x ~= y then if desc then return y end return x end
		end
		if a.tier ~= b.tier then return a.tier < b.tier end
		if a.type ~= b.type then return (ORDER[a.type] or 99) < (ORDER[b.type] or 99) end
		if skill(a) ~= skill(b) then return skill(a) < skill(b) end
		if names[a] ~= names[b] then return names[a] < names[b] end
		return a.s < b.s
	end)
	return list
end

-- What each recipe is for, with the "Who has it" tab's derivation (Browse.RecipeKind): the
-- trade-skill category only when this client names it and the list spans more than one (Forever
-- files a whole profession under one), else the crafted item's slot or class, else the enchant
-- name. Sets e.group (stable key) and e.groupLabel.
function Missing.Group(list, names)
	local T, cats, n = C_TradeSkillUI, {}, 0
	for _, e in ipairs(list) do
		if e.cat and cats[e.cat] == nil then
			local ci = T and ns.Call(T.GetCategoryInfo, e.cat)
			local label = type(ci) == "table" and ns.Clean(ci.name)
			cats[e.cat] = type(label) == "string" and label ~= "" or false
			if cats[e.cat] then n = n + 1 end
		end
	end
	for _, e in ipairs(list) do
		local cat = n > 1 and e.cat and cats[e.cat] and e.cat or nil
		e.group, e.groupLabel = ns.Browse.RecipeKind({ cat = cat, item = e.i, spell = not e.i and e.s or nil }, names)
	end
	return list
end

-- Rows for the list: one header per group (closed ones without their recipes) when there is more
-- than one group, else the recipes alone. One group per label (Browse.GroupFor), "Other" last;
-- recipes keep their order.
-- open: a search shows every group open.
function Missing.Rows(list, closed, open)
	local groups, order = {}, {}
	for _, e in ipairs(list) do
		local fresh = groups[e.groupLabel] == nil
		local g = ns.Browse.GroupFor(groups, e.group, e.groupLabel)
		if fresh then order[#order + 1] = g end
		g.entries[#g.entries + 1] = e
	end
	if #order <= 1 then return list end
	table.sort(order, function(a, b)
		local oa, ob = ns.Browse.IsLast(a), ns.Browse.IsLast(b)
		if oa ~= ob then return ob end
		return a.label < b.label
	end)
	local rows = {}
	for _, g in ipairs(order) do
		local isOpen = open or not (closed and closed[g.id])
		rows[#rows + 1] = { kind = "group", id = g.id, label = g.label, count = #g.entries, open = isOpen }
		if isOpen then for _, e in ipairs(g.entries) do rows[#rows + 1] = e end end
	end
	return rows
end

-- Recipes matching typed text (name) or a shift-clicked item / recipe link.
function Missing.Search(list, text, nameOf)
	local q = ns.Index.ParseQuery(text)
	if not q then return list end
	local out = {}
	for _, e in ipairs(list) do
		local keep
		if q.item then keep = e.i == q.item or e.recipeItem == q.item
		elseif q.spell then keep = e.s == q.spell
		else keep = (nameOf(e) or ""):lower():find(q.text, 1, true) ~= nil end
		if keep then out[#out + 1] = e end
	end
	return out
end

-- How many recipes each source has: { [type] = n }.
function Missing.SourceCounts(list)
	local out = {}
	for _, e in ipairs(list) do out[e.type] = (out[e.type] or 0) + 1 end
	return out
end

-- By source; hidden ones (variants, trainers not available to us) only with showHidden.
function Missing.Filter(list, source, showHidden)
	local out = {}
	for _, e in ipairs(list) do
		if (not source or e.type == source) and (showHidden or not e.hidden) then out[#out + 1] = e end
	end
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
