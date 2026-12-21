--!strict
-- Bounce tables. Tables are shared: any player can use any table, and each
-- player sees only their own fruit, which the client draws (FruitController).
-- The server builds a bounce stand on each table and tags its Pad.
--
-- If Workspace already has Map/Plots (built in Studio from the map doc), every
-- child Model with a BasePart named "Pad" becomes a station, and the stand is
-- built on the Pad's top face. Otherwise a placeholder Orchard is built after
-- the map doc: 12 stations of 16 x 16 in a 4 x 3 grid, 16 studs apart, with
-- open sky above. GUESS: placeholder only.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local TABLE_SIZE = 16
local GAP = 16
local TABLE_HEIGHT = 0.4 -- a low station floor; the stand brings the pad to 3 studs
local COLUMNS = 4
local ROWS = 3
local ORCHARD_OFFSET = Vector3.new(0, 0, 70) -- grid centre, away from the spawn

local Tables = {}

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		if key ~= "Parent" then
			(p :: any)[key] = value
		end
	end
	p.Parent = props.Parent
	return p
end

local SPRING_COLOR = Color3.fromRGB(255, 210, 60)
local TOP_COLOR = Color3.fromRGB(255, 95, 140)
local RIM_COLOR = Color3.fromRGB(255, 255, 255)

-- A round squishy pad on a short pedestal (design doc "The bounce stand"):
-- about 5 studs across with its top 3 studs off the ground. The client
-- squishes the pad when its own fruit lands.
-- GUESS: placeholder until the Blender stand model lands; a "BounceStand"
-- model already on the station is kept as is.
local function buildStand(tableModel: Model, pad: BasePart)
	if tableModel:FindFirstChild("BounceStand") then
		return
	end
	local base = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
	local flat = CFrame.Angles(0, 0, math.rad(90)) -- cylinders lie along X
	local radius = Config.STAND_RADIUS
	local stand = Instance.new("Model")
	stand.Name = "BounceStand"

	local footHeight = 0.3
	part({
		Name = "Foot",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(footHeight, radius * 1.6, radius * 1.6),
		CFrame = base * CFrame.new(0, footHeight / 2, 0) * flat,
		Color = Color3.fromRGB(80, 90, 130),
		Material = Enum.Material.SmoothPlastic,
		Parent = stand,
	})

	local padThickness = 0.5
	local pedestalTop = Config.STAND_HEIGHT - padThickness - 0.5
	part({
		Name = "Pedestal",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(pedestalTop - footHeight, radius * 0.6, radius * 0.6),
		CFrame = base * CFrame.new(0, (footHeight + pedestalTop) / 2, 0) * flat,
		Color = Color3.fromRGB(110, 120, 170),
		Material = Enum.Material.SmoothPlastic,
		Parent = stand,
	})

	-- The spring under the pad: rings with gaps.
	for i = 1, 2 do
		part({
			Name = "Coil",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.12, radius * 1.3, radius * 1.3),
			CFrame = base * CFrame.new(0, pedestalTop + 0.5 * (i - 0.5) / 2, 0) * flat,
			Color = Color3.fromRGB(255, 210, 60),
			Material = Enum.Material.Metal,
			CanCollide = false,
			Parent = stand,
		})
	end

	local standTop = part({
		Name = Config.STAND_TOP_NAME,
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(padThickness, radius * 2, radius * 2),
		CFrame = base * CFrame.new(0, Config.STAND_HEIGHT - padThickness / 2, 0) * flat,
		Color = Color3.fromRGB(255, 95, 140),
		Material = Enum.Material.SmoothPlastic,
		Parent = stand,
	})
	part({
		Name = "Rim",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(padThickness * 0.6, radius * 2 + 0.3, radius * 2 + 0.3),
		CFrame = standTop.CFrame * CFrame.new(-0.05, 0, 0),
		Color = Color3.fromRGB(255, 255, 255),
		Material = Enum.Material.SmoothPlastic,
		Parent = stand,
	})

	stand.Parent = tableModel
end

local function setupTable(tableModel: Model, pad: BasePart)
	buildStand(tableModel, pad)
	CollectionService:AddTag(pad, Config.TABLE_TAG)
end

local function buildPlaceholderMap(): Folder
	local map = Instance.new("Folder")
	map.Name = "Map"

	part({
		Name = "Ground",
		Size = Vector3.new(400, 2, 400),
		CFrame = CFrame.new(0, -1, 0),
		Color = Color3.fromRGB(110, 180, 90),
		Material = Enum.Material.Grass,
		Parent = map,
	})

	local spawn = Instance.new("SpawnLocation")
	spawn.Anchored = true
	spawn.Size = Vector3.new(12, 1, 12)
	spawn.CFrame = CFrame.new(0, 0.5, 0)
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Parent = map

	local plotsFolder = Instance.new("Folder")
	plotsFolder.Name = "Plots"
	plotsFolder.Parent = map

	local pitch = TABLE_SIZE + GAP
	local index = 0
	for row = 1, ROWS do
		for column = 1, COLUMNS do
			index += 1
			local x = (column - (COLUMNS + 1) / 2) * pitch
			local z = (row - (ROWS + 1) / 2) * pitch
			local tableModel = Instance.new("Model")
			tableModel.Name = string.format("Table%02d", index)
			part({
				Name = "Pad",
				Size = Vector3.new(TABLE_SIZE, TABLE_HEIGHT, TABLE_SIZE),
				CFrame = CFrame.new(ORCHARD_OFFSET + Vector3.new(x, TABLE_HEIGHT / 2, z)),
				Color = Color3.fromRGB(245, 235, 215),
				Material = Enum.Material.SmoothPlastic,
				Parent = tableModel,
			})
			tableModel.Parent = plotsFolder
		end
	end

	map.Parent = workspace
	return map
end

function Tables.init()
	local map = workspace:FindFirstChild("Map")
	local plotsFolder = map and map:FindFirstChild("Plots")
	if not plotsFolder then
		plotsFolder = buildPlaceholderMap():FindFirstChild("Plots")
	end
	assert(plotsFolder, "Map/Plots missing")

	for _, child in plotsFolder:GetChildren() do
		local pad = child:FindFirstChild("Pad")
		if child:IsA("Model") and pad and pad:IsA("BasePart") then
			setupTable(child, pad)
		end
	end
end

return Tables
