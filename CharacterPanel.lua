-- Character page: one member's gear, key stats, talents per tree, professions with their place in
-- the guild and data age, opened from a Members row in place of the list. Back and previous /
-- next sit on the strip; everything else inside the body. Data from Character.lua; pieces from
-- Widgets.lua, colours and art from Theme.lua.
local _, ns = ...
local L = ns.L
local UI, F, Theme, Character = ns.UI, ns.Widgets, ns.Theme, ns.Character
local ART, SIZE = Theme.ART, Theme.SIZE

-- Item names and icons come from the client cache; a missing one is asked for once and the page
-- refreshes when it arrives.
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

-- Paper doll order: left column, right column, weapons.
local LEFT, RIGHT, BOTTOM = { 1, 2, 3, 15, 5, 4, 19, 9 }, { 10, 6, 7, 8, 11, 12, 13, 14 }, { 16, 17, 18 }
local SLOT_NAMES = { "HEADSLOT", "NECKSLOT", "SHOULDERSLOT", "SHIRTSLOT", "CHESTSLOT", "WAISTSLOT", "LEGSSLOT", "FEETSLOT",
	"WRISTSLOT", "HANDSSLOT", "FINGER0SLOT", "FINGER1SLOT", "TRINKET0SLOT", "TRINKET1SLOT", "BACKSLOT", "MAINHANDSLOT",
	"SECONDARYHANDSLOT", "RANGEDSLOT", "TABARDSLOT" }

-- The page's grid inside the body (780 x 428, the strip has one line): a 60 px header, then gear on
-- the left (two columns of eight 33 px slots, then main and off hand, then ranged, as wide as the
-- slots above so their names fit) and talents, professions and data age on the right, one line
-- every 22 px.
local GEAR_Y, SLOT_PITCH, SLOT_W = -64, 33, 190
local RIGHT_X, RIGHT_EDGE, PAD_R, LINE = 428, 770, -10, 22   -- body x of the column, its right end

local page, view, key, source

-- A gear slot: the item icon in its quality rim, the name in quality colour, item level and
-- enchant under it; hovering shows the item.
local function gearSlot(parent, w)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, 30)
	b.icon = F.ItemIcon(b, 30)
	b.icon:SetPoint("LEFT", b, "LEFT", 0, 0)
	b.name = F.Text(b, "label", "LEFT", w - 36)
	b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 5, -2)
	b.sub = F.Text(b, "caption", "LEFT", w - 36)
	b.sub:SetPoint("BOTTOMLEFT", b.icon, "BOTTOMRIGHT", 5, 2)
	b:SetScript("OnEnter", function(self)
		if not self.link then return end
		F.Tip(self)
		ns.Call(GameTooltip.SetHyperlink, GameTooltip, self.link)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", F.TipHide)
	return b
end

local function fillGear(b, slot, e)
	if not e then
		b.link = nil
		b.icon:SetItem(ART.emptySlot, nil, true)
		b.name:SetText(Theme.Paint(ns.Clean(_G[SLOT_NAMES[slot]]) or "", "quiet"))
		b.sub:SetText(L.EMPTY)
		return
	end
	local name, quality, icon, link = itemInfo(e)
	b.link = link
	b.icon:SetItem(icon, quality)
	b.name:SetText("|c" .. (Theme.QualityHex(quality) or Theme.Hex("text")) .. (name or L.LOADING) .. "|r")
	local sub = L.ILVL_N:format(e.ilvl > 0 and tostring(e.ilvl) or F.Unknown())
	if e.ench > 0 then sub = sub .. " · " .. Theme.Paint(L.ENCHANTED, "good") end
	b.sub:SetText(sub)
end

-- A small grey uppercase label.
local function caption(parent, text)
	local t = F.Text(parent, "caption", "LEFT")
	t:SetText(F.Caps(text))
	return t
end

local function build(panel, f)
	local strip, body = f.strip, f.Inset
	page = CreateFrame("Frame", nil, panel)
	page:SetAllPoints(panel)
	page:Hide()

	-- strip: back on the left, previous / position / next on the right
	page.back = F.Button(page, L.BACK, 80, function() Character.Close() end)
	F.InStrip(page.back, strip, 1, 0)
	page.nextBtn = F.Button(page, ">", 26, function() Character.Step(1) end)
	F.InStrip(page.nextBtn, strip, 1, 0, true)
	page.pos = F.Text(page, "data", "CENTER", 50)
	page.pos:SetPoint("RIGHT", page.nextBtn, "LEFT", -SIZE.gapSmall, 0)
	page.prevBtn = F.Button(page, "<", 26, function() Character.Step(-1) end)
	page.prevBtn:SetPoint("RIGHT", page.pos, "LEFT", -SIZE.gapSmall, 0)

	-- header: the name is the one big thing; the rest is smaller and grey
	page.class = F.NewIcon(page, 28)
	page.class:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -10)
	page.name = F.Text(page, "huge", "LEFT", 348)
	page.name:SetPoint("TOPLEFT", body, "TOPLEFT", 44, -8)
	page.summary = F.Text(page, "body", "LEFT", 400)
	page.summary:SetPoint("TOPLEFT", page.name, "BOTTOMLEFT", 0, -SIZE.gap)
	page.status = F.Text(page, "caption", "LEFT", 400)
	page.status:SetPoint("TOPLEFT", page.summary, "BOTTOMLEFT", 0, -3)

	page.ilvl = F.Text(page, "huge", "RIGHT", 90)
	page.ilvl:SetPoint("TOPRIGHT", body, "TOPRIGHT", -10, -20)
	local il = caption(page, L.ITEM_LEVEL)
	il:SetPoint("BOTTOMRIGHT", page.ilvl, "TOPRIGHT", 0, SIZE.gapSmall)
	page.asOf = F.Text(page, "caption", "RIGHT", 160)
	page.asOf:SetPoint("TOPRIGHT", page.ilvl, "BOTTOMRIGHT", 0, -SIZE.gapSmall)
	page.stats = {}
	for i = 1, 3 do
		local v = F.Text(page, "number", "RIGHT", 80)
		v:SetPoint("TOPRIGHT", body, "TOPRIGHT", -124 - (3 - i) * 85, -24)
		local t = caption(page, "")
		t:SetJustifyH("RIGHT")
		t:SetPoint("BOTTOMRIGHT", v, "TOPRIGHT", 0, SIZE.gapSmall)
		page.stats[i] = { value = v, label = t }
	end

	-- gear: two columns and the weapons below
	page.gear = {}
	for col, slots in ipairs({ LEFT, RIGHT }) do
		for i, slot in ipairs(slots) do
			local b = gearSlot(page, SLOT_W)
			b:SetPoint("TOPLEFT", body, "TOPLEFT", 12 + (col - 1) * (SLOT_W + 10), GEAR_Y - (i - 1) * SLOT_PITCH)
			page.gear[slot] = b
		end
	end
	for i, slot in ipairs(BOTTOM) do
		local b = gearSlot(page, SLOT_W)
		local col, line = (i - 1) % 2, 8 + math.floor((i - 1) / 2)
		b:SetPoint("TOPLEFT", body, "TOPLEFT", 12 + col * (SLOT_W + 10), GEAR_Y - line * SLOT_PITCH - SIZE.pad)
		page.gear[slot] = b
	end

	-- right column: talents, professions, data age
	local x, y = RIGHT_X, GEAR_Y
	page.talentHead = F.SectionHead(page, body, L.TALENTS, x, y, RIGHT_EDGE - 80 - SIZE.pad)   -- stops before the summary
	page.talentSum = F.Text(page, "data", "RIGHT", 80)
	page.talentSum:SetPoint("TOPRIGHT", body, "TOPRIGHT", PAD_R, y)
	page.trees = {}
	for i = 1, 3 do
		local ty = y - 16 - (i - 1) * LINE
		local n = F.Text(page, "data", "LEFT", 250)
		n:SetPoint("TOPLEFT", body, "TOPLEFT", x, ty)
		local p = F.Text(page, "data", "RIGHT", 40)
		p:SetPoint("TOPRIGHT", body, "TOPRIGHT", PAD_R, ty)
		local b = F.Bar(page, RIGHT_EDGE - x)
		b:SetPoint("TOPLEFT", body, "TOPLEFT", x, ty - 14)
		page.trees[i] = { name = n, points = p, bar = b }
	end
	local py = y - 16 - 3 * LINE - 10
	page.profHead = F.SectionHead(page, body, L.PROFESSIONS, x, py, RIGHT_EDGE)
	page.profs = {}
	for i = 1, 6 do
		local ry = py - 16 - (i - 1) * LINE
		local ic = F.NewIcon(page, SIZE.classIcon)
		ic:SetPoint("TOPLEFT", body, "TOPLEFT", x, ry + SIZE.gapSmall)
		local n = F.Text(page, "data", "LEFT", 182)
		n:SetPoint("TOPLEFT", body, "TOPLEFT", x + 18, ry)
		local r = F.Text(page, "label", "RIGHT", 40)
		r:SetPoint("TOPRIGHT", body, "TOPRIGHT", PAD_R - 60, ry)
		local v = F.Text(page, "data", "RIGHT", 60)
		v:SetPoint("TOPRIGHT", body, "TOPRIGHT", PAD_R, ry)
		local b = F.Bar(page, RIGHT_EDGE - x - 18)
		b:SetPoint("TOPLEFT", body, "TOPLEFT", x + 18, ry - 14)
		page.profs[i] = { icon = ic, name = n, rank = r, value = v, bar = b }
	end
	local dy = py - 16 - 6 * LINE - 8
	page.dataHead = F.SectionHead(page, body, L.DATA_HEAD, x, dy, RIGHT_EDGE)
	page.data = {}
	for i = 1, 3 do
		local t = F.Text(page, "data", "LEFT", RIGHT_EDGE - x)
		t:SetPoint("TOPLEFT", body, "TOPLEFT", x, dy - 14 - (i - 1) * 14)
		page.data[i] = t
	end
	page.noAddon = F.Text(page, "empty", "LEFT", 400)
	page.noAddon:SetPoint("TOPLEFT", body, "TOPLEFT", 16, GEAR_Y)
	page.noAddon:SetText(L.DATA_NO_ADDON)
end

local function current()
	local rows = source and source() or {}
	for i, row in ipairs(rows) do if row.key == key then return row, i, rows end end
	for _, row in ipairs(ns.Roster.Rows()) do if row.key == key then return row, nil, rows end end
	return nil, nil, rows
end

-- Only a page the player can see refreshes: one left open under another tab must not write the
-- shared footer.
function Character.Refresh()
	if not (page and page:IsVisible()) then return end
	local row, index, rows = current()
	if not row then Character.Close(); return end
	local g = ns.GuildDB()
	local d = Character.Data(g, key)
	local now = ns.Now()
	F.ClassIcon(page.class, row.class)
	page.name:SetText(Theme.PaintClass(row.first, row.class) .. (row.surname ~= "" and Theme.Paint(" " .. row.surname, "dim") or ""))
	local summary = Character.Summary(row, d)
	local alts = 0
	for _, r in ipairs(ns.Roster.Rows()) do if r.main == key then alts = alts + 1 end end
	if alts > 0 then summary = summary .. " · " .. L.ALTS_N:format(alts) end
	page.summary:SetText(summary)
	local status = { row.main and L.ALT_OF:format(row.mainName or F.Unknown()) or row.rank }
	if row.online then status[#status + 1] = Theme.Paint(L.ONLINE .. (row.zone and row.zone ~= "" and (" · " .. row.zone) or ""), "good")
	elseif row.seen then status[#status + 1] = UI.Ago(row.seen) end
	if row.version then status[#status + 1] = "Cachetedad " .. row.version end
	page.status:SetText(table.concat(status, "  ·  "))
	page.pos:SetText(index and ("%d/%d"):format(index, #rows) or "")
	page.prevBtn:SetShown(index ~= nil and #rows > 1)
	page.nextBtn:SetShown(index ~= nil and #rows > 1)

	page.ilvl:SetText(row.ilvl and ("%.1f"):format(row.ilvl) or F.Unknown())
	local ages = Character.Ages(g, key)
	page.asOf:SetText(ages and L.AS_OF:format(UI.Ago(now - ages.any)) or "")
	local stats = Character.Stats(d, row.class)
	for i, s in ipairs(page.stats) do
		local st = stats and stats[i]
		s.label:SetText(st and F.Caps(st[1]) or "")
		s.value:SetText(st and (st[2] and (st[3] and ("%.1f%%"):format(st[2]) or tostring(st[2])) or F.Unknown()) or "")
	end

	local has = row.hasAddon
	-- the footer says only what this page offers: items to point at, previous / next when shown
	local hints = {}
	if has and d.g then hints[#hints + 1] = L.CHAR_HINT_ITEM end
	if index ~= nil and #rows > 1 then hints[#hints + 1] = L.CHAR_HINT_STEP end
	local f = UI.Frame()
	if f then f.footer:SetText(table.concat(hints, "  -  ")) end
	page.noAddon:SetShown(not has)
	local gear = Character.Gear(d)
	for slot, b in pairs(page.gear) do
		b:SetShown(has and d.g ~= nil)
		if has and d.g then fillGear(b, slot, gear[slot]) end
	end

	local trees = Character.Talents(d)
	local total = 0
	for _, t in ipairs(trees) do total = total + t.p end
	page.talentSum:SetText(Character.TalentText(d) or (has and F.Unknown() or ""))
	page.talentHead:SetShown(has)
	page.talentHead.rule:SetShown(has)
	for i, slot in ipairs(page.trees) do
		local t = trees[i]
		slot.name:SetText(t and t.n or "")
		slot.points:SetText(t and t.p or "")
		slot.bar:SetShown(t ~= nil)
		if t then
			slot.bar:SetValue(total > 0 and t.p / total or 0)
			-- the spec's tree in the class colour, the others quiet
			if t.n == row.spec then F.SetBarColor(slot.bar, nil, Theme.ClassRGB(row.class)) else F.SetBarColor(slot.bar, "quiet") end
		end
	end

	local profs = Character.Professions(d)
	page.profHead:SetShown(has)
	page.profHead.rule:SetShown(has)
	for i, slot in ipairs(page.profs) do
		local p = profs[i]
		slot.name:SetText(p and p.n or "")
		slot.value:SetText(p and ("%s/%s"):format(p.r and tostring(p.r) or F.Unknown(), p.m and tostring(p.m) or F.Unknown()) or "")
		local rank = p and g and Character.ProfRank(g.recs, key, p)
		slot.rank:SetText(rank and ("#%d"):format(rank) or "")
		slot.bar:SetShown(p ~= nil)
		if p then F.Icon(slot.icon, p.ic); slot.bar:SetValue((p.r and p.m and p.m > 0) and p.r / p.m or 0) else slot.icon:Hide() end
	end

	page.dataHead:SetShown(has)
	page.dataHead.rule:SetShown(has)
	local lines = Character.DataLines(g, row)
	for i, t in ipairs(page.data) do
		local l = lines[i]
		t:SetText(l and ("%s · %s · %s"):format(l[1], l[2], l[3] and UI.Ago(now - l[3]) or L.DATA_NONE) or "")
	end
end

-- Opens key's page over the Members list. rows() gives the list previous / next walk.
function Character.Open(k, rows)
	key, source = k, rows
	view:Hide()
	page:Show()
	UI.Refresh()   -- the strip shrinks to one line and the footer becomes the page's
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
	if page and page:IsVisible() then ns.Debounce("character-items", 0.5, Character.Refresh) end
end)
