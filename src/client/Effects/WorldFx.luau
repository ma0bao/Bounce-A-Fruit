--!strict
-- World-space effects: particle bursts, expanding rings, floating numbers and
-- words, the Mega Bounce trail and the sparkle outline on popped legs.
-- Everything here is local to this client and never collides or gets touched.
-- Emitters are made once and moved to where each burst happens, so a burst
-- costs one Emit call, not new instances.

local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")

local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"
local BLOB = "rbxasset://textures/particles/smoke_main.dds"
local FONT = Enum.Font.FredokaOne
local INK = Color3.fromRGB(40, 30, 30)
local MAX_FLOATERS = 10
local MAX_RINGS = 8
local MAX_HIGHLIGHTS = 8 -- Roblox renders at most 31 Highlights; leave room for others

local RAINBOW = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 80, 80)),
	ColorSequenceKeypoint.new(0.2, Color3.fromRGB(255, 170, 40)),
	ColorSequenceKeypoint.new(0.4, Color3.fromRGB(255, 240, 60)),
	ColorSequenceKeypoint.new(0.6, Color3.fromRGB(80, 220, 110)),
	ColorSequenceKeypoint.new(0.8, Color3.fromRGB(80, 160, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(190, 100, 255)),
})

export type EmitterName = "droplets" | "stars" | "sparkles" | "puff" | "confetti"

local WorldFx = {}

local anchors: { [EmitterName]: Attachment } = {}
local emitters: { [EmitterName]: ParticleEmitter } = {}
local floaters = 0
local rings = 0
local highlights = 0

local function sizeSequence(a: number, b: number): NumberSequence
	return NumberSequence.new({ NumberSequenceKeypoint.new(0, a), NumberSequenceKeypoint.new(1, b) })
end

local function fadeOut(startAt: number): NumberSequence
	return NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(startAt, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
end

local function makeEmitter(name: EmitterName): ParticleEmitter
	local attachment = Instance.new("Attachment")
	attachment.Name = `Effects_{name}`
	attachment.Parent = workspace.Terrain
	local e = Instance.new("ParticleEmitter")
	e.Enabled = false
	e.LockedToPart = false
	e.Rate = 0
	e.Parent = attachment

	if name == "droplets" then
		-- Juice drops: round blobs flung up and out that fall back down.
		e.Texture = BLOB
		e.Size = sizeSequence(0.45, 0.15)
		e.Lifetime = NumberRange.new(0.45, 0.7)
		e.Speed = NumberRange.new(9, 16)
		e.SpreadAngle = Vector2.new(70, 70)
		e.EmissionDirection = Enum.NormalId.Top
		e.Acceleration = Vector3.new(0, -60, 0)
		e.Transparency = fadeOut(0.6)
		e.LightEmission = 0.15
	elseif name == "stars" then
		e.Texture = SPARKLE
		e.Size = sizeSequence(1.4, 0)
		e.Lifetime = NumberRange.new(0.5, 0.8)
		e.Speed = NumberRange.new(10, 22)
		e.SpreadAngle = Vector2.new(180, 180)
		e.Drag = 4
		e.RotSpeed = NumberRange.new(-200, 200)
		e.Rotation = NumberRange.new(0, 360)
		e.Transparency = fadeOut(0.5)
		e.LightEmission = 1
	elseif name == "sparkles" then
		e.Texture = SPARKLE
		e.Size = sizeSequence(0.8, 0)
		e.Lifetime = NumberRange.new(0.4, 0.7)
		e.Speed = NumberRange.new(3, 8)
		e.SpreadAngle = Vector2.new(180, 180)
		e.Drag = 3
		e.Transparency = fadeOut(0.4)
		e.LightEmission = 1
		e.Color = ColorSequence.new(Color3.fromRGB(255, 250, 200))
	elseif name == "puff" then
		e.Texture = BLOB
		e.Size = sizeSequence(0.8, 2.2)
		e.Lifetime = NumberRange.new(0.35, 0.55)
		e.Speed = NumberRange.new(4, 8)
		e.SpreadAngle = Vector2.new(90, 5)
		e.EmissionDirection = Enum.NormalId.Top
		e.Drag = 6
		e.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.35),
			NumberSequenceKeypoint.new(1, 1),
		})
		e.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255))
	elseif name == "confetti" then
		-- No texture: plain square particles read as paper confetti.
		e.Texture = ""
		e.Size = sizeSequence(0.35, 0.3)
		e.Squash = NumberSequence.new(-0.5)
		e.Lifetime = NumberRange.new(1.4, 2.2)
		e.Speed = NumberRange.new(14, 26)
		e.SpreadAngle = Vector2.new(50, 50)
		e.EmissionDirection = Enum.NormalId.Top
		e.Acceleration = Vector3.new(0, -30, 0)
		e.Drag = 1.5
		e.RotSpeed = NumberRange.new(-300, 300)
		e.Transparency = fadeOut(0.75)
		e.LightEmission = 0.2
		e.Color = RAINBOW
	end

	anchors[name] = attachment
	emitters[name] = e
	return e
end

-- Burst count particles of a kind at a world position, optionally tinted.
-- Changing an emitter's colour recolours its live particles too, so a tinted
-- burst uses its own emitter per colour instead of retinting the shared one.
local tinted: { [string]: ParticleEmitter } = {}
local tintedCount = 0
local MAX_TINTS = 24

local function emitterFor(name: EmitterName, color: Color3?): ParticleEmitter
	local base = emitters[name] or makeEmitter(name)
	if not color then
		return base
	end
	local key = `{name}:{color:ToHex()}`
	local existing = tinted[key]
	if existing then
		return existing
	end
	if tintedCount >= MAX_TINTS then
		return base -- too many colours in play: fall back to the default tint
	end
	tintedCount += 1
	local copy = base:Clone()
	copy.Color = ColorSequence.new(color)
	copy.Parent = anchors[name]
	tinted[key] = copy
	return copy
end

function WorldFx.burst(name: EmitterName, position: Vector3, count: number, color: Color3?)
	local e = emitterFor(name, color)
	anchors[name].WorldPosition = position
	e:Emit(math.max(1, math.floor(count)))
end

-- A thin flat ring that grows outward from a point and fades: the shockwave.
-- An adornment, not a part, so it never collides and stays a hollow ring.
function WorldFx.ring(
	position: Vector3,
	color: Color3,
	fromSize: number,
	toSize: number,
	duration: number
)
	if rings >= MAX_RINGS then
		return
	end
	rings += 1
	local thickness = math.max(0.25, toSize * 0.05)
	local ring = Instance.new("CylinderHandleAdornment")
	ring.Name = "EffectsRing"
	ring.Adornee = workspace.Terrain -- Terrain sits at the origin, so CFrame is world space
	-- The cylinder's axis is Z: turn it so the ring lies flat.
	ring.CFrame = CFrame.new(position) * CFrame.Angles(math.rad(90), 0, 0)
	ring.Height = 0.08
	ring.Radius = fromSize / 2
	ring.InnerRadius = math.max(0, fromSize / 2 - thickness)
	ring.Color3 = color
	ring.Transparency = 0.15
	ring.AlwaysOnTop = false
	ring.Parent = workspace.Terrain

	local tween = TweenService:Create(
		ring,
		TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Radius = toSize / 2, InnerRadius = toSize / 2 - thickness, Transparency = 1 }
	)
	tween.Completed:Once(function()
		rings -= 1
		ring:Destroy()
	end)
	tween:Play()
end

-- Floating text above a point: rises, pops in with a bounce, then fades.
-- Used for +Juice numbers and short words (PERFECT!, POP!, NEW BEST!).
function WorldFx.floatText(position: Vector3, text: string, color: Color3, scale: number?)
	if floaters >= MAX_FLOATERS then
		return
	end
	floaters += 1
	local size = scale or 1

	local anchor = Instance.new("Attachment")
	anchor.Name = "EffectsFloat"
	anchor.Parent = workspace.Terrain
	anchor.WorldPosition = position

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "Float"
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.MaxDistance = 200
	billboard.Size = UDim2.fromScale(5 * size, 1.6 * size)
	billboard.StudsOffsetWorldSpace = Vector3.new((math.random() - 0.5) * 1.2, 0, 0)
	billboard.Adornee = anchor
	billboard.Parent = anchor

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = FONT
	label.TextScaled = true
	label.Text = text
	label.TextColor3 = color
	label.TextStrokeColor3 = INK
	label.TextStrokeTransparency = 0
	label.Parent = billboard
	local pop = Instance.new("UIScale")
	pop.Scale = 0.3
	pop.Parent = label

	TweenService
		:Create(pop, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Scale = 1,
		})
		:Play()
	TweenService:Create(
		billboard,
		TweenInfo.new(1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ StudsOffsetWorldSpace = billboard.StudsOffsetWorldSpace + Vector3.new(0, 3.5, 0) }
	):Play()
	task.delay(0.6, function()
		TweenService
			:Create(label, TweenInfo.new(0.4), { TextTransparency = 1, TextStrokeTransparency = 1 })
			:Play()
	end)
	task.delay(1.05, function()
		floaters -= 1
		anchor:Destroy()
	end)
end

-- A rainbow trail behind a part for a while (Mega Bounce).
function WorldFx.trail(part: BasePart, duration: number, colors: ColorSequence?)
	local existing = part:FindFirstChild("EffectsTrail")
	if existing then
		existing:Destroy()
	end
	local holder = Instance.new("Folder")
	holder.Name = "EffectsTrail"
	local radius = math.max(0.5, math.min(part.Size.X, part.Size.Z) / 2)
	local top = Instance.new("Attachment")
	top.Name = "EffectsTrailTop"
	top.Position = Vector3.new(radius, 0, 0)
	top.Parent = part
	local bottom = Instance.new("Attachment")
	bottom.Name = "EffectsTrailBottom"
	bottom.Position = Vector3.new(-radius, 0, 0)
	bottom.Parent = part
	local trail = Instance.new("Trail")
	trail.Attachment0 = top
	trail.Attachment1 = bottom
	trail.Color = colors or RAINBOW
	trail.Lifetime = 0.6
	trail.LightEmission = 0.7
	trail.FaceCamera = true
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.Parent = holder
	holder.Parent = part

	task.delay(duration, function()
		trail.Enabled = false
		task.wait(trail.Lifetime)
		holder:Destroy()
		top:Destroy()
		bottom:Destroy()
	end)
end

-- Sparkle outline on a popped leg so kids can spot it and tap it.
function WorldFx.outline(part: BasePart, color: Color3, duration: number)
	if highlights >= MAX_HIGHLIGHTS then
		return
	end
	highlights += 1
	local highlight = Instance.new("Highlight")
	highlight.Name = "EffectsOutline"
	highlight.FillTransparency = 0.6
	highlight.FillColor = color
	highlight.OutlineColor = color
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Adornee = part
	highlight.Parent = part

	local attachment = Instance.new("Attachment")
	attachment.Name = "EffectsSparkle"
	attachment.Parent = part
	local sparkle = (emitters.sparkles or makeEmitter("sparkles")):Clone()
	sparkle.Color = ColorSequence.new(color)
	sparkle.Rate = 14
	sparkle.Enabled = true
	sparkle.LockedToPart = false
	sparkle.Parent = attachment

	local released = false
	local function release()
		if released then
			return
		end
		released = true
		highlights -= 1
		highlight:Destroy()
		attachment:Destroy()
	end
	part.AncestryChanged:Once(function(_, parent)
		if parent == nil then
			release()
		end
	end)
	task.delay(duration, release)
end

-- Throwaway sparkle at a point that lingers briefly (for a CFrame-only leg pop).
function WorldFx.sparkleAt(position: Vector3, color: Color3)
	local attachment = Instance.new("Attachment")
	attachment.Parent = workspace.Terrain
	attachment.WorldPosition = position
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 6
	light.Brightness = 2
	light.Parent = attachment
	WorldFx.burst("sparkles", position, 14, color)
	Debris:AddItem(attachment, 0.4)
end

WorldFx.RAINBOW = RAINBOW

return WorldFx
