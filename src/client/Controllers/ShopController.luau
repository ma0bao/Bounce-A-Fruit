--!strict
-- The Fruit Stand shop. Opens from the stand's ProximityPrompt (the server puts
-- one in every Part tagged Config.FRUIT_STAND_TAG) and sells everything:
-- fruits, Ripeness, and the leg and boost upgrades.
--
-- Renders server snapshots and requests purchases. It never decides an
-- outcome: a celebration plays only once a snapshot shows the change, and a
-- request with no change after a second is treated as refused.
--   Close: the X button, gamepad B, or walk away from the stand.

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local Fruits = require(ReplicatedStorage.Shared.Fruits)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local ShopLogic = require(ReplicatedStorage.Shared.Util.ShopLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local ClientState = require(script.Parent.Parent.ClientState)

-- Look --------------------------------------------------------------------------

local FONT = Enum.Font.FredokaOne
local INK = Color3.fromRGB(45, 30, 40)
local WHITE = Color3.new(1, 1, 1)
local CREAM = Color3.fromRGB(255, 249, 235)
local PAPER = Color3.fromRGB(255, 255, 255)
local GREEN = Color3.fromRGB(60, 210, 90)
local BLUE = Color3.fromRGB(70, 150, 255)
local PURPLE = Color3.fromRGB(170, 90, 240)
local PINK = Color3.fromRGB(255, 90, 130)
local GOLD = Color3.fromRGB(255, 200, 40)
local GREY = Color3.fromRGB(165, 160, 175)
local RED = Color3.fromRGB(240, 70, 70)
local DARK = Color3.fromRGB(30, 20, 45)

local TAB_COLORS: { [string]: Color3 } = {
	Fruits = PINK,
	Legs = BLUE,
	Boosts = PURPLE,
}

local CONFETTI_COLORS = {
	Color3.fromRGB(255, 90, 130),
	Color3.fromRGB(255, 200, 40),
	Color3.fromRGB(60, 210, 90),
	Color3.fromRGB(70, 150, 255),
	Color3.fromRGB(170, 90, 240),
	Color3.fromRGB(255, 140, 40),
}

-- Kid-friendly names for Config.UPGRADES ids.
local UPGRADE_LOOK: { [string]: { name: string, icon: string, color: Color3 } } = {
	LegMaterial = { name = "Leg Rack", icon = "🍴", color = Color3.fromRGB(120, 190, 255) },
	Sockets = { name = "More Legs!", icon = "🦵", color = Color3.fromRGB(255, 160, 80) },
	SweetSpot = { name = "Perfect Ring", icon = "🎯", color = Color3.fromRGB(255, 110, 150) },
	CritChance = {
		name = "Super BOING Chance",
		icon = "💥",
		color = Color3.fromRGB(255, 200, 60),
	},
}

-- TODO: fill in rbxassetid://... ids once picked in Studio (we can't check ids
-- from here). An empty id plays nothing.
local SOUNDS: { [string]: string } = {
	open = "",
	tab = "",
	buy = "",
	unbox = "",
	equip = "",
	ripen = "",
	deny = "",
}

-- Fruits further than this past the cheapest one you don't own are a mystery.
local MYSTERY_AHEAD = 2
local CLOSE_SLACK = 8 -- studs beyond the prompt range before the shop closes itself
local REFUSED_AFTER = 2.5 -- seconds without a change before a request counts as refused

-- State -------------------------------------------------------------------------

type Anim = {
	target: GuiObject,
	scale: UIScale,
	basePosition: UDim2,
	shakes: boolean, -- false for layout children, whose Position the layout owns
	invite: boolean, -- affordable: gently pulse and wiggle
	popAt: number,
	shakeAt: number,
	phase: number,
}

type Preview = { model: Model, offset: number }

type FruitCard = {
	card: TextButton,
	viewport: ViewportFrame,
	name: TextLabel,
	action: TextButton,
	bar: Frame,
	barFill: Frame,
	check: TextLabel,
	stroke: UIStroke,
}

type UpgradeCard = {
	effect: TextLabel,
	action: TextButton,
	pips: { Frame },
}

type Pending = { token: number, button: GuiObject }

local remotes: { [string]: RemoteEvent } = {}

local gui: ScreenGui
local root: Frame
local panel: Frame
local panelScale: UIScale
local juiceLabel: TextLabel
local goalLabel: TextLabel
local goalFill: Frame
local toastLabel: TextLabel
local toastScale: UIScale
local tabButtons: { [string]: TextButton } = {}
local pages: { [string]: GuiObject } = {}
local fruitCards: { [string]: FruitCard } = {}
local upgradeCards: { [string]: UpgradeCard } = {}

local detail = {} :: {
	viewport: ViewportFrame,
	name: TextLabel,
	zone: TextLabel,
	feel: TextLabel,
	trick: TextLabel,
	value: TextLabel,
	action: TextButton,
	ripenTitle: TextLabel,
	pipRow: Frame,
	pips: { Frame },
	ripen: TextButton,
	masteryLabel: TextLabel,
	masteryFill: Frame,
}

local unbox = {} :: {
	overlay: Frame,
	rays: Frame,
	viewport: ViewportFrame,
	holderScale: UIScale,
	titleScale: UIScale,
	name: TextLabel,
	trick: TextLabel,
	equip: TextButton,
	id: string,
}

local anims: { [GuiObject]: Anim } = {}
local previews: { [ViewportFrame]: Preview } = {}
local soundCache: { [string]: Sound } = {}

local isOpen = false
local openToken = 0
local stand: BasePart? = nil
local standPrompt: ProximityPrompt? = nil
local loopConnection: RBXScriptConnection? = nil
local spin = 0
local currentTab = "Fruits"
local selectedFruit = Fruits.STARTER
local pending: Pending? = nil
local pendingToken = 0
local toastToken = 0

local ShopController = {}

-- Small helpers -----------------------------------------------------------------

local function corner(parent: Instance, scale: number?, offset: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(scale or 0, offset or 12)
	c.Parent = parent
end

local function stroke(parent: Instance, thickness: number, color: Color3?): UIStroke
	local s = Instance.new("UIStroke")
	s.Thickness = thickness
	s.Color = color or INK
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function limit(parent: Instance, maxSize: Vector2)
	local c = Instance.new("UISizeConstraint")
	c.MaxSize = maxSize
	c.Parent = parent
end

local function aspect(parent: Instance, ratio: number): UIAspectRatioConstraint
	local c = Instance.new("UIAspectRatioConstraint")
	c.AspectRatio = ratio
	c.Parent = parent
	return c
end

local function frame(props: { [string]: any }): Frame
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	for key, value in props do
		if key ~= "Parent" then
			(f :: any)[key] = value
		end
	end
	f.Parent = props.Parent
	return f
end

local function label(props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = FONT
	l.TextScaled = true
	l.TextColor3 = WHITE
	l.TextStrokeTransparency = 0.2
	l.TextStrokeColor3 = INK
	for key, value in props do
		if key ~= "Parent" then
			(l :: any)[key] = value
		end
	end
	l.Parent = props.Parent
	return l
end

local function button(props: { [string]: any }): TextButton
	local b = Instance.new("TextButton")
	b.Font = FONT
	b.TextScaled = true
	b.TextColor3 = WHITE
	b.TextStrokeTransparency = 0.25
	b.TextStrokeColor3 = INK
	b.AutoButtonColor = true
	b.BorderSizePixel = 0
	for key, value in props do
		if key ~= "Parent" then
			(b :: any)[key] = value
		end
	end
	corner(b, 0.25, 0)
	stroke(b, 3)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.06, 0)
	padding.PaddingRight = UDim.new(0.06, 0)
	padding.PaddingTop = UDim.new(0.14, 0)
	padding.PaddingBottom = UDim.new(0.14, 0)
	padding.Parent = b
	b.Parent = props.Parent
	return b
end

local function tween(
	instance: Instance,
	seconds: number,
	goal: { [string]: any },
	style: Enum.EasingStyle?
)
	local t = TweenService:Create(
		instance,
		TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		goal
	)
	t:Play()
	return t
end

local function play(name: string)
	local id = SOUNDS[name]
	if not id or id == "" then
		return
	end
	local sound = soundCache[id]
	if not sound then
		local created = Instance.new("Sound")
		created.SoundId = id
		created.Parent = gui
		soundCache[id] = created
		sound = created
	end
	SoundService:PlayLocalSound(sound)
end

local function multiplierText(value: number): string
	if value >= 10 then
		return Format.short(math.floor(value + 0.5))
	end
	return string.format("%g", math.floor(value * 10 + 0.5) / 10)
end

-- The fruit fields of a snapshot, with fallbacks if a field hasn't arrived yet.
local function fruitState(snapshot: Types.StateSnapshot): ShopLogic.FruitState
	return ShopLogic.stateOf(snapshot)
end

local function describeUpgrade(id: string, level: number): string
	if id == "LegMaterial" then
		return RunLogic.legMaterial(level).name
	elseif id == "Sockets" then
		return `{RunLogic.sockets(level)} legs`
	elseif id == "SweetSpot" then
		if level <= 0 then
			return "Normal ring"
		end
		return `{math.round(level * Config.SWEET_SPOT_PER_LEVEL / Config.SWEET_SPOT * 100)}% bigger ring`
	elseif id == "CritChance" then
		return `{math.round(
			(Config.BASE_SUPER_CHANCE + level * Config.SUPER_CHANCE_PER_LEVEL) * 100
		)}% Super BOING`
	end
	return ""
end

-- Animation ---------------------------------------------------------------------

local function animFor(target: GuiObject, shakes: boolean): Anim
	local existing = anims[target]
	if existing then
		return existing
	end
	local scale = Instance.new("UIScale")
	scale.Parent = target
	local anim: Anim = {
		target = target,
		scale = scale,
		basePosition = target.Position,
		shakes = shakes,
		invite = false,
		popAt = -math.huge,
		shakeAt = -math.huge,
		phase = math.random() * 3,
	}
	anims[target] = anim
	return anim
end

-- Squash, then overshoot back to 1.
local function popScale(elapsed: number): number
	if elapsed < 0 or elapsed > 0.45 then
		return 1
	end
	if elapsed < 0.08 then
		return 1 - 0.15 * (elapsed / 0.08)
	end
	local k = (elapsed - 0.08) / 0.37
	return 0.85 + 0.15 * k + 0.35 * math.sin(k * math.pi) * (1 - k)
end

local function popObject(target: GuiObject)
	animFor(target, false).popAt = os.clock()
end

local function shake(target: GuiObject)
	animFor(target, true).shakeAt = os.clock()
end

local function stepAnims(now: number)
	for target, a in anims do
		local s = popScale(now - a.popAt)
		if a.invite then
			s *= 1 + 0.035 * math.sin(now * 5 + a.phase)
		end
		a.scale.Scale = s
		if a.shakes then
			local e = now - a.shakeAt
			local dx = if e < 0.4 then math.sin(e * 45) * 10 * (1 - e / 0.4) else 0
			target.Position = a.basePosition + UDim2.fromOffset(dx, 0)
		end
		local w = (now + a.phase) % 3.2
		target.Rotation = if a.invite and w < 0.4 then math.sin(w * 30) * 5 * (1 - w / 0.4) else 0
	end
end

local function centerOf(target: GuiObject): Vector2
	return target.AbsolutePosition + target.AbsoluteSize / 2 - gui.AbsolutePosition
end

local function confetti(center: Vector2, count: number)
	for _ = 1, count do
		local piece = frame({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(center.X, center.Y),
			Size = UDim2.fromOffset(math.random(8, 15), math.random(5, 9)),
			BackgroundColor3 = CONFETTI_COLORS[math.random(1, #CONFETTI_COLORS)],
			Rotation = math.random(0, 360),
			ZIndex = 30,
			Parent = gui,
		})
		local angle = math.random() * math.pi * 2
		local distance = 70 + math.random() * 150
		local target = center
			+ Vector2.new(math.cos(angle), math.sin(angle)) * distance
			+ Vector2.new(0, 50)
		tween(piece, 0.8, {
			Position = UDim2.fromOffset(target.X, target.Y),
			Rotation = piece.Rotation + math.random(-400, 400),
			BackgroundTransparency = 1,
		})
		Debris:AddItem(piece, 0.9)
	end
end

local function floatText(center: Vector2, text: string, color: Color3)
	local l = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(center.X, center.Y),
		Size = UDim2.fromOffset(240, 46),
		Text = text,
		TextColor3 = color,
		ZIndex = 31,
		Parent = gui,
	})
	local s = Instance.new("UIScale")
	s.Scale = 0.5
	s.Parent = l
	tween(s, 0.25, { Scale = 1 }, Enum.EasingStyle.Back)
	tween(l, 1, {
		Position = UDim2.fromOffset(center.X, center.Y - 70),
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	})
	Debris:AddItem(l, 1.1)
end

local function toast(text: string, color: Color3?)
	toastToken += 1
	local token = toastToken
	toastLabel.Text = text
	toastLabel.TextColor3 = color or WHITE
	toastLabel.Visible = true
	toastScale.Scale = 0.6
	tween(toastScale, 0.25, { Scale = 1 }, Enum.EasingStyle.Back)
	task.delay(1.6, function()
		if toastToken == token then
			toastLabel.Visible = false
		end
	end)
end

local function celebrate(target: GuiObject, sound: string)
	popObject(target)
	confetti(centerOf(target), 24)
	play(sound)
end

-- Requests ----------------------------------------------------------------------

local function deny(target: GuiObject, need: number?)
	shake(target)
	play("deny")
	if need and need > 0 then
		toast(`Need {Format.short(math.ceil(need))} more Juice! Keep bouncing!`)
	else
		toast("Not yet! Keep bouncing!")
	end
end

-- Remember a request so a missing answer can be shown as refused.
local function setPending(target: GuiObject)
	pendingToken += 1
	local token = pendingToken
	pending = { token = token, button = target }
	popObject(target)
	task.delay(REFUSED_AFTER, function()
		local current = pending
		if current and current.token == token then
			pending = nil
			deny(current.button, nil)
		end
	end)
end

local function request(remote: string, id: string, target: GuiObject, cost: number?)
	local snapshot = ClientState.snapshot
	if not snapshot then
		return
	end
	if cost and snapshot.juice < cost then
		deny(target, cost - snapshot.juice)
		return
	end
	remotes[remote]:FireServer(id)
	setPending(target)
end

local function fruitAction(id: string, target: GuiObject)
	local snapshot = ClientState.snapshot
	local fruit = Fruits.get(id)
	if not snapshot or not fruit then
		return
	end
	local state = fruitState(snapshot)
	if ShopLogic.owns(state, id) then
		if state.equippedFruit == id then
			popObject(target)
			toast(`{fruit.displayName} is already bouncing!`)
			return
		end
		request("EquipFruit", id, target, nil)
	else
		request("BuyFruit", id, target, ShopLogic.fruitCost(id))
	end
end

-- Fruit previews ----------------------------------------------------------------

local function previewPart(
	model: Model,
	shape: Enum.PartType,
	size: Vector3,
	color: Color3,
	cframe: CFrame
): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.Shape = shape
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.CFrame = cframe
	p.Parent = model
	return p
end

local function ball(model: Model, diameter: number, color: Color3, position: Vector3): Part
	return previewPart(
		model,
		Enum.PartType.Ball,
		Vector3.one * diameter,
		color,
		CFrame.new(position)
	)
end

local function buildFruitModel(fruit: Fruits.Fruit): Model
	local model = Instance.new("Model")
	local d = fruit.size
	local top = d * 0.5
	if fruit.shape == "tall" then
		ball(model, d, fruit.color, Vector3.new(0, -0.15 * d, 0))
		ball(model, d * 0.72, fruit.color, Vector3.new(0, 0.3 * d, 0))
		top = 0.66 * d
	elseif fruit.shape == "bunch" then
		local s = d * 0.42
		for _, offset in
			{
				Vector3.new(-0.25, 0.18, 0),
				Vector3.new(0, 0.18, 0.05),
				Vector3.new(0.25, 0.18, 0),
				Vector3.new(-0.13, -0.12, 0.1),
				Vector3.new(0.13, -0.12, 0.1),
				Vector3.new(0, -0.38, 0.05),
			}
		do
			ball(model, s, fruit.color, offset * d)
		end
		top = 0.39 * d
	elseif fruit.shape == "star" then
		ball(model, d * 0.55, fruit.color, Vector3.zero)
		for k = 0, 4 do
			local spike = previewPart(
				model,
				Enum.PartType.Block,
				Vector3.new(0.26 * d, 0.5 * d, 0.26 * d),
				fruit.color,
				CFrame.Angles(0, 0, math.rad(k * 72)) * CFrame.new(0, 0.4 * d, 0)
			)
			spike.Material = Enum.Material.Neon
		end
		local glow = ball(model, d * 0.3, fruit.accent, Vector3.new(0, 0, 0.18 * d))
		glow.Material = Enum.Material.Neon
		top = 0
	else
		ball(model, d, fruit.color, Vector3.zero)
	end
	if top > 0 then
		previewPart(
			model,
			Enum.PartType.Block,
			Vector3.new(0.08, 0.28, 0.08) * d,
			Color3.fromRGB(110, 70, 40),
			CFrame.new(0, top + 0.08 * d, 0)
		)
		previewPart(
			model,
			Enum.PartType.Block,
			Vector3.new(0.3, 0.05, 0.16) * d,
			fruit.accent,
			CFrame.new(0.14 * d, top + 0.12 * d, 0) * CFrame.Angles(0, 0, math.rad(25))
		)
	end
	model.WorldPivot = CFrame.identity
	return model
end

local function setPreview(viewport: ViewportFrame, fruit: Fruits.Fruit)
	local old = previews[viewport]
	if old then
		old.model:Destroy()
	end
	local model = buildFruitModel(fruit)
	model.Parent = viewport
	previews[viewport] = { model = model, offset = math.random() * math.pi * 2 }
end

local function makeViewport(props: { [string]: any }): ViewportFrame
	local v = Instance.new("ViewportFrame")
	v.BackgroundTransparency = 1
	v.Ambient = Color3.fromRGB(190, 190, 200)
	v.LightColor = Color3.new(1, 1, 1)
	v.LightDirection = Vector3.new(-1, -1.5, -1)
	for key, value in props do
		if key ~= "Parent" then
			(v :: any)[key] = value
		end
	end
	local camera = Instance.new("Camera")
	camera.FieldOfView = 30
	camera.CFrame = CFrame.lookAt(Vector3.new(0, 1.4, 9), Vector3.zero)
	camera.Parent = v
	v.CurrentCamera = camera
	v.Parent = props.Parent
	return v
end

local function stepPreviews(dt: number)
	spin += dt * 1.3
	for viewport, preview in previews do
		-- Only spin what can be seen (the Fruits tab, details or the unboxing).
		if viewport.Visible and viewport:FindFirstAncestorWhichIsA("GuiObject") ~= nil then
			local page = pages.Fruits
			local onHiddenPage = page ~= nil and not page.Visible and viewport:IsDescendantOf(page)
			if not onHiddenPage then
				preview.model:PivotTo(CFrame.Angles(0, spin + preview.offset, 0))
			end
		end
	end
end

-- Building ----------------------------------------------------------------------

local function makePips(parent: Instance, count: number): { Frame }
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0.012, 0)
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = parent
	local pips = {}
	local width = math.min(0.088, 0.95 / math.max(count, 1))
	for i = 1, count do
		local pip = frame({
			LayoutOrder = i,
			Size = UDim2.fromScale(width, 1),
			BackgroundColor3 = GREY,
			Parent = parent,
		})
		corner(pip, 0.5, 0)
		stroke(pip, 2)
		table.insert(pips, pip)
	end
	return pips
end

local function setPips(pips: { Frame }, filled: number, color: Color3)
	for i, pip in pips do
		pip.BackgroundColor3 = if i <= filled then color else GREY
	end
end

local function selectFruit(id: string)
	selectedFruit = id
	local fruit = Fruits.get(id)
	if fruit then
		setPreview(detail.viewport, fruit)
	end
	local snapshot = ClientState.snapshot
	if snapshot then
		ShopController.render(snapshot)
	end
	popObject(detail.viewport)
end

local function buildFruitCard(parent: Instance, fruit: Fruits.Fruit)
	local card = Instance.new("TextButton")
	card.Name = fruit.id
	card.Text = ""
	card.AutoButtonColor = false
	card.LayoutOrder = fruit.order
	card.BackgroundColor3 = PAPER
	card.BorderSizePixel = 0
	card.Parent = parent
	corner(card, 0.1, 0)
	local cardStroke = stroke(card, 3)

	local viewport = makeViewport({
		Position = UDim2.fromScale(0.08, 0.03),
		Size = UDim2.fromScale(0.84, 0.52),
		Parent = card,
	})
	setPreview(viewport, fruit)

	local name = label({
		Position = UDim2.fromScale(0.05, 0.55),
		Size = UDim2.fromScale(0.9, 0.14),
		Text = fruit.displayName,
		TextColor3 = INK,
		TextStrokeTransparency = 1,
		Parent = card,
	})

	local action = button({
		Position = UDim2.fromScale(0.07, 0.7),
		Size = UDim2.fromScale(0.86, 0.19),
		BackgroundColor3 = GREEN,
		Text = "",
		Parent = card,
	})

	local bar = frame({
		Position = UDim2.fromScale(0.1, 0.91),
		Size = UDim2.fromScale(0.8, 0.05),
		BackgroundColor3 = Color3.fromRGB(225, 220, 230),
		Parent = card,
	})
	corner(bar, 0.5, 0)
	local barFill = frame({
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = GOLD,
		Parent = bar,
	})
	corner(barFill, 0.5, 0)

	local check = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.88, 0.08),
		Size = UDim2.fromScale(0.22, 0.17),
		BackgroundTransparency = 0,
		BackgroundColor3 = GREEN,
		Text = "✓",
		Visible = false,
		Parent = card,
	})
	corner(check, 0.5, 0)
	stroke(check, 2)

	card.Activated:Connect(function()
		selectFruit(fruit.id)
	end)
	action.Activated:Connect(function()
		selectFruit(fruit.id)
		fruitAction(fruit.id, action)
	end)

	animFor(action, true)
	animFor(card, false)

	fruitCards[fruit.id] = {
		card = card,
		viewport = viewport,
		name = name,
		action = action,
		bar = bar,
		barFill = barFill,
		check = check,
		stroke = cardStroke,
	}
end

local function buildDetails(parent: Instance)
	local box = frame({
		Name = "Details",
		Position = UDim2.fromScale(0.62, 0),
		Size = UDim2.fromScale(0.38, 1),
		BackgroundColor3 = PAPER,
		Parent = parent,
	})
	corner(box, 0.06, 0)
	stroke(box, 3)

	detail.viewport = makeViewport({
		Position = UDim2.fromScale(0.15, 0.01),
		Size = UDim2.fromScale(0.7, 0.3),
		Parent = box,
	})
	detail.name = label({
		Position = UDim2.fromScale(0.05, 0.3),
		Size = UDim2.fromScale(0.9, 0.09),
		TextColor3 = PINK,
		Parent = box,
	})
	detail.zone = label({
		Position = UDim2.fromScale(0.05, 0.39),
		Size = UDim2.fromScale(0.9, 0.045),
		TextColor3 = Color3.fromRGB(120, 110, 130),
		TextStrokeTransparency = 1,
		Parent = box,
	})
	detail.feel = label({
		Position = UDim2.fromScale(0.05, 0.44),
		Size = UDim2.fromScale(0.9, 0.05),
		TextColor3 = INK,
		TextStrokeTransparency = 1,
		Parent = box,
	})
	detail.trick = label({
		Position = UDim2.fromScale(0.05, 0.495),
		Size = UDim2.fromScale(0.9, 0.05),
		TextColor3 = Color3.fromRGB(230, 140, 0),
		TextStrokeTransparency = 1,
		Parent = box,
	})
	detail.value = label({
		Position = UDim2.fromScale(0.05, 0.55),
		Size = UDim2.fromScale(0.9, 0.055),
		TextColor3 = GOLD,
		Parent = box,
	})

	detail.ripenTitle = label({
		Position = UDim2.fromScale(0.05, 0.615),
		Size = UDim2.fromScale(0.9, 0.04),
		TextColor3 = INK,
		TextStrokeTransparency = 1,
		Text = "Ripeness",
		Parent = box,
	})
	detail.pipRow = frame({
		Position = UDim2.fromScale(0.05, 0.66),
		Size = UDim2.fromScale(0.9, 0.04),
		BackgroundTransparency = 1,
		Parent = box,
	})
	detail.pips = makePips(detail.pipRow, Fruits.MAX_RIPENESS)
	detail.ripen = button({
		Position = UDim2.fromScale(0.12, 0.71),
		Size = UDim2.fromScale(0.76, 0.075),
		BackgroundColor3 = Color3.fromRGB(255, 140, 40),
		Text = "Ripen!",
		Parent = box,
	})
	detail.ripen.Activated:Connect(function()
		local snapshot = ClientState.snapshot
		if not snapshot then
			return
		end
		local state = fruitState(snapshot)
		if not ShopLogic.owns(state, selectedFruit) then
			return
		end
		local cost = ShopLogic.ripenessCost(selectedFruit, ShopLogic.ripeness(state, selectedFruit))
		if not cost then
			popObject(detail.ripen)
			toast("Fully ripe! Yum!", GOLD)
			return
		end
		request("BuyRipeness", selectedFruit, detail.ripen, cost)
	end)
	animFor(detail.ripen, true)

	detail.masteryLabel = label({
		Position = UDim2.fromScale(0.05, 0.795),
		Size = UDim2.fromScale(0.9, 0.04),
		TextColor3 = PURPLE,
		TextStrokeTransparency = 1,
		Parent = box,
	})
	local masteryBar = frame({
		Position = UDim2.fromScale(0.1, 0.84),
		Size = UDim2.fromScale(0.8, 0.025),
		BackgroundColor3 = Color3.fromRGB(225, 220, 230),
		Parent = box,
	})
	corner(masteryBar, 0.5, 0)
	detail.masteryFill = frame({
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = PURPLE,
		Parent = masteryBar,
	})
	corner(detail.masteryFill, 0.5, 0)

	detail.action = button({
		Position = UDim2.fromScale(0.08, 0.885),
		Size = UDim2.fromScale(0.84, 0.1),
		BackgroundColor3 = GREEN,
		Text = "",
		Parent = box,
	})
	detail.action.Activated:Connect(function()
		fruitAction(selectedFruit, detail.action)
	end)
	animFor(detail.action, true)
	animFor(detail.viewport, false)
end

local function buildUpgradeCard(parent: Instance, id: string, order: number)
	local def = (Config.UPGRADES :: any)[id]
	if not def then
		return
	end
	local look = UPGRADE_LOOK[id] or { name = def.displayName, icon = "⭐", color = BLUE }

	local card = frame({
		Name = id,
		LayoutOrder = order,
		Size = UDim2.fromScale(0.98, 0),
		BackgroundColor3 = PAPER,
		Parent = parent,
	})
	-- Height follows width: with FitWithinMaxSize a 0-height card shrank to 0 x 0.
	local cardAspect = aspect(card, 5.5)
	cardAspect.AspectType = Enum.AspectType.ScaleWithParentSize
	cardAspect.DominantAxis = Enum.DominantAxis.Width
	corner(card, 0.2, 0)
	stroke(card, 3)

	local icon = label({
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0.02, 0.5),
		Size = UDim2.fromScale(0.8, 0.8),
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		BackgroundTransparency = 0,
		BackgroundColor3 = look.color,
		Text = look.icon,
		TextStrokeTransparency = 1,
		Parent = card,
	})
	corner(icon, 0.5, 0)
	stroke(icon, 3)

	label({
		Position = UDim2.fromScale(0.19, 0.08),
		Size = UDim2.fromScale(0.42, 0.36),
		Text = look.name,
		TextColor3 = look.color,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local effect = label({
		Position = UDim2.fromScale(0.19, 0.46),
		Size = UDim2.fromScale(0.42, 0.24),
		TextColor3 = INK,
		TextStrokeTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local pipRow = frame({
		Position = UDim2.fromScale(0.19, 0.74),
		Size = UDim2.fromScale(0.42, 0.15),
		BackgroundTransparency = 1,
		Parent = card,
	})
	local pips = makePips(pipRow, def.maxLevel)

	local action = button({
		Position = UDim2.fromScale(0.64, 0.15),
		Size = UDim2.fromScale(0.34, 0.7),
		BackgroundColor3 = GREEN,
		Text = "",
		Parent = card,
	})
	action.Activated:Connect(function()
		local snapshot = ClientState.snapshot
		if not snapshot then
			return
		end
		local cost = RunLogic.upgradeCost(id, snapshot.upgrades[id] or 0)
		if not cost then
			popObject(action)
			toast(`{look.name} is maxed out!`, PURPLE)
			return
		end
		request("BuyUpgrade", id, action, cost)
	end)
	animFor(action, true)

	upgradeCards[id] = { effect = effect, action = action, pips = pips }
end

local function buildUnboxing()
	local overlay = frame({
		Name = "Unboxing",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.25,
		Active = true,
		Visible = false,
		ZIndex = 10,
		Parent = gui,
	})
	unbox.overlay = overlay

	local rays = frame({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromScale(1.1, 1.1),
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		BackgroundTransparency = 1,
		Parent = overlay,
	})
	for k = 0, 5 do
		frame({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.08, 1),
			Rotation = k * 30,
			BackgroundColor3 = GOLD,
			BackgroundTransparency = 0.6,
			Parent = rays,
		})
	end
	unbox.rays = rays

	local holder = frame({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromScale(0.45, 0.45),
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		BackgroundTransparency = 1,
		Parent = overlay,
	})
	local holderScale = Instance.new("UIScale")
	holderScale.Parent = holder
	unbox.holderScale = holderScale
	unbox.viewport = makeViewport({ Size = UDim2.fromScale(1, 1), Parent = holder })

	local title = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.1),
		Size = UDim2.fromScale(0.7, 0.12),
		Text = "NEW FRUIT!",
		TextColor3 = GOLD,
		Parent = overlay,
	})
	limit(title, Vector2.new(700, 110))
	local titleScale = Instance.new("UIScale")
	titleScale.Parent = title
	unbox.titleScale = titleScale

	unbox.name = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.7),
		Size = UDim2.fromScale(0.6, 0.09),
		Parent = overlay,
	})
	limit(unbox.name, Vector2.new(600, 80))
	unbox.trick = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.78),
		Size = UDim2.fromScale(0.7, 0.055),
		TextColor3 = CREAM,
		Parent = overlay,
	})
	limit(unbox.trick, Vector2.new(700, 44))

	local equip = button({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.39, 0.9),
		Size = UDim2.fromScale(0.24, 0.1),
		BackgroundColor3 = GREEN,
		Text = "Equip it!",
		Parent = overlay,
	})
	limit(equip, Vector2.new(280, 80))
	unbox.equip = equip
	local cool = button({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.62, 0.9),
		Size = UDim2.fromScale(0.18, 0.1),
		BackgroundColor3 = BLUE,
		Text = "Cool!",
		Parent = overlay,
	})
	limit(cool, Vector2.new(220, 80))
	animFor(equip, true).invite = true

	equip.Activated:Connect(function()
		remotes.EquipFruit:FireServer(unbox.id)
		overlay.Visible = false
	end)
	cool.Activated:Connect(function()
		overlay.Visible = false
	end)
	unbox.id = Fruits.STARTER
end

local function showUnboxing(fruit: Fruits.Fruit)
	unbox.id = fruit.id
	setPreview(unbox.viewport, fruit)
	unbox.name.Text = fruit.displayName
	unbox.name.TextColor3 = fruit.color
	unbox.trick.Text = `⭐ {fruit.trick}`
	unbox.overlay.Visible = true
	unbox.holderScale.Scale = 0
	unbox.titleScale.Scale = 0
	tween(unbox.holderScale, 0.6, { Scale = 1 }, Enum.EasingStyle.Back)
	task.delay(0.15, function()
		tween(unbox.titleScale, 0.4, { Scale = 1 }, Enum.EasingStyle.Back)
	end)
	play("unbox")
	local center = centerOf(unbox.viewport)
	confetti(center, 30)
	task.delay(0.25, function()
		if unbox.overlay.Visible then
			confetti(center, 30)
		end
	end)
	if UserInputService.GamepadEnabled then
		GuiService.SelectedObject = unbox.equip
	end
end

local function selectTab(id: string)
	currentTab = id
	for tabId, page in pages do
		page.Visible = tabId == id
	end
	for tabId, b in tabButtons do
		local selected = tabId == id
		local s = b:FindFirstChildOfClass("UIStroke")
		if s then
			s.Color = if selected then WHITE else INK
			s.Thickness = if selected then 4 else 3
		end
		b.BackgroundTransparency = if selected then 0 else 0.35
	end
	popObject(tabButtons[id])
	play("tab")
end

local function build()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	gui = Instance.new("ScreenGui")
	gui.Name = "FruitStandShop"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 5
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	root = frame({
		Name = "Root",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.5,
		Active = true,
		Visible = false,
		Parent = gui,
	})

	panel = frame({
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromScale(0.94, 0.86),
		BackgroundColor3 = CREAM,
		Parent = root,
	})
	limit(panel, Vector2.new(980, 640))
	corner(panel, 0.04, 0)
	stroke(panel, 5)
	panelScale = Instance.new("UIScale")
	panelScale.Parent = panel

	-- Header: a striped awning strip, the title, Juice and the close button.
	local awning = frame({
		Size = UDim2.fromScale(1, 0.12),
		BackgroundColor3 = PINK,
		Parent = panel,
	})
	corner(awning, 0.3, 0)
	for i = 0, 9, 2 do
		frame({
			Position = UDim2.fromScale(i / 10, 0),
			Size = UDim2.fromScale(0.1, 1),
			BackgroundColor3 = WHITE,
			BackgroundTransparency = 0.15,
			Parent = awning,
		})
	end
	label({
		Position = UDim2.fromScale(0.03, 0.12),
		Size = UDim2.fromScale(0.45, 0.76),
		Text = "🍎 FRUIT STAND",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = WHITE,
		TextStrokeTransparency = 0,
		Parent = awning,
	})
	juiceLabel = label({
		Position = UDim2.fromScale(0.5, 0.15),
		Size = UDim2.fromScale(0.38, 0.7),
		Text = "0 Juice",
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = GOLD,
		TextStrokeTransparency = 0,
		Parent = awning,
	})

	local close = button({
		Name = "Close",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromScale(0.14, 0.14),
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		BackgroundColor3 = RED,
		Text = "X",
		ZIndex = 3,
		Parent = panel,
	})
	close.Activated:Connect(function()
		ShopController.close()
	end)

	-- Tabs.
	local tabRow = frame({
		Position = UDim2.fromScale(0.03, 0.135),
		Size = UDim2.fromScale(0.94, 0.095),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	local tabLayout = Instance.new("UIListLayout")
	tabLayout.FillDirection = Enum.FillDirection.Horizontal
	tabLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	tabLayout.Padding = UDim.new(0.02, 0)
	tabLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabLayout.Parent = tabRow
	for order, tab in Config.SHOP_TABS do
		local b = button({
			Name = tab.id,
			LayoutOrder = order,
			Size = UDim2.fromScale(0.3, 1),
			BackgroundColor3 = TAB_COLORS[tab.id] or BLUE,
			Text = tab.title,
			Parent = tabRow,
		})
		b.Activated:Connect(function()
			selectTab(tab.id)
		end)
		tabButtons[tab.id] = b
		animFor(b, false)
	end

	-- Next fruit goal bar.
	local goal = frame({
		Position = UDim2.fromScale(0.03, 0.245),
		Size = UDim2.fromScale(0.94, 0.065),
		BackgroundColor3 = Color3.fromRGB(230, 222, 235),
		Parent = panel,
	})
	corner(goal, 0.5, 0)
	stroke(goal, 3)
	goalFill = frame({
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = GOLD,
		Parent = goal,
	})
	corner(goalFill, 0.5, 0)
	goalLabel = label({
		Position = UDim2.fromScale(0.02, 0.08),
		Size = UDim2.fromScale(0.96, 0.84),
		Text = "",
		ZIndex = 2,
		Parent = goal,
	})

	-- Pages.
	local pageArea = frame({
		Position = UDim2.fromScale(0.03, 0.33),
		Size = UDim2.fromScale(0.94, 0.645),
		BackgroundTransparency = 1,
		Parent = panel,
	})

	for _, tab in Config.SHOP_TABS do
		if tab.id == "Fruits" then
			local page = frame({
				Name = "Fruits",
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Parent = pageArea,
			})
			local grid = Instance.new("ScrollingFrame")
			grid.Name = "Grid"
			grid.Size = UDim2.fromScale(0.6, 1)
			grid.BackgroundTransparency = 1
			grid.BorderSizePixel = 0
			grid.ScrollBarThickness = 10
			grid.ScrollBarImageColor3 = PINK
			grid.CanvasSize = UDim2.new()
			grid.AutomaticCanvasSize = Enum.AutomaticSize.Y
			grid.ScrollingDirection = Enum.ScrollingDirection.Y
			grid.Parent = page
			local padding = Instance.new("UIPadding")
			padding.PaddingTop = UDim.new(0, 6)
			padding.PaddingLeft = UDim.new(0, 6)
			padding.PaddingRight = UDim.new(0, 14)
			padding.PaddingBottom = UDim.new(0, 6)
			padding.Parent = grid
			local layout = Instance.new("UIGridLayout")
			layout.CellSize = UDim2.new(0.31, 0, 0, 100)
			layout.CellPadding = UDim2.new(0.03, 0, 0, 10)
			layout.SortOrder = Enum.SortOrder.LayoutOrder
			layout.Parent = grid
			aspect(layout, 0.78)
			for _, fruit in Fruits.LIST do
				buildFruitCard(grid, fruit)
			end
			buildDetails(page)
			pages.Fruits = page
		else
			local page = Instance.new("ScrollingFrame")
			page.Name = tab.id
			page.Size = UDim2.fromScale(1, 1)
			page.BackgroundTransparency = 1
			page.BorderSizePixel = 0
			page.ScrollBarThickness = 10
			page.ScrollBarImageColor3 = TAB_COLORS[tab.id] or BLUE
			page.CanvasSize = UDim2.new()
			page.AutomaticCanvasSize = Enum.AutomaticSize.Y
			page.ScrollingDirection = Enum.ScrollingDirection.Y
			page.Visible = false
			page.Parent = pageArea
			local padding = Instance.new("UIPadding")
			padding.PaddingTop = UDim.new(0, 6)
			padding.PaddingLeft = UDim.new(0, 6)
			padding.PaddingBottom = UDim.new(0, 6)
			padding.Parent = page
			local layout = Instance.new("UIListLayout")
			layout.Padding = UDim.new(0, 10)
			layout.SortOrder = Enum.SortOrder.LayoutOrder
			layout.Parent = page
			for order, id in tab.upgrades do
				buildUpgradeCard(page, id, order)
			end
			pages[tab.id] = page
		end
	end

	-- Gentle message bar along the bottom of the panel.
	toastLabel = label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 0.99),
		Size = UDim2.fromScale(0.6, 0.075),
		BackgroundTransparency = 0.1,
		BackgroundColor3 = DARK,
		Visible = false,
		ZIndex = 5,
		Parent = panel,
	})
	corner(toastLabel, 0.5, 0)
	toastScale = Instance.new("UIScale")
	toastScale.Parent = toastLabel

	buildUnboxing()
	selectTab(currentTab)
	setPreview(detail.viewport, Fruits.getOrStarter(selectedFruit))

	gui.Parent = playerGui
end

-- Rendering ---------------------------------------------------------------------

local function renderFruits(snapshot: Types.StateSnapshot, state: ShopLogic.FruitState)
	local juice = snapshot.juice
	local nextFruit = ShopLogic.nextFruit(state)
	local mysteryAfter = if nextFruit then nextFruit.order + MYSTERY_AHEAD else math.huge

	for _, fruit in Fruits.LIST do
		local c = fruitCards[fruit.id]
		if not c then
			continue
		end
		local owned = ShopLogic.owns(state, fruit.id)
		local equipped = owned and state.equippedFruit == fruit.id
		local mystery = not owned and fruit.order > mysteryAfter
		local affordable = not owned and juice >= fruit.cost

		c.name.Text = if mystery then "???" else fruit.displayName
		c.viewport.ImageColor3 = if mystery then Color3.fromRGB(25, 15, 40) else WHITE
		c.check.Visible = equipped
		c.stroke.Color = if equipped then GREEN elseif fruit.id == selectedFruit then PINK else INK
		c.stroke.Thickness = if equipped or fruit.id == selectedFruit then 5 else 3
		c.card.BackgroundColor3 = if equipped then Color3.fromRGB(225, 255, 228) else PAPER
		c.bar.Visible = not owned and not affordable
		c.barFill.Size = UDim2.fromScale(math.clamp(juice / math.max(fruit.cost, 1), 0, 1), 1)

		if equipped then
			c.action.Text = "Bouncing!"
			c.action.BackgroundColor3 = GREEN
		elseif owned then
			c.action.Text = "Equip"
			c.action.BackgroundColor3 = BLUE
		else
			c.action.Text = Format.short(fruit.cost)
			c.action.BackgroundColor3 = if affordable then GREEN else GREY
		end
		animFor(c.action, true).invite = affordable
	end

	-- Goal bar.
	if nextFruit then
		local progress = math.clamp(juice / math.max(nextFruit.cost, 1), 0, 1)
		goalFill.Size = UDim2.fromScale(progress, 1)
		goalLabel.Text = if progress >= 1
			then `You can buy the {nextFruit.displayName}! Go go go!`
			else `Next fruit: {nextFruit.displayName}  {Format.short(juice)} / {Format.short(
				nextFruit.cost
			)}`
	else
		goalFill.Size = UDim2.fromScale(1, 1)
		goalLabel.Text = "You own every fruit! Fruit master!"
	end

	-- Details for the selected fruit.
	local fruit = Fruits.getOrStarter(selectedFruit)
	local owned = ShopLogic.owns(state, fruit.id)
	local mystery = not owned and fruit.order > mysteryAfter
	detail.viewport.ImageColor3 = if mystery then Color3.fromRGB(25, 15, 40) else WHITE
	detail.name.Text = if mystery then "???" else fruit.displayName
	detail.name.TextColor3 = if mystery then DARK else fruit.color
	detail.zone.Text = `From the {fruit.zone}`
	detail.feel.Text = if mystery
		then "Keep bouncing to find out!"
		else `How it bounces: {fruit.bounceFeel}`
	detail.trick.Text = if mystery then "⭐ A secret trick..." else `⭐ {fruit.trick}`

	local level = ShopLogic.ripeness(state, fruit.id)
	detail.value.Text =
		`x{multiplierText(fruit.value * ShopLogic.ripenessMultiplier(level))} Juice per bounce`

	detail.ripenTitle.Visible = owned
	detail.pipRow.Visible = owned
	detail.ripen.Visible = owned
	if owned then
		setPips(detail.pips, level, Color3.fromRGB(255, 140, 40))
		detail.ripenTitle.Text = `Ripeness {level}/{Fruits.MAX_RIPENESS}`
		local cost = ShopLogic.ripenessCost(fruit.id, level)
		if cost then
			detail.ripen.Text = `Ripen! {Format.short(cost)}`
			detail.ripen.BackgroundColor3 = if juice >= cost
				then Color3.fromRGB(255, 140, 40)
				else GREY
		else
			detail.ripen.Text = "Fully ripe!"
			detail.ripen.BackgroundColor3 = PURPLE
		end
		animFor(detail.ripen, true).invite = cost ~= nil and juice >= cost
	else
		animFor(detail.ripen, true).invite = false
	end

	local bounces = state.fruitBounces[fruit.id] or 0
	local tier, _, nextGoal = ShopLogic.mastery(bounces)
	if nextGoal then
		local nextName = "Shiny"
		for _, t in ShopLogic.MASTERY do
			if t.bounces == nextGoal then
				nextName = t.name
			end
		end
		local prefix = if tier ~= "None" then `{tier}! ` else ""
		detail.masteryLabel.Text = `{prefix}{nextName} at {Format.commas(nextGoal)} bounces`
		detail.masteryFill.Size = UDim2.fromScale(math.clamp(bounces / nextGoal, 0, 1), 1)
	else
		detail.masteryLabel.Text = "RAINBOW! Top mastery!"
		detail.masteryFill.Size = UDim2.fromScale(1, 1)
	end

	local equipped = owned and state.equippedFruit == fruit.id
	local affordable = not owned and juice >= fruit.cost
	if equipped then
		detail.action.Text = "Bouncing now! ✓"
		detail.action.BackgroundColor3 = GREEN
	elseif owned then
		detail.action.Text = "Equip!"
		detail.action.BackgroundColor3 = BLUE
	else
		detail.action.Text = `Buy {Format.short(fruit.cost)}`
		detail.action.BackgroundColor3 = if affordable then GREEN else GREY
	end
	animFor(detail.action, true).invite = affordable or (owned and not equipped)
end

local function renderUpgrades(snapshot: Types.StateSnapshot)
	for id, c in upgradeCards do
		local def = (Config.UPGRADES :: any)[id]
		local level = snapshot.upgrades[id] or 0
		local cost = RunLogic.upgradeCost(id, level)
		local look = UPGRADE_LOOK[id]
		setPips(c.pips, level, if look then look.color else GOLD)
		if cost then
			c.effect.Text = `{describeUpgrade(id, level)} → {describeUpgrade(id, level + 1)}`
			c.action.Text = `Buy {Format.short(cost)}`
			c.action.BackgroundColor3 = if snapshot.juice >= cost then GREEN else GREY
		else
			c.effect.Text = describeUpgrade(id, math.min(level, def.maxLevel))
			c.action.Text = "MAXED!"
			c.action.BackgroundColor3 = PURPLE
		end
		animFor(c.action, true).invite = cost ~= nil and snapshot.juice >= cost
	end
end

function ShopController.render(snapshot: Types.StateSnapshot)
	juiceLabel.Text = `{Format.short(snapshot.juice)} Juice`
	renderFruits(snapshot, fruitState(snapshot))
	renderUpgrades(snapshot)
end

-- Celebrations: compare the new snapshot with the last one -----------------------

local function celebrateChanges(snapshot: Types.StateSnapshot, previous: Types.StateSnapshot)
	local now = fruitState(snapshot)
	local before = fruitState(previous)
	local spent = 0
	local changed = false

	for _, fruit in Fruits.LIST do
		local id = fruit.id
		local card = fruitCards[id]
		if ShopLogic.owns(now, id) and not ShopLogic.owns(before, id) then
			changed = true
			spent += fruit.cost
			if card then
				celebrate(card.action, "buy")
			end
			selectedFruit = id
			setPreview(detail.viewport, fruit)
			showUnboxing(fruit)
		end
		local oldLevel = ShopLogic.ripeness(before, id)
		local newLevel = ShopLogic.ripeness(now, id)
		if newLevel > oldLevel then
			changed = true
			for level = oldLevel, newLevel - 1 do
				spent += ShopLogic.ripenessCost(id, level) or 0
			end
			if id == selectedFruit then
				celebrate(detail.ripen, "ripen")
				for i = oldLevel + 1, newLevel do
					local pip = detail.pips[i]
					if pip then
						popObject(pip)
					end
				end
				floatText(
					centerOf(detail.ripen) - Vector2.new(0, 30),
					`Riper! x{multiplierText(fruit.value * ShopLogic.ripenessMultiplier(newLevel))}`,
					Color3.fromRGB(255, 140, 40)
				)
			end
		end
	end

	if now.equippedFruit ~= before.equippedFruit and ShopLogic.owns(now, now.equippedFruit) then
		changed = true
		local card = fruitCards[now.equippedFruit]
		if card then
			popObject(card.card)
			floatText(centerOf(card.card), "Equipped!", GREEN)
		end
		play("equip")
	end

	for id, c in upgradeCards do
		local oldLevel = previous.upgrades[id] or 0
		local newLevel = snapshot.upgrades[id] or 0
		if newLevel > oldLevel then
			changed = true
			for level = oldLevel, newLevel - 1 do
				spent += RunLogic.upgradeCost(id, level) or 0
			end
			celebrate(c.action, "buy")
			for i = oldLevel + 1, newLevel do
				local pip = c.pips[i]
				if pip then
					popObject(pip)
				end
			end
			local look = UPGRADE_LOOK[id]
			floatText(
				centerOf(c.action) - Vector2.new(0, 30),
				`{if look then look.name else id} up!`,
				if look then look.color else GOLD
			)
		end
	end

	if changed then
		pending = nil
		if spent > 0 and snapshot.juice < previous.juice then
			floatText(centerOf(juiceLabel) + Vector2.new(0, 30), `-{Format.short(spent)}`, RED)
			popObject(juiceLabel)
		end
	end
end

local function onChanged(snapshot: Types.StateSnapshot, previous: Types.StateSnapshot?)
	if not isOpen then
		return
	end
	ShopController.render(snapshot)
	if previous then
		celebrateChanges(snapshot, previous)
	end
end

-- Open and close ----------------------------------------------------------------

local function onFrame(dt: number)
	local now = os.clock()
	stepPreviews(dt)
	stepAnims(now)
	if unbox.overlay.Visible then
		unbox.rays.Rotation = (unbox.rays.Rotation + dt * 25) % 360
	end
end

local function flatDistance(a: Vector3, b: Vector3): number
	return ((a - b) * Vector3.new(1, 0, 1)).Magnitude
end

function ShopController.open(standPart: BasePart, prompt: ProximityPrompt?)
	if isOpen then
		return
	end
	isOpen = true
	openToken += 1
	local token = openToken
	stand = standPart
	standPrompt = prompt
	if prompt then
		prompt.Enabled = false -- local only: hide it while the shop is up
	end

	local snapshot = ClientState.snapshot
	if snapshot then
		selectedFruit = fruitState(snapshot).equippedFruit
		setPreview(detail.viewport, Fruits.getOrStarter(selectedFruit))
		ShopController.render(snapshot)
	end
	root.Visible = true
	unbox.overlay.Visible = false
	panelScale.Scale = 0.6
	tween(panelScale, 0.35, { Scale = 1 }, Enum.EasingStyle.Back)
	play("open")

	local oldLoop = loopConnection
	if oldLoop then
		oldLoop:Disconnect()
	end
	loopConnection = RunService.RenderStepped:Connect(onFrame)

	ContextActionService:BindActionAtPriority("CloseShop", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			if unbox.overlay.Visible then
				unbox.overlay.Visible = false
			else
				ShopController.close()
			end
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)

	if UserInputService.GamepadEnabled then
		local first = fruitCards[selectedFruit]
		GuiService.SelectedObject = if first then first.card else nil
	end

	-- Walk away and the shop closes by itself.
	task.spawn(function()
		local range = Config.FRUIT_STAND_PROMPT_RANGE + CLOSE_SLACK
		while isOpen and openToken == token do
			task.wait(0.25)
			local character = Players.LocalPlayer.Character
			local rootPart = character and character:FindFirstChild("HumanoidRootPart")
			local part = stand
			if
				not part
				or part.Parent == nil
				or not rootPart
				or not rootPart:IsA("BasePart")
				or flatDistance(rootPart.Position, part.Position) > range
			then
				if isOpen and openToken == token then
					ShopController.close()
				end
				return
			end
		end
	end)
end

function ShopController.close()
	if not isOpen then
		return
	end
	isOpen = false
	openToken += 1
	local token = openToken
	pending = nil
	ContextActionService:UnbindAction("CloseShop")
	if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(gui) then
		GuiService.SelectedObject = nil
	end
	local prompt = standPrompt
	if prompt then
		prompt.Enabled = true
	end
	stand = nil
	standPrompt = nil
	unbox.overlay.Visible = false

	tween(panelScale, 0.12, { Scale = 0.6 })
	task.delay(0.12, function()
		if openToken == token then
			root.Visible = false
			local connection = loopConnection
			if connection then
				connection:Disconnect()
				loopConnection = nil
			end
		end
	end)
end

function ShopController.isOpen(): boolean
	return isOpen
end

-- Lifecycle ---------------------------------------------------------------------

function ShopController.init()
	for _, name in { "BuyUpgrade", "BuyFruit", "EquipFruit", "BuyRipeness" } do
		remotes[name] = Net.event(name :: any)
	end
	build()
	ClientState.Changed:Connect(onChanged)
end

function ShopController.start()
	ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt)
		local parent = prompt.Parent
		if
			parent
			and parent:IsA("BasePart")
			and CollectionService:HasTag(parent, Config.FRUIT_STAND_TAG)
		then
			ShopController.open(parent, prompt)
		end
	end)
end

return ShopController
