-- Professions tab: every profession in the guild grouped Crafting / Gathering / Secondary with how
-- many have it (left list), and for the chosen one who has it, their skill, where the data comes
-- from and when they were last seen (right list). Data from Professions.lua; composition only:
-- pieces from Widgets.lua, colours and art from Theme.lua.
local _, ns = ...
local L = ns.L
local UI, F, Theme, Professions = ns.UI, ns.Widgets, ns.Theme, ns.Professions
local ART, SIZE = Theme.ART, Theme.SIZE

local LEVELS = { 75, 150, 225, 300 }
local KIND_LABEL = { craft = L.PROF_CRAFT, gather = L.PROF_GATHER, secondary = L.PROF_SECONDARY }
local LEFT_W, RIGHT_X = 222, 232   -- the profession list's width and where the member list starts, in the body
local profList, memberList, title, titleIcon, subtitle, skillBtn, empty
local selected, minSkill, shownKey

local function myNames()
	local out = {}
	for line, name in pairs(ns.Collect.SkillLines()) do out[line] = name end
	for _, p in ipairs(ns.Collect.Professions()) do if p.id then out[p.id] = p.n end end
	return out
end

-- Left list: a group head (caption) or a profession (icon · name · members).
local function buildProfRow(parent)
	local row = F.Row(parent)
	row.icon = F.RowIcon(row, SIZE.rowIcon, SIZE.pad)
	row.name = F.Text(row, "data", "LEFT", 150)
	row.name:SetPoint("LEFT", row.icon, "RIGHT", SIZE.pad, 0)
	row.count = F.Text(row, "caption", "RIGHT", 30)
	row.count:SetPoint("RIGHT", row, "RIGHT", -SIZE.gap, 0)
	row.header = F.Cell(row, "caption", "LEFT", SIZE.gap, 190)
	row:SetScript("OnClick", function(self)
		if self.item and self.item.prof then selected = self.item.prof.key; UI.Refresh() end
	end)
	return row
end

local PROF_RENDER = {}
function PROF_RENDER.head(row, it)
	row.header:Show()
	row.icon:Hide()
	row.name:Hide()
	row.count:Hide()
	row:EnableMouse(false)
	row.header:SetText(it.label:upper())
	row:UnlockHighlight()
end
function PROF_RENDER.row(row, it)
	row.header:Hide()
	row.name:Show()
	row.count:Show()
	row:EnableMouse(true)
	F.Icon(row.icon, it.prof.icon)
	row.name:SetText(it.prof.name)
	row.count:SetText(#it.prof.members)
	if it.prof.key == selected then row:LockHighlight() else row:UnlockHighlight() end
end

-- Right list: class icon · name · skill bar and value · source · online dot and last seen.
local function buildMemberRow(parent)
	local row = F.Row(parent)
	row.class = F.RowIcon(row, SIZE.classIcon, SIZE.pad)
	row.name = F.Text(row, "label", "LEFT", 152)
	row.name:SetPoint("LEFT", row.class, "RIGHT", SIZE.gap, 0)
	row.bar = F.Bar(row, 120, SIZE.pad)
	row.bar:SetPoint("LEFT", row, "LEFT", 180, 0)
	row.skill = F.Text(row, "data", "RIGHT", 60)
	row.skill:SetPoint("LEFT", row.bar, "RIGHT", SIZE.gap, 0)
	row.src = F.Cell(row, "caption", "LEFT", 375, 70)
	row.online = F.RowIcon(row, SIZE.dot, 450)
	row.online:SetTexture(ART.online)
	row.seen = F.Text(row, "data", "LEFT", 80)
	row.seen:SetPoint("LEFT", row.online, "RIGHT", SIZE.gap, 0)
	row:SetScript("OnClick", function(self) if self.item then UI.Whisper(self.item.row.whisper) end end)
	return row
end

local function fillMemberRow(row, m)
	local r = m.row
	F.ClassIcon(row.class, r.class)
	row.name:SetText(Theme.PaintClass(r.first, r.class) .. (r.surname ~= "" and Theme.Paint(" " .. r.surname, "dim") or ""))
	row.online:SetShown(r.online and true or false)
	row.bar:SetValue((m.r and m.m and m.m > 0) and m.r / m.m or 0)
	row.skill:SetText(("%s/%s"):format(m.r and tostring(m.r) or L.UNKNOWN, m.m and tostring(m.m) or L.UNKNOWN))
	row.src:SetText(m.src == "addon" and L.SRC_ADDON or L.SRC_GUILD_LIST)
	row.seen:SetText(r.online and Theme.Paint(L.ONLINE, "good") or UI.Ago(r.seen))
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
			items[#items + 1] = { kind = "head", label = KIND_LABEL[kind] }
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
	if current then F.Icon(titleIcon, current.icon) else titleIcon:Hide() end
	local members = current and Professions.Members(current, minSkill) or {}
	subtitle:SetText(current and L.PROF_CHARS:format(#members) or "")
	skillBtn:SetText(minSkill and L.SKILL_MIN:format(minSkill) or L.SKILL_ALL)
	local key = tostring(selected) .. ":" .. tostring(minSkill)
	memberList:SetData(members, key ~= shownKey)   -- back to the top only for a new choice
	shownKey = key
	f.footer:SetText(L.CLICK_WHISPER)
end

local function build(panel, f)
	local strip, body = f.strip, f.Inset
	-- strip: the section label over the left list, the chosen profession's icon and name over the
	-- right one, the skill filter on line 2 at the right edge
	local head = F.Text(panel, "caption", "LEFT", 150)
	F.InStripText(head, strip, 2, 2)
	head:SetText(L.TAB_PROFS:upper())
	titleIcon = F.NewIcon(panel, 22)
	titleIcon:SetPoint("TOPLEFT", strip, "TOPLEFT", RIGHT_X - 66, -SIZE.labelRow)
	title = F.Text(panel, "title", "LEFT", 300)
	title:SetPoint("LEFT", titleIcon, "RIGHT", SIZE.pad, 0)
	subtitle = F.Text(panel, "caption", "LEFT", 200)
	subtitle:SetPoint("LEFT", title, "RIGHT", 10, 0)
	skillBtn = F.Dropdown(panel, L.SKILL_ALL, 120, function(self)
		local opts = {}
		for _, v in ipairs(LEVELS) do opts[#opts + 1] = { value = v, label = L.SKILL_MIN:format(v) } end
		F.Choose(self, L.SKILL_ALL, opts, function() return minSkill end, function(v) minSkill = v; UI.Refresh() end)
	end)
	F.InStrip(skillBtn, strip, 2, 0, true)
	F.LabelAbove(skillBtn, L.COL_SKILL)

	profList = F.List(panel, "CachetedadProfList", F.RowsIn(380), buildProfRow, PROF_RENDER)
	profList.frame:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.gap, -SIZE.gap)
	profList.frame:SetPoint("BOTTOMRIGHT", body, "BOTTOMLEFT", LEFT_W, SIZE.gap)

	F.Headers(panel, body, RIGHT_X + SIZE.pad, -4, { { key = "name", label = L.COL_CHAR, w = 174 }, { key = "skill", label = L.COL_SKILL, w = 195 },
		{ key = "src", label = L.COL_SOURCE, w = 75 }, { key = "seen", label = L.COL_SEEN, w = 100 } })
	memberList = F.List(panel, "CachetedadProfMembers", F.RowsIn(360), buildMemberRow, fillMemberRow)
	memberList.frame:SetPoint("TOPLEFT", body, "TOPLEFT", RIGHT_X, SIZE.listTop)
	memberList.frame:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SIZE.gap, SIZE.gap)
	empty = F.Text(panel, "empty", "LEFT", 500)
	empty:SetPoint("TOPLEFT", body, "TOPLEFT", RIGHT_X + SIZE.pad, -30)
	empty:SetText(L.PROF_NONE)
	UI.profs = { titleIcon = titleIcon, profList = profList, memberList = memberList, title = title, subtitle = subtitle, skillBtn = skillBtn, empty = empty }
end

UI.AddPanel("profs", L.TAB_PROFS, build, refresh)

-- /kht profesiones: open the tab.
ns.commands.profesiones = function() UI.Open("profs") end
ns.commands.professions = ns.commands.profesiones
