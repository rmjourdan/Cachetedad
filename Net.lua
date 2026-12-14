-- Net: GUILD addon-message transport. A queue of logical messages (already split into parts),
-- a token bucket, and a gate that holds everything in combat, encounters and restricted states.
local _, ns = ...
local Net = {}
ns.Net = Net

-- ponytail: fixed conservative rate (burst 4, then 1 part/s); raise after measuring with /kht diag.
local BURST, RATE, TICK, PAUSE, MAX_TRIES = 4, 1.0, 0.25, 3, 5

local queue = {}          -- { key, parts, i, tries, onSent }
local tokens, lastRefill, pausedUntil = BURST, 0, 0
local ticker
local heldReason

local function now() return (GetTime and GetTime()) or 0 end

local function raw(v)
	if ns.IsSecret(v) then return "secret" end
	if type(v) == "table" then return "table" end
	return tostring(v)
end

-- One condition: holds only on a real, non-secret true (0, tables and secrets never hold).
local function check(report, name, fn, ...)
	if type(fn) ~= "function" then
		if report then report[#report + 1] = name .. "=n/a" end
		return false
	end
	local v = ns.Call(fn, ...)
	if report then report[#report + 1] = name .. "=" .. raw(v) end
	return not ns.IsSecret(v) and v == true
end

local RESTRICTIONS = { "Encounter", "ChallengeMode", "PvPMatch", "Chat" }

-- Why we may not send right now, or nil. With a report table, every condition is evaluated and
-- its raw value appended. AreOutgoingAddonChatMessagesRestricted is informational only: on
-- Forever it reads true while sends go through, so gating on it held the queue forever.
function Net.Gate(report)
	local ci, ra = C_ChatInfo, C_RestrictedActions
	if not (ci and ci.SendAddonMessage) then return "noapi" end
	local reason
	local function hold(name, fn, ...)
		if (report or not reason) and check(report, name, fn, ...) then reason = reason or name end
	end
	hold("combat", _G.InCombatLockdown)
	hold("encounter", _G.IsEncounterInProgress)
	hold("lockdown", ci.InChatMessagingLockdown)
	local types = Enum and Enum.AddOnRestrictionType
	if types and ra and ra.IsAddOnRestrictionActive then
		for _, n in ipairs(RESTRICTIONS) do
			if types[n] ~= nil then hold("restriction." .. n, ra.IsAddOnRestrictionActive, types[n]) end
		end
	end
	local inGuild = (report or not reason) and check(report, "guild", _G.IsInGuild)
	if not reason and not inGuild then reason = "noguild" end
	if not reason and ns.guildUnverified then reason = "unverified" end   -- which guild is not known
	if report then check(report, "info.outgoingRestricted", ci.AreOutgoingAddonChatMessagesRestricted) end
	return reason
end

-- Maps SendAddonMessage's result to sent / wait / refused. Older clients return a boolean.
local function classify(res)
	local R = Enum and Enum.SendAddonMessageResult
	if res == nil or res == true or res == 0 or (R and res == R.Success) then return "sent" end
	if res == false then return "wait" end
	if R and (res == R.AddonMessageThrottle or res == R.ChannelThrottle
		or res == R.AddOnMessageLockdown or res == R.AddonMessageLockdown) then return "wait" end
	return "refused"
end

local function stop()
	if ticker then ticker:Cancel(); ticker = nil end
end

function Net.Pump()
	if not queue[1] then stop(); return end
	local gate = Net.Gate()
	if gate then
		if heldReason ~= gate then ns.Count("held." .. gate); heldReason = gate end
		return
	end
	heldReason = nil
	local t = now()
	if t < pausedUntil then return end
	tokens = math.min(BURST, tokens + (t - lastRefill) / RATE)
	lastRefill = t
	while tokens >= 1 and queue[1] do
		local m = queue[1]
		local ok, res = pcall(C_ChatInfo.SendAddonMessage, ns.PREFIX, m.parts[m.i], "GUILD")
		ns.diag.lastResult = tostring(res)
		local c = ok and classify(res) or "refused"
		if c == "sent" then
			tokens = tokens - 1
			ns.Count("sentParts")
			m.i = m.i + 1
			if m.i > #m.parts then
				table.remove(queue, 1)
				ns.Count("sentMsgs")
				if m.onSent then m.onSent() end
			end
		elseif c == "wait" then
			ns.Count("throttled")
			tokens, pausedUntil = 0, t + PAUSE
			m.tries = m.tries + 1
			if m.tries > MAX_TRIES then table.remove(queue, 1); ns.Count("dropped") end
			break
		else
			ns.Count("rejected")
			ns.Count("sendRejected." .. tostring(ok and res or "error"))
			table.remove(queue, 1)
		end
	end
	if not queue[1] then stop() end
end

local function start()
	if not ticker then ticker = C_Timer.NewTicker(TICK, Net.Pump) end
end

-- Queues a logical message. A queued message with the same key that has not started sending is
-- replaced, so data that changes often goes out once. onSent (optional) runs when its last part
-- has left; never for a message that is dropped.
function Net.Send(key, parts, onSent)
	if type(parts) ~= "table" or #parts == 0 then return end
	local entry = { key = key, parts = parts, i = 1, tries = 0, onSent = onSent }
	if key then
		for idx = 1, #queue do
			local q = queue[idx]
			if q.key == key and q.i == 1 then
				queue[idx] = entry
				ns.Count("replaced")
				return
			end
		end
	end
	queue[#queue + 1] = entry
	start()
end

function Net.QueueLength() return #queue end

-- True when a message with this key is queued and has not started sending.
function Net.IsQueued(key)
	for idx = 1, #queue do
		if queue[idx].key == key then return true end
	end
	return false
end

-- Drops the queued messages with this key that have not started sending; with started, a message
-- half sent too (peers expire its parts).
function Net.Drop(key, started)
	for idx = #queue, 1, -1 do
		if queue[idx].key == key and (started or queue[idx].i == 1) then table.remove(queue, idx) end
	end
end

function Net.Status()
	return ("queue=%d tokens=%.1f gate=%s"):format(#queue, tokens, tostring(Net.Gate() or "open"))
end

-- Raw values behind the gate, then the traffic counters, for /kht diag.
function Net.GateReport()
	local report = {}
	local reason = Net.Gate(report)
	local d, rej = ns.diag, 0
	for k, v in pairs(d) do
		if k:sub(1, 9) == "rejected." and type(v) == "number" then rej = rej + v end
	end
	return ("gate=%s  %s"):format(tostring(reason or "open"), table.concat(report, " ")),
		("sent parts=%d msgs=%d  recv parts=%d msgs=%d  rejected send=%d recv=%d  throttled=%d"):format(
			d.sentParts or 0, d.sentMsgs or 0, d.recvParts or 0, d.recvMsgs or 0,
			d.rejected or 0, rej, d.throttled or 0)
end

-- Everything queued was meant for the guild we were in: a guild change drops it, also a message
-- half sent (peers expire its parts).
ns.On("HMD_GUILD", function()
	if queue[1] then ns.Count("droppedGuild", #queue) end
	queue = {}
	stop()
end)

-- Resume as soon as a holding state ends (the ticker also retries on its own).
for _, ev in ipairs({ "PLAYER_REGEN_ENABLED", "ENCOUNTER_END", "PLAYER_ENTERING_WORLD", "ADDON_RESTRICTION_STATE_CHANGED" }) do
	ns.On(ev, function() if queue[1] then start(); Net.Pump() end end)
end

-- Receive: drop secrets, other prefixes and channels, and our own echo; hand parts to Sync.
ns.On("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
	if ns.IsSecret(prefix) or ns.IsSecret(text) or ns.IsSecret(channel) or ns.IsSecret(sender) then
		ns.Count("rejected.secret")
		return
	end
	if prefix ~= ns.PREFIX then return end
	if channel ~= "GUILD" then ns.Count("rejected.channel"); return end
	local key = ns.NameKey(sender)
	if not key then ns.Count("rejected.sender"); return end
	if ns.me and key == ns.me.key then ns.Count("echo"); return end
	ns.Count("recvParts")
	ns.Fire("HMD_PART", key, sender, text)
end)

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
	ns.Call(C_ChatInfo.RegisterAddonMessagePrefix, ns.PREFIX)
end
