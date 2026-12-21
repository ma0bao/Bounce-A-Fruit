--!strict
-- Bounce tables. Tables are shared: any player can use any table, and each
-- player sees only their own fruit, which the client draws (FruitController).
-- The server builds a school lunch table on each station and tags its Pad.
--
-- If Workspace already has Map/Plots (built in Studio from the map doc), every
-- child Model with a BasePart named "Pad" becomes a station, and the stand is
-- lunch table is built on the Pad's top face. Otherwise a placeholder Orchard is built after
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

-- A school lunch table with benches on both sides. The fruit bounces on the
-- middle of the tabletop, which is 3 studs off the ground.
-- GUESS: placeholder until the Blender lunch table lands; a "BounceStand"
-- model already on the station is kept as is (the fruit stands on its part
-- named Config.STAND_TOP_NAME).
local TABLE_LENGTH = 12
local TABLE_WIDTH = 7.6 -- as the Blender lunch table; fits the forks' 6 stud spread
local TOP_THICKNESS = 0.4
local BENCH_HEIGHT = 1.7
local BENCH_WIDTH = 1.4
local BENCH_GAP = 0.5 -- between the tabletop edge and the bench
local TOP_COLOR = Color3.fromRGB(235, 215, 170) -- wood-look laminate
local EDGE_COLOR = Color3.fromRGB(200, 90, 70)
local BENCH_COLOR = Color3.fromRGB(70, 140, 220)
local FRAME_COLOR = Color3.fromRGB(150, 155, 165)

local function buildStand(tableModel: Model, pad: BasePart)
	if tableModel:FindFirstChild("BounceStand") then
		return
	end
	local base = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
	local stand = Instance.new("Model")
	stand.Name = "BounceStand" -- the lunch table; the client looks for this name
	local topY = Config.STAND_HEIGHT

	part({
		Name = Config.STAND_TOP_NAME,
		Size = Vector3.new(TABLE_LENGTH, TOP_THICKNESS, TABLE_WIDTH),
		CFrame = base * CFrame.new(0, topY - TOP_THICKNESS / 2, 0),
		Color = TOP_COLOR,
		Material = Enum.Material.SmoothPlastic,
		Parent = stand,
	})
	part({
		Name = "Edge",
		Size = Vector3.new(TABLE_LENGTH + 0.2, TOP_THICKNESS * 0.6, TABLE_WIDTH + 0.2),
		CFrame = base * CFrame.new(0, topY - TOP_THICKNESS * 0.7, 0),
		Color = EDGE_COLOR,
		Material = Enum.Material.SmoothPlastic,
		Parent = stand,
	})

	-- Folding-table frame: a leg pair near each end, joined by a foot bar
	-- that also carries the benches.
	local legHeight = topY - TOP_THICKNESS
	local benchZ = TABLE_WIDTH / 2 + BENCH_GAP + BENCH_WIDTH / 2
	for _, x in { -TABLE_LENGTH / 2 + 1.2, TABLE_LENGTH / 2 - 1.2 } do
		for _, z in { -TABLE_WIDTH / 2 + 0.5, TABLE_WIDTH / 2 - 0.5 } do
			part({
				Name = "Leg",
				Size = Vector3.new(0.25, legHeight, 0.25),
				CFrame = base * CFrame.new(x, legHeight / 2, z),
				Color = FRAME_COLOR,
				Material = Enum.Material.Metal,
				Parent = stand,
			})
		end
		part({
			Name = "FootBar",
			Size = Vector3.new(0.3, 0.25, benchZ * 2 + BENCH_WIDTH),
			CFrame = base * CFrame.new(x, 0.125, 0),
			Color = FRAME_COLOR,
			Material = Enum.Material.Metal,
			Parent = stand,
		})
		for _, side in { -1, 1 } do
			part({
				Name = "BenchPost",
				Size = Vector3.new(0.25, BENCH_HEIGHT - 0.3, 0.25),
				CFrame = base * CFrame.new(x, (BENCH_HEIGHT - 0.3) / 2, side * benchZ),
				Color = FRAME_COLOR,
				Material = Enum.Material.Metal,
				Parent = stand,
			})
		end
	end

	for _, side in { -1, 1 } do
		part({
			Name = "Bench",
			Size = Vector3.new(TABLE_LENGTH - 0.5, 0.3, BENCH_WIDTH),
			CFrame = base * CFrame.new(0, BENCH_HEIGHT - 0.15, side * benchZ),
			Color = BENCH_COLOR,
			Material = Enum.Material.SmoothPlastic,
			Parent = stand,
		})
	end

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
	-- Face the tables (+Z), so players see them as soon as they spawn.
	spawn.CFrame = CFrame.lookAt(Vector3.new(0, 0.5, 0), Vector3.new(0, 0.5, 1))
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
