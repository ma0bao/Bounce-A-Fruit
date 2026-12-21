--!strict
-- HUD: Juice, the current run, Juice It, upgrades, feedback pop-ups, and a
-- Bounce button on touch screens. Renders server snapshots; requests actions.
--   Juice It: the button, E on PC, gamepad Y.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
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

local juiceItRemote: RemoteEvent
local buyRemote: RemoteEvent

local gui: ScreenGui
local juiceLabel: TextLabel
local runLabel: TextLabel
local goldenTag: TextLabel
local juiceItButton: TextButton
local feedbackLabel: TextLabel
local feedbackScale: UIScale
local hintLabel: TextLabel
local upgradeButtons: { [string]: TextButton } = {}

local feedbackToken = 0
local bounceCountForHint = 0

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
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	gui = Instance.new("ScreenGui")
	gui.Name = "Hud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- Juice, top centre.
	juiceLabel = label({
		Name = "Juice",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.new(0.4, 0, 0.08, 0),
		Text = "0 Juice",
		TextColor3 = GOLD,
		Parent = gui,
	})
	local juiceLimit = Instance.new("UISizeConstraint")
	juiceLimit.MaxSize = Vector2.new(420, 64)
	juiceLimit.Parent = juiceLabel

	-- Current run, under the Juice.
	runLabel = label({
		Name = "Run",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.09, 8),
		Size = UDim2.new(0.6, 0, 0.045, 0),
		Text = "",
		Parent = gui,
	})
	local runLimit = Instance.new("UISizeConstraint")
	runLimit.MaxSize = Vector2.new(640, 36)
	runLimit.Parent = runLabel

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

	-- Action buttons, bottom right (thumb zone on phones).
	local actions = Instance.new("Frame")
	actions.Name = "Actions"
	actions.BackgroundTransparency = 1
	actions.AnchorPoint = Vector2.new(1, 1)
	actions.Position = UDim2.new(1, -16, 1, -16)
	actions.Size = UDim2.new(0.3, 0, 0.36, 0)
	actions.Parent = gui
	local actionsLimit = Instance.new("UISizeConstraint")
	actionsLimit.MaxSize = Vector2.new(300, 260)
	actionsLimit.Parent = actions

	juiceItButton = button({
		Name = "JuiceIt",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0.4),
		BackgroundColor3 = GREEN,
		Text = "Juice It!",
		Parent = actions,
	})
	juiceItButton.Activated:Connect(HudController.juiceIt)

	if UserInputService.TouchEnabled then
		local bounceButton = button({
			Name = "Bounce",
			AnchorPoint = Vector2.new(0, 0),
			Position = UDim2.fromScale(0, 0),
			Size = UDim2.fromScale(1, 0.55),
			BackgroundColor3 = RED,
			Text = "BOUNCE",
			Parent = actions,
		})
		bounceButton.Activated:Connect(function()
			FruitController.bounce()
		end)
	end

	-- Upgrades, left side.
	local shop = Instance.new("Frame")
	shop.Name = "Upgrades"
	shop.BackgroundTransparency = 1
	shop.AnchorPoint = Vector2.new(0, 0.5)
	shop.Position = UDim2.new(0, 12, 0.55, 0)
	shop.Size = UDim2.new(0.26, 0, 0.5, 0)
	shop.Parent = gui
	local shopLimit = Instance.new("UISizeConstraint")
	shopLimit.MaxSize = Vector2.new(260, 300)
	shopLimit.Parent = shop
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0.02, 0)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = shop

	for order, id in Config.UPGRADE_ORDER do
		local b = button({
			Name = id,
			LayoutOrder = order,
			Size = UDim2.fromScale(1, 0.23),
			BackgroundColor3 = Color3.fromRGB(90, 120, 220),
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
	local pcHint =
		"Click or Space to bounce as it lands. Click the fruit or F to throw a fork. E to Juice It."
	local touchHint = "Tap BOUNCE as it lands. Tap the fruit to throw a fork. Juice It to cash in."
	hintLabel = label({
		Name = "Hint",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.fromScale(0.5, 0.05),
		Text = if UserInputService.TouchEnabled then touchHint else pcHint,
		TextColor3 = CREAM,
		Parent = gui,
	})

	gui.Parent = playerGui
end

-- Feedback ----------------------------------------------------------------------

local FEEDBACK: { [string]: { text: string, color: Color3 } } = {
	perfect = { text = "PERFECT!", color = Color3.fromRGB(90, 255, 130) },
	good = { text = "Bounce!", color = Color3.new(1, 1, 1) },
	stab = { text = "Fork!", color = Color3.fromRGB(200, 220, 255) },
	full = { text = "Quiver full! Juice it?", color = GOLD },
	drop = { text = "Dropped! Lost half your forks", color = RED },
	noTable = { text = "Walk up to a bounce table!", color = CREAM },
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
		local combo = if snapshot then snapshot.run.combo + 1 else 1
		if combo > 1 then
			text = `PERFECT! x{string.format("%.1f", RunLogic.comboMultiplier(combo))}`
		end
	end
	pop(text, entry.color)

	if kind == "perfect" or kind == "good" then
		bounceCountForHint += 1
		if bounceCountForHint == 5 then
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
	if id == "Quiver" then
		return `{RunLogic.quiverSize(level)} forks`
	elseif id == "Springiness" then
		return `+{math.round(level * Config.SPRINGINESS_PER_LEVEL * 100)}% hop`
	elseif id == "CritChance" then
		return `{math.round(RunLogic.critChance(level) * 100)}% crit`
	elseif id == "ForkMaterial" then
		local materials = Config.FORK_MATERIALS
		return materials[math.clamp(level + 1, 1, #materials)].name
	end
	return ""
end

local function render(snapshot: Types.StateSnapshot, previous: Types.StateSnapshot?)
	juiceLabel.Text = `{Format.short(snapshot.juice)} Juice`

	local run = snapshot.run
	local quiver = RunLogic.quiverSize(RunLogic.level(snapshot.upgrades, "Quiver"))
	local parts = {
		`Bounces {Format.short(math.floor(run.bouncePoints))}`,
		`Forks {run.forks}/{quiver}`,
	}
	if run.combo > 0 then
		table.insert(parts, `Combo x{string.format("%.1f", RunLogic.comboMultiplier(run.combo))}`)
	end
	if run.streak > 0 then
		table.insert(parts, `Streak {run.streak}`)
	end
	runLabel.Text = table.concat(parts, "  ·  ")
	goldenTag.Visible = run.golden

	local payout = RunLogic.payout(
		run.bouncePoints,
		run.forks,
		RunLogic.level(snapshot.upgrades, "ForkMaterial"),
		run.golden
	)
	juiceItButton.Text = if payout > 0 then `Juice It! +{Format.short(payout)}` else "Juice It!"

	for id, b in upgradeButtons do
		local def = (Config.UPGRADES :: any)[id]
		local level = snapshot.upgrades[id] or 0
		local cost = RunLogic.upgradeCost(id, level)
		local now = describeUpgrade(id, level)
		if cost then
			b.Text = `{def.displayName} ({now})\nNext: {Format.short(cost)}`
			b.BackgroundColor3 = if snapshot.juice >= cost
				then Color3.fromRGB(90, 120, 220)
				else Color3.fromRGB(110, 110, 125)
		else
			b.Text = `{def.displayName} ({now})\nMAX`
			b.BackgroundColor3 = Color3.fromRGB(150, 110, 200)
		end
	end

	if previous then
		if run.crits > previous.run.crits then
			pop(`CRIT! x{Config.CRIT_MULTIPLIER}`, GOLD)
		elseif
			snapshot.juice > previous.juice
			and previous.run.bouncePoints > 0
			and run.bouncePoints == 0
		then
			pop(`+{Format.short(snapshot.juice - previous.juice)} Juice!`, GREEN)
		elseif run.forks > previous.run.forks and run.streak ~= previous.run.streak then
			pop(`Streak {run.streak}! Bonus fork`, GOLD)
		end
	end
end

-- Actions -----------------------------------------------------------------------

function HudController.juiceIt()
	local snapshot = ClientState.snapshot
	if not snapshot or (snapshot.run.bouncePoints == 0 and snapshot.run.forks == 0) then
		return
	end
	juiceItRemote:FireServer()
	ClientState.ResetFruit:Fire()
end

-- Lifecycle ---------------------------------------------------------------------

function HudController.init()
	juiceItRemote = Net.event("JuiceIt")
	buyRemote = Net.event("BuyUpgrade")
	build()
	ClientState.Changed:Connect(render)
	ClientState.Feedback:Connect(onFeedback)
	if ClientState.snapshot then
		render(ClientState.snapshot, nil)
	end
end

function HudController.start()
	ContextActionService:BindAction("JuiceIt", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			HudController.juiceIt()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.E, Enum.KeyCode.ButtonY)
end

return HudController
