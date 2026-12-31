-- Fishing pools: remembers where you caught fish from one, and marks those
-- spots on the world map and minimap.
--
-- Every catch comes out of the bobber, so nothing says outright that it was in
-- a pool. A pool counts when you had the mouse over it shortly before the catch.
--
-- Positions are world yards: n grows to the north and w to the west.

local _, ns = ...

local HOVER_TIME = 60 -- seconds a hovered pool waits for a catch
local HOVER_RANGE = 25 -- yards you may move meanwhile
local CAST_DISTANCE = 15 -- the game only gives your position, not the bobber's
local MERGE_RANGE = 25 -- catches this close together are the same pool
local FORGET_RANGE = 40

local RING_RANGE = 100 -- closer than this the minimap icon becomes a ring
local RING_SIZE = 20
local ICON_SIZE = 12
local MAP_ICON_SIZE = 16
local MAP_PIN_LEVEL = 2100 -- among the world map's own pins
local ICON = 136245
local RING = "Interface\\AddOns\\Fisherman\\Ring"
local RING_COLOR = { 0.2, 1, 1 }

-- Classic's pools by object ID, for clients that say which object it is.
-- stylua: ignore
local POOL_ID_LIST = {
	180184, 180248, 180369, 180582, 180655, 180656, 180657, 180658, 180661, 180662, 180663, 180664,
	180682, 180683, 180684, 180685, 180712, 180750, 180751, 180752, 180753, 180900, 180901, 180902,
}
local POOL_IDS = {}
for _, id in ipairs(POOL_ID_LIST) do
	POOL_IDS[id] = true
end
-- Otherwise by name, loose enough to take in pools new to Forever.
local POOL_NAMES = {
	" School$",
	"^School of ",
	" Swarm$",
	"^Floating Debris$",
	"^Floating Wreckage$",
	"^Oil Spill$",
	"^Muddy Churning Waters$",
	"^Patch of Elemental Water$",
}

local db -- { hidden = bool, maps = { [world map ID] = { { n, w, name, catches }, ... } } }
local hovered -- the pool last under the mouse: { name, time, n, w }
local cast -- where the line was last cast from: { n, w, map, facing }

local function IsReadable(value)
	return value ~= nil and not issecretvalue(value)
end

local function PlayerPosition()
	local n, w, _, map = UnitPosition("player")
	if IsReadable(n) and IsReadable(w) and IsReadable(map) then
		return n, w, map
	end
end

local function Distance(n1, w1, n2, w2)
	return math.sqrt((n1 - n2) ^ 2 + (w1 - w2) ^ 2)
end

local function FindNearest(map, n, w, range, name)
	local nearest, nearestIndex
	for index, pool in ipairs(db.maps[map] or {}) do
		local distance = Distance(n, w, pool.n, pool.w)
		if distance <= range and (not name or pool.name == name) then
			nearest, nearestIndex, range = pool, index, distance
		end
	end
	return nearest, nearestIndex
end

-- Minimap ---------------------------------------------------------------------

local minimapPins = {}
local nearby = {} -- pools that could be on the minimap, refreshed every second
local minimapFrame

local function GetMinimapPin(index)
	local pin = minimapPins[index]
	if not pin then
		pin = CreateFrame("Frame", nil, Minimap)
		pin:SetFrameLevel(Minimap:GetFrameLevel() + 3)
		pin.texture = pin:CreateTexture(nil, "OVERLAY")
		pin.texture:SetAllPoints(pin)
		minimapPins[index] = pin
	end
	return pin
end

local function SetPinStyle(pin, isRing)
	if pin.isRing == isRing then
		return
	end
	pin.isRing = isRing
	if isRing then
		pin:SetSize(RING_SIZE, RING_SIZE)
		pin.texture:SetTexture(RING)
		pin.texture:SetVertexColor(RING_COLOR[1], RING_COLOR[2], RING_COLOR[3])
	else
		pin:SetSize(ICON_SIZE, ICON_SIZE)
		pin.texture:SetTexture(ICON)
		pin.texture:SetVertexColor(1, 1, 1)
	end
end

local function RefreshNearby()
	wipe(nearby)
	local n, w, map = PlayerPosition()
	if not n or db.hidden then
		return
	end
	-- Twice the view, so nothing is missed before the next refresh.
	local range = C_Minimap.GetViewRadius() * 2
	for _, pool in ipairs(db.maps[map] or {}) do
		if Distance(n, w, pool.n, pool.w) <= range then
			table.insert(nearby, pool)
		end
	end
end

local function UpdateMinimap()
	local shown = 0
	local n, w = PlayerPosition()
	if n and #nearby > 0 then
		local radius = C_Minimap.GetViewRadius()
		local scale = Minimap:GetWidth() / 2 / radius
		local facing = GetCVarBool("rotateMinimap") and GetPlayerFacing() or 0
		local cos, sin = math.cos(facing), math.sin(facing)

		for _, pool in ipairs(nearby) do
			local distance = Distance(n, w, pool.n, pool.w)
			if distance < radius * 0.92 then
				local x, y = (w - pool.w) * scale, (pool.n - n) * scale
				shown = shown + 1
				local pin = GetMinimapPin(shown)
				SetPinStyle(pin, distance < RING_RANGE)
				pin:ClearAllPoints()
				pin:SetPoint("CENTER", Minimap, "CENTER", x * cos + y * sin, y * cos - x * sin)
				pin:Show()
			end
		end
	end
	for index = shown + 1, #minimapPins do
		minimapPins[index]:Hide()
	end
end

local function StartMinimap()
	local sinceRefresh, sinceUpdate = 0, 0
	minimapFrame = CreateFrame("Frame", nil, Minimap)
	minimapFrame:SetScript("OnUpdate", function(_, elapsed)
		sinceRefresh, sinceUpdate = sinceRefresh + elapsed, sinceUpdate + elapsed
		if sinceRefresh >= 1 then
			sinceRefresh = 0
			RefreshNearby()
		end
		if sinceUpdate >= 0.05 then
			sinceUpdate = 0
			UpdateMinimap()
		end
	end)
end

-- World map -------------------------------------------------------------------

local mapPins = {}

local function GetMapPin(index)
	local pin = mapPins[index]
	if not pin then
		pin = CreateFrame("Frame", nil, WorldMapFrame:GetCanvas())
		pin:SetFrameLevel(MAP_PIN_LEVEL)
		pin:SetSize(MAP_ICON_SIZE, MAP_ICON_SIZE)
		local icon = pin:CreateTexture(nil, "OVERLAY")
		icon:SetAllPoints(pin)
		icon:SetTexture(ICON)
		pin:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.pool.name)
			GameTooltip:AddLine(("%d recorded"):format(self.pool.catches), 1, 1, 1)
			GameTooltip:Show()
		end)
		pin:SetScript("OnLeave", function()
			GameTooltip:Hide()
		end)
		-- Clicks still reach the map.
		pin:EnableMouse(true)
		pin:SetMouseClickEnabled(false)
		mapPins[index] = pin
	end
	return pin
end

-- Pins keep their size on screen while the map zooms under them.
local function PlaceMapPins()
	local canvas = WorldMapFrame:GetCanvas()
	local width, height = canvas:GetSize()
	local canvasScale = WorldMapFrame:GetCanvasScale()
	for _, pin in ipairs(mapPins) do
		if pin:IsShown() then
			pin:SetScale(1 / canvasScale)
			pin:ClearAllPoints()
			pin:SetPoint("CENTER", canvas, "TOPLEFT", pin.x * width * canvasScale, -pin.y * height * canvasScale)
		end
	end
end

local function RefreshWorldMap()
	if not WorldMapFrame:IsShown() then
		return
	end
	local shown = 0
	local uiMap = WorldMapFrame:GetMapID()
	if uiMap and not db.hidden then
		for map, pools in pairs(db.maps) do
			for _, pool in ipairs(pools) do
				local _, position = C_Map.GetMapPosFromWorldPos(map, CreateVector2D(pool.n, pool.w), uiMap)
				if position and position.x > 0 and position.x < 1 and position.y > 0 and position.y < 1 then
					shown = shown + 1
					local pin = GetMapPin(shown)
					pin.pool, pin.x, pin.y = pool, position.x, position.y
					pin:Show()
				end
			end
		end
	end
	for index = shown + 1, #mapPins do
		mapPins[index]:Hide()
	end
	PlaceMapPins()
end

local function Refresh()
	RefreshNearby()
	UpdateMinimap()
	RefreshWorldMap()
end

-- Recording -------------------------------------------------------------------

local function IsPool(name, guid)
	if IsReadable(guid) then
		local id = tonumber((select(6, strsplit("-", guid))))
		if id and POOL_IDS[id] then
			return true
		end
	end
	for _, pattern in ipairs(POOL_NAMES) do
		if name:find(pattern) then
			return true
		end
	end
	return false
end

local function OnObjectTooltip(_, data)
	local line = data.lines and data.lines[1]
	local name = line and line.leftText
	if not IsReadable(name) or not IsPool(name, data.guid) then
		return
	end
	local n, w = PlayerPosition()
	if n then
		hovered = { name = name, time = GetTime(), n = n, w = w }
	end
end

function ns.OnFishingCast()
	local n, w, map = PlayerPosition()
	local facing = GetPlayerFacing()
	if n and IsReadable(facing) then
		cast = { n = n, w = w, map = map, facing = facing }
	else
		cast = nil
	end
end

-- Returns the pool's name when this catch put a new one on the map.
function ns.OnFishingCatch()
	local pool, from = hovered, cast
	if not pool or not from then
		return
	end
	-- One catch per hover, so fishing on after the pool is gone adds nothing.
	hovered = nil
	if GetTime() - pool.time > HOVER_TIME or Distance(pool.n, pool.w, from.n, from.w) > HOVER_RANGE then
		return
	end

	local n = from.n + math.cos(from.facing) * CAST_DISTANCE
	local w = from.w + math.sin(from.facing) * CAST_DISTANCE
	local known = FindNearest(from.map, n, w, MERGE_RANGE, pool.name)
	if known then
		-- Averaging casts from different sides closes in on the real spot.
		known.catches = known.catches + 1
		known.n = known.n + (n - known.n) / known.catches
		known.w = known.w + (w - known.w) / known.catches
	else
		db.maps[from.map] = db.maps[from.map] or {}
		table.insert(db.maps[from.map], { n = n, w = w, name = pool.name, catches = 1 })
	end
	Refresh()
	return not known and pool.name or nil
end

-- Commands --------------------------------------------------------------------

function ns.TogglePools()
	db.hidden = not db.hidden
	Refresh()
	return not db.hidden
end

-- Returns the name of the pool it removed, if one was close enough.
function ns.ForgetPool()
	local n, w, map = PlayerPosition()
	if not n then
		return
	end
	local pool, index = FindNearest(map, n, w, FORGET_RANGE)
	if pool then
		table.remove(db.maps[map], index)
		Refresh()
		return pool.name
	end
end

function ns.StartPools(savedPools)
	db = savedPools
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, OnObjectTooltip)
	StartMinimap()
	WorldMapFrame:HookScript("OnShow", RefreshWorldMap)
	hooksecurefunc(WorldMapFrame, "OnMapChanged", RefreshWorldMap)
	hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", PlaceMapPins)
end
