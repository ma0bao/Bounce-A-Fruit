--!strict
-- Bounce tables. Tables are shared: any player can use any table, and each
-- player sees only their own fruit, which the client draws (FruitController).
-- The server only builds the fork bed on each table and tags its Pad.
--
-- If Workspace already has Map/Plots (built in Studio from the map doc), every
-- child Model with a BasePart named "Pad" becomes a table. Otherwise a
-- placeholder Orchard is built: 12 tables of 16 x 16 studs in a 4 x 3 grid with
-- 8-stud paths, after the map doc's Zone 1 template. GUESS: placeholder only.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local TABLE_SIZE = 16
local PATH_WIDTH = 8
local COLUMNS = 4
local ROWS = 3
local ORCHARD_OFFSET = Vector3.new(0, 0, 60) -- grid centre, away from the spawn

local METAL = Color3.fromRGB(200, 205, 212)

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

-- One upward-pointing fork: handle, neck and four tines.
local function buildBedFork(parent: Instance, base: CFrame)
	local handleHeight = Config.FORK_BED_HEIGHT - 1
	part({
		Name = "Handle",
		Size = Vector3.new(0.3, handleHeight, 0.3),
		CFrame = base * CFrame.new(0, handleHeight / 2, 0),
		Color = METAL,
		Material = Enum.Material.Metal,
		Parent = parent,
	})
	part({
		Name = "Neck",
		Size = Vector3.new(1, 0.2, 0.3),
		CFrame = base * CFrame.new(0, handleHeight, 0),
		Color = METAL,
		Material = Enum.Material.Metal,
		Parent = parent,
	})
	for i = 0, 3 do
		part({
			Name = "Tine",
			Size = Vector3.new(0.12, 1, 0.12),
			CFrame = base * CFrame.new(-0.42 + i * 0.28, handleHeight + 0.5, 0),
			Color = METAL,
			Material = Enum.Material.Metal,
			Parent = parent,
		})
	end
end

local function setupTable(tableModel: Model, pad: BasePart)
	local surface = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
	local bed = Instance.new("Model")
	bed.Name = "ForkBed"
	for _, offset in
		{
			Vector2.new(0, 0),
			Vector2.new(1.4, 0),
			Vector2.new(-1.4, 0),
			Vector2.new(0, 1.2),
			Vector2.new(0, -1.2),
		}
	do
		buildBedFork(bed, surface * CFrame.new(offset.X, 0, offset.Y))
	end
	bed.Parent = tableModel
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

	local pitch = TABLE_SIZE + PATH_WIDTH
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
				Size = Vector3.new(TABLE_SIZE, 1, TABLE_SIZE),
				CFrame = CFrame.new(ORCHARD_OFFSET + Vector3.new(x, 0.5, z)),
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
