-- Run from the project folder: luajit tests/run.lua
-- Uses the game's real map scrolling code (Blizzard's, so it's not in the repo). To fetch it:
--   gh api "repos/Gethe/wow-ui-source/contents/Interface/AddOns/Blizzard_MapCanvas/MapCanvas_ScrollContainerMixin.lua?ref=forever" -H "Accept: application/vnd.github.raw" > tests/blizzard/MapCanvas_ScrollContainerMixin.lua

local checks, failures = 0, 0
local function check(ok, name)
	checks = checks + 1
	if not ok then failures = failures + 1; print("FAIL  " .. name) end
end
local function near(a, b, e) return a and b and math.abs(a - b) < (e or 1e-6) end

-- Real map corners (north, west, south, east), from TerrainWorldMap's zone data
local ZONES = {
	[2482] = {1, 6304.166, -922.917, 3989.583, -4395.833, 3},  -- Mount Hyjal
	[1413] = {1, 1612.5, 2622.917, -5143.75, -7510.417, 3},    -- The Barrens
	[1454] = {1, 2273.877, -3680.601, 1338.461, -5083.206, 3}, -- Orgrimmar
	[1458] = {0, 1877.945, 873.193, 1237.841, -86.182, 3},     -- Undercity
	[1414] = {1, 12799.9, 17066.6, -11733.3, -19733.2, 2},     -- Kalimdor
}

local function NewWorld(other)
	local W = {other = other, hooks = 0, now = 0, combat = false, zone = 2482, timers = {}, secret = {}, messages = 0, moves = 0}
	local G = setmetatable({}, {__index = _G})
	W.G = G
	G._G = G
	-- Generic frame
	local F = {}
	F.__index = F
	local function NewFrame(parent)
		return setmetatable({parent = parent, shown = true, alpha = 1, w = 0, h = 0, level = parent and (parent.level or 0) + 1 or 0, scripts = {}, textures = {}, scale = 1}, F)
	end
	function F:GetParent() return self.parent end
	function F:SetAllPoints() end
	function F:SetPoint(...) self.point = {...} end
	function F:ClearAllPoints() self.point = nil end
	function F:SetSize(w, h) self.w, self.h = w, h end
	function F:GetSize() return self.w, self.h end
	function F:GetWidth() return self.w end
	function F:GetHeight() return self.h end
	function F:SetAlpha(a) self.alpha = a end
	function F:SetScale(s) self.scale = s end
	function F:GetScale() return self.scale end
	function F:Show() self.shown = true end
	function F:Hide() self.shown = false end
	function F:IsShown() return self.shown end
	function F:GetFrameLevel() return W.secret.level or self.level end
	function F:SetFrameLevel(l) self.level = l end
	function F:SetScript(n, f) self.scripts[n] = f end
	function F:HookScript(n, f)
		local old = self.scripts[n]
		self.scripts[n] = old and function(...) old(...); f(...) end or f
	end
	function F:CreateTexture() local t = NewFrame(self); t.isTexture = true; self.textures[#self.textures + 1] = t; return t end
	function F:SetTexture(id) self.file = id end
	for _, n in ipairs{"SetSnapToPixelGrid", "SetTexelSnappingBias", "SetColorTexture", "RegisterForClicks", "SetHighlightTexture", "SetFrameStrata", "SetOwner", "SetText", "AddLine", "SetAtlas"} do F[n] = function() end end

	local frames = {}
	W.frames = frames
	function G.CreateFrame(kind, name, parent) local f = NewFrame(parent); frames[#frames + 1] = f; f.kind = kind; return f end
	function G.hooksecurefunc(t, n, f)
		W.hooks = W.hooks + 1
		if type(t) == "string" then t, n, f = G, t, n end
		local old = t[n]
		t[n] = function(...) local r = {old(...)}; f(...); return unpack(r) end
	end
	G.Clamp = function(v, a, b) return math.max(a, math.min(b, v)) end
	G.Lerp = function(a, b, t) return a + (b - a) * t end
	G.Saturate = function(v) return G.Clamp(v, 0, 1) end
	G.GetCVarNumberOrDefault = function() return 1 end
	G.GetTime = function() return W.now end
	G.InCombatLockdown = function() return W.combat end
	G.issecretvalue = function(v) return type(v) == "table" and v.isSecret == true end
	G.CreateVector2D = function(x, y) return {x = x, y = y, GetXY = function(s) return s.x, s.y end} end
	G.C_Timer = {After = function(_, f) W.timers[#W.timers + 1] = f end}
	G.UIParent, G.Enum = NewFrame(), {UIMapType = {Continent = 2, Zone = 3}}
	G.C_AddOns = {IsAddOnLoaded = function(name) return name == W.other end}
	G.UIErrorsFrame = {AddMessage = function() W.messages = W.messages + 1 end}
	G.EventRegistry = {TriggerEvent = function() end}
	G.InputUtil = {IsGamepadUIEnabled = function() return false end}
	G.SoftCursor = {IsShown = function() return false end}
	G.MapUtil = {GetDisplayableMapForPlayer = function() return W.secret.zone or W.zone end}
	G.C_Map = {
		GetMapInfo = function(id) return {mapID = id, mapType = ZONES[id][6]} end,
		GetMapArtLayers = function() return {{layerWidth = 1002, layerHeight = 668, minScale = 1, maxScale = 3, additionalZoomSteps = 1}} end,
		GetWorldPosFromMapPos = function(id, v)
			local z = ZONES[id]
			return z[1], G.CreateVector2D(z[2] + (z[4] - z[2]) * v.y, z[3] + (z[5] - z[3]) * v.x)
		end,
		GetPlayerMapPosition = function() if W.noPosition then return nil end; local p = W.secret.position or 0.6; return G.CreateVector2D(p, W.secret.position or 0.4) end,
		GetMapArtBackgroundAtlas = function() end,
		OpenWorldMap = function(id) W.requests = (W.requests or 0) + 1; W.timers[#W.timers + 1] = function() G.OpenWorldMap(id) end end, -- (an event)
	}

	-- World map with Blizzard's real scroll container code
	local chunk = assert(loadfile("tests/blizzard/MapCanvas_ScrollContainerMixin.lua"))
	setfenv(chunk, G)()
	local map = NewFrame(); map.shown = false; map.level = 3
	local sc = NewFrame(map); sc.w, sc.h = 1002, 668
	for k, v in pairs(G.MapCanvasScrollControllerMixin) do sc[k] = v end
	sc.Child = NewFrame(sc); sc.Child.TiledBackground = NewFrame()
	sc.SetHorizontalScroll = function(s, v) s.hs = v end
	sc.SetVerticalScroll = function(s, v) s.vs = v end
	sc.GetHorizontalScroll = function(s) return W.secret.scroll or s.hs or 0 end
	sc.GetVerticalScroll = function(s) return s.vs or 0 end
	sc:OnLoad(); sc:SetShouldZoomInstantly(true)
	map.ScrollContainer = sc
	local explore = NewFrame(sc.Child); explore.level = 2010
	function map:EnumeratePinsByTemplate() local done; return function() if not done then done = true; return explore end end end
	function map:GetMapID() return self.mapID end
	function map:OnCanvasScaleChanged() W.moves = W.moves + 1 end
	function map:OnCanvasPanChanged() end
	function map:OnCanvasSizeChanged() end
	function map:SetPinPostProcessDirty() end
	function map:AddMaskableTexture() end
	function map:OnMapChanged() end
	function map:SetMapID(id) if self.mapID ~= id then self.mapID = id; sc:SetMapID(id); self:OnMapChanged() end end
	G.WorldMapFrame = map
	G.OpenWorldMap = function(id) if not map.shown then W.Open(true) end; if id then map:SetMapID(id) end end
	G.OpenQuestLog = G.OpenWorldMap

	function W.Tick(t)
		W.now = W.now + (t or 0.02)
		local list = W.timers; W.timers = {}
		for _, f in ipairs(list) do f() end
		for _, f in ipairs(frames) do if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, t or 0.02) end end
	end
	function W.Settle() for _ = 1, 40 do W.Tick() end end
	function W.Open(noSettle)
		map.shown = true
		map:SetMapID(G.MapUtil.GetDisplayableMapForPlayer())
		sc:ResetZoom()
		map.scripts.OnShow(map)
		if not noSettle then W.Settle() end
	end
	function W.Close() map.shown = false; sc:OnHide(); map.scripts.OnHide(map) end
	function W.Zoom(n, x, y)
		for _ = 1, math.abs(n) do
			if x then sc:SetPanTarget(x, y) end
			if n > 0 then sc:ZoomIn() else sc:ZoomOut() end
		end
		W.Tick()
	end
	function W.View() return map.mapID, sc:GetCanvasScale(), sc.targetScrollX, sc.targetScrollY end

	-- The addon
	local ns = {}
	for _, file in ipairs{"Tiles.lua", "TerrainZoom.lua"} do
		setfenv(assert(loadfile("TerrainZoom/" .. file)), G)("TerrainZoom", ns)
	end
	W.ns, W.map, W.sc = ns, map, sc
	for _, f in ipairs(frames) do
		if f.kind == "Button" then W.button = f elseif f.parent == sc.Child then W.terrain = f end
	end
	function W.Tiles() local n = 0; for _, t in ipairs(W.terrain.textures) do if t.shown then n = n + 1 end end; return n end
	function W.Click(b) W.button.scripts.OnClick(W.button, b); W.Settle() end
	return W
end

local STOCK = 3 -- (the fake maps' own max zoom, in 3 steps: 1, 2 and 3)

-- Tile math
do
	local W = NewWorld()
	local geo = W.ns.GetGeometry(2482)
	local c1, c2, r1, r2 = W.ns.GetTileRange(geo, 0, 1002, 0, 668)
	local count, missing = 0, 0
	for c = c1, c2 do for r = r1, r2 do count = count + 1; if not W.ns.Tiles[1][c * 64 + r] then missing = missing + 1 end end end
	check(count == 40 and missing == 0, "Mount Hyjal is covered by 40 images, none missing (got " .. count .. ", missing " .. missing .. ")")
	check(not W.ns.GetGeometry(1414), "continent maps are left alone")
	check(not W.ns.GetGeometry(1458), "Undercity is left alone")
	check(W.ns.GetGeometry(1454) and W.ns.GetGeometry(1413), "cities and large zones work")
	-- A drawn image must sit exactly where its world square is
	W.Open(); W.Zoom(8, 0.5, 0.5); W.Settle()
	local ok, seen = true, 0
	for _, t in ipairs(W.terrain.textures) do if t.shown then
		seen = seen + 1
		local key; for k, id in pairs(W.ns.Tiles[1]) do if id == t.file then key = k end end
		local col, row = math.floor(key / 64), key % 64
		local z = ZONES[2482]
		local x = (z[3] - (32 - col) * 1600 / 3) / (z[3] - z[5]) * 1002
		local y = (z[2] - (32 - row) * 1600 / 3) / (z[2] - z[4]) * 668
		if not near(t.point[4], x, 0.01) or not near(t.point[5], -y, 0.01) then ok = false end
	end end
	check(ok and seen > 0, "images line up with their world position")
end

-- Fade and zoom steps
do
	local W = NewWorld()
	check(W.ns.GetAlphaAt(3, 3) == 0 and W.ns.GetAlphaAt(1, 3) == 0, "no terrain up to the old max")
	check(W.ns.GetAlphaAt(4.5, 3) == 1, "terrain is full at 1.5x the old max")
	W.Open()
	local before = #W.sc.zoomLevels
	check(before > 3, "steps are added")
	W.Tick(); W.map.scripts.OnShow(W.map); W.Settle()
	check(#W.sc.zoomLevels == before, "steps are added once")
	W.Zoom(2); W.Settle()
	check(near(W.sc:GetCanvasScale(), STOCK) and W.Tiles() == 0 and not W.terrain.shown, "nothing is drawn at the old max")
	W.Zoom(1); W.Tick()
	check(W.terrain.alpha > 0 and W.terrain.alpha < 0.5 and W.Tiles() > 0, "terrain starts to fade in one step further")
	W.Zoom(9); W.Settle()
	check(near(W.terrain.alpha, 1), "terrain is fully visible at the new max")
	check(W.sc:GetCanvasScale() >= STOCK * 2 - 1e-6, "new max is at least twice the old one")
	check(W.terrain.level == 2011, "terrain is just above the explored areas")
	local total = #W.terrain.textures
	W.Zoom(-12); W.Settle()
	check(W.Tiles() == 0 and not W.terrain.shown, "terrain is gone after zooming out")
	W.Zoom(12); W.Settle()
	check(#W.terrain.textures <= total, "images are reused")
	W.map:SetMapID(1414); W.Settle()
	check(#W.sc.zoomLevels == 3 and W.Tiles() == 0, "continent zoom is unchanged")
	W.map:SetMapID(1413); W.Settle(); W.Zoom(30); W.Settle()
	local tile = 1600 / 3 * W.ns.GetGeometry(1413).perYardX * W.sc:GetCanvasScale()
	check(near(tile, 1000, 1), "large zones zoom until an image is 1000 wide")
end

-- Remembered position
do
	local W = NewWorld()
	W.Open(); W.Zoom(6, 0.3, 0.7); W.Settle()
	local m, s, x, y = W.View()
	W.Close(); W.Tick()
	check(W.Tiles() == 0, "nothing is left drawn when the map closes")
	W.Open()
	local m2, s2, x2, y2 = W.View()
	check(m == m2 and near(s, s2) and near(x, x2) and near(y, y2), "same spot and zoom after reopening")
	check(near(W.terrain.alpha, 1) or W.terrain.alpha > 0, "terrain comes back too")

	W.Close(); W.Open(true); W.Close(); W.Open()
	m2, s2, x2 = W.View()
	check(near(s, s2) and near(x, x2), "closing at once keeps the spot")

	W.Close(); W.combat = true; W.moves = 0; W.Open()
	m2, s2, x2, y2 = W.View()
	check(near(s, s2) and near(x, x2) and near(y, y2), "same spot when opened in combat")
	W.Close(); W.zone = 1454; W.Open()
	m2, s2 = W.View()
	check(m2 == 1454 and near(s2, 1), "a new zone opens normally in combat")
	W.Close(); W.zone = 2482; W.combat = false; W.Open(); W.Zoom(6, 0.3, 0.7); W.Settle(); m, s, x, y = W.View(); W.Close()
	W.combat = true; W.Open(true); W.Tick(); W.Tick(); W.sc:OnCanvasSizeChanged(); W.Settle()
	m2, s2, x2 = W.View()
	check(near(s, s2) and near(x, x2), "a resize while opening in combat keeps the spot")
	W.combat = false

	W.map:SetMapID(1413); W.Settle(); W.Zoom(4, 0.4, 0.6); W.Settle()
	m, s, x, y = W.View()
	W.Close(); W.Open()
	m2, s2, x2, y2 = W.View()
	check(m2 == 1413 and near(s, s2) and near(x, x2) and near(y, y2), "another zone's map is restored")
	W.Close(); W.combat = true; W.requests = 0; W.Open()
	m2, s2 = W.View()
	check(m2 == 2482 and near(s2, 1) and W.requests == 0, "another zone's map isn't requested in combat")
	W.Close(); W.combat = false; W.Open()
	m2, s2, x2, y2 = W.View()
	check(m2 == 1413 and near(s, s2) and near(x, x2) and near(y, y2), "and it's restored after combat")

	W.Close(); W.zone = 1454; W.Open()
	m2, s2 = W.View()
	check(m2 == 1454 and near(s2, 1), "a new zone opens normally")

	W.Zoom(4, 0.4, 0.6); W.Close(); W.G.OpenWorldMap(2482); W.Settle()
	m2, s2 = W.View()
	check(m2 == 2482 and near(s2, 1), "a map opened by a link wins")

	-- The map being resized as it opens
	W = NewWorld(); W.Open(); W.Zoom(6, 0.3, 0.7); W.Settle(); m, s, x = W.View(); W.Close()
	W.Open(true); W.Tick(); W.Tick(); W.sc:OnCanvasSizeChanged(); W.Settle()
	m2, s2, x2 = W.View()
	check(near(s, s2) and near(x, x2), "a resize while opening keeps the spot")
end

-- Button
do
	local W = NewWorld()
	W.Open(); W.Zoom(6, 0.3, 0.7); W.Settle()
	local _, s = W.View()
	W.Click("RightButton")
	local m, s2, x, y = W.View()
	check(near(s, s2) and near(x, 0.6) and near(y, 0.4), "right-click centers on the player at the same zoom")
	W.Click("LeftButton")
	m, s2, x = W.View()
	check(near(s2, 1) and near(x, 0.5), "left-click shows the whole zone")
	W.Click("RightButton"); m, s2, x = W.View()
	check(near(s2, STOCK) and near(x, 0.6), "right-click from zoomed out goes to the old max")
	W.map:SetMapID(1413); W.Settle(); W.Click("LeftButton")
	m, s2 = W.View()
	check(m == 2482 and near(s2, 1), "left-click returns from another zone")
	W.map:SetMapID(1413); W.Settle(); W.Zoom(3); W.Click("RightButton")
	m, s2, x = W.View()
	check(m == 2482 and near(x, 0.6), "right-click returns from another zone")
	W.map:SetMapID(1413); W.Settle(); W.combat = true; W.Click("LeftButton")
	check(W.View() == 1413 and W.messages == 1, "no zone change in combat")
	W.combat = false; W.noPosition = true; W.moves = 0; W.Click("RightButton")
	check(W.moves == 0, "right-click does nothing without a position")
end

-- Values hidden by the game must never cause an error
do
	for _, name in ipairs{"level", "scroll", "position", "zone"} do
		local W = NewWorld()
		local ok, err = pcall(function()
			W.Open(); W.Zoom(6, 0.3, 0.7)
			W.secret[name] = {isSecret = true}
			W.Zoom(1); W.Click("RightButton"); W.Click("LeftButton"); W.Close(); 
			if name ~= "zone" then W.Open() end
		end)
		check(ok, "hidden " .. name .. ": " .. tostring(err))
	end
end

-- Map icons in combat (Combat.lua)
do
	local combat, blocked, calls, place = false, 0, {}, "none"
	local G = setmetatable({}, {__index = _G})
	G._G = G
	local function Restricted(kind) return function(pin, ...) if combat then blocked = blocked + 1 else calls[#calls + 1] = {kind, pin, ...} end end end
	G.MapCanvasPinMixin = {CheckMouseButtonPassthrough = Restricted("clicks"), GetMap = function(pin) return pin.map end}
	G.SuperTrackablePinMixin = {UpdateMousePropagation = Restricted("propagation")}
	G.OtherMixin = {CheckMouseButtonPassthrough = print}
	local function Copy(...) local t = {}; for _, m in ipairs{...} do for k, v in pairs(m) do t[k] = v end end; return t end
	G.QuestPinMixin = Copy(G.MapCanvasPinMixin)                               -- (made before the addon loads, like the game's)
	G.QuestOfferPinMixin = Copy(G.MapCanvasPinMixin, G.SuperTrackablePinMixin)
	local early = Copy(G.QuestPinMixin); early.map = true
	G.WorldMapFrame = {pinPools = {x = {EnumerateActive = function() return pairs({[early] = true}) end}}}
	G.InCombatLockdown = function() return combat end
	local other = "OpenMap"
	G.C_AddOns = {IsAddOnLoaded = function(name) return name == other end}
	G.IsInInstance = function() return place ~= "none", place end
	local handler, registered = nil, {}
	G.CreateFrame = function() return {
		RegisterEvent = function(_, e) registered[e] = true end, UnregisterEvent = function(_, e) registered[e] = nil end,
		SetScript = function(self, _, f) handler = function(e) if registered[e] then f(self, e) end end end,
	} end
	setfenv(assert(loadfile("TerrainZoom/Combat.lua")), G)("TerrainZoom", {})
	check(not handler and not next(registered), "icons are left to OpenMap when it's on")
	other = "Leatrix_Maps"
	setfenv(assert(loadfile("TerrainZoom/Combat.lua")), G)("TerrainZoom", {})
	local stock = G.QuestPinMixin.CheckMouseButtonPassthrough
	place = "pvp"; handler("PLAYER_ENTERING_WORLD")
	check(G.QuestPinMixin.CheckMouseButtonPassthrough == stock, "icons are left alone in battlegrounds")
	place = "none"; handler("PLAYER_ENTERING_WORLD")
	check(G.QuestPinMixin.CheckMouseButtonPassthrough ~= stock, "icons are handled after leaving one")
	check(G.OtherMixin.CheckMouseButtonPassthrough == print, "unrelated code is left alone")
	local function Pin(mixin) local pin = Copy(mixin); pin.map = true; return pin end
	local a, b, gone = Pin(G.QuestPinMixin), Pin(G.QuestOfferPinMixin), Pin(G.QuestPinMixin)
	a:CheckMouseButtonPassthrough("RightButton")
	check(#calls == 1 and calls[1][3] == "RightButton", "works as normal out of combat")
	combat, calls = true, {}
	a:CheckMouseButtonPassthrough("LeftButton"); a:CheckMouseButtonPassthrough("RightButton")
	b:CheckMouseButtonPassthrough("RightButton"); b:UpdateMousePropagation()
	early:CheckMouseButtonPassthrough("RightButton"); gone:CheckMouseButtonPassthrough("RightButton"); gone.map = nil
	check(blocked == 0 and #calls == 0, "nothing restricted runs in combat")
	combat = false; handler("PLAYER_REGEN_ENABLED")
	local found = {}
	for _, c in ipairs(calls) do found[c[2]] = (found[c[2]] or "") .. c[1] .. (c[3] or "") end
	check(#calls == 4 and found[a] == "clicksRightButton" and found[early] and not found[gone], "waiting requests are applied once after combat")
	check(found[b] and found[b]:find("propagation") and found[b]:find("clicksRightButton"), "both kinds are applied")
	calls = {}; handler("PLAYER_REGEN_ENABLED")
	check(#calls == 0, "and not applied again")
end

-- With OpenMap on, nothing on the map is touched
do
	local on, off = NewWorld("OpenMap"), NewWorld("Leatrix_Maps")
	check(#on.frames == 0 and on.hooks == 0 and next(on.map.scripts) == nil, "with OpenMap on: no frames, hooks or scripts")
	check(#off.frames > 0 and off.hooks > 0 and off.map.scripts.OnShow, "with Leatrix Maps on: works as before")
end

print(string.format("%d checks, %d failed", checks, failures))
os.exit(failures == 0 and 0 or 1)
