--!strict
-- Draws the player's own bouncer (a fruit on fork legs, on the bounce stand of
-- the nearest station) and turns taps into requests. The bouncer exists only
-- on this client: stations are shared, and each player sees only their own fruit.
--
-- The fruit always hops. A tap (click, tap, Space, gamepad A, the BOING
-- button) during a hop turns the next landing into a BOING. Holding auto-taps.
-- A ring shrinks onto the fruit's shadow as it falls; tapping when they meet
-- is a PERFECT. Every bounce starts from the pad, so the motion never skips.
--
-- Client and server run the same hop chain (RunLogic.nextHop, shared seed);
-- the server has the final say and we resync if we ever disagree.
-- Effects and the tutorial listen to ClientState signals instead of editing this.

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local ClientState = require(script.Parent.Parent.ClientState)

local LEG_THICKNESS = 0.14
local TIP_CLEARANCE = LEG_THICKNESS / 2 + 0.03 -- leg tips rest on the pad, never in it
local TABLE_CHECK_INTERVAL = 0.25
local RING_START_SCALE = 1.35 -- the ring starts this much wider than the pad
local AUTO_TAP_LEAD = 0.05 -- holding taps this long before landing (a Good)
local HEIGHT_HISTORY = 32

local APPLE_COLOR = Color3.fromRGB(220, 40, 45)
local STEM_COLOR = Color3.fromRGB(90, 60, 30)
local RING_IDLE = Color3.fromRGB(255, 255, 255)
local RING_PERFECT = Color3.fromRGB(80, 255, 120)
local RING_GOOD = Color3.fromRGB(255, 220, 70)

local remotes: { [string]: RemoteEvent } = {}

-- Look of the fruit (the Fruit Stand's catalog may change it).
local R = Config.FRUIT_RADIUS
local fruitColor = APPLE_COLOR
local accentColor = STEM_COLOR

-- Local-only instances
local fruitModel: Model
local body: Part
local bodyMesh: SpecialMesh
local stem: Part
local ring: Part
local legParts: { [number]: Part } = {}
local flyingLegs: { BasePart } = {}
local legsBackAt = 0

-- The station we're at
local currentPad: BasePart? = nil
local standParts: { { part: BasePart, rest: CFrame } } = {}
local floorY = 0
local surface = CFrame.identity -- pad top centre, upright
local standRadius = Config.STAND_RADIUS
local lastTableCheck = 0

-- The hop chain (mirrors the server's)
local running = false
local seed = 0
local hopState: RunLogic.HopState =
	{ hop = 0, height = Config.IDLE_HOP_HEIGHT, mega = false, combo = 0, sugar = 0 }
local launchedAt = 0
local queuedTap: boolean? = nil -- tap waiting for this hop's landing (true = Perfect)
local heights: { [number]: number } = {}
local lastKind: Types.HopKind = "idle"
local restartPending = false

-- Input and feel
local held = false
local impact = 0 -- 0..1 squash impulse, decays after each landing

-- Legs
local slotCount = 0
local shownMaterial = -1

local FruitController = {}

-- Geometry ------------------------------------------------------------------------------

local function centerHeight(): number
	return 0.5 * R + Config.LEG_DROP
end

-- Leg i of n, relative to the fruit centre: (root, tip, outward direction).
local function legEnds(i: number, n: number): (Vector3, Vector3, Vector3)
	local angle = (i - 1) / n * math.pi * 2
	local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
	local root = dir * (0.85 * R) + Vector3.new(0, -0.5 * R, 0)
	local tip = dir * Config.LEG_SPAN_RADIUS + Vector3.new(0, -centerHeight() + TIP_CLEARANCE, 0)
	return root, tip, dir
end

local function legLength(): number
	local root, tip = legEnds(1, 4)
	return (tip - root).Magnitude
end

local function fruitPosition(): Vector3
	return surface.Position + Vector3.new(0, centerHeight(), 0)
end

-- Building --------------------------------------------------------------------------------

local function localPart(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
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
	fruitModel.Name = "MyBouncer"

	-- A block with a sphere mesh, so it can squash and stretch.
	body = localPart({
		Name = "Body",
		Size = Vector3.one * R * 2,
		Color = APPLE_COLOR,
		Material = Enum.Material.SmoothPlastic,
		Parent = fruitModel,
	})
	bodyMesh = Instance.new("SpecialMesh")
	bodyMesh.MeshType = Enum.MeshType.Sphere
	bodyMesh.Parent = body
	fruitModel.PrimaryPart = body

	stem = localPart({
		Name = "Stem",
		Size = Vector3.new(0.15, 0.45, 0.15),
		Color = STEM_COLOR,
		Parent = fruitModel,
	})

	ring = localPart({
		Name = "TimingRing",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		CastShadow = false,
		Size = Vector3.new(0.06, 1, 1),
		Transparency = 1,
		Parent = fruitModel,
	})
end

local function rebuildLegs(sockets: number, materialLevel: number)
	for _, leg in legParts do
		leg:Destroy()
	end
	table.clear(legParts)
	slotCount = sockets
	shownMaterial = materialLevel
	local material = RunLogic.legMaterial(materialLevel)
	local length = legLength()
	for i = 1, sockets do
		legParts[i] = localPart({
			Name = `Leg{i}`,
			Size = Vector3.new(LEG_THICKNESS, LEG_THICKNESS, length),
			Color = material.color,
			Material = Enum.Material.SmoothPlastic,
			Parent = fruitModel,
		})
	end
end

-- Mega Bounce landing: every leg flies off, spinning. Tap them for a bonus;
-- they snap back after LEG_CATCH_WINDOW.
local function popAllLegs(now: number)
	for i, leg in legParts do
		local flying = leg:Clone()
		flying.Name = "FlyingLeg"
		flying.Anchored = false
		flying.CanCollide = false
		flying.CanQuery = true -- so a tap can hit it
		flying.Size = Vector3.new(0.3, 0.3, leg.Size.Z) -- a little easier to tap
		flying.Parent = workspace
		local _, _, dir = legEnds(i, slotCount)
		flying.AssemblyLinearVelocity = dir * 10 + Vector3.new(0, 30, 0)
		flying.AssemblyAngularVelocity =
			Vector3.new(math.random(-12, 12), math.random(-12, 12), math.random(-12, 12))
		Debris:AddItem(flying, Config.LEG_CATCH_WINDOW)
		table.insert(flyingLegs, flying)
		ClientState.LegPopped:Fire(flying)
		leg.Transparency = 1
	end
	legsBackAt = now + Config.LEG_CATCH_WINDOW
	ClientState.Played:Fire("legPopped")
end

local function legsSnapBack()
	legsBackAt = 0
	for _, leg in flyingLegs do
		leg:Destroy()
	end
	table.clear(flyingLegs)
	for _, leg in legParts do
		leg.Transparency = 0
	end
end

-- Did a tap at this screen position hit a flying leg? Catches it if so.
local function tryCatchLeg(screenPosition: Vector3): boolean
	if #flyingLegs == 0 then
		return false
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return false
	end
	local ray = camera:ScreenPointToRay(screenPosition.X, screenPosition.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = table.clone(flyingLegs) :: { any }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 300, params)
	if not hit then
		return false
	end
	local leg = hit.Instance
	local index = table.find(flyingLegs, leg :: BasePart)
	if index then
		table.remove(flyingLegs, index)
	end
	remotes.CatchLeg:FireServer()
	ClientState.LegCaught:Fire(
		hit.Position,
		Config.LEG_CATCH_BONUS * RunLogic.fruitStats(ClientState.snapshot).value
	)
	ClientState.Played:Fire("legCaught")
	leg:Destroy()
	return true
end

-- Optional: the Fruit Stand thread's catalog decides how the fruit looks.
local function applyFruitLook(snapshot: Types.StateSnapshot)
	local fruitsModule = ReplicatedStorage.Shared:FindFirstChild("Fruits")
	local radius, color, accent = Config.FRUIT_RADIUS, APPLE_COLOR, STEM_COLOR
	if fruitsModule and fruitsModule:IsA("ModuleScript") then
		local ok, entry = pcall(function()
			return (require(fruitsModule) :: any).getOrStarter((snapshot :: any).equippedFruit)
		end)
		if ok and typeof(entry) == "table" then
			if typeof(entry.color) == "Color3" then
				color = entry.color
			end
			if typeof(entry.accent) == "Color3" then
				accent = entry.accent
			end
			if typeof(entry.size) == "number" and entry.size > 0.6 and entry.size < 10 then
				radius = entry.size / 2
			end
		end
	end
	fruitColor = color
	accentColor = accent
	if radius ~= R then
		R = radius
		body.Size = Vector3.one * R * 2
		slotCount = -1 -- leg geometry depends on R
	end
end

-- Stations --------------------------------------------------------------------------------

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

local function restoreStand()
	for _, entry in standParts do
		entry.part.CFrame = entry.rest
	end
	table.clear(standParts)
end

local function startChain(now: number)
	running = true
	launchedAt = now
	queuedTap = nil
	hopState.height = Config.IDLE_HOP_HEIGHT
	hopState.mega = false
	lastKind = "idle"
	restartPending = false
	table.clear(heights)
	remotes.StartBounce:FireServer()
end

-- Move the bouncer to the station we're standing at, or hide it.
local function updateTable(now: number)
	local pad = nearestPad()
	if pad == currentPad then
		return
	end
	restoreStand()
	currentPad = pad
	if not pad then
		running = false
		fruitModel.Parent = nil
		return
	end

	local stand = pad.Parent and pad.Parent:FindFirstChild("BounceStand")
	local top = stand and stand:FindFirstChild(Config.STAND_TOP_NAME)
	if top and top:IsA("BasePart") then
		-- Cylinders lie along X, so the pad's thickness is Size.X.
		floorY = top.Position.Y + top.Size.X / 2
		surface = CFrame.new(top.Position.X, floorY, top.Position.Z)
		standRadius = top.Size.Y / 2
		-- These squish on landings (locally; nobody else sees it).
		for _, child in (stand :: Instance):GetChildren() do
			if
				child:IsA("BasePart")
				and (child.Name == Config.STAND_TOP_NAME or child.Name == "Rim")
			then
				table.insert(standParts, { part = child, rest = child.CFrame })
			end
		end
	else
		floorY = pad.Position.Y + pad.Size.Y / 2
		surface = CFrame.new(pad.Position.X, floorY, pad.Position.Z)
		standRadius = Config.STAND_RADIUS
	end
	fruitModel.Parent = workspace
	startChain(now)
end

-- The chain -------------------------------------------------------------------------------

local function upgrades(): Types.UpgradeLevels
	local snapshot = ClientState.snapshot
	return if snapshot then snapshot.upgrades else {}
end

local function fruitStats(): Types.FruitStats
	return RunLogic.fruitStats(ClientState.snapshot)
end

local function sweetSpot(): number
	return RunLogic.sweetSpot(RunLogic.level(upgrades(), "SweetSpot"), fruitStats())
end

local function landingTime(): number
	return launchedAt + RunLogic.flightTime(hopState.height, hopState.mega)
end

-- Process every landing up to `now`: decide the next hop exactly like the server.
local function advance(now: number)
	while running do
		local hopTime = RunLogic.hopTime(hopState.height, hopState.mega)
		if now < launchedAt + hopTime then
			return
		end
		local landedMega = hopState.mega
		local nextLaunch = launchedAt + hopTime
		local tap = queuedTap
		local sugarBefore = hopState.sugar
		local outcome = RunLogic.nextHop(
			hopState,
			tap,
			seed,
			RunLogic.level(upgrades(), "LegMaterial"),
			RunLogic.level(upgrades(), "CritChance"),
			fruitStats(),
			nextLaunch < ClientState.megaUntil
		)
		queuedTap = nil
		launchedAt = nextLaunch
		heights[hopState.hop] = hopState.height
		heights[hopState.hop - HEIGHT_HISTORY] = nil
		impact = 1

		if restartPending then
			startChain(nextLaunch)
			return
		end

		local where = fruitPosition()
		if landedMega then
			popAllLegs(now)
		end
		if outcome.kind == "boing" then
			if lastKind == "idle" then
				ClientState.Slammed:Fire(where, 1)
			end
			ClientState.Landed:Fire(
				where,
				if outcome.super then "super" elseif outcome.perfect then "perfect" else "good"
			)
			ClientState.Juiced:Fire(where, outcome.juice)
			ClientState.Played:Fire("boing")
			if outcome.perfect then
				ClientState.Played:Fire("perfect")
			end
			ClientState.Feedback:Fire(
				if outcome.mega
					then "mega"
					elseif outcome.super then "super"
					elseif outcome.perfect then "perfect"
					else "good"
			)
		else
			ClientState.Landed:Fire(where, "idle")
		end
		if outcome.mega then
			ClientState.megaUntil = nextLaunch
				+ RunLogic.flightTime(outcome.height, true)
				+ Config.MEGA_DURATION
			ClientState.MegaBounce:Fire(where)
			ClientState.Played:Fire("megaBounce")
		end
		if hopState.sugar ~= sugarBefore then
			ClientState.SugarRush:Fire(hopState.sugar)
		end
		lastKind = outcome.kind
	end
end

-- Queue a BOING for this hop's landing. Returns true if it counted.
local function tap(now: number, allowPerfect: boolean): boolean
	if not running then
		updateTable(now)
		if not running then
			ClientState.Feedback:Fire("noTable")
			return false
		end
	end
	advance(now)
	if queuedTap ~= nil then
		return false -- already queued for this landing
	end
	local perfect = allowPerfect and RunLogic.isPerfectTap(now - landingTime(), sweetSpot(), 0)
	queuedTap = perfect
	remotes.Tap:FireServer(perfect)
	return true
end

function FruitController.press()
	held = true
	tap(os.clock(), true)
end

function FruitController.release()
	held = false
end

-- "far" | "good" | "perfect" | "queued" for the hop in flight, or nil when not bouncing.
function FruitController.getTiming(): string?
	if not running then
		return nil
	end
	if queuedTap ~= nil then
		return "queued"
	end
	local fromLanding = os.clock() - landingTime()
	if RunLogic.isPerfectTap(fromLanding, sweetSpot(), 0) then
		return "perfect"
	end
	return if fromLanding > -0.5 then "good" else "far"
end

-- Drawing ---------------------------------------------------------------------------------

local legList: { BasePart } = {}
local legCFrames: { CFrame } = {}

-- Place each leg from where it enters the fruit to where it touches the pad.
-- When the fruit squashes down, the legs splay outwards instead of poking
-- through the pad (the clipping fix).
local function drawLegs(pose: CFrame, planted: boolean)
	table.clear(legList)
	table.clear(legCFrames)
	local length = legLength()
	local tipFloor = floorY + TIP_CLEARANCE
	for i, leg in legParts do
		local rootLocal, tipLocal = legEnds(i, slotCount)
		local root = pose * rootLocal
		local tipPos = pose * tipLocal
		if planted or tipPos.Y < tipFloor then
			local drop = root.Y - tipFloor
			local outward = (tipPos - root) * Vector3.new(1, 0, 1)
			if drop > 0 and drop < length and outward.Magnitude > 1e-3 then
				local reach = math.sqrt(length * length - drop * drop)
				tipPos = Vector3.new(root.X, tipFloor, root.Z) + outward.Unit * reach
			end
		end
		table.insert(legList, leg)
		table.insert(legCFrames, CFrame.lookAt((root + tipPos) / 2, tipPos))
	end
	if #legList > 0 then
		workspace:BulkMoveTo(legList, legCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

local function drawStand(squish: number)
	local offset = CFrame.new(0, -0.35 * squish, 0)
	for _, entry in standParts do
		entry.part.CFrame = offset * entry.rest
	end
end

local function drawRing(now: number, t: number, flight: number)
	local progress = math.clamp(t / flight, 0, 1)
	local minDiameter = R * 2.2
	local maxDiameter = standRadius * 2 * RING_START_SCALE
	local diameter = maxDiameter + (minDiameter - maxDiameter) * progress
	local color, transparency = RING_IDLE, 0.5
	if queuedTap == true then
		color, transparency = RING_PERFECT, 0
	elseif queuedTap == false then
		color, transparency = RING_GOOD, 0.2
	elseif RunLogic.isPerfectTap(now - landingTime(), sweetSpot(), 0) then
		color, transparency = RING_PERFECT, 0.1
	end
	ring.Color = color
	ring.Transparency = transparency
	ring.Size = Vector3.new(0.06, diameter, diameter)
	ring.CFrame = surface * CFrame.new(0, 0.04, 0) * CFrame.Angles(0, 0, math.rad(90))
end

local function draw(now: number, dt: number)
	if now - lastTableCheck >= TABLE_CHECK_INTERVAL then
		lastTableCheck = now
		updateTable(now)
	end
	if not currentPad or not running then
		return
	end

	-- Holding auto-taps just before each landing.
	if held and queuedTap == nil and now - landingTime() >= -AUTO_TAP_LEAD then
		tap(now, false)
	end
	advance(now)
	if legsBackAt > 0 and now >= legsBackAt then
		legsSnapBack()
	end

	local flight = RunLogic.flightTime(hopState.height, hopState.mega)
	local t = now - launchedAt
	local height = 0
	local squash = 0 -- >0 squashed (wide and short), <0 stretched (tall and thin)
	local spin = 0
	local planted = true
	local standSquish = 0

	if t < flight then
		local v0 = RunLogic.launchVelocity(hopState.height, hopState.mega)
		local g = RunLogic.gravity(hopState.mega)
		height = v0 * t - g * t * t / 2
		local speed = math.abs(v0 - g * t) / math.max(v0, 1)
		squash = -0.22 * speed * math.clamp(hopState.height / 4, 0, 1) -- stretch with speed on big hops
		spin = if hopState.height > Config.IDLE_HOP_HEIGHT + 0.01 then t * 2 else 0
		planted = height < 0.05
	else
		squash = 0.3 -- squashed on the pad between hops
		standSquish = 0.7
	end

	impact = math.max(0, impact - dt * 5)
	squash = math.max(squash, 0.35 * impact)
	standSquish = math.max(standSquish, impact)

	local pose = surface
		* CFrame.new(0, centerHeight() + height - squash * R * 0.5, 0)
		* CFrame.Angles(0, spin, 0)
	body.CFrame = pose
	body.Color = fruitColor
	bodyMesh.Scale = Vector3.new(1 + squash * 0.6, 1 - squash, 1 + squash * 0.6)
	stem.Color = accentColor
	stem.CFrame = pose * CFrame.new(0, R * (1 - squash) + 0.15, 0)
	if legsBackAt == 0 then
		drawLegs(pose, planted)
	end
	drawStand(standSquish)
	drawRing(now, t, flight)
end

-- Snapshot reconciliation -----------------------------------------------------------------

local function onSnapshot(snapshot: Types.StateSnapshot, _previous: Types.StateSnapshot?)
	applyFruitLook(snapshot)
	local sockets = RunLogic.sockets(RunLogic.level(snapshot.upgrades, "Sockets"))
	local materialLevel = RunLogic.level(snapshot.upgrades, "LegMaterial")
	if sockets ~= slotCount or materialLevel ~= shownMaterial then
		rebuildLegs(sockets, materialLevel)
	end

	local bounce = snapshot.bounce
	if not bounce.running then
		return
	end
	seed = bounce.seed
	if bounce.megaLeft > 0 then
		ClientState.megaUntil = math.max(ClientState.megaUntil, os.clock() + bounce.megaLeft)
	end
	-- Same hop on both sides: take the server's numbers.
	if bounce.hop == hopState.hop then
		hopState.combo = bounce.combo
		if hopState.sugar ~= bounce.sugar then
			hopState.sugar = bounce.sugar
			ClientState.SugarRush:Fire(bounce.sugar)
		end
	end
	-- Did we disagree about a hop? Restart both chains at our next landing.
	local ours = heights[bounce.hop]
	if running and ours ~= nil and math.abs(ours - bounce.height) > 0.01 then
		restartPending = true
	end
end

-- Lifecycle -------------------------------------------------------------------------------

function FruitController.init()
	for _, name in { "StartBounce", "Tap", "CatchLeg" } do
		remotes[name] = Net.event(name :: any)
	end
	buildFruit()
	-- Let the effects module (effects thread) follow our fruit, if it's there.
	local effects = script.Parent.Parent:FindFirstChild("Effects")
	if effects and effects:IsA("ModuleScript") then
		pcall(function()
			(require(effects) :: any).setFruit(body)
		end)
	end
	ClientState.Changed:Connect(onSnapshot)
	if ClientState.snapshot then
		onSnapshot(ClientState.snapshot, nil)
	end
end

function FruitController.start()
	-- Clicks and taps in the world (buttons are game-processed and skipped).
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed then
			return
		end
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			if tryCatchLeg(input.Position) then
				return
			end
			FruitController.press()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			FruitController.release()
		end
	end)

	-- Space and gamepad A. Bound above default priority so Space BOINGs instead of jumping.
	ContextActionService:BindActionAtPriority("Boing", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			FruitController.press()
		elseif
			inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel
		then
			FruitController.release()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)

	RunService.RenderStepped:Connect(function(dt)
		draw(os.clock(), dt)
	end)
end

return FruitController
