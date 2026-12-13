-- Errors: Cachetedad's own Lua errors. Two sources feed one capture: errors that escape to the
-- client (one link in the client's error handler chain, which passes every error on unchanged)
-- and errors our guards catch (ns.Call, ns.Fire, ns.After, through ns.Protect). Only errors whose
-- place is one of our files are kept, in CachetedadDB.errors (bounded). Each one is summarized once
-- to the guild channel (never its stack or locals); guildmates' summaries are kept per guild.
-- The list itself is ErrorsPanel.lua (/kht errors).
local _, ns = ...
local L = ns.L
local E = {}
ns.Errors = E

E.MAX_OWN = 20          -- own errors kept (the oldest goes)
E.MAX_RECV = 40         -- guildmates' summaries kept per guild
E.MAX_PER_SENDER = 5    -- of those, from one sender
E.FIRST_DELAY = 10      -- seconds before a summary goes out, so the count of a burst shows
E.GAP = 60              -- seconds between two summaries
E.SESSION_CAP = 5       -- summaries one session sends
E.NOTICE_CAP = 5        -- chat lines for guildmates' reports per session
local MAX_MSG, MAX_STACK, MAX_LOCALS, WIRE_MSG = 300, 2500, 1500, 100
-- How far up the stack capture() looks for the failing code. Between our handler and it sit the
-- client's own frames, other addons' links in the handler chain and their tail calls (the client
-- logged twelve of those for one error), so the level is found by the error's place, never fixed.
local MAX_LEVEL = 60

local pending = {}      -- errors caught before the saved variables load
local busy = false
local noticed = false   -- the player's own one line per session
local prev              -- the handler that was there before ours

---------------------------------------------------------------------------
-- Pure rules (tested headless)
---------------------------------------------------------------------------
-- "Interface/AddOns/Cachetedad/Index.lua" (either slash) -> "Index.lua"; nil for any other folder.
local function ownFile(path)
	return path:match("[/\\]Cachetedad[/\\]([^/\\]+%.lua)$") or path:match("^Cachetedad[/\\]([^/\\]+%.lua)$")
end

-- The place of an error: file, line and the message without its place, when it is ours. The
-- message names the place ("Interface/AddOns/Cachetedad/Index.lua:183: attempt to ..."); one
-- without a place (error(x, 0), a table) is ours only when the first addon frame of its stack is.
function E.Parse(msg, stack)
	if type(msg) ~= "string" then return nil end
	local path, line, text = msg:match("^([^%s%[%]]-%.lua):(%d+):%s*(.*)$")
	if path then
		local file = ownFile(path)
		if not file then return nil end
		return file, tonumber(line), text
	end
	if type(stack) ~= "string" then return nil end
	for p, ln in stack:gmatch("([^%s%[%]<>]+%.lua)%]?:(%d+):") do
		local file = ownFile(p)
		if file ~= "Errors.lua" then   -- our own handler frames never decide
			if not file then return nil end
			return file, tonumber(ln), msg
		end
	end
	return nil
end

-- Text that came from an error or a peer, safe to draw: no escape sequences, no control
-- characters, at most max bytes and never a cut UTF-8 letter.
local function clean(s, max)
	s = s:gsub("|", "/"):gsub("%c", " ")
	if #s > max then s = s:sub(1, max):gsub("[\192-\255][\128-\191]*$", "") end
	return s
end

local function key(v, f, l, m) return v .. "|" .. f .. "|" .. l .. "|" .. m end

local function validOwn(e)
	return type(e) == "table" and type(e.k) == "string" and type(e.v) == "string" and type(e.f) == "string"
		and type(e.l) == "number" and type(e.m) == "string" and type(e.n) == "number" and type(e.at) == "number"
end

-- The summary that goes to the guild: version, place, the start of the message, the count.
function E.Summary(e)
	return { t = "e", v = e.v:sub(1, 20), f = e.f:sub(1, 40), l = e.l, m = clean(e.m, WIRE_MSG), n = e.n }
end

---------------------------------------------------------------------------
-- Own errors
---------------------------------------------------------------------------
local function own()
	local list = ns.db and ns.db.errors
	if type(list) == "table" then return list end
	pending = pending or {}
	return pending
end
function E.Own() return own() end

-- Moves entry i of list to the front (newest first).
local function toFront(list, i)
	local e = table.remove(list, i)
	table.insert(list, 1, e)
	return e
end

local sentKeys, sentCount, outbox, sending, lastSend = {}, 0, {}, false, nil

local function now() return (GetTime and GetTime()) or 0 end

-- Summaries leave from a timer, never from inside the handler: the first after FIRST_DELAY, the
-- next GAP after the one before.
local function pump()
	if sending or not outbox[1] then return end
	sending = true
	local wait = E.FIRST_DELAY
	if lastSend then wait = math.max(wait, lastSend + E.GAP - now()) end
	ns.After(wait, function()
		sending = false
		local e = table.remove(outbox, 1)
		if e and ns.Sync and ns.guildKey then   -- no guild, no summary (and no send queue left ticking)
			lastSend = now()
			ns.Sync.Broadcast("err:" .. e.k, E.Summary(e))
		end
		pump()
	end)
end

-- Marked as sent before anything is queued: an error inside the send path cannot loop.
local function queueSummary(e)
	if sentKeys[e.k] or sentCount >= E.SESSION_CAP then return end
	sentKeys[e.k] = true
	sentCount = sentCount + 1
	outbox[#outbox + 1] = e
	pump()
end

-- debugstack / debuglocals as text, or nil (missing, refusing or secret).
local function readable(fn, ...)
	local ok, v = pcall(fn, ...)
	if ok and type(v) == "string" and v ~= "" and not ns.IsSecret(v) then return v end
	return nil
end

local function capture(msg, placedOnly)
	if type(msg) ~= "string" or ns.IsSecret(msg) then return end
	local stack
	local file, line, text = E.Parse(msg)
	if not file then
		-- another addon's place: not ours. A guard's error without a place is a client API
		-- refusing (the guard itself is the first frame of ours on the stack): not ours either.
		if placedOnly or msg:find("^[^%s%[%]]-%.lua:%d+:") then return end
		stack = readable(_G.debugstack, 2, 30, 10)
		file, line, text = E.Parse(msg, stack)
		if not file then return end
	end
	text = clean(text, MAX_MSG)
	local k, list, at = key(ns.VERSION, file, line, text), own(), ns.Now()
	local e
	for i = 1, #list do
		if list[i].k == k then e = toFront(list, i); break end
	end
	if e then
		e.n, e.at = e.n + 1, at
	else
		-- the failing frame is the first one at the error's place: the stack starts there and the
		-- locals are that frame's; not found, the stack stays as it is and no locals are kept
		local want, lo = "Cachetedad[/\\]" .. (file:gsub("%.", "%%.")) .. "%]?:" .. line .. ":", nil
		for lv = 2, MAX_LEVEL do
			local top = readable(_G.debugstack, lv, 1, 0)
			if not top then break end
			if top:match("^[^\n]*"):find(want) then
				stack = readable(_G.debugstack, lv, 20, 10)
				lo = readable(_G.debuglocals, lv)
				break
			end
		end
		stack = stack or readable(_G.debugstack, 2, 30, 10)
		e = { k = k, v = ns.VERSION, f = file, l = line, m = text, n = 1, at = at, first = at,
			st = stack and stack:sub(1, MAX_STACK) or "", lo = lo and lo:sub(1, MAX_LOCALS) or nil }
		table.insert(list, 1, e)
		while #list > E.MAX_OWN do table.remove(list) end
	end
	ns.Count("ownError")
	if not noticed and ns.db then
		noticed = true
		ns.Print(L.ERR_NOTICE_OWN)
	end
	queueSummary(e)
	if E.OnChange then E.OnChange() end
end

-- Records msg when it is one of ours. Never raises and never runs twice at once: an error
-- inside the capture (or in something it calls) is dropped, not captured again. placedOnly (the
-- guards in Core.lua): only a message that names one of our files counts.
function E.Capture(msg, placedOnly)
	if busy then return end
	busy = true
	pcall(capture, msg, placedOnly)
	busy = false
end

-- Our link in the client's error handler chain: record, then hand the same arguments on.
local function handler(msg, ...)
	if not ns.handing then E.Capture(msg) end
	return prev(msg, ...)
end

do
	local get, set = _G.geterrorhandler, _G.seterrorhandler
	local ok, current = pcall(get)
	-- without a handler to pass errors on to, ours would hide them: then stay out of the chain
	if type(set) == "function" and ok and type(current) == "function" then
		prev = current
		pcall(set, handler)
		local ok2, now2 = pcall(get)
		E.hooked = ok2 and now2 == handler
	end
end

ns.On("HMD_DB", function()
	local list = {}
	for _, e in ipairs(type(ns.db.errors) == "table" and ns.db.errors or {}) do
		if validOwn(e) and #list < E.MAX_OWN then list[#list + 1] = e end
	end
	pending = pending or {}
	for i = #pending, 1, -1 do
		local p, merged = pending[i], false
		for _, e in ipairs(list) do
			if e.k == p.k then e.n, e.at, merged = e.n + p.n, math.max(e.at, p.at), true; break end
		end
		if not merged then table.insert(list, 1, p) end
	end
	while #list > E.MAX_OWN do table.remove(list) end
	ns.db.errors = list
	pending = nil
end)

---------------------------------------------------------------------------
-- Guildmates' summaries
---------------------------------------------------------------------------
function E.Reports()
	local g = ns.GuildDB()
	if not g then return {} end
	if type(g.errs) ~= "table" then g.errs = {} end
	return g.errs
end

-- The player sees a line for a guildmate's report when they lead the guild (rank 0 in the
-- roster) or the client says they are an officer; anyone can switch it with the window's toggle.
function E.NoticesOn()
	local s = ns.db and ns.db.settings and ns.db.settings.errNotices
	if type(s) == "boolean" then return s end
	for _, m in ipairs(ns.Roster and ns.Roster.members or {}) do
		if ns.me and m.key == ns.me.key and m.rankIndex == 0 then return true end
	end
	local v = ns.Call(C_GuildInfo and C_GuildInfo.IsGuildOfficer)
	return not ns.IsSecret(v) and v == true
end

local peerNoticed, peerNotices = {}, 0

-- A summary from another player: validated and bounded before it is kept; anything else is
-- dropped without a word (counted in /kht diag as rejected.err).
function E.OnReport(sender, msg)
	local v, f, l, m, n = msg.v, msg.f, msg.l, msg.m, msg.n
	if type(sender) ~= "string" or type(v) ~= "string" or #v > 20 or not v:match("^[%w%.%-]+$")
		or type(f) ~= "string" or #f > 40 or not f:match("^[%w_]+%.lua$")
		or type(l) ~= "number" or l ~= math.floor(l) or l < 1 or l > 1000000
		or type(m) ~= "string" or type(n) ~= "number" or n ~= math.floor(n) or n < 1 then
		ns.Count("rejected.err")
		return
	end
	m, n = clean(m, WIRE_MSG), math.min(n, 1000000)
	local list = E.Reports()
	local k, at, e, mine = key(v, f, l, m), ns.Now(), nil, 0
	for i = 1, #list do
		if list[i].who == sender and list[i].k == k then e = toFront(list, i); break end
	end
	if e then
		e.n, e.at = math.max(e.n, n), at
	else
		e = { who = sender, k = k, v = v, f = f, l = l, m = m, n = n, at = at }
		table.insert(list, 1, e)
		for i = 1, #list do if list[i].who == sender then mine = mine + 1 end end
		for i = #list, 1, -1 do   -- this sender's oldest go first
			if mine <= E.MAX_PER_SENDER then break end
			if list[i].who == sender then table.remove(list, i); mine = mine - 1 end
		end
		while #list > E.MAX_RECV do table.remove(list) end
	end
	ns.Count("recvErr")
	local nk = sender .. "|" .. k
	if not peerNoticed[nk] and peerNotices < E.NOTICE_CAP and E.NoticesOn() then
		peerNoticed[nk] = true
		peerNotices = peerNotices + 1
		ns.Print(L.ERR_NOTICE_PEER:format(ns.UI.NameOf(sender), v, f .. ":" .. l))
	end
	if E.OnChange then E.OnChange() end
end

---------------------------------------------------------------------------
-- What the list shows
---------------------------------------------------------------------------
-- Own errors and guildmates' summaries, newest first. old: a newer Cachetedad is known (our own,
-- or one a guildmate's hello carried), so the report may already be fixed.
function E.Rows()
	local newest = ns.VERSION
	local g = ns.GuildDB()
	for _, x in pairs(g and g.vers or {}) do
		if type(x) == "table" and ns.Versions.Newer(x.v, newest) then newest = x.v end
	end
	local rows = {}
	for _, e in ipairs(own()) do
		if validOwn(e) then rows[#rows + 1] = { own = true, entry = e, who = ns.me and ns.me.key, v = e.v, f = e.f, l = e.l, m = e.m, n = e.n, at = e.at } end
	end
	for _, r in ipairs(g and E.Reports() or {}) do
		if type(r) == "table" and type(r.who) == "string" and validOwn(r) then
			rows[#rows + 1] = { own = false, entry = r, who = r.who, v = r.v, f = r.f, l = r.l, m = r.m, n = r.n, at = r.at }
		end
	end
	for _, row in ipairs(rows) do row.old = ns.Versions.Newer(newest, row.v) end
	table.sort(rows, function(a, b) return a.at > b.at end)
	return rows, newest
end

local function when(t) return date and date("%Y-%m-%d %H:%M", t) or tostring(t) end

-- The full text of an own error, to copy and paste where the guild talks: the addon version and
-- the client build first, then where, the message, the stack and the locals.
function E.CopyText(e)
	local version, build = ns.Call(_G.GetBuildInfo)
	local out = {
		L.ERR_COPY_HEAD:format(e.v),
		L.ERR_COPY_CLIENT:format(tostring(version or "?"), tostring(build or "?"), tostring(ns.Call(_G.GetLocale) or "?")),
		L.ERR_COPY_WHEN:format(when(e.first or e.at), when(e.at), e.n),
		L.ERR_COPY_WHERE:format(e.f .. ":" .. e.l),
		L.ERR_COPY_MESSAGE:format(e.m),
	}
	if type(e.st) == "string" and e.st ~= "" then out[#out + 1] = L.ERR_COPY_STACK .. "\n" .. e.st end
	if type(e.lo) == "string" and e.lo ~= "" then out[#out + 1] = L.ERR_COPY_LOCALS .. "\n" .. e.lo end
	return table.concat(out, "\n")
end

-- What a guildmate's summary says (it has no stack: that stays on their computer).
function E.PeerText(r)
	return table.concat({
		L.ERR_COPY_HEAD:format(r.v),
		L.ERR_PEER_WHO:format(ns.UI.NameOf(r.who)),
		L.ERR_COPY_WHEN:format(when(r.at), when(r.at), r.n),
		L.ERR_COPY_WHERE:format(r.f .. ":" .. r.l),
		L.ERR_COPY_MESSAGE:format(r.m),
		L.ERR_PEER_HINT,
	}, "\n")
end

function E.Status()
	return ("errors own=%d received=%d sent=%d handler=%s xpcallArgs=%s"):format(#own(), #E.Reports(), sentCount,
		E.hooked and "chained" or "not chained", ns.XARGS and "yes" or "no")
end

-- /kht errors test: a deliberate, labelled error through the real path. It is raised from a
-- timer, the way a real one is: the client's handler gets it (its error window shows it when the
-- player has Lua errors on), our link records it, and its summary goes to the guild.
function E.Test()
	ns.Print(L.ERR_TEST_SENT)
	C_Timer.After(0, function() error(L.ERR_TEST_TEXT) end)
end
