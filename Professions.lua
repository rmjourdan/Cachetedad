-- Professions tab: every profession in the guild grouped Crafting / Gathering / Secondary with how
-- many have it, and per profession who has it, their skill, where the data comes from (their own
-- Cachetedad, or only the client's guild list) and when they were last seen. Grouping is pure.
local _, ns = ...
local L = ns.L
local UI = ns.UI
local Professions = {}
ns.Professions = Professions

-- Skill line ids (the same in every client language) and their group.
local KIND = {
	[171] = "craft", [164] = "craft", [333] = "craft", [202] = "craft", [165] = "craft", [197] = "craft", [755] = "craft", [773] = "craft",
	[182] = "gather", [186] = "gather", [393] = "gather",
	[185] = "secondary", [129] = "secondary", [356] = "secondary",
}
Professions.KINDS = { "craft", "gather", "secondary" }

-- Professions the client's guild list knows (GetGuildTradeSkillInfo, the guild professions
-- window of later clients): { [skillLineID] = { [key] = skill or false } } and the header names
-- { [skillLineID] = name }. Forever answers IsGuildTradeSkillsEnabled() == false, so expect both
-- to be empty there.
function Professions.ReadGuildList()
	local out, names, current = {}, {}, nil
	for i = 1, math.min(ns.Call(_G.GetNumGuildTradeSkill) or 0, 2000) do
		local skillID, _, _, header, _, _, _, name, fullName, _, _, _, skill = ns.Call(_G.GetGuildTradeSkillInfo, i)
		skillID, header = ns.Clean(skillID), ns.Clean(header)
		if header then
			current = type(skillID) == "number" and skillID or nil
			if current and type(header) == "string" then names[current] = header end
		elseif current then
			local key = ns.NameKey(ns.Clean(fullName) or ns.Clean(name))
			skill = ns.Clean(skill)
			if key then
				out[current] = out[current] or {}
				out[current][key] = type(skill) == "number" and skill or false
			end
		end
	end
	return out, names
end

-- rows: Roster rows; recs: synced records; guildList: ReadGuildList(); myNames: { [id] = name in
-- our language }. Returns { craft = { prof, ... }, gather = ..., secondary = ... } where prof =
-- { key, id, name, icon, kind, members = { { row, r, m, src = "addon" | "list" } } }.
function Professions.Build(rows, recs, guildList, myNames)
	local idOf = {}      -- profession name in any language -> skill line id, learned from records
	for _, rec in pairs(recs.p) do
		for _, p in ipairs(type(rec.d) == "table" and ns.Character.Professions(rec.d) or {}) do
			if p.id and not idOf[p.n] then idOf[p.n] = p.id end
		end
	end
	local byKey, out = {}, { craft = {}, gather = {}, secondary = {} }
	local function prof(id, name, secondary)
		local key = id and ("id:" .. id) or ("n:" .. name)
		local e = byKey[key]
		if not e then
			local kind = id and KIND[id] or (secondary and "secondary" or "craft")
			e = { key = key, id = id, name = (id and myNames[id]) or name, kind = kind, members = {} }
			byKey[key] = e
			table.insert(out[kind], e)
		end
		return e
	end
	local withAddon = {}
	for _, row in ipairs(rows) do
		local rec = recs.p[row.key]
		if rec and type(rec.d) == "table" then
			withAddon[row.key] = true
			for _, p in ipairs(ns.Character.Professions(rec.d)) do
				local e = prof(p.id or idOf[p.n], p.n, p.s)
				e.icon = e.icon or p.ic
				e.members[#e.members + 1] = { row = row, r = p.r, m = p.m, src = "addon" }
			end
		end
	end
	for _, row in ipairs(rows) do
		if not withAddon[row.key] then
			for id, who in pairs(guildList or {}) do
				local skill = who[row.key]
				if skill ~= nil then
					local e = prof(id, myNames[id] or ("#" .. id))
					e.members[#e.members + 1] = { row = row, r = skill or nil, src = "list" }
				end
			end
		end
	end
	for _, kind in ipairs(Professions.KINDS) do
		table.sort(out[kind], function(a, b) return a.name < b.name end)
	end
	return out
end

-- Members of one profession with at least min skill (unknown skill only without a minimum),
-- highest skill first, then online, then name.
function Professions.Members(e, min)
	local list = {}
	for _, m in ipairs(e.members) do
		if not min or (m.r and m.r >= min) then list[#list + 1] = m end
	end
	table.sort(list, function(a, b)
		if (a.r or -1) ~= (b.r or -1) then return (a.r or -1) > (b.r or -1) end
		if a.row.online ~= b.row.online then return a.row.online == true end
		return a.row.key < b.row.key
	end)
	return list
end

---------------------------------------------------------------------------
-- Tab
---------------------------------------------------------------------------
local LEVELS = { 75, 150, 225, 300 }
local KIND_LABEL = { craft = L.PROF_CRAFT, gather = L.PROF_GATHER, secondary = L.PROF_SECONDARY }
local profList, memberList, title, titleIcon, subtitle, skillBtn, empty
local selected, minSkill, shownKey

local function myNames()
	local out = {}
	for line, name in pairs(ns.Collect.SkillLines()) do out[line] = name end
	for _, p in ipairs(ns.Collect.Professions()) do if p.id then out[p.id] = p.n end end
	return out
end

local function buildProfRow(parent)
	local row = CreateFrame("Button", nil, parent)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.icon = UI.NewIcon(row, 16)
	row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)
	row.name = UI.Text(row, "GameFontHighlightSmall", "LEFT", 150)
	row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
	row.count = UI.Text(row, "GameFontDisableSmall", "RIGHT", 30)
	row.count:SetPoint("RIGHT", row, "RIGHT", -4, 0)
	row.header = UI.Text(row, "GameFontDisableSmall", "LEFT", 190)
	row.header:SetPoint("LEFT", row, "LEFT", 4, 0)
	row:SetScript("OnClick", function(self)
		if self.item and self.item.prof then selected = self.item.prof.key; UI.Refresh() end
	end)
	return row
end

local function fillProfRow(row, it)
	local isHeader = it.prof == nil
	row.header:SetShown(isHeader)
	row.icon:SetShown(not isHeader)
	row.name:SetShown(not isHeader)
	row.count:SetShown(not isHeader)
	row:EnableMouse(not isHeader)
	if isHeader then row.header:SetText(it.label:upper()); row:UnlockHighlight(); return end
	UI.Icon(row.icon, it.prof.icon)
	row.name:SetText(it.prof.name)
	row.count:SetText(#it.prof.members)
	if it.prof.key == selected then row:LockHighlight() else row:UnlockHighlight() end
end

local function buildMemberRow(parent)
	local row = CreateFrame("Button", nil, parent)
	row:RegisterForClicks("LeftButtonUp")
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.class = UI.NewIcon(row, 14)
	row.class:SetPoint("LEFT", row, "LEFT", 6, 0)
	row.name = UI.Text(row, "GameFontNormalSmall", "LEFT", 152)
	row.name:SetPoint("LEFT", row.class, "RIGHT", 4, 0)
	row.bar = UI.Bar(row, 120, 6)
	row.bar:SetPoint("LEFT", row, "LEFT", 180, 0)
	row.skill = UI.Text(row, "GameFontHighlightSmall", "RIGHT", 60)
	row.skill:SetPoint("LEFT", row.bar, "RIGHT", 4, 0)
	row.src = UI.Text(row, "GameFontDisableSmall", "LEFT", 110)
	row.src:SetPoint("LEFT", row, "LEFT", 375, 0)
	row.online = UI.NewIcon(row, 10)
	row.online:SetTexture(UI.ART.online)
	row.online:SetPoint("LEFT", row, "LEFT", 450, 0)
	row.seen = UI.Text(row, "GameFontHighlightSmall", "LEFT", 80)
	row.seen:SetPoint("LEFT", row.online, "RIGHT", 4, 0)
	row:SetScript("OnClick", function(self) if self.item then UI.Whisper(self.item.row.whisper) end end)
	return row
end

local function fillMemberRow(row, m)
	local r = m.row
	local surname = r.surname ~= "" and (" |cffb0b0b0" .. r.surname .. "|r") or ""
	UI.ClassIcon(row.class, r.class)
	row.name:SetText(UI.Colored(r.first, r.class) .. surname)
	row.online:SetShown(r.online and true or false)
	row.bar:SetValue((m.r and m.m and m.m > 0) and m.r / m.m or 0)
	row.skill:SetText(("%s/%s"):format(m.r and tostring(m.r) or L.UNKNOWN, m.m and tostring(m.m) or L.UNKNOWN))
	row.src:SetText(m.src == "addon" and L.SRC_ADDON or L.SRC_GUILD_LIST)
	row.seen:SetText(r.online and ("|cff40ff40" .. L.ONLINE .. "|r") or UI.Ago(r.seen))
end

local function refresh(_, f)
	local g = ns.GuildDB()
	if not g then return end
	local list, listNames = Professions.ReadGuildList()
	local names = myNames()
	for id, n in pairs(listNames) do names[id] = names[id] or n end
	local groups = Professions.Build(ns.Roster.Rows(), g.recs, list, names)
	local items, current, first = {}, nil, nil
	for _, kind in ipairs(Professions.KINDS) do
		if #groups[kind] > 0 then
			items[#items + 1] = { label = KIND_LABEL[kind] }
			for _, e in ipairs(groups[kind]) do
				items[#items + 1] = { prof = e }
				first = first or e
				if e.key == selected then current = e end
			end
		end
	end
	current = current or first
	selected = current and current.key
	profList:SetData(items)
	empty:SetShown(current == nil)
	title:SetText(current and current.name or "")
	if current then UI.Icon(titleIcon, current.icon) else titleIcon:Hide() end
	local members = current and Professions.Members(current, minSkill) or {}
	subtitle:SetText(current and L.PROF_CHARS:format(#members) or "")
	skillBtn:SetText(minSkill and L.SKILL_MIN:format(minSkill) or L.SKILL_ALL)
	local key = tostring(selected) .. ":" .. tostring(minSkill)
	memberList:SetData(members, key ~= shownKey)   -- back to the top only for a new choice
	shownKey = key
	f.footer:SetText(L.CLICK_WHISPER)
end

local function build(panel, f)
	titleIcon = UI.NewIcon(panel, 22)
	titleIcon:SetPoint("TOPLEFT", f, "TOPLEFT", 236, -48)
	title = UI.Text(panel, "GameFontNormalLarge", "LEFT", 300)
	title:SetPoint("LEFT", titleIcon, "RIGHT", 6, 0)
	subtitle = UI.Text(panel, "GameFontDisableSmall", "LEFT", 200)
	subtitle:SetPoint("LEFT", title, "RIGHT", 10, 0)
	skillBtn = UI.Dropdown(panel, L.SKILL_ALL, 120, function(self)
		local opts = {}
		for _, v in ipairs(LEVELS) do opts[#opts + 1] = { value = v, label = L.SKILL_MIN:format(v) } end
		UI.Choose(self, L.SKILL_ALL, opts, function() return minSkill end, function(v) minSkill = v; UI.Refresh() end)
	end)
	skillBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -60)
	local head = UI.Text(panel, "GameFontDisableSmall", "LEFT", 150)
	head:SetPoint("TOPLEFT", f, "TOPLEFT", 72, -40)
	head:SetText(L.TAB_PROFS:upper())

	local n = math.floor(380 / UI.ROW_H)
	profList = UI.List(panel, "CachetedadProfList", n, buildProfRow, fillProfRow)
	profList.frame:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", 4, -4)
	profList.frame:SetPoint("BOTTOMRIGHT", f.Inset, "BOTTOMLEFT", 222, 4)

	local x = 232
	UI.Headers(panel, f.Inset, x + 6, -4, { { key = "name", label = L.COL_CHAR, w = 174 }, { key = "skill", label = L.COL_SKILL, w = 195 },
		{ key = "src", label = L.COL_SOURCE, w = 75 }, { key = "seen", label = L.COL_SEEN, w = 100 } })
	memberList = UI.List(panel, "CachetedadProfMembers", math.floor(360 / UI.ROW_H), buildMemberRow, fillMemberRow)
	memberList.frame:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", x, -24)
	memberList.frame:SetPoint("BOTTOMRIGHT", f.Inset, "BOTTOMRIGHT", -4, 4)
	empty = UI.Text(panel, "GameFontDisable", "LEFT", 500)
	empty:SetPoint("TOPLEFT", f.Inset, "TOPLEFT", x + 6, -30)
	empty:SetText(L.PROF_NONE)
	UI.profs = { titleIcon = titleIcon, profList = profList, memberList = memberList, title = title, subtitle = subtitle, skillBtn = skillBtn, empty = empty }
end

UI.AddPanel("profs", L.TAB_PROFS, build, refresh)

-- /kht profesiones: open the tab.
ns.commands.profesiones = function() UI.Open("profs") end
ns.commands.professions = ns.commands.profesiones
