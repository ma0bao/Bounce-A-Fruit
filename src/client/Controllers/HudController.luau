--!strict
-- HUD: Juice, combo, the Sugar Rush meter, a TAP! prompt in the Perfect
-- window, the BOING button on touch screens, feedback pop-ups and upgrades.
-- Renders server snapshots; requests actions.
-- (The Fruit Stand thread moves the upgrade buttons into the in-world stand.)

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local ClientState = require(script.Parent.Parent.ClientState)
local FruitController = require(script.Parent.FruitController)

local FONT = Enum.Font.FredokaOne
local INK = Color3.fromRGB(40, 30, 30)
local CREAM = Color3.fromRGB(255, 248, 232)
local GREEN = Color3.fromRGB(70, 220, 100)
local GOLD = Color3.fromRGB(255, 196, 40)
local PINK = Color3.fromRGB(255, 95, 170)
local BLUE = Color3.fromRGB(90, 120, 220)
local GREY = Color3.fromRGB(110, 110, 125)

local buyRemote: RemoteEvent

local gui: ScreenGui
local juiceLabel: TextLabel
local juiceScale: UIScale
local runLabel: TextLabel
local sugarFill: Frame
local sugarLabel: TextLabel
local tapPrompt: TextLabel
local tapScale: UIScale
local rushBanner: TextLabel
local feedbackLabel: TextLabel
local feedbackScale: UIScale
local hintLabel: TextLabel
local upgradeButtons: { [string]: TextButton } = {}

local feedbackToken = 0
local boingsForHint = 0
local shownSugar = 0

local HudController = {}

-- Builders ----------------------------------------------------------------------

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: Instance, thickness: number)
	local s = Instance.new("UIStroke")
	s.Thickness = thickness
	s.Color = INK
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function limit(parent: Instance, maxSize: Vector2)
	local c = Instance.new("UISizeConstraint")
	c.MaxSize = maxSize
	c.Parent = parent
end

local function scaler(parent: Instance): UIScale
	local s = Instance.new("UIScale")
	s.Parent = parent
	return s
end

local function label(props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = FONT
	l.TextScaled = true
	l.TextColor3 = Color3.new(1, 1, 1)
	l.TextStrokeTransparency = 0.2
	l.TextStrokeColor3 = INK
	for key, value in props do
		(l :: any)[key] = value
	end
	return l
end

local function button(props: { [string]: any }): TextButton
	local b = Instance.new("TextButton")
	b.Font = FONT
	b.TextScaled = true
	b.TextColor3 = Color3.new(1, 1, 1)
	b.TextStrokeTransparency = 0.3
	b.AutoButtonColor = true
	for key, value in props do
		(b :: any)[key] = value
	end
	corner(b, 14)
	stroke(b, 3)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.06, 0)
	padding.PaddingRight = UDim.new(0.06, 0)
	padding.PaddingTop = UDim.new(0.12, 0)
	padding.PaddingBottom = UDim.new(0.12, 0)
	padding.Parent = b
	return b
end

local function punch(s: UIScale, amount: number)
	s.Scale = amount
	TweenService:Create(s, TweenInfo.new(0.2, Enum.EasingStyle.Back), { Scale = 1 }):Play()
end

local function build()
	local touch = UserInputService.TouchEnabled
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	gui = Instance.new("ScreenGui")
	gui.Name = "Hud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- Juice and combo, top centre.
	juiceLabel = label({
		Name = "Juice",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.new(0.4, 0, 0.08, 0),
		Text = "0 Juice",
		TextColor3 = GOLD,
		Parent = gui,
	})
	limit(juiceLabel, Vector2.new(420, 64))
	juiceScale = scaler(juiceLabel)

	runLabel = label({
		Name = "Run",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.09, 8),
		Size = UDim2.new(0.5, 0, 0.045, 0),
		Text = "",
		Parent = gui,
	})
	limit(runLabel, Vector2.new(520, 36))

	-- Sugar Rush meter, right edge.
	local meter = Instance.new("Frame")
	meter.Name = "SugarRushMeter"
	meter.AnchorPoint = Vector2.new(1, 0.5)
	meter.Position = UDim2.new(1, -16, 0.42, 0)
	meter.Size = UDim2.new(0, 34, 0.38, 0)
	meter.BackgroundColor3 = Color3.fromRGB(40, 30, 50)
	meter.BackgroundTransparency = 0.25
	meter.Parent = gui
	corner(meter, 12)
	stroke(meter, 3)
	CollectionService:AddTag(meter, "SugarRushMeter")
	sugarFill = Instance.new("Frame")
	sugarFill.Name = "Fill"
	sugarFill.AnchorPoint = Vector2.new(0, 1)
	sugarFill.Position = UDim2.fromScale(0, 1)
	sugarFill.Size = UDim2.fromScale(1, 0)
	sugarFill.BackgroundColor3 = PINK
	sugarFill.BorderSizePixel = 0
	sugarFill.Parent = meter
	corner(sugarFill, 12)
	local rainbow = Instance.new("UIGradient")
	rainbow.Rotation = 90
	rainbow.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 80, 80)),
		ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 200, 60)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(90, 230, 110)),
		ColorSequenceKeypoint.new(0.75, Color3.fromRGB(80, 160, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 90, 255)),
	})
	rainbow.Parent = sugarFill
	sugarLabel = label({
		Name = "Label",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 1, 6),
		Size = UDim2.new(0, 90, 0, 22),
		Text = "Sugar Rush",
		TextColor3 = PINK,
		Parent = meter,
	})

	-- TAP! prompt in the Perfect window, just under the middle.
	tapPrompt = label({
		Name = "TapPrompt",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.62),
		Size = UDim2.fromScale(0.22, 0.09),
		Text = "TAP!",
		TextColor3 = GREEN,
		Visible = false,
		Parent = gui,
	})
	limit(tapPrompt, Vector2.new(260, 90))
	tapScale = scaler(tapPrompt)

	-- Sugar Rush banner while the Mega rush lasts.
	rushBanner = label({
		Name = "RushBanner",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.15),
		Size = UDim2.fromScale(0.5, 0.07),
		Text = `SUGAR RUSH! x{Config.MEGA_JUICE_MULTIPLIER} JUICE`,
		TextColor3 = PINK,
		Visible = false,
		Parent = gui,
	})

	-- BOING button, bottom right, phones and tablets.
	if touch then
		local boing = button({
			Name = "BoingButton",
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -20, 1, -20),
			Size = UDim2.fromScale(0.22, 0.22),
			BackgroundColor3 = PINK,
			Text = "BOING!",
			Parent = gui,
		})
		local aspect = Instance.new("UIAspectRatioConstraint")
		aspect.AspectRatio = 1
		aspect.Parent = boing
		limit(boing, Vector2.new(180, 180))
		corner(boing, 90)
		CollectionService:AddTag(boing, "BoingButton")
		local boingScale = scaler(boing)
		boing.InputBegan:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1
			then
				FruitController.press()
				punch(boingScale, 0.9)
			end
		end)
		boing.InputEnded:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1
			then
				FruitController.release()
			end
		end)
	end

	-- Upgrades, left middle (moving to the Fruit Stand).
	local shop = Instance.new("Frame")
	shop.Name = "Upgrades"
	shop.BackgroundTransparency = 1
	shop.AnchorPoint = Vector2.new(0, 0.5)
	shop.Position = UDim2.new(0, 12, 0.5, 0)
	shop.Size = UDim2.new(0.24, 0, 0.4, 0)
	shop.Parent = gui
	limit(shop, Vector2.new(240, 260))
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0.03, 0)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = shop
	for order, id in Config.UPGRADE_ORDER do
		local b = button({
			Name = id,
			LayoutOrder = order,
			Size = UDim2.fromScale(1, 0.22),
			BackgroundColor3 = BLUE,
			Text = id,
			Parent = shop,
		})
		b.Activated:Connect(function()
			buyRemote:FireServer(id)
		end)
		upgradeButtons[id] = b
	end

	-- Feedback pop-up, upper middle.
	feedbackLabel = label({
		Name = "Feedback",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.3),
		Size = UDim2.fromScale(0.5, 0.09),
		Text = "",
		Visible = false,
		Parent = gui,
	})
	feedbackScale = scaler(feedbackLabel)

	-- First-time hint, bottom centre.
	hintLabel = label({
		Name = "Hint",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.fromScale(0.42, 0.05),
		Text = if touch
			then "Walk to a bounce stand and tap BOING! Tap when the ring hits the fruit for PERFECT!"
			else "Walk to a bounce stand and click or press Space! Tap when the ring hits the fruit for PERFECT!",
		TextColor3 = CREAM,
		Parent = gui,
	})

	gui.Parent = playerGui
end

-- Feedback ----------------------------------------------------------------------

local FEEDBACK: { [string]: { text: string, color: Color3, size: number } } = {
	perfect = { text = "PERFECT!", color = GREEN, size = 1.4 },
	good = { text = "BOING!", color = Color3.new(1, 1, 1), size = 1.2 },
	super = { text = `SUPER BOING! x{Config.SUPER_MULTIPLIER}`, color = GOLD, size = 1.7 },
	mega = { text = "MEGA BOUNCE!!", color = PINK, size = 1.9 },
	noTable = { text = "Walk up to a bounce stand!", color = CREAM, size = 1.1 },
}

local function pop(text: string, color: Color3, size: number)
	feedbackToken += 1
	local token = feedbackToken
	feedbackLabel.Text = text
	feedbackLabel.TextColor3 = color
	feedbackLabel.Visible = true
	punch(feedbackScale, size)
	task.delay(0.9, function()
		if feedbackToken == token then
			feedbackLabel.Visible = false
		end
	end)
end

local function onFeedback(kind: ClientState.FeedbackKind)
	local entry = FEEDBACK[kind]
	if not entry then
		return
	end
	local text = entry.text
	if kind == "perfect" then
		local snapshot = ClientState.snapshot
		local combo = if snapshot then snapshot.bounce.combo + 1 else 1
		if combo > 1 then
			text = `PERFECT x{combo}!`
		end
	end
	pop(text, entry.color, entry.size)

	if kind ~= "noTable" then
		boingsForHint += 1
		if boingsForHint == 6 then
			TweenService:Create(
				hintLabel,
				TweenInfo.new(1),
				{ TextTransparency = 1, TextStrokeTransparency = 1 }
			):Play()
		end
	end
end

-- Rendering ---------------------------------------------------------------------

local function describeUpgrade(id: string, level: number): string
	if id == "LegMaterial" then
		return RunLogic.legMaterial(level).name
	elseif id == "Sockets" then
		return `{RunLogic.sockets(level)} legs`
	elseif id == "SweetSpot" then
		return `{math.round((Config.SWEET_SPOT + level * Config.SWEET_SPOT_PER_LEVEL) * 1000)} ms`
	elseif id == "CritChance" then
		return `{math.round(
			(Config.BASE_SUPER_CHANCE + level * Config.SUPER_CHANCE_PER_LEVEL) * 100
		)}%`
	end
	return ""
end

local function setSugar(fill: number)
	shownSugar = fill
	TweenService:Create(
		sugarFill,
		TweenInfo.new(0.25, Enum.EasingStyle.Quad),
		{ Size = UDim2.fromScale(1, fill) }
	):Play()
	sugarLabel.Text = if fill >= 0.8 then "Almost!" else "Sugar Rush"
end

local function render(snapshot: Types.StateSnapshot, previous: Types.StateSnapshot?)
	juiceLabel.Text = `{Format.short(math.floor(snapshot.juice))} Juice`
	if previous and math.floor(snapshot.juice) > math.floor(previous.juice) then
		punch(juiceScale, 1.12)
	end

	local bounce = snapshot.bounce
	local parts = {}
	if bounce.combo > 1 then
		table.insert(
			parts,
			`Combo x{string.format("%.1f", RunLogic.comboMultiplier(bounce.combo))}`
		)
	end
	table.insert(parts, `Best {math.floor(snapshot.bestHeight)} studs`)
	runLabel.Text = table.concat(parts, "  ·  ")

	if math.abs(bounce.sugar - shownSugar) > 1e-3 then
		setSugar(bounce.sugar)
	end

	for id, b in upgradeButtons do
		local def = (Config.UPGRADES :: any)[id]
		local level = snapshot.upgrades[id] or 0
		local cost = RunLogic.upgradeCost(id, level)
		local now = describeUpgrade(id, level)
		if cost then
			b.Text = `{def.displayName} ({now})\nNext: {Format.short(cost)}`
			b.BackgroundColor3 = if snapshot.juice >= cost then GREEN else GREY
		else
			b.Text = `{def.displayName} ({now})\nMAX`
			b.BackgroundColor3 = Color3.fromRGB(150, 110, 200)
		end
	end
end

local lastTiming: string? = nil

local function everyFrame()
	local timing = FruitController.getTiming()
	local show = timing == "perfect"
	if show and lastTiming ~= "perfect" then
		punch(tapScale, 1.5)
	end
	tapPrompt.Visible = show
	lastTiming = timing
	rushBanner.Visible = os.clock() < ClientState.megaUntil
end

-- Lifecycle ---------------------------------------------------------------------

function HudController.init()
	buyRemote = Net.event("BuyUpgrade")
	build()
	ClientState.Changed:Connect(render)
	ClientState.Feedback:Connect(onFeedback)
	ClientState.SugarRush:Connect(setSugar)
	if ClientState.snapshot then
		render(ClientState.snapshot, nil)
	end
end

function HudController.start()
	RunService.RenderStepped:Connect(everyFrame)
end

return HudController
