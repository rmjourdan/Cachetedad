-- Character data: readers of what one member shared (gear with item level and enchants, stats,
-- talents per tree, professions with their place in the guild, data age). Pure, and they only
-- trust numbers and short strings from peers. The page that shows them is CharacterPanel.lua.
local _, ns = ...
local L = ns.L
local Character = {}
ns.Character = Character

local function num(v) return ns.Finite(v) end
local function str(v) return type(v) == "string" and v ~= "" and #v <= 60 and v or nil end

-- A peer's profile data table, or an empty one.
function Character.Data(g, key)
	local rec = g and g.recs.p[key]
	return rec and type(rec.d) == "table" and rec.d or {}
end

-- { [slot] = { id, ilvl, ench, suffix } } from the flat g list.
function Character.Gear(d)
	local out, g = {}, type(d.g) == "table" and d.g or {}
	for i = 1, #g - 4, 5 do
		local slot, id = num(g[i]), num(g[i + 1])
		if slot and slot >= 1 and slot <= 19 and slot == math.floor(slot) and id and id > 0 and id == math.floor(id) then
			local e = { id = id, ilvl = num(g[i + 2]) or 0, ench = num(g[i + 3]) or 0, suffix = num(g[i + 4]) or 0 }
			for _, k in ipairs({ "ench", "suffix" }) do if e[k] ~= math.floor(e[k]) then e[k] = 0 end end
			out[slot] = e
		end
	end
	return out
end

-- An item string built here from numbers only, for GetItemInfo and tooltips.
function Character.ItemString(e)
	if e.suffix ~= 0 then return ("item:%d:%d:::::%d"):format(e.id, e.ench, e.suffix) end
	return ("item:%d:%d"):format(e.id, e.ench)
end

-- { { n, p }, ... } talent trees in tree order.
function Character.Talents(d)
	local out = {}
	for _, t in ipairs(type(d.tl) == "table" and d.tl or {}) do
		if type(t) == "table" and str(t.n) and num(t.p) and #out < 4 then out[#out + 1] = { n = t.n, p = t.p } end
	end
	return out
end

-- "36/11/0", or nil without talent data.
function Character.TalentText(d)
	local parts = {}
	for i, t in ipairs(Character.Talents(d)) do parts[i] = tostring(t.p) end
	return #parts > 0 and table.concat(parts, "/") or nil
end

local SPELL_CLASSES = { MAGE = true, WARLOCK = true, PRIEST = true }

-- The three key stats for this character: { { label, value, isPercent }, ... }, or nil without
-- stats. Casters (or anyone with more spell than attack power) show spell ones, hunters ranged.
function Character.Stats(d, class)
	local st = type(d.st) == "table" and d.st or nil
	if not st then return nil end
	local ap, sp = num(st.ap), num(st.sp)
	if SPELL_CLASSES[class] or (sp or 0) > (ap or 0) then
		return { { L.STAT_HIT, num(st.sh), true }, { L.STAT_CRIT, num(st.sc), true }, { L.STAT_SP, sp } }
	elseif class == "HUNTER" then
		return { { L.STAT_HIT, num(st.h), true }, { L.STAT_CRIT, num(st.rc), true }, { L.STAT_RAP, num(st.rap) } }
	end
	return { { L.STAT_HIT, num(st.h), true }, { L.STAT_CRIT, num(st.c), true }, { L.STAT_AP, ap } }
end

-- All professions (secondary too): { { n, r, m, id, ic }, ... }.
function Character.Professions(d)
	local out = {}
	for _, p in ipairs(type(d.pf) == "table" and d.pf or {}) do
		if type(p) == "table" and str(p.n) then
			out[#out + 1] = { n = p.n, r = num(p.r), m = num(p.m), id = num(p.id), ic = num(p.ic) or str(p.ic), s = p.s and true or nil }
		end
	end
	return out
end

-- A profession's place in the guild by skill: 1 + current members with more. Matched by skill
-- line id when both records carry it, else by name.
function Character.ProfRank(recs, key, prof)
	if not prof.r then return nil end
	local better = 0
	for other, rec in pairs(recs.p) do
		if other ~= key and type(rec.d) == "table" and ns.Roster.IsMember(other) then
			for _, p in ipairs(Character.Professions(rec.d)) do
				local same = (prof.id and p.id) and prof.id == p.id or (not (prof.id and p.id) and p.n == prof.n)
				if same and (p.r or 0) > prof.r then better = better + 1 end
			end
		end
	end
	return better + 1
end

-- When each section was last known current: the section's change time (0.3.0 records), else the
-- record's, raised to the last confirmation by its owner (Sync.AsOf).
function Character.Ages(g, key)
	local rec = g and g.recs.p[key]
	if not rec then return nil end
	local d = type(rec.d) == "table" and rec.d or {}
	local asOf = ns.Sync.AsOf(g, "p", key) or rec.at
	local function at(field) return math.max(num(d[field]) or rec.at, asOf) end
	return { gear = d.g and at("ga") or nil, talents = d.tl and at("ta") or nil, profs = at("pa"), any = asOf }
end

function Character.GearState(d)
	if type(d.g) ~= "table" then return L.GEAR_NONE end
	return d.gp and L.GEAR_PARTIAL or L.GEAR_COMPLETE
end

function Character.RaceName(id)
	id = num(id)
	local info = id and C_CreatureInfo and ns.Call(C_CreatureInfo.GetRaceInfo, id)
	return type(info) == "table" and ns.Clean(info.raceName) or nil
end

-- "Level 56 · Orc · Warlock · Affliction"
function Character.Summary(row, d)
	local parts = { L.LEVEL_N:format(row.level or num(d.l) or 0) }
	parts[#parts + 1] = Character.RaceName(d.ra)
	parts[#parts + 1] = row.className
	parts[#parts + 1] = row.spec
	local out = {}
	for _, p in ipairs(parts) do if p and p ~= "" then out[#out + 1] = p end end
	return table.concat(out, " · ")
end

-- The data lines shared by the roster tooltip and the page: { { label, text, at }, ... }.
function Character.DataLines(g, row)
	local d = Character.Data(g, row.key)
	local ages = Character.Ages(g, row.key)
	if not ages then return {} end
	local own = L.FROM_CHARACTER
	local talents = Character.TalentText(d)
	return {
		{ L.DATA_GEAR, Character.GearState(d) .. (d.g and (" · " .. own) or ""), ages.gear },
		{ L.DATA_TALENTS, talents and (talents .. " · " .. own) or L.DATA_NONE, ages.talents },
		{ L.DATA_PROFS, own, ages.profs },
	}
end
