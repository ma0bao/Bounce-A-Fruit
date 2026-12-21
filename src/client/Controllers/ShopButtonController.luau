--!strict
-- The SHOP button on the HUD. Near the Fruit Stand it opens the shop; anywhere
-- else it draws a glowing path to the stand and a bouncing marker over it.
-- A "!" badge bounces on the button when the player can afford something.
-- The button is tagged "ShopButton" so the tutorial can point at it.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local ShopLogic = require(ReplicatedStorage.Shared.Util.ShopLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local ClientState = require(script.Parent.Parent.ClientState)
local ShopController = require(script.Parent.ShopController)

local FONT = Enum.Font.FredokaOne
local INK = Color3.fromRGB(45, 30, 40)
local PINK = Color3.fromRGB(255, 90, 130)
local GOLD = Color3.fromRGB(255, 210, 50)

local GUIDE_SECONDS = 25
local OPEN_SLACK = 4 -- studs past the prompt range where the button still opens the shop

local gui: ScreenGui
local shopButton: TextButton
local buttonScale: UIScale
local badge: TextLabel
local canAfford = false

local guideToken = 0
local guideInstances: { Instance } = {}

local ShopButtonController = {}

local function flatDistance(a: Vector3, b: Vector3): number
	return ((a - b) * Vector3.new(1, 0, 1)).Magnitude
end

local function rootPart(): BasePart?
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function nearestStand(from: Vector3): (BasePart?, number)
	local best: BasePart? = nil
	local bestDistance = math.huge
	for _, counter in CollectionService:GetTagged(Config.FRUIT_STAND_TAG) do
		if counter:IsA("BasePart") then
			local distance = flatDistance(counter.Position, from)
			if distance < bestDistance then
				best = counter
				bestDistance = distance
			end
		end
	end
	return best, bestDistance
end

-- Guide ------------------------------------------------------------------------

local function clearGuide()
	guideToken += 1
	for _, instance in guideInstances do
		instance:Destroy()
	end
	table.clear(guideInstances)
end

local function showGuide(root: BasePart, counter: BasePart)
	clearGuide()
	local token = guideToken

	local from = Instance.new("Attachment")
	from.Name = "ShopGuideFrom"
	from.Position = Vector3.new(0, -2, 0)
	from.Parent = root
	local to = Instance.new("Attachment")
	to.Name = "ShopGuideTo"
	to.Position = Vector3.new(0, -counter.Size.Y / 2 + 0.3, -counter.Size.Z / 2 - 3)
	to.Parent = counter

	local beam = Instance.new("Beam")
	beam.Attachment0 = from
	beam.Attachment1 = to
	beam.Color = ColorSequence.new(GOLD, PINK)
	beam.LightEmission = 1
	beam.FaceCamera = true
	beam.Width0 = 1.2
	beam.Width1 = 1.2
	beam.Transparency = NumberSequence.new(0.2)
	beam.Segments = 1
	beam.Parent = counter

	local marker = Instance.new("BillboardGui")
	marker.Name = "ShopGuideMarker"
	marker.AlwaysOnTop = true
	marker.Size = UDim2.fromOffset(220, 110)
	marker.StudsOffset = Vector3.new(0, 14, 0)
	marker.Adornee = counter
	marker.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.Font = FONT
	text.TextScaled = true
	text.Text = "Fruit Stand!\n⬇"
	text.TextColor3 = GOLD
	text.TextStrokeTransparency = 0
	text.TextStrokeColor3 = INK
	text.Parent = marker
	TweenService:Create(
		marker,
		TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ StudsOffset = Vector3.new(0, 16, 0) }
	):Play()

	guideInstances = { from, to, beam, marker }

	-- Clear once the player arrives, or after a while.
	task.spawn(function()
		local deadline = os.clock() + GUIDE_SECONDS
		while guideToken == token and os.clock() < deadline do
			task.wait(0.25)
			local current = rootPart()
			if
				not current
				or current ~= root
				or flatDistance(current.Position, counter.Position)
					<= Config.FRUIT_STAND_PROMPT_RANGE
			then
				break
			end
		end
		if guideToken == token then
			clearGuide()
		end
	end)
end

-- Button -----------------------------------------------------------------------

local function onPressed()
	local root = rootPart()
	if not root then
		return
	end
	local counter, distance = nearestStand(root.Position)
	if not counter then
		return
	end
	TweenService:Create(buttonScale, TweenInfo.new(0.08), { Scale = 0.88 }):Play()
	task.delay(0.08, function()
		TweenService:Create(buttonScale, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Scale = 1 })
			:Play()
	end)
	if distance <= Config.FRUIT_STAND_PROMPT_RANGE + OPEN_SLACK then
		clearGuide()
		local prompt = counter:FindFirstChildWhichIsA("ProximityPrompt")
		ShopController.open(counter, prompt)
	else
		showGuide(root, counter)
	end
end

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "ShopButtonGui"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	shopButton = Instance.new("TextButton")
	shopButton.Name = "ShopButton"
	shopButton.AnchorPoint = Vector2.new(0, 0.5)
	shopButton.Position = UDim2.new(0, 16, 0.45, 0)
	shopButton.Size = UDim2.fromScale(0.12, 0.12)
	shopButton.BackgroundColor3 = PINK
	shopButton.Font = FONT
	shopButton.Text = "🍎\nSHOP"
	shopButton.TextScaled = true
	shopButton.TextColor3 = Color3.new(1, 1, 1)
	shopButton.TextStrokeTransparency = 0.2
	shopButton.TextStrokeColor3 = INK
	shopButton.Parent = gui
	CollectionService:AddTag(shopButton, "ShopButton")

	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = shopButton
	local size = Instance.new("UISizeConstraint")
	size.MinSize = Vector2.new(64, 64)
	size.MaxSize = Vector2.new(110, 110)
	size.Parent = shopButton
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.3, 0)
	corner.Parent = shopButton
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = INK
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = shopButton
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0.12, 0)
	padding.PaddingBottom = UDim.new(0.12, 0)
	padding.PaddingLeft = UDim.new(0.1, 0)
	padding.PaddingRight = UDim.new(0.1, 0)
	padding.Parent = shopButton
	buttonScale = Instance.new("UIScale")
	buttonScale.Parent = shopButton

	badge = Instance.new("TextLabel")
	badge.Name = "Badge"
	badge.AnchorPoint = Vector2.new(0.5, 0.5)
	badge.Position = UDim2.fromScale(0.95, 0.05)
	badge.Size = UDim2.fromScale(0.42, 0.42)
	badge.BackgroundColor3 = GOLD
	badge.Font = FONT
	badge.Text = "!"
	badge.TextScaled = true
	badge.TextColor3 = INK
	badge.Visible = false
	badge.ZIndex = 2
	badge.Parent = shopButton
	local badgeCorner = Instance.new("UICorner")
	badgeCorner.CornerRadius = UDim.new(1, 0)
	badgeCorner.Parent = badge
	local badgeStroke = Instance.new("UIStroke")
	badgeStroke.Thickness = 2
	badgeStroke.Color = INK
	badgeStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	badgeStroke.Parent = badge

	shopButton.Activated:Connect(onPressed)
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
end

local function render(snapshot: Types.StateSnapshot)
	local cheapest = ShopLogic.cheapestNext(snapshot)
	local wasAffordable = canAfford
	canAfford = cheapest ~= nil and snapshot.juice >= cheapest.cost
	badge.Visible = canAfford
	if canAfford and not wasAffordable then
		-- Just became affordable: a big happy pop.
		buttonScale.Scale = 1.35
		TweenService
			:Create(buttonScale, TweenInfo.new(0.4, Enum.EasingStyle.Elastic), { Scale = 1 })
			:Play()
	end
end

-- Lifecycle --------------------------------------------------------------------

function ShopButtonController.init()
	build()
	ClientState.Changed:Connect(function(snapshot)
		render(snapshot)
	end)
	if ClientState.snapshot then
		render(ClientState.snapshot)
	end
end

function ShopButtonController.start()
	-- Wiggle the button and bounce the badge while something is affordable;
	-- hide the button while the shop is open.
	RunService.RenderStepped:Connect(function()
		local open = ShopController.isOpen()
		shopButton.Visible = not open
		if open then
			return
		end
		local t = os.clock()
		if canAfford then
			shopButton.Rotation = math.sin(t * 9) * 6 * math.max(0, math.sin(t * 1.6))
			badge.Position = UDim2.fromScale(0.95, 0.05 - math.abs(math.sin(t * 5)) * 0.12)
		else
			shopButton.Rotation = 0
		end
	end)
	Players.LocalPlayer.CharacterRemoving:Connect(clearGuide)

	-- Bob the stand's mascot apple locally (the server only tags it).
	local function bob(body: Instance)
		if body:IsA("BasePart") then
			TweenService:Create(
				body,
				TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, -1, true),
				{ CFrame = body.CFrame * CFrame.new(0, 1.2, 0) }
			):Play()
		end
	end
	for _, body in CollectionService:GetTagged("FruitStandMascot") do
		bob(body)
	end
	CollectionService:GetInstanceAddedSignal("FruitStandMascot"):Connect(bob)
end

return ShopButtonController
