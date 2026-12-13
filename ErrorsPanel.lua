-- Error list (/kht errors): this player's own Cachetedad errors and the summaries guildmates'
-- clients sent, newest first (when · who · version · where · times · message), and under them the
-- full text of the chosen one in a box to copy. A window of its own, so it opens without a guild
-- and leaves the main window's tabs alone. Data from Errors.lua; composition only: pieces from
-- Widgets.lua, colours and art from Theme.lua.
local _, ns = ...
local L = ns.L
local UI, F, Theme, E = ns.UI, ns.Widgets, ns.Theme, ns.Errors
local ART, SIZE = Theme.ART, Theme.SIZE

local ROWS = 9
local COLS = {
	{ key = "when", label = L.ERR_COL_WHEN, w = 86 },
	{ key = "who", label = L.ERR_COL_WHO, w = 110, role = "label" },
	{ key = "ver", label = L.ERR_COL_VERSION, w = 92 },
	{ key = "where", label = L.ERR_COL_WHERE, w = 150 },
	{ key = "count", label = L.ERR_COL_COUNT, w = 52 },
	{ key = "msg", label = L.ERR_COL_MESSAGE, w = 250 },
}
local frame, list, copy, toggle, counts, empty, selected
local drawing = false

-- What any entry can say even when its full text cannot be built: version, place, message.
local function plain(e)
	return table.concat({ L.ERR_COPY_HEAD:format(tostring(e.v)), L.ERR_COPY_WHERE:format(tostring(e.f) .. ":" .. tostring(e.l)),
		L.ERR_COPY_MESSAGE:format(tostring(e.m)) }, "\n")
end

local function draw()
	local rows, newest = E.Rows()
	local mine = 0
	for _, r in ipairs(rows) do
		r.newest = newest
		if r.own then mine = mine + 1 end
	end
	local found
	for _, r in ipairs(rows) do if r.entry == selected then found = r end end
	found = found or rows[1]
	selected = found and found.entry
	list:SetData(rows)
	counts:SetText(L.ERR_COUNTS:format(mine, #rows - mine))
	empty:SetShown(#rows == 0)
	if not found then copy:SetCopyText(L.ERR_NONE)
	else copy:SetCopyText(ns.Call(found.own and E.CopyText or E.PeerText, found.entry) or plain(found.entry)) end
	toggle:SetOn(E.NoticesOn())
end

-- An error while drawing is recorded like any other, but never schedules another refresh: the
-- capture's E.OnChange waits while this runs (a failing refresh would otherwise loop on a timer).
local function refresh()
	if drawing or not frame or not frame:IsShown() then return end
	drawing = true
	ns.Protect(draw)
	drawing = false
end

local function buildRow(parent)
	local row = F.Row(parent)
	local x = SIZE.pad
	for _, c in ipairs(COLS) do
		row[c.key] = F.Cell(row, c.role or "data", "LEFT", x, c.w - SIZE.pad)
		x = x + c.w
	end
	row:SetScript("OnClick", function(clicked)
		if clicked.item then selected = clicked.item.entry; refresh() end
	end)
	-- the message is cut to its column: the tooltip has all of it
	F.HoverTip(row, function(self)
		local it = self.item
		if not it then return false end
		F.TipLine(it.f .. ":" .. it.l, "accent")
		F.TipLine(it.m, "text", true)
		if it.old then F.TipLine(L.ERR_OLD_TIP:format(it.newest or "?"), "warn", true) end
	end)
	return row
end

local function fillRow(row, it)
	row.when:SetText(date and date("%m-%d %H:%M", it.at) or "")
	row.who:SetText(UI.NameOf(it.who or "?"))
	row.ver:SetText(it.old and (it.v .. " " .. Theme.Paint(L.ERR_OLD, "warn")) or it.v)
	row.where:SetText(it.f .. ":" .. it.l)
	row.count:SetText(it.n)
	row.msg:SetText(it.m)
	F.Lit(row, it.entry == selected)
end

local function create()
	ns.db.settings.errorsWindow = ns.db.settings.errorsWindow or {}
	frame = F.Window("CachetedadErrorsFrame", L.ERR_TITLE, ART.errors, ns.db.settings.errorsWindow)
	F.StripLines(frame, 1)
	local strip, body = frame.strip, frame.Inset
	counts = F.Text(frame, "caption", "LEFT", 400)
	F.InStripText(counts, strip, 1, 0)
	toggle = F.Toggle(frame, L.ERR_NOTICES, 190, function()
		ns.db.settings.errNotices = not E.NoticesOn()
		refresh()
	end)
	F.InStrip(toggle, strip, 1, 0, true)
	F.LabelAbove(toggle, L.ERR_NOTICES_LABEL)
	F.HoverTip(toggle, function() F.TipLine(L.ERR_NOTICES_TIP, "text", true) end)

	F.Headers(frame, body, SIZE.gap + SIZE.pad, -4, COLS)
	list = F.List(frame, "CachetedadErrorsList", ROWS, buildRow, fillRow)
	list.frame:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.gap, SIZE.listTop)
	list.frame:SetPoint("RIGHT", body, "RIGHT", -SIZE.gap, 0)
	list.frame:SetHeight(ROWS * SIZE.row)
	empty = F.Empty(frame, body)
	empty:SetText(L.ERR_NONE)

	local top = SIZE.listTop - ROWS * SIZE.row - SIZE.pad
	local width = SIZE.windowW + SIZE.bodyRight - SIZE.bodyLeft - 2 * SIZE.gap
	F.SectionHead(frame, body, L.ERR_FULL, SIZE.pad, top, width)
	copy = F.CopyBox(frame, "CachetedadErrorsCopy", width)
	copy:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.gap, top - SIZE.labelRow - SIZE.gap)
	copy:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SIZE.gap, SIZE.gap)
	frame.footer:SetText(L.ERR_FOOTER)
	frame:SetScript("OnShow", refresh)
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "CachetedadErrorsFrame") end
	UI.errors = { frame = frame, list = list, copy = copy, toggle = toggle, counts = counts, empty = empty }
	frame:Hide()
end

E.OnChange = function()
	if not drawing and frame and frame:IsShown() then ns.Debounce("errors", 0.3, refresh) end
end

local function open()
	if not frame then create() end
	frame:Show()
	refresh()
end

-- /kht errors: the list; /kht errors test: a deliberate error to check it all in game.
ns.commands.errors = function(rest)
	if (rest or ""):lower() == "test" then E.Test() else open() end
end
ns.commands.errores = ns.commands.errors
