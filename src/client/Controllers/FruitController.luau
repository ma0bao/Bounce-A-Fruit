--!strict
-- Draws the player's own bouncer (an apple standing on fork legs) and turns
-- input into requests. The bouncer exists only on this client: tables are
-- shared, and each player sees only their own fruit.
--   Slam: hold, then release (Space, left mouse, the Slam button, gamepad A).
--   Re-slam: tap the same input as the fruit lands.
-- The server times the charge, keeps its own clock, rolls crits and leg pops,
-- and has the final say; this is feel only.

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

type Phase = "idle" | "charging" | "airborne" | "flopped"

local R = Config.FRUIT_RADIUS
local CENTER_HEIGHT = Config.BOUNCER_HEIGHT - R -- fruit centre above the table top
local LEG_ROOT_RADIUS = 0.85 * R -- where legs enter the underside
local LEG_ROOT_Y = -0.5 * R
local DESYNC_GRACE = 0.5
local TABLE_CHECK_INTERVAL = 0.25

local APPLE_COLOR = Color3.fromRGB(214, 40, 40)
local GOLDEN_COLOR = Color3.fromRGB(255, 200, 40)

local remotes: { [string]: RemoteEvent } = {}

-- Local-only instances
local fruitModel: Model
local body: Part
local legFolder: Folder

local currentPad: BasePart? = nil
local surface = CFrame.identity -- top centre of the current table
local lastTableCheck = 0

local phase: Phase = "idle"
local chargeStart = 0
local launchAt = 0
local flight = 1
local launchVelocity = 0
local currentHeight = 0
local baseHeight = 0
local lastTapAt = 0
local localBounces = 0
local localCombo = 0
local landSquash = 0 -- 0..1, decays after each landing

-- Leg slots: which of the sockets still hold a leg.
local slotCount = 0
local slotFilled: { boolean } = {}
local shownMaterial = -1
local tilt = CFrame.identity -- lopsided lean toward missing legs

local knownPops = 0
local knownBanks = 0
local lastCritBounce = 0

local FruitController = {}

-- Building ------------------------------------------------------------------------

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

	body = localPart({
		Name = "Body",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * R * 2,
		Color = APPLE_COLOR,
		Material = Enum.Material.SmoothPlastic,
		Parent = fruitModel,
	})
	fruitModel.PrimaryPart = body

	local stem = localPart({
		Name = "Stem",
		Anchored = false,
		Massless = true,
		Size = Vector3.new(0.15, 0.45, 0.15),
		Color = Color3.fromRGB(90, 60, 30),
		Parent = fruitModel,
	})
	local weld = Instance.new("Weld")
	weld.Part0 = body
	weld.Part1 = stem
	weld.C0 = CFrame.new(0, R + 0.15, 0)
	weld.Parent = stem
	stem.CFrame = body.CFrame * weld.C0

	legFolder = Instance.new("Folder")
	legFolder.Name = "Legs"
	legFolder.Parent = fruitModel
end

-- Leg i of n, relative to the fruit centre: (root, tip).
local function legEnds(i: number, n: number): (Vector3, Vector3)
	local angle = (i - 1) / n * math.pi * 2
	local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
	local root = dir * LEG_ROOT_RADIUS + Vector3.new(0, LEG_ROOT_Y, 0)
	local tip = dir * Config.LEG_SPAN_RADIUS + Vector3.new(0, -CENTER_HEIGHT, 0)
	return root, tip
end

local function legRelativeCFrame(i: number, n: number): (CFrame, number)
	local root, tip = legEnds(i, n)
	local mid = (root + tip) / 2
	return CFrame.lookAt(mid, tip), (tip - root).Magnitude
end

local function updateTilt()
	local lean = Vector3.zero
	local missing = 0
	for i, filled in slotFilled do
		if not filled then
			local _, tip = legEnds(i, slotCount)
			lean += tip * Vector3.new(1, 0, 1)
			missing += 1
		end
	end
	if missing == 0 or lean.Magnitude < 1e-3 then
		tilt = CFrame.identity
		return
	end
	local up = Vector3.new(0, 1, 0)
	local axis = up:Cross(lean.Unit)
	tilt = CFrame.fromAxisAngle(axis, -0.12 * missing / slotCount)
end

local function rebuildLegs(sockets: number, legs: number, materialLevel: number)
	legFolder:ClearAllChildren()
	slotCount = sockets
	slotFilled = {}
	shownMaterial = materialLevel
	local material = RunLogic.legMaterial(materialLevel)
	for i = 1, sockets do
		slotFilled[i] = i <= legs
		if i <= legs then
			local relative, length = legRelativeCFrame(i, sockets)
			local leg = localPart({
				Name = `Leg{i}`,
				Anchored = false,
				Massless = true,
				Size = Vector3.new(0.14, 0.14, length),
				Color = material.color,
				Material = Enum.Material.SmoothPlastic,
			})
			leg.CFrame = body.CFrame * relative
			local weld = Instance.new("Weld")
			weld.Part0 = body
			weld.Part1 = leg
			weld.C0 = relative
			weld.Parent = leg
			leg.Parent = legFolder
		end
	end
	updateTilt()
end

-- Knock one leg off with a little fly-away piece.
local function popLeg()
	local candidates = {}
	for i, filled in slotFilled do
		if filled then
			table.insert(candidates, i)
		end
	end
	if #candidates == 0 then
		return
	end
	local slot = candidates[math.random(#candidates)]
	slotFilled[slot] = false
	local leg = legFolder:FindFirstChild(`Leg{slot}`)
	if leg and leg:IsA("BasePart") then
		local flying = leg:Clone()
		for _, child in flying:GetChildren() do
			child:Destroy()
		end
		flying.CFrame = leg.CFrame
		flying.Anchored = false
		flying.CanCollide = true
		flying.Parent = workspace
		local _, tip = legEnds(slot, slotCount)
		flying.AssemblyLinearVelocity = (
			body.CFrame:VectorToWorldSpace(tip * Vector3.new(1, 0, 1)).Unit * 14
		) + Vector3.new(0, 22, 0)
		flying.AssemblyAngularVelocity =
			Vector3.new(math.random(-15, 15), math.random(-15, 15), math.random(-15, 15))
		Debris:AddItem(flying, 2.5)
		leg:Destroy()
	end
	updateTilt()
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

-- Move the resting bouncer to the table we're standing at, or hide it.
local function updateTable()
	local pad = nearestPad()
	if pad == currentPad then
		return
	end
	currentPad = pad
	if pad then
		surface = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
		fruitModel.Parent = workspace
	else
		fruitModel.Parent = nil
	end
end

-- Run -----------------------------------------------------------------------------

local function upgrades(): Types.UpgradeLevels
	local snapshot = ClientState.snapshot
	return if snapshot then snapshot.upgrades else {}
end

local function legsNow(): number
	local snapshot = ClientState.snapshot
	return if snapshot then snapshot.run.legs else 0
end

local function setHeight(height: number)
	currentHeight = height
	launchVelocity = RunLogic.launchVelocity(height)
	flight = RunLogic.flightTime(height)
end

local function launch(now: number, height: number)
	phase = "airborne"
	launchAt = now
	lastTapAt = now
	localBounces += 1
	setHeight(height)
end

local function settle()
	phase = "idle"
	localCombo = 0
	landSquash = 1
end

-- Current charge 0..1 while Slam is held, else nil. Used by the HUD meter.
function FruitController.getCharge(): number?
	if phase ~= "charging" then
		return nil
	end
	return RunLogic.chargeFromHold(os.clock() - chargeStart)
end

function FruitController.pressSlam()
	local snapshot = ClientState.snapshot
	if not snapshot then
		return
	end
	local now = os.clock()

	if phase == "idle" then
		updateTable()
		if not currentPad then
			ClientState.Feedback:Fire("noTable")
			return
		end
		if snapshot.run.phase == "flopped" or legsNow() < Config.MIN_LEGS then
			ClientState.Feedback:Fire("needRepair")
			return
		end
		phase = "charging"
		chargeStart = now
		remotes.ChargeStart:FireServer()
		return
	end

	if phase == "airborne" then
		local sweet = RunLogic.sweetSpot(
			RunLogic.level(upgrades(), "SweetSpot"),
			legsNow(),
			RunLogic.sockets(RunLogic.level(upgrades(), "Sockets"))
		)
		local result = RunLogic.classifyTap(now - launchAt, flight, sweet, 0)
		if result == "good" or result == "perfect" then
			local perfect = result == "perfect"
			remotes.Reslam:FireServer(perfect)
			localCombo = if perfect then localCombo + 1 else 0
			landSquash = 1
			local golden = RunLogic.isGoldenBounce(localCombo)
			launch(now, RunLogic.bounceHeight(baseHeight, false, golden))
			ClientState.Feedback:Fire(
				if golden then "goldenBounce" elseif perfect then "perfect" else "good"
			)
			ClientState.Played:Fire("boing")
			if perfect then
				ClientState.Played:Fire("perfect")
			end
			if golden then
				ClientState.Played:Fire("megaBounce")
			end
		end
	end
end

function FruitController.releaseSlam()
	if phase ~= "charging" then
		return
	end
	local now = os.clock()
	local charge = RunLogic.chargeFromHold(now - chargeStart)
	remotes.Slam:FireServer()
	localCombo = 0
	baseHeight = RunLogic.slamHeight(charge, RunLogic.level(upgrades(), "LegMaterial"))
	launch(now, RunLogic.bounceHeight(baseHeight, false, false))
	ClientState.Played:Fire("boing")
end

-- Drawing -------------------------------------------------------------------------

local function draw(now: number, dt: number)
	if (phase == "idle" or phase == "flopped") and now - lastTableCheck >= TABLE_CHECK_INTERVAL then
		lastTableCheck = now
		updateTable()
	end
	if not currentPad then
		return
	end

	local height = 0
	local squash = 0
	local spin = 0
	if phase == "charging" then
		local charge = RunLogic.chargeFromHold(now - chargeStart)
		squash = charge * 0.35
		if RunLogic.isOverload(charge) then
			spin = math.sin(now * 60) * 0.06 -- strain shake in the red zone
		end
	elseif phase == "airborne" then
		local t = now - launchAt
		if t > RunLogic.settleTime(flight, 0) then
			ClientState.Feedback:Fire("settle")
			settle()
		elseif t < flight then
			height = launchVelocity * t - Config.GRAVITY * t * t / 2
			spin = t * 1.5
		else
			squash = 0.3 -- sitting on its legs, waiting for the re-slam
		end
	end

	landSquash = math.max(0, landSquash - dt * 5)
	squash = math.max(squash, landSquash * 0.3)

	local pose: CFrame
	if phase == "flopped" then
		-- On its side with the legs sticking out.
		pose = surface * CFrame.new(0, R, 0) * CFrame.Angles(0, 0, math.rad(100))
	else
		pose = surface
			* CFrame.new(0, CENTER_HEIGHT + height - squash, 0)
			* tilt
			* CFrame.Angles(0, spin, 0)
	end
	body.CFrame = pose
end

-- Snapshot reconciliation --------------------------------------------------------

local function onSnapshot(snapshot: Types.StateSnapshot, _previous: Types.StateSnapshot?)
	local run = snapshot.run
	local sockets = RunLogic.sockets(RunLogic.level(snapshot.upgrades, "Sockets"))
	local materialLevel = RunLogic.level(snapshot.upgrades, "LegMaterial")

	-- Legs: animate pops, rebuild on repair or upgrades.
	local filled = 0
	for _, f in slotFilled do
		if f then
			filled += 1
		end
	end
	if
		run.pops > knownPops
		and run.legs < filled
		and sockets == slotCount
		and materialLevel == shownMaterial
	then
		for _ = 1, filled - run.legs do
			popLeg()
		end
		ClientState.Feedback:Fire("pop")
		ClientState.Played:Fire("legPopped")
	elseif sockets ~= slotCount or materialLevel ~= shownMaterial or run.legs ~= filled then
		rebuildLegs(sockets, run.legs, materialLevel)
	end
	knownPops = run.pops

	body.Color = if run.golden then GOLDEN_COLOR else APPLE_COLOR
	body.Material = if run.golden then Enum.Material.Foil else Enum.Material.SmoothPlastic

	local now = os.clock()

	-- Crit and boosted heights come from the server; adopt them for the bounce in flight.
	if phase == "airborne" and run.bounces == localBounces then
		if math.abs(run.height - currentHeight) > 0.01 then
			setHeight(run.height)
		end
		localCombo = run.combo
		if run.crit and lastCritBounce ~= run.bounces then
			lastCritBounce = run.bounces
			ClientState.Feedback:Fire("crit")
		end
	end
	localBounces = math.max(localBounces, run.bounces)

	if run.banks > knownBanks then
		knownBanks = run.banks
		if run.phase ~= "flopped" then
			-- Caught: back on the table, ready for a new slam.
			settle()
		end
	end

	if run.phase == "flopped" then
		if phase ~= "flopped" then
			phase = "flopped"
			ClientState.Feedback:Fire("flop")
		end
	elseif phase == "flopped" then
		phase = "idle" -- repaired
	elseif run.phase == "idle" and phase == "airborne" and now - lastTapAt > DESYNC_GRACE then
		settle() -- the server settled it (late re-slam)
		localBounces = run.bounces
	elseif run.phase == "idle" and phase == "idle" then
		localBounces = run.bounces -- resync after a rejected slam
	end
end

-- Lifecycle -----------------------------------------------------------------------

function FruitController.init()
	for _, name in { "ChargeStart", "Slam", "Reslam" } do
		remotes[name] = Net.event(name :: any)
	end
	buildFruit()
	ClientState.Changed:Connect(onSnapshot)
	ClientState.ResetFruit:Connect(settle)
	if ClientState.snapshot then
		onSnapshot(ClientState.snapshot, nil)
	end
end

function FruitController.start()
	-- Left mouse anywhere in the world (buttons are game-processed and skipped).
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not gameProcessed and input.UserInputType == Enum.UserInputType.MouseButton1 then
			FruitController.pressSlam()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			FruitController.releaseSlam()
		end
	end)

	-- Space and gamepad A. Bound above default priority so Space slams instead of jumping.
	ContextActionService:BindActionAtPriority("Slam", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			FruitController.pressSlam()
		elseif
			inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel
		then
			FruitController.releaseSlam()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)

	RunService.RenderStepped:Connect(function(dt)
		draw(os.clock(), dt)
	end)
end

return FruitController
