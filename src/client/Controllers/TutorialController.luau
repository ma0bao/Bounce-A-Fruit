--!strict
-- First-time tutorial. Shows once per player (the server saves tutorialDone).
-- Teaches the design doc's loop with icons and a word or two per step:
--   1. stand     a beam and a bouncing arrow lead to the nearest bounce stand
--   2. tap       tap / Space / click / A to BOING (3 times)
--   3. hold      hold to keep bouncing (5 more BOINGs)
--   4. perfect   tap when the ring meets the fruit (1 Perfect)
--   5. rush      Perfects fill Sugar Rush (1 Mega Bounce)
--   6. shop      once Juice covers the cheapest upgrade, point at the shop (buy 1)
-- A flying leg mid-tutorial gets a quick "tap the fork" card. Skip is always
-- on screen (tap twice). Every step after the first has a time-out, so nobody
-- is ever stuck in the tutorial.
--
-- Hooks this reads (everything else is local):
--   ClientState.Played       "boing" | "perfect" | "megaBounce" | "legPopped" | "legCaught"
--   ClientState.Changed      tutorialDone, juice and upgrade levels from the snapshot
--   CollectionService tags   Config.TABLE_TAG (stands), and optional pointer targets:
--                            "BoingButton", "SugarRushMeter", "ShopButton" (GuiObjects)
--                            and "FruitStand" (a BasePart for the shop in the world)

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

type StepId = "stand" | "tap" | "hold" | "perfect" | "rush" | "shop"
type InputMode = "touch" | "keyboard" | "gamepad"

local STEPS: { StepId } = { "stand", "tap", "hold", "perfect", "rush", "shop" }

local TAPS_NEEDED = 3
local HOLD_BOINGS_NEEDED = 5
local PERFECT_GIVE_UP_BOINGS = 25 -- move on even without a Perfect
local RUSH_TIMEOUT = 60 -- seconds; move on even without a Mega Bounce
local SHOP_TIMEOUT = 30 -- seconds the shop nudge stays up without a purchase
local LEG_CARD_TIME = 3
local DONE_CARD_TIME = 2.5
local SKIP_CONFIRM_TIME = 3

local FONT = Enum.Font.FredokaOne
local INK = Color3.fromRGB(40, 30, 30)
local CREAM = Color3.fromRGB(255, 248, 232)
local GOLD = Color3.fromRGB(255, 196, 40)
local GREEN = Color3.fromRGB(70, 200, 90)
local GREY = Color3.fromRGB(190, 180, 170)
local PINK = Color3.fromRGB(255, 110, 170)

local POP_IN = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local PULSE = TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)

-- What a card shows. `icon` is an emoji, or key text drawn as a key cap.
type Card = { icon: string, keycap: boolean, word: string, color: Color3 }

local player = Players.LocalPlayer

local doneRemote: RemoteEvent

-- UI
local gui: ScreenGui
local card: Frame
local cardScale: UIScale
local iconLabel: TextLabel
local iconScale: UIScale
local iconStroke: UIStroke
local wordLabel: TextLabel
local pips: Frame
local skipButton: TextButton
local pointer: TextLabel
local goalBar: Frame
local goalFill: Frame
local goalLabel: TextLabel

-- World guide (local-only)
local guidePart: Part
local guideAttachment: Attachment
local rootAttachment: Attachment? = nil -- lives on the character, so it's remade after a respawn
local beam: Beam
local worldArrow: BillboardGui

-- State
local active = false
local finishing = false
local stepIndex = 1
local stepCount = 0 -- BOINGs, Perfects etc. counted toward the current step
local stepStartedAt = 0
local shopShownAt: number? = nil
local legCardUntil = 0
local skipArmedUntil = 0
local inputMode: InputMode = "keyboard"
local shownCardKey = ""
local hiddenHint: GuiObject? = nil
local frameConnection: RBXScriptConnection? = nil

local TutorialController = {}

-- Building ------------------------------------------------------------------------

local function corner(parent: Instance, scale: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(scale, 0)
	c.Parent = parent
end

local function stroke(parent: Instance, thickness: number)
	local s = Instance.new("UIStroke")
	s.Thickness = thickness
	s.Color = INK
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function textLabel(name: string, parent: Instance): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Font = FONT
	l.TextScaled = true
	l.TextColor3 = Color3.new(1, 1, 1)
	l.TextStrokeColor3 = INK
	l.TextStrokeTransparency = 0
	l.Parent = parent
	return l
end

local function buildGui()
	gui = Instance.new("ScreenGui")
	gui.Name = "Tutorial"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5 -- above the HUD
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Enabled = false

	-- The prompt card: one big icon and a word or two, bottom middle above Skip,
	-- so it never covers the fruit as it bounces up.
	card = Instance.new("Frame")
	card.Name = "Card"
	card.AnchorPoint = Vector2.new(0.5, 1)
	card.Position = UDim2.new(0.5, 0, 1, -76)
	card.Size = UDim2.fromScale(0.42, 0.13)
	card.BackgroundColor3 = CREAM
	card.Parent = gui
	corner(card, 0.25)
	stroke(card, 3)
	local cardLimit = Instance.new("UISizeConstraint")
	cardLimit.MaxSize = Vector2.new(440, 100)
	cardLimit.Parent = card
	cardScale = Instance.new("UIScale")
	cardScale.Parent = card

	local row = Instance.new("UIListLayout")
	row.FillDirection = Enum.FillDirection.Horizontal
	row.HorizontalAlignment = Enum.HorizontalAlignment.Center
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	row.Padding = UDim.new(0.03, 0)
	row.SortOrder = Enum.SortOrder.LayoutOrder
	row.Parent = card
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0.1, 0)
	padding.PaddingBottom = UDim.new(0.1, 0)
	padding.PaddingLeft = UDim.new(0.04, 0)
	padding.PaddingRight = UDim.new(0.04, 0)
	padding.Parent = card

	iconLabel = textLabel("Icon", card)
	iconLabel.LayoutOrder = 1
	iconLabel.Size = UDim2.fromScale(0.3, 1)
	iconLabel.TextStrokeTransparency = 1
	local square = Instance.new("UIAspectRatioConstraint")
	square.AspectRatio = 1.6 -- wide enough for a SPACE key cap
	square.Parent = iconLabel
	corner(iconLabel, 0.2)
	iconStroke = Instance.new("UIStroke") -- the key cap's outline
	iconStroke.Thickness = 3
	iconStroke.Color = INK
	iconStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	iconStroke.Parent = iconLabel
	local iconPadding = Instance.new("UIPadding")
	iconPadding.PaddingLeft = UDim.new(0.1, 0)
	iconPadding.PaddingRight = UDim.new(0.1, 0)
	iconPadding.PaddingTop = UDim.new(0.12, 0)
	iconPadding.PaddingBottom = UDim.new(0.12, 0)
	iconPadding.Parent = iconLabel
	iconScale = Instance.new("UIScale")
	iconScale.Parent = iconLabel

	wordLabel = textLabel("Word", card)
	wordLabel.LayoutOrder = 2
	wordLabel.Size = UDim2.fromScale(0.6, 0.8)
	wordLabel.TextXAlignment = Enum.TextXAlignment.Left
	local wordLimit = Instance.new("UITextSizeConstraint")
	wordLimit.MaxTextSize = 48
	wordLimit.Parent = wordLabel

	-- Progress pips just above the card: one per step. A child of the card would be
	-- caught by its row layout, so they sit inside a holder that copies the card's box.
	local pipHolder = Instance.new("Frame")
	pipHolder.Name = "PipHolder"
	pipHolder.BackgroundTransparency = 1
	pipHolder.AnchorPoint = card.AnchorPoint
	pipHolder.Position = card.Position
	pipHolder.Size = card.Size
	pipHolder.Parent = gui
	local holderLimit = Instance.new("UISizeConstraint")
	holderLimit.MaxSize = cardLimit.MaxSize
	holderLimit.Parent = pipHolder
	pips = Instance.new("Frame")
	pips.Name = "Pips"
	pips.BackgroundTransparency = 1
	pips.AnchorPoint = Vector2.new(0.5, 1)
	pips.Position = UDim2.new(0.5, 0, 0, -6)
	pips.Size = UDim2.new(1, 0, 0.16, 0)
	pips.Parent = pipHolder
	local pipRow = Instance.new("UIListLayout")
	pipRow.FillDirection = Enum.FillDirection.Horizontal
	pipRow.HorizontalAlignment = Enum.HorizontalAlignment.Center
	pipRow.Padding = UDim.new(0.015, 0)
	pipRow.SortOrder = Enum.SortOrder.LayoutOrder
	pipRow.Parent = pips
	for i = 1, #STEPS do
		local pip = Instance.new("Frame")
		pip.Name = `Pip{i}`
		pip.LayoutOrder = i
		pip.Size = UDim2.fromScale(1, 1)
		pip.BackgroundColor3 = GREY
		pip.Parent = pips
		local round = Instance.new("UIAspectRatioConstraint")
		round.AspectRatio = 1
		round.Parent = pip
		corner(pip, 0.5)
		stroke(pip, 2)
	end

	-- Skip: bottom centre (where the HUD hint sits, hidden during the tutorial),
	-- clear of the buttons in both bottom corners. Tap twice so a stray tap doesn't skip.
	skipButton = Instance.new("TextButton")
	skipButton.Name = "Skip"
	skipButton.AnchorPoint = Vector2.new(0.5, 1)
	skipButton.Position = UDim2.new(0.5, 0, 1, -16)
	skipButton.Size = UDim2.fromScale(0.16, 0.06)
	skipButton.BackgroundColor3 = Color3.fromRGB(90, 80, 100)
	skipButton.BackgroundTransparency = 0.2
	skipButton.Font = FONT
	skipButton.TextScaled = true
	skipButton.TextColor3 = Color3.new(1, 1, 1)
	skipButton.Text = "Skip ⏭"
	skipButton.Parent = gui
	corner(skipButton, 0.3)
	stroke(skipButton, 2)
	local skipLimit = Instance.new("UISizeConstraint")
	skipLimit.MinSize = Vector2.new(88, 36) -- still a fair touch target on small phones
	skipLimit.MaxSize = Vector2.new(160, 48)
	skipLimit.Parent = skipButton
	local skipPadding = Instance.new("UIPadding")
	skipPadding.PaddingTop = UDim.new(0.15, 0)
	skipPadding.PaddingBottom = UDim.new(0.15, 0)
	skipPadding.Parent = skipButton

	-- Juice goal bar, shown while saving up for the first upgrade.
	goalBar = Instance.new("Frame")
	goalBar.Name = "Goal"
	goalBar.AnchorPoint = Vector2.new(0.5, 1)
	goalBar.Position = UDim2.new(0.5, 0, 1, -76)
	goalBar.Size = UDim2.fromScale(0.34, 0.06)
	goalBar.BackgroundColor3 = Color3.fromRGB(30, 30, 40)
	goalBar.BackgroundTransparency = 0.25
	goalBar.Visible = false
	goalBar.Parent = gui
	corner(goalBar, 0.5)
	stroke(goalBar, 2)
	local goalLimit = Instance.new("UISizeConstraint")
	goalLimit.MaxSize = Vector2.new(320, 44)
	goalLimit.Parent = goalBar
	goalFill = Instance.new("Frame")
	goalFill.Name = "Fill"
	goalFill.Size = UDim2.fromScale(0, 1)
	goalFill.BackgroundColor3 = GOLD
	goalFill.BorderSizePixel = 0
	goalFill.Parent = goalBar
	corner(goalFill, 0.5)
	goalLabel = textLabel("Label", goalBar)
	goalLabel.Size = UDim2.fromScale(1, 1)
	goalLabel.ZIndex = 2
	local goalPadding = Instance.new("UIPadding")
	goalPadding.PaddingTop = UDim.new(0.15, 0)
	goalPadding.PaddingBottom = UDim.new(0.15, 0)
	goalPadding.Parent = goalLabel

	-- Bouncing hand that points at buttons on screen.
	pointer = textLabel("Pointer", gui)
	pointer.AnchorPoint = Vector2.new(0.5, 1)
	pointer.Size = UDim2.fromScale(0.08, 0.08)
	pointer.TextStrokeTransparency = 1
	pointer.Text = "👇"
	pointer.Visible = false
	local pointerSquare = Instance.new("UIAspectRatioConstraint")
	pointerSquare.AspectRatio = 1
	pointerSquare.Parent = pointer
	local pointerLimit = Instance.new("UISizeConstraint")
	pointerLimit.MinSize = Vector2.new(44, 44)
	pointerLimit.MaxSize = Vector2.new(84, 84)
	pointerLimit.Parent = pointer

	TweenService:Create(iconScale, PULSE, { Scale = 1.12 }):Play()

	gui.Parent = player:WaitForChild("PlayerGui")
end

local function buildWorldGuide()
	guidePart = Instance.new("Part")
	guidePart.Name = "TutorialGuide"
	guidePart.Anchored = true
	guidePart.CanCollide = false
	guidePart.CanTouch = false
	guidePart.CanQuery = false
	guidePart.Transparency = 1
	guidePart.Size = Vector3.one * 0.2

	guideAttachment = Instance.new("Attachment")
	guideAttachment.Parent = guidePart

	beam = Instance.new("Beam")
	beam.Attachment1 = guideAttachment
	beam.Color = ColorSequence.new(GOLD, PINK)
	beam.Transparency = NumberSequence.new(0.15, 0.35)
	beam.LightEmission = 0.6
	beam.Width0 = 0.6
	beam.Width1 = 1.2
	beam.FaceCamera = true
	beam.Segments = 12
	beam.CurveSize0 = 4 -- a gentle arc reads as a path, not a laser
	beam.Parent = guidePart

	worldArrow = Instance.new("BillboardGui")
	worldArrow.Name = "Arrow"
	worldArrow.Size = UDim2.fromScale(4, 4) -- studs
	worldArrow.AlwaysOnTop = true
	worldArrow.LightInfluence = 0
	worldArrow.Adornee = guidePart
	worldArrow.Parent = guidePart
	local arrowLabel = textLabel("Icon", worldArrow)
	arrowLabel.Size = UDim2.fromScale(1, 1)
	arrowLabel.TextStrokeTransparency = 1
	arrowLabel.Text = "⬇️"
end

-- Reading the world ----------------------------------------------------------------

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- Nearest stand of any distance, and whether we're close enough to use it.
local function nearestStand(root: BasePart): (BasePart?, boolean)
	local best: BasePart? = nil
	local bestDistance = math.huge
	for _, pad in CollectionService:GetTagged(Config.TABLE_TAG) do
		if pad:IsA("BasePart") and pad:IsDescendantOf(workspace) then
			local flat = (pad.Position - root.Position) * Vector3.new(1, 0, 1)
			if flat.Magnitude < bestDistance then
				best = pad
				bestDistance = flat.Magnitude
			end
		end
	end
	return best, bestDistance <= Config.TABLE_USE_RANGE
end

local function firstTagged(tag: string, className: string): Instance?
	for _, instance in CollectionService:GetTagged(tag) do
		if instance:IsA(className) and instance:IsDescendantOf(game) then
			return instance
		end
	end
	return nil
end

-- A visible on-screen target by tag, else by its path in today's HUD.
local function findGui(tag: string, hudPath: { string }): GuiObject?
	local tagged = firstTagged(tag, "GuiObject")
	if tagged and tagged:IsA("GuiObject") and tagged.Visible then
		return tagged
	end
	local node: Instance? = player:FindFirstChild("PlayerGui")
	node = node and node:FindFirstChild("Hud")
	for _, name in hudPath do
		node = node and node:FindFirstChild(name)
	end
	if node and node:IsA("GuiObject") and node.Visible then
		return node
	end
	return nil
end

-- ADAPTER: the cheapest next upgrade, from today's Config/RunLogic. Change here
-- when the shop changes how prices work.
local function cheapestPrice(snapshot: Types.StateSnapshot): number?
	local best: number? = nil
	for _, id in Config.UPGRADE_ORDER do
		local cost = RunLogic.upgradeCost(id, snapshot.upgrades[id] or 0)
		if cost and (best == nil or cost < best) then
			best = cost
		end
	end
	return best
end

local function upgradeTotal(snapshot: Types.StateSnapshot?): number
	local total = 0
	if snapshot then
		for _, level in snapshot.upgrades do
			total += level
		end
	end
	return total
end

-- Cards --------------------------------------------------------------------------

local function tapCard(word: string, color: Color3): Card
	if inputMode == "touch" then
		return { icon = "👆", keycap = false, word = word, color = color }
	elseif inputMode == "gamepad" then
		return { icon = "A", keycap = true, word = word, color = color }
	end
	return { icon = "SPACE", keycap = true, word = word, color = color }
end

local function holdCard(): Card
	if inputMode == "touch" then
		return { icon = "✋", keycap = false, word = "HOLD = auto BOING", color = GREEN }
	elseif inputMode == "gamepad" then
		return { icon = "A", keycap = true, word = "HOLD = auto BOING", color = GREEN }
	end
	return { icon = "SPACE", keycap = true, word = "HOLD = auto BOING", color = GREEN }
end

local STAND_CARD: Card = { icon = "🍎", keycap = false, word = "Go to a stand!", color = GOLD }
local PERFECT_CARD: Card = { icon = "⭕", keycap = false, word = "Tap on the ring!", color = GOLD }
local RUSH_CARD: Card = { icon = "⭐", keycap = false, word = "Perfects = MEGA!", color = PINK }
local SHOP_CARD: Card = { icon = "🛒", keycap = false, word = "Spend Juice!", color = GREEN }
local LEG_CARD: Card = { icon = "🍴", keycap = false, word = "Tap the fork!", color = GOLD }
local DONE_CARD: Card = { icon = "🎉", keycap = false, word = "You got it!", color = GOLD }

local function showCard(c: Card?)
	card.Visible = c ~= nil
	if not c then
		shownCardKey = ""
		return
	end
	local key = `{c.icon}|{c.word}`
	if key == shownCardKey then
		return
	end
	shownCardKey = key
	iconLabel.Text = c.icon
	iconLabel.TextColor3 = if c.keycap then INK else Color3.new(1, 1, 1)
	iconLabel.BackgroundTransparency = if c.keycap then 0 else 1
	iconLabel.BackgroundColor3 = Color3.new(1, 1, 1)
	iconStroke.Enabled = c.keycap
	wordLabel.Text = c.word
	wordLabel.TextColor3 = c.color
	cardScale.Scale = 0.6
	TweenService:Create(cardScale, POP_IN, { Scale = 1 }):Play()
end

local function updatePips()
	for i = 1, #STEPS do
		local pip = pips:FindFirstChild(`Pip{i}`)
		if pip and pip:IsA("Frame") then
			pip.BackgroundColor3 = if i < stepIndex
				then GREEN
				elseif i == stepIndex then GOLD
				else GREY
		end
	end
end

-- Pointers -----------------------------------------------------------------------

local function pointAtGui(target: GuiObject?, now: number)
	if not target then
		pointer.Visible = false
		return
	end
	local pos = target.AbsolutePosition
	local size = target.AbsoluteSize
	local bob = math.abs(math.sin(now * 5)) * 12
	local screen = gui.AbsoluteSize
	pointer.Visible = true
	if pos.Y < screen.Y * 0.2 then
		-- Near the top: point up from below.
		pointer.Text = "👆"
		pointer.AnchorPoint = Vector2.new(0.5, 0)
		pointer.Position = UDim2.fromOffset(pos.X + size.X / 2, pos.Y + size.Y + 4 + bob)
	else
		pointer.Text = "👇"
		pointer.AnchorPoint = Vector2.new(0.5, 1)
		pointer.Position = UDim2.fromOffset(pos.X + size.X / 2, pos.Y - 4 - bob)
	end
end

local function guideTo(position: Vector3?, root: BasePart?, now: number)
	if not position or not root then
		guidePart.Parent = nil
		return
	end
	local start = rootAttachment
	if not start or start.Parent ~= root then
		if start then
			start:Destroy()
		end
		local fresh = Instance.new("Attachment")
		fresh.Name = "TutorialBeamStart"
		fresh.Parent = root
		rootAttachment = fresh
		beam.Attachment0 = fresh
	end
	guidePart.Position = position
	worldArrow.StudsOffset = Vector3.new(0, 3 + math.abs(math.sin(now * 4)) * 1.5, 0)
	guidePart.Parent = workspace
end

-- Steps --------------------------------------------------------------------------

local function stepId(): StepId
	return STEPS[stepIndex]
end

local function enterStep(index: number)
	stepIndex = index
	stepCount = 0
	stepStartedAt = os.clock()
	shopShownAt = nil
	updatePips()
end

local finish: (skipped: boolean) -> ()

local function advance()
	if stepIndex >= #STEPS then
		finish(false)
	else
		enterStep(stepIndex + 1)
	end
end

local function onPlayed(event: ClientState.PlayEvent)
	if not active or finishing then
		return
	end
	if event == "legPopped" then
		legCardUntil = os.clock() + LEG_CARD_TIME
		return
	elseif event == "legCaught" then
		legCardUntil = 0
		return
	end

	local id = stepId()
	if event == "boing" then
		if id == "stand" then
			advance() -- they found a stand and bounced: they're past step 1
			stepCount = 1
		elseif id == "tap" then
			stepCount += 1
			if stepCount >= TAPS_NEEDED then
				advance()
			end
		elseif id == "hold" then
			stepCount += 1
			if stepCount >= HOLD_BOINGS_NEEDED then
				advance()
			end
		elseif id == "perfect" then
			stepCount += 1
			if stepCount >= PERFECT_GIVE_UP_BOINGS then
				advance()
			end
		end
	elseif event == "perfect" then
		if id == "perfect" then
			advance()
		end
	elseif event == "megaBounce" then
		if id == "perfect" or id == "rush" then
			enterStep(table.find(STEPS, "shop") :: number)
		end
	end
end

local function onFrame()
	local now = os.clock()
	local root = rootPart()
	local snapshot = ClientState.snapshot

	if finishing then
		return
	end

	local id = stepId()
	local stand: BasePart? = nil
	local atStand = false
	if root then
		stand, atStand = nearestStand(root)
	end

	-- Timers that keep anyone from getting stuck.
	if id == "rush" and now - stepStartedAt > RUSH_TIMEOUT then
		advance()
		id = stepId()
	end
	if id == "stand" and atStand then
		advance()
		id = stepId()
	end

	local shopWorld: Instance? = nil
	local showGoal = false
	local c: Card? = nil
	local guiTarget: GuiObject? = nil
	local worldTarget: Vector3? = nil

	if id == "shop" then
		local price = if snapshot then cheapestPrice(snapshot) else nil
		if not snapshot or not price then
			finish(false) -- nothing left to buy
			return
		end
		if snapshot.juice >= price then
			shopShownAt = shopShownAt or now
			if now - (shopShownAt :: number) > SHOP_TIMEOUT then
				finish(false)
				return
			end
			c = SHOP_CARD
			guiTarget = findGui("ShopButton", { "Upgrades" })
			shopWorld = firstTagged("FruitStand", "BasePart")
			if shopWorld and shopWorld:IsA("BasePart") then
				worldTarget = shopWorld.Position + Vector3.new(0, shopWorld.Size.Y / 2, 0)
			end
		else
			-- Saving up: a Juice bar toward the first upgrade, no card in the way.
			showGoal = true
			goalFill.Size = UDim2.fromScale(math.clamp(snapshot.juice / price, 0, 1), 1)
			goalLabel.Text = `🛒 {Format.short(snapshot.juice)} / {Format.short(price)}`
		end
	elseif not atStand then
		c = STAND_CARD
		if stand then
			worldTarget = stand.Position + Vector3.new(0, stand.Size.Y / 2, 0)
		end
	elseif id == "tap" then
		c = tapCard("TAP to BOING!", GOLD)
		if inputMode == "touch" then
			guiTarget = findGui("BoingButton", { "Right", "Slam" })
		end
	elseif id == "hold" then
		c = holdCard()
		if inputMode == "touch" then
			guiTarget = findGui("BoingButton", { "Right", "Slam" })
		end
	elseif id == "perfect" then
		c = PERFECT_CARD
	elseif id == "rush" then
		c = RUSH_CARD
		guiTarget = findGui("SugarRushMeter", {})
	end

	if now < legCardUntil and id ~= "stand" then
		c = LEG_CARD
		guiTarget = nil
		showGoal = false
	end

	showCard(c)
	goalBar.Visible = showGoal
	pointAtGui(guiTarget, now)
	guideTo(worldTarget, root, now)
end

local function onInputType(inputType: Enum.UserInputType)
	if inputType == Enum.UserInputType.Touch then
		inputMode = "touch"
	elseif inputType.Name:sub(1, 7) == "Gamepad" then
		inputMode = "gamepad"
	elseif
		inputType == Enum.UserInputType.Keyboard
		or inputType == Enum.UserInputType.MouseButton1
		or inputType == Enum.UserInputType.MouseMovement
	then
		inputMode = "keyboard"
	end
end

-- Start / finish -----------------------------------------------------------------

local function setHudHintHidden(hidden: boolean)
	if hidden then
		local playerGui = player:FindFirstChild("PlayerGui")
		local hud = playerGui and playerGui:FindFirstChild("Hud")
		local hint = hud and hud:FindFirstChild("Hint")
		if hint and hint:IsA("GuiObject") and hint.Visible then
			hint.Visible = false
			hiddenHint = hint
		end
	elseif hiddenHint then
		hiddenHint.Visible = true
		hiddenHint = nil
	end
end

local function stop()
	active = false
	finishing = false
	gui.Enabled = false
	pointer.Visible = false
	guidePart.Parent = nil
	if rootAttachment then
		rootAttachment:Destroy()
		rootAttachment = nil
	end
	if frameConnection then
		frameConnection:Disconnect()
		frameConnection = nil
	end
	setHudHintHidden(false)
end

function finish(skipped: boolean)
	if not active or finishing then
		return
	end
	finishing = true
	doneRemote:FireServer()
	pointer.Visible = false
	goalBar.Visible = false
	guidePart.Parent = nil
	if skipped then
		stop()
		return
	end
	stepIndex = #STEPS + 1
	updatePips()
	showCard(DONE_CARD)
	task.delay(DONE_CARD_TIME, function()
		if finishing then
			stop()
		end
	end)
end

local function begin()
	active = true
	finishing = false
	legCardUntil = 0
	skipArmedUntil = 0
	shownCardKey = ""
	skipButton.Text = "Skip ⏭"
	enterStep(1)
	setHudHintHidden(true)
	gui.Enabled = true
	if not frameConnection then
		frameConnection = RunService.RenderStepped:Connect(onFrame)
	end
end

local function onSkip()
	local now = os.clock()
	if now < skipArmedUntil then
		finish(true)
		return
	end
	skipArmedUntil = now + SKIP_CONFIRM_TIME
	skipButton.Text = "Skip? ✔"
	task.delay(SKIP_CONFIRM_TIME, function()
		if os.clock() >= skipArmedUntil and active then
			skipButton.Text = "Skip ⏭"
		end
	end)
end

local function onSnapshot(snapshot: Types.StateSnapshot, previous: Types.StateSnapshot?)
	if snapshot.tutorialDone then
		if active and not finishing then
			stop() -- finished elsewhere (another device or a DevCheats reset race)
		end
		return
	end
	if not active then
		begin()
		return
	end
	if
		stepId() == "shop"
		and not finishing
		and previous
		and upgradeTotal(snapshot) > upgradeTotal(previous)
	then
		finish(false)
	end
end

-- Lifecycle ----------------------------------------------------------------------

function TutorialController.init()
	doneRemote = Net.event("TutorialDone")
	buildGui()
	buildWorldGuide()
	skipButton.Activated:Connect(onSkip)
	ClientState.Played:Connect(onPlayed)
	ClientState.Changed:Connect(onSnapshot)
end

function TutorialController.start()
	onInputType(UserInputService:GetLastInputType())
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		inputMode = "touch"
	end
	UserInputService.LastInputTypeChanged:Connect(onInputType)
	if ClientState.snapshot then
		onSnapshot(ClientState.snapshot, nil)
	end
end

return TutorialController
