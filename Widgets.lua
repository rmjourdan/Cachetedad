-- Widget factory: every piece Cachetedad's panels are made of. A piece knows how to look (it asks
-- Theme for colours, fonts, art and sizes) and nothing about guilds or records: it is given texts,
-- icons and numbers, and calls back. Panels only place pieces and fill them with data.
-- Built on the client's own templates and art, as 0.3.x did: ButtonFrameTemplate, tab and search
-- box templates, FauxScrollFrame lists, the tooltip's floor and rim for boxes.
local _, ns = ...
local Theme = ns.Theme
local ART, SIZE = Theme.ART, Theme.SIZE
local F = {}
ns.Widgets = F

-- A frame with the backdrop mixin when the client has it (pcall: an unknown template errors).
local function framed(kind, name, parent)
	local ok, f = pcall(CreateFrame, kind, name, parent, "BackdropTemplate")
	if ok then return f end
	return CreateFrame(kind, name, parent)
end

---------------------------------------------------------------------------
-- Text and colour
---------------------------------------------------------------------------
-- A one-line font string in a font role ("data" unless told). width: fixed width.
function F.Text(parent, role, justify, width)
	local fs = parent:CreateFontString(nil, "ARTWORK")
	fs:SetFontObject(Theme.Font(role or "data"))
	if justify then fs:SetJustifyH(justify) end
	if width then fs:SetWidth(width) end
	fs:SetWordWrap(false)
	return fs
end

-- Text that wraps, centred under the top of `body`: the "nothing to show" message of a list.
function F.Empty(parent, body, width)
	local fs = F.Text(parent, "empty", "CENTER", width or 600)
	fs:SetWordWrap(true)
	fs:SetPoint("TOP", body, "TOP", 0, -60)
	return fs
end

-- Upper case for labels. The client's string.upper leaves UTF-8 letters alone, so the accented
-- Latin-1 letters (á é í ó ú ñ ü ...: bytes C3 A0-BE) get their capitals here (C3 80-9E).
function F.Caps(text)
	return (tostring(text):upper():gsub("\195([\160-\190])", function(c)
		if c == "\183" then return nil end   -- the division sign has no capital
		return "\195" .. string.char(c:byte() - 32)
	end))
end

-- Colours a font string by role.
function F.Tint(fs, role)
	fs:SetTextColor(Theme.RGB(role))
end

-- The unknown placeholder ("?"), in the quiet colour: nothing there needs attention.
function F.Unknown() return Theme.Paint(ns.L.UNKNOWN, "quiet") end

---------------------------------------------------------------------------
-- Boxes: the tooltip's floor and rim in one of Theme.SURFACES (plain, selected, first, quiet).
-- The look is registered once with Theme.OnRepaint; F.SetSurface switches it.
---------------------------------------------------------------------------
local function paintSurface(frame)
	if not frame.SetBackdropColor then return end
	local look = Theme.SURFACES[frame.surface] or Theme.SURFACES.plain
	frame:SetBackdropColor(Theme.RGBA(look[1]))
	frame:SetBackdropBorderColor(Theme.RGBA(look[2]))
end

function F.Surface(frame, look)
	if not frame.SetBackdrop then return frame end
	frame:SetBackdrop(Theme.BACKDROP)
	frame.surface = look or "plain"
	if not frame.surfacePainted then
		frame.surfacePainted = true
		Theme.OnRepaint(function() paintSurface(frame) end)
	else
		paintSurface(frame)
	end
	return frame
end

function F.SetSurface(frame, look)
	if frame.surface == look then return end
	frame.surface = look
	paintSurface(frame)
end

-- A framed box for sections, strips and cells.
function F.Box(parent, look)
	return F.Surface(framed("Frame", nil, parent), look)
end

-- A one-pixel line in the hairline colour.
function F.Rule(parent)
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetHeight(1)
	Theme.OnRepaint(function() line:SetColorTexture(Theme.RGBA("hairline")) end)
	return line
end

-- A small grey uppercase label at (x, y) of anchor, a hairline after it up to rightEdge.
-- The line hangs from the label alone, so it stays on the label's line.
function F.SectionHead(parent, anchor, text, x, y, rightEdge)
	local t = F.Text(parent, "caption", "LEFT")
	t:SetText(F.Caps(text))
	t:SetPoint("TOPLEFT", anchor, "TOPLEFT", x, y)
	t.rule = F.Rule(parent)
	t.rule:SetWidth(math.max(1, rightEdge - x - t:GetStringWidth() - SIZE.pad))
	t.rule:SetPoint("LEFT", t, "RIGHT", SIZE.pad, 0)
	return t
end

-- A small grey uppercase label set above a control (label over control, never beside it), flush
-- with its visible left edge (control.artLeft: how far its art reaches out of the frame).
-- F.labels lists them all (a test checks every one fits).
F.labels = {}
function F.LabelAbove(control, text, width)
	local t = F.Text(control:GetParent(), "caption", "LEFT", width or control:GetWidth())
	t:SetText(F.Caps(text))
	t:SetPoint("BOTTOMLEFT", control, "TOPLEFT", 1 - (control.artLeft or 0), SIZE.gapSmall)
	control.caption = t
	F.labels[#F.labels + 1] = t
	return t
end

---------------------------------------------------------------------------
-- Icons and bars
---------------------------------------------------------------------------
function F.NewIcon(parent, size, layer)
	local t = parent:CreateTexture(nil, layer or "ARTWORK")
	t:SetSize(size, size)
	return t
end

-- A square game icon, its rim cut away.
function F.Icon(tex, path)
	tex:SetTexture(path or ART.unknown)
	tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	tex:Show()
end

function F.HasAtlas(name)
	return C_Texture and ns.Call(C_Texture.GetAtlasInfo, name) ~= nil or false
end

-- A class's round icon: the classic circles file cut by the client's own coordinates, else the
-- client's class atlas when it has one, else hidden. Returns whether something is shown.
function F.ClassIcon(tex, class)
	local cut = type(class) == "string" and type(_G.CLASS_ICON_TCOORDS) == "table" and _G.CLASS_ICON_TCOORDS[class]
	if type(cut) == "table" and #cut == 4 then
		tex:SetTexture(ART.classes)
		tex:SetTexCoord(cut[1], cut[2], cut[3], cut[4])
		tex:Show()
		return true
	end
	local atlas = type(class) == "string" and ART.classAtlas:format(class:lower())
	if atlas and F.HasAtlas(atlas) then
		tex:SetTexCoord(0, 1, 0, 1)
		tex:SetAtlas(atlas)
		tex:Show()
		return true
	end
	tex:Hide()
	return false
end

-- An item icon in a thin rim tinted by the item's quality. :SetItem(texture, quality).
function F.ItemIcon(parent, size)
	local holder = framed("Frame", nil, parent)
	holder:SetSize(size, size)
	if holder.SetBackdrop then
		holder:SetBackdrop({ edgeFile = ART.boxRim, edgeSize = 8 })
	end
	holder.icon = F.NewIcon(holder, size - 4)
	holder.icon:SetPoint("CENTER", holder, "CENTER", 0, 0)
	function holder.SetItem(_, texture, quality, faded)
		F.Icon(holder.icon, texture)
		holder.icon:SetAlpha(faded and 0.5 or 1)
		if holder.SetBackdropBorderColor then
			local r, g, b = Theme.QualityRGB(quality)
			holder:SetBackdropBorderColor(r, g, b, quality and 1 or 0.4)
		end
	end
	return holder
end

-- A thin bar (the status bar file on a dark bed), the progress colour unless a role is given.
-- Values 0..1.
-- bed: the colour of the empty track ("barBed" unless told; a bar on a box's dark floor needs
-- a lighter one to show how much is left).
function F.Bar(parent, w, h, role, bed)
	local s = CreateFrame("StatusBar", nil, parent)
	s:SetSize(w, h or 5)
	s:SetStatusBarTexture(ART.bar)
	s:SetMinMaxValues(0, 1)
	s.role = role or "progress"
	s.bed = s:CreateTexture(nil, "BACKGROUND")
	s.bed:SetAllPoints(s)
	Theme.OnRepaint(function()
		s.bed:SetColorTexture(Theme.RGBA(bed or "barBed"))
		if not s.custom then s:SetStatusBarColor(Theme.RGB(s.role)) end
	end)
	return s
end

-- Paints a bar in a role, or in an explicit r, g, b (a class colour) when given.
function F.SetBarColor(bar, role, r, g, b)
	bar.custom = r ~= nil
	if r then bar:SetStatusBarColor(r, g, b) else bar.role = role; bar:SetStatusBarColor(Theme.RGB(role)) end
end

---------------------------------------------------------------------------
-- Buttons. Hover steps the surface up, pressed moves the label 1 px, disabled greys the label; a
-- selected one gets the quest-log light and the accent rim. The gold is only ever on what is
-- selected: hover is a neutral wash (DESIGN: the accent marks only what is selected).
---------------------------------------------------------------------------
local function fill(t, f, inset)
	t:SetPoint("TOPLEFT", f, "TOPLEFT", inset or 0, -(inset or 0))
	t:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -(inset or 0), inset or 0)
	return t
end

-- The hover step of a button, row or column head: a HIGHLIGHT-layer wash the client shows under
-- the mouse. inset keeps it inside a box's rim.
function F.Hover(f, inset)
	local t = fill(f:CreateTexture(nil, "HIGHLIGHT"), f, inset)
	Theme.OnRepaint(function() t:SetColorTexture(Theme.RGBA("hover")) end)
	f.hover = t
	return t
end

-- The selected light, on or off: the open profession, the chosen mode of a switch.
function F.Lit(f, on, inset)
	if not f.lit then
		if not on then return end
		f.lit = fill(f:CreateTexture(nil, "OVERLAY"), f, inset)
		f.lit:SetTexture(ART.lit)
		f.lit:SetBlendMode("ADD")
	end
	f.lit:SetShown(on and true or false)
end

function F.Button(parent, label, w, onClick, h)
	local b = F.Surface(framed("Button", nil, parent))
	b:SetSize(w, h or SIZE.control)
	b:SetNormalFontObject(Theme.Font("label"))
	b:SetHighlightFontObject(Theme.Font("data"))
	b:SetDisabledFontObject(Theme.Font("caption"))
	if b.SetPushedTextOffset then b:SetPushedTextOffset(1, -1) end
	F.Hover(b, 3)
	b:SetText(label)
	b:SetScript("OnClick", function(self) onClick(self) end)
	return b
end

-- Selected: the light and the accent rim; not selected: back to plain.
function F.Select(b, on)
	F.Lit(b, on, 3)
	F.SetSurface(b, on and "selected" or "plain")
end

-- A button that stays on or off (Online only, Show hidden). :SetOn(bool) paints it.
function F.Toggle(parent, label, w, onClick)
	local b = F.Button(parent, label, w, onClick)
	function b.SetOn(_, on) F.Select(b, on and true or false) end
	return b
end

-- A button that opens a menu (F.Choose): the label on the left, a down arrow on the right.
function F.Dropdown(parent, label, w, onClick)
	local b = F.Button(parent, label, w, onClick)
	local arrow = F.NewIcon(b, 16)
	arrow:SetPoint("RIGHT", b, "RIGHT", -3, 0)
	arrow:SetTexture(ART.menuArrow)
	local fs = b.GetFontString and b:GetFontString()
	if fs then
		fs:ClearAllPoints()
		fs:SetPoint("LEFT", b, "LEFT", 8, 0)
		fs:SetPoint("RIGHT", arrow, "LEFT", -SIZE.gapSmall, 0)
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
	end
	return b
end

-- A row of selectors that switch a view. modes: { { key, label } }. Returns { buttons by key,
-- first, Select(key) }.
function F.Chips(parent, modes, w, onPick)
	local chips = { buttons = {} }
	local prev
	for _, m in ipairs(modes) do
		local b = F.Button(parent, m[2], w, function() onPick(m[1]) end)
		if prev then b:SetPoint("LEFT", prev, "RIGHT", SIZE.gap, 0) end
		chips.buttons[m[1]] = b
		chips.first = chips.first or b
		prev = b
	end
	function chips.Select(key)
		for k, b in pairs(chips.buttons) do F.Select(b, k == key) end
	end
	return chips
end

-- A tall selector with an icon, a label and a value on its top line and a bar under them (a
-- profession with its skill). :SetData(icon, label, value, fraction).
function F.MeterChip(parent, w, onClick)
	local b = F.Button(parent, "", w, onClick, SIZE.tallControl)
	b.icon = F.NewIcon(b, SIZE.stripIcon)
	b.icon:SetPoint("LEFT", b, "LEFT", SIZE.pad, 0)
	b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local textX = SIZE.pad + SIZE.stripIcon + SIZE.gap
	b.value = F.Text(b, "data", "RIGHT", 52)
	b.value:SetPoint("TOPRIGHT", b, "TOPRIGHT", -8, -4)
	b.label = F.Text(b, "label", "LEFT", w - textX - 8 - 52 - SIZE.gap)
	b.label:SetPoint("TOPLEFT", b, "TOPLEFT", textX, -4)
	b.bar = F.Bar(b, 10, 3)
	b.bar:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", textX, 5)
	b.bar:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -8, 5)
	function b.SetData(_, icon, label, value, fraction)
		b.icon:SetTexture(icon or ART.unknown)
		b.label:SetText(label or "")
		b.value:SetText(value or "")
		b.bar:SetValue(fraction or 0)
	end
	return b
end

---------------------------------------------------------------------------
-- Menus
---------------------------------------------------------------------------
-- The pickable options of a menu, submenus flattened in order.
function F.Leaves(options, out)
	out = out or {}
	for _, o in ipairs(options) do
		if o.children then F.Leaves(o.children, out) else out[#out + 1] = o end
	end
	return out
end

-- A context menu (MenuUtil) of radio options; without MenuUtil a click moves to the next option.
-- options: { { value, label } or { label, children = options } }; current() -> value; pick(value).
-- nil value = all.
function F.Choose(owner, allLabel, options, current, pick)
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
	local leaves, at = F.Leaves(options), 0
	for i, o in ipairs(leaves) do if o.value == current() then at = i end end
	local following = leaves[at + 1]
	pick(following and following.value or nil)
end

---------------------------------------------------------------------------
-- Search box. Shift-clicking an item while one of these has focus puts its link in it.
---------------------------------------------------------------------------
F.linkBoxes = {}

function F.SearchBox(parent, name, width, hint, onChange)
	local ok, box = pcall(CreateFrame, "EditBox", name, parent, "SearchBoxTemplate")
	if not ok then box = CreateFrame("EditBox", name, parent, "InputBoxTemplate") end
	box:SetSize(width, SIZE.control)
	box.artLeft = 5   -- both templates draw their left cap 5 px out of the frame: labels start there
	box:SetAutoFocus(false)
	if hint and box.Instructions then box.Instructions:SetText(hint) end
	box:HookScript("OnTextChanged", function(self) onChange(self:GetText() or "") end)
	F.linkBoxes[#F.linkBoxes + 1] = box
	return box
end

local linksHooked = false
function F.HookLinks()
	if linksHooked then return end
	linksHooked = true
	local function insert(link)
		if type(link) ~= "string" then return end
		for _, box in ipairs(F.linkBoxes) do
			if box:IsVisible() and box:HasFocus() then box:SetText(link) end
		end
	end
	if _G.ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", insert) end
	if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", insert) end
end

-- Text to copy (Ctrl+C): a box holding a scrolling multi-line edit box w wide. Clicking in it
-- selects everything; typing never changes it. :SetCopyText(text) shows text.
function F.CopyBox(parent, name, w)
	local box = F.Box(parent)
	local ok, scroll = pcall(CreateFrame, "ScrollFrame", name, box, "UIPanelScrollFrameTemplate")
	if not ok then scroll = CreateFrame("ScrollFrame", name, box) end
	scroll:SetPoint("TOPLEFT", box, "TOPLEFT", SIZE.pad, -SIZE.pad)
	scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -(SIZE.pad + 20), SIZE.pad)
	local edit = CreateFrame("EditBox", nil, scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetFontObject(Theme.Font("data"))
	edit:SetWidth(w - 2 * SIZE.pad - 20)
	scroll:SetScrollChild(edit)
	edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	edit:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	edit:SetScript("OnTextChanged", function(self, typed)
		if typed then self:SetText(box.text or ""); self:HighlightText() end
	end)
	box.edit, box.scroll = edit, scroll
	function box.SetCopyText(_, text)
		box.text = text
		edit:SetText(text)
		edit:SetCursorPosition(0)
	end
	return box
end

---------------------------------------------------------------------------
-- Tooltips: lines in a role's colour.
---------------------------------------------------------------------------
function F.Tip(owner, anchor)
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	return GameTooltip
end

function F.TipLine(text, role, wrap)
	local r, g, b = Theme.RGB(role or "text")
	GameTooltip:AddLine(text, r, g, b, wrap and true or false)
end

function F.TipPair(left, right, leftRole, rightRole)
	local r, g, b = Theme.RGB(leftRole or "text")
	local r2, g2, b2 = Theme.RGB(rightRole or "text")
	GameTooltip:AddDoubleLine(left, right, r, g, b, r2, g2, b2)
end

function F.TipHide() GameTooltip:Hide() end

-- A tooltip on hover: fill(frame) adds its lines and returns false to show nothing.
function F.HoverTip(frame, fill, anchor)
	frame:EnableMouse(true)
	frame:SetScript("OnEnter", function(self)
		F.Tip(self, anchor)
		if fill(self) == false then GameTooltip:Hide(); return end
		GameTooltip:Show()
	end)
	frame:SetScript("OnLeave", F.TipHide)
end

---------------------------------------------------------------------------
-- Column heads: gold labels over a hairline. cols: { { key, label, w, justify, sort } }; sort
-- (optional): { get = fn() -> key, desc; set = fn(key) } makes the labels clickable with an arrow
-- on the sorted one. Update() redraws the arrow, Relayout() places the columns again after a w
-- changed (w = 0 hides one). F.headerSets lists every set (a test checks every label fits).
---------------------------------------------------------------------------
F.headerSets = {}

function F.Headers(parent, anchor, x, y, cols, sort)
	local heads = { list = {}, cols = cols }
	for _, col in ipairs(cols) do
		local h = CreateFrame("Button", nil, parent)
		h:SetHeight(SIZE.head)
		local clickable = sort and col.label and col.label ~= "" and col.sort ~= false
		local t = F.Text(h, "label", col.justify or "LEFT")
		t:SetPoint("LEFT", h, "LEFT", SIZE.gap, 0)
		t:SetText(col.label or "")
		h.label, h.room = t, clickable and 15 or 6
		if clickable then
			F.Hover(h)
			h.arrow = h:CreateTexture(nil, "ARTWORK")
			h.arrow:SetSize(9, 8)
			h.arrow:SetPoint("RIGHT", h, "RIGHT", -SIZE.gapSmall, 0)
			h.arrow:SetTexture(ART.sortArrow)
			h:SetScript("OnClick", function() sort.set(col.key) end)
		end
		h.key = col.key
		heads.list[#heads.list + 1] = h
	end
	function heads.Relayout()
		local left = x
		for i, h in ipairs(heads.list) do
			local w = cols[i].w
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", anchor, "TOPLEFT", left - SIZE.gap, y)
			h:SetWidth(math.max(w, 1))
			h.label:SetWidth(math.max(w - h.room, 1))
			h:SetShown(w > 0)
			left = left + w
		end
	end
	heads.Relayout()
	local line = F.Rule(parent)
	line:SetPoint("TOPLEFT", anchor, "TOPLEFT", x - SIZE.gap, y - SIZE.head)
	line:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -30, y - SIZE.head)
	function heads.Update()
		if not sort then return end
		local key, desc = sort.get()
		for _, h in ipairs(heads.list) do
			if h.arrow then
				h.arrow:SetShown(h.key == key)
				h.arrow:SetTexCoord(0, 0.5625, desc and 1 or 0, desc and 0 or 1)
			end
		end
	end
	heads.Update()
	F.headerSets[#F.headerSets + 1] = heads
	return heads
end

---------------------------------------------------------------------------
-- Rows. A row is a button with the hover step; cells are placed by the panel. Group rows add a
-- plus / minus toggle and a gold head.
---------------------------------------------------------------------------
function F.Row(parent, rightClick)
	local row = CreateFrame("Button", nil, parent)
	if rightClick then row:RegisterForClicks("LeftButtonUp", "RightButtonUp") else row:RegisterForClicks("LeftButtonUp") end
	F.Hover(row)
	return row
end

-- A cell: a font string at x of the row, w wide.
function F.Cell(row, role, justify, x, w)
	local t = F.Text(row, role, justify or "LEFT", w)
	t:SetPoint("LEFT", row, "LEFT", x, 0)
	return t
end

-- An icon at x of the row, centred on it.
function F.RowIcon(row, size, x)
	local t = F.NewIcon(row, size)
	t:SetPoint("LEFT", row, "LEFT", x, 0)
	return t
end

-- Adds a group head to a row: row.toggle (plus / minus) and row.head (gold text). A group row has
-- one look on every tab: no band behind it, the count after the label in the same colour.
function F.GroupParts(row, headWidth)
	row.toggle = F.NewIcon(row, 14)
	row.head = F.Text(row, "head", "LEFT", headWidth)
	row.head:SetPoint("LEFT", row.toggle, "RIGHT", SIZE.pad, 0)
end

-- Shows (or hides) the group parts: open / closed toggle at x, "label (count)".
function F.ShowGroup(row, on, open, label, count, x)
	row.toggle:SetShown(on)
	row.head:SetShown(on)
	if not on then return end
	row.toggle:ClearAllPoints()
	row.toggle:SetPoint("LEFT", row, "LEFT", x, 0)
	row.toggle:SetTexture(open and ART.groupOpen or ART.groupClosed)
	row.head:SetText(("%s (%d)"):format(label, count))
end

---------------------------------------------------------------------------
-- A virtualized list: n rows made once and refilled from data on scroll (FauxScrollFrame, whose
-- scroll bar it shows; the mouse wheel alone without it). build(holder, i) -> row. fill: one
-- function, or a table of renderers by item.kind (default: fill.row). rowH: SIZE.row unless told.
---------------------------------------------------------------------------
function F.List(parent, name, n, build, fill, rowH)
	rowH = rowH or SIZE.row
	local list = { rows = {}, data = {}, n = n }
	local holder = CreateFrame("Frame", nil, parent)
	list.frame = holder
	local ok, scroll = pcall(CreateFrame, "ScrollFrame", name, holder, "FauxScrollFrameTemplate")
	if not (ok and _G.FauxScrollFrame_Update) then scroll = nil end
	local top = 0
	local barRoom = scroll and 26 or 0
	if scroll then
		scroll:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
		scroll:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -barRoom, 0)
		scroll:SetScript("OnVerticalScroll", function(self, value)
			FauxScrollFrame_OnVerticalScroll(self, value, rowH, function() list:Refresh() end)
		end)
	else
		holder:EnableMouseWheel(true)
		holder:SetScript("OnMouseWheel", function(_, delta)
			top = math.max(0, math.min(top - delta * 3, #list.data - n))
			list:Refresh()
		end)
	end
	for i = 1, n do
		local row = build(holder, i)
		row:SetHeight(rowH)
		if i % 2 == 0 then
			local stripe = row:CreateTexture(nil, "BACKGROUND")
			stripe:SetAllPoints(row)
			Theme.OnRepaint(function() stripe:SetColorTexture(Theme.RGBA("stripe")) end)
		end
		row:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -(i - 1) * rowH)
		row:SetPoint("RIGHT", holder, "RIGHT", -barRoom, 0)
		list.rows[i] = row
	end
	local function render(row, item)
		if type(fill) == "function" then return fill(row, item) end
		local r = fill[item.kind] or fill.row
		return r(row, item)
	end
	function list:Refresh()
		local off = scroll and FauxScrollFrame_GetOffset(scroll) or top
		for i = 1, n do
			local row, item = self.rows[i], self.data[off + i]
			row.item = item
			if item then render(row, item); row:Show() else row:Hide() end
		end
		if scroll then FauxScrollFrame_Update(scroll, #self.data, n, rowH) end
	end
	-- reset = true goes back to the top (a new filter); otherwise the position is kept.
	function list:SetData(data, reset)
		self.data = data
		if reset then
			top = 0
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

-- How many rows of rowH fit in height.
function F.RowsIn(height, rowH) return math.floor(height / (rowH or SIZE.row)) end

---------------------------------------------------------------------------
-- The window: one frame (ButtonFrameTemplate: portrait, title, close button, inset; else the basic
-- template), everything inside it. .Inset is the body every list lives in, .strip the filter strip
-- above the body (one or two lines, F.StripLines), .footer the line under the body. place: a
-- table that keeps the position (point, relative point, x, y) between sessions.
---------------------------------------------------------------------------
function F.Window(name, title, portrait, place)
	local ok, f = pcall(CreateFrame, "Frame", name, UIParent, "ButtonFrameTemplate")
	if not ok then f = CreateFrame("Frame", name, UIParent, "BasicFrameTemplateWithInset") end
	f:SetSize(SIZE.windowW, SIZE.windowH)
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	local function restore()
		f:ClearAllPoints()
		if place and type(place.point) == "string" and type(place.x) == "number" and type(place.y) == "number" then
			f:SetPoint(place.point, UIParent, type(place.relative) == "string" and place.relative or place.point, place.x, place.y)
		else
			f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
		end
	end
	restore()
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relative, x, y = self:GetPoint(1)
		if place and point and x and y then
			place.point, place.relative, place.x, place.y = point, relative or point, math.floor(x + 0.5), math.floor(y + 0.5)
		end
	end)
	if _G.ButtonFrameTemplate_HideButtonBar then ns.Call(ButtonFrameTemplate_HideButtonBar, f) end
	F.Title(f, title)
	F.Portrait(f, portrait)
	F.CloseButton(f)
	local body = f.Inset
	if not body then
		body = CreateFrame("Frame", nil, f)
		f.Inset = body
	end
	f.strip = CreateFrame("Frame", nil, f)
	f.strip:SetPoint("TOPLEFT", f, "TOPLEFT", SIZE.stripLeft, SIZE.stripTop)
	f.strip:SetPoint("TOPRIGHT", f, "TOPRIGHT", SIZE.stripRight, SIZE.stripTop)
	F.StripLines(f, 2)
	f.footer = F.Text(f, "caption", "LEFT", SIZE.windowW - 2 * SIZE.footerX)
	f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", SIZE.footerX, SIZE.footerY)
	return f
end

-- The body's top under a strip of n lines (1 or 2): the strip is as tall as the controls it
-- holds, then one pad (DESIGN: fixed vertical rhythm). F.BodyTop(2) == SIZE.bodyTop.
function F.BodyTop(lines)
	return SIZE.stripTop - (lines - 1) * SIZE.line - SIZE.labelRow - SIZE.control - SIZE.pad
end

-- How many strip lines the shown panel uses: the body moves up under them.
function F.StripLines(f, lines)
	if f.stripLines == lines then return end
	f.stripLines = lines
	local top = F.BodyTop(lines)
	f.Inset:ClearAllPoints()
	f.Inset:SetPoint("TOPLEFT", f, "TOPLEFT", SIZE.bodyLeft, top)
	f.Inset:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", SIZE.bodyRight, SIZE.bodyBottom)
	f.strip:SetHeight(SIZE.stripTop - top)
end

-- Puts a control on line 1 or 2 of the window's strip (under that line's label row), x from its
-- left edge (or, with fromRight, x from its right edge).
function F.InStrip(control, strip, line, x, fromRight)
	control:ClearAllPoints()
	local y = -(line - 1) * SIZE.line - SIZE.labelRow
	if fromRight then control:SetPoint("TOPRIGHT", strip, "TOPRIGHT", -x, y)
	else control:SetPoint("TOPLEFT", strip, "TOPLEFT", x, y) end
	return control
end

-- Puts a line of text on line 1 or 2 of the strip, centred on that line's controls.
function F.InStripText(fs, strip, line, x)
	fs:ClearAllPoints()
	fs:SetPoint("TOPLEFT", strip, "TOPLEFT", x, -(line - 1) * SIZE.line - SIZE.labelRow - 5)
	return fs
end

function F.Title(f, text)
	if f.SetTitle then f:SetTitle(text)
	elseif f.TitleText then f.TitleText:SetText(text)
	else
		f.TitleText = F.Text(f, "label", "CENTER")
		f.TitleText:SetPoint("TOP", f, "TOP", 0, -5)
		f.TitleText:SetText(text)
	end
end

function F.Portrait(f, icon)
	if f.SetPortraitToAsset then ns.Call(f.SetPortraitToAsset, f, icon); return end
	local p = f.portrait or (f.PortraitContainer and f.PortraitContainer.portrait)
	if p and _G.SetPortraitToTexture then ns.Call(SetPortraitToTexture, p, icon) end
end

-- The template's close button, or the client's panel close button when the template has none.
function F.CloseButton(f)
	if f.CloseButton then return f.CloseButton end
	local ok, b = pcall(CreateFrame, "Button", nil, f, "UIPanelCloseButton")
	if not ok then return nil end
	b:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
	f.CloseButton = b
	return b
end

-- Bottom tabs (the client's panel tabs, named <window name>Tab<i>). labels in order; onPick(i).
function F.Tabs(f, labels, onPick)
	local tabs = {}
	for i, label in ipairs(labels) do
		local tabName = f:GetName() .. "Tab" .. i
		local ok, tab = pcall(CreateFrame, "Button", tabName, f, "PanelTabButtonTemplate")
		if not ok then
			tab = CreateFrame("Button", tabName, f, "UIPanelButtonTemplate")
			tab:SetSize(120, 22)
		end
		tab:SetID(i)
		tab:SetText(label)
		if _G.PanelTemplates_TabResize then ns.Call(PanelTemplates_TabResize, tab, 0) end
		if i == 1 then tab:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 11, 2)
		else tab:SetPoint("TOPLEFT", tabs[i - 1], "TOPRIGHT", 1, 0) end
		tab:SetScript("OnClick", function(self) onPick(self:GetID()) end)
		tabs[i] = tab
	end
	if _G.PanelTemplates_SetNumTabs then ns.Call(PanelTemplates_SetNumTabs, f, #labels) end
	return tabs
end

function F.SelectTab(f, i)
	if _G.PanelTemplates_SetTab then ns.Call(PanelTemplates_SetTab, f, i) end
end

---------------------------------------------------------------------------
-- The minimap button: the client's round background and tracking ring around an icon, riding the
-- minimap's rim at an angle kept in place.angle (degrees); dragging moves it while its parent is
-- still the minimap (a minimap button drawer that took it places it itself). onEnter(self) fills
-- its tooltip.
-- The rim follows the minimap's own size (clients and UI addons resize it) and, when an addon
-- squares it, its shape (GetMinimapShape: "SQUARE"); the centre sits a few pixels past the edge,
-- as the other addons' buttons do.
-- ponytail: only ROUND and SQUARE; mixed shapes (CORNER-*, SIDE-*) ride the circle, and a shape
-- switch with no resize shows at the next drag or reload.
---------------------------------------------------------------------------
local RIM_OUT = 5

function F.MinimapButton(name, icon, place, onClick, onEnter)
	local b = CreateFrame("Button", name, Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture(ART.ringHover)
	local back = b:CreateTexture(nil, "BACKGROUND")
	back:SetSize(20, 20)
	back:SetPoint("TOPLEFT", b, "TOPLEFT", 7, -5)
	back:SetTexture(ART.ringFace)
	local face = b:CreateTexture(nil, "ARTWORK")
	face:SetSize(17, 17)
	face:SetPoint("CENTER", back, "CENTER", 0, 0)
	face:SetTexture(icon)
	face:SetTexCoord(0.08, 0.92, 0.08, 0.92)   -- the icon's square frame stays under the ring
	local ring = b:CreateTexture(nil, "OVERLAY")
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
	ring:SetTexture(ART.ringRim)
	-- half the minimap's width and height; the last usable ones (the classic 140 px at first)
	-- when the client hands back a secret or no size
	local halfW, halfH = 70, 70
	local function onEdge()
		local w, h = Minimap:GetWidth(), Minimap:GetHeight()
		if not (ns.IsSecret(w) or ns.IsSecret(h)) and type(w) == "number" and type(h) == "number" and w > 0 and h > 0 then
			halfW, halfH = w / 2, h / 2
		end
		local rad = math.rad(place.angle() or 200)
		local dx, dy = math.cos(rad), math.sin(rad)
		-- on a square, stretch the direction until its larger part reaches the side
		local square = type(GetMinimapShape) == "function" and GetMinimapShape() == "SQUARE"
		local stretch = square and 1 / math.max(math.abs(dx), math.abs(dy)) or 1
		b:ClearAllPoints()
		b:SetPoint("CENTER", Minimap, "CENTER", (halfW + RIM_OUT) * dx * stretch, (halfH + RIM_OUT) * dy * stretch)
	end
	Minimap:HookScript("OnSizeChanged", function()
		if b:GetParent() == Minimap then onEdge() end
	end)
	onEdge()
	b:SetScript("OnClick", onClick)
	b:SetScript("OnDragStart", function(self)
		if self:GetParent() ~= Minimap then return end
		-- follows the cursor only while dragged
		self:SetScript("OnUpdate", function()
			local cx, cy = GetCursorPosition()
			local mx, my = Minimap:GetCenter()
			local scale = Minimap:GetEffectiveScale()
			place.setAngle(math.deg(math.atan2(cy / scale - my, cx / scale - mx)))
			onEdge()
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnEnter", function(self)
		F.Tip(self, "ANCHOR_LEFT")
		onEnter(self)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", F.TipHide)
	return b
end
