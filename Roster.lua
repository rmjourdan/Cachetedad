-- Roster: the native guild roster merged with the synced records, so members without the addon
-- still appear. Building, filtering and sorting are pure (tested headless).
local _, ns = ...
local Roster = {}
ns.Roster = Roster

Roster.members = {}     -- from GetGuildRosterInfo, rebuilt on GUILD_ROSTER_UPDATE

-- Seconds since a member was online, from GetGuildRosterLastOnline's years, months, days, hours.
function Roster.SecondsAgo(y, m, d, h)
	if not (y or m or d or h) then return nil end
	return ((((y or 0) * 365 + (m or 0) * 30 + (d or 0)) * 24) + (h or 0)) * 3600
end

-- The members the client lists, and whether the read is whole: at least one member counted and
-- every counted row readable (an unreadable name makes it partial).
function Roster.ReadNative()
	local out = {}
	local n = ns.Finite(ns.Call(_G.GetNumGuildMembers)) or 0
	for i = 1, n do
		local raw, rank, rankIndex, level, className, zone, note, _, online, _, classFile = ns.Call(_G.GetGuildRosterInfo, i)
		local key, display = ns.NameKey(raw)
		if key then
			out[#out + 1] = {
				key = key, display = display, whisper = raw, rank = ns.Clean(rank), rankIndex = ns.Clean(rankIndex),
				level = ns.Clean(level), className = ns.Clean(className), class = ns.Clean(classFile),
				zone = ns.Clean(zone), note = ns.Clean(note), online = ns.Clean(online) and true or false,
				seen = Roster.SecondsAgo(ns.Call(_G.GetGuildRosterLastOnline, i)),
			}
		end
	end
	return out, n > 0 and #out == n
end

-- Peer data is untrusted: keep only values of the expected type (sorting mixes them otherwise),
-- and numbers only when finite (NaN breaks every comparison of a sort).
local function num(v) return ns.Finite(v) end
local function str(v) return type(v) == "string" and v or nil end

local function profs(d)
	local out = {}
	for _, p in ipairs(type(d.pf) == "table" and d.pf or {}) do
		if type(p) == "table" and type(p.n) == "string" and not p.s then
			out[#out + 1] = { n = p.n, r = num(p.r), m = num(p.m), ic = (num(p.ic) or str(p.ic)) }
		end
	end
	return out
end

-- One row per member; records of characters no longer in the guild are left out once the native
-- roster is known.
function Roster.BuildRows(members, recs, vers)
	local rows, byKey = {}, {}
	local function add(key)
		local p = recs.p[key]
		local d = p and type(p.d) == "table" and p.d or {}
		local i, r = recs.i[key], recs.r[key]
		local row = {
			key = key, display = str(d.n), class = str(d.c), level = num(d.l), spec = str(d.s), ilvl = num(d.il), profs = profs(d),
			main = type(d.mn) == "string" and d.mn ~= key and d.mn or nil,
			fresh = { p = p and num(p.at), i = i and num(i.at), r = r and num(r.at), k = i and type(i.d) == "table" and num(i.d.ka) or nil },
			hasAddon = (p or i or r) and true or false,
			version = vers and vers[key] and str(vers[key].v),
		}
		rows[#rows + 1] = row
		byKey[key] = row
		return row
	end
	for _, m in ipairs(members) do
		local row = add(m.key)
		row.display = m.display or row.display
		row.whisper = m.whisper
		row.rank, row.rankIndex, row.className, row.zone, row.note = m.rank, m.rankIndex, m.className, m.zone, m.note
		row.class = m.class or row.class
		row.level = num(m.level) or row.level
		row.online, row.seen = m.online, num(m.seen)
	end
	if #members == 0 then
		for key in pairs(recs.p) do if not byKey[key] then add(key) end end
	end
	for _, row in ipairs(rows) do
		row.first, row.surname = ns.SplitName(row.display or row.key)
		local main = row.main and byKey[row.main]
		row.mainName = main and main.first or row.main
		row.whisper = row.whisper or row.display
	end
	return rows
end

-- f: { text, class, spec, prof, mode = "all" | "online" | "mains", has = { [key] = true } }
function Roster.Filter(rows, f)
	local out = {}
	local text = f.text and f.text ~= "" and ns.Fold(f.text) or nil
	for _, row in ipairs(rows) do
		local keep = true
		if f.has then keep = f.has[row.key] and true or false
		elseif text then keep = ns.Fold(row.key):find(text, 1, true) ~= nil end
		if keep and f.class then keep = row.class == f.class end
		if keep and f.spec then keep = row.spec == f.spec end
		if keep and f.prof then
			keep = false
			for _, p in ipairs(row.profs) do if p.n == f.prof then keep = true end end
		end
		if keep and f.mode == "online" then keep = row.online == true end
		if keep and f.mode == "mains" then keep = row.main == nil end
		if keep then out[#out + 1] = row end
	end
	return out
end

local function byName(a, b) return a.key < b.key end
local SORTS = {
	name = function(a, b) return a.key < b.key end,
	rank = function(a, b) return (a.rankIndex or 99) < (b.rankIndex or 99) end,
	spec = function(a, b) return (a.spec or "~") < (b.spec or "~") end,
	level = function(a, b) return (a.level or 0) > (b.level or 0) end,
	ilvl = function(a, b) return (a.ilvl or 0) > (b.ilvl or 0) end,
	prof = function(a, b) return ((a.profs[1] or {}).r or 0) > ((b.profs[1] or {}).r or 0) end,
	data = function(a, b) return (a.fresh.p or 0) > (b.fresh.p or 0) end,
	seen = function(a, b)
		if a.online ~= b.online then return a.online == true end
		return (a.seen or math.huge) < (b.seen or math.huge)
	end,
}

-- Sorts in place by column; ties go by name. desc flips the column's natural order.
function Roster.Sort(rows, col, desc)
	local cmp = SORTS[col] or SORTS.name
	table.sort(rows, function(a, b)
		local x, y = cmp(a, b), cmp(b, a)
		if x == y then return byName(a, b) end
		if desc then return y end
		return x
	end)
	return rows
end

function Roster.Counts(rows)
	local c = { chars = #rows, online = 0, addon = 0, recipes = 0 }
	for _, row in ipairs(rows) do
		if row.online then c.online = c.online + 1 end
		if row.hasAddon then c.addon = c.addon + 1 end
		if row.fresh.r then c.recipes = c.recipes + 1 end
	end
	return c
end

-- Current rows for the UI (members read on the last roster update).
function Roster.Rows()
	local g = ns.GuildDB()
	if not g then return {} end
	return Roster.BuildRows(Roster.members, g.recs, g.vers)
end

function Roster.IsOnline(key)
	return Roster.online ~= nil and Roster.online[key] == true
end

---------------------------------------------------------------------------
-- Departed members. The owner's rule: stop showing them, delete their data after 30 days.
-- A roster read is settled when it can stand for the whole guild: the guild's name is verified,
-- we are ready, the read is whole (Roster.ReadNative) and our own row is in it. Only a settled read
-- decides who is current (Roster.current; until the first one, everyone is):
--  * live results (tooltips, search, browse, ranks, the guild help in Missing recipes) show
--    current members only; the index is built from them;
--  * a character with records in this guild that a settled read lacks is marked in g.gone with the
--    server time first seen absent (saved); any read of this guild that lists it clears the mark;
--  * the inventory and recipes of a character marked GONE_AFTER ago or more are deleted with their
--    signatures, confirmations and version, at a settled read that comes at least SAME_ABSENCE
--    seconds after an earlier settled read of this session that also lacked it: never at login,
--    never on one read. The profile stays: the firsts and the news are made of it;
--  * while such a mark stands, peers' copies of that inventory and those recipes are refused.
-- A mark that is not a plausible server time (wrong type, zero, in the future) starts the clock again.
---------------------------------------------------------------------------
Roster.GONE_AFTER = 30 * 86400
local SAME_ABSENCE = 60
local EPOCH = 1e9           -- a server time is past this (2001); a smaller "now" is a broken clock
local absentSince = {}      -- key -> GetTime() of this session's first settled read lacking it

local function clock() return (_G.GetTime and ns.Finite(_G.GetTime())) or 0 end

-- Whether key's records belong to a current member (always true before the first settled read).
function Roster.IsMember(key)
	local c = Roster.current
	return c == nil or c[key] == true or (ns.me ~= nil and key == ns.me.key)
end

-- Whether key's inventory and recipes are past the 30 days (deleted, or due at the next settled read).
function Roster.Departed(g, key)
	local at = type(g.gone) == "table" and ns.Finite(g.gone[key])
	local now = ns.Finite(ns.Now())
	if not (at and now and at >= EPOCH and at <= now) or (ns.me and key == ns.me.key) then return false end
	return now - at >= Roster.GONE_AFTER
end

function Roster.Departures(g, members, whole)
	local listed = {}
	for _, m in ipairs(members) do listed[m.key] = true end
	local gone = ns.TableIn(g, "gone")
	for key in pairs(listed) do gone[key], absentSince[key] = nil, nil end
	if not (whole and ns.ready and ns.me and listed[ns.me.key]) then return end
	local was, changed = Roster.current, Roster.current == nil
	for key in pairs(listed) do if not changed and not was[key] then changed = true end end
	for key in pairs(was or {}) do if not listed[key] then changed = true end end
	Roster.current = listed
	if changed then ns.Fire("HMD_MEMBERS") end
	local now, t = ns.Finite(ns.Now()), clock()
	if not (now and now >= EPOCH) then return end
	local deleted = {}
	for _, coll in ipairs(ns.Sync.COLLS) do
		for key in pairs(g.recs[coll]) do
			if not listed[key] and key ~= ns.me.key then
				local at = ns.Finite(gone[key])
				if not (at and at >= EPOCH and at <= now) then at = now; gone[key] = now end
				absentSince[key] = absentSince[key] or t
				if coll ~= "p" and now - at >= Roster.GONE_AFTER and t - absentSince[key] >= SAME_ABSENCE then
					g.recs[coll][key], g.sigs[coll .. ":" .. key] = nil, nil
					local conf = type(g.conf) == "table" and g.conf[key]
					if type(conf) == "table" then conf[coll] = nil; if next(conf) == nil then g.conf[key] = nil end end
					g.vers[key] = nil
					deleted[#deleted + 1] = { coll, key }
				end
			end
		end
	end
	for _, d in ipairs(deleted) do
		ns.Count("departedDeleted")
		ns.Fire("HMD_RECORD", d[1], d[2])
	end
end

-- The old guild's members are not the new guild's: forget them until the next roster read.
ns.On("HMD_GUILD", function(_, was)
	if was then Roster.members, Roster.online = {}, {} end
	Roster.current, absentSince = nil, {}
end)

ns.On("GUILD_ROSTER_UPDATE", function()
	ns.Debounce("rosterRead", 0.5, function()
		local members, whole = Roster.ReadNative()
		Roster.members = members
		local on = {}
		for _, m in ipairs(Roster.members) do if m.online then on[m.key] = true end end
		Roster.online = on
		local g = ns.GuildDB()
		if g and not ns.guildUnverified then Roster.Departures(g, members, whole) end
		ns.Fire("HMD_ROSTER")
	end)
end)
