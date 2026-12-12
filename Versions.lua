-- Versions: every hello carries the sender's addon version; a newer one (or a newer wire
-- protocol) is reported once per session. /kht versiones lists who runs what.
local _, ns = ...
local L = ns.L
local Versions = {}
ns.Versions = Versions

-- "1.10.0" > "1.9.2"; missing parts count as 0; non-numeric versions never win.
function Versions.Newer(a, b)
	if type(a) ~= "string" or type(b) ~= "string" then return false end
	local pa, pb = {}, {}
	for n in a:gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
	for n in b:gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
	if #pa == 0 then return false end
	for i = 1, math.max(#pa, #pb) do
		local x, y = pa[i] or 0, pb[i] or 0
		if x ~= y then return x > y end
	end
	return false
end

local warned, warnedProto = false, false

ns.On("HMD_HELLO", function(sender, msg)
	local g = ns.GuildDB()
	if not (g and type(msg.v) == "string") then return end
	g.vers[sender] = { v = msg.v:sub(1, 20), at = ns.Now() }
	if not warned and Versions.Newer(msg.v, ns.VERSION) then
		warned = true
		ns.Print(L.NEWER_VERSION:format(msg.v:sub(1, 20), ns.UI.NameOf(sender), ns.VERSION))
		if ns.DOWNLOAD_URL ~= "" then ns.Print(L.DOWNLOAD_LINE:format(ns.DOWNLOAD_URL)) end
	end
end)

ns.On("HMD_NEWER_PROTO", function()
	if warnedProto then return end
	warnedProto = true
	ns.Print(L.NEWER_PROTO)
end)

ns.On("HMD_READY", function()
	local g = ns.GuildDB()
	if g then g.vers[ns.me.key] = { v = ns.VERSION, at = ns.Now() } end
end)

ns.commands.versiones = function()
	local g = ns.GuildDB()
	local list = {}
	for key, e in pairs(g and g.vers or {}) do list[#list + 1] = { key = key, v = e.v, at = e.at } end
	if #list == 0 then ns.Print(L.VERSIONS_NONE); return end
	table.sort(list, function(a, b) return a.key < b.key end)
	local now = ns.Now()
	local parts = {}
	for _, e in ipairs(list) do
		local mark = Versions.Newer(e.v, ns.VERSION) and "|cffff8040" or ""
		parts[#parts + 1] = ("%s %s%s|r (%s)"):format(ns.UI.NameOf(e.key), mark, e.v, ns.UI.Ago(now - (e.at or now)))
	end
	ns.Print(L.VERSIONS_TITLE .. " " .. table.concat(parts, ", "))
end
ns.commands.versions = ns.commands.versiones
