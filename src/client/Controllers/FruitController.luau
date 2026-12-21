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

-- Plastic cutlery legs: the tines (or spoon bowl) are stuck into the fruit and
-- the flat handle stands on the table. Handles stay straight; on landing they
-- bend a little and the feet slide outwards.
-- GUESS: built from parts until the Blender fork meshes are imported.
local HANDLE_WIDTH = 0.2
local HANDLE_THICKNESS = 0.06
local HANDLE_SEGMENTS = 5 -- pieces along the handle, so it can bow smoothly
local HEAD_LENGTH = 0.8 -- wide plate plus a narrower neck, between tines and handle
local HEAD_PLATE = 0.5 -- of HEAD_LENGTH, the full-width part; the rest tapers
local HEAD_WIDTH = 0.42
local NECK_WIDTH = 0.28
local MAX_BOW = 0.003 -- the handle bends at most this much; the feet slide for the rest
local TINE_COUNT = 4
local TINE_LENGTH = 0.5 -- mostly hidden inside the fruit
local TINE_WIDTH = 0.06
local SPOON_BOWL = Vector3.new(0.55, 0.12, 0.7) -- spoons have a bowl, not tines
local TIP_CLEARANCE = HANDLE_THICKNESS / 2 + 0.03 -- handle ends rest on the pad, never in it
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
-- One fork (or spoon) leg: a head and tines at the fruit, and a handle made of
-- segments from the head to the table.
type Fork = {
	head: Part,
	neck: Part,
	tines: { Part },
	handle: { Part },
	all: { BasePart },
	mesh: BasePart?, -- the imported one-piece fork or spoon, when it's loaded
}
-- The imported meshes stand along +Y with the tines (or bowl) at the top and
-- the flat faces along Z. This much of the top goes inside the fruit.
local MESH_INSIDE = 0.35
local forks: { Fork } = {}
local flyingLegs: { BasePart } = {}
-- How each popped leg floats: it bursts out of the fruit, then bobs in the air
-- around it, spinning slowly, until it's caught or snaps back.
type FlyingMotion = {
	origin: Vector3,
	dir: Vector3,
	born: number,
	phase: number,
	spin: Vector3,
	decor: Fork?, -- head and tines riding on a part-built flying fork
	shown: BasePart?, -- the visible mesh inside a mesh fork's tap box
}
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
-- The root is where the fork goes into the fruit's skin; the tip is the end
-- of the handle on the table.
local function legEnds(i: number, n: number): (Vector3, Vector3, Vector3)
	local angle = (i - 1) / n * math.pi * 2
	local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
	local root = dir * (0.85 * R) + Vector3.new(0, -0.5 * R, 0)
	local tip = dir * Config.LEG_SPAN_RADIUS + Vector3.new(0, -centerHeight() + TIP_CLEARANCE, 0)
	return root, tip, dir
end

-- Whole leg, root to tip, when straight.
local function legLength(): number
	local root, tip = legEnds(1, 4)
	return (tip - root).Magnitude
end

-- How much of the tines shows outside the fruit, so the legs read as forks.
local TINES_SHOWING = 0.5

-- The handle alone (the showing tines and the head take the first part).
local function handleLength(): number
	return legLength() - TINE_LENGTH * TINES_SHOWING - HEAD_LENGTH
end

-- How hard the legs squish when the fruit lands from this hop height.
local function landingSquish(height: number): number
	return math.clamp(LEG_REST_SQUISH + height / 12, LEG_REST_SQUISH, 1)
end

-- How far the fruit sinks when the legs are fully squished.
local function legSquishDepth(): number
	return 0.3 * (centerHeight() - 0.5 * R - TIP_CLEARANCE) -- keeps the feet on the table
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

local function isSpoon(materialLevel: number): boolean
	return string.find(RunLogic.legMaterial(materialLevel).name, "Spoon") ~= nil
end

-- Builds the parts of one fork (or spoon). Pieces are placed every frame.
local function buildFork(name: string, color: Color3, spoon: boolean, parent: Instance): Fork
	local function piece(pieceName: string, size: Vector3): Part
		return localPart({
			Name = pieceName,
			Size = size,
			Color = color,
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
	local fork: Fork = { head = nil :: any, neck = nil :: any, tines = {}, handle = {}, all = {} }
	if spoon then
		fork.head = piece(`{name}Bowl`, SPOON_BOWL)
		local bowlMesh = Instance.new("SpecialMesh")
		bowlMesh.MeshType = Enum.MeshType.Sphere
		bowlMesh.Parent = fork.head
	else
		fork.head = piece(`{name}Head`, Vector3.new(HEAD_WIDTH, HANDLE_THICKNESS, HEAD_PLATE))
		for t = 1, TINE_COUNT do
			fork.tines[t] =
				piece(`{name}Tine{t}`, Vector3.new(TINE_WIDTH, HANDLE_THICKNESS, TINE_LENGTH))
		end
	end
	fork.neck =
		piece(`{name}Neck`, Vector3.new(NECK_WIDTH, HANDLE_THICKNESS, HEAD_LENGTH - HEAD_PLATE))
	for k = 1, HANDLE_SEGMENTS do
		fork.handle[k] = piece(`{name}Handle{k}`, Vector3.new(HANDLE_WIDTH, HANDLE_THICKNESS, 0.1))
	end
	table.insert(fork.all, fork.head)
	table.insert(fork.all, fork.neck)
	for _, part in fork.tines do
		table.insert(fork.all, part)
	end
	for _, part in fork.handle do
		table.insert(fork.all, part)
	end
	return fork
end

-- ReplicatedStorage.Assets.ForkLeg / SpoonLeg, loaded by the server.
local function meshTemplate(spoon: boolean): BasePart?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local template = assets and assets:FindFirstChild(if spoon then "SpoonLeg" else "ForkLeg")
	return if template and template:IsA("BasePart") then template else nil
end

-- Length of a mesh leg: from inside the fruit to the table.
local function meshLength(): number
	return legLength() + MESH_INSIDE
end

local function buildMeshFork(
	template: BasePart,
	name: string,
	parent: Instance,
	spoon: boolean,
	color: Color3
): Fork
	local mesh = template:Clone()
	if spoon and mesh:IsA("MeshPart") then
		-- Both meshes share the black texture; spoons get their own colour so
		-- the upgrade shows.
		mesh.TextureID = ""
		mesh.Color = color
		mesh.Material = Enum.Material.SmoothPlastic
	end
	mesh.Name = name
	mesh.Anchored = true
	mesh.CanCollide = false
	mesh.CanTouch = false
	mesh.CanQuery = false
	mesh.Size = template.Size / template.Size.Y * meshLength()
	mesh.Parent = parent
	return {
		head = nil :: any,
		neck = nil :: any,
		tines = {},
		handle = {},
		all = { mesh },
		mesh = mesh,
	}
end

local function rebuildLegs(sockets: number, materialLevel: number)
	for _, fork in forks do
		for _, part in fork.all do
			part:Destroy()
		end
	end
	table.clear(forks)
	slotCount = sockets
	shownMaterial = materialLevel
	local material = RunLogic.legMaterial(materialLevel)
	local template = meshTemplate(isSpoon(materialLevel))
	for i = 1, sockets do
		forks[i] = if template
			then buildMeshFork(
				template,
				`Leg{i}`,
				fruitModel,
				isSpoon(materialLevel),
				material.color
			)
			else buildFork(`Leg{i}`, material.color, isSpoon(materialLevel), fruitModel)
	end
end

-- Places a fork's head and tines from `root` (on the fruit's skin) pointing
-- `outward` along the leg, with `up` as the flat face's normal. Returns where
-- the handle starts (the neck).
local function placeHead(
	fork: Fork,
	root: Vector3,
	outward: Vector3,
	up: Vector3,
	parts: { BasePart },
	cframes: { CFrame }
): Vector3
	local plateEnd = root + outward * HEAD_PLATE
	local neck = root + outward * HEAD_LENGTH
	local headFrame = CFrame.lookAt((root + plateEnd) / 2, plateEnd, up)
	table.insert(parts, fork.head)
	table.insert(cframes, headFrame)
	table.insert(parts, fork.neck)
	table.insert(cframes, CFrame.lookAt((plateEnd + neck) / 2, neck, up))
	local spacing = (HEAD_WIDTH - TINE_WIDTH) / math.max(TINE_COUNT - 1, 1)
	for t, tine in fork.tines do
		local x = -HEAD_WIDTH / 2 + TINE_WIDTH / 2 + (t - 1) * spacing
		table.insert(parts, tine)
		-- Tines run from the head back into the fruit.
		table.insert(cframes, headFrame * CFrame.new(x, 0, HEAD_PLATE / 2 + TINE_LENGTH / 2))
	end
	return neck
end

-- Mega Bounce landing: every leg flies off, spinning. Tap them for a bonus;
-- they snap back after LEG_CATCH_WINDOW.
local function popAllLegs(now: number)
	local material = RunLogic.legMaterial(shownMaterial)
	for i, fork in forks do
		local _, _, dir = legEnds(i, slotCount)
		if fork.mesh then
			-- A mesh fork flies inside a larger invisible box that taps hit,
			-- because the fork itself is thin (hard to tap on a phone).
			local flying = localPart({
				Name = "FlyingLeg",
				Size = Vector3.new(0.9, fork.mesh.Size.Y, 0.9),
				CFrame = fork.mesh.CFrame,
				Transparency = 1,
				CanQuery = true,
				Parent = workspace,
			})
			local shown = fork.mesh:Clone()
			shown.Transparency = 0
			shown.CanQuery = false
			shown.Parent = flying
			flyingMotion[flying] = {
				origin = fork.mesh.Position,
				dir = dir,
				born = now,
				phase = i * 1.7,
				spin = Vector3.new(math.random() - 0.5, 1, math.random() - 0.5).Unit,
				decor = nil,
				shown = shown,
			}
			Debris:AddItem(flying, Config.LEG_CATCH_WINDOW)
			table.insert(flyingLegs, flying)
			ClientState.LegPopped:Fire(flying)
			fork.mesh.Transparency = 1
			continue
		end
		-- The flying fork is one straight handle part; head and tines ride on it.
		local flying = localPart({
			Name = "FlyingLeg",
			Size = Vector3.new(0.35, 0.35, handleLength()), -- a little easier to tap
			Color = material.color,
			Material = Enum.Material.SmoothPlastic,
			CFrame = fork.handle[1].CFrame,
			CanQuery = true, -- so a tap can hit it
			Parent = workspace,
		})
		local decor = buildFork("Flying", material.color, isSpoon(shownMaterial), flying)
		for _, part in decor.handle do
			part:Destroy()
		end
		for _, part in decor.all do
			part.CanQuery = true
		end
		flyingMotion[flying] = {
			origin = fork.head.Position,
			dir = dir,
			born = now,
			phase = i * 1.7,
			spin = Vector3.new(math.random() - 0.5, 1, math.random() - 0.5).Unit,
			decor = decor,
		}
		Debris:AddItem(flying, Config.LEG_CATCH_WINDOW)
		table.insert(flyingLegs, flying)
		ClientState.LegPopped:Fire(flying)
		for _, part in fork.all do
			part.Transparency = 1
		end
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
	for _, fork in forks do
		for _, part in fork.all do
			part.Transparency = 0
		end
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
	-- A hit on a head or tine counts for the fork it rides on.
	local leg: Instance = hit.Instance
	while not table.find(flyingLegs, leg :: BasePart) and leg.Parent and leg.Parent ~= workspace do
		leg = leg.Parent
	end
	local index = table.find(flyingLegs, leg :: BasePart)
	if not index then
		return false
	end
	table.remove(flyingLegs, index)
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

-- The server takes about one StartBounce a second, so quick table hops wait
-- here (the fruit stands still) instead of being dropped by its rate limit.
local START_INTERVAL = 1.1
local lastStartSent = -math.huge
local startDueAt = 0 -- > 0 while a start is waiting

local function startChain(now: number)
	if now - lastStartSent < START_INTERVAL then
		running = false
		startDueAt = lastStartSent + START_INTERVAL
		return
	end
	lastStartSent = now
	startDueAt = 0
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
		if startDueAt > 0 and currentPad then
			return false -- about to start; the fruit is getting ready
		end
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

-- A point on the handle's bow: a quadratic curve from the neck to the tip
-- that bulges by `bulge` (a vector) at its middle.
local function bowPoint(a: Vector3, b: Vector3, bulge: Vector3, s: number): Vector3
	return a:Lerp(b, s) + bulge * (4 * s * (1 - s))
end

-- Place each fork from where it goes into the fruit to where its handle
-- touches the table. The handle is the spring: when the fruit sinks it bows
-- outwards in one smooth curve (keeping its length), and its end stays on the
-- table instead of poking through it (the clipping fix).
local function drawLegs(pose: CFrame, planted: boolean, flex: number)
	table.clear(legList)
	table.clear(legCFrames)
	local length = handleLength()
	local tipFloor = floorY + TIP_CLEARANCE
	for i, fork in forks do
		local rootLocal, tipLocal, dirLocal = legEnds(i, slotCount)
		local root = pose * rootLocal
		local restAxis = pose:VectorToWorldSpace((tipLocal - rootLocal).Unit)
		local outward = pose:VectorToWorldSpace(dirLocal)
		local mesh = fork.mesh
		if mesh then
			-- A one-piece mesh stays rigid: on the table its foot slides
			-- outwards so the fruit can dip.
			local reachLength = legLength()
			local tipPos = root + restAxis * reachLength
			if planted or tipPos.Y < tipFloor then
				local drop = math.min(root.Y - tipFloor, reachLength)
				local flat = restAxis * Vector3.new(1, 0, 1)
				flat = if flat.Magnitude > 1e-3 then flat.Unit else outward
				local reach = math.sqrt(math.max(0, reachLength * reachLength - drop * drop))
				tipPos = Vector3.new(root.X, tipFloor, root.Z) + flat * reach
			end
			local up = (root - tipPos).Unit -- along the fork, towards the tines
			local top = root + up * MESH_INSIDE
			local face = outward - up * outward:Dot(up)
			face = if face.Magnitude > 1e-3 then face.Unit else Vector3.new(0, 0, 1)
			table.insert(legList, mesh)
			table.insert(
				legCFrames,
				CFrame.fromMatrix((top + tipPos) / 2, up:Cross(face), up, face)
			)
			continue
		end
		-- The flat faces point away from the fruit's middle, so it bends that way.
		local face = outward - restAxis * outward:Dot(restAxis)
		if face.Magnitude < 1e-3 then
			face = Vector3.new(0, 1, 0)
		end
		face = face.Unit
		local headStart = root + restAxis * (TINE_LENGTH * TINES_SHOWING)
		local neck = placeHead(fork, headStart, restAxis, face, legList, legCFrames)

		-- Straight at rest and in the air (a tiny wobble right after push-off).
		local tipPos = neck + restAxis * length * (1 - 0.01 * flex)
		if planted or tipPos.Y < tipFloor then
			-- On the table: the handle bends only a little and the foot slides
			-- outwards for the rest, so the fruit can still dip.
			local drop = neck.Y - tipFloor
			local chord = length
				* (1 - MAX_BOW * math.clamp((1 - drop / (length * -restAxis.Y)) * 4, 0, 1))
			chord = math.max(chord, drop + 1e-3)
			local flat = restAxis * Vector3.new(1, 0, 1)
			flat = if flat.Magnitude > 1e-3 then flat.Unit else outward
			local reach = math.sqrt(math.max(0, chord * chord - drop * drop))
			tipPos = Vector3.new(neck.X, tipFloor, neck.Z) + flat * reach
		end
		local span = tipPos - neck
		local dist = span.Magnitude
		if dist > length then
			tipPos = neck + span.Unit * length -- can't reach: stay straight
			span = tipPos - neck
			dist = length
		end
		-- A shallow arc of this length and chord bulges by about
		-- sqrt(3 * chord * (length - chord) / 8).
		local axis = if dist > 1e-3 then span / dist else restAxis
		local bowDir = face - axis * face:Dot(axis)
		bowDir = if bowDir.Magnitude > 1e-3 then bowDir.Unit else face
		local bulge = bowDir * math.sqrt(math.max(0, 3 * dist * (length - dist) / 8))

		local previous = neck
		for k, segment in fork.handle do
			local point = bowPoint(neck, tipPos, bulge, k / HANDLE_SEGMENTS)
			local piece = point - previous
			segment.Size =
				Vector3.new(HANDLE_WIDTH, HANDLE_THICKNESS, piece.Magnitude + HANDLE_THICKNESS)
			table.insert(legList, segment)
			table.insert(legCFrames, CFrame.lookAt((previous + point) / 2, point, bowDir))
			previous = point
		end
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
		local frame = CFrame.new(position) * spin
		leg.CFrame = frame
		if motion.shown then
			motion.shown.CFrame = frame
		end
		local decor = motion.decor
		if not decor then
			continue
		end
		-- Head and tines continue past the handle's +Z end, pointing away from it.
		local handleEnd = frame * CFrame.new(0, 0, leg.Size.Z / 2)
		local away = -handleEnd.LookVector
		local parts: { BasePart } = {}
		local cframes: { CFrame } = {}
		placeHead(
			decor,
			handleEnd.Position + away * HEAD_LENGTH,
			handleEnd.LookVector,
			handleEnd.UpVector,
			parts,
			cframes
		)
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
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
-- the fruit, and further for big hops so the fruit stays on screen. The zoom
-- is pinned (min = max) for a moment so it moves both out and back in, then
-- the player may zoom out further again.
local TABLE_ZOOM = 18
local ZOOM_PER_STUD = 1.8 -- camera distance per stud of hop height
local ZOOM_STEP = 8 -- only re-frame in steps, so the camera doesn't creep
local MAX_ZOOM = 128 -- Roblox's default maximum
local ZOOM_PIN_TIME = 0.35
local shownZoom: number? = nil
local unpinAt = 0
local function frameCamera(now: number)
	local player = Players.LocalPlayer
	local want: number? = nil
	if currentPad and running then
		local big = if now < ClientState.megaUntil or hopState.mega then hopState.height else 0
		want = math.max(TABLE_ZOOM, math.ceil(big * ZOOM_PER_STUD / ZOOM_STEP) * ZOOM_STEP)
		want = math.min(want :: number, MAX_ZOOM)
	end
	if want ~= shownZoom then
		shownZoom = want
		if want then
			player.CameraMinZoomDistance = want
			player.CameraMaxZoomDistance = want
			unpinAt = now + ZOOM_PIN_TIME
		else
			player.CameraMinZoomDistance = 0.5 -- Roblox's default
			player.CameraMaxZoomDistance = MAX_ZOOM
			unpinAt = 0
		end
	elseif unpinAt > 0 and now >= unpinAt then
		unpinAt = 0
		player.CameraMaxZoomDistance = MAX_ZOOM
	end
end

local function draw(now: number, dt: number)
	drawFlyingLegs(now)
	frameCamera(now)
	if startDueAt > 0 and now >= startDueAt and currentPad then
		startChain(now)
	end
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
	-- Swap in the imported fork and spoon meshes once the server has loaded them.
	task.spawn(function()
		local assets = ReplicatedStorage:WaitForChild("Assets", 60)
		if not assets then
			return
		end
		local function refresh()
			if slotCount > 0 then
				rebuildLegs(slotCount, shownMaterial)
			end
		end
		assets.ChildAdded:Connect(refresh)
		refresh()
	end)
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
