--!strict
-- Screen-space effects: confetti, coins that fly to the Juice counter, coin
-- rain, screen flashes and counter bumps. One ScreenGui above the HUD, one
-- frame loop that only runs while something is moving, and pooled frames so
-- a long session doesn't churn instances.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local UserInputService = game:GetService("UserInputService")

-- Confetti + coins alive at once; extras are skipped. Lower on phones.
local MAX_PIECES = if UserInputService.TouchEnabled then 110 else 220
local GRAVITY = 1.6 -- in screen heights per second squared
local CONFETTI_COLORS = {
	Color3.fromRGB(255, 92, 92),
	Color3.fromRGB(255, 196, 40),
	Color3.fromRGB(90, 220, 120),
	Color3.fromRGB(80, 170, 255),
	Color3.fromRGB(200, 110, 255),
	Color3.fromRGB(255, 140, 200),
}
local COIN_FACE = Color3.fromRGB(255, 205, 50)
local COIN_RIM = Color3.fromRGB(205, 130, 20)
local COIN_SHINE = Color3.fromRGB(255, 240, 160)

local BUMP_INFO = TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FLASH_INFO = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type Kind = "confetti" | "coin" | "rain"

type Piece = {
	kind: Kind,
	gui: Frame,
	pos: Vector2, -- pixels
	vel: Vector2, -- pixels per second
	rot: number,
	spin: number,
	age: number,
	life: number,
	delay: number,
	size: Vector2,
	-- coins flying to the counter
	from: Vector2,
	control: Vector2,
	onArrive: (() -> ())?,
}

local ScreenLayer = {}

ScreenLayer.flashEnabled = true

local gui: ScreenGui? = nil
local flashFrame: Frame? = nil
local pieces: { Piece } = {}
local confettiPool: { Frame } = {}
local coinPool: { Frame } = {}
local connection: RBXScriptConnection? = nil
local bumpTweens: { [Instance]: Tween } = {}
local coinTarget: GuiObject? = nil

local function ensureGui(): ScreenGui
	if gui and gui.Parent then
		return gui
	end
	local screen = Instance.new("ScreenGui")
	screen.Name = "Effects"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.DisplayOrder = 10
	screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screen.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local flash = Instance.new("Frame")
	flash.Name = "Flash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Color3.new(1, 1, 1)
	flash.BackgroundTransparency = 1
	flash.BorderSizePixel = 0
	flash.Active = false
	flash.ZIndex = 1
	flash.Parent = screen

	gui = screen
	flashFrame = flash
	return screen
end

local function viewport(): Vector2
	local camera = workspace.CurrentCamera
	return if camera then camera.ViewportSize else Vector2.new(1280, 720)
end

-- One size unit that scales with the screen: about 18 px on a 720p screen.
local function unit(): number
	local size = viewport()
	return math.max(8, math.min(size.X, size.Y) / 40)
end

local function newConfetti(): Frame
	local frame = Instance.new("Frame")
	frame.Name = "Confetti"
	frame.BorderSizePixel = 0
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.ZIndex = 3
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0.25, 0)
	c.Parent = frame
	return frame
end

local function newCoin(): Frame
	local coin = Instance.new("Frame")
	coin.Name = "Coin"
	coin.BackgroundColor3 = COIN_FACE
	coin.BorderSizePixel = 0
	coin.AnchorPoint = Vector2.new(0.5, 0.5)
	coin.ZIndex = 4
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(1, 0)
	round.Parent = coin
	local rim = Instance.new("UIStroke")
	rim.Color = COIN_RIM
	rim.Thickness = 2
	rim.Parent = coin
	local shine = Instance.new("Frame")
	shine.Name = "Shine"
	shine.BackgroundColor3 = COIN_SHINE
	shine.BorderSizePixel = 0
	shine.AnchorPoint = Vector2.new(0.5, 0.5)
	shine.Position = UDim2.fromScale(0.38, 0.36)
	shine.Size = UDim2.fromScale(0.32, 0.32)
	shine.ZIndex = 5
	local shineRound = Instance.new("UICorner")
	shineRound.CornerRadius = UDim.new(1, 0)
	shineRound.Parent = shine
	shine.Parent = coin
	return coin
end

local function take(kind: Kind): Frame
	if kind == "confetti" then
		return table.remove(confettiPool) or newConfetti()
	end
	return table.remove(coinPool) or newCoin()
end

local function giveBack(piece: Piece)
	piece.gui.Visible = false
	if piece.kind == "confetti" then
		table.insert(confettiPool, piece.gui)
	else
		table.insert(coinPool, piece.gui)
	end
end

local function bezier(a: Vector2, b: Vector2, c: Vector2, t: number): Vector2
	local u = 1 - t
	return a * (u * u) + b * (2 * u * t) + c * (t * t)
end

local function step(dt: number)
	local height = viewport().Y
	local gravity = GRAVITY * height
	local i = 1
	while i <= #pieces do
		local p = pieces[i]
		local alive = true
		if p.delay > 0 then
			p.delay -= dt
		else
			if p.age == 0 then
				p.gui.Visible = true
			end
			p.age += dt
			if p.kind == "coin" then
				local t = math.clamp(p.age / p.life, 0, 1)
				local eased = t * t -- pop out slowly, then zoom to the counter
				p.pos = bezier(p.from, p.control, p.vel, eased) -- vel holds the target
				local grow = math.min(1, p.age / 0.12)
				p.gui.Size = UDim2.fromOffset(p.size.X * grow, p.size.Y * grow)
				if t >= 1 then
					alive = false
					local arrive = p.onArrive
					if arrive then
						task.spawn(arrive)
					end
				end
			else
				p.vel += Vector2.new(0, gravity * dt)
				if p.kind == "confetti" then
					-- Paper flutter: drag plus a sideways sway.
					p.vel *= math.max(0, 1 - 2.2 * dt)
					p.vel += Vector2.new(math.sin(p.age * 7 + p.spin) * 60 * dt, 0)
					local flip = math.abs(math.cos(p.age * 9 + p.spin))
					p.gui.Size = UDim2.fromOffset(p.size.X, math.max(1, p.size.Y * flip))
				end
				p.pos += p.vel * dt
				p.rot += p.spin * dt
				if p.age >= p.life or p.pos.Y > height + 40 then
					alive = false
				end
				local fade = math.clamp((p.life - p.age) / 0.3, 0, 1)
				p.gui.BackgroundTransparency = 1 - fade
			end
			p.gui.Position = UDim2.fromOffset(p.pos.X, p.pos.Y)
			p.gui.Rotation = p.rot
		end
		if alive then
			i += 1
		else
			giveBack(p)
			pieces[i] = pieces[#pieces]
			pieces[#pieces] = nil
		end
	end
	if #pieces == 0 and connection then
		connection:Disconnect()
		connection = nil
	end
end

local function add(piece: Piece)
	piece.gui.Parent = ensureGui()
	piece.gui.Visible = false
	table.insert(pieces, piece)
	if not connection then
		connection = RunService.RenderStepped:Connect(step)
	end
end

local function room(): number
	return MAX_PIECES - #pieces
end

-- Confetti --------------------------------------------------------------------------

-- Piece shapes: (width, height) in screen units and corner roundness.
local SHAPES = {
	{ w = 1.4, h = 0.8, round = 0.2 }, -- card
	{ w = 1.0, h = 1.0, round = 0.15 }, -- square
	{ w = 1.0, h = 1.0, round = 0.5 }, -- dot
	{ w = 2.4, h = 0.45, round = 0.5 }, -- streamer
}

local function spawnConfetti(pos: Vector2, vel: Vector2, delay: number, sizeScale: number)
	local frame = take("confetti")
	frame.BackgroundColor3 = CONFETTI_COLORS[math.random(#CONFETTI_COLORS)]
	frame.BackgroundTransparency = 0
	local shape = SHAPES[math.random(#SHAPES)]
	local corner = frame:FindFirstChildOfClass("UICorner")
	if corner then
		corner.CornerRadius = UDim.new(shape.round, 0)
	end
	local u = unit() * sizeScale * (0.85 + math.random() * 0.4)
	local pieceSize = Vector2.new(u * shape.w, u * shape.h)
	frame.Size = UDim2.fromOffset(pieceSize.X, pieceSize.Y)
	add({
		kind = "confetti",
		gui = frame,
		pos = pos,
		vel = vel,
		rot = math.random() * 360,
		spin = (math.random() - 0.5) * 720,
		age = 0,
		life = 2 + math.random() * 1.2,
		delay = delay,
		size = pieceSize,
		from = pos,
		control = pos,
		onArrive = nil,
	})
end

-- Burst confetti. With origin (pixels), it pops out of that point; without it,
-- it falls from across the top of the screen.
function ScreenLayer.confetti(count: number, origin: Vector2?)
	local n = math.min(count, room())
	local size = viewport()
	local u = unit()
	for _ = 1, n do
		if origin then
			local angle = -math.pi / 2 + (math.random() - 0.5) * math.pi * 1.1
			local speed = size.Y * (0.7 + math.random() * 0.8)
			spawnConfetti(origin, Vector2.new(math.cos(angle), math.sin(angle)) * speed, 0, 1.3)
		else
			local pos = Vector2.new(math.random() * size.X, -u * (1 + math.random() * 6))
			local vel = Vector2.new((math.random() - 0.5) * u * 6, u * (2 + math.random() * 4))
			spawnConfetti(pos, vel, math.random() * 0.5, 1.5)
		end
	end
end

-- Confetti cannons: two big blasts from the bottom corners that arc up over
-- the middle of the screen and flutter down. The biggest party effect.
function ScreenLayer.cannons(count: number)
	local n = math.min(count, room())
	local size = viewport()
	for i = 1, n do
		local left = i % 2 == 1
		local pos = Vector2.new(if left then -10 else size.X + 10, size.Y * 0.95)
		-- Up and in, between 55 and 80 degrees above the horizon.
		local angle = math.rad(55 + math.random() * 25)
		local speed = size.Y * (1.5 + math.random() * 0.7)
		local vel = Vector2.new(math.cos(angle) * (if left then 1 else -1), -math.sin(angle))
			* speed
		spawnConfetti(pos, vel, math.random() * 0.25, 1.5)
	end
end

-- Coins to the counter -----------------------------------------------------------

-- The HUD element coins fly to. If unset, we look for a "Juice" label in the HUD.
function ScreenLayer.setCoinTarget(target: GuiObject?)
	coinTarget = target
end

local function findCoinTarget(): GuiObject?
	if coinTarget and coinTarget.Parent then
		return coinTarget
	end
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local hud = playerGui and playerGui:FindFirstChild("Hud")
	local label = hud and hud:FindFirstChild("Juice", true)
	if label and label:IsA("GuiObject") then
		return label
	end
	return nil
end

-- Centre of a GUI object in our IgnoreGuiInset screen's pixels.
function ScreenLayer.centreOf(target: GuiObject): Vector2
	-- Absolute positions are relative to each ScreenGui's own safe area, so
	-- shift by the difference between that gui's origin and ours.
	local pos = target.AbsolutePosition + target.AbsoluteSize / 2
	local container = target:FindFirstAncestorOfClass("ScreenGui")
	local ours = ensureGui()
	if container and container ~= ours then
		pos += container.AbsolutePosition - ours.AbsolutePosition
	end
	return pos
end

-- Bump a GUI element: a quick scale pop, the classic "counter went up" beat.
function ScreenLayer.bump(target: GuiObject, amount: number?)
	local scale = target:FindFirstChild("EffectsBump")
	if not scale or not scale:IsA("UIScale") then
		local created = Instance.new("UIScale")
		created.Name = "EffectsBump"
		created.Parent = target
		scale = created
	end
	local uiScale = scale :: UIScale
	local previous = bumpTweens[uiScale]
	if previous then
		previous:Cancel()
	end
	uiScale.Scale = 1 + (amount or 0.18)
	local tween = TweenService:Create(uiScale, BUMP_INFO, { Scale = 1 })
	bumpTweens[uiScale] = tween
	tween.Completed:Once(function()
		if bumpTweens[uiScale] == tween then
			bumpTweens[uiScale] = nil
		end
	end)
	tween:Play()
end

-- Fly count coins from a screen point to the Juice counter. onEach runs as each
-- coin lands (index, count), for a tinkle and a counter bump.
function ScreenLayer.coinsToCounter(from: Vector2, count: number, onEach: ((number, number) -> ())?)
	local n = math.min(count, room())
	if n <= 0 then
		return
	end
	local target = findCoinTarget()
	local size = viewport()
	local to = if target
		then ScreenLayer.centreOf(target)
		else Vector2.new(size.X / 2, size.Y * 0.06)
	local u = unit()
	for i = 1, n do
		local frame = take("coin")
		frame.BackgroundTransparency = 0
		local coinSize = Vector2.one * u * 1.3
		local scatter = Vector2.new((math.random() - 0.5) * u * 10, -u * (3 + math.random() * 6))
		add({
			kind = "coin",
			gui = frame,
			pos = from,
			vel = to, -- coins use vel as their destination
			rot = 0,
			spin = 0,
			age = 0,
			life = 0.55 + math.random() * 0.2,
			delay = (i - 1) * 0.05,
			size = coinSize,
			from = from,
			control = from + scatter,
			onArrive = function()
				if target and target.Parent then
					ScreenLayer.bump(target, 0.12)
				end
				if onEach then
					onEach(i, n)
				end
			end,
		})
	end
end

-- Coins raining down the screen (Mega Bounce). Purely visual.
function ScreenLayer.coinRain(duration: number, perSecond: number)
	local size = viewport()
	local u = unit()
	local total = math.floor(duration * perSecond)
	for i = 1, total do
		if room() <= 0 then
			return
		end
		local frame = take("coin")
		frame.BackgroundTransparency = 0
		local coinSize = Vector2.one * u * (1.1 + math.random() * 0.6)
		frame.Size = UDim2.fromOffset(coinSize.X, coinSize.Y)
		local pos = Vector2.new(math.random() * size.X, -u * 2)
		add({
			kind = "rain",
			gui = frame,
			pos = pos,
			vel = Vector2.new((math.random() - 0.5) * u * 4, u * (4 + math.random() * 8)),
			rot = 0,
			spin = (math.random() - 0.5) * 200,
			age = 0,
			life = 2.5,
			delay = (i - 1) / perSecond + math.random() * 0.1,
			size = coinSize,
			from = pos,
			control = pos,
			onArrive = nil,
		})
	end
end

-- Flash --------------------------------------------------------------------------------

-- A short full-screen flash. Gentle by default: 0.65 = 35% opaque at the peak.
function ScreenLayer.flash(color: Color3?, startTransparency: number?)
	if not ScreenLayer.flashEnabled then
		return
	end
	ensureGui()
	local frame = flashFrame
	if not frame then
		return
	end
	frame.BackgroundColor3 = color or Color3.new(1, 1, 1)
	frame.BackgroundTransparency = math.clamp(startTransparency or 0.65, 0.5, 1)
	TweenService:Create(frame, FLASH_INFO, { BackgroundTransparency = 1 }):Play()
end

-- Screen position (pixels, in our inset-free screen) of a world point, or nil
-- when it's behind the camera.
function ScreenLayer.worldToScreen(position: Vector3): Vector2?
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	local point, onScreen = camera:WorldToViewportPoint(position)
	if point.Z < 0 then
		return nil
	end
	local result = Vector2.new(point.X, point.Y)
	if not onScreen then
		local size = viewport()
		result = Vector2.new(math.clamp(result.X, 0, size.X), math.clamp(result.Y, 0, size.Y))
	end
	return result
end

return ScreenLayer
