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
local SEEN_RANGE = 40 -- hovering a pool this close confirms a saved one is up

local DOT_SIZE = 8
local DOT = "Interface\\AddOns\\Fisherman\\Dot"
local MAP_DOT_SIZE = 10
local MAP_PIN_LEVEL = 2100 -- among the world map's own pins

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

-- How long a pool takes to come back once fished out, in seconds: none before
-- the first time, nearly all by the second. From El's Extreme Anglin' and the
-- CMaNGOS database, both for Classic; the quick one is for low level zones.
local RESPAWN = { 40 * 60, 90 * 60 }
local QUICK_RESPAWN = { 90, 10 * 60 }
-- Other players fish too, unseen. Certainty about a pool being up halves in this
-- time, drifting back to unknown.
local DOUBT_HALF_LIFE = 45 * 60

local MAX_CATCHES = 6 -- a pool gives 2 to 6 before it is gone
local SAME_POOL_TIME = 180 -- longest gap between catches from one pool
-- While you fish a pool the mouse is often on it. Seeing it up means nothing
-- until this long after your last cast or catch there, a cast lasting 30 at most.
local FISHING_LOCKOUT = 45

-- How often things are worked out again, in seconds. Dots follow the player
-- smoothly; colors change slowly, so they only need a look now and then, or when
-- a pool is caught from or seen.
local PLACE_INTERVAL = 0.05
local NEARBY_INTERVAL = 5
local COLOR_INTERVAL = 60

local LIKELY = { 0.25, 1, 0.35 }
local UNKNOWN = { 0.3, 0.6, 1 }
local UNLIKELY = { 1, 0.25, 0.25 }

local db -- { hidden = bool, maps = { [world map ID] = { { n, w, name, catches, fished, seen, quick }, ... } } }
local hovered -- the pool last under the mouse: { name, time, n, w }
local cast -- where the line was last cast from: { n, w, map, facing }
local current -- the pool being fished: { pool, time, active, catches, n, w }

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

-- Chance that a pool is up: 0 to 1, where 0.5 is no idea. Times are kept in
-- server time, so they hold across sessions.
local function SpawnChance(pool, now)
	local upSince
	if pool.seen and pool.seen > (pool.fished or 0) then
		upSince = pool.seen
	elseif pool.fished then
		local respawn = pool.quick and QUICK_RESPAWN or RESPAWN
		local elapsed = now - pool.fished
		if elapsed < respawn[2] then
			return math.max(0, (elapsed - respawn[1]) / (respawn[2] - respawn[1]))
		end
		upSince = pool.fished + respawn[2]
	else
		return 0.5
	end
	return 0.5 + 0.5 * 0.5 ^ (math.max(0, now - upSince) / DOUBT_HALF_LIFE)
end

-- Red through blue to green.
local function ChanceColor(chance)
	local from, to, mix = UNLIKELY, UNKNOWN, chance * 2
	if chance > 0.5 then
		from, to, mix = UNKNOWN, LIKELY, chance * 2 - 1
	end
	return from[1] + (to[1] - from[1]) * mix, from[2] + (to[2] - from[2]) * mix, from[3] + (to[3] - from[3]) * mix
end

-- Minimap ---------------------------------------------------------------------

local minimapPins = {}
local nearby = {} -- pools that could be on the minimap, refreshed now and then
local isStale = true -- the dots need placing even if the player stands still
local colorVersion = 0 -- goes up when the colors need working out again
local lastN, lastW, lastFacing, lastRadius
local minimapFrame

local function GetMinimapPin(index)
	local pin = minimapPins[index]
	if not pin then
		pin = CreateFrame("Frame", nil, Minimap)
		pin:SetFrameLevel(Minimap:GetFrameLevel() + 3)
		pin:SetSize(DOT_SIZE, DOT_SIZE)
		local dot = pin:CreateTexture(nil, "OVERLAY")
		dot:SetAllPoints(pin)
		dot:SetTexture(DOT)
		pin.dot = dot
		minimapPins[index] = pin
	end
	return pin
end

local function RefreshNearby()
	wipe(nearby)
	isStale = true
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
	-- Most of the time there is nothing near, or nothing has moved.
	if #nearby == 0 and not isStale then
		return
	end
	local shown = 0
	local n, w = PlayerPosition()
	if n and #nearby > 0 then
		local radius = C_Minimap.GetViewRadius()
		local facing = GetCVarBool("rotateMinimap") and GetPlayerFacing() or 0
		if not isStale and n == lastN and w == lastW and facing == lastFacing and radius == lastRadius then
			return
		end
		lastN, lastW, lastFacing, lastRadius = n, w, facing, radius
		local scale = Minimap:GetWidth() / 2 / radius
		local cos, sin = math.cos(facing), math.sin(facing)

		for _, pool in ipairs(nearby) do
			if Distance(n, w, pool.n, pool.w) < radius * 0.92 then
				local x, y = (w - pool.w) * scale, (pool.n - n) * scale
				shown = shown + 1
				local pin = GetMinimapPin(shown)
				if pin.pool ~= pool or pin.colorVersion ~= colorVersion then
					pin.pool, pin.colorVersion = pool, colorVersion
					pin.dot:SetVertexColor(ChanceColor(SpawnChance(pool, GetServerTime())))
				end
				pin:ClearAllPoints()
				pin:SetPoint("CENTER", Minimap, "CENTER", x * cos + y * sin, y * cos - x * sin)
				pin:Show()
			end
		end
	end
	for index = shown + 1, #minimapPins do
		minimapPins[index]:Hide()
	end
	isStale = false
end

local function Recolor()
	colorVersion = colorVersion + 1
	isStale = true
end

local function StartMinimap()
	local sinceNearby, sincePlace, sinceColor = NEARBY_INTERVAL, 0, 0
	minimapFrame = CreateFrame("Frame", nil, Minimap)
	minimapFrame:SetScript("OnUpdate", function(_, elapsed)
		sinceNearby, sincePlace, sinceColor = sinceNearby + elapsed, sincePlace + elapsed, sinceColor + elapsed
		if sinceNearby >= NEARBY_INTERVAL then
			sinceNearby = 0
			RefreshNearby()
		end
		if sinceColor >= COLOR_INTERVAL then
			sinceColor = 0
			Recolor()
		end
		if sincePlace >= PLACE_INTERVAL then
			sincePlace = 0
			UpdateMinimap()
		end
	end)
end

-- World map -------------------------------------------------------------------

local mapPins = {}

local function DescribeChance(pool, now)
	local chance = SpawnChance(pool, now)
	local text = chance >= 0.65 and "Probably up" or chance <= 0.35 and "Probably not up" or "Could be up"
	if not pool.fished then
		return text
	end
	local minutes = math.floor((now - pool.fished) / 60)
	if minutes < 120 then
		return ("%s - fished %d min ago"):format(text, minutes)
	end
	return ("%s - fished %d hours ago"):format(text, math.floor(minutes / 60))
end

local function GetMapPin(index)
	local pin = mapPins[index]
	if not pin then
		pin = CreateFrame("Frame", nil, WorldMapFrame:GetCanvas())
		pin:SetFrameLevel(MAP_PIN_LEVEL)
		pin:SetSize(MAP_DOT_SIZE, MAP_DOT_SIZE)
		local dot = pin:CreateTexture(nil, "OVERLAY")
		dot:SetAllPoints(pin)
		dot:SetTexture(DOT)
		pin.dot = dot
		pin:SetScript("OnEnter", function(self)
			local now = GetServerTime()
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.pool.name)
			GameTooltip:AddLine(DescribeChance(self.pool, now), ChanceColor(SpawnChance(self.pool, now)))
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
	local now = GetServerTime()
	local uiMap = WorldMapFrame:GetMapID()
	if uiMap and not db.hidden then
		for map, pools in pairs(db.maps) do
			for _, pool in ipairs(pools) do
				local _, position = C_Map.GetMapPosFromWorldPos(map, CreateVector2D(pool.n, pool.w), uiMap)
				if position and position.x > 0 and position.x < 1 and position.y > 0 and position.y < 1 then
					shown = shown + 1
					local pin = GetMapPin(shown)
					pin.pool, pin.x, pin.y = pool, position.x, position.y
					pin.dot:SetVertexColor(ChanceColor(SpawnChance(pool, now)))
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
	Recolor()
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
	local n, w, map = PlayerPosition()
	if n then
		hovered = { name = name, time = GetTime(), n = n, w = w }
		-- It is up right now.
		local known = FindNearest(map, n, w, SEEN_RANGE, name)
		local isFishingIt = current and current.pool == known and GetTime() - current.active < FISHING_LOCKOUT
		if known and not isFishingIt then
			local now = GetServerTime()
			local seen = known.seen or 0
			-- The tooltip repeats while the mouse rests there; once a minute will do.
			if seen <= (known.fished or 0) or now - seen >= COLOR_INTERVAL then
				known.seen = now
				Recolor()
			end
		end
	end
end

function ns.OnFishingCast()
	local n, w, map = PlayerPosition()
	local facing = GetPlayerFacing()
	if n and IsReadable(facing) then
		cast = { n = n, w = w, map = map, facing = facing }
		if current and Distance(current.n, current.w, n, w) < HOVER_RANGE then
			current.active = GetTime()
		end
	else
		cast = nil
	end
end

-- Nothing says when a pool runs out, so each catch counts as possibly its last.
local function MarkFished(pool)
	pool.fished = GetServerTime()
	pool.quick = ns.IsQuickRespawnZone() or nil
end

-- More catches from the pool already being fished, without hovering it again.
local function ContinuePool()
	if
		current
		and current.catches < MAX_CATCHES
		and GetTime() - current.time < SAME_POOL_TIME
		and Distance(current.n, current.w, cast.n, cast.w) < HOVER_RANGE
	then
		current.time, current.active, current.catches = GetTime(), GetTime(), current.catches + 1
		MarkFished(current.pool)
		Refresh()
	end
end

-- Returns the pool's name when this catch put a new one on the map.
function ns.OnFishingCatch()
	local pool, from = hovered, cast
	if not from then
		return
	end
	-- One hover adds one catch, so fishing on after the pool is gone adds nothing.
	hovered = nil
	if not pool or GetTime() - pool.time > HOVER_TIME or Distance(pool.n, pool.w, from.n, from.w) > HOVER_RANGE then
		ContinuePool()
		return
	end

	local n = from.n + math.cos(from.facing) * CAST_DISTANCE
	local w = from.w + math.sin(from.facing) * CAST_DISTANCE
	local known = FindNearest(from.map, n, w, MERGE_RANGE, pool.name)
	local saved = known
	if known then
		-- Averaging casts from different sides closes in on the real spot.
		known.catches = known.catches + 1
		known.n = known.n + (n - known.n) / known.catches
		known.w = known.w + (w - known.w) / known.catches
	else
		saved = { n = n, w = w, name = pool.name, catches = 1 }
		db.maps[from.map] = db.maps[from.map] or {}
		table.insert(db.maps[from.map], saved)
	end
	current = { pool = saved, time = GetTime(), active = GetTime(), catches = 1, n = from.n, w = from.w }
	MarkFished(saved)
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
