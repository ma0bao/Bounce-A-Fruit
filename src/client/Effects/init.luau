--!strict
-- Effects: the juice layer. Sounds, particles, floating numbers, coins that
-- fly to the counter, confetti and a gentle shake, one call per game moment.
-- Rendering only: nothing here changes game state, and every call is safe to
-- make at any time (missing positions or parts just skip the world part).
--
-- Moments follow the "Effects" table in the design doc:
--   Effects.bounce(pos, height)        every landing on the stand
--   Effects.slam(pos, charge)          first BOING from rest
--   Effects.good(pos)                  a Good tap
--   Effects.perfect(pos, streak)       a Perfect tap; streak = Perfects in a row
--   Effects.superBoing(pos)            Super BOING (crit)
--   Effects.sugarRush(fill)            Sugar Rush meter moved (0..1)
--   Effects.megaBounce(pos, duration)  Mega Bounce starts
--   Effects.legPopped(leg)             a leg flew off (a part or a CFrame)
--   Effects.legCaught(pos, amount)     a flying leg was tapped
--   Effects.juice(pos, amount)         Juice paid out: +number and coins to the counter
--   Effects.whoops(pos)                a miss or settle; never a penalty, just a soft puff
--   Effects.celebrate(text, pos?)      new fruit, tier, upgrade, best height
--   Effects.rebirth()                  rebirth
--   Effects.shake(amount)              gentle camera shake, 0..1

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Format = require(ReplicatedStorage.Shared.Util.Format)

local ScreenLayer = require(script.ScreenLayer)
local Sfx = require(script.Sfx)
local Shake = require(script.Shake)
local WorldFx = require(script.WorldFx)

local GOLD = Color3.fromRGB(255, 205, 50)
local WHITE = Color3.new(1, 1, 1)
local PERFECT_GREEN = Color3.fromRGB(90, 255, 130)
local JUICE_COLOR = Color3.fromRGB(255, 220, 70)
local PINK = Color3.fromRGB(255, 120, 200)
local DEFAULT_FRUIT_COLOR = Color3.fromRGB(214, 40, 40)

local STREAK_WORDS = { "Nice!", "Great!", "Awesome!", "Amazing!", "INCREDIBLE!", "LEGENDARY!" }

local Effects = {}

-- Player-facing toggles (wire to a settings menu later).
Effects.settings = {
	shake = true,
	flash = true,
	sound = true,
}

local fruitPart: BasePart? = nil
local lastSugarStep = 0
local lastJuiceSound = 0
local juiceNotes = 0

-- Setup -----------------------------------------------------------------------------

local function applySettings()
	Shake.enabled = Effects.settings.shake
	ScreenLayer.flashEnabled = Effects.settings.flash
	Sfx.enabled = Effects.settings.sound
end

function Effects.setSettings(settings: { shake: boolean?, flash: boolean?, sound: boolean? })
	if settings.shake ~= nil then
		Effects.settings.shake = settings.shake
	end
	if settings.flash ~= nil then
		Effects.settings.flash = settings.flash
	end
	if settings.sound ~= nil then
		Effects.settings.sound = settings.sound
	end
	applySettings()
end

-- The fruit part effects follow (trail, default positions, juice colour).
function Effects.setFruit(part: BasePart?)
	fruitPart = part
end

-- Where coins fly to. Defaults to the HUD's "Juice" label.
function Effects.setCoinTarget(target: GuiObject?)
	ScreenLayer.setCoinTarget(target)
end

local cachedFruit: BasePart? = nil

-- The fruit, only while it's in the world (it's unparented away from a table).
local function findFruit(): BasePart?
	if fruitPart then
		return if fruitPart:IsDescendantOf(workspace) then fruitPart else nil
	end
	if cachedFruit and cachedFruit:IsDescendantOf(workspace) then
		return cachedFruit
	end
	local model = workspace:FindFirstChild("MyBouncer")
	if model and model:IsA("Model") then
		local primary = model.PrimaryPart or model:FindFirstChild("Body")
		if primary and primary:IsA("BasePart") then
			cachedFruit = primary
			return primary
		end
	end
	return nil
end

function Effects.getFruit(): BasePart?
	return findFruit()
end

local function fruitPosition(): Vector3?
	local part = findFruit()
	return if part then part.Position else nil
end

local function juiceColor(): Color3
	local part = findFruit()
	return if part then part.Color else DEFAULT_FRUIT_COLOR
end

local function at(position: Vector3?): Vector3?
	return position or fruitPosition()
end

function Effects.shake(amount: number)
	Shake.add(amount)
end

function Effects.sound(name: Sfx.SoundName, pitch: number?, volume: number?)
	Sfx.play(name, pitch, volume)
end

-- Moments ---------------------------------------------------------------------------

-- Every landing on the stand: juice droplets, a little puff, a boing whose
-- pitch rises with height.
-- quiet is for the fruit's own idle hops: fewer drops, a soft boing.
function Effects.bounce(position: Vector3?, height: number?, quiet: boolean?)
	local pos = at(position)
	local h = height or 8
	local pitch = 0.85 + math.clamp(h / 60, 0, 1) * 0.7
	Sfx.play("boing", pitch, if quiet then 0.25 else 0.8)
	if pos then
		local base = pos - Vector3.new(0, 1, 0)
		if quiet then
			WorldFx.burst("droplets", base, 2, juiceColor())
			return
		end
		WorldFx.burst("droplets", base, 6 + math.clamp(h / 8, 0, 10), juiceColor())
		WorldFx.burst("puff", base - Vector3.new(0, 0.5, 0), 3)
	end
end

-- The first BOING from rest: a slam thump, a shockwave on the stand.
function Effects.slam(position: Vector3?, charge: number?)
	local pos = at(position)
	local c = math.clamp(charge or 0.5, 0, 1)
	Sfx.play("slam", 1.1 - c * 0.3)
	Sfx.play("whoosh", 0.9 + c * 0.4, 0.6)
	if pos then
		local base = pos - Vector3.new(0, 1.4, 0)
		WorldFx.ring(base, WHITE, 2, 6 + c * 4, 0.35)
		WorldFx.burst("puff", base, 4 + c * 6)
	end
	Shake.add(0.12 + c * 0.18)
end

-- A Good tap: small white ring and a soft pop.
function Effects.good(position: Vector3?)
	local pos = at(position)
	Sfx.play("pop", 1)
	if pos then
		WorldFx.ring(pos - Vector3.new(0, 1.2, 0), WHITE, 1.5, 6, 0.3)
		WorldFx.burst("sparkles", pos, 6)
	end
end

-- A Perfect: star burst, gold ring, a chime that climbs a note with each
-- Perfect in a row, and a cheer word and confetti every 5 in a row.
function Effects.perfect(position: Vector3?, streak: number?)
	local pos = at(position)
	local s = math.max(1, streak or 1)
	-- Major scale steps so the climb sounds musical: up to two octaves.
	local scale = { 0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17, 19, 21, 23, 24 }
	local semitone = scale[math.min(s, #scale)]
	Sfx.play("chime", 2 ^ (semitone / 12))
	if pos then
		WorldFx.ring(pos - Vector3.new(0, 1.2, 0), GOLD, 2, 9, 0.4)
		WorldFx.burst("stars", pos, 10 + math.min(s, 10))
		WorldFx.burst("confetti", pos, 10 + math.min(s, 20))
		local screen = ScreenLayer.worldToScreen(pos)
		if screen then
			ScreenLayer.confetti(8 + math.min(s * 2, 22), screen)
		end
	end
	Shake.add(0.08)
	if s >= 3 and s % 5 == 0 then
		local word = STREAK_WORDS[math.min(s // 5, #STREAK_WORDS)]
		if pos then
			WorldFx.floatText(
				pos + Vector3.new(0, 3, 0),
				`{s} IN A ROW! {word}`,
				PERFECT_GREEN,
				1.3
			)
		end
		ScreenLayer.cannons(60)
		Sfx.play("fanfare", 1 + math.min(s, 30) / 60, 0.6)
	end
end

-- Super BOING: confetti, a short gentle flash, a cartoon spring, a big word.
function Effects.superBoing(position: Vector3?)
	local pos = at(position)
	Sfx.play("spring", 1)
	Sfx.play("chime", 2, 0.8)
	ScreenLayer.flash(Color3.fromRGB(255, 245, 200), 0.6)
	Shake.add(0.45)
	if pos then
		WorldFx.ring(pos - Vector3.new(0, 1.2, 0), GOLD, 2, 14, 0.5)
		WorldFx.burst("stars", pos, 28, GOLD)
		WorldFx.burst("confetti", pos, 40)
		WorldFx.floatText(pos + Vector3.new(0, 3.5, 0), "SUPER BOING!", GOLD, 1.6)
	end
	local screen = if pos then ScreenLayer.worldToScreen(pos) else nil
	ScreenLayer.confetti(50, screen)
	ScreenLayer.cannons(40)
end

-- The Sugar Rush meter moved. Ticks a rising drumroll every 10% so filling it
-- sounds like it's building to something.
function Effects.sugarRush(fill: number)
	local step = math.floor(math.clamp(fill, 0, 1) * 10)
	if step > lastSugarStep and step > 0 then
		Sfx.play("drumroll", 0.8 + step * 0.08, 0.5 + step * 0.04)
	end
	lastSugarStep = step
end

-- Mega Bounce: whoosh, rainbow trail, coin rain, confetti, then a cheer.
function Effects.megaBounce(position: Vector3?, duration: number?)
	local pos = at(position)
	local length = duration or 5
	Sfx.play("whoosh", 0.8)
	Sfx.play("spring", 0.8)
	ScreenLayer.flash(Color3.fromRGB(255, 220, 255), 0.55)
	Shake.add(0.6)
	local part = findFruit()
	if part then
		WorldFx.trail(part, length)
	end
	if pos then
		WorldFx.ring(pos - Vector3.new(0, 1.2, 0), PINK, 3, 18, 0.6)
		WorldFx.burst("confetti", pos, 60)
		WorldFx.floatText(pos + Vector3.new(0, 4, 0), "MEGA BOUNCE!", PINK, 1.8)
	end
	ScreenLayer.cannons(90)
	ScreenLayer.confetti(60, nil)
	ScreenLayer.coinRain(length, 8)
	task.delay(0.7, function()
		Sfx.play("cheer", 1)
	end)
	lastSugarStep = 0
end

-- A leg flew off. Pass the flying leg part to give it a sparkle outline kids
-- can tap, or just its CFrame for a sparkle where it was.
function Effects.legPopped(leg: BasePart | CFrame, duration: number?)
	Sfx.play("clatter", 0.9 + math.random() * 0.3)
	Shake.add(0.1)
	if typeof(leg) == "CFrame" then
		WorldFx.sparkleAt(leg.Position, GOLD)
		WorldFx.floatText(leg.Position + Vector3.new(0, 1.5, 0), "POP!", WHITE, 0.9)
	else
		WorldFx.outline(leg, GOLD, duration or 4)
		WorldFx.burst("sparkles", leg.Position, 12)
		WorldFx.floatText(leg.Position + Vector3.new(0, 1.5, 0), "POP!", WHITE, 0.9)
	end
end

-- Forward declaration: legCaught pays out with juice().
local juice: (Vector3?, number, boolean?, boolean?) -> ()

-- A flying leg was tapped: a happy boop, sparkles, and its payout.
function Effects.legCaught(position: Vector3?, amount: number?)
	local pos = at(position)
	Sfx.play("boop", 1.2)
	if pos then
		WorldFx.burst("sparkles", pos, 18, GOLD)
		WorldFx.ring(pos, GOLD, 1, 5, 0.3)
	end
	if amount and amount > 0 then
		juice(pos, amount, true)
	end
end

-- Juice paid out: a floating +number, and coins that fly to the counter with
-- a tinkle as each one lands. Big payouts throw more coins. Pass false for
-- withCoins to show only the number.
juice = function(position: Vector3?, amount: number, big: boolean?, withCoins: boolean?)
	if amount <= 0 then
		return
	end
	local pos = at(position)
	local shown = Format.short(math.max(1, math.floor(amount)))
	local scale = 0.9 + math.clamp(math.log10(amount + 1) / 4, 0, 0.8) + (if big then 0.3 else 0)
	if pos then
		WorldFx.floatText(pos + Vector3.new(0, 2, 0), `+{shown}`, JUICE_COLOR, scale)
	end
	if withCoins == false then
		return
	end

	local coins = math.clamp(1 + math.floor(math.log10(amount + 1) * 2.5), 1, 14)
	if big then
		coins = math.min(coins + 4, 18)
	end
	if big and pos then
		WorldFx.burst("confetti", pos, 25)
	end
	local from = if pos then ScreenLayer.worldToScreen(pos) else nil
	if not from then
		local camera = workspace.CurrentCamera
		local size = if camera then camera.ViewportSize else Vector2.new(1280, 720)
		from = Vector2.new(size.X / 2, size.Y / 2)
	end

	-- Coin tinkles walk up a scale, then start over after a pause.
	local now = os.clock()
	if now - lastJuiceSound > 0.8 then
		juiceNotes = 0
	end
	lastJuiceSound = now
	ScreenLayer.coinsToCounter(from :: Vector2, coins, function(index: number, count: number)
		if index == 1 or index == count or index % 2 == 0 then
			juiceNotes = math.min(juiceNotes + 1, 12)
			Sfx.play("coin", 1 + juiceNotes * 0.04, 0.8)
		end
	end)
end
Effects.juice = juice

-- A miss or a settle. Nothing is lost in this game, so it's a soft, funny puff.
function Effects.whoops(position: Vector3?)
	local pos = at(position)
	Sfx.play("flop", 1.1, 0.6)
	if pos then
		WorldFx.burst("puff", pos - Vector3.new(0, 1, 0), 5)
	end
end

-- Celebrate something new: a fruit, a tier, an upgrade or a best height.
function Effects.celebrate(text: string?, position: Vector3?)
	local pos = at(position)
	Sfx.play("fanfare", 1)
	if text and pos then
		WorldFx.floatText(pos + Vector3.new(0, 3.5, 0), text, GOLD, 1.5)
	end
	if pos then
		WorldFx.burst("confetti", pos, 50)
	end
	ScreenLayer.cannons(70)
	ScreenLayer.confetti(40, nil)
end

-- Rebirth: the biggest party in the game.
function Effects.rebirth()
	Sfx.play("fanfare", 0.9)
	ScreenLayer.flash(Color3.fromRGB(255, 240, 180), 0.5)
	ScreenLayer.cannons(110)
	ScreenLayer.confetti(100, nil)
	Shake.add(0.5)
	local pos = fruitPosition()
	if pos then
		WorldFx.ring(pos - Vector3.new(0, 1.2, 0), GOLD, 2, 24, 0.9)
		WorldFx.burst("stars", pos, 40, GOLD)
		WorldFx.floatText(pos + Vector3.new(0, 4, 0), "REBIRTH!", GOLD, 2)
	end
	task.delay(0.6, function()
		Sfx.play("cheer", 1.05)
	end)
end

-- Bump a HUD element (a counter, a button) with a quick scale pop.
function Effects.bump(target: GuiObject, amount: number?)
	ScreenLayer.bump(target, amount)
end

-- Confetti from a GUI element, e.g. an upgrade button that was just bought.
function Effects.confettiFrom(target: GuiObject, count: number?)
	ScreenLayer.confetti(count or 25, ScreenLayer.centreOf(target))
end

-- Make sure sounds are ready before the first bounce.
function Effects.init()
	applySettings()
	Sfx.preload()
	-- Keep the coin target fresh when the player respawns (HUD persists, but be safe).
	Players.LocalPlayer.CharacterAdded:Connect(function()
		lastSugarStep = 0
	end)
end

return Effects
