-- Minimap entry, next to the addon compartment one (the .toc registers that). Minimap button
-- drawers (DaylightUI's, for one) collect named, shown, clickable Button children of the minimap
-- that carry the tracking ring, so this stays one. /kht minimap hides or shows it.
local _, ns = ...
local L = ns.L
local UI, F = ns.UI, ns.Widgets

local function tooltip()
	GameTooltip:SetText(L.TITLE)
	F.TipLine(ns.VERSION, "dim")
	F.TipLine(L.WITH_ADDON:format(ns.Roster.Counts(ns.Roster.Rows()).addon), "accent")
	F.TipLine(L.TOOLTIP_CLICK, "text")
	F.TipLine(L.TOOLTIP_HIDE, "dim")
end

ns.On("HMD_READY", function()
	if UI.minimap or not _G.Minimap then return end
	local settings = ns.db.settings
	UI.minimap = F.MinimapButton("CachetedadMinimapButton", ns.Theme.ART.portrait, {
		angle = function() return settings.minimapAngle end,
		setAngle = function(deg) settings.minimapAngle = deg end,
	}, UI.Toggle, tooltip)
	UI.minimap:SetShown(not settings.minimapHidden)
end)

ns.commands.minimap = function()
	ns.db.settings.minimapHidden = (not ns.db.settings.minimapHidden) or nil
	if UI.minimap then UI.minimap:SetShown(not ns.db.settings.minimapHidden) end
end
