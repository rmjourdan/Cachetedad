-- Sync: owner-authored records per character in three collections (p profile, i inventory,
-- r recipes). Each record is { rev, at, d }: only its owner bumps rev; the highest rev wins, a tie
-- goes to the newer server time. A hello carries {coll = {charKey = rev}} and, since 0.5.2, the
-- times of those copies in a (same shape, optional: older versions neither send nor read it);
-- whoever holds a newer copy sends it after a short random wait, cancelled when someone else sends
-- it first.
local _, ns = ...
local L = ns.L
local Sync = {}
ns.Sync = Sync

local COLLS = { p = true, i = true, r = true }
Sync.COLLS = { "p", "i", "r" }
local HELLO_EVERY = 900      -- seconds between periodic hellos

---------------------------------------------------------------------------
-- Pure rules (tested headless)
---------------------------------------------------------------------------
function Sync.Valid(rec)
	return type(rec) == "table" and ns.Finite(rec.rev) and rec.rev >= 1 and rec.rev == math.floor(rec.rev)
		and ns.Finite(rec.at) and type(rec.d) == "table" and true or false
end

-- Is record a newer than b?
function Sync.Newer(a, b)
	if not b then return true end
	if a.rev ~= b.rev then return a.rev > b.rev end
	return a.at > (b.at or 0)
end

-- Stores a peer's record when newer. Returns "stored", "stale", "own" (our key) or "invalid".
function Sync.Accept(recs, coll, key, rec, myKey)
	if not COLLS[coll] or type(key) ~= "string" or key == "" or not Sync.Valid(rec) then return "invalid" end
	if key == myKey then return "own" end
	if Sync.Newer(rec, recs[coll][key]) then
		recs[coll][key] = { rev = rec.rev, at = rec.at, d = rec.d }
		return "stored"
	end
	return "stale"
end

-- field: "rev" (the digest every version reads) or "at" (0.5.2's times, to break a tie).
function Sync.Digest(recs, field)
	local out = {}
	for _, coll in ipairs(Sync.COLLS) do
		local d = {}
		for key, rec in pairs(recs[coll]) do d[key] = rec[field or "rev"] end
		out[coll] = d
	end
	return out
end

-- Records we hold newer than a peer's digest: { { coll, key }, ... }. times: the peer's times
-- (0.5.2+), so an equal revision with an older time is offered too; without them (older versions)
-- the revision alone decides, as before.
function Sync.ToSend(recs, digest, times)
	local out = {}
	if type(digest) ~= "table" then return out end
	for _, coll in ipairs(Sync.COLLS) do
		local theirs = type(digest[coll]) == "table" and digest[coll] or {}
		local at = type(times) == "table" and type(times[coll]) == "table" and times[coll] or {}
		for key, rec in pairs(recs[coll]) do
			local r, t = ns.Finite(theirs[key]), ns.Finite(at[key])
			if not r or rec.rev > r or (rec.rev == r and t and rec.at > t) then out[#out + 1] = { coll, key } end
		end
	end
	return out
end

-- Order-independent hash of a data table, to bump rev only when the content changed.
function Sync.Hash(v)
	local h = 5381
	local function feed(s)
		for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967291 end
	end
	local function walk(x)
		local t = type(x)
		if t ~= "table" then feed(t:sub(1, 1) .. tostring(x) .. ";"); return end
		local keys = {}
		for k in pairs(x) do keys[#keys + 1] = k end
		table.sort(keys, function(a, b)
			local ta, tb = type(a), type(b)
			if ta ~= tb then return ta < tb end
			return a < b
		end)
		feed("{")
		for _, k in ipairs(keys) do walk(k); feed("="); walk(x[k]) end
		feed("}")
	end
	walk(v)
	return h
end

-- Sets our own record for coll; returns the new record when the content changed, else nil.
-- The saved signature counts only while the stored record still matches it: a version before
-- 0.5.1 could store a newer copy of this character's record (played elsewhere) under an
-- unchanged signature, and that copy must be corrected once.
function Sync.SetOwn(g, coll, key, data, now)
	local sk = coll .. ":" .. key
	local hash = Sync.Hash(data)
	local have = g.recs[coll][key]
	if have and g.sigs[sk] == hash and Sync.Hash(have.d) == hash then return nil end
	local rec = { rev = (have and have.rev or 0) + 1, at = now, d = data }
	g.recs[coll][key] = rec
	g.sigs[sk] = hash
	return rec
end

-- A peer holds our own record at a higher rev (wiped SavedVariables, other PC): jump past it.
-- Returns our record to republish, or nil.
function Sync.AdoptOwn(g, coll, key, rec, now)
	local mine = g.recs[coll][key]
	if mine and not Sync.Newer(rec, mine) then return nil end
	if mine then
		mine.rev, mine.at = rec.rev + 1, now
		return mine
	end
	-- Nothing local yet: keep their copy; the next collect bumps past it.
	g.recs[coll][key] = { rev = rec.rev, at = rec.at, d = rec.d }
	g.sigs[coll .. ":" .. key] = nil
	return nil
end

---------------------------------------------------------------------------
-- Network glue
---------------------------------------------------------------------------
local assembler = ns.Wire.NewAssembler()
local pending = {}      -- coll:key -> rev of a relay waiting to go out
local helloTicker
ns.members = ns.members or {}   -- key -> raw name from chat (for whispers)

local function codec()
	Sync.codec = Sync.codec or ns.Wire.NativeCodec()
	return Sync.codec
end

function Sync.Broadcast(qkey, msg, onSent)
	local c = codec()
	if not c then ns.Count("nocodec"); return false end
	local payload = c.encode(msg)
	if type(payload) ~= "string" then ns.Count("encodeError"); return false end
	local parts = ns.Wire.Split(payload, ns.Wire.NewId())
	if not parts then ns.Count("tooBig"); return false end
	ns.Net.Send(qkey, parts, onSent)
	return true
end

function Sync.SendRecord(coll, key)
	local g = ns.GuildDB()
	local rec = g and g.recs[coll][key]
	if not rec then return end
	Sync.Broadcast("r:" .. coll .. ":" .. key, { t = "r", c = coll, k = key, rev = rec.rev, at = rec.at, d = rec.d })
end

function Sync.Hello()
	local g = ns.GuildDB()
	if not (g and ns.me and ns.ready) then return false end
	return Sync.Broadcast("hello", { t = "h", v = ns.VERSION, p = ns.PROTO, d = Sync.Digest(g.recs), a = Sync.Digest(g.recs, "at") })
end

-- While the guild's name cannot be read (a loading screen), our own reads are not stored or sent:
-- the guild may have changed. The latest read of each collection is staged here, in memory, for
-- the membership we were last verified in: when that same guild is read again it is published
-- once; a change of guild discards it and the reads start afresh.
local staged = {}

-- Our own current data for coll: what a read staged during such a moment, else the stored record's.
-- Collect builds each read on it.
function Sync.OwnData(g, coll)
	local d = staged[coll]
	if d == nil then
		local rec = g and ns.me and g.recs[coll][ns.me.key]
		d = rec and rec.d
	end
	return type(d) == "table" and d or nil
end

-- Publishes our own data for coll when it changed. Called by Collect.
function Sync.Publish(coll, data)
	local g = ns.GuildDB()
	if g and ns.me and ns.guildUnverified then staged[coll] = data end
	if not (g and ns.me) or ns.guildUnverified then return end
	local rec = Sync.SetOwn(g, coll, ns.me.key, data, ns.Now())
	if not rec then return end
	ns.Fire("HMD_RECORD", coll, ns.me.key)
	Sync.SendRecord(coll, ns.me.key)
end

local function schedule(g, coll, key)
	local rec = g.recs[coll][key]
	local pk = coll .. ":" .. key
	if pending[pk] and pending[pk] >= rec.rev then return end
	pending[pk] = rec.rev
	local own = ns.me and key == ns.me.key
	local delay = own and (0.5 + math.random()) or (2 + math.random() * 4)
	ns.After(delay, function()
		if pending[pk] ~= rec.rev then return end
		pending[pk] = nil
		Sync.SendRecord(coll, key)
	end)
end

-- The owner listed its own record at the rev we hold (and at its time, when it gave one): our copy
-- is current as of now. Local only (g.conf[key][coll] = time), shown as the data age; a record's
-- `at` moves only when it changes.
local function confirm(g, coll, key, rev, at)
	local mine = g.recs[coll] and g.recs[coll][key]
	if not (mine and rev == mine.rev) or (at ~= nil and at ~= mine.at) then return end
	ns.TableIn(ns.TableIn(g, "conf"), key)[coll] = ns.Now()   -- a saved branch of another type starts over
end

-- When our copy of key's coll record was last known to be current: own records now, else the
-- later of its change time and the last confirmation by its owner.
function Sync.AsOf(g, coll, key)
	local rec = g and g.recs[coll] and g.recs[coll][key]
	if not rec then return nil end
	if ns.me and key == ns.me.key then return ns.Now() end
	local c = type(g.conf) == "table" and type(g.conf[key]) == "table" and g.conf[key][coll]
	return math.max(rec.at, type(c) == "number" and c or 0)
end

local function onHello(g, sender, msg)
	ns.Fire("HMD_HELLO", sender, msg)
	local times = type(msg.a) == "table" and msg.a or nil
	for _, coll in ipairs(Sync.COLLS) do
		local theirs = type(msg.d) == "table" and type(msg.d[coll]) == "table" and msg.d[coll] or {}
		local at = times and (type(times[coll]) == "table" and times[coll][sender] or false)
		confirm(g, coll, sender, theirs[sender], at)
	end
	for _, it in ipairs(Sync.ToSend(g.recs, msg.d, times)) do schedule(g, it[1], it[2]) end
end

local function onRecord(g, sender, msg)
	local coll, key = msg.c, msg.k
	-- the inventory and recipes of a member gone over 30 days are not taken back (Roster.lua)
	if (coll == "i" or coll == "r") and type(key) == "string" and ns.Roster.Departed(g, key) then
		ns.Count("rejected.departed")
		return
	end
	local rec = { rev = msg.rev, at = msg.at, d = msg.d }
	local st = Sync.Accept(g.recs, coll, key, rec, ns.me and ns.me.key)
	ns.Count("rec." .. st)
	if st == "invalid" then return end
	-- Someone already sent this copy (or a newer one): our relay is not needed. An equal revision
	-- from an earlier time is older (Sync.Newer) and leaves it.
	local pk = coll .. ":" .. key
	local mine = g.recs[coll][key]
	local current = not (mine and Sync.Newer(mine, rec))
	if pending[pk] and msg.rev >= pending[pk] and current then
		pending[pk] = nil
		ns.Count("relaySuppressed")
	end
	if st ~= "own" and mine and current then ns.Net.Drop("r:" .. pk) end
	if st == "own" then
		local had = g.recs[coll][key] ~= nil
		local adopted = Sync.AdoptOwn(g, coll, key, rec, ns.Now())
		-- the first copy of a collection we had nothing of (a wiped SavedVariables): kept at their
		-- revision, sent to no one, and indexed and shown now, not at the next changed scan
		if not had and g.recs[coll][key] then ns.Fire("HMD_RECORD", coll, key) end
		-- What the client cannot read again is merged from their copy, so a wiped SavedVariables or a
		-- second PC never erases it: milestone times (p) and the last bank read (i, until the bank
		-- is opened again).
		local mine = g.recs[coll][key]
		local merged = false
		if mine and type(mine.d) == "table" and mine.d ~= rec.d then
			if coll == "p" then merged = ns.Events.UnionInto(mine.d, rec.d)
			elseif coll == "i" then merged = ns.Collect.MergeBank(mine.d, rec.d) end
		end
		if merged then
			-- the signature is the merged data, so an unchanged scan or profile rebuild does not bump
			-- again (Events.UnionInto derives names the way the profile rebuild does)
			g.sigs[coll .. ":" .. key] = Sync.Hash(mine.d)
			if not adopted then mine.rev, mine.at = mine.rev + 1, ns.Now(); adopted = mine end
			ns.Fire("HMD_RECORD", coll, key)
		end
		if adopted then
			ns.Count("ownAdopted")
			Sync.SendRecord(coll, key)
		end
	elseif st == "stored" then
		-- a newer copy of one of this account's characters (played elsewhere): its saved signature
		-- no longer describes the record, so the next scan on that character publishes again
		g.sigs[coll .. ":" .. key] = nil
		ns.Fire("HMD_RECORD", coll, key)
	end
	if sender == key and st ~= "invalid" then confirm(g, coll, key, msg.rev, msg.at) end
end

ns.On("HMD_PART", function(sender, raw, text)
	local g = ns.GuildDB()
	if not g then return end
	if ns.guildUnverified then ns.Count("rejected.unverified"); return end   -- it may be another guild's
	local payload, why, extra = assembler.Feed(sender, text, GetTime())
	if not payload then
		if why then ns.Count("rejected." .. why) end
		if why == "proto" and type(extra) == "number" and extra > ns.PROTO then ns.Fire("HMD_NEWER_PROTO", sender) end
		return
	end
	local c = codec()
	local msg = c and c.decode(payload)
	if type(msg) ~= "table" then ns.Count("rejected.decode"); return end
	ns.Count("recvMsgs")
	ns.members[sender] = raw
	if msg.t == "h" then onHello(g, sender, msg)
	elseif msg.t == "r" then onRecord(g, sender, msg)
	elseif msg.t == "e" then ns.Errors.OnReport(sender, msg)   -- 0.5.0: a guildmate's error summary
	else ns.Count("rejected.type") end
end)

-- A guild change: relays waiting for the old guild never go (their timers find nothing pending)
-- and parts of a message from the old guild are not joined to the new one's.
ns.On("HMD_GUILD", function()
	pending = {}
	assembler = ns.Wire.NewAssembler()
	staged = {}
end)

-- The same guild read again (a change fired HMD_GUILD first and emptied the stage): publish
-- what was read meanwhile, once.
ns.On("HMD_GUILD_KNOWN", function()
	local list = staged
	staged = {}
	for _, coll in ipairs(Sync.COLLS) do
		if list[coll] then Sync.Publish(coll, list[coll]) end
	end
end)

-- First hello a few seconds after the guild and our own key are known (Roster sets ns.ready),
-- then every 15 minutes.
ns.On("HMD_READY", function()
	ns.Debounce("hello", 8 + math.random() * 7, Sync.Hello)
	if not helloTicker then helloTicker = C_Timer.NewTicker(HELLO_EVERY, function() Sync.Hello() end) end
end)

function Sync.Status()
	local g = ns.GuildDB()
	if not g then return "sync: no guild" end
	local n = {}
	for _, coll in ipairs(Sync.COLLS) do
		local c = 0
		for _ in pairs(g.recs[coll]) do c = c + 1 end
		n[#n + 1] = coll .. "=" .. c
	end
	local p = 0
	for _ in pairs(pending) do p = p + 1 end
	return ("records %s  relaysPending=%d  codec=%s"):format(table.concat(n, " "), p, codec() and "ok" or "missing")
end

ns.commands.sync = function()
	if Sync.Hello() then ns.Print(L.SYNC_SENT) end
end
