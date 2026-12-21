--!strict
-- HUD: Juice, the run's pot, the charge meter, Slam / Catch / Repair buttons,
-- upgrades and feedback pop-ups. Renders server snapshots; requests actions.
--   Catch: the button, E, gamepad Y.   Repair: the button, R, gamepad X.

local ContextActionService = game:GetService("ContextActionService")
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
local GREEN = Color3.fromRGB(70, 200, 90)
local GOLD = Color3.fromRGB(255, 196, 40)
local RED = Color3.fromRGB(230, 70, 60)
local BLUE = Color3.fromRGB(90, 120, 220)
local GREY = Color3.fromRGB(110, 110, 125)

local catchRemote: RemoteEvent
local repairRemote: RemoteEvent
local buyRemote: RemoteEvent

local gui: ScreenGui
local juiceLabel: TextLabel
local runLabel: TextLabel
local goldenTag: TextLabel
local catchButton: TextButton
local repairButton: TextButton
local meter: Frame
local meterFill: Frame
local feedbackLabel: TextLabel
local feedbackScale: UIScale
local hintLabel: TextLabel
local upgradeButtons: { [string]: TextButton } = {}

local feedbackToken = 0
local bouncesForHint = 0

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
	corner(b, 12)
	stroke(b, 2)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.06, 0)
	padding.PaddingRight = UDim.new(0.06, 0)
	padding.PaddingTop = UDim.new(0.12, 0)
	padding.PaddingBottom = UDim.new(0.12, 0)
	padding.Parent = b
	return b
end

local function build()
	local touch = UserInputService.TouchEnabled
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	gui = Instance.new("ScreenGui")
	gui.Name = "Hud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- Juice and run stats, top centre.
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

	runLabel = label({
		Name = "Run",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.09, 8),
		Size = UDim2.new(0.7, 0, 0.045, 0),
		Text = "",
		Parent = gui,
	})
	limit(runLabel, Vector2.new(720, 36))

	goldenTag = label({
		Name = "Golden",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.14, 8),
		Size = UDim2.new(0.3, 0, 0.04, 0),
		Text = `GOLDEN APPLE x{Config.GOLDEN_MULTIPLIER}`,
		TextColor3 = GOLD,
		Visible = false,
		Parent = gui,
	})

	-- Slam (bottom right, phones only) with the charge meter beside it.
	local right = Instance.new("Frame")
	right.Name = "Right"
	right.BackgroundTransparency = 1
	right.AnchorPoint = Vector2.new(1, 1)
	right.Position = UDim2.new(1, -16, 1, -16)
	right.Size = UDim2.new(0.3, 0, 0.36, 0)
	right.Parent = gui
	limit(right, Vector2.new(300, 260))

	meter = Instance.new("Frame")
	meter.Name = "ChargeMeter"
	meter.AnchorPoint = Vector2.new(1, 1)
	meter.Position = UDim2.new(0, -10, 1, 0)
	meter.Size = UDim2.new(0, 28, 1, 0)
	meter.BackgroundColor3 = Color3.fromRGB(30, 30, 40)
	meter.BackgroundTransparency = 0.3
	meter.Visible = false
	meter.Parent = right
	corner(meter, 8)
	stroke(meter, 2)
	local redZone = Instance.new("Frame")
	redZone.Name = "RedZone"
	redZone.BackgroundColor3 = RED
	redZone.BackgroundTransparency = 0.5
	redZone.BorderSizePixel = 0
	redZone.Size = UDim2.fromScale(1, 1 - Config.RED_ZONE)
	redZone.Parent = meter
	corner(redZone, 8)
	meterFill = Instance.new("Frame")
	meterFill.Name = "Fill"
	meterFill.AnchorPoint = Vector2.new(0, 1)
	meterFill.Position = UDim2.fromScale(0, 1)
	meterFill.Size = UDim2.fromScale(1, 0)
	meterFill.BackgroundColor3 = GREEN
	meterFill.BorderSizePixel = 0
	meterFill.Parent = meter
	corner(meterFill, 8)

	if touch then
		local slamButton = button({
			Name = "Slam",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = RED,
			Text = "SLAM",
			Parent = right,
		})
		slamButton.InputBegan:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1
			then
				FruitController.pressSlam()
			end
		end)
		slamButton.InputEnded:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1
			then
				FruitController.releaseSlam()
			end
		end)
	end

	-- Catch and Repair, bottom left.
	local left = Instance.new("Frame")
	left.Name = "Left"
	left.BackgroundTransparency = 1
	left.AnchorPoint = Vector2.new(0, 1)
	left.Position = UDim2.new(0, 16, 1, -16)
	left.Size = UDim2.new(0.28, 0, 0.24, 0)
	left.Parent = gui
	limit(left, Vector2.new(280, 170))

	catchButton = button({
		Name = "Catch",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0.55),
		BackgroundColor3 = GREEN,
		Text = if touch then "Catch!" else "Catch! (E)",
		Parent = left,
	})
	catchButton.Activated:Connect(function()
		HudController.catch()
	end)

	repairButton = button({
		Name = "Repair",
		Position = UDim2.fromScale(0, 0),
		Size = UDim2.fromScale(1, 0.4),
		BackgroundColor3 = Color3.fromRGB(230, 150, 50),
		Text = "Repair legs",
		Visible = false,
		Parent = left,
	})
	repairButton.Activated:Connect(function()
		HudController.repair()
	end)

	-- Upgrades, left middle.
	local shop = Instance.new("Frame")
	shop.Name = "Upgrades"
	shop.BackgroundTransparency = 1
	shop.AnchorPoint = Vector2.new(0, 0.5)
	shop.Position = UDim2.new(0, 12, 0.42, 0)
	shop.Size = UDim2.new(0.24, 0, 0.42, 0)
	shop.Parent = gui
	limit(shop, Vector2.new(240, 280))
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0.02, 0)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = shop

	for order, id in Config.UPGRADE_ORDER do
		local b = button({
			Name = id,
			LayoutOrder = order,
			Size = UDim2.fromScale(1, 0.18),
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
		Size = UDim2.fromScale(0.5, 0.08),
		Text = "",
		Visible = false,
		Parent = gui,
	})
	feedbackScale = Instance.new("UIScale")
	feedbackScale.Parent = feedbackLabel

	-- First-time hint, bottom centre.
	hintLabel = label({
		Name = "Hint",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.fromScale(0.42, 0.05),
		Text = if touch
			then "Walk to a table. Hold SLAM, release to bounce. Tap SLAM as it lands."
			else "Walk to a table. Hold Space or click, release to slam. Tap again as it lands.",
		TextColor3 = CREAM,
		Parent = gui,
	})

	gui.Parent = playerGui
end

-- Feedback ----------------------------------------------------------------------

local FEEDBACK: { [string]: { text: string, color: Color3 } } = {
	perfect = { text = "PERFECT!", color = Color3.fromRGB(90, 255, 130) },
	good = { text = "Re-slam!", color = Color3.new(1, 1, 1) },
	crit = { text = `BOING! CRIT x{Config.CRIT_MULTIPLIER}`, color = GOLD },
	goldenBounce = { text = "GOLDEN BOUNCE!", color = GOLD },
	pop = { text = "A leg popped off!", color = RED },
	flop = { text = "Flop!", color = RED },
	settle = { text = "Missed! Combo lost", color = CREAM },
	noTable = { text = "Walk up to a bounce table!", color = CREAM },
	needRepair = { text = "Too few legs! Repair first", color = RED },
}

local function pop(text: string, color: Color3)
	feedbackToken += 1
	local token = feedbackToken
	feedbackLabel.Text = text
	feedbackLabel.TextColor3 = color
	feedbackLabel.Visible = true
	feedbackScale.Scale = 1.35
	TweenService:Create(feedbackScale, TweenInfo.new(0.18, Enum.EasingStyle.Back), { Scale = 1 })
		:Play()
	task.delay(1, function()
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
		local combo = if snapshot then snapshot.run.combo + 1 else 1
		if combo > 1 then
			text = `PERFECT! x{string.format("%.1f", RunLogic.comboMultiplier(combo))}`
		end
	end
	pop(text, entry.color)

	if kind == "perfect" or kind == "good" then
		bouncesForHint += 1
		if bouncesForHint == 5 then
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
	elseif id == "Grip" then
		return `-{math.round(level * Config.GRIP_PER_LEVEL * 100)}% pops`
	elseif id == "SweetSpot" then
		return `{math.round((Config.SWEET_SPOT + level * Config.SWEET_SPOT_PER_LEVEL) * 1000)} ms`
	elseif id == "CritChance" then
		return `{math.round(RunLogic.critChance(level) * 100)}% crit`
	end
	return ""
end

local function render(snapshot: Types.StateSnapshot, previous: Types.StateSnapshot?)
	local run = snapshot.run
	local sockets = RunLogic.sockets(RunLogic.level(snapshot.upgrades, "Sockets"))

	juiceLabel.Text = `{Format.short(snapshot.juice)} Juice`

	local parts = {
		`Pot {Format.short(math.floor(run.pot))}`,
		`Legs {run.legs}/{sockets}`,
	}
	if run.combo > 0 then
		table.insert(parts, `Combo x{string.format("%.1f", RunLogic.comboMultiplier(run.combo))}`)
	end
	table.insert(parts, `Best {math.floor(snapshot.bestHeight)} studs`)
	runLabel.Text = table.concat(parts, "  ·  ")
	goldenTag.Visible = run.golden

	local touch = UserInputService.TouchEnabled
	local missing = sockets - run.legs
	repairButton.Visible = missing > 0 and run.phase ~= "airborne"
	local repairCost = math.min(snapshot.juice, RunLogic.repairCost(missing))
	local repairText = if repairCost > 0
		then `Repair legs: {Format.short(repairCost)}`
		else "Repair legs: free"
	repairButton.Text = if touch then repairText else `{repairText} (R)`

	local catchText = if run.pot > 0
		then `Catch! +{Format.short(math.floor(run.pot))}`
		else "Catch!"
	catchButton.Text = if touch then catchText else `{catchText} (E)`

	for id, b in upgradeButtons do
		local def = (Config.UPGRADES :: any)[id]
		local level = snapshot.upgrades[id] or 0
		local cost = RunLogic.upgradeCost(id, level)
		local now = describeUpgrade(id, level)
		if cost then
			b.Text = `{def.displayName} ({now})\nNext: {Format.short(cost)}`
			b.BackgroundColor3 = if snapshot.juice >= cost then BLUE else GREY
		else
			b.Text = `{def.displayName} ({now})\nMAX`
			b.BackgroundColor3 = Color3.fromRGB(150, 110, 200)
		end
	end

	if previous and run.banks > previous.run.banks then
		if run.phase == "flopped" then
			pop(`Flop! Banked half: +{Format.short(run.lastBank)}`, RED)
		else
			pop(`+{Format.short(run.lastBank)} Juice!`, GREEN)
		end
	end
end

local function updateMeter()
	local charge = FruitController.getCharge()
	meter.Visible = charge ~= nil
	if charge then
		meterFill.Size = UDim2.fromScale(1, charge)
		meterFill.BackgroundColor3 = if RunLogic.isOverload(charge) then RED else GREEN
	end
end

-- Actions -----------------------------------------------------------------------

function HudController.catch()
	local snapshot = ClientState.snapshot
	if not snapshot or snapshot.run.pot <= 0 or snapshot.run.phase == "flopped" then
		return
	end
	catchRemote:FireServer()
	ClientState.ResetFruit:Fire()
end

function HudController.repair()
	repairRemote:FireServer()
end

-- Lifecycle ---------------------------------------------------------------------

function HudController.init()
	catchRemote = Net.event("Catch")
	repairRemote = Net.event("Repair")
	buyRemote = Net.event("BuyUpgrade")
	build()
	ClientState.Changed:Connect(render)
	ClientState.Feedback:Connect(onFeedback)
	if ClientState.snapshot then
		render(ClientState.snapshot, nil)
	end
end

function HudController.start()
	ContextActionService:BindAction("Catch", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			HudController.catch()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.E, Enum.KeyCode.ButtonY)

	ContextActionService:BindAction("Repair", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			HudController.repair()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.R, Enum.KeyCode.ButtonX)

	RunService.RenderStepped:Connect(updateMeter)
end

return HudController
