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
