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
local MAX_MSG, MAX_STACK, MAX_LOCALS, WIRE_MSG = 300, 2500, 1500, 100   -- bytes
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
-- "Interface/AddOns/Cachetedad/Index.lua" (either slash, any case of the first two folders) ->
-- "Index.lua"; also the short "Cachetedad/Index.lua". nil for any other folder, a look-alike, or a
-- folder named Cachetedad somewhere inside another addon.
local function ownFile(path)
	return path:match("^[Ii][Nn][Tt][Ee][Rr][Ff][Aa][Cc][Ee][/\\][Aa][Dd][Dd][Oo][Nn][Ss][/\\]Cachetedad[/\\]([^/\\]+%.lua)$")
		or path:match("^Cachetedad[/\\]([^/\\]+%.lua)$")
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
	if #s > max then s = s:sub(1, max) end
	-- a last letter cut short (here or already by the client) goes
	local lead, tail = s:match("()([\192-\255][\128-\191]*)$")
	if lead and #tail < (tail:byte(1) >= 240 and 4 or tail:byte(1) >= 224 and 3 or 2) then s = s:sub(1, lead - 1) end
	return s
end

-- One line of a stack or locals dump, cleaned, at most max bytes; a cut line ends in "...".
local function cutLine(s, max)
	s = clean(s, #s)
	if #s > max then s = clean(s, max - 3) .. "..." end
	return s
end

-- text cut at whole lines to at most max bytes (each line cleaned and at most 200 bytes); the
-- lines that do not fit are counted in a last line. Used for the stack.
function E.CutLines(text, max)
	local lines = {}
	for line in ((text:gsub("\n+$", "")) .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = cutLine(line, 200) end
	local whole = table.concat(lines, "\n")
	if #whole <= max then return whole end
	local budget, size, n = max - #L.ERR_OMITTED - 8, 0, 0
	while n < #lines and size + #lines[n + 1] + 1 <= budget do n = n + 1; size = size + #lines[n] + 1 end
	return table.concat(lines, "\n", 1, n) .. "\n" .. L.ERR_OMITTED:format(#lines - n)
end

-- Names an error message quotes, with where they live: a variable of the frame (column 0 of the
-- dump: "local 'b'", "upvalue 'b'", or a bare 'b') or a field of one of its tables ("field
-- 'closed'", "method 'x'"). A global is not in the dump. Each name once. { { name, isVariable }, ... }
local function namedIn(msg)
	local out, seen = {}, {}
	for pre, name in msg:gmatch("(%a*)%s*'([%a_][%w_]*)'") do
		local isVar = not (pre == "field" or pre == "method")
		if pre ~= "global" and not seen[name .. tostring(isVar)] then
			seen[name .. tostring(isVar)] = true
			out[#out + 1] = { name, isVar }
		end
	end
	return out
end

-- Where named n sits in a dump: a variable at column 0, a field indented.
local function namePattern(n) return (n[2] and "\n" or "\n%s+") .. n[1] .. "%s*=" end

-- True when the locals text lo has every name the message quotes where it lives (a field of the
-- same name does not stand for a variable), each exactly once, or the message quotes none. A
-- name shown in several places (the same field in many tables, a shadowed local) does not say
-- which one failed, so a later sample may still replace it.
local function hasNamed(lo, msg)
	for _, n in ipairs(namedIn(msg)) do
		local _, count = ("\n" .. (lo or "")):gsub(namePattern(n), "")
		if count ~= 1 then return false end
	end
	return true
end

-- The failing frame's locals, chosen and cut to what helps find the bug; they stay on this
-- computer. The client's dump has one variable per line at column 0 ("b=nil", "a=<table>{", or
-- spaced, see spaced below) with a table's fields indented under it. The variables the message names (and the tables
-- holding a field it names; for "(a nil value)" the ones that are nil there first) come first,
-- then the others in their order (the ones declared next to a named variable first, a name seen
-- already after them), then the big or noisy ones as one short line each (the locale table,
-- the namespace, frames, functions, temporaries). A table keeps its first-level fields only, the
-- named ones first, whole entries only; its last line says how many were left out, and that
-- line and the closing brace count in its budget. A name the parse did not find where it
-- lives (an indented, packed or unclosed dump) is shown by the text after each of its first LOC_ALT mentions in the
-- dump (the first may be another table's field of that name), marked "~ " and ahead of
-- everything, inside the same byte budget; such a line does not count as found, so a later
-- sample may replace it. Only the byte budget limits how many variables are kept.
local LOC_ALT, LOC_LINE, LOC_TABLE, LOC_FIELDS = 3, 96, 240, 12
local NOISY = { L = true, ns = true, _G = true }
-- A dump line read in either shape: the client's ("L=<table>{", " KEY=\"value\"", "b=nil") or the
-- spaced one ("L = <table> {", " key = value"). Its key is the text before the first "=", or a
-- bracketed key whole (["x=y"], [7]: an "=" or a brace inside it is not the line's), and the line
-- is written back spaced ("key = value", "<table> {"), so every rule and the copy read one shape.
-- The name matched with the message is the key, unquoted (["bad"] is bad).
-- Seen in a real client dump: the table head and its fields; assumed: scalars and the closing "}".
local function split(text)
	local key, value = text:match('^(%[%b""%])%s*=%s*(.*)$')
	if not key then key, value = text:match("^(%[%b''%])%s*=%s*(.*)$") end
	if not key then key, value = text:match("^(%[[^%]\"']*%])%s*=%s*(.*)$") end
	if not key then key, value = text:match("^([^=]-)%s*=%s*(.*)$") end
	return key, value
end
local function nameOf(text)
	local key = split(text) or text
	return key:match('^%["(.*)"%]$') or key:match("^%['(.*)'%]$") or key
end
local function spaced(text)
	local name, value = split(text)
	if not name or name == "" then return text end
	return name .. " = " .. (value:gsub("^<table>%s*{$", "<table> {"))
end

function E.Locals(raw, msg)
	local vars, depth, cur = {}, 0, nil
	for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
		local text = spaced(line:match("^%s*(.-)%s*$"))
		if depth == 0 and line:match("^[^%s}]") then
			cur = { head = text, name = nameOf(text), fields = {}, n = 0 }
			vars[#vars + 1] = cur
			if text:sub(-1) == "{" then depth = 1 end
		elseif cur and depth > 0 and text ~= "" then
			if text == "}" then
				depth = depth - 1
			else
				if depth == 1 then
					cur.n = cur.n + 1
					cur.fields[#cur.fields + 1] = text:sub(-1) == "{" and (text .. "...}") or text
				end
				if text:sub(-1) == "{" then depth = depth + 1 end
			end
		end
	end
	local names = namedIn(msg)
	local vnames, fnames = {}, {}
	for _, n in ipairs(names) do if n[2] then vnames[n[1]] = true else fnames[n[1]] = true end end
	-- "(a nil value)": a named variable or field that is nil here goes ahead of the other hits
	local wantNil, exact = msg:find("(a nil value)", 1, true) ~= nil, 0
	-- the variables declared next to a named one (the other operand of a comparison or an
	-- arithmetic, most of the time) go ahead of the other unnamed ones
	local near, nearN = {}, 0
	for i, e in ipairs(vars) do if vnames[e.name] then near[i - 1], near[i + 1] = true, true end end
	local first, rest, again, noisy, seen = {}, {}, {}, {}, {}
	for i, e in ipairs(vars) do
		local value = e.head:match("^.-=%s*(.*)$") or ""
		local isTable = e.head:sub(-1) == "{"
		local order, hit = {}, vnames[e.name]
		local isNil = hit and value == "nil"
		for _, f in ipairs(e.fields) do if fnames[nameOf(f)] then order[#order + 1] = f; hit = true; isNil = isNil or f:find("=%s*nil$") ~= nil end end
		if NOISY[e.name] or (not hit and (e.name == "(*temporary)" or value:find("^<function>") or value:find("^<userdata>")
			or e.n > LOC_FIELDS or (e.fields[1] and e.fields[1]:find("^0 = <userdata>")))) then
			noisy[#noisy + 1] = isTable and cutLine(("%s = <table> {%d fields}"):format(e.name, e.n), LOC_LINE) or cutLine(e.head, LOC_LINE)
		else
			local lines = { cutLine(e.head, LOC_LINE) }
			if isTable then
				for _, f in ipairs(e.fields) do if not fnames[nameOf(f)] then order[#order + 1] = f end end
				local all = #lines[1] + 2
				for _, f in ipairs(order) do all = all + #cutLine(f, LOC_LINE) + 2 end
				local room = all <= LOC_TABLE and LOC_TABLE or LOC_TABLE - #L.ERR_OMITTED:format(e.n) - 2
				local size, kept = #lines[1] + 2, 0   -- the head and the closing "\n}"
				for _, f in ipairs(order) do
					local fl = " " .. cutLine(f, LOC_LINE)
					if size + #fl + 1 > room then break end
					lines[#lines + 1], size, kept = fl, size + #fl + 1, kept + 1
				end
				if kept < e.n then lines[#lines + 1] = " " .. L.ERR_OMITTED:format(e.n - kept) end
				lines[#lines + 1] = "}"
			end
			local block = table.concat(lines, "\n")
			if hit and wantNil and isNil then exact = exact + 1; table.insert(first, exact, block)
			elseif hit then first[#first + 1] = block elseif seen[e.name] then again[#again + 1] = block
			elseif near[i] then nearN = nearN + 1; table.insert(rest, nearN, block) else rest[#rest + 1] = block end
			seen[e.name] = true
		end
	end
	local out, size, left = {}, 0, 0
	local budget = MAX_LOCALS - #L.ERR_OMITTED - #L.ERR_LOCALS_CUT - 16
	local found = table.concat(first, "\n")
	-- the exact hits keep their room: mentions found by text only use what is left
	local reserved = #first > 0 and #found + 1 or 0
	for _, n in ipairs(names) do
		if not ("\n" .. found):find(namePattern(n)) then
			-- a line that starts with the name (a variable of its own) first, then other mentions
			local starts, others = {}, {}
			local from = 1
			while #starts < LOC_ALT do
				local at = (" " .. raw):find("[^%w_]" .. n[1] .. "%s*=", from)
				if not at then break end
				if at == 1 or raw:sub(at - 1, at - 1) == "\n" then starts[#starts + 1] = at
				elseif #others < LOC_ALT then others[#others + 1] = at end
				from = at + 1
			end
			for _, o in ipairs(others) do starts[#starts + 1] = o end
			for k = 1, math.min(LOC_ALT, #starts) do
				local at = starts[k]
				local alt = "~ " .. cutLine(spaced(raw:sub(at):match("^[^\n]*"):match("^(.-)%s*$")), LOC_LINE)
				if size + #alt + 1 + reserved <= budget then out[#out + 1], size = alt, size + #alt + 1 end
			end
		end
	end
	for _, group in ipairs({ first, rest, again, noisy }) do
		for _, block in ipairs(group) do
			if size + #block + 1 <= budget then
				out[#out + 1], size = block, size + #block + 1
			else
				left = left + 1
			end
		end
	end
	if left > 0 then out[#out + 1] = L.ERR_OMITTED:format(left) end
	if depth > 0 then out[#out + 1] = L.ERR_LOCALS_CUT end   -- the dump itself ends inside a table
	return table.concat(out, "\n")
end

local function key(v, f, l, m) return v .. "|" .. f .. "|" .. l .. "|" .. m end

local function validOwn(e)
	return type(e) == "table" and type(e.k) == "string" and type(e.v) == "string" and type(e.f) == "string"
		and type(e.l) == "number" and type(e.m) == "string" and type(e.n) == "number" and type(e.at) == "number"
end

-- Optional fields of an own entry and their type: first seen, stack, locals, and the character,
-- client version, build and locale the stored sample was taken with (0.5.1; older entries lack
-- them and show "?").
local OPTIONAL = { first = "number", st = "string", lo = "string", who = "string", cv = "string", cb = "string", cl = "string" }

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

local sentKeys, sentCount, outbox, sending, lastSend, inFlight = {}, 0, {}, false, nil, nil
local POLL = 5          -- seconds between looks at a summary still waiting in the send queue

local function now() return (GetTime and GetTime()) or 0 end

-- Summaries leave from a timer, never from inside the handler: the first FIRST_DELAY after it is
-- queued, each next one GAP after the one before really left. Combat can hold the send queue, so
-- the gap counts from the send, not from the hand-off. A summary belongs to the guild it was
-- recorded in (item.g: its key, false for none) and never goes to another one; one recorded
-- before the guild was first read (g nil, before login) waits for that read and belongs to it.
-- One recorded in a guild whose name was never read cannot be tied to the guild a later read
-- names (the membership may have changed meanwhile, in any order of events): it stays in the
-- local list only (g false).
local function pump()
	if sending or not outbox[1] then return end
	sending = true
	local wait = E.FIRST_DELAY
	if inFlight then wait = POLL
	elseif lastSend then wait = math.max(wait, lastSend + E.GAP - now()) end
	ns.After(wait, function()
		sending = false
		if inFlight then
			if ns.Net.IsQueued(inFlight) then return pump() end
			inFlight = nil   -- sent (lastSend holds when) or dropped
			if lastSend and now() < lastSend + E.GAP then return pump() end
		end
		local item
		for i, it in ipairs(outbox) do
			if it.g ~= nil then item = table.remove(outbox, i); break end
		end
		if not item then return end   -- only unbound ones: the guild read calls pump again
		-- no guild, no summary (and no send queue left ticking)
		if ns.Sync and ns.guildKey and item.g == ns.guildKey then
			inFlight, lastSend = "err:" .. item.e.k, now()
			ns.Sync.Broadcast(inFlight, E.Summary(item.e), function() lastSend = now() end)
		end
		pump()
	end)
end

-- The guild a summary recorded now belongs to: the one we are in (also while its name cannot be
-- read again: if it changed, HMD_GUILD drops the summary), false when a read said none or in a
-- guild whose name was never read (no guild can be proven), nil before any read (before login).
local function binding()
	if ns.guildKey then return ns.guildKey end
	if ns.guildKnown and not ns.guildUnverified then return false end
	if ns.guildUnverified then return false end
	return nil
end

-- Marked as sent before anything is queued: an error inside the send path cannot loop.
local function queueSummary(e)
	if sentKeys[e.k] or sentCount >= E.SESSION_CAP then return end
	sentKeys[e.k] = true
	sentCount = sentCount + 1
	outbox[#outbox + 1] = { e = e, g = binding() }
	pump()
end

-- A guild change ends the membership the waiting summaries belong to; the first read binds the
-- ones recorded before it, once.
ns.On("HMD_GUILD", function()
	local keep = {}
	for _, it in ipairs(outbox) do if it.g == nil then keep[#keep + 1] = it end end
	outbox = keep
end)
ns.On("HMD_GUILD_KNOWN", function()
	local g = binding()
	if g == nil then return end
	for _, it in ipairs(outbox) do if it.g == nil then it.g = g end end
	pump()
end)

-- debugstack / debuglocals as text, or nil (missing, refusing or secret).
local function readable(fn, ...)
	local ok, v = pcall(fn, ...)
	if ok and type(v) == "string" and v ~= "" and not ns.IsSecret(v) then return v end
	return nil
end

-- The failing frame is the first one whose place is the error's: the stack starts there and the
-- locals are that frame's. Not found: the stack from here and no locals.
local function sample(file, line, msg)
	for lv = 2, MAX_LEVEL do
		local top = readable(_G.debugstack, lv, 1, 0)
		if not top then break end
		local p, ln = top:match("^[^\n]*"):match("([^%s%[%]<>]+%.lua)%]?:(%d+):")
		if p and ownFile(p) == file and tonumber(ln) == line then
			local raw = readable(_G.debuglocals, lv)
			local ok, lo = pcall(E.Locals, raw or "", msg)
			return readable(_G.debugstack, lv, 20, 10), raw and ok and lo ~= "" and lo or nil
		end
	end
	return readable(_G.debugstack, 2, 30, 10), nil
end

-- The client version, build and locale, as text (nil when the client does not say).
local function client()
	local function text(v)
		if (type(v) == "string" or type(v) == "number") and not ns.IsSecret(v) then return clean(tostring(v), 40) end
	end
	local ok, version, build = pcall(_G.GetBuildInfo)
	local okL, loc = pcall(_G.GetLocale)
	return ok and text(version) or nil, ok and text(build) or nil, okL and text(loc) or nil
end

local noName = {}       -- entries recorded before our name was known; named at login
local resampled = {}    -- key -> times a repeat replaced its sample this session
local owed = false      -- an error is waiting for the player's one chat line
local chatReady = false -- login is done: a line printed now is seen

local function notify()
	if owed and chatReady and not noticed then
		noticed = true
		ns.Print(L.ERR_NOTICE_OWN)
	end
end

-- Stores this occurrence's stack, locals and context as the entry's sample.
local function keep(e, stack, lo)
	e.st, e.lo = stack and E.CutLines(stack, MAX_STACK) or "", lo
	e.who = ns.me and ns.me.key or nil
	if not e.who then noName[#noName + 1] = e end
	e.cv, e.cb, e.cl = client()
end

local function capture(msg, placedOnly)
	if type(msg) ~= "string" or ns.IsSecret(msg) then return end
	local file, line, text = E.Parse(msg)
	if not file then
		-- another addon's place: not ours. A guard's error without a place is a client API
		-- refusing (the guard itself is the first frame of ours on the stack): not ours either.
		if placedOnly or msg:find("^[^%s%[%]]-%.lua:%d+:") then return end
		file, line, text = E.Parse(msg, readable(_G.debugstack, 2, 30, 10))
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
		-- a repeat replaces a sample that lacks the variable the message names (a few times a session)
		if not hasNamed(e.lo, text) and (resampled[k] or 0) < 3 then
			resampled[k] = (resampled[k] or 0) + 1
			local stack, lo = sample(file, line, text)
			if lo and hasNamed(lo, text) then keep(e, stack, lo) end
		end
	else
		e = { k = k, v = ns.VERSION, f = file, l = line, m = text, n = 1, at = at, first = at }
		keep(e, sample(file, line, text))
		table.insert(list, 1, e)
		while #list > E.MAX_OWN do table.remove(list) end
	end
	ns.Count("ownError")
	owed = true
	notify()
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
		if validOwn(e) and #list < E.MAX_OWN then
			-- an optional field of another type (an older or damaged save) goes, never the entry
			for f, t in pairs(OPTIONAL) do if e[f] ~= nil and type(e[f]) ~= t then e[f] = nil end end
			list[#list + 1] = e
		end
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

-- Login: an error from before it gets its one chat line now, and its character's name.
ns.On("HMD_LOGIN", function()
	chatReady = true
	for _, e in ipairs(noName) do if not e.who and ns.me then e.who = ns.me.key end end
	noName = {}
	notify()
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
		if validOwn(e) then rows[#rows + 1] = { own = true, entry = e, who = e.who, v = e.v, f = e.f, l = e.l, m = e.m, n = e.n, at = e.at } end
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

local function when(t)
	if type(t) ~= "number" then return "?" end
	return date and date("%Y-%m-%d %H:%M", t) or tostring(t)
end

-- The full text of an own error, to copy and paste where the guild talks: the addon version and
-- the client build first, then where, the message, the stack and the locals.
function E.CopyText(e)
	-- the client of the stored sample, not the one reading it now; "?" for an entry from before 0.5.1
	local out = {
		L.ERR_COPY_HEAD:format(e.v),
		L.ERR_COPY_CLIENT:format(e.cv or "?", e.cb or "?", e.cl or "?"),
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
