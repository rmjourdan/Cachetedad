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

-- One row per member; records of characters no longer in the guild are left out once the native
-- roster is known. With no roster read yet, the characters with a profile, those keep(key) allows.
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
		local row = add(m.key)
		row.display = m.display or row.display
		row.whisper = m.whisper
		row.rank, row.rankIndex, row.className, row.zone, row.note = m.rank, m.rankIndex, m.className, m.zone, m.note
		row.class = m.class or row.class
		row.level = num(m.level) or row.level
		row.online, row.seen = m.online, num(m.seen)
	end
	if #members == 0 then
		for key in pairs(recs.p) do if not byKey[key] and (not keep or keep(key)) then add(key) end end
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
-- Departed members. The owner's rule: stop showing them, delete their data after 30 days. Hiding
-- and deleting take different evidence (0.5.2 C14 as corrected).
--  * A read of the verified guild (info.guild) shows who is present: every character it lists, a
--    message from a character and our own login on it are positive signs. A sign clears that
--    character's mark and its deletion, and shows it again.
--  * A trusted read marks and hides: info.guild, info.strict and info.offline, we are ready and
--    our own row is in it. A row with a first name only counts as listing every character of that
--    first name. Roster.current is the last trusted read's set plus the signs since;
--    before the first one of a session, a character marked in the saved data is hidden.
--  * Marks (saved): g.gone[key] = server time a trusted read first lacked a character with records
--    here; g.absent[key] = { d = { day, ... }, x = true once deleted }: the distinct days (server
--    time / 86400, up to 3) on which a trusted read lacked it within GONE_AFTER of its mark.
--  * The inventory and recipes of a marked character are deleted (the profile stays: the firsts
--    and the news are made of it) only at a trusted read when all of these hold: its mark is
--    GONE_AFTER old; trusted reads lacked it on 3 different days inside those 30 days; an earlier
--    trusted read of this session already found it due, we asked for a fresh roster SAME_ABSENCE
--    seconds later, and this read follows that request; the server clock ran steady this session
--    (never back, never ahead of GetTime by more than JUMP between two trusted reads).
--  * At deletion their signatures, confirmations and version go too, nothing of them still queued
--    or half sent goes out, and a queued hello is built again. Until a positive sign, peers'
--    copies of that inventory and those recipes are refused.
-- A mark that is not a plausible server time (wrong type, before EPOCH, in the future) starts the
-- count again, and so does a positive sign.
---------------------------------------------------------------------------
Roster.GONE_AFTER = 30 * 86400
local DAY = 86400
local DAYS = 3              -- different days of absence a deletion needs inside GONE_AFTER
local SAME_ABSENCE = 60     -- seconds from a read that finds a deletion due to our request for a fresh one
local JUMP = 3600           -- seconds the server clock may gain on GetTime between two trusted reads
local EPOCH = 1e9           -- a server time is past this (2001); a smaller "now" is a broken clock

local function clock() return (_G.GetTime and ns.Finite(_G.GetTime())) or 0 end

-- This session's state for the guild we are in (a guild change starts a new one).
local session
local function newSession() session = { due = {} } end
newSession()

local function plausible(at, now) at = ns.Finite(at); return at and at >= EPOCH and at <= now and at or nil end

-- The saved days of absence that can be real for a mark at `at`: distinct whole days from the
-- mark's to today's, before its deadline, at most DAYS (a damaged list counts for nothing more).
local function realDays(list, at, now)
	local out, have = {}, {}
	for _, d in ipairs(type(list) == "table" and list or {}) do
		d = ns.Finite(d)
		if d and d == math.floor(d) and not have[d] and #out < DAYS and d >= math.floor(at / DAY)
			and d <= math.floor(now / DAY) and d * DAY < at + Roster.GONE_AFTER then
			have[d] = true
			out[#out + 1] = d
		end
	end
	return out
end

local function marked(g, key) return g ~= nil and type(g.gone) == "table" and g.gone[key] ~= nil end

-- Whether key's records belong to a current member: our own key always; else the last trusted
-- read and the signs since; before the first one, any character not marked in the saved data.
function Roster.IsMember(key)
	if ns.me and key == ns.me.key then return true end
	local c = Roster.current
	if c then return c[key] == true end
	return not marked(ns.GuildDB(), key)
end

-- Whether key's inventory and recipes were deleted as departed (and it has shown no sign since).
function Roster.Departed(g, key)
	if ns.me and key == ns.me.key then return false end
	local a = type(g.absent) == "table" and g.absent[key]
	return type(a) == "table" and a.x == true
end

-- A positive sign that key is in the guild now. Returns true when that showed it again.
function Roster.Present(g, key)
	local was = Roster.IsMember(key)
	if type(g.gone) == "table" then g.gone[key] = nil end
	if type(g.absent) == "table" then g.absent[key] = nil end
	session.due[key] = nil
	if Roster.current then Roster.current[key] = true end
	return not was
end

-- Asks the client for a fresh roster, SAME_ABSENCE seconds from now (once at a time).
local function askLater()
	if session.asking then return end
	local s = session
	s.asking = true
	ns.After(SAME_ABSENCE, function()
		if session ~= s then return end
		s.asking = nil
		s.askedAt = clock()
		ns.Count("rosterAsked")
		ns.Call(C_GuildInfo and C_GuildInfo.GuildRoster)
	end)
end

-- Deletes key's inventory and recipes and what hangs on them; the mark stays, flagged deleted.
local function delete(g, key, a)
	for _, coll in ipairs({ "i", "r" }) do
		local had = g.recs[coll][key] ~= nil
		g.recs[coll][key], g.sigs[coll .. ":" .. key] = nil, nil
		local conf = type(g.conf) == "table" and g.conf[key]
		if type(conf) == "table" then conf[coll] = nil; if next(conf) == nil then g.conf[key] = nil end end
		if had then
			ns.Count("departedDeleted")
			ns.Fire("HMD_RECORD", coll, key)
		end
	end
	g.vers[key] = nil
	a.x = true
	ns.Sync.Forget(key)
end

-- One read of the verified guild: signs, then (trusted) membership, marks and deletions.
-- eventAt: GetTime of the latest roster event this read follows.
function Roster.Departures(g, members, info, eventAt)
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
	if changed then ns.Fire("HMD_MEMBERS") end
	local now, t = ns.Finite(ns.Now()), clock()
	if not (now and now >= EPOCH) then return end
	if session.lastNow and (now < session.lastNow or now - session.lastNow > t - session.lastT + JUMP) then
		session.unsteady = true
		ns.Count("clockUnsteady")
	end
	session.lastNow, session.lastT = now, t
	local fresh = session.askedAt ~= nil and (eventAt or -1) > session.askedAt
	local gone, absent = ns.TableIn(g, "gone"), ns.TableIn(g, "absent")
	local seen, due = {}, false
	for _, coll in ipairs(ns.Sync.COLLS) do
		for key in pairs(g.recs[coll]) do
			if not seen[key] and not here[key] and key ~= ns.me.key then
				seen[key] = true
				local at = plausible(gone[key], now)
				if not at then at = now; gone[key] = now; absent[key] = nil end
				local a = absent[key]
				if type(a) ~= "table" then a = {}; absent[key] = a end
				a.d = realDays(a.d, at, now)
				local day = math.floor(now / DAY)
				if now - at < Roster.GONE_AFTER and #a.d < DAYS then
					local new = true
					for _, d in ipairs(a.d) do if d == day then new = false end end
					if new then a.d[#a.d + 1] = day end
				end
				if a.x ~= true and now - at >= Roster.GONE_AFTER and #a.d >= DAYS then
					if session.due[key] and fresh and not session.unsteady then
						delete(g, key, a)
					else
						session.due[key], due = true, true
					end
				end
			end
		end
	end
	if due then askLater() end
end

-- The old guild's members are not the new guild's: forget them until the next roster read.
ns.On("HMD_GUILD", function(_, was)
	if was then Roster.members, Roster.online = {}, {} end
	Roster.current = nil
	newSession()
end)

-- Our own login on a character is a sign it is in this guild.
ns.On("HMD_READY", function()
	local g = ns.GuildDB()
	if g and ns.me then Roster.Present(g, ns.me.key) end
end)

local lastEvent       -- GetTime of the latest roster event
local skipped = false -- a read came while the guild could not be verified

local function readRoster()
	local members, info = Roster.Read()
	Roster.members = members
	local on = {}
	for _, m in ipairs(Roster.members) do if m.online then on[m.key] = true end end
	Roster.online = on
	local g = ns.GuildDB()
	if g and info.guild then Roster.Departures(g, members, info, lastEvent) else skipped = true end
	ns.Fire("HMD_ROSTER")
end

ns.On("GUILD_ROSTER_UPDATE", function()
	lastEvent = clock()
	ns.Debounce("rosterRead", 0.5, readRoster)
end)

-- The guild verified again after a read we could not use: read the roster the client holds now.
ns.On("HMD_GUILD_KNOWN", function()
	if skipped and ns.guildKey then
		skipped = false
		ns.Debounce("rosterRead", 0.5, readRoster)
	end
end)
