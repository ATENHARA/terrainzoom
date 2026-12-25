-- Lets the map open in combat without "Interface action failed because of an AddOn".
-- Each time the game puts an icon on the map, it sets which clicks go through the icon to the map. In combat it may only
-- do that if no addon was involved, and it counts this one as involved once the map's zoom was set by it. So during combat
-- the request for each icon waits, and is applied when combat ends. Until then, right-clicking an icon that was added in
-- combat might not zoom the map out.

if C_AddOns.IsAddOnLoaded("OpenMap") then return end -- (it handles this itself)

local waiting = {Clicks = {}, Propagation = {}} -- Icon to its last request
local original = {}

local function Defer(kind, base, method)
	local call = base and base[method]
	if type(call) ~= "function" then return end
	original[kind] = call
	local function Replacement(pin, ...)
		if InCombatLockdown() then
			waiting[kind][pin] = {n = select("#", ...), ...}
			return
		end
		waiting[kind][pin] = nil
		return call(pin, ...)
	end
	-- Icon types copy the game's functions, so replace every copy. No icons exist yet, and new ones copy from these.
	for name, mixin in pairs(_G) do
		if type(name) == "string" and name:find("Mixin$") and type(mixin) == "table" and rawget(mixin, method) == call then
			mixin[method] = Replacement
		end
	end
	-- (in case another addon has already made the map create some)
	for _, pool in pairs(WorldMapFrame.pinPools or {}) do
		for pin in pool:EnumerateActive() do
			if pin[method] == call then pin[method] = Replacement end
		end
	end
end

local function ApplyWaiting()
	for kind, requests in pairs(waiting) do
		waiting[kind] = {}
		for pin, request in pairs(requests) do
			if pin:GetMap() then original[kind](pin, unpack(request, 1, request.n)) end -- (icons taken off the map don't need it)
		end
	end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(self, event)
	if event == "PLAYER_REGEN_ENABLED" then ApplyWaiting() return end
	-- Not in battlegrounds, where it could block the game's Report AFK (and there is no terrain there anyway)
	local _, kind = IsInInstance()
	if kind == "pvp" or kind == "arena" then return end
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	Defer("Clicks", MapCanvasPinMixin, "CheckMouseButtonPassthrough")
	Defer("Propagation", SuperTrackablePinMixin, "UpdateMousePropagation")
end)
