--[[
	Audio Engine - overlapping cars (server)

	Source runs one physics step per tick. At 22 tick (45 ms; Valve tuned for 15) two cars can
	end up partly inside each other in one step. Once the hulls overlap, vphysics no longer treats
	them as touching: it only pushes the pair apart a little each step (IVP's rescue push), so the
	cars drove through each other as if nocollided, with handling model on or off.

	Every tick, every car (any prop_vehicle_jeep, registered or not) whose physics report an
	overlap (PhysObj:IsPenetrating) is matched with the other overlapping car whose box it's in,
	and the two get pushed apart along the shallowest axis of their boxes (flat: never up), at
	separateRate per inch of overlap past separateSkin, at most separateMax (AudioEngine.HANDLING).
	The lighter car moves more. Only speed still missing is added: a pair already flying apart is
	left alone. Costs one check per car per tick when nothing overlaps.
]]

local AudioEngine = AUDIO_ENGINE

local IsValid = IsValid
local CurTime = CurTime
local abs, sqrt, min = math.abs, math.sqrt, math.min

local CAR_CLASS = "prop_vehicle_jeep"
local INCHES_PER_METRE = 39.37
-- a car tilted further than this (flattened nose shorter) is on its side or roof: its flat box means nothing
local MIN_FLAT_LENGTH = 0.5

local cars = {}

local function isCar(entity)
	return IsValid(entity) and entity:GetClass():sub(1, #CAR_CLASS) == CAR_CLASS
end

for _, entity in ipairs(ents.FindByClass(CAR_CLASS .. "*")) do cars[entity] = true end

hook.Add("OnEntityCreated", "audio_engine_car_contact", function(entity)
	if isCar(entity) then cars[entity] = true end
end)

hook.Add("EntityRemoved", "audio_engine_car_contact", function(entity)
	cars[entity] = nil
end)

local hasPenetrationCheck = FindMetaTable("PhysObj").IsPenetrating ~= nil
if not hasPenetrationCheck then print("[audio_engine] PhysObj:IsPenetrating missing: overlapping cars aren't pushed apart") end

local function overlappingPhysics(vehicle)
	if not IsValid(vehicle) then return nil end
	local physics = vehicle:GetPhysicsObject()
	if not IsValid(physics) or not physics:IsPenetrating() then return nil end

	return physics
end

-- the car's box in the ground plane: centre, half lengths along its model x / y, those axes flattened
local function flatBoxOf(vehicle)
	local box = vehicle.audioContactBox or {}
	vehicle.audioContactBox = box
	local mins, maxs = vehicle:OBBMins(), vehicle:OBBMaxs()
	local centre = vehicle:LocalToWorld((mins + maxs) * 0.5)
	local forward, right = vehicle:GetForward(), vehicle:GetRight()
	local forwardLength = sqrt(forward.x * forward.x + forward.y * forward.y)
	local rightLength = sqrt(right.x * right.x + right.y * right.y)
	if forwardLength < MIN_FLAT_LENGTH or rightLength < MIN_FLAT_LENGTH then return nil end
	box.x, box.y = centre.x, centre.y
	box.halfX, box.halfY = (maxs.x - mins.x) * 0.5, (maxs.y - mins.y) * 0.5
	box.xAxisX, box.xAxisY = forward.x / forwardLength, forward.y / forwardLength
	box.yAxisX, box.yAxisY = right.x / rightLength, right.y / rightLength

	return box
end

local function projectedRadius(box, axisX, axisY)
	return box.halfX * abs(box.xAxisX * axisX + box.xAxisY * axisY)
		+ box.halfY * abs(box.yAxisX * axisX + box.yAxisY * axisY)
end

-- the overlap along one axis, and the axis turned to point from a to b
local function axisOverlap(a, b, offsetX, offsetY, axisX, axisY)
	local distance = offsetX * axisX + offsetY * axisY
	local depth = projectedRadius(a, axisX, axisY) + projectedRadius(b, axisX, axisY) - abs(distance)
	if distance < 0 then return depth, -axisX, -axisY end

	return depth, axisX, axisY
end

-- the shallowest overlap of two flat boxes (separating axis test): depth (inches), axis from a to b; nil if apart
local function overlapOf(a, b)
	local offsetX, offsetY = b.x - a.x, b.y - a.y
	local bestDepth, bestX, bestY = math.huge, 0, 0
	for axisIndex = 1, 4 do
		local owner = axisIndex <= 2 and a or b
		local alongX = axisIndex % 2 == 1
		local axisX = alongX and owner.xAxisX or owner.yAxisX
		local axisY = alongX and owner.xAxisY or owner.yAxisY
		local depth, signedX, signedY = axisOverlap(a, b, offsetX, offsetY, axisX, axisY)
		if depth <= 0 then return nil end
		if depth < bestDepth then bestDepth, bestX, bestY = depth, signedX, signedY end
	end

	return bestDepth, bestX, bestY
end

local function heightsOverlap(a, b)
	local minsA, maxsA = a:WorldSpaceAABB()
	local minsB, maxsB = b:WorldSpaceAABB()

	return minsA.z < maxsB.z and minsB.z < maxsA.z
end

local function separate(physicsA, physicsB, depth, axisX, axisY, settings)
	local wanted = min((depth - settings.separateSkin) * settings.separateRate, settings.separateMax * INCHES_PER_METRE)
	if wanted <= 0 then return false end
	local velocityA, velocityB = physicsA:GetVelocity(), physicsB:GetVelocity()
	local separating = (velocityB.x - velocityA.x) * axisX + (velocityB.y - velocityA.y) * axisY
	local missing = wanted - separating
	if missing <= 0 then return true end
	local massA = physicsA:IsMotionEnabled() and physicsA:GetMass() or 0
	local massB = physicsB:IsMotionEnabled() and physicsB:GetMass() or 0
	local totalMass = massA + massB
	if totalMass <= 0 then return false end
	-- the lighter car moves more; a frozen one not at all
	local shareA = massA > 0 and massB / totalMass or 0
	if massB <= 0 then shareA = 1 end
	local shareB = 1 - shareA
	if shareA > 0 then physicsA:AddVelocity(Vector(-axisX * missing * shareA, -axisY * missing * shareA, 0)) end
	if shareB > 0 then physicsB:AddVelocity(Vector(axisX * missing * shareB, axisY * missing * shareB, 0)) end

	return true
end

local function separatePair(vehicle, physics, box, other, settings, now)
	local otherPhysics = overlappingPhysics(other)
	-- (each pair once: both cars report the overlap, the lower index handles it)
	if not otherPhysics or other:EntIndex() <= vehicle:EntIndex() then return end
	local otherCentre = other:WorldSpaceCenter()
	local offsetX, offsetY = otherCentre.x - box.x, otherCentre.y - box.y
	local reach = vehicle:BoundingRadius() + other:BoundingRadius()
	if offsetX * offsetX + offsetY * offsetY > reach * reach or not heightsOverlap(vehicle, other) then return end
	local otherBox = flatBoxOf(other)
	if not otherBox then return end
	local depth, axisX, axisY = overlapOf(box, otherBox)
	if not depth or not separate(physics, otherPhysics, depth, axisX, axisY, settings) then return end
	-- the handling model lets go of both while they come apart (sv_handling)
	vehicle.audioCarContactAt, other.audioCarContactAt = now, now
end

local function separateFromOthers(vehicle, physics, settings, now)
	local box = flatBoxOf(vehicle)
	if not box then return end
	for other in pairs(cars) do separatePair(vehicle, physics, box, other, settings, now) end
end

hook.Add("Tick", "audio_engine_car_contact", function()
	if not hasPenetrationCheck then return end
	local settings = AudioEngine.HANDLING
	if settings.separateMax <= 0 or settings.separateRate <= 0 then return end
	local now = CurTime()
	for vehicle in pairs(cars) do
		local physics = overlappingPhysics(vehicle)
		if physics then separateFromOthers(vehicle, physics, settings, now) end
	end
end)
