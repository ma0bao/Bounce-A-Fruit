--!strict
-- The Fruit Stand: the walk-up shop in the hub where every upgrade is bought
-- (fruits, Ripeness, legs and boosts). The server builds or finds the stand,
-- tags its Counter for the client, and owns every purchase.
--
-- If Workspace/Map/FruitStand exists (a Model built in Studio, or the Blender
-- model blender/export/fruit_shop.fbx imported with the 3D Importer) its
-- BasePart named "Counter" or "Shop_Counter" is used. Otherwise a placeholder
-- stand is built from parts near the spawn. GUESS: placeholder art only.
--
-- Trust model: the client only names what it wants. The server checks the
-- id against the catalog, checks the player is at a stand, prices it from
-- shared config, and spends Juice. Equipping a fruit you own works anywhere.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Fruits = require(ReplicatedStorage.Shared.Fruits)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local ShopLogic = require(ReplicatedStorage.Shared.Util.ShopLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local FruitRun = require(script.Parent.FruitRun)
local PlayerData = require(script.Parent.PlayerData)
local RateLimit = require(script.Parent.Parent.Util.RateLimit)

local MAX_ID_LENGTH = 32
local STAND_POSITION = Vector3.new(0, 0, -34) -- behind the spawn, facing it (+Z)

local FruitStand = {}

-- Validation helpers -----------------------------------------------------------

local function validId(value: unknown): string?
	if typeof(value) ~= "string" or #value == 0 or #value > MAX_ID_LENGTH then
		return nil
	end
	return value
end

local function isAtStand(player: Player): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	for _, counter in CollectionService:GetTagged(Config.FRUIT_STAND_TAG) do
		if counter:IsA("BasePart") then
			local flat = (counter.Position - root.Position) * Vector3.new(1, 0, 1)
			if flat.Magnitude <= Config.FRUIT_STAND_BUY_RANGE then
				return true
			end
		end
	end
	return false
end

-- Shared first steps of every purchase: rate limit, id shape, loaded profile,
-- and standing at the stand. Returns the profile and id, or nil to drop.
local function begin(
	player: Player,
	key: string,
	rawId: unknown,
	needStand: boolean
): (Types.PlayerProfile?, string?)
	if not RateLimit.allow(player, key, 4, 4) then
		return nil, nil
	end
	local id = validId(rawId)
	if not id then
		return nil, nil
	end
	local profile = PlayerData.get(player)
	if not profile then
		return nil, nil
	end
	if needStand and not isAtStand(player) then
		FruitRun.sendState(player) -- resync a client that thought it was close
		return nil, nil
	end
	return profile, id
end

-- Spend Juice if the player has it. Returns false (and resyncs) if not.
local function spend(player: Player, profile: Types.PlayerProfile, cost: number?): boolean
	if cost == nil or cost <= 0 or profile.juice < cost then
		FruitRun.sendState(player)
		return false
	end
	profile.juice -= cost
	return true
end

-- Remote handlers ---------------------------------------------------------------

local function onBuyFruit(player: Player, rawId: unknown)
	local profile, id = begin(player, "BuyFruit", rawId, true)
	if not profile or not id then
		return
	end
	if Fruits.get(id) == nil or ShopLogic.owns(profile, id) then
		FruitRun.sendState(player)
		return
	end
	if not spend(player, profile, ShopLogic.fruitCost(id)) then
		return
	end
	profile.ownedFruits[id] = true
	profile.equippedFruit = id -- a new toy goes straight on the stand
	FruitRun.sendState(player)
end

local function onEquipFruit(player: Player, rawId: unknown)
	local profile, id = begin(player, "EquipFruit", rawId, false)
	if not profile or not id then
		return
	end
	if Fruits.get(id) == nil or not ShopLogic.owns(profile, id) then
		FruitRun.sendState(player)
		return
	end
	profile.equippedFruit = id
	FruitRun.sendState(player)
end

local function onBuyRipeness(player: Player, rawId: unknown)
	local profile, id = begin(player, "BuyRipeness", rawId, true)
	if not profile or not id then
		return
	end
	if Fruits.get(id) == nil or not ShopLogic.owns(profile, id) then
		FruitRun.sendState(player)
		return
	end
	local level = ShopLogic.ripeness(profile, id)
	if not spend(player, profile, ShopLogic.ripenessCost(id, level)) then
		return
	end
	profile.ripeness[id] = level + 1
	FruitRun.sendState(player)
end

local function onBuyUpgrade(player: Player, rawId: unknown)
	local profile, id = begin(player, "BuyUpgrade", rawId, true)
	if not profile or not id then
		return
	end
	if (Config.UPGRADES :: any)[id] == nil then
		return
	end
	local level = profile.upgrades[id] or 0
	if not spend(player, profile, RunLogic.upgradeCost(id, level)) then
		return
	end
	local socketsBefore = RunLogic.sockets(RunLogic.level(profile.upgrades, "Sockets"))
	profile.upgrades[id] = level + 1
	-- New sockets come with legs in them.
	profile.legs += RunLogic.sockets(RunLogic.level(profile.upgrades, "Sockets")) - socketsBefore
	FruitRun.sendState(player)
end

-- The placeholder stand ------------------------------------------------------------

local WOOD = Color3.fromRGB(196, 132, 74)
local DARK_WOOD = Color3.fromRGB(150, 95, 50)
local STRIPE_RED = Color3.fromRGB(235, 70, 80)
local STRIPE_WHITE = Color3.fromRGB(255, 250, 240)

local function part(model: Instance, props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	for key, value in props do
		(p :: any)[key] = value
	end
	p.Parent = model
	return p
end

local function ball(model: Instance, diameter: number, color: Color3, cframe: CFrame): Part
	return part(model, {
		Name = "Fruit",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * diameter,
		CFrame = cframe,
		Color = color,
		CanCollide = false,
	})
end

-- A big cartoon apple on the roof that bobs up and down: the stand's mascot.
local function buildMascot(model: Model, at: CFrame)
	local mascot = Instance.new("Model")
	mascot.Name = "Mascot"
	local body = ball(mascot, 4.5, Color3.fromRGB(220, 40, 45), at)
	body.Name = "Body"
	local function attach(p: Part)
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = body
		weld.Part1 = p
		weld.Parent = p
		p.Anchored = false
	end
	attach(part(mascot, {
		Name = "Stem",
		Size = Vector3.new(0.35, 1.2, 0.35),
		CFrame = at * CFrame.new(0, 2.6, 0),
		Color = Color3.fromRGB(100, 60, 30),
		CanCollide = false,
	}))
	attach(part(mascot, {
		Name = "Leaf",
		Size = Vector3.new(1.4, 0.2, 0.8),
		CFrame = at * CFrame.new(0.7, 2.7, 0) * CFrame.Angles(0, 0, math.rad(-25)),
		Color = Color3.fromRGB(90, 190, 70),
		CanCollide = false,
	}))
	for side = -1, 1, 2 do
		local eyeAt = at * CFrame.new(side * 0.8, 0.5, -2.0)
		attach(ball(mascot, 1.1, Color3.new(1, 1, 1), eyeAt))
		attach(ball(mascot, 0.55, Color3.fromRGB(30, 25, 25), eyeAt * CFrame.new(0, -0.05, -0.4)))
	end
	attach(part(mascot, {
		Name = "Smile",
		Size = Vector3.new(1.4, 0.25, 0.3),
		CFrame = at * CFrame.new(0, -0.6, -2.15),
		Color = Color3.fromRGB(60, 20, 20),
		CanCollide = false,
	}))
	mascot.PrimaryPart = body
	mascot.Parent = model

	-- One looping tween on the anchored body; welded parts follow.
	TweenService:Create(
		body,
		TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, -1, true),
		{ CFrame = at * CFrame.new(0, 1.2, 0) }
	):Play()
end

local function buildPlaceholderStand(): Model
	local model = Instance.new("Model")
	model.Name = "FruitStand"
	-- Faces +Z: the front of the counter looks toward the spawn.
	local origin = CFrame.new(STAND_POSITION) * CFrame.Angles(0, math.pi, 0)
	local function at(x: number, y: number, z: number): CFrame
		return origin * CFrame.new(x, y, z)
	end

	part(model, {
		Name = "Floor",
		Size = Vector3.new(20, 0.4, 12),
		CFrame = at(0, 0.2, 2),
		Color = DARK_WOOD,
		Material = Enum.Material.WoodPlanks,
	})
	local counter = part(model, {
		Name = "Counter",
		Size = Vector3.new(14, 3.5, 3.5),
		CFrame = at(0, 2.15, -1),
		Color = WOOD,
		Material = Enum.Material.WoodPlanks,
	})
	-- Fruit crates along the counter top, one per early fruit.
	local crateFruits = { "Apple", "Pear", "Orange", "Lemon", "Grapes" }
	for index, fruitId in crateFruits do
		local fruit = Fruits.getOrStarter(fruitId)
		local x = (index - (#crateFruits + 1) / 2) * 2.6
		part(model, {
			Name = "Crate",
			Size = Vector3.new(2.3, 0.9, 2.3),
			CFrame = at(x, 4.35, -1),
			Color = DARK_WOOD,
			Material = Enum.Material.Wood,
		})
		for k = 0, 2 do
			local angle = k * math.pi * 2 / 3
			ball(
				model,
				0.9,
				fruit.color,
				at(x + math.cos(angle) * 0.5, 5.0, -1 + math.sin(angle) * 0.5)
			)
		end
	end

	-- Corner posts and a candy-striped awning sloping toward the front.
	for _, x in { -6.8, 6.8 } do
		for _, z in { -3, 3 } do
			part(model, {
				Name = "Post",
				Size = Vector3.new(0.6, 10, 0.6),
				CFrame = at(x, 5, z),
				Color = STRIPE_WHITE,
			})
		end
	end
	local stripes = 8
	local width = 15 / stripes
	for index = 1, stripes do
		local x = (index - (stripes + 1) / 2) * width
		local color = if index % 2 == 1 then STRIPE_RED else STRIPE_WHITE
		part(model, {
			Name = "Awning",
			Size = Vector3.new(width, 0.3, 8),
			CFrame = at(x, 10.4, -0.3) * CFrame.Angles(math.rad(-14), 0, 0),
			Color = color,
		})
		-- Scalloped edge: a row of bobbles along the front.
		ball(model, width * 0.9, color, at(x, 9.4, -4.2))
	end

	-- The sign.
	local sign = part(model, {
		Name = "Sign",
		Size = Vector3.new(11, 2.6, 0.4),
		CFrame = at(0, 12.6, -2.2),
		Color = Color3.fromRGB(255, 220, 80),
	})
	local surface = Instance.new("SurfaceGui")
	surface.Face = Enum.NormalId.Front -- the side facing the spawn
	surface.PixelsPerStud = 40
	surface.Parent = sign
	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.Font = Enum.Font.FredokaOne
	text.Text = "FRUIT STAND"
	text.TextScaled = true
	text.TextColor3 = Color3.fromRGB(235, 60, 70)
	text.TextStrokeTransparency = 0
	text.TextStrokeColor3 = Color3.new(1, 1, 1)
	text.Parent = surface

	buildMascot(model, at(0, 16.5, -1))

	-- A little sparkle and warm light so it reads as special from the spawn.
	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Rate = 4
	sparkles.Lifetime = NumberRange.new(1.5, 2.5)
	sparkles.Speed = NumberRange.new(1, 2)
	sparkles.SpreadAngle = Vector2.new(180, 180)
	sparkles.Size = NumberSequence.new(0.4, 0)
	sparkles.LightEmission = 1
	sparkles.Color = ColorSequence.new(Color3.fromRGB(255, 230, 120))
	sparkles.Parent = sign
	local light = Instance.new("PointLight")
	light.Range = 18
	light.Brightness = 1.2
	light.Color = Color3.fromRGB(255, 220, 170)
	light.Parent = counter

	model.PrimaryPart = counter
	return model
end

local function setupCounter(counter: BasePart)
	CollectionService:AddTag(counter, Config.FRUIT_STAND_TAG)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "ShopPrompt"
	prompt.ActionText = "Shop!"
	prompt.ObjectText = "Fruit Stand"
	prompt.HoldDuration = 0
	prompt.KeyboardKeyCode = Enum.KeyCode.F
	prompt.MaxActivationDistance = Config.FRUIT_STAND_PROMPT_RANGE
	prompt.RequiresLineOfSight = false
	prompt.Parent = counter
end

-- Public API (DevCheats) --------------------------------------------------------------

function FruitStand.setAllFruits(player: Player, owned: boolean)
	local profile = PlayerData.get(player)
	if not profile then
		return
	end
	profile.ownedFruits = {}
	if owned then
		for _, fruit in Fruits.LIST do
			if fruit.id ~= Fruits.STARTER then
				profile.ownedFruits[fruit.id] = true
			end
		end
	else
		profile.ripeness = {}
		profile.equippedFruit = Fruits.STARTER
	end
	FruitRun.sendState(player)
end

-- Lifecycle -----------------------------------------------------------------------------

function FruitStand.init()
	Net.event("BuyFruit").OnServerEvent:Connect(onBuyFruit)
	Net.event("EquipFruit").OnServerEvent:Connect(onEquipFruit)
	Net.event("BuyRipeness").OnServerEvent:Connect(onBuyRipeness)
	Net.event("BuyUpgrade").OnServerEvent:Connect(onBuyUpgrade)
end

function FruitStand.start()
	-- Runs after every init(), so Tables has already built (or found) the map.
	local map = workspace:FindFirstChild("Map")
	local stand: Instance? = map and map:FindFirstChild("FruitStand")
	if not stand then
		local built = buildPlaceholderStand()
		built.Parent = map or workspace
		stand = built
	end
	assert(stand, "FruitStand missing")
	local counter = stand:FindFirstChild("Counter", true)
		or stand:FindFirstChild("Shop_Counter", true)
	if counter and counter:IsA("BasePart") then
		setupCounter(counter)
	else
		warn("[FruitStand] Map/FruitStand has no BasePart named Counter or Shop_Counter")
	end
end

return FruitStand
