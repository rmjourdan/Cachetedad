-- UI: a stock-looking panel (ButtonFrameTemplate, bottom PanelTabButtonTemplate tabs, SearchBox,
-- UIPanelButtons, FauxScrollFrame lists) built on first open. Panels register with UI.AddPanel.
local _, ns = ...
local L = ns.L
local UI = {}
ns.UI = UI

local W, H = 790, 500
UI.ROW_H = 18
local panels, order = {}, {}
local frame, current
UI.linkBoxes = {}

---------------------------------------------------------------------------
-- Small helpers shared by the panels
---------------------------------------------------------------------------
function UI.Text(parent, font, justify, width)
	local fs = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlightSmall")
	if justify then fs:SetJustifyH(justify) end
	if width then fs:SetWidth(width) end
	fs:SetWordWrap(false)
	return fs
end

function UI.ClassColor(class)
	local c = class and C_ClassColor and ns.Call(C_ClassColor.GetClassColor, class)
	if not c and class and RAID_CLASS_COLORS then c = RAID_CLASS_COLORS[class] end
	if c and c.r then return c.r, c.g, c.b end
	return 1, 0.82, 0
end

function UI.Colored(text, class)
	local r, g, b = UI.ClassColor(class)
	return ("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, tostring(text))
end

function UI.Ago(seconds)
	if type(seconds) ~= "number" then return "" end
	if seconds < 3600 then return L.AGO_MIN:format(math.max(1, math.floor(seconds / 60))) end
	if seconds < 86400 then return L.AGO_HOURS:format(math.floor(seconds / 3600)) end
	if seconds < 86400 * 60 then return L.AGO_DAYS:format(math.floor(seconds / 86400)) end
	return L.AGO_MONTHS:format(math.floor(seconds / (86400 * 30)))
end

function UI.Whisper(name)
	if type(name) ~= "string" or name == "" then return end
	local tell = _G.ChatFrame_SendTell or (ChatFrameUtil and ChatFrameUtil.SendTell)
	if tell then ns.Call(tell, name) end
end

function UI.Sound(kit)
	if PlaySound and SOUNDKIT and SOUNDKIT[kit] then ns.Call(PlaySound, SOUNDKIT[kit]) end
end

-- Controls: a quiet classic box (the tooltip's own background and border), gold label, the
-- quest-log highlight on hover; LockHighlight marks the selected one. One look for every tab.
UI.BACKDROP = { bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } }
local HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"

function UI.Box(frame, r, g, b, a)
	if not frame.SetBackdrop then return end
	frame:SetBackdrop(UI.BACKDROP)
	frame:SetBackdropColor(0.05, 0.05, 0.05, 0.9)
	frame:SetBackdropBorderColor(r or 0.45, g or 0.45, b or 0.45, a or 1)
end

function UI.Button(parent, label, w, onClick)
	local ok, b = pcall(CreateFrame, "Button", nil, parent, "BackdropTemplate")
	if not ok then b = CreateFrame("Button", nil, parent) end
	b:SetSize(w, 20)   -- the height of a SearchBox, so a filter row lines up
	UI.Box(b)
	b:SetNormalFontObject("GameFontNormalSmall")
	b:SetHighlightFontObject("GameFontHighlightSmall")
	b:SetHighlightTexture(HIGHLIGHT, "ADD")
	local h = b.GetHighlightTexture and b:GetHighlightTexture()
	if h then h:ClearAllPoints(); h:SetPoint("TOPLEFT", b, "TOPLEFT", 3, -3); h:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -3, 3) end
	b:SetText(label)
	b:SetScript("OnClick", function(self) onClick(self) end)
	return b
end

-- A button that opens a menu (UI.Choose): label on the left, a down arrow on the right.
function UI.Dropdown(parent, label, w, onClick)
	local b = UI.Button(parent, label, w, onClick)
	local arrow = b:CreateTexture(nil, "ARTWORK")
	arrow:SetSize(16, 16)
	arrow:SetPoint("RIGHT", b, "RIGHT", -3, 0)
	arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
	local fs = b.GetFontString and b:GetFontString()
	if fs then
		fs:ClearAllPoints()
		fs:SetPoint("LEFT", b, "LEFT", 8, 0)
		fs:SetPoint("RIGHT", arrow, "LEFT", -2, 0)
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
	end
	return b
end

---------------------------------------------------------------------------
-- Shared building blocks (design note S21 in odd/tasks/hermandad-guild-addon.md). Classic client
-- files first, since Forever redrew many atlases under their old names; an atlas only as a guarded
-- second choice. Icons are their own textures, never |T|t markup inside a text.
---------------------------------------------------------------------------
UI.ART = {
	classes = "Interface\\TargetingFrame\\UI-Classes-Circles",
	guild = "Interface\\Icons\\INV_Misc_GroupNeedMore",   -- the window's own portrait icon
	first = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1",
	reached = "Interface\\RaidFrame\\ReadyCheck-Ready",
	online = "Interface\\COMMON\\Indicator-Green",
	bar = "Interface\\TargetingFrame\\UI-StatusBar",
	unknown = "Interface\\Icons\\INV_Misc_QuestionMark",
}
UI.GREY = { 0.69, 0.69, 0.69 }     -- secondary text, readable on the striped and the hovered row
UI.QUIET = { 0.5, 0.5, 0.5 }       -- states that need no attention ("reached", "nobody yet")
UI.SKILL = { 0.1, 0.45, 0.95 }     -- every progress bar: skills and progress to a milestone

function UI.HasAtlas(name)
	return C_Texture and ns.Call(C_Texture.GetAtlasInfo, name) ~= nil or false
end

-- Puts class's round icon on tex: the classic circles file, else the client's class atlas, else hides it.
function UI.ClassIcon(tex, class)
	local c = type(class) == "string" and type(_G.CLASS_ICON_TCOORDS) == "table" and _G.CLASS_ICON_TCOORDS[class]
	if type(c) == "table" and #c == 4 then
		tex:SetTexture(UI.ART.classes)
		tex:SetTexCoord(c[1], c[2], c[3], c[4])
		tex:Show()
		return true
	end
	local atlas = type(class) == "string" and ("groupfinder-icon-class-" .. class:lower())
	if atlas and UI.HasAtlas(atlas) then
		tex:SetTexCoord(0, 1, 0, 1)
		tex:SetAtlas(atlas)
		tex:Show()
		return true
	end
	tex:Hide()
	return false
end

-- A square game icon (a profession's, the guild's), its rim trimmed.
function UI.Icon(tex, path)
	tex:SetTexture(path or UI.ART.unknown)
	tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	tex:Show()
end

function UI.NewIcon(parent, size, layer)
	local t = parent:CreateTexture(nil, layer or "ARTWORK")
	t:SetSize(size, size)
	return t
end

-- A thin progress bar (UI-StatusBar on a dark track), blue unless told otherwise. Value 0..1.
function UI.Bar(parent, w, h, color)
	local s = CreateFrame("StatusBar", nil, parent)
	s:SetSize(w, h or 5)
	s:SetStatusBarTexture(UI.ART.bar)
	local c = color or UI.SKILL
	s:SetStatusBarColor(c[1], c[2], c[3])
	s:SetMinMaxValues(0, 1)
	local bg = s:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(s)
	bg:SetColorTexture(0, 0, 0, 0.45)
	return s
end

-- A section head: a small grey uppercase label at x, y of anchor and a gold hairline after it up to
-- rightEdge (x of anchor). The rule hangs from the label alone, so it always sits on the label's line.
function UI.SectionHead(parent, anchor, text, x, y, rightEdge)
	local t = UI.Text(parent, "GameFontDisableSmall", "LEFT")
	t:SetText(text:upper())
	t:SetPoint("TOPLEFT", anchor, "TOPLEFT", x, y)
	t.rule = parent:CreateTexture(nil, "ARTWORK")
	t.rule:SetColorTexture(1, 0.82, 0, 0.25)
	t.rule:SetSize(math.max(1, rightEdge - x - t:GetStringWidth() - 6), 1)
	t.rule:SetPoint("LEFT", t, "RIGHT", 6, 0)
	return t
end

-- A framed box (the tooltip's border): sections, cells, summary strips.
function UI.Panel(parent)
	local ok, p = pcall(CreateFrame, "Frame", nil, parent, "BackdropTemplate")
	if not ok then p = CreateFrame("Frame", nil, parent) end
	UI.Box(p)
	return p
end

-- A row of chips that switch a view (News modes, Members' All / Online / Mains). The selected one
-- keeps the hover light and a gold border, the look the owner accepted on 0.3.3's profession chips.
-- modes: { { key, label } }; returns buttons by key and Select(key).
function UI.Chips(parent, modes, w, onPick)
	local chips = { buttons = {} }
	local prev
	for _, m in ipairs(modes) do
		local b = UI.Button(parent, m[2], w, function() onPick(m[1]) end)
		if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) end
		chips.buttons[m[1]] = b
		chips.first = chips.first or b
		prev = b
	end
	function chips.Select(key)
		for k, b in pairs(chips.buttons) do
			if k == key then b:LockHighlight(); UI.Box(b, 1, 0.82, 0) else b:UnlockHighlight(); UI.Box(b) end
		end
	end
	return chips
end

-- Column headers in gold with a hairline under them. cols: { { key, label, w, justify, sort } };
-- sort (optional): { get = fn() -> key, desc; set = fn(key) } makes them clickable with an arrow
-- on the sorted one. A label gets its column minus the arrow's room. Returns an object whose
-- Update() redraws the arrow and Relayout() places the columns again after their w changed
-- (w = 0 hides one). UI.headerSets lists them all (tests check every label fits).
local SORT_ARROW = "Interface\\Buttons\\UI-SortArrow"
UI.headerSets = {}
function UI.Headers(parent, anchor, x, y, cols, sort)
	local heads = { list = {}, cols = cols }
	for _, col in ipairs(cols) do
		local h = CreateFrame("Button", nil, parent)
		h:SetHeight(18)
		local sortable = sort and col.label and col.label ~= "" and col.sort ~= false
		local t = UI.Text(h, "GameFontNormalSmall", col.justify or "LEFT")
		t:SetPoint("LEFT", h, "LEFT", 4, 0)
		t:SetText(col.label or "")
		h.label, h.room = t, sortable and 15 or 6
		if sortable then
			h:SetHighlightTexture(HIGHLIGHT, "ADD")
			h.arrow = h:CreateTexture(nil, "ARTWORK")
			h.arrow:SetSize(9, 8)
			h.arrow:SetPoint("RIGHT", h, "RIGHT", -2, 0)
			h.arrow:SetTexture(SORT_ARROW)
			h:SetScript("OnClick", function()
				sort.set(col.key)
				UI.Sound("IG_MAINMENU_OPTION_CHECKBOX_ON")
				UI.Refresh()
			end)
		end
		h.key = col.key
		heads.list[#heads.list + 1] = h
	end
	function heads.Relayout()
		local left = x
		for i, h in ipairs(heads.list) do
			local w = cols[i].w
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", anchor, "TOPLEFT", left - 4, y)
			h:SetWidth(math.max(w, 1))
			h.label:SetWidth(math.max(w - h.room, 1))
			h:SetShown(w > 0)
			left = left + w
		end
	end
	heads.Relayout()
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.25)
	line:SetHeight(1)
	line:SetPoint("TOPLEFT", anchor, "TOPLEFT", x - 4, y - 18)
	line:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -30, y - 18)
	function heads.Update()
		if not sort then return end
		local key, desc = sort.get()
		for _, h in ipairs(heads.list) do
			if h.arrow then
				h.arrow:SetShown(h.key == key)
				if desc then h.arrow:SetTexCoord(0, 0.5625, 1, 0) else h.arrow:SetTexCoord(0, 0.5625, 0, 1) end
			end
		end
	end
	heads.Update()
	UI.headerSets[#UI.headerSets + 1] = heads
	return heads
end

-- The selectable options of a menu, submenus flattened in order.
function UI.Leaves(options, out)
	out = out or {}
	for _, o in ipairs(options) do
		if o.children then UI.Leaves(o.children, out) else out[#out + 1] = o end
	end
	return out
end

-- A context menu (MenuUtil) of radio options; without MenuUtil a click picks the next option.
-- options: { { value, label } or { label, children = options } (a submenu) }, current() -> value,
-- pick(value). nil value = "all".
function UI.Choose(owner, allLabel, options, current, pick)
	if MenuUtil and MenuUtil.CreateContextMenu then
		local function add(parent, o)
			if o.children then
				local sub = parent:CreateButton(o.label)
				for _, c in ipairs(o.children) do add(sub, c) end
			else
				parent:CreateRadio(o.label, function() return current() == o.value end, function() pick(o.value) end)
			end
		end
		MenuUtil.CreateContextMenu(owner, function(_, root)
			root:CreateRadio(allLabel, function() return current() == nil end, function() pick(nil) end)
			for _, o in ipairs(options) do add(root, o) end
		end)
		return
	end
	local leaves = UI.Leaves(options)
	local idx = 0
	for i, o in ipairs(leaves) do if o.value == current() then idx = i end end
	local nextOpt = leaves[idx + 1]
	pick(nextOpt and nextOpt.value or nil)
end

function UI.SearchBox(parent, name, width, onChange)
	local ok, box = pcall(CreateFrame, "EditBox", name, parent, "SearchBoxTemplate")
	if not ok then box = CreateFrame("EditBox", name, parent, "InputBoxTemplate") end
	box:SetSize(width, 20)
	box:SetAutoFocus(false)
	box:HookScript("OnTextChanged", function(self) onChange(self:GetText() or "") end)
	UI.linkBoxes[#UI.linkBoxes + 1] = box
	return box
end

-- Shift-clicking an item while one of our boxes has focus puts its link there.
local function hookLinks()
	local function insert(link)
		if type(link) ~= "string" then return end
		for _, box in ipairs(UI.linkBoxes) do
			if box:IsVisible() and box:HasFocus() then box:SetText(link) end
		end
	end
	if _G.ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", insert) end
	if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", insert) end
end

-- A virtualized list: n rows built once and refilled from data on scroll (FauxScrollFrame).
-- build(parent, i) -> row; fill(row, item). rowH: optional, UI.ROW_H by default.
UI.ZEBRA = 0.05
function UI.List(parent, name, n, build, fill, rowH)
	rowH = rowH or UI.ROW_H
	local list = { rows = {}, data = {}, n = n }
	local holder = CreateFrame("Frame", nil, parent)
	list.frame = holder
	local ok, scroll = pcall(CreateFrame, "ScrollFrame", name, holder, "FauxScrollFrameTemplate")
	if not (ok and _G.FauxScrollFrame_Update) then scroll = nil end
	local offset = 0
	if scroll then
		scroll:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
		scroll:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -26, 0)
		scroll:SetScript("OnVerticalScroll", function(self, value)
			FauxScrollFrame_OnVerticalScroll(self, value, rowH, function() list:Refresh() end)
		end)
	else
		holder:EnableMouseWheel(true)
		holder:SetScript("OnMouseWheel", function(_, delta)
			offset = math.max(0, math.min(offset - delta * 3, #list.data - n))
			list:Refresh()
		end)
	end
	for i = 1, n do
		local row = build(holder, i)
		row:SetHeight(rowH)
		-- zebra: every other row a shade lighter
		if i % 2 == 0 then
			local z = row:CreateTexture(nil, "BACKGROUND")
			z:SetAllPoints(row)
			z:SetColorTexture(1, 1, 1, UI.ZEBRA)
		end
		row:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -(i - 1) * rowH)
		row:SetPoint("RIGHT", holder, "RIGHT", scroll and -26 or 0, 0)
		list.rows[i] = row
	end
	function list:Refresh()
		local off = scroll and FauxScrollFrame_GetOffset(scroll) or offset
		for i = 1, n do
			local row, item = self.rows[i], self.data[off + i]
			row.item = item
			if item then fill(row, item); row:Show() else row:Hide() end
		end
		if scroll then FauxScrollFrame_Update(scroll, #self.data, n, rowH) end
	end
	-- reset = true goes back to the top (a new filter); otherwise the position is kept.
	function list:SetData(data, reset)
		self.data = data
		if reset then
			offset = 0
			if scroll then
				local bar = scroll.ScrollBar or _G[name .. "ScrollBar"]
				if bar then bar:SetValue(0) end
				if _G.FauxScrollFrame_SetOffset then FauxScrollFrame_SetOffset(scroll, 0) end
			end
		end
		self:Refresh()
	end
	return list
end

---------------------------------------------------------------------------
-- Window and tabs
---------------------------------------------------------------------------
function UI.AddPanel(key, label, build, refresh)
	panels[key] = { key = key, label = label, build = build, refresh = refresh }
	order[#order + 1] = key
end

local function createFrame()
	local ok, f = pcall(CreateFrame, "Frame", "CachetedadFrame", UIParent, "ButtonFrameTemplate")
	if not ok then f = CreateFrame("Frame", "CachetedadFrame", UIParent, "BasicFrameTemplateWithInset") end
	f:SetSize(W, H)
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
	if _G.ButtonFrameTemplate_HideButtonBar then ns.Call(ButtonFrameTemplate_HideButtonBar, f) end
	local title = L.TITLE .. (ns.guildName and (" - " .. ns.guildName) or "")
	if f.SetTitle then f:SetTitle(title) elseif f.TitleText then f.TitleText:SetText(title) end
	local icon = "Interface\\Icons\\INV_Misc_GroupNeedMore"
	if f.SetPortraitToAsset then ns.Call(f.SetPortraitToAsset, f, icon)
	else
		local p = f.portrait or (f.PortraitContainer and f.PortraitContainer.portrait)
		if p and _G.SetPortraitToTexture then ns.Call(SetPortraitToTexture, p, icon) end
	end
	-- The inset holds the lists; the strip above it holds the filters.
	local inset = f.Inset
	if not inset then
		inset = CreateFrame("Frame", nil, f)
		f.Inset = inset
	end
	inset:ClearAllPoints()
	inset:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -86)
	inset:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 26)
	f.footer = UI.Text(f, "GameFontDisableSmall", "LEFT", W - 24)
	f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 8)

	f.tabs = {}
	for i, key in ipairs(order) do
		local okTab, tab = pcall(CreateFrame, "Button", "CachetedadFrameTab" .. i, f, "PanelTabButtonTemplate")
		if not okTab then tab = CreateFrame("Button", "CachetedadFrameTab" .. i, f, "UIPanelButtonTemplate"); tab:SetSize(120, 22) end
		tab:SetID(i)
		tab:SetText(panels[key].label)
		if _G.PanelTemplates_TabResize then ns.Call(PanelTemplates_TabResize, tab, 0) end
		if i == 1 then tab:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 11, 2)
		else tab:SetPoint("TOPLEFT", f.tabs[i - 1], "TOPRIGHT", 1, 0) end
		tab:SetScript("OnClick", function(self)
			UI.Select(order[self:GetID()])
			UI.Sound("IG_CHARACTER_INFO_TAB")
		end)
		f.tabs[i] = tab
	end
	if _G.PanelTemplates_SetNumTabs then ns.Call(PanelTemplates_SetNumTabs, f, #order) end

	for _, key in ipairs(order) do
		local p = panels[key]
		p.frame = CreateFrame("Frame", nil, f)
		p.frame:SetAllPoints(f)
		p.frame:Hide()
		p.build(p.frame, f)
	end
	f:SetScript("OnShow", function()
		UI.Sound("IG_CHARACTER_INFO_OPEN")
		ns.Call(C_GuildInfo and C_GuildInfo.GuildRoster)
		UI.Refresh()
	end)
	f:SetScript("OnHide", function() UI.Sound("IG_CHARACTER_INFO_CLOSE") end)
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "CachetedadFrame") end
	hookLinks()
	f:Hide()
	return f
end

function UI.Select(key)
	if not panels[key] then return end
	current = key
	for i, k in ipairs(order) do
		if k == key then
			panels[k].frame:Show()
			if _G.PanelTemplates_SetTab then ns.Call(PanelTemplates_SetTab, frame, i) end
		else
			panels[k].frame:Hide()
		end
	end
	UI.Refresh()
end

function UI.Refresh()
	if not (frame and frame:IsShown() and current) then return end
	panels[current].refresh(panels[current].frame, frame)
end

function UI.Open(key)
	if not ns.guildKey then ns.Print(L.NO_GUILD); return end
	frame = frame or createFrame()
	frame:Show()
	UI.Select(key or current or order[1])
end

function UI.Toggle()
	if frame and frame:IsShown() then frame:Hide() else UI.Open() end
end

function UI.Frame() return frame end

local function refreshSoon()
	if frame and frame:IsShown() then ns.Debounce("ui", 0.3, UI.Refresh) end
end
ns.On("HMD_ROSTER", refreshSoon)
ns.On("HMD_RECORD", refreshSoon)

ns.commands[""] = function() UI.Toggle() end

---------------------------------------------------------------------------
-- Minimap button, next to the addon compartment entry (the .toc registers there). Minimap button
-- drawers (DaylightUI's, for one) collect named, shown, clickable Button children of Minimap that
-- carry the tracking-border ring, so this stays one. /kht minimap hides or shows it.
---------------------------------------------------------------------------
ns.On("HMD_READY", function()
	if UI.minimap or not _G.Minimap then return end
	local b = CreateFrame("Button", "CachetedadMinimapButton", Minimap)
	UI.minimap = b
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local icon = b:CreateTexture(nil, "BACKGROUND")
	icon:SetSize(20, 20)
	icon:SetPoint("TOPLEFT", b, "TOPLEFT", 7, -5)
	icon:SetTexture("Interface\\Icons\\INV_Misc_GroupNeedMore")
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	local function place()
		local a = math.rad(ns.db.settings.minimapAngle or 200)
		b:ClearAllPoints()
		b:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * 80, math.sin(a) * 80)
	end
	place()
	b:SetScript("OnClick", UI.Toggle)
	-- OnUpdate only while dragging.
	b:SetScript("OnDragStart", function(self)
		if self:GetParent() ~= Minimap then return end   -- a drawer took it: the drawer places it
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local s = Minimap:GetEffectiveScale()
			ns.db.settings.minimapAngle = math.deg(math.atan2(cy / s - my, cx / s - mx))
			place()
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText(L.TITLE)
		GameTooltip:AddLine(ns.VERSION, 0.6, 0.6, 0.6)
		GameTooltip:AddLine(L.WITH_ADDON:format(ns.Roster.Counts(ns.Roster.Rows()).addon), 1, 0.82, 0)
		GameTooltip:AddLine(L.TOOLTIP_CLICK, 1, 1, 1)
		GameTooltip:AddLine(L.TOOLTIP_HIDE, 0.6, 0.6, 0.6)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	b:SetShown(not ns.db.settings.minimapHidden)
end)

ns.commands.minimap = function()
	ns.db.settings.minimapHidden = (not ns.db.settings.minimapHidden) or nil
	if UI.minimap then UI.minimap:SetShown(not ns.db.settings.minimapHidden) end
end
