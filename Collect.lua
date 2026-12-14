-- Collect: our own character's data, read from the client and published through Sync when it
-- changes. Every scan is debounced and waits out combat (ns.Idle).
local _, ns = ...
local Collect = {}
ns.Collect = Collect

---------------------------------------------------------------------------
-- Profile: class, level, spec, average item level, professions with skill, main
---------------------------------------------------------------------------

-- Talent trees in tree order, { { n = name, p = points }, ... }. Forever talents are C_Traits
-- trees with one display group per talent tree; older clients have talent tabs.
function Collect.Talents()
	local T, out = C_Traits, {}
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
			local ids = {}
			for i, gr in ipairs(groups) do ids[i] = gr.groupID end
			local spent = {}
			local cur = ns.Call(T.GetGroupCurrencyInfo, cfg, ids)
			for _, c in ipairs(type(cur) == "table" and cur or {}) do
				local first = type(c.currencyInfos) == "table" and c.currencyInfos[1]
				local v = first and ns.Clean(first.spent)
				if type(v) == "number" then spent[c.traitNodeGroupID] = v end
			end
			for _, gr in ipairs(groups) do
				local name = ns.Clean(gr.displayName)
				if type(name) == "string" and name ~= "" then out[#out + 1] = { n = name, p = spent[gr.groupID] or 0 } end
			end
			if #out > 0 then return out end
		end
	end
	for i = 1, ns.Call(_G.GetNumTalentTabs) or 0 do
		local a, b, c, _, e = ns.Call(_G.GetTalentTabInfo, i)
		local name, spent = a, c                     -- name, icon, spent
		if type(a) == "number" then name, spent = b, e end   -- id, name, description, icon, spent
		name, spent = ns.Clean(name), ns.Clean(spent)
		if type(name) == "string" and name ~= "" then out[#out + 1] = { n = name, p = type(spent) == "number" and spent or 0 } end
	end
	return out
end

-- The spec is the tree with the most points; none on a tie or with no points spent.
function Collect.Spec(trees)
	local best, most, tie = nil, 0, false
	for _, t in ipairs(trees or Collect.Talents()) do
		if t.p > most then best, most, tie = t.n, t.p, false
		elseif t.p == most and t.p > 0 then tie = true end
	end
	return not tie and best or nil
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

-- { { n = name, ic = icon, r = rank, m = max, s = 1 for secondary, id = skill line }, ... }
function Collect.Professions()
	local out = {}
	local list = { ns.Call(_G.GetProfessions) }
	for slot = 1, 6 do
		local index = list[slot]
		if index then
			local name, icon, rank, maxRank, _, _, line = ns.Call(_G.GetProfessionInfo, index)
			name, rank, line = ns.Clean(name), ns.Clean(rank), ns.Clean(line)
			if type(name) == "string" and type(rank) == "number" then
				-- id: the skill line, the same number in every client language (0.3.0)
				out[#out + 1] = { n = name, ic = ns.Clean(icon), r = rank, m = ns.Clean(maxRank), s = slot > 2 and 1 or nil,
					id = type(line) == "number" and line or nil }
			end
		end
	end
	return out
end

-- Worn gear from our own item links, flat: { slot, itemID, item level (0 = unknown), enchant id,
-- random suffix id, ... }, and whether some item level could not be read yet.
function Collect.Gear()
	local out, partial = {}, nil
	for slot = 1, 19 do
		local link = ns.Clean(ns.Call(_G.GetInventoryItemLink, "player", slot))
		local str = type(link) == "string" and (link:match("|Hitem:([^|]*)") or link:match("^item:([^|]*)"))
		if str then
			local f = {}
			for v in (str .. ":"):gmatch("([^:]*):") do f[#f + 1] = tonumber(v) or 0 end
			if (f[1] or 0) > 0 then
				local lvl = ns.Clean(ns.Call(C_Item and C_Item.GetDetailedItemLevelInfo or _G.GetDetailedItemLevelInfo, link))
				if type(lvl) ~= "number" then lvl, partial = 0, 1 end
				out[#out + 1] = slot; out[#out + 1] = f[1]; out[#out + 1] = math.floor(lvl + 0.5)
				out[#out + 1] = f[2] or 0; out[#out + 1] = f[7] or 0
			end
		end
	end
	return out, partial
end

local function num(v) v = ns.Clean(v); return type(v) == "number" and v or nil end
local function pct(v) v = num(v); return v and math.floor(v * 10 + 0.5) / 10 or nil end

-- The highest value of fn(school) over the magic schools (2..7).
local function bestSchool(fn)
	local most
	for school = 2, 7 do
		local v = num(ns.Call(fn, school))
		if v and (not most or v > most) then most = v end
	end
	return most
end

local function power(fn)
	local base, pos, neg = ns.Call(fn, "player")
	base = num(base)
	if not base then return nil end
	return math.floor(base + (num(pos) or 0) + (num(neg) or 0) + 0.5)
end

-- Hit, crit and attack / spell power as the character sheet reads them (buffs included); any the
-- client lacks stays nil. Read only on gear, talent and level changes, so a buff never bumps the rev.
function Collect.Stats()
	local sp = bestSchool(_G.GetSpellBonusDamage)
	return {
		h = pct(ns.Call(_G.GetHitModifier)), sh = pct(ns.Call(_G.GetSpellHitModifier)),
		c = pct(ns.Call(_G.GetCritChance)), sc = pct(bestSchool(_G.GetSpellCritChance)), rc = pct(ns.Call(_G.GetRangedCritChance)),
		ap = power(_G.UnitAttackPower), rap = power(_G.UnitRangedAttackPower), sp = sp and math.floor(sp + 0.5) or nil,
	}
end

local statsDue = true

-- Profile record format: d.v = 2 (0.3.0) adds ra (race id), tl (talent trees), g / gp (gear,
-- partial), st (stats), pf[].id and ga / ta / pa (when gear, talents and professions last
-- changed). d.v = 3 (0.3.3) adds ev / kn (milestones and news, Events.lua). 0.2.x clients read
-- only n, c, l, s, il, pf, mn and relay the rest untouched.
local PROFILE_VERSION = 3

function Collect.Profile()
	local me = ns.me
	local main = ns.db and ns.db.main[ns.guildKey]
	local g = ns.GuildDB()
	local prev = ns.Sync.OwnData(g, "p") or {}
	local trees = Collect.Talents()
	local gear, partial = Collect.Gear()
	local _, _, race = ns.Call(_G.UnitRace, "player")
	local st = prev.st
	if statsDue or type(st) ~= "table" then st, statsDue = Collect.Stats(), false end
	local d = {
		v = PROFILE_VERSION,
		n = me.display,
		c = me.class,
		l = ns.Clean(ns.Call(_G.UnitLevel, "player")),
		s = Collect.Spec(trees),
		il = Collect.ItemLevel(),
		pf = Collect.Professions(),
		mn = (main and main ~= me.key) and main or nil,
		ra = num(race), tl = trees, g = gear, gp = partial, st = st,
	}
	d.ev, d.kn = ns.Events.ForProfile(prev)
	-- A section keeps its time until its content changes, so the record only moves when data does.
	local H, now = ns.Sync.Hash, ns.Now()
	local function stamp(field, ...)
		local same = prev[field] ~= nil
		for _, k in ipairs({ ... }) do if H(prev[k] or 0) ~= H(d[k] or 0) then same = false end end
		return same and prev[field] or now
	end
	d.ga, d.ta, d.pa = stamp("ga", "g", "gp", "st"), stamp("ta", "tl"), stamp("pa", "pf")
	return d
end

function Collect.PublishProfile()
	if ns.ready then ns.Sync.Publish("p", Collect.Profile()) end
end

local function profileSoon() ns.Idle("profile", 5, Collect.PublishProfile) end
ns.On("HMD_READY", function() ns.Idle("profile", 3, Collect.PublishProfile) end)
for _, ev in ipairs({ "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED", "PLAYER_EQUIPMENT_CHANGED",
	"TRAIT_CONFIG_UPDATED", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE" }) do
	ns.On(ev, function()
		if ev ~= "SKILL_LINES_CHANGED" then statsDue = true end   -- weapon skill-ups do not move stats
		if ns.ready then profileSoon() end
	end)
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
			if type(c) == "table" and c.g == ns.guildKey and (k == want or k:sub(1, #want + 1) == want .. " ") then key = k end
		end
		if not key then ns.Print(L.MAIN_UNKNOWN); return end
	end
	ns.db.main[ns.guildKey] = key
	ns.Print(L.MAIN_SET:format(ns.db.chars[key] and ns.db.chars[key].n or key))
	Collect.PublishProfile()
end

---------------------------------------------------------------------------
-- Inventory: bags, bank (when opened) and worn gear, as flat { itemID, count, ... } lists
---------------------------------------------------------------------------
local MAX_ITEMS = 400          -- ponytail: cap per list; raise if someone really hoards more kinds

local function flatten(counts)
	local ids = {}
	for id in pairs(counts) do ids[#ids + 1] = id end
	table.sort(ids)
	local out = {}
	for i = 1, math.min(#ids, MAX_ITEMS) do
		out[#out + 1] = ids[i]
		out[#out + 1] = counts[ids[i]]
	end
	return out
end

-- Item counts of the given containers, and whether a read failed (a slot count that is not a
-- number, a call that raised, or an occupied slot whose item or count could not be read): a
-- failed read is not an empty container. An empty slot answers nothing at all.
local function scanContainers(bags)
	local C = C_Container
	local numSlots = C and C.GetContainerNumSlots or _G.GetContainerNumSlots
	local counts, failed = {}, false
	for _, bag in ipairs(bags) do
		local slots = ns.Clean(ns.Call(numSlots, bag))
		if type(slots) ~= "number" then failed = true end
		for slot = 1, type(slots) == "number" and slots or 0 do
			local id, count, occupied
			if C and C.GetContainerItemInfo then
				local ok, info = pcall(C.GetContainerItemInfo, bag, slot)
				if not ok then failed = true end
				if type(info) == "table" then occupied, id, count = true, ns.Clean(info.itemID), ns.Clean(info.stackCount) end
			else
				local ok, icon, n, _, _, _, _, link, _, _, itemID = pcall(_G.GetContainerItemInfo, bag, slot)
				if not ok then failed = true end
				occupied = ok and (type(icon) ~= "nil" or type(n) ~= "nil" or type(link) ~= "nil" or type(itemID) ~= "nil")
				link = ns.Clean(link)
				id = ns.Clean(itemID) or (type(link) == "string" and tonumber(link:match("item:(%d+)"))) or nil
				count = ns.Clean(n)
			end
			if occupied and not (type(id) == "number" and type(count) == "number") then failed = true end
			if type(id) == "number" then counts[id] = (counts[id] or 0) + (type(count) == "number" and count or 1) end
		end
	end
	return counts, failed
end

function Collect.BagIds()
	local last = _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or _G.NUM_BAG_SLOTS or 4
	local out = {}
	for bag = 0, last do out[#out + 1] = bag end
	return out
end

-- Character bank containers: the classic bank and its bags, or the newer character bank tabs.
function Collect.BankIds()
	local seen, out = {}, {}
	local function add(v) if type(v) == "number" and not seen[v] then seen[v] = true; out[#out + 1] = v end end
	local B = Enum and Enum.BagIndex
	if type(B) == "table" then
		for name, v in pairs(B) do
			if type(name) == "string" and (name:find("^Bank") or name:find("^CharacterBankTab")) then add(v) end
		end
	end
	if #out == 0 then
		add(_G.BANK_CONTAINER or -1)
		local first = (_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or _G.NUM_BAG_SLOTS or 4) + 1
		for bag = first, first + (_G.NUM_BANKBAGSLOTS or 7) - 1 do add(bag) end
	end
	table.sort(out)
	return out
end

function Collect.Worn()
	local counts = {}
	for slot = 1, 19 do
		local id = ns.Clean(ns.Call(_G.GetInventoryItemID, "player", slot))
		if type(id) == "number" then counts[id] = (counts[id] or 0) + 1 end
	end
	return flatten(counts)
end

local bankOpen = false

-- A saved or received bank: k is a flat list of whole positive item id / count pairs with no
-- holes (an empty list is an empty bank), ka a read time not after a few minutes from now. The
-- two are checked apart: good counts with a bad time are kept with no time (unknown age). Every
-- key is a whole position from 1 to #k and there are #k of them, so none is missing whatever
-- border # picks in a table with holes.
local function validBank(k)
	if type(k) ~= "table" or #k % 2 ~= 0 then return false end
	local n = 0
	for i, v in pairs(k) do
		n = n + 1
		if type(i) ~= "number" or i < 1 or i > #k or i ~= math.floor(i) then return false end
		if type(v) ~= "number" or v <= 0 or v ~= math.floor(v) then return false end
	end
	return n == #k
end
local function validTime(ka) return type(ka) == "number" and ka > 0 and ka <= ns.Now() + 300 end

-- withBank: read the bank too, when it is still open by the time this runs (a timer or a combat
-- delay can outlast it, and a closed bank reads as empty). Otherwise the last bank read and its
-- time carry over, when they have the right shape.
function Collect.PublishInventory(withBank)
	if not ns.ready then return end
	local g = ns.GuildDB()
	local d = ns.Sync.OwnData(g, "i") or {}
	local k, ka = d.k, d.ka
	if not validBank(k) then k, ka = nil, nil end
	if not validTime(ka) then ka = nil end
	local data = { b = flatten((scanContainers(Collect.BagIds()))), e = Collect.Worn(), k = k, ka = ka }
	local reading = withBank and bankOpen
	if reading then
		local bank, failed = scanContainers(Collect.BankIds())
		if failed then ns.Count("bankReadFailed")   -- keep the last read rather than publish an empty bank
		else data.k, data.ka = flatten(bank), ns.Now() end
	end
	ns.Events.SeeInventory(data, reading)
	ns.Sync.Publish("i", data)
end

-- A peer gave back our own inventory (wiped SavedVariables, another PC): keep the newer bank of
-- the two by the time each was read. No time means the bank was never read, which is not an
-- empty bank; a damaged list or a time in the future never wins. Bags and gear are always read
-- again here. Returns true when ours changed.
function Collect.MergeBank(mine, theirs)
	local k, ka = theirs.k, theirs.ka
	if not (validBank(k) and validTime(ka)) then return false end
	if validBank(mine.k) and validTime(mine.ka) and mine.ka >= ka then return false end
	mine.k, mine.ka = k, ka
	return true
end

-- Bags change constantly while playing: publish at most every two minutes.
local function inventorySoon() ns.Idle("inventory", 120, function() Collect.PublishInventory(bankOpen) end) end
-- the bank too when it is still open by then (it may have been opened before we were ready)
ns.On("HMD_READY", function() ns.Idle("inventory", 6, function() Collect.PublishInventory(true) end) end)
ns.On("BAG_UPDATE_DELAYED", function() if ns.ready then inventorySoon() end end)
ns.On("PLAYER_EQUIPMENT_CHANGED", function() if ns.ready then inventorySoon() end end)
ns.On("BANKFRAME_OPENED", function()
	bankOpen = true
	if ns.ready then ns.Idle("bank", 1, function() Collect.PublishInventory(true) end) end
end)
ns.On("PLAYERBANKSLOTS_CHANGED", function()
	if ns.ready and bankOpen then ns.Idle("bank", 2, function() Collect.PublishInventory(true) end) end
end)
ns.On("BANKFRAME_CLOSED", function() bankOpen = false end)

---------------------------------------------------------------------------
-- Recipes: scanned while a profession window is open, kept per profession
-- { pr = { { n = name, at = time, x = { recipeID, craftedItemID or 0, ... } } } }
---------------------------------------------------------------------------
local MAX_RECIPES = 600

local function idFrom(link, kind)
	return type(link) == "string" and tonumber(link:match(kind .. ":(%d+)")) or nil
end

-- The classic trade-skill window (GetNumTradeSkills): a recipe is its spell id from the recipe
-- link when the client gives one, else 0, plus the crafted item id. keep: some row had not
-- loaded yet (no name, or a name with no usable link), so the read is merged with the last one
-- (see mergeRecipes) instead of replacing it.
local function readClassic()
	local name = ns.Clean(ns.Call(_G.GetTradeSkillLine))
	local x, keep = {}, nil
	for i = 1, ns.Call(_G.GetNumTradeSkills) or 0 do
		local skillName, kind = ns.Call(_G.GetTradeSkillInfo, i)
		if not skillName then keep = {} end
		if skillName and kind ~= "header" and kind ~= "subheader" and #x < MAX_RECIPES * 2 then
			local spell = idFrom(ns.Call(_G.GetTradeSkillRecipeLink, i), "enchant") or 0
			local item = idFrom(ns.Call(_G.GetTradeSkillItemLink, i), "item") or 0
			if spell > 0 or item > 0 then x[#x + 1] = spell; x[#x + 1] = item else keep = {} end
		end
	end
	return name, x, keep
end

-- The C_TradeSkillUI window: recipe ids are spell ids; the schematic names the crafted item.
-- A read here is never the whole list: the id list may be filtered or short and a recipe's info
-- may not have loaded, and a learned recipe never leaves a profession's own list, so one absent
-- or without an answer is unknown, not gone. keep: the spells the read said are not learned
-- (learned == false), the only ones the merge with the last read drops (see mergeRecipes).
local function readModern(T)
	local name = Collect.OpenProfession()
	local ids = ns.Call(T.GetAllRecipeIDs) or ns.Call(T.GetFilteredRecipeIDs) or {}
	-- c: the trade-skill category id of each recipe (0 = none), a number every client shares
	-- whatever its language; cn: { id, name, ... } names for clients that cannot look an id up.
	local x, c, cn, named, keep = {}, {}, {}, {}, {}
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		local info = ns.Call(T.GetRecipeInfo, id)
		local learned = nil
		if type(info) == "table" then learned = info.learned end
		if learned == false then keep[id] = true end
		if learned == true and #x < MAX_RECIPES * 2 then
			local sch = ns.Call(T.GetRecipeSchematic, id, false)
			x[#x + 1] = id
			x[#x + 1] = type(sch) == "table" and ns.Clean(sch.outputItemID) or 0
			local cat = ns.Clean(info.categoryID)
			cat = type(cat) == "number" and cat > 0 and cat or 0
			c[#c + 1] = cat
			if cat > 0 and not named[cat] then
				named[cat] = true
				local ci = ns.Call(T.GetCategoryInfo, cat)
				local cname = type(ci) == "table" and ns.Clean(ci.name)
				if type(cname) == "string" and cname ~= "" then cn[#cn + 1] = cat; cn[#cn + 1] = cname end
			end
		end
	end
	if not next(named) then c, cn = nil, nil end
	return name, x, c, cn, keep
end

local ENCHANTING = 333   -- skill line id of Enchanting, the only profession using the craft window

local function validName(n) return type(n) == "string" and n ~= "" end

local NO_WINDOW = { [182] = true, [393] = true }   -- Herbalism and Skinning have no recipe window

-- Learned professions by skill line id (GetProfessionInfo's 7th value): { [line] = name }.
local function skillLines()
	local out = {}
	local list = { ns.Call(_G.GetProfessions) }   -- has holes: index by slot, not ipairs
	for slot = 1, 6 do
		if list[slot] then
			local name, _, _, _, _, _, line = ns.Call(_G.GetProfessionInfo, list[slot])
			name, line = ns.Clean(name), ns.Clean(line)
			if validName(name) and type(line) == "number" then out[line] = name end
		end
	end
	return out
end
Collect.SkillLines = skillLines

local function positive(v) v = ns.Clean(v); return type(v) == "number" and v > 0 and v or nil end
local function named(v) v = ns.Clean(v); return validName(v) and v or nil end

-- The profession of the open C_TradeSkillUI window: name, skill line and which source said so.
-- On Forever GetBaseProfessionInfo answers zeros and "" while the window loads, so each source
-- is checked and the next one tried; the last resort is the profession prefix of a recipe link
-- ("[Tailoring: Loom]") matched to one of this character's professions.
function Collect.OpenProfession()
	local T = C_TradeSkillUI
	if not T then return nil end
	local lines = skillLines()
	local base, child = ns.Call(T.GetBaseProfessionInfo), ns.Call(T.GetChildProfessionInfo)
	base, child = type(base) == "table" and base or {}, type(child) == "table" and child or {}
	local name, line, via = named(base.professionName), positive(base.professionID), "base"
	if not name then name, line, via = named(child.parentProfessionName), positive(child.parentProfessionID), "child" end
	if not name then line = positive(base.professionID) or positive(child.parentProfessionID) end
	if not name and line then
		local info = ns.Call(T.GetProfessionInfoBySkillLineID, line)
		name, via = lines[line] or (type(info) == "table" and named(info.professionName)) or nil, "line"
	end
	if not name then
		local ids = ns.Call(T.GetAllRecipeIDs)
		-- ponytail: the first 50 recipes; one with the prefix is enough
		for i = 1, math.min(type(ids) == "table" and #ids or 0, 50) do
			local link = ns.Clean(ns.Call(T.GetRecipeLink, ids[i]))
			local prefix = type(link) == "string" and link:match("|h%[(.-): ")
			for l, n in pairs(lines) do if n == prefix then name, line, via = n, l, "link" end end
			if name then break end
		end
	end
	if not name then return nil end
	if not line then for l, n in pairs(lines) do if n == name then line = l end end end
	return name, line, via
end

-- Scan attempts persist per character: scans[charKey][profession or ""] = { at, n, api, result }.
-- An unsuccessful attempt never overwrites an earlier successful one.
local function scanned(api, result, name, x, c, cn, keep)
	local n = x and #x / 2 or 0
	if result ~= "linked" and ns.db and ns.me then
		local mine = ns.TableIn(ns.TableIn(ns.db, "scans"), ns.me.key)
		local key = validName(name) and name or ""
		local prev = mine[key]
		if result == "ok" or not (prev and prev.result == "ok") then
			mine[key] = { at = ns.Now(), n = n, api = api, result = result }
		end
		-- a named read through the same window supersedes an earlier nameless one
		if result == "ok" and mine[""] and mine[""].api == api then mine[""] = nil end
	end
	if result ~= "ok" then return nil end
	return name, x, c, cn, keep
end

-- Returns profession name and the flat recipe list of the open window, or nil. Forever keeps the
-- classic window (GetNumTradeSkills) next to a partial C_TradeSkillUI: read the classic one
-- first, then the modern one, and keep whichever lists recipes.
function Collect.ReadTradeSkill()
	local T = C_TradeSkillUI
	if T and (ns.Call(T.IsTradeSkillLinked) or ns.Call(T.IsTradeSkillGuild) or ns.Call(T.IsNPCCrafting)) then
		return scanned("trade", "linked")
	end
	local api, name, x, c, cn, keep = "trade-classic", nil, nil, nil, nil, nil
	if _G.GetNumTradeSkills then name, x, keep = readClassic() end
	local modern = T and (T.GetAllRecipeIDs or T.GetFilteredRecipeIDs)
	if modern and (not x or #x == 0) then
		local mName, mx, mc, mcn, mKeep = readModern(T)
		if mx and #mx > 0 then api, x, c, cn, keep = "trade-modern", mx, mc, mcn, mKeep end
		if not validName(name) then name = mName end
	end
	if not validName(name) then return scanned(api, "noname", nil, x) end
	-- the recipes this character still lacks, when the client lists them (Missing.lua)
	if modern and ns.Missing then ns.Missing.Capture(name) end
	if not x or #x == 0 then return scanned(api, "empty", name, x) end
	return scanned(api, "ok", name, x, c, cn, keep)
end

-- The classic craft window (Enchanting): a recipe is its enchant spell and/or its crafted item
-- (Runed rods, wands). Forever may return "" for GetCraftDisplaySkillLine, so the name falls
-- back to GetCraftName and then to the learned Enchanting profession.
function Collect.ReadCraft()
	if not _G.GetNumCrafts then return nil end
	local name = ns.Clean(ns.Call(_G.GetCraftDisplaySkillLine))
	if not validName(name) then name = ns.Clean(ns.Call(_G.GetCraftName)) end
	if not validName(name) then name = skillLines()[ENCHANTING] end
	local x, keep = {}, nil   -- keep: as in readClassic
	for i = 1, ns.Call(_G.GetNumCrafts) or 0 do
		local craftName, _, kind = ns.Call(_G.GetCraftInfo, i)
		if not craftName then keep = {} end
		if craftName and kind ~= "header" and #x < MAX_RECIPES * 2 then
			local link = ns.Call(_G.GetCraftItemLink, i)
			local spell = idFrom(link, "enchant") or idFrom(ns.Call(_G.GetCraftRecipeLink, i), "enchant") or 0
			local item = idFrom(link, "item") or 0
			if spell > 0 or item > 0 then x[#x + 1] = spell; x[#x + 1] = item else keep = {} end
		end
	end
	if not validName(name) then return scanned("craft", "noname", nil, x) end
	if #x == 0 then return scanned("craft", "empty", name, x) end
	return scanned("craft", "ok", name, x, nil, nil, keep)
end

-- Record format: d = { v = 2, pr = { { n, at, x, c, cn } } }. v and the optional c / cn (recipe
-- categories, see readModern) are new in 0.1.4; 0.1.3 clients read only n and x, and 0.1.4
-- reads a record without them by deriving groups from the crafted item.
local RECORD_VERSION = 2

-- A recipe is its spell, or its crafted item when the client gave no spell. Each recipe the read
-- lists replaces the previous entry of the same recipe, keeping that entry's crafted item and
-- category where the read has none (a spell-only read never turns a known output into 0). A
-- read that is not the whole list (drop: a table) changes only what it saw: a spell it says is
-- not learned (drop[spell]) goes, every other previous recipe stays, as many as fit next to the
-- read's own recipes under the cap. A whole read (drop nil) keeps only what it lists. The
-- previous order first, then new recipes; category names no recipe uses are left out. old: the
-- previous entry of the same profession. Returns the merged x, c, cn.
local function mergeRecipes(old, x, c, cn, drop)
	local ox = type(old.x) == "table" and old.x or {}
	local oc = type(old.c) == "table" and old.c or nil
	local function rid(spell, item) return (spell ~= 0 and "s" or "i") .. tostring(spell ~= 0 and spell or item) end
	local new, order = {}, {}
	for i = 1, #x - 1, 2 do
		local id = rid(x[i], x[i + 1])
		if not new[id] then new[id] = { x[i], x[i + 1], c and c[(i + 1) / 2] or 0 }; order[#order + 1] = id end
	end
	local nx, nc, seen = {}, (c or oc) and {} or nil, {}
	local function add(id, spell, item, cat)
		if seen[id] or #nx >= MAX_RECIPES * 2 then return end
		seen[id] = true
		nx[#nx + 1], nx[#nx + 2] = spell, item
		if nc then nc[#nc + 1] = cat end
	end
	local room = MAX_RECIPES - #order   -- the read's own recipes always fit; kept ones fill the rest
	for i = 1, #ox - 1, 2 do
		local spell, item, cat = ox[i], ox[i + 1], oc and oc[(i + 1) / 2] or 0
		local id, e = rid(spell, item), new[rid(spell, item)]
		if e then add(id, spell, e[2] ~= 0 and e[2] or item, e[3] ~= 0 and e[3] or cat)
		elseif drop and not drop[spell] and room > 0 and not seen[id] then room = room - 1; add(id, spell, item, cat) end
	end
	for _, id in ipairs(order) do local e = new[id]; add(id, e[1], e[2], e[3]) end
	local names = type(old.cn) == "table" and old.cn or nil
	if cn and names then
		local have, all = {}, {}
		for i = 1, #cn - 1, 2 do have[cn[i]] = true; all[#all + 1] = cn[i]; all[#all + 1] = cn[i + 1] end
		for i = 1, #names - 1, 2 do
			if not have[names[i]] then have[names[i]] = true; all[#all + 1] = names[i]; all[#all + 1] = names[i + 1] end
		end
		cn = all
	end
	cn = cn or names
	if cn then
		local used, kept = {}, {}
		for _, v in ipairs(nc or {}) do used[v] = true end
		for i = 1, #cn - 1, 2 do if used[cn[i]] then kept[#kept + 1] = cn[i]; kept[#kept + 1] = cn[i + 1] end end
		cn = #kept > 0 and kept or nil
	end
	return nx, nc, cn
end

-- keep: nil when the read is the whole list (it replaces the last one but for outputs and
-- categories it could not read), else the spells to drop
-- from the merge with the last read (see mergeRecipes).
function Collect.PublishRecipes(name, x, c, cn, keep)
	if not (ns.ready and validName(name)) then return end
	local g = ns.GuildDB()
	local own = ns.Sync.OwnData(g, "r")
	local old = own and { d = own }
	local known = {}
	for _, p in ipairs(Collect.Professions()) do known[p.n] = true end
	for _, e in ipairs(old and type(old.d) == "table" and type(old.d.pr) == "table" and old.d.pr or {}) do
		if type(e) == "table" and e.n == name then x, c, cn = mergeRecipes(e, x, c, cn, keep) end
	end
	local pr = { { n = name, at = ns.Now(), x = x, c = c, cn = cn } }
	for _, e in ipairs(old and type(old.d) == "table" and type(old.d.pr) == "table" and old.d.pr or {}) do
		-- keep the other professions we still have (unlearned ones drop out)
		if type(e) == "table" and validName(e.n) and e.n ~= name and (known[e.n] or next(known) == nil) then pr[#pr + 1] = e end
	end
	table.sort(pr, function(a, b) return a.n < b.n end)
	-- Re-opening a window with the same recipes must not bump the rev: compare without scan times.
	if old and type(old.d) == "table" and type(old.d.pr) == "table" and #old.d.pr == #pr then
		local same = true
		for i, e in ipairs(pr) do
			local o = old.d.pr[i]
			-- categories count too, so a 0.1.3 record gains them the next time the window opens
			if o.n ~= e.n or ns.Sync.Hash(o.x) ~= ns.Sync.Hash(e.x) or ns.Sync.Hash(o.c or 0) ~= ns.Sync.Hash(e.c or 0) then same = false end
		end
		if same then return end
	end
	ns.Sync.Publish("r", { v = RECORD_VERSION, pr = pr })
end

-- A profession the skill list no longer has leaves our recipes as soon as the list says so, so
-- relearning it starts from its next read instead of merging with the old book. The evidence is
-- the skill list, never a recipe read (one may be filtered, short or all not-learned), and only
-- a list whose every profession is readable counts.
local function professionNames()
	local list, out = { ns.Call(_G.GetProfessions) }, {}
	for slot = 1, 6 do
		if list[slot] then
			local name = ns.Clean(ns.Call(_G.GetProfessionInfo, list[slot]))
			if not validName(name) then return nil end
			out[name] = true
		end
	end
	return next(out) and out or nil
end
-- confirmed: a second list read a few seconds later still lacks it (one read alone never prunes).
function Collect.PruneRecipes(confirmed)
	local have = ns.ready and professionNames()
	local own = have and ns.Sync.OwnData(ns.GuildDB(), "r")
	if not (own and type(own.pr) == "table") then return end
	local pr = {}
	for _, e in ipairs(own.pr) do if type(e) == "table" and have[e.n] then pr[#pr + 1] = e end end
	if #pr == #own.pr then return end
	if not confirmed then ns.After(5, function() Collect.PruneRecipes(true) end); return end
	ns.Sync.Publish("r", { v = RECORD_VERSION, pr = pr })
end
ns.On("SKILL_LINES_CHANGED", function() if ns.ready then ns.Idle("recipeProfessions", 2, Collect.PruneRecipes) end end)

-- Read soon after the window opens or changes (it may be closed again within seconds).
local function scanSoon(key, read)
	ns.Idle(key, 0.5, function() Collect.PublishRecipes(read()) end)
end
for _, ev in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_UPDATE",
	"TRADE_SKILL_DATA_SOURCE_CHANGED", "NEW_RECIPE_LEARNED" }) do
	ns.On(ev, function() if ns.ready then scanSoon("tradeskill", Collect.ReadTradeSkill) end end)
end
for _, ev in ipairs({ "CRAFT_SHOW", "CRAFT_UPDATE" }) do
	ns.On(ev, function() if ns.ready then scanSoon("craft", Collect.ReadCraft) end end)
end

-- Our own shared recipes per primary profession, e.g. "Alquimia 45, Encantamiento -". With
-- detail (/kht diag) each profession also says how it was read, "never opened" or
-- "opened, 0 read", and nameless windows are listed apart.
function Collect.RecipeStatus(withoutScan)
	local g = ns.GuildDB()
	local rec = g and ns.me and g.recs.r[ns.me.key]
	local have = {}
	for _, e in ipairs(rec and type(rec.d) == "table" and type(rec.d.pr) == "table" and rec.d.pr or {}) do
		if type(e) == "table" and validName(e.n) then have[e.n] = type(e.x) == "table" and #e.x / 2 or 0 end
	end
	local scans = not withoutScan and ns.db and ns.me and ns.db.scans and ns.db.scans[ns.me.key] or {}
	local L, parts, listed, noWindow = ns.L, {}, {}, {}
	if not withoutScan then
		for line, n in pairs(skillLines()) do if NO_WINDOW[line] then noWindow[n] = true end end
	end
	for _, p in ipairs(Collect.Professions()) do
		if not p.s then
			listed[p.n] = true
			local c, sc, text = have[p.n], scans[p.n], nil
			if withoutScan then text = p.n .. " " .. tostring(c or "-")
			elseif c then text = ("%s %d (%s)"):format(p.n, c, sc and sc.api or "?")
			elseif sc then text = ("%s %s (%s)"):format(p.n, L.SCAN_OPENED:format(sc.n), sc.api)
			elseif noWindow[p.n] then text = p.n .. " -"
			else text = p.n .. " " .. L.SCAN_NEVER end
			parts[#parts + 1] = text
		end
	end
	for n, c in pairs(have) do
		if not listed[n] then parts[#parts + 1] = n .. " " .. c end
	end
	local text = L.MY_RECIPES:format(#parts > 0 and table.concat(parts, ", ") or "-")
	local nameless = scans[""]
	if nameless then text = text .. " | " .. L.SCAN_NAMELESS:format(nameless.api, nameless.n) end
	return text
end

-- True when we have primary professions but have not shared any recipe list yet.
function Collect.RecipesMissing()
	local g = ns.GuildDB()
	if not (g and ns.me) then return false end
	for _, p in ipairs(Collect.Professions()) do
		if not p.s and not g.recs.r[ns.me.key] then return true end
	end
	return false
end

-- Once per session: remind to open the profession windows when nothing was shared yet.
ns.On("HMD_READY", function()
	ns.After(30, function()
		local g = ns.GuildDB()
		local primary = false
		for _, p in ipairs(Collect.Professions()) do if not p.s then primary = true end end
		if primary and g and not g.recs.r[ns.me.key] then ns.Print(ns.L.OPEN_PROFESSION) end
	end)
end)
