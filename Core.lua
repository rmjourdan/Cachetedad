-- Core: namespace, safe API calls, secret guards, identity, events, SavedVariables, slash command.
local ADDON, ns = ...
local L = ns.L

ns.PREFIX = "Cachetedad"   -- our own addon-message prefix (<= 16 chars)
ns.PROTO = 1               -- wire protocol; bump on incompatible payload changes
ns.VERSION = "?"           -- read from the .toc "## Version" line below (the only source)

ns.diag = {}
function ns.Count(name, n) ns.diag[name] = (ns.diag[name] or 0) + (n or 1) end

-- An error value as text for /kht diag: never raises (a secret cannot be converted).
function ns.ErrText(err)
	if ns.IsSecret(err) then return "<secret>" end
	local ok, text = pcall(tostring, err)
	if ok and type(text) == "string" then return text end
	return "<" .. type(err) .. ">"   -- an object whose __tostring raises
end

-- Runs fn like pcall. xpcall's handler runs where the error happened, before the stack unwinds,
-- so Errors.lua can keep the stack of an error from our own files (it ignores everyone else's).
-- The client's xpcall passes extra arguments; stock Lua 5.1's does not, hence the fallback.
local function onError(err)
	local E = ns.Errors
	if E then E.Capture(err, true) end
	return err
end
local XARGS = select(2, xpcall(function(v) return v end, onError, true)) == true
ns.XARGS = XARGS   -- shown by /kht diag
-- ponytail: without xpcall arguments the closure is the caller, so a client API refusing inside
-- ns.Call would carry Core.lua's place and be listed; every WoW client so far passes them.
function ns.Protect(fn, ...)
	if XARGS then return xpcall(fn, onError, ...) end
	local n, args = select("#", ...), { ... }
	return xpcall(function() return fn(unpack(args, 1, n)) end, onError)
end

-- Calls an API that may be missing or may error on Forever; nil instead of an error. An API
-- refusing its arguments is expected and stays out of the error list; an error raised in one of
-- our own files is listed (Errors.lua decides by the place the message names).
local function passOk(ok, ...)
	if ok then return ... end
	ns.Count("apiError")
	ns.lastApiError = ns.ErrText((...))
	return nil
end
function ns.Call(fn, ...)
	if type(fn) ~= "function" then return nil end
	return passOk(ns.Protect(fn, ...))
end

-- Secret values (Forever / Midnight API) cannot be compared, concatenated or used as keys.
local issecret = _G.issecretvalue
function ns.IsSecret(v)
	if type(issecret) ~= "function" then return false end
	local ok, res = pcall(issecret, v)
	return ok and res == true
end
function ns.Clean(v)
	if ns.IsSecret(v) then return nil end
	return v
end

-- v when it is a usable number (not NaN, not infinite, within the range a double counts exactly),
-- else nil. Peer data and saved data go through it before they are compared, sorted or used as keys.
local BOUND = 2 ^ 53
function ns.Finite(v)
	if type(v) == "number" and v == v and v > -BOUND and v < BOUND then return v end
	return nil
end

do
	local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
	local v = ns.Call(get, ADDON, "Version")
	if type(v) == "string" and v ~= "" then ns.VERSION = v end
end

function ns.Print(msg)
	local chat = _G.DEFAULT_CHAT_FRAME
	if chat then chat:AddMessage("|cff66bbffCachetedad|r: " .. tostring(msg)) end
end

---------------------------------------------------------------------------
-- Identity. Forever names have a first name and a surname ("Thrall Doomhammer"); chat and the
-- roster may give "Thrall-Doomhammer" or "Thrall Doomhammer-Realm". One normalizer for all of them.
-- Returns key (lowercase, used everywhere as the id), display ("Thrall Doomhammer").
---------------------------------------------------------------------------
function ns.NameKey(raw)
	if type(raw) ~= "string" or ns.IsSecret(raw) then return nil end
	local s = (raw:gsub("^%s+", ""):gsub("%s+$", ""))
	if s == "" then return nil end
	if s:find(" ", 1, true) then
		s = (s:gsub("%-[^%s]*$", ""))   -- "First Surname-Realm" -> "First Surname"
	else
		s = (s:gsub("%-", " "))           -- "First-Surname" -> "First Surname"
	end
	return s:lower(), s
end

-- Text folded for comparing what is typed with what is shown: lowercase, the accented capitals
-- of Latin-1 too (UTF-8 C3 80-9E but the multiplication sign), which the client's string.lower
-- leaves alone. Only for comparing: saved keys are never rewritten with it.
-- ponytail: Latin-1 letters only (every Spanish and English one); other scripts compare as typed.
function ns.Fold(s)
	return (s:lower():gsub("\195([\128-\150\152-\158])", function(c) return "\195" .. string.char(c:byte() + 32) end))
end

-- "Thrall Doomhammer" -> "Thrall", "Doomhammer"
function ns.SplitName(display)
	if type(display) ~= "string" then return "?", "" end
	local first, rest = display:match("^(%S+)%s+(.+)$")
	return first or display, rest or ""
end

---------------------------------------------------------------------------
-- Events: one frame; internal messages use the same bus with an "HMD_" prefix.
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
ns.eventFrame = frame
local handlers = {}

function ns.On(event, fn)
	local list = handlers[event]
	if not list then
		list = {}
		handlers[event] = list
		if event:sub(1, 4) ~= "HMD_" then pcall(frame.RegisterEvent, frame, event) end
	end
	list[#list + 1] = fn
end

function ns.Fire(event, ...)
	local list = handlers[event]
	if not list then return end
	for i = 1, #list do
		local ok, err = ns.Protect(list[i], ...)
		if not ok then
			ns.Count("luaError")
			ns.lastError = ns.ErrText(err)
			-- the client shows it as before; ns.handing tells our own link in the handler chain
			-- that this one is already recorded
			local eh = _G.geterrorhandler and _G.geterrorhandler()
			if eh then
				ns.handing = true
				pcall(eh, err)
				ns.handing = nil
			end
		end
	end
end

frame:SetScript("OnEvent", function(_, event, ...) ns.Fire(event, ...) end)

function ns.After(sec, fn)
	C_Timer.After(sec, function()
		local ok, err = ns.Protect(fn)
		if not ok then ns.Count("luaError"); ns.lastError = ns.ErrText(err) end
	end)
end

-- Runs fn once, sec seconds after the first call; later calls in the window are merged.
local debouncing = {}
function ns.Debounce(key, sec, fn)
	if debouncing[key] then return end
	debouncing[key] = true
	ns.After(sec, function()
		debouncing[key] = nil
		fn()
	end)
end

-- Debounced work that never runs in combat: if combat is on when it is due, it waits for
-- PLAYER_REGEN_ENABLED.
local afterCombat = {}
function ns.Idle(key, sec, fn)
	ns.Debounce(key, sec, function()
		if ns.Call(_G.InCombatLockdown) then afterCombat[key] = fn else fn() end
	end)
end
ns.On("PLAYER_REGEN_ENABLED", function()
	for key, fn in pairs(afterCombat) do
		afterCombat[key] = nil
		ns.Idle(key, 1, fn)
	end
end)

function ns.Now()
	return ns.Call(_G.GetServerTime) or (time and time()) or 0
end

---------------------------------------------------------------------------
-- SavedVariables (account-wide). Everything synced lives under guilds[guildKey].
---------------------------------------------------------------------------
-- t[k] as a table: a missing value, or one of another type (an older or damaged save), becomes an
-- empty table; everything valid next to it is kept.
function ns.TableIn(t, k)
	if type(t[k]) ~= "table" then t[k] = {} end
	return t[k]
end
local tableIn = ns.TableIn

function ns.InitDB()
	local db = _G.CachetedadDB
	if type(db) ~= "table" then db = {}; _G.CachetedadDB = db end
	db.schema = db.schema or 1
	tableIn(db, "guilds")
	tableIn(db, "chars")      -- this account's characters: key -> { g = guildKey, n = display }
	tableIn(db, "main")       -- guildKey -> main character key of this account
	tableIn(db, "settings")
	-- per-character stores made when first used: one of another type is dropped
	for _, k in ipairs({ "scans", "epics", "missing", "blocked" }) do
		if db[k] ~= nil and type(db[k]) ~= "table" then db[k] = nil end
	end
	ns.db = db
	return db
end

function ns.GuildDB(gk)
	gk = gk or ns.guildKey
	if not (gk and ns.db) then return nil end
	local g = tableIn(ns.db.guilds, gk)
	local recs = tableIn(g, "recs")
	tableIn(recs, "p")   -- profile
	tableIn(recs, "i")   -- inventory: bags, bank, worn
	tableIn(recs, "r")   -- recipes
	tableIn(g, "vers")   -- key -> { v = version, at = time }
	tableIn(g, "sigs")   -- own content signatures: coll .. key -> sig
	return g
end

-- The guild the client names this moment: its key and name; nil outside a guild; false in a guild
-- whose name cannot be read.
function ns.ReadGuildKey()
	if not ns.Call(_G.IsInGuild) then return nil end
	local name = ns.Clean(ns.Call(_G.GetGuildInfo, "player"))
	if not (type(name) == "string" and name ~= "") then return false end
	local realm = ns.Clean(ns.Call(_G.GetNormalizedRealmName)) or ""
	return name:lower() .. "@" .. tostring(realm):lower(), name
end

-- Reads the guild name; fires HMD_GUILD(guildKey, previousKey) when it becomes known or changes.
-- A change from one guild (leaving, or a new one without a reload) ends readiness: the listeners
-- drop what was held for the old guild (send queue, relays, partial messages, the live index) and
-- the next roster that names us starts a new ready cycle. The old guild's saved data stays.
-- In a guild whose name cannot be read this moment the key held is kept for display only:
-- ns.guildUnverified holds sends, drops what arrives and publishes nothing until a read settles
-- it (retried every few seconds). ns.guildKnown: a read has settled the guild state once (a
-- name, or no guild); HMD_GUILD_KNOWN follows every such read.
function ns.RefreshGuild()
	local gk, name = ns.ReadGuildKey()
	if gk == false then
		if not ns.guildUnverified then
			ns.guildUnverified = true
			ns.Count("guildUnverified")
			ns.Call(C_GuildInfo and C_GuildInfo.GuildRoster)
			local function retry()
				if not ns.guildUnverified then return end
				ns.RefreshGuild(); ns.TryReady()
				ns.After(5, retry)
			end
			ns.After(5, retry)
		end
		return ns.guildKey
	end
	ns.guildUnverified = nil
	if gk ~= ns.guildKey then
		local was = ns.guildKey
		ns.guildKey, ns.guildName = gk, gk and name or nil
		if was then ns.ready = false end
		ns.Fire("HMD_GUILD", gk, was)
	end
	ns.guildKnown = true
	ns.Fire("HMD_GUILD_KNOWN", gk)
	return gk
end

-- Own character, from GetUnitName then UnitName, each normalized first (an empty answer is no
-- answer). The fullest name this login gave is kept: a later answer that is only its first name,
-- or none, never replaces it, since the key decides whose records we publish.
function ns.InitMe()
	local key, display = ns.NameKey((ns.Call(_G.GetUnitName, "player", true)))
	local k2, d2 = ns.NameKey((ns.Call(_G.UnitName, "player")))
	if k2 and (not key or k2:sub(1, #key + 1) == key .. " ") then key, display = k2, d2 end
	if not key then return end
	local have = ns.me and ns.me.key
	if have and have:sub(1, #key + 1) == key .. " " then return end
	local _, classFile = ns.Call(_G.UnitClass, "player")
	ns.me = { key = key, display = display, class = classFile }
end

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
ns.commands = {}

function ns.Slash(msg)
	msg = type(msg) == "string" and msg or ""
	local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
	cmd = (cmd or ""):lower()
	local fn = ns.commands[cmd]
	if fn then fn(rest or "") else ns.Print(L.HELP) end
end

-- Never assign SlashCmdList itself (not even to its own value): an insecure write taints that
-- Blizzard global, and every secure macro that runs a slash command (/target, /tm) is then
-- blocked and blamed on us. Only our own key inside it.
_G.SLASH_CACHETEDAD1 = "/kht"
SlashCmdList.CACHETEDAD = function(msg) ns.Slash(msg) end

ns.commands.help = function() ns.Print(L.HELP) end
ns.commands.ayuda = ns.commands.help

-- /kht diag: counters of sent / received / rejected and the current state.
ns.commands.diag = function()
	ns.Print(L.DIAG_TITLE .. " " .. ns.VERSION)
	local keys = {}
	for k in pairs(ns.diag) do keys[#keys + 1] = k end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. tostring(ns.diag[k]) end
	ns.Print(#parts > 0 and table.concat(parts, "  ") or "-")
	if ns.Net then
		ns.Print(ns.Net.Status())
		local gate, traffic = ns.Net.GateReport()
		ns.Print(gate)
		ns.Print(traffic)
	end
	if ns.Sync then ns.Print(ns.Sync.Status()) end
	if ns.Errors then ns.Print(ns.Errors.Status()) end
	local upd = _G.UpdateAddOnMemoryUsage
	local mem = _G.GetAddOnMemoryUsage or (C_AddOns and C_AddOns.GetAddOnMemoryUsage)
	if upd and mem then
		ns.Call(upd)
		local kb = ns.Call(mem, ADDON)
		if type(kb) == "number" then ns.Print(("memory=%.0f KB"):format(kb)) end
	end
	if ns.Collect then ns.Print(ns.Collect.RecipeStatus()) end
	for _, b in ipairs(ns.db and ns.db.blocked or {}) do
		ns.Print(("%s %s (%s)%s"):format(b.event or "?", b.fn or "?", tostring(b.at or "?"), b.combat and " combat" or ""))
		if b.stack and b.stack ~= "" then ns.Print(b.stack) end
	end
	if ns.lastError then ns.Print("lastError=" .. ns.lastError) end
	if ns.lastApiError then ns.Print("lastApiError=" .. ns.lastApiError) end
	ns.Print("identity=" .. (ns.identityProof or "-"))
end

-- /kht probe: which Forever APIs exist (for the in-game test).
ns.commands.probe = function(rest)
	local sub = (rest or ""):lower()
	if (sub == "recetas" or sub == "recipes") and ns.Missing then ns.Missing.Probe(); return end
	local function has(path)
		local v = _G
		for part in path:gmatch("[^%.]+") do
			if type(v) ~= "table" then return false end
			v = v[part]
		end
		return v ~= nil
	end
	local list = {
		"C_EncodingUtil.SerializeCBOR", "C_EncodingUtil.CompressString", "C_EncodingUtil.EncodeBase64",
		"C_ChatInfo.SendAddonMessage", "Enum.SendAddonMessageResult", "C_ChatInfo.InChatMessagingLockdown",
		"C_ChatInfo.AreOutgoingAddonChatMessagesRestricted", "issecretvalue", "GetGuildRosterLastOnline",
		"GetProfessions", "GetProfessionInfo", "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeSchematic",
		"C_TradeSkillUI.GetBaseProfessionInfo", "GetNumTradeSkills", "GetNumCrafts", "C_Traits.GetConfigInfo",
		"C_ClassTalents.GetActiveConfigID", "GetTalentTabInfo", "GetAverageItemLevel", "C_Container.GetContainerItemInfo",
		"TooltipDataProcessor.AddTooltipPostCall", "MenuUtil.CreateContextMenu", "AddonCompartmentFrame",
		"FauxScrollFrame_Update", "PanelTemplates_SetNumTabs",
		-- 0.3.0 character page
		"GetInventoryItemLink", "C_Item.GetDetailedItemLevelInfo", "GetDetailedItemLevelInfo", "C_Item.GetItemInfo", "UnitRace",
		"C_CreatureInfo.GetRaceInfo", "GetHitModifier", "GetSpellHitModifier", "GetCritChance", "GetSpellCritChance",
		"GetRangedCritChance", "UnitAttackPower", "UnitRangedAttackPower", "GetSpellBonusDamage", "GetCombatRatingBonus",
		-- professions of members without the addon (slice 2): does the client offer any?
		"GetNumGuildTradeSkill", "GetGuildTradeSkillInfo", "QueryGuildMembersForRecipe", "GetGuildMemberRecipes",
		"C_GuildInfo.QueryGuildMembersForRecipe", "C_GuildInfo.GetGuildRosterInfo",
		-- 0.3.5 window art: the class icon's first tier and the atlas check behind its second
		"CLASS_ICON_TCOORDS", "C_Texture.GetAtlasInfo",
		-- 0.5.0 error list: the handler chain, the stack and locals, the build, the officer check
		"geterrorhandler", "seterrorhandler", "debugstack", "debuglocals", "GetBuildInfo", "C_GuildInfo.IsGuildOfficer",
	}
	local out = {}
	for _, p in ipairs(list) do out[#out + 1] = (has(p) and "|cff55dd55" or "|cffdd5555") .. p .. "|r" end
	ns.Print(L.PROBE_TITLE)
	ns.Print(table.concat(out, "  "))
	if ns.Widgets then
		ns.Print("atlas groupfinder-icon-class-warrior=" .. tostring(ns.Widgets.HasAtlas("groupfinder-icon-class-warrior")))
	end
	local enabled = ns.Call(C_TradeSkillUI and C_TradeSkillUI.IsGuildTradeSkillsEnabled)
	ns.Print("IsGuildTradeSkillsEnabled=" .. tostring(enabled))
	-- how many values the roster gives per member (11 known; more may carry professions)
	local n = select("#", ns.Call(_G.GetGuildRosterInfo, 1))
	ns.Print(("GetGuildRosterInfo returns=%d  GetNumGuildTradeSkill=%s"):format(n, tostring(ns.Call(_G.GetNumGuildTradeSkill))))
	local _, _, race = ns.Call(_G.UnitRace, "player")
	local hit, crit, sp = ns.Call(_G.GetHitModifier), ns.Call(_G.GetCritChance), ns.Call(_G.GetSpellBonusDamage, 6)
	ns.Print(("race=%s hit=%s crit=%s spell6=%s talents=%d gear=%d"):format(tostring(race), tostring(hit), tostring(crit), tostring(sp),
		ns.Collect and #ns.Collect.Talents() or -1, ns.Collect and #ns.Collect.Gear() / 5 or -1))
end

---------------------------------------------------------------------------
-- Boot
---------------------------------------------------------------------------
ns.On("ADDON_LOADED", function(name)
	if name ~= ADDON then return end
	ns.InitDB()
	ns.Fire("HMD_DB")
end)

ns.On("PLAYER_LOGIN", function()
	ns.InitMe()
	ns.RefreshGuild()
	if ns.Call(_G.IsInGuild) then
		ns.Call(C_GuildInfo and C_GuildInfo.GuildRoster)
	end
	ns.Fire("HMD_LOGIN")
end)

-- True when one of the values is the text guid.
local function carries(guid, ...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if type(v) == "string" and not ns.IsSecret(v) and v == guid then return true end
	end
	return false
end

-- Sync starts only when the roster proves which member we are. First proof: exactly one roster row
-- carries our own GUID (in any of its values; on Forever 1.60.1 it is the 17th) and its name does
-- not contradict the name we have (it is that name, or that name with more parts). Two rows with
-- it, or a contradicting name, prove nothing. Without a readable GUID in the roster, a row must
-- carry exactly our name: a first name alone is never taken as proof, not even when one member
-- has it, since a roster read in parts may list only some of them. We wait for a fuller name or
-- roster meanwhile (/kht diag counts meUnresolved and names the proof: identity=guid or name).
local function resolveMe()
	local n = ns.Call(_G.GetNumGuildMembers) or 0
	local guid = ns.Call(_G.UnitGUID, "player")
	if type(guid) == "string" and not ns.IsSecret(guid) and guid ~= "" then
		local key, display, rows = nil, nil, 0
		for i = 1, n do
			if carries(guid, ns.Call(_G.GetGuildRosterInfo, i)) then
				rows = rows + 1
				key, display = ns.NameKey((ns.Call(_G.GetGuildRosterInfo, i)))
			end
		end
		local have = ns.me.key
		if rows == 1 and key and (key == have or key:sub(1, #have + 1) == have .. " ") then
			ns.me.key, ns.me.display, ns.identityProof = key, display or ns.me.display, "guid"
			return true
		end
		if rows > 0 then ns.Count("meUnresolved"); return false end
	end
	for i = 1, n do
		if ns.NameKey((ns.Call(_G.GetGuildRosterInfo, i))) == ns.me.key then ns.identityProof = "name"; return true end
	end
	ns.Count("meUnresolved")
	return false
end

-- The client blamed us for a protected call: keep the function name and where we were, so the
-- next /kht diag names it (the last 5, in CachetedadDB.blocked).
local function onBlocked(event, addon, fn)
	if addon ~= ADDON or not ns.db then return end
	ns.Count("blocked")
	local stack = _G.debugstack and ns.Call(_G.debugstack, 3, 8, 0) or ""
	local list = ns.db.blocked or {}
	ns.db.blocked = list
	table.insert(list, 1, { event = event, fn = tostring(fn), at = date and date("%Y-%m-%d %H:%M:%S") or ns.Now(),
		combat = ns.Call(_G.InCombatLockdown) and true or nil, stack = type(stack) == "string" and stack:sub(1, 600) or "" })
	while #list > 5 do table.remove(list) end
end
ns.On("ADDON_ACTION_BLOCKED", function(...) onBlocked("ADDON_ACTION_BLOCKED", ...) end)
ns.On("ADDON_ACTION_FORBIDDEN", function(...) onBlocked("ADDON_ACTION_FORBIDDEN", ...) end)

-- Ready once the guild, our name and our roster row are known. Checked again whenever one of them
-- may have come back (a roster, the world, the guild, the guild-name retry); asks for a roster
-- when none is loaded yet.
function ns.TryReady()
	if ns.ready then return end
	ns.InitMe()
	if not (ns.guildKey and ns.me and ns.db) or ns.guildUnverified then return end
	if (ns.Call(_G.GetNumGuildMembers) or 0) == 0 then ns.Call(C_GuildInfo and C_GuildInfo.GuildRoster); return end
	if not resolveMe() then return end
	local c = tableIn(ns.db.chars, ns.me.key)   -- keep per-character settings (browse state)
	c.g, c.n, c.c = ns.guildKey, ns.me.display, ns.me.class
	ns.ready = true
	ns.Fire("HMD_READY")
end
for _, ev in ipairs({ "PLAYER_GUILD_UPDATE", "GUILD_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD" }) do
	ns.On(ev, function() ns.RefreshGuild(); ns.TryReady() end)
end

-- Addon compartment (toc AddonCompartmentFunc) and anything else that toggles the window.
function _G.Cachetedad_Toggle()
	if ns.UI then ns.UI.Toggle() end
end
