-- Item tooltips: "Lo tienen: A (5), B" and "Lo fabrican: C" from the prebuilt index (one lookup,
-- cached per item until the index changes).
local _, ns = ...

local function online(key) return ns.Roster.IsOnline(key) end

-- This runs inside the client's tooltip code on every item hovered, so each hook below runs its
-- whole body through ns.Call: an error of ours (or a line the client refuses) is counted for
-- /kht diag (apiError, lastApiError), the tooltip goes without our lines and the client's other
-- post-calls still run.
local function addLines(tooltip, itemID)
	if type(itemID) ~= "number" or not ns.ready then return end
	local lines = ns.Index.TooltipLines(itemID, ns.UI.NameOf, online, ns.me and ns.me.key)
	if not lines then return end
	if lines.have then tooltip:AddLine(lines.have, 0.4, 0.8, 1, true) end
	if lines.craft then tooltip:AddLine(lines.craft, 0.4, 0.8, 1, true) end
end

-- data is the client's: even reading its id stays inside the guard
local function fromData(tooltip, data) addLines(tooltip, type(data) == "table" and ns.Clean(data.id) or nil) end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
		if tooltip ~= GameTooltip and tooltip ~= _G.ItemRefTooltip then return end
		ns.Call(fromData, tooltip, data)
	end)
elseif GameTooltip and GameTooltip.HookScript then
	local function onItem(tooltip)
		ns.Call(function()
			local _, link = tooltip:GetItem()
			link = ns.Clean(link)
			addLines(tooltip, type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil)
		end)
	end
	GameTooltip:HookScript("OnTooltipSetItem", onItem)
	if _G.ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", onItem) end
end
