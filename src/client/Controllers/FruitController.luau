--!strict
-- Draws the player's own fruit and turns input into requests. The fruit exists
-- only on this client: tables are shared, and each player sees only their own
-- fruit on whichever table they stand at.
--   Bounce: click or tap anywhere, Space or gamepad A, the BOUNCE button on phones.
--     resting -> launch; airborne near landing -> bounce (perfect in the Sweet Spot)
--   Throw fork: click or tap the fruit while it is in the air, F, or gamepad X.
--   No bounce after landing -> the fruit drops.
-- The server runs its own clock and has the final say; this is feel only.

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local ClientState = require(script.Parent.Parent.ClientState)

type Phase = "resting" | "airborne" | "dropping"

local R = Config.FRUIT_RADIUS
local FORK_HANDLE_LENGTH = 2.6
local DROP_DURATION = 0.7
local MIN_TAP_RADIUS_PX = 70 -- forgiving hit area for tapping the fruit on phones
local DESYNC_GRACE = 0.5
local TABLE_CHECK_INTERVAL = 0.25

local APPLE_COLOR = Color3.fromRGB(214, 40, 40)
local GOLDEN_COLOR = Color3.fromRGB(255, 200, 40)
local WHITE = Color3.new(1, 1, 1)
local YELLOW = Color3.fromRGB(255, 220, 70)
local GREEN = Color3.fromRGB(80, 255, 120)

local bounceRemote: RemoteEvent
local stabRemote: RemoteEvent

-- Local-only instances
local fruitModel: Model
local body: Part
local forkFolder: Folder
local sweetDisc: Part

local currentPad: BasePart? = nil
local rest = CFrame.identity
local lastTableCheck = 0

local phase: Phase = "resting"
local launchAt = 0
local flight = 1
local launchVelocity = 0
local gravity = 0
local dropStart = 0
local lastTapAt = 0
local lastStabAt = 0
local localForks = 0
local shownForks = 0
local shownMaterial = -1
local knownDrops = 0
local needsDraw = true

local FruitController = {}

-- Local fruit ---------------------------------------------------------------------

local function localPart(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CastShadow = true
	for key, value in props do
		if key ~= "Parent" then
			(p :: any)[key] = value
		end
	end
	p.Parent = props.Parent
	return p
end

local function buildFruit()
	fruitModel = Instance.new("Model")
	fruitModel.Name = "MyFruit"

	body = localPart({
		Name = "Body",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * R * 2,
		Color = APPLE_COLOR,
		Material = Enum.Material.SmoothPlastic,
		Parent = fruitModel,
	})
	fruitModel.PrimaryPart = body

	-- Parts on the fruit are welded to the anchored Body, so moving Body moves them.
	local stem = localPart({
		Name = "Stem",
		Anchored = false,
		Massless = true,
		Size = Vector3.new(0.25, 0.8, 0.25),
		CFrame = CFrame.new(0, R + 0.3, 0),
		Color = Color3.fromRGB(90, 60, 30),
		Parent = fruitModel,
	})
	local weld = Instance.new("Weld")
	weld.Part0 = body
	weld.Part1 = stem
	weld.C0 = CFrame.new(0, R + 0.3, 0)
	weld.Parent = stem

	forkFolder = Instance.new("Folder")
	forkFolder.Name = "Forks"
	forkFolder.Parent = fruitModel

	sweetDisc = localPart({
		Name = "SweetSpotDisc",
		Shape = Enum.PartType.Cylinder,
		CanQuery = false,
		CastShadow = false,
		Material = Enum.Material.Neon,
		Size = Vector3.new(0.1, 5, 5),
		Transparency = 0.8,
	})
end

-- Spread fork i over the fruit's upper half with a golden-angle spiral so
-- each new fork lands in a fresh spot.
local function forkDirection(index: number): Vector3
	local t = (index - 0.5) / Config.MAX_VISUAL_FORKS
	local y = 0.95 - t * 1.25
	local radius = math.sqrt(math.max(0, 1 - y * y))
	local theta = index * 2.399963
	return Vector3.new(math.cos(theta) * radius, y, math.sin(theta) * radius)
end

local function renderForks(count: number, materialLevel: number)
	count = math.clamp(count, 0, Config.MAX_VISUAL_FORKS)
	if materialLevel ~= shownMaterial or count < shownForks then
		forkFolder:ClearAllChildren()
		shownForks = 0
		shownMaterial = materialLevel
	end
	local materials = Config.FORK_MATERIALS
	local color = materials[math.clamp(materialLevel + 1, 1, #materials)].color
	for index = shownForks + 1, count do
		local direction = forkDirection(index)
		local offset = direction * (R + FORK_HANDLE_LENGTH / 2 - 0.4)
		local relative = CFrame.lookAt(offset, offset + direction)
		local handle = localPart({
			Name = `Fork{index}`,
			Anchored = false,
			Massless = true,
			CanQuery = false,
			Size = Vector3.new(0.2, 0.2, FORK_HANDLE_LENGTH),
			CFrame = body.CFrame * relative,
			Color = color,
			Material = Enum.Material.Metal,
		})
		local weld = Instance.new("Weld")
		weld.Part0 = body
		weld.Part1 = handle
		weld.C0 = relative
		weld.Parent = handle
		handle.Parent = forkFolder
	end
	shownForks = count
end

-- Tables --------------------------------------------------------------------------

local function nearestPad(): BasePart?
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil
	end
	local best: BasePart? = nil
	local bestDistance = Config.TABLE_USE_RANGE
	for _, pad in CollectionService:GetTagged(Config.TABLE_TAG) do
		if pad:IsA("BasePart") and pad:IsDescendantOf(workspace) then
			local flat = (pad.Position - root.Position) * Vector3.new(1, 0, 1)
			if flat.Magnitude <= bestDistance then
				best = pad
				bestDistance = flat.Magnitude
			end
		end
	end
	return best
end

-- Move the resting fruit to the table we're standing at, or hide it.
local function updateTable()
	local pad = nearestPad()
	if pad == currentPad then
		return
	end
	currentPad = pad
	if pad then
		local surface = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
		rest = surface * CFrame.new(0, Config.FORK_BED_HEIGHT + R - 0.4, 0)
		sweetDisc.CFrame = surface
			* CFrame.new(0, Config.FORK_BED_HEIGHT + 0.05, 0)
			* CFrame.Angles(0, 0, math.rad(90))
		fruitModel.Parent = workspace
		sweetDisc.Parent = workspace
		needsDraw = true
	else
		fruitModel.Parent = nil
		sweetDisc.Parent = nil
	end
end

-- Run -----------------------------------------------------------------------------

local function upgrades(): Types.UpgradeLevels
	local snapshot = ClientState.snapshot
	return if snapshot then snapshot.upgrades else {}
end

local function launch(now: number)
	local springLevel = RunLogic.level(upgrades(), "Springiness")
	phase = "airborne"
	launchAt = now
	launchVelocity = RunLogic.launchVelocity(springLevel)
	gravity = RunLogic.gravity(localForks)
	flight = RunLogic.flightTime(springLevel, localForks)
end

local function startDrop(now: number)
	phase = "dropping"
	dropStart = now
	ClientState.Feedback:Fire("drop")
end

local function resetToRest()
	phase = "resting"
	needsDraw = true
end

local function tapHitsFruit(screenPosition: Vector3): boolean
	local camera = workspace.CurrentCamera
	if not camera or not currentPad then
		return false
	end
	local center, onScreen = camera:WorldToScreenPoint(body.Position)
	if not onScreen then
		return false
	end
	local edge = camera:WorldToScreenPoint(body.Position + camera.CFrame.RightVector * R)
	local center2 = Vector2.new(center.X, center.Y)
	local radius =
		math.max(MIN_TAP_RADIUS_PX, (Vector2.new(edge.X, edge.Y) - center2).Magnitude * 1.4)
	return (Vector2.new(screenPosition.X, screenPosition.Y) - center2).Magnitude <= radius
end

-- Returns true if the input did something.
function FruitController.bounce(): boolean
	if not ClientState.snapshot or phase == "dropping" then
		return false
	end
	local now = os.clock()
	if phase == "resting" then
		updateTable()
		if not currentPad then
			ClientState.Feedback:Fire("noTable")
			return false
		end
		lastTapAt = now
		launch(now)
		bounceRemote:FireServer(false)
		return true
	end
	local result = RunLogic.classifyTap(now - launchAt, flight, 0)
	if result == "good" or result == "perfect" then
		lastTapAt = now
		launch(now)
		bounceRemote:FireServer(result == "perfect")
		ClientState.Feedback:Fire(result)
		return true
	end
	return false
end

function FruitController.stab(): boolean
	if phase ~= "airborne" then
		return false
	end
	local now = os.clock()
	if now - lastStabAt < Config.STAB_COOLDOWN then
		return false
	end
	if localForks >= RunLogic.quiverSize(RunLogic.level(upgrades(), "Quiver")) then
		ClientState.Feedback:Fire("full")
		return false
	end
	lastStabAt = now
	localForks += 1
	renderForks(localForks, RunLogic.level(upgrades(), "ForkMaterial"))
	stabRemote:FireServer()
	ClientState.Feedback:Fire("stab")
	return true
end

-- A click or tap in the world: on the flying fruit it throws a fork
-- (unless the fruit is about to land, when bouncing matters more).
local function onPointer(screenPosition: Vector3)
	if phase == "airborne" and tapHitsFruit(screenPosition) then
		local result = RunLogic.classifyTap(os.clock() - launchAt, flight, 0)
		if result == "early" then
			FruitController.stab()
			return
		end
	end
	FruitController.bounce()
end

-- Drawing -------------------------------------------------------------------------

local function updateDisc(now: number)
	local color, transparency = WHITE, 0.8
	if phase == "airborne" then
		local fromLanding = (now - launchAt) - flight
		if math.abs(fromLanding) <= Config.SWEET_SPOT then
			color, transparency = GREEN, 0.15
		elseif fromLanding >= -Config.EARLY_WINDOW and fromLanding <= Config.LATE_WINDOW then
			color, transparency = YELLOW, 0.35
		end
	end
	sweetDisc.Color = color
	sweetDisc.Transparency = transparency
end

local function draw(now: number)
	if phase == "resting" and now - lastTableCheck >= TABLE_CHECK_INTERVAL then
		lastTableCheck = now
		updateTable()
	end
	if not currentPad then
		return
	end

	local height = 0
	local sideways = 0
	if phase == "airborne" then
		local t = now - launchAt
		if t > flight + Config.LATE_WINDOW then
			startDrop(now)
		elseif t < flight then
			height = launchVelocity * t - gravity * t * t / 2
		end
	end
	if phase == "dropping" then
		local alpha = (now - dropStart) / DROP_DURATION
		if alpha >= 1 then
			resetToRest()
		else
			-- Roll off the fork bed and sink below the table.
			sideways = alpha * 5
			height = -alpha * alpha * 6
		end
	end

	-- More forks, more wobble.
	local wobble = math.min(0.4, localForks * 0.02) * math.sin(now * 9)
	local spin = if phase == "airborne" then (now - launchAt) * 2 else 0

	if phase == "resting" and wobble == 0 and not needsDraw then
		return
	end
	needsDraw = false
	body.CFrame = rest * CFrame.new(sideways, height, 0) * CFrame.Angles(wobble, spin, wobble * 0.5)
	updateDisc(now)
end

-- Snapshot reconciliation --------------------------------------------------------

local function onSnapshot(snapshot: Types.StateSnapshot, _previous: Types.StateSnapshot?)
	local run = snapshot.run
	localForks = run.forks
	renderForks(run.forks, RunLogic.level(snapshot.upgrades, "ForkMaterial"))
	body.Color = if run.golden then GOLDEN_COLOR else APPLE_COLOR
	body.Material = if run.golden then Enum.Material.Foil else Enum.Material.SmoothPlastic

	local now = os.clock()
	if run.drops > knownDrops and phase == "airborne" then
		-- The server saw a drop before our own animation did (late tap).
		startDrop(now)
	elseif run.phase == "resting" and phase == "airborne" and now - lastTapAt > DESYNC_GRACE then
		resetToRest()
	end
	knownDrops = run.drops
	needsDraw = true
end

-- Lifecycle -----------------------------------------------------------------------

function FruitController.init()
	bounceRemote = Net.event("Bounce")
	stabRemote = Net.event("Stab")
	buildFruit()
	ClientState.Changed:Connect(onSnapshot)
	ClientState.ResetFruit:Connect(resetToRest)
	if ClientState.snapshot then
		onSnapshot(ClientState.snapshot, nil)
	end
end

function FruitController.start()
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed then
			return
		end
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			onPointer(input.Position)
		end
	end)

	-- Keyboard and gamepad. Binding Space above default priority means Space
	-- bounces instead of jumping.
	ContextActionService:BindActionAtPriority("BounceFruit", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			FruitController.bounce()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)

	ContextActionService:BindActionAtPriority("ThrowFork", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			FruitController.stab()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.F, Enum.KeyCode.ButtonX)

	RunService.RenderStepped:Connect(function()
		draw(os.clock())
	end)
end

return FruitController
