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

-- The members the client lists this moment, and what the read is worth (Departed members, below):
-- info.whole: at least one member counted and every counted row readable;
-- info.strict: whole, the names distinct, the count the same after the rows, no row past it;
-- info.offline: the client gives offline members (GetGuildRosterShowOffline() is true, or the read
--   lists someone offline). We never change that setting;
-- info.guild: the guild is the verified one we hold, before and after the rows.
function Roster.Read()
	local gk = ns.ReadGuildKey()
	local out, keys = {}, {}
	local n = ns.Finite(ns.Call(_G.GetNumGuildMembers)) or 0
	local distinct, offline = true, ns.Call(_G.GetGuildRosterShowOffline) == true
	for i = 1, n do
		local raw, rank, rankIndex, level, className, zone, note, _, online, _, classFile = ns.Call(_G.GetGuildRosterInfo, i)
		local key, display = ns.NameKey(raw)
		if key then
			if keys[key] then distinct = false end
			keys[key] = true
			if not ns.IsSecret(online) and not online then offline = true end
			out[#out + 1] = {
				key = key, display = display, whisper = raw, rank = ns.Clean(rank), rankIndex = ns.Clean(rankIndex),
				level = ns.Clean(level), className = ns.Clean(className), class = ns.Clean(classFile),
				zone = ns.Clean(zone), note = ns.Clean(note), online = ns.Clean(online) and true or false,
				seen = Roster.SecondsAgo(ns.Call(_G.GetGuildRosterLastOnline, i)),
			}
		end
	end
	local whole = n > 0 and #out == n
	local beyond = ns.NameKey((ns.Call(_G.GetGuildRosterInfo, n + 1))) ~= nil
	local after = ns.Finite(ns.Call(_G.GetNumGuildMembers)) or 0
	local guild = gk and gk == ns.guildKey and not ns.guildUnverified and ns.ReadGuildKey() == gk or false
	return out, { whole = whole, strict = whole and distinct and after == n and not beyond, offline = offline, guild = guild }
end

-- The members the client lists and whether the read is whole (Roster.Read).
function Roster.ReadNative()
	local out, info = Roster.Read()
	return out, info.whole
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

-- One row per member: each one read, then each other character with records keep(key) allows
-- (Roster.IsMember for the tab). Without keep, the characters with records when nothing was read.
function Roster.BuildRows(members, recs, vers, keep)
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
		if not keep or keep(m.key) then
			local row = add(m.key)
			row.display = m.display or row.display
			row.whisper = m.whisper
			row.rank, row.rankIndex, row.className, row.zone, row.note = m.rank, m.rankIndex, m.className, m.zone, m.note
			row.class = m.class or row.class
			row.level = num(m.level) or row.level
			row.online, row.seen = m.online, num(m.seen)
		end
	end
	-- the members a read left out (an empty or partial read, a sign since), from their records: the
	-- tab lists who every other view shows. Without keep, only when nothing was read.
	if keep or #members == 0 then
		for _, coll in ipairs({ "p", "i", "r" }) do
			for key in pairs(recs[coll]) do if not byKey[key] and (not keep or keep(key)) then add(key) end end
		end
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
	return Roster.BuildRows(Roster.members, g.recs, g.vers, Roster.IsMember)
end

function Roster.IsOnline(key)
	return Roster.online ~= nil and Roster.online[key] == true
end

---------------------------------------------------------------------------
-- Departed members (0.5.2): a character the guild no longer lists is not shown. Nothing is deleted
-- or refused because of the roster: the worst a wrong read can do is hide someone until the next
-- good read or sign. (The owner's 30-day deletion is not in 0.5.2.)
--  * A read of the verified guild (info.guild) shows who is present: every character it lists, a
--    message from a character and our own login on it are positive signs, which show it again.
--  * A trusted read hides: info.guild, info.strict and info.offline, we are ready and our own row
--    is in it. A row with a first name only counts as listing every character of that first name.
--    Roster.current is the last trusted read's set plus the signs since; before the first one of
--    a session, a character hidden by an earlier trusted read (saved, g.hidden) stays hidden.
--  * Every live view asks IsMember: index, tooltip, search, filters, ranks and the Members tab.
-- Earlier 0.5.2 candidates saved g.gone and g.absent for that deletion: removed unread.
---------------------------------------------------------------------------
local function hiddenIn(g, key) return g ~= nil and type(g.hidden) == "table" and g.hidden[key] == true end

-- Whether key's records belong to a current member: our own key always; else the last trusted
-- read and the signs since; before the first one, any character not hidden in the saved data.
function Roster.IsMember(key)
	if ns.me and key == ns.me.key then return true end
	local c = Roster.current
	if c then return c[key] == true end
	return not hiddenIn(ns.GuildDB(), key)
end

-- Nothing is refused because of the roster (kept for tools written against earlier candidates).
function Roster.Departed() return false end

-- A positive sign that key is in the guild now. Returns true when that showed it again.
function Roster.Present(g, key)
	local was = Roster.IsMember(key)
	if type(g.hidden) == "table" then g.hidden[key] = nil end
	if Roster.current then Roster.current[key] = true end
	return not was
end

-- One read of the verified guild: signs, then (trusted) who is current and who is hidden.
function Roster.Departures(g, members, info)
	local listed = {}
	for _, m in ipairs(members) do listed[m.key] = true end
	local shown = false
	for key in pairs(listed) do shown = Roster.Present(g, key) or shown end
	if not (info.strict and info.offline and ns.ready and ns.me and listed[ns.me.key]) then
		if shown then ns.Fire("HMD_MEMBERS") end
		return
	end
	-- here: the listed characters, and those a row with a first name only may stand for
	local short, here = {}, {}
	for key in pairs(listed) do
		here[key] = true
		if not key:find(" ", 1, true) then short[key] = true end
	end
	if next(short) then
		for _, coll in ipairs(ns.Sync.COLLS) do
			for key in pairs(g.recs[coll]) do if short[key:match("^%S+")] then here[key] = true end end
		end
	end
	local was, changed = Roster.current, Roster.current == nil or shown
	for key in pairs(here) do if not changed and not was[key] then changed = true end end
	for key in pairs(was or {}) do if not here[key] then changed = true end end
	Roster.current = here
	local hidden = ns.TableIn(g, "hidden")
	for key in pairs(hidden) do if here[key] then hidden[key] = nil end end
	for _, coll in ipairs(ns.Sync.COLLS) do
		for key in pairs(g.recs[coll]) do
			if not here[key] and key ~= ns.me.key then hidden[key] = true end
		end
	end
	if changed then ns.Fire("HMD_MEMBERS") end
end

-- The old guild's members are not the new guild's: forget them until the next roster read.
ns.On("HMD_GUILD", function(gk, was)
	if was then Roster.members, Roster.online = {}, {} end
	Roster.current = nil
	local g = gk and ns.GuildDB(gk)
	if g then g.gone, g.absent = nil, nil end
end)

-- Our own login on a character is a sign it is in this guild.
ns.On("HMD_READY", function()
	local g = ns.GuildDB()
	if g and ns.me then Roster.Present(g, ns.me.key) end
end)

local skipped = false -- a read came while the guild could not be verified

local function readRoster()
	local members, info = Roster.Read()
	Roster.members = members
	local on = {}
	for _, m in ipairs(Roster.members) do if m.online then on[m.key] = true end end
	Roster.online = on
	local g = ns.GuildDB()
	if g and info.guild then Roster.Departures(g, members, info) else skipped = true end
	ns.Fire("HMD_ROSTER")
end

ns.On("GUILD_ROSTER_UPDATE", function()
	ns.Debounce("rosterRead", 0.5, readRoster)
end)

-- The guild verified again after a read we could not use: read the roster the client holds now.
ns.On("HMD_GUILD_KNOWN", function()
	if skipped and ns.guildKey then
		skipped = false
		ns.Debounce("rosterRead", 0.5, readRoster)
	end
end)
