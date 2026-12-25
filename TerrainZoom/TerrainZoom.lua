-- TerrainZoom: terrain past the world map's normal zoom limit, a remembered map position, and one button.
-- Rule for this file: Blizzard's map code may only be changed or called a frame AFTER it has finished opening the
-- map. Doing it earlier causes "Interface action failed because of an AddOn" when the map is opened in combat.

-- OpenMap replaces the map's zoom and has its own terrain and remembered position, so TerrainZoom stays off with it.
if C_AddOns.IsAddOnLoaded("OpenMap") then return end

local _, ns = ...

----------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------

local FULL_AT = 1.5          -- Terrain is fully visible at this multiple of the normal max zoom
local MAX_TIMES_STOCK = 2    -- The new max zoom is at least this multiple of the normal one...
local MAX_TILE_SIZE = 1000   -- ...or enough to show one terrain image (533 yards) at this size, if that's further
local ZOOM_STEP = 1.3        -- Zoom factor of each added mouse wheel step
local FADE_TIME = 0.25       -- Seconds for a full fade (the map jumps between zoom steps, so the fade is timed)
local MAX_TILES = 200        -- Draw nothing if more images than this would be needed

local TILE = 1600 / 3        -- Yards per terrain image
local UNDERGROUND = {[1455] = true, [1458] = true} -- Ironforge, Undercity (terrain would show the land above them)

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local map = WorldMapFrame
local container = map.ScrollContainer
local canvas = container.Child

-- True if any value can't be used: missing, or hidden from addons by the game (some are in combat)
local function Unusable(...)
	for i = 1, select("#", ...) do
		local value = select(i, ...)
		if issecretvalue and issecretvalue(value) then return true end
		if value == nil then return true end
	end
	return false
end

local function Clamp(value, low, high) return max(low, min(high, value)) end

-- The map the game opens for the player
local function GetPlayerMap()
	local mapID = MapUtil.GetDisplayableMapForPlayer()
	if not Unusable(mapID) then return mapID end
end

local function GetShownMap()
	local mapID = map:GetMapID()
	if not Unusable(mapID) then return mapID end
end

----------------------------------------------------------------------
-- Map geometry: where a map's corners are in the world
----------------------------------------------------------------------

local geometry = {}

local function GetGeometry(mapID)
	if not mapID or UNDERGROUND[mapID] then return end
	if geometry[mapID] ~= nil then return geometry[mapID] or nil end
	local info = C_Map.GetMapInfo(mapID)
	local layers = C_Map.GetMapArtLayers(mapID)
	local layer = layers and layers[1]
	if not info or not layer then return end
	if info.mapType ~= Enum.UIMapType.Zone then geometry[mapID] = false return end -- (zones and cities only)
	local inst, topLeft = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(0, 0))
	local inst2, bottomRight = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(1, 1))
	if Unusable(inst, topLeft, inst2, bottomRight) then return end
	local north, west, south, east = topLeft.x, topLeft.y, bottomRight.x, bottomRight.y
	if inst ~= inst2 or not ns.Tiles[inst] or north <= south or west <= east then geometry[mapID] = false return end
	local geo = {
		tiles = ns.Tiles[inst], north = north, west = west, width = layer.layerWidth, height = layer.layerHeight,
		perYardX = layer.layerWidth / (west - east), perYardY = layer.layerHeight / (north - south),
	}
	geometry[mapID] = geo
	return geo
end
ns.GetGeometry = GetGeometry

-- The terrain images covering part of a map (in canvas units): first and last column, first and last row
local function GetTileRange(geo, left, right, top, bottom)
	left, right, top, bottom = max(left, 0), min(right, geo.width), max(top, 0), min(bottom, geo.height)
	return floor(32 - (geo.west - left / geo.perYardX) / TILE), floor(32 - (geo.west - right / geo.perYardX) / TILE),
		floor(32 - (geo.north - top / geo.perYardY) / TILE), floor(32 - (geo.north - bottom / geo.perYardY) / TILE)
end
ns.GetTileRange = GetTileRange

----------------------------------------------------------------------
-- Extra zoom steps
----------------------------------------------------------------------

local knownLevels, stockCount, extended -- The map's zoom steps table, how many steps were its own, and if we added ours

-- The map's own max zoom scale (the game makes a new table whenever the map or its size changes)
local function GetStockMax()
	local levels = container.zoomLevels
	if Unusable(levels) or not levels[1] then return end
	if levels ~= knownLevels then knownLevels, stockCount, extended = levels, #levels, false end
	local scale = levels[stockCount].scale
	if not Unusable(scale) then return scale end
end

local function AddZoomSteps()
	local stock = GetStockMax()
	if not stock or extended then return end
	local geo = GetGeometry(GetShownMap())
	if not geo then return end
	extended = true
	local target = max(stock * MAX_TIMES_STOCK, MAX_TILE_SIZE / (TILE * geo.perYardX))
	local steps = ceil(math.log(target / stock) / math.log(ZOOM_STEP))
	local factor = (target / stock) ^ (1 / steps)
	local layerIndex = knownLevels[stockCount].layerIndex
	for i = 1, steps do
		knownLevels[stockCount + i] = {scale = stock * factor ^ i, layerIndex = layerIndex}
	end
end

----------------------------------------------------------------------
-- Terrain
----------------------------------------------------------------------

local terrain = CreateFrame("Frame", nil, canvas)
terrain:SetAllPoints(canvas)
terrain:SetAlpha(0)
terrain:Hide()

local active, pool = {}, {}  -- Images showing (by grid square) and spare ones
local drawn = {}             -- What's drawn now: map, columns and rows
local alpha, targetAlpha = 0, 0

local function ReleaseTile(key)
	local texture = active[key]
	texture:Hide()
	texture:SetTexture(nil)
	active[key] = nil
	pool[#pool + 1] = texture
end

local function ReleaseAll()
	for key in pairs(active) do ReleaseTile(key) end
	drawn.mapID = nil
end

local function DrawTiles(mapID, geo, c1, c2, r1, r2)
	if drawn.mapID == mapID and drawn.c1 == c1 and drawn.c2 == c2 and drawn.r1 == r1 and drawn.r2 == r2 then return end
	if drawn.mapID ~= mapID then ReleaseAll() end
	drawn.mapID, drawn.c1, drawn.c2, drawn.r1, drawn.r2 = mapID, c1, c2, r1, r2
	for key in pairs(active) do
		local col, row = floor(key / 64), key % 64
		if col < c1 or col > c2 or row < r1 or row > r2 then ReleaseTile(key) end
	end
	local width, height = TILE * geo.perYardX, TILE * geo.perYardY
	for col = c1, c2 do
		for row = r1, r2 do
			local key = col * 64 + row
			local file = geo.tiles[key]
			if file and not active[key] then
				local texture = table.remove(pool)
				if not texture then
					texture = terrain:CreateTexture(nil, "ARTWORK")
					texture:SetSnapToPixelGrid(false) -- (these two stop thin lines showing between images)
					texture:SetTexelSnappingBias(0)
				end
				texture:ClearAllPoints()
				texture:SetPoint("TOPLEFT", terrain, "TOPLEFT", (geo.west - (32 - col) * TILE) * geo.perYardX, -(geo.north - (32 - row) * TILE) * geo.perYardY)
				texture:SetSize(width, height)
				texture:SetTexture(file, nil, nil, "TRILINEAR")
				texture:Show()
				active[key] = texture
			end
		end
	end
end

-- Put the terrain just above the painted map and its explored areas, and below every icon
local function SetTerrainLevel()
	local level = canvas:GetFrameLevel()
	if Unusable(level) then return end
	level = level + 1
	for pin in map:EnumeratePinsByTemplate("MapExplorationPinTemplate") do
		local pinLevel = pin:GetFrameLevel()
		if not Unusable(pinLevel) and pinLevel >= level then level = pinLevel + 1 end
	end
	if terrain:GetFrameLevel() ~= level then terrain:SetFrameLevel(level) end
end

-- How visible the terrain is at a zoom scale: 0 up to the map's own max zoom, then a smooth rise to 1
local function GetAlphaAt(scale, stock)
	local t = Clamp((scale / stock - 1) / (FULL_AT - 1), 0, 1)
	return t * t * (3 - 2 * t)
end
ns.GetAlphaAt = GetAlphaAt

-- Runs only while a fade is in progress
local fader = CreateFrame("Frame", nil, map)
fader:Hide()
fader:SetScript("OnUpdate", function(self, elapsed)
	local step = elapsed / FADE_TIME
	alpha = alpha < targetAlpha and min(alpha + step, targetAlpha) or max(alpha - step, targetAlpha)
	terrain:SetAlpha(alpha)
	if alpha == targetAlpha then
		self:Hide()
		if alpha == 0 then
			terrain:Hide()
			ReleaseAll()
		end
	end
end)

local function ClearTerrain()
	alpha, targetAlpha = 0, 0
	fader:Hide()
	terrain:SetAlpha(0)
	terrain:Hide()
	ReleaseAll()
end

-- Draw what's in view and fade to the right visibility
local function UpdateTerrain()
	if not map:IsShown() then return end
	local wanted = 0
	local mapID = GetShownMap()
	local stock, scale = GetStockMax(), container:GetCanvasScale()
	if stock and not Unusable(scale) and scale > stock then
		local geo = GetGeometry(mapID)
		local x, y, width, height = container:GetHorizontalScroll(), container:GetVerticalScroll(), container:GetWidth(), container:GetHeight()
		if geo and not Unusable(x, y, width, height) then
			local c1, c2, r1, r2 = GetTileRange(geo, x, x + width / scale, y, y + height / scale)
			if (c2 - c1 + 1) * (r2 - r1 + 1) <= MAX_TILES then
				wanted = GetAlphaAt(scale, stock)
				DrawTiles(mapID, geo, c1, c2, r1, r2)
				SetTerrainLevel()
				terrain:Show()
			end
		end
	end
	targetAlpha = wanted
	if alpha ~= targetAlpha then fader:Show() else fader:Hide() end
end

----------------------------------------------------------------------
-- Moving the map
----------------------------------------------------------------------

local pending -- A position to go to once its map is showing: {mapID, ratio, x, y, untilTime}

local function MoveTo(ratio, x, y)
	AddZoomSteps()
	local base, levels = container.baseScale, container.zoomLevels
	if Unusable(base, levels) or not levels[1] then return end
	container:InstantPanAndZoom(Clamp(ratio * base, levels[1].scale, levels[#levels].scale), x, y, true)
end

-- Show a map, then go to a position on it (the game opens the map itself, as it's an event)
local function GoTo(mapID, ratio, x, y)
	if GetShownMap() == mapID then
		pending = nil
		MoveTo(ratio, x, y)
		return
	end
	if InCombatLockdown() then
		UIErrorsFrame:AddMessage("TerrainZoom: the map can't change zones in combat.", 1, 0.3, 0.3)
		return
	end
	pending = {mapID = mapID, ratio = ratio, x = x, y = y, untilTime = GetTime() + 1}
	C_Map.OpenWorldMap(mapID)
end

local function ApplyPending()
	local view = pending
	if not view or not map:IsShown() or GetShownMap() ~= view.mapID then return end
	pending = nil
	if GetTime() <= view.untilTime then MoveTo(view.ratio, view.x, view.y) end
end

----------------------------------------------------------------------
-- Remembered position
----------------------------------------------------------------------

local saved          -- {mapID, ratio, x, y, zone}
local kept           -- The saved position hasn't been used by this opening (another map in combat, or closed again at once)
local restoreUntil = 0 -- Opening the map can resize it, which resets the zoom, so it's put back until this time
local restored       -- The position restored by this opening

-- Zoom (as a multiple of the zoom that fits the map in the window) and center of the current view
local function GetView()
	local base, scale, x, y = container.baseScale, container.targetScale, container.targetScrollX, container.targetScrollY
	if Unusable(base, scale, x, y) or base <= 0 then return end
	return scale / base, x, y
end

local function SaveView()
	local mapID, zone, ratio, x, y = GetShownMap(), GetPlayerMap(), GetView()
	pending, restored, restoreUntil = nil, nil, 0
	if not mapID or not zone or not ratio then return end
	-- Not used, and the map wasn't moved: keep the position from before
	if kept and saved and saved.zone == zone and mapID == zone and ratio <= 1.01 then return end
	saved = {mapID = mapID, ratio = ratio, x = x, y = y, zone = zone}
end

local function RestoreView()
	if not map:IsShown() or not saved then return end
	local view, zone = saved, GetPlayerMap()
	-- The game doesn't let addons change the map's zone in combat, so then the position waits for a later opening
	if InCombatLockdown() and (view.zone ~= zone or view.mapID ~= GetShownMap()) then return end
	kept = false
	if view.zone ~= zone then saved = nil return end
	restored, restoreUntil = view, GetTime() + 0.5
	GoTo(view.mapID, view.ratio, view.x, view.y)
end

----------------------------------------------------------------------
-- Button
----------------------------------------------------------------------

-- Left-click: the player's whole zone
local function ShowMyZone()
	local zone = GetPlayerMap()
	if not zone then return end
	restored = nil
	GoTo(zone, 0, 0.5, 0.5)
end

-- Right-click: center on the player at the current zoom (or the map's own max zoom if it's zoomed right out, as there
-- is nothing to center when the whole map fits)
local function CenterOnMe()
	local zone = GetPlayerMap()
	local position = zone and C_Map.GetPlayerMapPosition(zone, "player")
	if Unusable(position) then return end
	local x, y = position:GetXY()
	if Unusable(x, y) or (x == 0 and y == 0) then return end
	local ratio, base, stock = GetView(), container.baseScale, GetStockMax()
	if not ratio or not stock then return end
	if ratio <= 1.01 then ratio = stock / base end
	restored = nil
	GoTo(zone, ratio, x, y)
end

local button = CreateFrame("Button", nil, container)
button:SetSize(31, 31)
button:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -3, 38) -- (lined up above the quest log button, with a gap)
button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

local back = button:CreateTexture(nil, "BACKGROUND")
back:SetSize(20, 20)
back:SetPoint("TOPLEFT", 7, -5)
back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

-- Crosshair, drawn from plain lines so it doesn't depend on an icon file
local function AddLine(width, height, x, y)
	local line = button:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 1)
	line:SetSize(width, height)
	line:SetPoint("CENTER", button, "TOPLEFT", 16.5 + x, -15.5 + y)
end
AddLine(5, 2, -5.5, 0)
AddLine(5, 2, 5.5, 0)
AddLine(2, 5, 0, -5.5)
AddLine(2, 5, 0, 5.5)
AddLine(3, 3, 0, 0)

local ring = button:CreateTexture(nil, "OVERLAY")
ring:SetSize(53, 53)
ring:SetPoint("TOPLEFT")
ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

-- A tooltip of our own, as changing the game's shared one can cause errors in combat
local tip = CreateFrame("GameTooltip", "TerrainZoomTooltip", UIParent, "GameTooltipTemplate")
tip:SetFrameStrata("TOOLTIP")
button:SetScript("OnEnter", function(self)
	tip:SetOwner(self, "ANCHOR_LEFT")
	tip:SetText("Map position")
	tip:AddLine("Left-click: show my whole zone", 1, 1, 1)
	tip:AddLine("Right-click: center on me", 1, 1, 1)
	tip:Show()
end)
button:SetScript("OnLeave", function() tip:Hide() end)
button:SetScript("OnHide", function() tip:Hide() end)
button:SetScript("OnClick", function(_, click)
	if click == "RightButton" then CenterOnMe() else ShowMyZone() end
end)

-- Above the map's icons, below Leatrix's dungeon maps
local function SetButtonLevel()
	local level = 2000
	local manager = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
	if manager and manager.GetValidFrameLevel then level = manager:GetValidFrameLevel("PIN_FRAME_LEVEL_TOPMOST", 1000) or level end
	if not Unusable(level) then button:SetFrameLevel(min(level + 50, 8900)) end
end

----------------------------------------------------------------------
-- Hooks (all run after the game's own code)
----------------------------------------------------------------------

hooksecurefunc(container, "CreateZoomLevels", function() C_Timer.After(0, AddZoomSteps) end)
hooksecurefunc(map, "OnCanvasScaleChanged", UpdateTerrain)
hooksecurefunc(map, "OnCanvasPanChanged", UpdateTerrain)

hooksecurefunc(map, "OnMapChanged", function()
	ClearTerrain()
	C_Timer.After(0, AddZoomSteps)
	if pending then C_Timer.After(0, ApplyPending) end
end)

hooksecurefunc(container, "ResetZoom", function()
	local view = restored
	if not view or GetTime() > restoreUntil then return end
	C_Timer.After(0, function()
		if restored == view and not pending and map:IsShown() and GetShownMap() == view.mapID then
			MoveTo(view.ratio, view.x, view.y)
		end
	end)
end)

-- Another addon, a link or a quest opened a certain map: leave it alone
local function OnMapRequested(mapID)
	if not mapID or (pending and pending.mapID == mapID) then return end
	pending, restored, saved = nil, nil, nil
end
hooksecurefunc("OpenWorldMap", OnMapRequested)
hooksecurefunc("OpenQuestLog", OnMapRequested)

map:HookScript("OnShow", function()
	kept = true
	SetButtonLevel()
	C_Timer.After(0, function()
		AddZoomSteps()
		RestoreView()
	end)
end)

map:HookScript("OnHide", function()
	SaveView()
	ClearTerrain()
end)
