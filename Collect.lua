-- Collect: our own character's data, read from the client and published through Sync when it
-- changes. Every scan is debounced and waits out combat (ns.Idle).
local _, ns = ...
local Collect = {}
ns.Collect = Collect

---------------------------------------------------------------------------
-- Profile: class, level, spec, average item level, professions with skill, main
---------------------------------------------------------------------------

-- Forever talents are C_Traits trees with one display group per talent tree: the spec is the
-- group with the most points. Older clients: the talent tab with the most points.
function Collect.Spec()
	local T = C_Traits
	local cfg = ns.Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
	if not cfg and C_SpecializationInfo then
		local active = ns.Call(C_SpecializationInfo.GetActiveSpecGroup) or 1
		cfg = ns.Call(C_SpecializationInfo.GetCombatConfigIDForSpecGroup, active)
	end
	if T and cfg then
		local info = ns.Call(T.GetConfigInfo, cfg)
		local tree = type(info) == "table" and type(info.treeIDs) == "table" and info.treeIDs[1]
		local groups = tree and ns.Call(T.GetGroupDisplayInfoByTreeID, tree)
		if type(groups) == "table" and #groups > 0 then
			local ids, names = {}, {}
			for i, gr in ipairs(groups) do ids[i] = gr.groupID; names[gr.groupID] = gr.displayName end
			local cur = ns.Call(T.GetGroupCurrencyInfo, cfg, ids)
			local best, most, tie = nil, 0, false
			for _, c in ipairs(type(cur) == "table" and cur or {}) do
				local first = type(c.currencyInfos) == "table" and c.currencyInfos[1]
				local spent = first and ns.Clean(first.spent)
				if type(spent) == "number" then
					if spent > most then best, most, tie = names[c.traitNodeGroupID], spent, false
					elseif spent == most and spent > 0 then tie = true end
				end
			end
			if best and not tie then return best end
		end
	end
	local best, most = nil, 0
	for i = 1, ns.Call(_G.GetNumTalentTabs) or 0 do
		local a, b, c, _, e = ns.Call(_G.GetTalentTabInfo, i)
		local name, spent = a, c                     -- name, icon, spent
		if type(a) == "number" then name, spent = b, e end   -- id, name, description, icon, spent
		if type(spent) == "number" and spent > most then best, most = name, spent end
	end
	return best
end

function Collect.ItemLevel()
	local avg, equipped = ns.Call(_G.GetAverageItemLevel)
	local v = ns.Clean(equipped) or ns.Clean(avg)
	if type(v) == "number" and v > 0 then return math.floor(v * 10 + 0.5) / 10 end
	-- Fallback: mean item level of what is worn (shirt and tabard excluded).
	local sum, n = 0, 0
	for slot = 1, 18 do
		if slot ~= 4 then
			local link = ns.Call(_G.GetInventoryItemLink, "player", slot)
			local lvl = link and ns.Call(C_Item and C_Item.GetDetailedItemLevelInfo or _G.GetDetailedItemLevelInfo, link)
			if type(lvl) == "number" then sum, n = sum + lvl, n + 1 end
		end
	end
	if n == 0 then return nil end
	return math.floor(sum / n * 10 + 0.5) / 10
end

-- { { n = name, ic = icon, r = rank, m = max, s = 1 for secondary }, ... }
function Collect.Professions()
	local out = {}
	local list = { ns.Call(_G.GetProfessions) }
	for slot = 1, 6 do
		local index = list[slot]
		if index then
			local name, icon, rank, maxRank = ns.Call(_G.GetProfessionInfo, index)
			name, rank = ns.Clean(name), ns.Clean(rank)
			if type(name) == "string" and type(rank) == "number" then
				out[#out + 1] = { n = name, ic = ns.Clean(icon), r = rank, m = ns.Clean(maxRank), s = slot > 2 and 1 or nil }
			end
		end
	end
	return out
end

function Collect.Profile()
	local me = ns.me
	local main = ns.db and ns.db.main[ns.guildKey]
	return {
		n = me.display,
		c = me.class,
		l = ns.Clean(ns.Call(_G.UnitLevel, "player")),
		s = Collect.Spec(),
		il = Collect.ItemLevel(),
		pf = Collect.Professions(),
		mn = (main and main ~= me.key) and main or nil,
	}
end

function Collect.PublishProfile()
	if ns.ready then ns.Sync.Publish("p", Collect.Profile()) end
end

local function profileSoon() ns.Idle("profile", 5, Collect.PublishProfile) end
ns.On("HMD_READY", function() ns.Idle("profile", 3, Collect.PublishProfile) end)
for _, ev in ipairs({ "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED", "PLAYER_EQUIPMENT_CHANGED",
	"TRAIT_CONFIG_UPDATED", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE" }) do
	ns.On(ev, function() if ns.ready then profileSoon() end end)
end

-- /kht main [name]: the main of this account in this guild; the others show as its alts.
ns.commands.main = function(rest)
	local L = ns.L
	if not (ns.ready and ns.db) then return end
	local key = ns.me.key
	if rest ~= "" then
		key = nil
		local want = rest:lower()
		for k, c in pairs(ns.db.chars) do
			if c.g == ns.guildKey and (k == want or k:sub(1, #want + 1) == want .. " ") then key = k end
		end
		if not key then ns.Print(L.MAIN_UNKNOWN); return end
	end
	ns.db.main[ns.guildKey] = key
	ns.Print(L.MAIN_SET:format(ns.db.chars[key] and ns.db.chars[key].n or key))
	Collect.PublishProfile()
end
