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
local LEG_REST_SQUISH = 0.35 -- legs crouch this much between hops
local LEG_PUSH_TIME = 0.1 -- seconds the legs take to straighten as they push off
local LEG_LAND_TIME = 0.04 -- seconds the legs take to buckle on landing
local TABLE_CHECK_INTERVAL = 0.25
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
local ring: Part -- invisible; carries ringStroke on its top face
local ringStroke: UIStroke
local RING_PIXELS_PER_STUD = 40
local RING_THICKNESS = 0.3 -- studs
local legParts: { [number]: Part } = {} -- upper half of each leg (fruit to knee)
local legLowers: { [number]: Part } = {} -- lower half (knee to pad)
local flyingLegs: { BasePart } = {}
-- How each popped leg floats: it bursts out of the fruit, then bobs in the air
-- around it, spinning slowly, until it's caught or snaps back.
type FlyingMotion = { origin: Vector3, dir: Vector3, born: number, phase: number, spin: Vector3 }
local flyingMotion: { [BasePart]: FlyingMotion } = {}
local LEG_FLOAT_OUT = 3.5 -- studs out from the fruit
local LEG_FLOAT_UP = 2.5 -- studs above where it popped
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
local impact = 0 -- 0..1 landing impulse, decays after each landing
local pushPeak = LEG_REST_SQUISH -- how squished the legs were when this hop launched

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

-- How far the fruit sinks when the legs are fully squished.
-- How hard the legs squish when the fruit lands from this hop height.
local function landingSquish(height: number): number
	return math.clamp(LEG_REST_SQUISH + height / 12, LEG_REST_SQUISH, 1)
end

local function legSquishDepth(): number
	return 0.45 * (centerHeight() - 0.5 * R - TIP_CLEARANCE) -- keeps the fruit off the pad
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

	-- A block with a sphere mesh. The fruit stays round; the fork legs do the squishing.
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
		CastShadow = false,
		Size = Vector3.new(1, 0.05, 1),
		Transparency = 1,
		Parent = fruitModel,
	})
	-- A hollow ring: a round frame's outline drawn on the part's top face.
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = RING_PIXELS_PER_STUD
	gui.LightInfluence = 0
	gui.Parent = ring
	local circle = Instance.new("Frame")
	local inset = RING_THICKNESS * RING_PIXELS_PER_STUD
	circle.AnchorPoint = Vector2.new(0.5, 0.5)
	circle.Position = UDim2.fromScale(0.5, 0.5)
	circle.Size = UDim2.new(1, -2 * inset, 1, -2 * inset)
	circle.BackgroundTransparency = 1
	circle.Parent = gui
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(0.5, 0)
	round.Parent = circle
	ringStroke = Instance.new("UIStroke")
	ringStroke.Thickness = inset
	ringStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	ringStroke.Parent = circle
end

local function rebuildLegs(sockets: number, materialLevel: number)
	for _, leg in legParts do
		leg:Destroy()
	end
	for _, leg in legLowers do
		leg:Destroy()
	end
	table.clear(legParts)
	table.clear(legLowers)
	slotCount = sockets
	shownMaterial = materialLevel
	local material = RunLogic.legMaterial(materialLevel)
	local length = legLength()
	for i = 1, sockets do
		-- Two halves with a knee between them, so a leg can buckle like a spring.
		local half = length / 2 + LEG_THICKNESS / 2
		legParts[i] = localPart({
			Name = `Leg{i}`,
			Size = Vector3.new(LEG_THICKNESS, LEG_THICKNESS, half),
			Color = material.color,
			Material = Enum.Material.SmoothPlastic,
			Parent = fruitModel,
		})
		legLowers[i] = localPart({
			Name = `Leg{i}Lower`,
			Size = Vector3.new(LEG_THICKNESS, LEG_THICKNESS, half),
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
		-- Anchored and moved by drawFlyingLegs: loose physics parts fell
		-- through the ground long before the catch window ended.
		flying.Anchored = true
		flying.CanCollide = false
		flying.CanQuery = true -- so a tap can hit it
		flying.Size = Vector3.new(0.35, 0.35, legLength()) -- whole leg, a little easier to tap
		flying.Parent = workspace
		local _, _, dir = legEnds(i, slotCount)
		flyingMotion[flying] = {
			origin = flying.Position,
			dir = dir,
			born = now,
			phase = i * 1.7,
			spin = Vector3.new(math.random() - 0.5, 1, math.random() - 0.5).Unit,
		}
		Debris:AddItem(flying, Config.LEG_CATCH_WINDOW)
		table.insert(flyingLegs, flying)
		ClientState.LegPopped:Fire(flying)
		leg.Transparency = 1
		legLowers[i].Transparency = 1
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
	table.clear(flyingMotion)
	for _, leg in legParts do
		leg.Transparency = 0
	end
	for _, leg in legLowers do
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
	flyingMotion[leg :: BasePart] = nil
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
	hopState.hop = 0 -- the server counts from 0 again on every restart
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
		local cylinder = top:IsA("Part") and top.Shape == Enum.PartType.Cylinder
		-- Cylinders lie along X, so a round pad's thickness is Size.X.
		local thickness = if cylinder then top.Size.X else top.Size.Y
		floorY = top.Position.Y + thickness / 2
		surface = CFrame.new(top.Position.X, floorY, top.Position.Z)
		standRadius = if cylinder then top.Size.Y / 2 else math.min(top.Size.X, top.Size.Z) / 2
		-- A round springy pad squishes on landings (locally; nobody else sees
		-- it). A lunch table stays put: the fork legs do the squishing.
		if cylinder then
			for _, child in (stand :: Instance):GetChildren() do
				if
					child:IsA("BasePart")
					and (child.Name == Config.STAND_TOP_NAME or child.Name == "Rim")
				then
					table.insert(standParts, { part = child, rest = child.CFrame })
				end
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
		pushPeak = landingSquish(hopState.height)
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
	remotes.Tap:FireServer(perfect, hopState.hop)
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
-- The combo as this client sees it right now (the server only sends state
-- when something is paid, so its snapshot can lag after a combo breaks).
function FruitController.getCombo(): number
	return if running then hopState.combo else 0
end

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
-- The legs are the spring: when the fruit sinks, each leg buckles outwards at
-- its knee (both halves keep their length), and the tips stay on the pad
-- instead of poking through it (the clipping fix).
local function drawLegs(pose: CFrame, planted: boolean, flex: number)
	table.clear(legList)
	table.clear(legCFrames)
	local length = legLength()
	local half = length / 2
	local tipFloor = floorY + TIP_CLEARANCE
	for i, upper in legParts do
		local rootLocal, tipLocal, dirLocal = legEnds(i, slotCount)
		local root = pose * rootLocal
		local tipPos = pose * tipLocal
		if not planted then
			-- In the air the legs spring back out, wobbling a little.
			tipPos = root + (tipPos - root) * (1 - 0.35 * flex)
		end
		if planted or tipPos.Y < tipFloor then
			tipPos = Vector3.new(tipPos.X, tipFloor, tipPos.Z)
		end
		local span = tipPos - root
		local dist = span.Magnitude
		if dist > length then
			-- Too far to reach: keep the leg straight, pointing at the spot.
			tipPos = root + span.Unit * length
			span = tipPos - root
			dist = length
		end
		local axis = if dist > 1e-3 then span / dist else Vector3.new(0, -1, 0)
		local outward = pose:VectorToWorldSpace(dirLocal)
		local bow = outward - axis * outward:Dot(axis)
		if bow.Magnitude < 1e-3 then
			bow = Vector3.new(0, 1, 0) - axis * axis.Y
		end
		local knee = root
			+ span / 2
			+ bow.Unit * math.sqrt(math.max(0, half * half - dist * dist / 4))
		table.insert(legList, upper)
		table.insert(legCFrames, CFrame.lookAt((root + knee) / 2, knee))
		table.insert(legList, legLowers[i])
		table.insert(legCFrames, CFrame.lookAt((knee + tipPos) / 2, tipPos))
	end
	if #legList > 0 then
		workspace:BulkMoveTo(legList, legCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

local function drawFlyingLegs(now: number)
	for leg, motion in flyingMotion do
		local t = now - motion.born
		local out = 1 - math.exp(-5 * t) -- quick burst, then settle
		local bob = math.sin(t * 3 + motion.phase) * 0.4 * out
		local position = motion.origin
			+ motion.dir * LEG_FLOAT_OUT * out
			+ Vector3.new(0, LEG_FLOAT_UP * out + bob, 0)
		local spin = CFrame.fromAxisAngle(motion.spin, t * 4 + motion.phase)
		leg.CFrame = CFrame.new(position) * spin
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
	local maxDiameter = math.max(standRadius * 2 - 0.2, minDiameter) -- fits inside the tabletop
	local diameter = maxDiameter + (minDiameter - maxDiameter) * progress
	local color, transparency = RING_IDLE, 0.5
	if queuedTap == true then
		color, transparency = RING_PERFECT, 0
	elseif queuedTap == false then
		color, transparency = RING_GOOD, 0.2
	elseif RunLogic.isPerfectTap(now - landingTime(), sweetSpot(), 0) then
		color, transparency = RING_PERFECT, 0.1
	end
	ringStroke.Color = color
	ringStroke.Transparency = transparency
	ring.Size = Vector3.new(diameter, 0.05, diameter)
	ring.CFrame = surface * CFrame.new(0, 0.03, 0)
end

-- Pull the camera back at a table so the player's own character doesn't hide
-- the fruit, and further during a Mega Bounce so the big hop stays on screen.
local TABLE_ZOOM = 18
local MEGA_ZOOM = 42
local shownZoom: number? = nil
local function frameCamera(now: number)
	local player = Players.LocalPlayer
	local want: number? = nil
	if currentPad and running then
		want = if now < ClientState.megaUntil or hopState.mega then MEGA_ZOOM else TABLE_ZOOM
	end
	if want == shownZoom then
		return
	end
	shownZoom = want
	player.CameraMinZoomDistance = want or 0.5 -- 0.5 is Roblox's default
	player.CameraMaxZoomDistance = math.max(player.CameraMaxZoomDistance, want or 0)
end

local function draw(now: number, dt: number)
	drawFlyingLegs(now)
	frameCamera(now)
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
	local squish = 0 -- how far the fork legs are buckled: 0 straight, 1 fully squished
	local flex = 0 -- in-air wobble of the legs after they push off
	local spin = 0
	local planted = true
	local standSquish = 0

	if t < flight then
		local v0 = RunLogic.launchVelocity(hopState.height, hopState.mega)
		local g = RunLogic.gravity(hopState.mega)
		height = v0 * t - g * t * t / 2
		spin = if hopState.height > Config.IDLE_HOP_HEIGHT + 0.01 then t * 2 else 0
		-- The legs unbuckle as they push the fruit off the pad, then wobble.
		squish = pushPeak * math.max(0, 1 - t / LEG_PUSH_TIME)
		flex = math.abs(math.sin(t * 28)) * math.exp(-t * 6)
		planted = height < squish * legSquishDepth() + 0.05
	else
		-- Landed: the legs buckle fast (harder from higher up) and stay
		-- crouched until they push off into the next hop.
		squish = landingSquish(hopState.height) * math.min(1, (t - flight) / LEG_LAND_TIME)
		standSquish = 0.7
	end

	impact = math.max(0, impact - dt * 5)
	standSquish = math.max(standSquish, impact)

	local pose = surface
		* CFrame.new(0, centerHeight() + math.max(height, 0) - squish * legSquishDepth(), 0)
		* CFrame.Angles(0, spin, 0)
	body.CFrame = pose
	body.Color = fruitColor
	bodyMesh.Scale = Vector3.one
	stem.Color = accentColor
	stem.CFrame = pose * CFrame.new(0, R + 0.15, 0)
	if legsBackAt == 0 then
		drawLegs(pose, planted, flex)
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
