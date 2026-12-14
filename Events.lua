-- Events: milestones and news each character records about itself (and level-ups it watched
-- members without Cachetedad make), carried in its own profile record as d.ev, and the guild
-- feed and firsts derived from every record. Only a crossing seen live in this session gets a
-- time; anything already passed before that is "reached" with no name. Derivations are pure.
local _, ns = ...
local Events = {}
ns.Events = Events

-- d.ev is flat: kind, value, extra, time, ...
local LEVEL, PROF, ITEM, KILL, SEEN = 1, 2, 3, 4, 5
Events.LEVEL, Events.PROF, Events.ITEM, Events.KILL, Events.SEEN = LEVEL, PROF, ITEM, KILL, SEEN
Events.LEVELS = { 20, 30, 40, 50, 60 }
Events.PROF_STEPS = { 150, 225, 300 }
local MAX_ENTRIES = 120   -- ponytail: whole list rides in every profile send; milestones are kept first
local MAX_NAMES = 30

local function int(v)
	v = ns.Finite(v)
	return v and v == math.floor(v) and v or nil
end

local function milestone(kind, value)
	if kind == PROF then return true end
	return (kind == LEVEL or kind == SEEN) and value % 10 == 0
end

-- Entries as tables { k, v, x, at }, invalid ones dropped. now: future times are ignored.
function Events.Parse(ev, now)
	local out = {}
	if type(ev) ~= "table" then return out end
	for i = 1, #ev - 3, 4 do
		local k, v, x, at = int(ev[i]), int(ev[i + 1]), ev[i + 2], int(ev[i + 3])
		local okExtra = (k == SEEN and type(x) == "string" and x ~= "" and #x <= 60) or (k ~= SEEN and int(x))
		if k and k >= LEVEL and k <= SEEN and v and v > 0 and okExtra and at and at > 0 and (not now or at <= now + 300) then
			out[#out + 1] = { k = k, v = v, x = x, at = at }
		end
	end
	return out
end

local function id(e) return e.k .. ":" .. e.v .. ":" .. tostring(e.x) end

-- Union of entry lists, earliest time per entry; capped at MAX_ENTRIES with milestones kept first,
-- then the newest others. Milestones past the cap on their own: our own (level, profession) first,
-- then the watched ones, each earliest first (a guild first is an earliest time), the entry id
-- breaking ties, so any order of the same entries gives the same list. Returns the flat list.
local function retained(a, b)
	local sa, sb = a.k == SEEN, b.k == SEEN
	if sa ~= sb then return sb end
	if a.at ~= b.at then return a.at < b.at end
	return id(a) < id(b)
end
function Events.Union(...)
	local best, order = {}, {}
	for _, list in ipairs({ ... }) do
		for _, e in ipairs(list) do
			local key = id(e)
			local have = best[key]
			if not have then best[key] = e; order[#order + 1] = key
			elseif e.at < have.at then best[key] = e end
		end
	end
	local keep, rest = {}, {}
	for _, key in ipairs(order) do
		local e = best[key]
		if milestone(e.k, e.v) then keep[#keep + 1] = e else rest[#rest + 1] = e end
	end
	if #keep > MAX_ENTRIES then
		table.sort(keep, retained)
		for i = #keep, MAX_ENTRIES + 1, -1 do keep[i] = nil end
	end
	table.sort(rest, function(a, b) if a.at ~= b.at then return a.at > b.at end return id(a) < id(b) end)
	for _, e in ipairs(rest) do if #keep < MAX_ENTRIES then keep[#keep + 1] = e end end
	table.sort(keep, function(a, b) if a.at ~= b.at then return a.at < b.at end return id(a) < id(b) end)
	local flat = {}
	for _, e in ipairs(keep) do flat[#flat + 1] = e.k; flat[#flat + 1] = e.v; flat[#flat + 1] = e.x; flat[#flat + 1] = e.at end
	return flat
end

---------------------------------------------------------------------------
-- Capture (own character)
---------------------------------------------------------------------------
local pending = {}       -- entries not yet in our published record
local killNames = {}     -- encounter id -> name, this session

local function add(k, v, x)
	pending[#pending + 1] = { k = k, v = v, x = x, at = ns.Now() }
	if ns.ready then ns.Idle("profile", 2, ns.Collect.PublishProfile) end
end

-- Boss names by encounter id from a flat { id, name, ... } list (wrong entries skipped).
local function dict(kn, into)
	into = into or {}
	if type(kn) ~= "table" then return into end
	for i = 1, #kn - 1, 2 do
		if int(kn[i]) and type(kn[i + 1]) == "string" and into[kn[i]] == nil then into[kn[i]] = kn[i + 1]:sub(1, 60) end
	end
	return into
end

-- The one way a record's boss names are derived: the names the kills kept in ev need, newest kill
-- first, at most MAX_NAMES, from known (id -> name); nil when none. Profile rebuilds and merges
-- both use it, so the same history always carries the same names.
local function namesFor(ev, known)
	local kills = Events.Parse(ev)
	local names, seen = {}, {}
	for i = #kills, 1, -1 do
		local e = kills[i]
		if e.k == KILL and known[e.v] and not seen[e.v] and #names < MAX_NAMES * 2 then
			seen[e.v] = true
			names[#names + 1] = e.v; names[#names + 1] = known[e.v]
		end
	end
	return #names > 0 and names or nil
end

-- What the next profile record carries: the previous record's entries plus new ones (prev is
-- the previous own data table), and the boss names they need (this session's first).
function Events.ForProfile(prev)
	local ev = Events.Union(Events.Parse(prev.ev), pending)
	local known = {}
	for k, n in pairs(killNames) do known[k] = n end
	return ev, namesFor(ev, dict(prev.kn, known))
end

-- A peer showed us our own record: keep the union of both histories (a wiped SavedVariables or a
-- second PC must not erase earned times) and the names the kept kills need, from both. Returns
-- true when ours changed, comparing the canonical history and names of both sides: an earlier
-- time, a new entry (also one that takes an ordinary entry's place at the cap) or a needed name.
-- A name only for a kill the cap does not keep changes nothing.
function Events.UnionInto(mine, theirs)
	if type(mine) ~= "table" or type(theirs) ~= "table" then return false end
	local H = ns.Sync.Hash
	local own = Events.Union(Events.Parse(mine.ev))
	local ev = Events.Union(Events.Parse(mine.ev), Events.Parse(theirs.ev))
	local kn = namesFor(ev, dict(theirs.kn, dict(mine.kn)))
	if H({ ev, kn or 0 }) == H({ own, namesFor(own, dict(mine.kn)) or 0 }) then return false end
	mine.ev, mine.kn = ev, kn
	return true
end

ns.On("PLAYER_LEVEL_UP", function(level)
	level = int(ns.Clean(level))
	if level and level > 1 then add(LEVEL, level, 0) end
end)

-- Profession skill: the first read of a session is the baseline; later crossings of 150 / 225 /
-- 300 are exact. A profession learned after login starts its own baseline.
local skills
local function readSkills()
	local now = {}
	for _, p in ipairs(ns.Collect.Professions()) do if p.id and p.r and p.r > 0 then now[p.id] = p.r end end
	if skills then
		for line, r in pairs(now) do
			local before = skills[line]
			for _, step in ipairs(Events.PROF_STEPS) do
				if before and before > 0 and before < step and r >= step then add(PROF, step, line) end
			end
		end
	end
	skills = now
end
ns.On("HMD_READY", function() ns.Idle("eventSkills", 4, readSkills) end)
ns.On("SKILL_LINES_CHANGED", function() if skills then ns.Idle("eventSkills", 5, readSkills) end end)

ns.On("ENCOUNTER_END", function(encounter, name, _, _, success)
	encounter, name, success = int(ns.Clean(encounter)), ns.Clean(name), ns.Clean(success)
	if not (encounter and success == 1) then return end
	if type(name) == "string" and name ~= "" then killNames[encounter] = name:sub(1, 60) end
	add(KILL, encounter, 0)
end)

-- Epic items: what is new in bags and gear since the last scan. The first scan ever, and
-- anything seen while the bank is open, only mark items as seen (CachetedadDB.epics, local).
local MAX_SEEN = 2000   -- ponytail: seen item ids per character; old ones may report again once
-- A full set forgets every id this read does not hold (bags, gear, the last bank read), so what is
-- held now is always remembered.
local function evict(seen, data)
	local held = {}
	for _, list in ipairs({ data.b, data.e, data.k }) do
		for i = 1, (type(list) == "table" and #list or 0) - 1, 2 do held[list[i]] = true end
	end
	local n = 0
	for item in pairs(seen.ids) do
		if held[item] then n = n + 1 else seen.ids[item] = nil end
	end
	seen.n = n
end
local function quality(itemID)
	local q = ns.Call(C_Item and C_Item.GetItemQualityByID, itemID)
	if q == nil then q = select(3, ns.Call(_G.GetItemInfo, itemID)) end
	return int(ns.Clean(q))
end

function Events.SeeInventory(data, bankOpen)
	if not (ns.db and ns.me) then return end
	local epics = ns.TableIn(ns.db, "epics")
	local seen = epics[ns.me.key]
	if type(seen) ~= "table" or type(seen.ids) ~= "table" then seen = nil   -- a damaged set starts over
	elseif type(seen.n) ~= "number" then   -- only its count is damaged: count the ids again, keep them
		local n = 0
		for _ in pairs(seen.ids) do n = n + 1 end
		seen.n = n
	end
	local first = seen == nil
	seen = seen or { n = 0, ids = {} }
	epics[ns.me.key] = seen
	for _, list in ipairs({ data.b, data.e, data.k }) do
		for i = 1, (type(list) == "table" and #list or 0) - 1, 2 do
			local item = list[i]
			if type(item) == "number" and not seen.ids[item] then
				local q = quality(item)
				if q or first or bankOpen then
					if seen.n >= MAX_SEEN then evict(seen, data) end
					if seen.n < MAX_SEEN then seen.ids[item] = true; seen.n = seen.n + 1 end
					if q and q >= 4 and not first and not bankOpen and list ~= data.k then add(ITEM, item, 0) end
				end
			end
		end
	end
end

-- Members without our events: a level-up watched live on the guild roster (the level read
-- earlier this session was lower). Stored as SEEN with their key; several watchers may report
-- the same one, and the earliest time wins.
local watched
-- A guild change: levels read in another guild compare to nothing here, and what we watched its
-- members do is not news for the next guild (our own entries follow us).
ns.On("HMD_GUILD", function()
	watched = nil
	local own = {}
	for _, e in ipairs(pending) do if e.k ~= SEEN then own[#own + 1] = e end end
	pending = own
end)
ns.On("HMD_ROSTER", function()
	local g = ns.GuildDB()
	if not (g and ns.me) then return end
	local now = {}
	for _, m in ipairs(ns.Roster.members) do
		if type(m.level) == "number" and m.level > 0 then now[m.key] = m.level end
	end
	if watched then
		for key, level in pairs(now) do
			local before = watched[key]
			local rec = g.recs.p[key]
			local tracks = rec and type(rec.d) == "table" and (int(rec.d.v) or 0) >= 3
			if key ~= ns.me.key and not tracks and before and before > 0 and level > before then
				for l = before + 1, math.min(level, before + 5) do add(SEEN, l, key) end
			end
		end
	end
	watched = now
end)

---------------------------------------------------------------------------
-- Derivation (pure): who reached what and when, firsts, feed
---------------------------------------------------------------------------
-- chars: { [key] = { class, level, name, current = bool, profs = { [skill line] = skill } } }
-- built from the roster and every profile record (ex-members too: a first survives leaving).
function Events.Chars(rows, recs)
	local chars = {}
	for key, rec in pairs(recs.p) do
		local d = type(rec.d) == "table" and rec.d or {}
		local profs = {}
		for _, p in ipairs(ns.Character.Professions(d)) do if p.id and p.r then profs[p.id] = p.r end end
		chars[key] = { class = type(d.c) == "string" and d.c or nil, level = int(d.l), name = type(d.n) == "string" and d.n or key, profs = profs }
	end
	for _, row in ipairs(rows) do
		local c = chars[row.key] or { profs = {} }
		chars[row.key] = c
		c.class, c.level, c.name, c.current, c.online = row.class or c.class, row.level or c.level, row.display or c.name or row.key, true, row.online
	end
	return chars
end

-- lv[key][level] and pm[key][line][step] = earliest time; feed entries { at, kind, key, v, x }.
function Events.Facts(recs, chars, now)
	local lv, pm, feed = {}, {}, {}
	local function setMin(t, a, b, at)
		t[a] = t[a] or {}
		if not t[a][b] or at < t[a][b] then t[a][b] = at end
	end
	for owner, rec in pairs(recs.p) do
		local d = type(rec.d) == "table" and rec.d or {}
		local names = {}
		local kn = type(d.kn) == "table" and d.kn or {}
		for i = 1, #kn - 1, 2 do if int(kn[i]) and type(kn[i + 1]) == "string" then names[kn[i]] = kn[i + 1]:sub(1, 60) end end
		for _, e in ipairs(Events.Parse(d.ev, now)) do
			local who = e.k == SEEN and e.x or owner
			local c = chars[who]
			if (e.k == LEVEL or e.k == SEEN) and c and c.level and e.v <= c.level and not (e.k == SEEN and who == owner) then
				setMin(lv, who, e.v, e.at)
			elseif e.k == PROF then
				pm[owner] = pm[owner] or {}
				setMin(pm[owner], e.x, e.v, e.at)
			elseif e.k == ITEM then feed[#feed + 1] = { at = e.at, kind = "item", key = owner, v = e.v }
			elseif e.k == KILL then feed[#feed + 1] = { at = e.at, kind = "kill", key = owner, v = e.v, x = names[e.v] } end
		end
	end
	for key, levels in pairs(lv) do
		for level, at in pairs(levels) do feed[#feed + 1] = { at = at, kind = "level", key = key, v = level } end
	end
	return lv, pm, feed
end

-- One achievement cell. members: keys of chars in the row; value(c) the char's level or skill
-- (nil = does not have it); timeOf(key) its exact time for this milestone. A member at or past
-- the milestone without an exact time means it was passed before anyone watched: "reached".
-- Otherwise the earliest time wins (tie: lower key); else the current member closest leads.
function Events.Cell(keys, chars, n, value, timeOf)
	local first, past, lead
	for _, key in ipairs(keys) do
		local c = chars[key]
		local v = value(c)
		local at = timeOf(key)
		if at and (not first or at < first.at or (at == first.at and key < first.key)) then first = { key = key, at = at } end
		if v and v >= n and not at then past = true end
		if v and v < n and c.current and (not lead or v > lead.v or (v == lead.v and key < lead.key)) then lead = { key = key, v = v } end
	end
	if past then return { state = "reached" } end
	if first then return { state = "first", key = first.key, at = first.at } end
	if lead then return { state = "lead", key = lead.key, v = lead.v } end
	return { state = "none" }
end

local CLASS_ORDER = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }

local function sortedKeys(chars, keep)
	local out = {}
	for key, c in pairs(chars) do if keep(c) then out[#out + 1] = key end end
	table.sort(out)
	return out
end

-- Level grid: { { label, class, cells = { [i] = cell } }, ... } for the guild and each class
-- present among current members.
function Events.LevelGrid(chars, lv)
	local function row(label, class, keep)
		local keys = sortedKeys(chars, keep)
		local cells = {}
		for i, n in ipairs(Events.LEVELS) do
			cells[i] = Events.Cell(keys, chars, n, function(c) return c.level end, function(key) return lv[key] and lv[key][n] end)
		end
		return { label = label, class = class, cells = cells }
	end
	local grid = { row(nil, nil, function() return true end) }
	local present = {}
	for _, c in pairs(chars) do if c.current and c.class then present[c.class] = true end end
	for _, class in ipairs(CLASS_ORDER) do
		if present[class] then grid[#grid + 1] = row(nil, class, function(c) return c.class == class end) end
	end
	return grid
end

-- Profession grid for the given skill lines: { { line, cells }, ... }.
function Events.ProfGrid(chars, pm, lines)
	local grid = {}
	for _, line in ipairs(lines) do
		local keys = sortedKeys(chars, function() return true end)
		local cells = {}
		for i, n in ipairs(Events.PROF_STEPS) do
			cells[i] = Events.Cell(keys, chars, n, function(c) return c.profs[line] end,
				function(key) return pm[key] and pm[key][line] and pm[key][line][n] end)
		end
		grid[#grid + 1] = { line = line, cells = cells }
	end
	return grid
end

-- Feed: entries plus one "first" line per milestone someone holds, newest first.
function Events.Feed(feed, levelGrid, profGrid)
	local out = {}
	for _, e in ipairs(feed) do out[#out + 1] = e end
	for _, r in ipairs(levelGrid) do
		for i, cell in ipairs(r.cells) do
			if cell.state == "first" then out[#out + 1] = { at = cell.at, kind = "first", key = cell.key, v = Events.LEVELS[i], class = r.class } end
		end
	end
	for _, r in ipairs(profGrid or {}) do
		for i, cell in ipairs(r.cells) do
			if cell.state == "first" then out[#out + 1] = { at = cell.at, kind = "firstProf", key = cell.key, v = Events.PROF_STEPS[i], line = r.line } end
		end
	end
	table.sort(out, function(a, b)
		if a.at ~= b.at then return a.at > b.at end
		if a.kind ~= b.kind then return a.kind < b.kind end
		if a.key ~= b.key then return a.key < b.key end
		return (a.v or 0) < (b.v or 0)
	end)
	return out
end
