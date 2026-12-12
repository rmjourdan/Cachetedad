-- Character page: what one member shared (gear with item level and enchants, stats, talents per
-- tree, professions with their place in the guild, data age), opened from a Members row. The
-- readers at the top are pure and only trust numbers and short strings from peers.
local _, ns = ...
local L = ns.L
local UI = ns.UI
local Character = {}
ns.Character = Character

local function num(v) return type(v) == "number" and v == v and v or nil end
local function str(v) return type(v) == "string" and v ~= "" and #v <= 60 and v or nil end

-- A peer's profile data table, or an empty one.
function Character.Data(g, key)
	local rec = g and g.recs.p[key]
	return rec and type(rec.d) == "table" and rec.d or {}
end

-- { [slot] = { id, ilvl, ench, suffix } } from the flat g list.
function Character.Gear(d)
	local out, g = {}, type(d.g) == "table" and d.g or {}
	for i = 1, #g - 4, 5 do
		local slot, id = num(g[i]), num(g[i + 1])
		if slot and slot >= 1 and slot <= 19 and slot == math.floor(slot) and id and id > 0 and id == math.floor(id) then
			local e = { id = id, ilvl = num(g[i + 2]) or 0, ench = num(g[i + 3]) or 0, suffix = num(g[i + 4]) or 0 }
			for _, k in ipairs({ "ench", "suffix" }) do if e[k] ~= math.floor(e[k]) then e[k] = 0 end end
			out[slot] = e
		end
	end
	return out
end

-- An item string built here from numbers only, for GetItemInfo and tooltips.
function Character.ItemString(e)
	if e.suffix ~= 0 then return ("item:%d:%d:::::%d"):format(e.id, e.ench, e.suffix) end
	return ("item:%d:%d"):format(e.id, e.ench)
end

-- { { n, p }, ... } talent trees in tree order.
function Character.Talents(d)
	local out = {}
	for _, t in ipairs(type(d.tl) == "table" and d.tl or {}) do
		if type(t) == "table" and str(t.n) and num(t.p) and #out < 4 then out[#out + 1] = { n = t.n, p = t.p } end
	end
	return out
end

-- "36/11/0", or nil without talent data.
function Character.TalentText(d)
	local parts = {}
	for i, t in ipairs(Character.Talents(d)) do parts[i] = tostring(t.p) end
	return #parts > 0 and table.concat(parts, "/") or nil
end

local SPELL_CLASSES = { MAGE = true, WARLOCK = true, PRIEST = true }

-- The three key stats for this character: { { label, value, isPercent }, ... }, or nil without
-- stats. Casters (or anyone with more spell than attack power) show spell ones, hunters ranged.
function Character.Stats(d, class)
	local st = type(d.st) == "table" and d.st or nil
	if not st then return nil end
	local ap, sp = num(st.ap), num(st.sp)
	if SPELL_CLASSES[class] or (sp or 0) > (ap or 0) then
		return { { L.STAT_HIT, num(st.sh), true }, { L.STAT_CRIT, num(st.sc), true }, { L.STAT_SP, sp } }
	elseif class == "HUNTER" then
		return { { L.STAT_HIT, num(st.h), true }, { L.STAT_CRIT, num(st.rc), true }, { L.STAT_RAP, num(st.rap) } }
	end
	return { { L.STAT_HIT, num(st.h), true }, { L.STAT_CRIT, num(st.c), true }, { L.STAT_AP, ap } }
end

-- All professions (secondary too): { { n, r, m, id, ic }, ... }.
function Character.Professions(d)
	local out = {}
	for _, p in ipairs(type(d.pf) == "table" and d.pf or {}) do
		if type(p) == "table" and str(p.n) then
			out[#out + 1] = { n = p.n, r = num(p.r), m = num(p.m), id = num(p.id), ic = num(p.ic) or str(p.ic), s = p.s and true or nil }
		end
	end
	return out
end

-- A profession's place in the guild by skill: 1 + members with more. Matched by skill line id
-- when both records carry it, else by name.
function Character.ProfRank(recs, key, prof)
	if not prof.r then return nil end
	local better = 0
	for other, rec in pairs(recs.p) do
		if other ~= key and type(rec.d) == "table" then
			for _, p in ipairs(Character.Professions(rec.d)) do
				local same = (prof.id and p.id) and prof.id == p.id or (not (prof.id and p.id) and p.n == prof.n)
				if same and (p.r or 0) > prof.r then better = better + 1 end
			end
		end
	end
	return better + 1
end

-- When each section was last known current: the section's change time (0.3.0 records), else the
-- record's, raised to the last confirmation by its owner (Sync.AsOf).
function Character.Ages(g, key)
	local rec = g and g.recs.p[key]
	if not rec then return nil end
	local d = type(rec.d) == "table" and rec.d or {}
	local asOf = ns.Sync.AsOf(g, "p", key) or rec.at
	local function at(field) return math.max(num(d[field]) or rec.at, asOf) end
	return { gear = d.g and at("ga") or nil, talents = d.tl and at("ta") or nil, profs = at("pa"), any = asOf }
end

function Character.GearState(d)
	if type(d.g) ~= "table" then return L.GEAR_NONE end
	return d.gp and L.GEAR_PARTIAL or L.GEAR_COMPLETE
end

function Character.RaceName(id)
	id = num(id)
	local info = id and C_CreatureInfo and ns.Call(C_CreatureInfo.GetRaceInfo, id)
	return type(info) == "table" and ns.Clean(info.raceName) or nil
end

-- "Level 56 · Orc · Warlock · Affliction"
function Character.Summary(row, d)
	local parts = { L.LEVEL_N:format(row.level or num(d.l) or 0) }
	parts[#parts + 1] = Character.RaceName(d.ra)
	parts[#parts + 1] = row.className
	parts[#parts + 1] = row.spec
	local out = {}
	for _, p in ipairs(parts) do if p and p ~= "" then out[#out + 1] = p end end
	return table.concat(out, " · ")
end

-- The data lines shared by the roster tooltip and the page: { { label, text, at }, ... }.
function Character.DataLines(g, row)
	local d = Character.Data(g, row.key)
	local ages = Character.Ages(g, row.key)
	if not ages then return {} end
	local own = L.FROM_CHARACTER
	local talents = Character.TalentText(d)
	return {
		{ L.DATA_GEAR, Character.GearState(d) .. (d.g and (" · " .. own) or ""), ages.gear },
		{ L.DATA_TALENTS, talents and (talents .. " · " .. own) or L.DATA_NONE, ages.talents },
		{ L.DATA_PROFS, own, ages.profs },
	}
end

---------------------------------------------------------------------------
-- Item names and icons from the client cache; missing ones are requested once and the page
-- refreshes when they arrive.
---------------------------------------------------------------------------
local asked = {}
local function itemInfo(e)
	local s = Character.ItemString(e)
	local name, _, quality = ns.Call(C_Item and C_Item.GetItemInfo or _G.GetItemInfo, s)
	name = ns.Clean(name)
	if not name and not asked[e.id] then
		asked[e.id] = true
		ns.Call(C_Item and C_Item.RequestLoadItemDataByID, e.id)
	end
	local icon = select(5, ns.Call(C_Item and C_Item.GetItemInfoInstant or _G.GetItemInfoInstant, e.id))
	return name, ns.Clean(quality), ns.Clean(icon), s
end

local function qualityHex(q)
	local _, _, _, hex = ns.Call(C_Item and C_Item.GetItemQualityColor or _G.GetItemQualityColor, q or 1)
	return type(hex) == "string" and hex or "ffffffff"
end

---------------------------------------------------------------------------
-- Page
---------------------------------------------------------------------------
-- Paper doll order: left column, right column, weapons.
local LEFT, RIGHT, BOTTOM = { 1, 2, 3, 15, 5, 4, 19, 9 }, { 10, 6, 7, 8, 11, 12, 13, 14 }, { 16, 17, 18 }
local SLOT_NAMES = { "HEADSLOT", "NECKSLOT", "SHOULDERSLOT", "SHIRTSLOT", "CHESTSLOT", "WAISTSLOT", "LEGSSLOT", "FEETSLOT",
	"WRISTSLOT", "HANDSSLOT", "FINGER0SLOT", "FINGER1SLOT", "TRINKET0SLOT", "TRINKET1SLOT", "BACKSLOT", "MAINHANDSLOT",
	"SECONDARYHANDSLOT", "RANGEDSLOT", "TABARDSLOT" }
local EMPTY_ICON = "Interface\\PaperDoll\\UI-Backpack-EmptySlot"
local GOOD = "|cff1eff00"

local page, view, key, source

local function label(parent, text)
	local t = UI.Text(parent, "GameFontDisableSmall", "LEFT")
	t:SetText(text:upper())
	return t
end

-- A section head of the right column: the small grey label and a gold hairline to the edge.
local function head(parent, f, text, x, y)
	local t = label(parent, text)
	t:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
	t.rule = parent:CreateTexture(nil, "ARTWORK")
	t.rule:SetColorTexture(1, 0.82, 0, 0.25)
	t.rule:SetHeight(1)
	t.rule:SetPoint("LEFT", t, "RIGHT", 6, 0)
	t.rule:SetPoint("RIGHT", f, "RIGHT", -16, 0)
	return t
end

local function gearButton(parent, w)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, 30)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetSize(28, 28)
	b.icon:SetPoint("LEFT", b, "LEFT", 0, 0)
	b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	b.name = UI.Text(b, "GameFontNormalSmall", "LEFT", w - 34)
	b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 5, -2)
	b.sub = UI.Text(b, "GameFontDisableSmall", "LEFT", w - 34)
	b.sub:SetPoint("BOTTOMLEFT", b.icon, "BOTTOMRIGHT", 5, 2)
	b:SetScript("OnEnter", function(self)
		if not self.link then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		ns.Call(GameTooltip.SetHyperlink, GameTooltip, self.link)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return b
end

local function fillGear(b, slot, e)
	if not e then
		b.link = nil
		b.icon:SetTexture(EMPTY_ICON)
		b.icon:SetAlpha(0.5)
		b.name:SetText("|cff808080" .. (ns.Clean(_G[SLOT_NAMES[slot]]) or "") .. "|r")
		b.sub:SetText(L.EMPTY)
		return
	end
	local name, quality, icon, link = itemInfo(e)
	b.link = link
	b.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
	b.icon:SetAlpha(1)
	b.name:SetText("|c" .. qualityHex(quality) .. (name or L.LOADING) .. "|r")
	local sub = L.ILVL_N:format(e.ilvl > 0 and tostring(e.ilvl) or L.UNKNOWN)
	if e.ench > 0 then sub = sub .. " · " .. GOOD .. L.ENCHANTED .. "|r" end
	b.sub:SetText(sub)
end

local function build(panel, f)
	page = CreateFrame("Frame", nil, panel)
	page:SetAllPoints(panel)
	page:Hide()

	page.back = UI.Button(page, L.BACK, 80, function() Character.Close() end)
	page.back:SetPoint("TOPLEFT", f, "TOPLEFT", 70, -32)
	page.nextBtn = UI.Button(page, ">", 26, function() Character.Step(1) end)
	page.nextBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -32)
	page.pos = UI.Text(page, "GameFontHighlightSmall", "CENTER", 50)
	page.pos:SetPoint("RIGHT", page.nextBtn, "LEFT", -2, 0)
	page.prevBtn = UI.Button(page, "<", 26, function() Character.Step(-1) end)
	page.prevBtn:SetPoint("RIGHT", page.pos, "LEFT", -2, 0)

	-- Header: the name is the one big thing; the rest is smaller and grey.
	page.class = UI.NewIcon(page, 28)
	page.class:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -64)
	page.name = UI.Text(page, "GameFontNormalHuge", "LEFT", 348)
	page.name:SetPoint("TOPLEFT", f, "TOPLEFT", 52, -66)
	page.summary = UI.Text(page, "GameFontHighlight", "LEFT", 400)
	page.summary:SetPoint("TOPLEFT", page.name, "BOTTOMLEFT", 0, -4)
	page.status = UI.Text(page, "GameFontDisableSmall", "LEFT", 400)
	page.status:SetPoint("TOPLEFT", page.summary, "BOTTOMLEFT", 0, -3)

	page.ilvl = UI.Text(page, "GameFontNormalHuge", "RIGHT", 90)
	page.ilvl:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -76)
	local il = label(page, L.ITEM_LEVEL)
	il:SetPoint("BOTTOMRIGHT", page.ilvl, "TOPRIGHT", 0, 2)
	page.asOf = UI.Text(page, "GameFontDisableSmall", "RIGHT", 160)
	page.asOf:SetPoint("TOPRIGHT", page.ilvl, "BOTTOMRIGHT", 0, -2)
	page.stats = {}
	for i = 1, 3 do
		local v = UI.Text(page, "GameFontHighlightLarge", "RIGHT", 80)
		v:SetPoint("TOPRIGHT", f, "TOPRIGHT", -130 - (3 - i) * 85, -80)
		local t = label(page, "")
		t:SetJustifyH("RIGHT")
		t:SetPoint("BOTTOMRIGHT", v, "TOPRIGHT", 0, 2)
		page.stats[i] = { value = v, label = t }
	end

	-- Gear: two columns and the weapons below.
	page.gear = {}
	local top = -128
	for col, slots in ipairs({ LEFT, RIGHT }) do
		for i, slot in ipairs(slots) do
			local b = gearButton(page, 190)
			b:SetPoint("TOPLEFT", f, "TOPLEFT", 16 + (col - 1) * 200, top - (i - 1) * 33)
			page.gear[slot] = b
		end
	end
	for i, slot in ipairs(BOTTOM) do
		local b = gearButton(page, 130)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", 16 + (i - 1) * 135, top - 8 * 33 - 6)
		page.gear[slot] = b
	end

	-- Right column: talents, professions, data age.
	local x = 432
	page.talentHead = head(page, f, L.TALENTS, x, top)
	page.talentSum = UI.Text(page, "GameFontHighlightSmall", "RIGHT", 80)
	page.talentSum:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, top)
	page.talentHead.rule:SetPoint("RIGHT", page.talentSum, "LEFT", -6, 0)   -- the rule stops before the summary
	page.trees = {}
	for i = 1, 3 do
		local y = top - 16 - (i - 1) * 24
		local n = UI.Text(page, "GameFontHighlightSmall", "LEFT", 250)
		n:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
		local p = UI.Text(page, "GameFontHighlightSmall", "RIGHT", 40)
		p:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, y)
		local b = UI.Bar(page, 774 - x - 16)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", x, y - 14)
		page.trees[i] = { name = n, points = p, bar = b }
	end
	local py = top - 16 - 3 * 24 - 10
	page.profHead = head(page, f, L.PROFESSIONS, x, py)
	page.profs = {}
	for i = 1, 6 do
		local y = py - 16 - (i - 1) * 24
		local ic = UI.NewIcon(page, 14)
		ic:SetPoint("TOPLEFT", f, "TOPLEFT", x, y + 2)
		local n = UI.Text(page, "GameFontHighlightSmall", "LEFT", 182)
		n:SetPoint("TOPLEFT", f, "TOPLEFT", x + 18, y)
		local r = UI.Text(page, "GameFontNormalSmall", "RIGHT", 40)
		r:SetPoint("TOPRIGHT", f, "TOPRIGHT", -76, y)
		local v = UI.Text(page, "GameFontHighlightSmall", "RIGHT", 60)
		v:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, y)
		local b = UI.Bar(page, 774 - x - 34)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", x + 18, y - 14)
		page.profs[i] = { icon = ic, name = n, rank = r, value = v, bar = b }
	end
	local dy = py - 16 - 6 * 24 - 8
	page.dataHead = head(page, f, L.DATA_HEAD, x, dy)
	page.data = {}
	for i = 1, 3 do
		local t = UI.Text(page, "GameFontHighlightSmall", "LEFT", 774 - x - 16)
		t:SetPoint("TOPLEFT", f, "TOPLEFT", x, dy - 14 - (i - 1) * 14)
		page.data[i] = t
	end
	page.noAddon = UI.Text(page, "GameFontDisable", "LEFT", 400)
	page.noAddon:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -140)
	page.noAddon:SetText(L.DATA_NO_ADDON)
end

local function current()
	local rows = source and source() or {}
	for i, row in ipairs(rows) do if row.key == key then return row, i, rows end end
	for _, row in ipairs(ns.Roster.Rows()) do if row.key == key then return row, nil, rows end end
	return nil, nil, rows
end

function Character.Refresh()
	if not (page and page:IsShown()) then return end
	local row, index, rows = current()
	if not row then Character.Close(); return end
	local g = ns.GuildDB()
	local d = Character.Data(g, key)
	local now = ns.Now()
	local surname = row.surname ~= "" and (" |cffb0b0b0" .. row.surname .. "|r") or ""
	UI.ClassIcon(page.class, row.class)
	page.name:SetText(UI.Colored(row.first, row.class) .. surname)
	local summary = Character.Summary(row, d)
	local alts = 0
	for _, r in ipairs(ns.Roster.Rows()) do if r.main == key then alts = alts + 1 end end
	if alts > 0 then summary = summary .. " · " .. L.ALTS_N:format(alts) end
	page.summary:SetText(summary)
	local status = { row.main and L.ALT_OF:format(row.mainName or "?") or row.rank }
	if row.online then status[#status + 1] = "|cff40ff40" .. L.ONLINE .. (row.zone and row.zone ~= "" and (" · " .. row.zone) or "") .. "|r"
	elseif row.seen then status[#status + 1] = UI.Ago(row.seen) end
	if row.version then status[#status + 1] = "Cachetedad " .. row.version end
	page.status:SetText(table.concat(status, "  ·  "))
	page.pos:SetText(index and ("%d/%d"):format(index, #rows) or "")
	page.prevBtn:SetShown(index ~= nil and #rows > 1)
	page.nextBtn:SetShown(index ~= nil and #rows > 1)

	page.ilvl:SetText(row.ilvl and ("%.1f"):format(row.ilvl) or L.UNKNOWN)
	local ages = Character.Ages(g, key)
	page.asOf:SetText(ages and L.AS_OF:format(UI.Ago(now - ages.any)) or "")
	local stats = Character.Stats(d, row.class)
	for i, s in ipairs(page.stats) do
		local st = stats and stats[i]
		s.label:SetText(st and st[1]:upper() or "")
		s.value:SetText(st and (st[2] and (st[3] and ("%.1f%%"):format(st[2]) or tostring(st[2])) or L.UNKNOWN) or "")
	end

	local has = row.hasAddon
	page.noAddon:SetShown(not has)
	local gear = Character.Gear(d)
	for slot, b in pairs(page.gear) do
		b:SetShown(has and d.g ~= nil)
		if has and d.g then fillGear(b, slot, gear[slot]) end
	end

	local trees = Character.Talents(d)
	local total = 0
	for _, t in ipairs(trees) do total = total + t.p end
	page.talentSum:SetText(Character.TalentText(d) or (has and L.UNKNOWN or ""))
	page.talentHead:SetShown(has)
	page.talentHead.rule:SetShown(has)
	for i, slot in ipairs(page.trees) do
		local t = trees[i]
		slot.name:SetText(t and t.n or "")
		slot.points:SetText(t and t.p or "")
		slot.bar:SetShown(t ~= nil)
		if t then
			slot.bar:SetValue(total > 0 and t.p / total or 0)
			if t.n == row.spec then slot.bar:SetStatusBarColor(UI.ClassColor(row.class)) else slot.bar:SetStatusBarColor(0.5, 0.5, 0.5) end
		end
	end

	local profs = Character.Professions(d)
	page.profHead:SetShown(has)
	page.profHead.rule:SetShown(has)
	for i, slot in ipairs(page.profs) do
		local p = profs[i]
		slot.name:SetText(p and p.n or "")
		slot.value:SetText(p and ("%s/%s"):format(tostring(p.r or "?"), tostring(p.m or "?")) or "")
		local rank = p and g and Character.ProfRank(g.recs, key, p)
		slot.rank:SetText(rank and ("#%d"):format(rank) or "")
		slot.bar:SetShown(p ~= nil)
		if p then UI.Icon(slot.icon, p.ic); slot.bar:SetValue((p.r and p.m and p.m > 0) and p.r / p.m or 0) else slot.icon:Hide() end
	end

	page.dataHead:SetShown(has)
	page.dataHead.rule:SetShown(has)
	local lines = Character.DataLines(g, row)
	for i, t in ipairs(page.data) do
		local l = lines[i]
		t:SetText(l and ("%s · %s · %s"):format(l[1], l[2], l[3] and UI.Ago(now - l[3]) or L.DATA_NONE) or "")
	end
end

-- Opens key's page over the Members list. rows() gives the list prev / next walk.
function Character.Open(k, rows)
	key, source = k, rows
	view:Hide()
	page:Show()
	Character.Refresh()
end

function Character.Close()
	key = nil
	if page then page:Hide() end
	if view then view:Show() end
	UI.Refresh()
end

function Character.Step(delta)
	local _, index, rows = current()
	if not index or #rows == 0 then return end
	key = rows[(index - 1 + delta) % #rows + 1].key
	Character.Refresh()
end

function Character.Shown() return page ~= nil and page:IsShown() end
function Character.Key() return page and page:IsShown() and key or nil end

-- Called by the Members tab once its list view exists.
function Character.Build(panel, f, listView)
	view = listView
	build(panel, f)
	UI.character = page
end

ns.On("GET_ITEM_INFO_RECEIVED", function()
	if Character.Shown() then ns.Debounce("character-items", 0.5, Character.Refresh) end
end)
