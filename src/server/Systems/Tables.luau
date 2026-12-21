--!strict
-- Bounce tables. Tables are shared: any player can use any table, and each
-- player sees only their own fruit, which the client draws (FruitController).
-- The server only tags each table's Pad.
--
-- If Workspace already has Map/Plots (built in Studio from the map doc), every
-- child Model with a BasePart named "Pad" becomes a table; the Pad's top face
-- is the table top. Otherwise a placeholder Orchard is built after the map
-- doc: 12 waist-high (3 stud) tables of 16 x 16, 16 studs apart, in a 4 x 3
-- grid with open sky above. GUESS: placeholder only.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local TABLE_SIZE = 16
local GAP = 16
local TABLE_HEIGHT = 3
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

local function setupTable(pad: BasePart)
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
			setupTable(pad)
		end
	end
end

return Tables
