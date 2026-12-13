-- UI: the window (Widgets.Window: one frame, the body inset from it, the filter strip, the footer,
-- bottom tabs), built on first open from the panels that registered with UI.AddPanel, plus the
-- small lookups every panel shares. Each panel lives in its own file after this one.
local _, ns = ...
local L = ns.L
local UI = {}
ns.UI = UI

local panels, order = {}, {}
local frame, current

---------------------------------------------------------------------------
-- Small helpers shared by the panels
---------------------------------------------------------------------------
function UI.Ago(seconds)
	if type(seconds) ~= "number" then return "" end
	if seconds < 3600 then return L.AGO_MIN:format(math.max(1, math.floor(seconds / 60))) end
	if seconds < 86400 then return L.AGO_HOURS:format(math.floor(seconds / 3600)) end
	if seconds < 86400 * 60 then return L.AGO_DAYS:format(math.floor(seconds / 86400)) end
	return L.AGO_MONTHS:format(math.floor(seconds / (86400 * 30)))
end

-- A member's first name from their record, the roster or their key.
function UI.NameOf(key)
	local g = ns.GuildDB()
	local p = g and g.recs.p[key]
	local display = p and type(p.d) == "table" and p.d.n
	if not display then
		for _, m in ipairs(ns.Roster.members) do if m.key == key then display = m.display end end
	end
	if not display and ns.me and key == ns.me.key then display = ns.me.display end
	if not display and ns.members[key] then display = select(2, ns.NameKey(ns.members[key])) end
	return (ns.SplitName(display or key))
end

function UI.Whisper(name)
	if type(name) ~= "string" or name == "" then return end
	local tell = _G.ChatFrame_SendTell or (ChatFrameUtil and ChatFrameUtil.SendTell)
	if tell then ns.Call(tell, name) end
end

function UI.Sound(kit)
	if PlaySound and SOUNDKIT and SOUNDKIT[kit] then ns.Call(PlaySound, SOUNDKIT[kit]) end
end

---------------------------------------------------------------------------
-- Window and tabs
---------------------------------------------------------------------------
-- lines: how many strip lines the panel uses (2 unless told), or a function giving it now.
function UI.AddPanel(key, label, build, refresh, lines)
	panels[key] = { key = key, label = label, build = build, refresh = refresh, lines = lines or 2 }
	order[#order + 1] = key
end

local function title() return L.TITLE .. (ns.guildName and (" - " .. ns.guildName) or "") end

local function createFrame()
	local F = ns.Widgets
	ns.db.settings.window = ns.db.settings.window or {}
	local f = F.Window("CachetedadFrame", title(), ns.Theme.ART.portrait, ns.db.settings.window)
	local labels = {}
	for i, key in ipairs(order) do labels[i] = panels[key].label end
	f.tabs = F.Tabs(f, labels, function(i)
		UI.Select(order[i])
		UI.Sound("IG_CHARACTER_INFO_TAB")
	end)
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
	-- Escape closes it: the client's list of windows Escape closes takes our frame's name.
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "CachetedadFrame") end
	F.HookLinks()
	f:Hide()
	return f
end

function UI.Select(key)
	if not panels[key] then return end
	current = key
	for i, k in ipairs(order) do
		if k == key then
			panels[k].frame:Show()
			ns.Widgets.SelectTab(frame, i)
		else
			panels[k].frame:Hide()
		end
	end
	UI.Refresh()
end

function UI.Refresh()
	if not (frame and frame:IsShown() and current) then return end
	local p = panels[current]
	ns.Widgets.StripLines(frame, type(p.lines) == "function" and p.lines() or p.lines)
	p.refresh(p.frame, frame)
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
-- A guild change: the title names the new guild; without a guild the window closes (it opens
-- only in a guild).
ns.On("HMD_GUILD", function(gk)
	if not frame then return end
	ns.Widgets.Title(frame, title())
	if not gk then frame:Hide() else refreshSoon() end
end)

ns.commands[""] = function() UI.Toggle() end
