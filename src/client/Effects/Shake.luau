--!strict
-- Gentle camera shake. "Trauma" adds up from hits and fades out; the shake is
-- trauma squared, so small hits barely wobble and only big moments shake.
-- Capped low on purpose: this is a kids' game played on phones.
--
-- The default camera builds each frame from the last frame's look direction,
-- so we undo our offset just before it runs and re-apply it just after.
-- Otherwise the shake would add up and leave the view tilted.

local RunService = game:GetService("RunService")

local MAX_ANGLE = math.rad(0.9) -- degrees of roll/pitch/yaw at full trauma
local MAX_OFFSET = 0.25 -- studs at full trauma
local DECAY = 1.6 -- trauma lost per second
local FREQUENCY = 18 -- noise speed
local UNDO_NAME = "BounceEffectsShakeUndo"
local APPLY_NAME = "BounceEffectsShake"

local Shake = {}

Shake.enabled = true

local trauma = 0
local bound = false
local seed = math.random() * 1000
local applied = CFrame.identity -- the offset we added last frame

local function noise(offset: number, t: number): number
	return math.noise(seed + offset, t)
end

local function undo()
	local camera = workspace.CurrentCamera
	if camera and applied ~= CFrame.identity then
		camera.CFrame = camera.CFrame * applied:Inverse()
	end
	applied = CFrame.identity
end

local function unbind()
	RunService:UnbindFromRenderStep(UNDO_NAME)
	RunService:UnbindFromRenderStep(APPLY_NAME)
	bound = false
end

local function apply(dt: number)
	trauma = math.max(0, trauma - DECAY * dt)
	local camera = workspace.CurrentCamera
	if trauma <= 0 or not camera then
		unbind()
		return
	end
	local amount = trauma * trauma
	local t = os.clock() * FREQUENCY
	local offset = CFrame.new(Vector3.new(noise(4, t), noise(5, t), 0) * MAX_OFFSET * amount)
		* CFrame.Angles(
			noise(1, t) * MAX_ANGLE * amount,
			noise(2, t) * MAX_ANGLE * amount,
			noise(3, t) * MAX_ANGLE * amount
		)
	applied = offset
	camera.CFrame = camera.CFrame * offset
end

-- Add shake. 0.2 is a nudge, 0.5 a big hit, 1 the biggest moment in the game.
function Shake.add(amount: number)
	if not Shake.enabled then
		return
	end
	trauma = math.clamp(trauma + amount, 0, 1)
	if not bound then
		bound = true
		RunService:BindToRenderStep(UNDO_NAME, Enum.RenderPriority.Camera.Value - 1, undo)
		RunService:BindToRenderStep(APPLY_NAME, Enum.RenderPriority.Camera.Value + 1, apply)
	end
end

return Shake
