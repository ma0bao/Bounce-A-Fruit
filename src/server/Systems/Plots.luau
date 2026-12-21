--!strict
-- Placeholder world: a ring of plots, each with a bed of upward forks and a
-- fruit resting on top. Players get a plot on join; forks they buy are stuck
-- into their fruit as visible parts.
--
-- GUESS: layout and sizes are stand-ins until the map design and Blender
-- models land. If Workspace already has Map/Plots (built in Studio), we use
-- those plots and only build the fruit and fork bed on each one.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

type Plot = {
	model: Model,
	pad: BasePart,
	fruitBody: BasePart,
	forkFolder: Folder,
	sign: TextLabel,
	owner: Player?,
}

local FRUIT_RADIUS = 2
local FORK_BED_HEIGHT = 3.5 -- top of the tines above the pad surface
local FORK_HANDLE_LENGTH = 2.6

local plots: { Plot } = {}
local plotByPlayer: { [Player]: Plot } = {}

local Plots = {}

-- Builders --------------------------------------------------------------------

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

local METAL = Color3.fromRGB(200, 205, 212)
local APPLE_COLOR = Color3.fromRGB(214, 40, 40)
local GOLDEN_COLOR = Color3.fromRGB(255, 200, 40)

-- One upward-pointing fork: handle plus four tines.
local function buildBedFork(parent: Instance, base: CFrame)
	local handleHeight = FORK_BED_HEIGHT - 1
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

local function buildFruit(plotModel: Model, restCFrame: CFrame): (BasePart, Folder)
	local fruit = Instance.new("Model")
	fruit.Name = "Fruit"
	-- Small and always needed by the owner; keep it streamed in.
	fruit.ModelStreamingMode = Enum.ModelStreamingMode.Persistent

	local body = part({
		Name = "Body",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * FRUIT_RADIUS * 2,
		CFrame = restCFrame,
		Color = APPLE_COLOR,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Parent = fruit,
	})
	body:SetAttribute("RestCFrame", restCFrame)
	fruit.PrimaryPart = body

	-- Everything else on the fruit is welded to the anchored Body, so the
	-- client can move the whole fruit by setting Body.CFrame.
	local stem = part({
		Name = "Stem",
		Anchored = false,
		Massless = true,
		CanCollide = false,
		Size = Vector3.new(0.25, 0.8, 0.25),
		CFrame = restCFrame * CFrame.new(0, FRUIT_RADIUS + 0.3, 0),
		Color = Color3.fromRGB(90, 60, 30),
		Parent = fruit,
	})
	local weld = Instance.new("Weld")
	weld.Part0 = body
	weld.Part1 = stem
	weld.C0 = restCFrame:ToObjectSpace(stem.CFrame)
	weld.Parent = stem

	local forkFolder = Instance.new("Folder")
	forkFolder.Name = "Forks"
	forkFolder.Parent = fruit

	fruit.Parent = plotModel
	return body, forkFolder
end

local function buildSign(plotModel: Model, pad: BasePart): TextLabel
	local post = part({
		Name = "SignPost",
		Size = Vector3.new(6, 2, 0.5),
		CFrame = pad.CFrame * CFrame.new(0, pad.Size.Y / 2 + 1, pad.Size.Z / 2 - 1),
		Color = Color3.fromRGB(120, 85, 50),
		Material = Enum.Material.Wood,
		Parent = plotModel,
	})
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromScale(8, 1.5)
	gui.StudsOffset = Vector3.new(0, 2, 0)
	gui.MaxDistance = 120
	gui.Parent = post
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.TextScaled = true
	label.Font = Enum.Font.FredokaOne
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.3
	label.Text = "Empty plot"
	label.Parent = gui
	return label
end

local function setupPlot(plotModel: Model, pad: BasePart)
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
	bed.Parent = plotModel

	local rest = surface * CFrame.new(0, FORK_BED_HEIGHT + FRUIT_RADIUS - 0.4, 0)
	local body, forkFolder = buildFruit(plotModel, rest)
	local sign = buildSign(plotModel, pad)

	table.insert(plots, {
		model = plotModel,
		pad = pad,
		fruitBody = body,
		forkFolder = forkFolder,
		sign = sign,
		owner = nil,
	})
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

	for i = 1, Config.PLOT_COUNT do
		local angle = (i - 1) / Config.PLOT_COUNT * math.pi * 2
		local position = Vector3.new(math.cos(angle), 0, math.sin(angle)) * Config.PLOT_RING_RADIUS
		local plotModel = Instance.new("Model")
		plotModel.Name = `Plot{i}`
		-- Pad faces the spawn so the sign is on the far side.
		part({
			Name = "Pad",
			Size = Vector3.new(24, 1, 24),
			CFrame = CFrame.lookAt(position + Vector3.new(0, 0.5, 0), Vector3.new(0, 0.5, 0)),
			Color = Color3.fromRGB(245, 235, 215),
			Material = Enum.Material.SmoothPlastic,
			Parent = plotModel,
		})
		plotModel.Parent = plotsFolder
	end

	map.Parent = workspace
	return map
end

-- Fork visuals on the fruit ---------------------------------------------------

-- Spread fork i over the fruit's upper part with a golden-angle spiral so each
-- new fork lands in a fresh spot and positions never change between sessions.
local function forkDirection(index: number): Vector3
	local t = (index - 0.5) / Config.MAX_VISUAL_FORKS
	local y = 0.95 - t * 1.25 -- from near the top down to just below the equator
	local radius = math.sqrt(math.max(0, 1 - y * y))
	local theta = index * 2.399963 -- golden angle in radians
	return Vector3.new(math.cos(theta) * radius, y, math.sin(theta) * radius)
end

local function addFork(plot: Plot, index: number, color: Color3)
	local body = plot.fruitBody
	local rest = body:GetAttribute("RestCFrame") :: CFrame
	local direction = forkDirection(index)
	local center = rest.Position
	-- Handle points outward; its inner end sits just inside the skin.
	local midpoint = center + direction * (FRUIT_RADIUS + FORK_HANDLE_LENGTH / 2 - 0.4)
	local handle = part({
		Name = `Fork{index}`,
		Anchored = false,
		Massless = true,
		CanCollide = false,
		CanQuery = false,
		Size = Vector3.new(0.2, 0.2, FORK_HANDLE_LENGTH),
		CFrame = CFrame.lookAt(midpoint, midpoint + direction),
		Color = color,
		Material = Enum.Material.Metal,
	})
	local weld = Instance.new("Weld")
	weld.Part0 = body
	weld.Part1 = handle
	weld.C0 = rest:ToObjectSpace(handle.CFrame)
	weld.Parent = handle
	handle.Parent = plot.forkFolder
end

local function renderForks(plot: Plot, count: number, color: Color3)
	local shown = math.clamp(count, 0, Config.MAX_VISUAL_FORKS)
	local existing = plot.forkFolder:GetChildren()
	local current = #existing
	if current > shown then
		-- Drop the newest forks first so the survivors stay where they were.
		for _, fork in existing do
			local index = tonumber(string.match(fork.Name, "%d+"))
			if index and index > shown then
				fork:Destroy()
			end
		end
		current = shown
	end
	for index = current + 1, shown do
		addFork(plot, index, color)
	end
end

-- Public API ------------------------------------------------------------------

function Plots.getPlotName(player: Player): string?
	local plot = plotByPlayer[player]
	return if plot then plot.model.Name else nil
end

-- Give the player a free plot. Returns the plot's name, or nil if all are taken.
function Plots.assign(player: Player): string?
	local existing = plotByPlayer[player]
	if existing then
		return existing.model.Name
	end
	for _, plot in plots do
		if plot.owner == nil then
			plot.owner = player
			plotByPlayer[player] = plot
			plot.sign.Text = `{player.DisplayName}'s fruit`
			plot.fruitBody:SetAttribute("OwnerUserId", player.UserId)
			if player.Character then
				Plots.moveToPlot(player)
			end
			return plot.model.Name
		end
	end
	warn(`[Plots] no free plot for {player.Name}`)
	return nil
end

function Plots.release(player: Player)
	local plot = plotByPlayer[player]
	if not plot then
		return
	end
	plotByPlayer[player] = nil
	plot.owner = nil
	plot.sign.Text = "Empty plot"
	plot.fruitBody:SetAttribute("OwnerUserId", nil)
	plot.fruitBody.Color = APPLE_COLOR
	plot.fruitBody.Material = Enum.Material.SmoothPlastic
	plot.forkFolder:ClearAllChildren()
end

-- Show `count` forks stuck in the player's fruit.
function Plots.setForks(player: Player, count: number, color: Color3)
	local plot = plotByPlayer[player]
	if plot then
		renderForks(plot, count, color)
	end
end

function Plots.setGolden(player: Player, golden: boolean)
	local plot = plotByPlayer[player]
	if plot then
		plot.fruitBody.Color = if golden then GOLDEN_COLOR else APPLE_COLOR
		plot.fruitBody.Material = if golden then Enum.Material.Foil else Enum.Material.SmoothPlastic
	end
end

function Plots.moveToPlot(player: Player)
	local plot = plotByPlayer[player]
	local character = player.Character
	if not plot or not character then
		return
	end
	-- Stand in front of the fruit, facing it.
	local standAt = plot.pad.CFrame * CFrame.new(0, plot.pad.Size.Y / 2 + 3, -7)
	character:PivotTo(
		CFrame.lookAt(
			standAt.Position,
			Vector3.new(plot.fruitBody.Position.X, standAt.Position.Y, plot.fruitBody.Position.Z)
		)
	)
end

function Plots.init()
	local map = workspace:FindFirstChild("Map")
	local plotsFolder = map and map:FindFirstChild("Plots")
	if not plotsFolder then
		map = buildPlaceholderMap()
		plotsFolder = (map :: Folder):FindFirstChild("Plots")
	end
	assert(plotsFolder, "Map/Plots missing")

	local children = plotsFolder:GetChildren()
	table.sort(children, function(a, b)
		return a.Name < b.Name
	end)
	for _, child in children do
		local pad = child:FindFirstChild("Pad")
		if child:IsA("Model") and pad and pad:IsA("BasePart") then
			setupPlot(child, pad)
		end
	end
end

function Plots.start()
	Players.PlayerRemoving:Connect(Plots.release)
	local function hookCharacter(player: Player)
		player.CharacterAdded:Connect(function()
			task.defer(Plots.moveToPlot, player)
		end)
	end
	Players.PlayerAdded:Connect(hookCharacter)
	for _, player in Players:GetPlayers() do
		hookCharacter(player)
	end
end

return Plots
