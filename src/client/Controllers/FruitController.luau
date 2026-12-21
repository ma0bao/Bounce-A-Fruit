--!strict
-- Simulates and draws the player's own fruit, and turns input into requests.
--   Bounce: click or tap anywhere, Space or gamepad A on PC, the Bounce button on phones.
--     resting -> launch; airborne near landing -> bounce (perfect in the Sweet Spot)
--   Throw fork: click or tap the fruit while it is in the air, or F on PC.
--   No bounce after landing -> the fruit drops.
-- The server runs its own clock and has the final say; this is feel only.

local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local ClientState = require(script.Parent.Parent.ClientState)

type Phase = "resting" | "airborne" | "dropping"

local FRUIT_RADIUS = 2
local DROP_DURATION = 0.7
local MIN_TAP_RADIUS_PX = 70 -- forgiving hit area for tapping the fruit on phones
local DESYNC_GRACE = 0.5

local bounceRemote: RemoteEvent
local stabRemote: RemoteEvent

local body: BasePart? = nil
local fruitModel: Instance? = nil
local rest = CFrame.identity
local boundPlot: string? = nil
local sweetDisc: Part? = nil

local phase: Phase = "resting"
local launchAt = 0
local flight = 1
local launchVelocity = 0
local gravity = 0
local dropStart = 0
local lastTapAt = 0
local lastStabAt = 0
local localForks = 0
local knownDrops = 0
local needsDraw = true

local FruitController = {}

-- Binding to our plot's fruit ---------------------------------------------------

local function makeSweetDisc(): Part
	local disc = Instance.new("Part")
	disc.Name = "SweetSpotDisc"
	disc.Shape = Enum.PartType.Cylinder
	disc.Anchored = true
	disc.CanCollide = false
	disc.CanQuery = false
	disc.CanTouch = false
	disc.CastShadow = false
	disc.Material = Enum.Material.Neon
	disc.Size = Vector3.new(0.1, 5, 5)
	disc.Transparency = 0.7
	disc.Parent = workspace
	return disc
end

local function bind(plotName: string)
	if boundPlot == plotName then
		return
	end
	boundPlot = plotName
	task.spawn(function()
		local map = workspace:WaitForChild("Map", 10)
		local plots = map and map:WaitForChild("Plots", 10)
		local plot = plots and plots:WaitForChild(plotName, 10)
		local fruit = plot and plot:WaitForChild("Fruit", 10)
		local fruitBody = fruit and fruit:WaitForChild("Body", 10)
		if not fruitBody or not fruitBody:IsA("BasePart") then
			warn(`[FruitController] could not find fruit for {plotName}`)
			return
		end
		local restAttr = fruitBody:GetAttribute("RestCFrame")
		if typeof(restAttr) ~= "CFrame" then
			return
		end
		body = fruitBody
		fruitModel = fruit
		rest = restAttr
		phase = "resting"
		needsDraw = true

		local disc = sweetDisc or makeSweetDisc()
		sweetDisc = disc
		-- Flat disc just under the fruit's lowest point, on top of the tines.
		disc.CFrame = rest
			* CFrame.new(0, -FRUIT_RADIUS + 0.45, 0)
			* CFrame.Angles(0, 0, math.rad(90))
	end)
end

-- Run helpers -------------------------------------------------------------------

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
	local fruitBody = body
	local camera = workspace.CurrentCamera
	if not fruitBody or not camera then
		return false
	end
	local center, onScreen = camera:WorldToScreenPoint(fruitBody.Position)
	if not onScreen then
		return false
	end
	local edge =
		camera:WorldToScreenPoint(fruitBody.Position + camera.CFrame.RightVector * FRUIT_RADIUS)
	local radius = math.max(
		MIN_TAP_RADIUS_PX,
		(Vector2.new(edge.X, edge.Y) - Vector2.new(center.X, center.Y)).Magnitude * 1.4
	)
	return (Vector2.new(screenPosition.X, screenPosition.Y) - Vector2.new(center.X, center.Y)).Magnitude
		<= radius
end

-- Returns true if the input did something.
function FruitController.bounce(): boolean
	if not body or not ClientState.snapshot or phase == "dropping" then
		return false
	end
	local now = os.clock()
	if phase == "resting" then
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
	if not body or phase ~= "airborne" then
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

-- Drawing -----------------------------------------------------------------------

local WHITE = Color3.new(1, 1, 1)
local YELLOW = Color3.fromRGB(255, 220, 70)
local GREEN = Color3.fromRGB(80, 255, 120)

local function updateDisc(now: number)
	local disc = sweetDisc
	if not disc then
		return
	end
	local color, transparency = WHITE, 0.8
	if phase == "airborne" then
		local fromLanding = (now - launchAt) - flight
		if math.abs(fromLanding) <= Config.SWEET_SPOT then
			color, transparency = GREEN, 0.15
		elseif fromLanding >= -Config.EARLY_WINDOW and fromLanding <= Config.LATE_WINDOW then
			color, transparency = YELLOW, 0.35
		end
	end
	disc.Color = color
	disc.Transparency = transparency
end

local function draw(now: number)
	local fruitBody = body
	if not fruitBody then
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
	fruitBody.CFrame = rest
		* CFrame.new(sideways, height, 0)
		* CFrame.Angles(wobble, spin, wobble * 0.5)
end

-- Snapshot reconciliation ------------------------------------------------------

local function onSnapshot(snapshot: Types.StateSnapshot, _previous: Types.StateSnapshot?)
	if snapshot.plotName then
		bind(snapshot.plotName)
	end
	localForks = snapshot.run.forks

	local now = os.clock()
	if snapshot.run.drops > knownDrops and phase == "airborne" then
		-- The server saw a drop before our own animation did (late tap).
		startDrop(now)
	elseif
		snapshot.run.phase == "resting"
		and phase == "airborne"
		and now - lastTapAt > DESYNC_GRACE
	then
		resetToRest()
	end
	knownDrops = snapshot.run.drops
	needsDraw = true
end

-- Lifecycle ---------------------------------------------------------------------

function FruitController.init()
	bounceRemote = Net.event("Bounce")
	stabRemote = Net.event("Stab")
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

	-- Keyboard and gamepad. Binding Space here (above default priority) means
	-- Space bounces instead of jumping.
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
		local now = os.clock()
		draw(now)
		updateDisc(now)
	end)
end

return FruitController
