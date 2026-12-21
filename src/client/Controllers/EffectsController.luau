--!strict
-- Hooks the Effects module to game events. Effects never change game state.
--
-- Two ways in, picked at start-up:
--   1. Bounce signals on ClientState (Landed, Slammed, MegaBounce, SugarRush,
--      LegPopped, LegCaught, Juiced), when the bounce code provides them.
--   2. Otherwise the older Feedback signal and server snapshots, plus watching
--      the fruit move to spot landings.
-- Either way, snapshots also drive the "you got something new" celebrations.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local ClientState = require(script.Parent.Parent.ClientState)
local Effects = require(script.Parent.Parent.Effects)

local BEST_HEIGHT_COOLDOWN = 6 -- seconds between "NEW BEST!" cheers
local BEST_HEIGHT_MIN_GAIN = 1 -- studs a new best must beat the old one by
local LAND_MIN_SPEED = 6 -- studs/s falling before a stop counts as a landing
-- Faster than the highest possible bounce falls means the fruit was snapped
-- into place (settle, flop, new table), not a landing.
local MAX_FALL_SPEED = math.sqrt(2 * Config.GRAVITY * Config.MAX_BOUNCE_HEIGHT) * 1.2

local EffectsController = {}

local streak = 0
local lastBestCheer = -math.huge
local fallbackMode = false

-- Signals are looked up by name so this works with or without them.
local function signal(name: string): any
	local value = (ClientState :: any)[name]
	if typeof(value) == "table" and typeof(value.Connect) == "function" then
		return value
	end
	return nil
end

local function snapshotField(snapshot: any, path: { string }): any
	local value = snapshot
	for _, key in path do
		if typeof(value) ~= "table" then
			return nil
		end
		value = value[key]
	end
	return value
end

local function currentHeight(): number?
	local h = snapshotField(ClientState.snapshot, { "run", "height" })
	return if typeof(h) == "number" then h else nil
end

local function fruitPosition(): Vector3?
	local part = Effects.getFruit()
	return if part then part.Position else nil
end

-- Bounce signals ------------------------------------------------------------------

local function connectBounceSignals(): boolean
	local landed = signal("Landed")
	if not landed then
		return false
	end

	landed:Connect(function(position: Vector3?, kind: string?)
		if kind == "idle" then
			-- The fruit's own little idle hops: keep these quiet.
			Effects.bounce(position, 2, true)
			return
		end
		Effects.bounce(position, currentHeight())
		if kind == "perfect" then
			streak += 1
			Effects.perfect(position, streak)
		elseif kind == "good" then
			streak = 0
			Effects.good(position)
		elseif kind == "super" then
			Effects.superBoing(position)
		end
	end)

	local slammed = signal("Slammed")
	if slammed then
		slammed:Connect(function(position: Vector3?, charge: number?)
			streak = 0
			Effects.slam(position, charge)
		end)
	end

	local mega = signal("MegaBounce")
	if mega then
		mega:Connect(function(position: Vector3?)
			local untilTime = (ClientState :: any).megaUntil
			local duration = if typeof(untilTime) == "number"
				then math.max(1, untilTime - os.clock())
				else 5
			Effects.megaBounce(position, duration)
		end)
	end

	local sugar = signal("SugarRush")
	if sugar then
		sugar:Connect(function(fill: number)
			Effects.sugarRush(fill)
		end)
	end

	local popped = signal("LegPopped")
	if popped then
		popped:Connect(function(leg: BasePart | CFrame)
			Effects.legPopped(leg)
		end)
	end

	local caught = signal("LegCaught")
	if caught then
		caught:Connect(function(position: Vector3?, amount: number?)
			Effects.legCaught(position, amount)
		end)
	end

	local juiced = signal("Juiced")
	if juiced then
		juiced:Connect(function(position: Vector3?, amount: number)
			Effects.juice(position, amount)
		end)
	end
	return true
end

-- Fallback: Feedback, snapshots and fruit motion ---------------------------------------

local function connectFallback()
	fallbackMode = true

	ClientState.Feedback:Connect(function(kind: string)
		local pos = fruitPosition()
		if kind == "perfect" then
			local combo = snapshotField(ClientState.snapshot, { "run", "combo" })
			streak = (if typeof(combo) == "number" then combo else streak) + 1
			Effects.perfect(pos, streak)
		elseif kind == "good" then
			streak = 0
			Effects.good(pos)
		elseif kind == "crit" then
			Effects.superBoing(pos)
		elseif kind == "goldenBounce" then
			Effects.megaBounce(pos, 3)
		elseif kind == "pop" then
			if pos then
				Effects.legPopped(CFrame.new(pos - Vector3.new(0, 1.2, 0)))
			end
		elseif kind == "flop" or kind == "settle" then
			streak = 0
			Effects.whoops(pos)
		end
	end)

	-- Landings: the fruit was falling and has stopped or turned around.
	local lastY: number? = nil
	local lastVelocity = 0
	local fallingFrames = 0
	RunService.RenderStepped:Connect(function(dt: number)
		local part = Effects.getFruit()
		if not part or dt <= 0 then
			lastY = nil
			return
		end
		local y = part.Position.Y
		if lastY == nil then
			lastY = y
			return
		end
		local velocity = (y - (lastY :: number)) / dt
		if math.abs(velocity) > MAX_FALL_SPEED then
			-- Snapped, not bounced: forget the motion so far.
			lastY = y
			lastVelocity = 0
			fallingFrames = 0
			return
		end
		-- A landing needs two or more frames of real falling first, so one-frame
		-- snaps downward don't count.
		local fellFor = fallingFrames
		fallingFrames = if velocity < -LAND_MIN_SPEED then fallingFrames + 1 else 0
		if fellFor >= 2 and velocity > -1 then
			-- v^2 = 2gh: turn landing speed back into the height it fell from.
			local height = lastVelocity * lastVelocity / (2 * Config.GRAVITY)
			Effects.bounce(part.Position, height)
		end
		lastY = y
		lastVelocity = velocity
	end)
end

-- Snapshots: payouts and celebrations ------------------------------------------------

local function upgradeButton(id: string): GuiObject?
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local hud = playerGui and playerGui:FindFirstChild("Hud")
	local button = hud and hud:FindFirstChild(id, true)
	return if button and button:IsA("GuiObject") then button else nil
end

local function onSnapshot(snapshot: any, previous: any)
	if typeof(snapshot) ~= "table" or typeof(previous) ~= "table" then
		return
	end

	-- Upgrades bought: confetti out of the button and a cheer.
	local upgrades = snapshot.upgrades
	local before = previous.upgrades
	if typeof(upgrades) == "table" and typeof(before) == "table" then
		for id, level in upgrades do
			local old = before[id] or 0
			if typeof(level) == "number" and typeof(old) == "number" and level > old then
				local button = upgradeButton(tostring(id))
				if button then
					Effects.bump(button, 0.2)
					Effects.confettiFrom(button, 30)
				end
				Effects.celebrate("UPGRADE!")
			end
		end
	end

	-- New best height.
	local best = snapshot.bestHeight
	local oldBest = previous.bestHeight
	if
		typeof(best) == "number"
		and typeof(oldBest) == "number"
		and oldBest > 0
		and best >= oldBest + BEST_HEIGHT_MIN_GAIN
		and os.clock() - lastBestCheer > BEST_HEIGHT_COOLDOWN
	then
		lastBestCheer = os.clock()
		Effects.celebrate(`NEW BEST! {math.floor(best)}`)
	end

	if not fallbackMode then
		return
	end

	-- Older flow: Juice arrives when the pot is banked; the pot grows per bounce.
	local run = snapshot.run
	local oldRun = previous.run
	if typeof(run) ~= "table" or typeof(oldRun) ~= "table" then
		return
	end
	local pos = fruitPosition()
	if typeof(run.banks) == "number" and run.banks > (oldRun.banks or 0) then
		Effects.juice(pos, run.lastBank or 0, true)
	elseif typeof(run.pot) == "number" and run.pot > (oldRun.pot or 0) then
		local gained = math.floor(run.pot) - math.floor(oldRun.pot or 0)
		if gained >= 1 and pos then
			Effects.juice(pos, gained, false, false)
		end
	end
end

-- Lifecycle ---------------------------------------------------------------------------

function EffectsController.init()
	Effects.init()
	if not connectBounceSignals() then
		connectFallback()
	end
	ClientState.Changed:Connect(onSnapshot)
end

return EffectsController
