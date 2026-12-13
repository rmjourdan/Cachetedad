-- Professions data: every profession in the guild grouped Crafting / Gathering / Secondary, who has
-- each one, their skill and where the data comes from (their own Cachetedad, or only the client's
-- guild list). Pure; the tab that shows it is ProfessionsPanel.lua.
local _, ns = ...
local Professions = {}
ns.Professions = Professions

-- Skill line ids (the same in every client language) and their group.
local KIND = {
	[171] = "craft", [164] = "craft", [333] = "craft", [202] = "craft", [165] = "craft", [197] = "craft", [755] = "craft", [773] = "craft",
	[182] = "gather", [186] = "gather", [393] = "gather",
	[185] = "secondary", [129] = "secondary", [356] = "secondary",
}
Professions.KINDS = { "craft", "gather", "secondary" }
Professions.KIND = KIND

-- The skill line of a profession by its icon (a file id, the same in every client language), for
-- records from before 0.3.0 that carry no skill line: without it Skinning, Herbalism and Mining
-- would fall in Crafting.
local ICON_LINE = {
	[136240] = 171, [136241] = 164, [136244] = 333, [136243] = 202, [136247] = 165, [136249] = 197,
	[136246] = 182, [136248] = 186, [134366] = 393,
	[133971] = 185, [135966] = 129, [136245] = 356,
}

-- Professions the client's guild list knows (GetGuildTradeSkillInfo, the guild professions
-- window of later clients): { [skillLineID] = { [key] = skill or false } } and the header names
-- { [skillLineID] = name }. Forever answers IsGuildTradeSkillsEnabled() == false, so expect both
-- to be empty there.
function Professions.ReadGuildList()
	local out, names, current = {}, {}, nil
	for i = 1, math.min(ns.Call(_G.GetNumGuildTradeSkill) or 0, 2000) do
		local skillID, _, _, header, _, _, _, name, fullName, _, _, _, skill = ns.Call(_G.GetGuildTradeSkillInfo, i)
		skillID, header = ns.Clean(skillID), ns.Clean(header)
		if header then
			current = type(skillID) == "number" and skillID or nil
			if current and type(header) == "string" then names[current] = header end
		elseif current then
			local key = ns.NameKey(ns.Clean(fullName) or ns.Clean(name))
			skill = ns.Clean(skill)
			if key then
				out[current] = out[current] or {}
				out[current][key] = type(skill) == "number" and skill or false
			end
		end
	end
	return out, names
end

-- rows: Roster rows; recs: synced records; guildList: ReadGuildList(); myNames: { [id] = name in
-- our language }. Returns { craft = { prof, ... }, gather = ..., secondary = ... } where prof =
-- { key, id, name, icon, kind, members = { { row, r, m, src = "addon" | "list" } } }.
function Professions.Build(rows, recs, guildList, myNames)
	local idOf = {}      -- profession name in any language -> skill line id, learned from records
	for _, rec in pairs(recs.p) do
		for _, p in ipairs(type(rec.d) == "table" and ns.Character.Professions(rec.d) or {}) do
			if p.id and not idOf[p.n] then idOf[p.n] = p.id end
		end
	end
	local byKey, out = {}, { craft = {}, gather = {}, secondary = {} }
	local function prof(id, name, secondary)
		local key = id and ("id:" .. id) or ("n:" .. name)
		local e = byKey[key]
		if not e then
			local kind = id and KIND[id] or (secondary and "secondary" or "craft")
			e = { key = key, id = id, name = (id and myNames[id]) or name, kind = kind, members = {} }
			byKey[key] = e
			table.insert(out[kind], e)
		end
		return e
	end
	local withAddon = {}
	for _, row in ipairs(rows) do
		local rec = recs.p[row.key]
		if rec and type(rec.d) == "table" then
			withAddon[row.key] = true
			for _, p in ipairs(ns.Character.Professions(rec.d)) do
				local e = prof(p.id or idOf[p.n] or ICON_LINE[p.ic], p.n, p.s)
				e.icon = e.icon or p.ic
				e.members[#e.members + 1] = { row = row, r = p.r, m = p.m, src = "addon" }
			end
		end
	end
	for _, row in ipairs(rows) do
		if not withAddon[row.key] then
			for id, who in pairs(guildList or {}) do
				local skill = who[row.key]
				if skill ~= nil then
					local e = prof(id, myNames[id] or ("#" .. id))
					e.members[#e.members + 1] = { row = row, r = skill or nil, src = "list" }
				end
			end
		end
	end
	for _, kind in ipairs(Professions.KINDS) do
		table.sort(out[kind], function(a, b) return a.name < b.name end)
	end
	return out
end

-- Members of one profession with at least min skill (unknown skill only without a minimum),
-- highest skill first, then online, then name.
function Professions.Members(e, min)
	local list = {}
	for _, m in ipairs(e.members) do
		if not min or (m.r and m.r >= min) then list[#list + 1] = m end
	end
	table.sort(list, function(a, b)
		if (a.r or -1) ~= (b.r or -1) then return (a.r or -1) > (b.r or -1) end
		if a.row.online ~= b.row.online then return a.row.online == true end
		return a.row.key < b.row.key
	end)
	return list
end
