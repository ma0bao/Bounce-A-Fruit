--!strict
-- The bounce, server side (design doc "Core loop"). The fruit always hops on
-- its stand. A tap any time during a hop turns the next landing into a BOING
-- that pays Juice straight away; a tap in the Sweet Spot is a Perfect (2x),
-- Perfects build a combo and fill Sugar Rush, a full meter launches a Mega
-- Bounce, and its landing knocks the legs off for a few seconds (tap them for
-- a bonus). Nothing is ever lost.
--
-- Lockstep clock: when the client starts bouncing it tells us (StartBounce)
-- and both sides run the same hop chain from then on, using RunLogic.nextHop
-- and a shared seed for Super BOINGs. The server keeps its own copy of the
-- clock, accepts at most one tap per hop, checks Perfect claims against its
-- own landing time (with NETWORK_JITTER slack), and computes every payout.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local ShopLogic = require(ReplicatedStorage.Shared.Util.ShopLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local PlayerData = require(script.Parent.PlayerData)
local RateLimit = require(script.Parent.Parent.Util.RateLimit)

type Chain = {
	running: boolean,
	seed: number,
	state: RunLogic.HopState,
	launchedAt: number, -- server clock time the current hop launched
	tap: boolean?, -- tap queued for this hop's landing (true = Perfect)
	megaUntil: number,
	legWindowUntil: number,
	legsCatchable: number,
}

local TICK = 0.1
local MAX_CATCHUP_HOPS = 200 -- a player idle for a long time just restarts

local rng = Random.new()
local chains: { [Player]: Chain } = {}
local leaderValues: { [Player]: { juice: IntValue, best: IntValue } } = {}

local stateRemote: RemoteEvent

local FruitRun = {}

-- Helpers ---------------------------------------------------------------------

local function newChain(now: number, running: boolean): Chain
	return {
		running = running,
		seed = rng:NextInteger(1, 2 ^ 30),
		state = { hop = 0, height = Config.IDLE_HOP_HEIGHT, mega = false, combo = 0, sugar = 0 },
		launchedAt = now,
		tap = nil,
		megaUntil = 0,
		legWindowUntil = 0,
		legsCatchable = 0,
	}
end

local function sendState(player: Player)
	local profile = PlayerData.get(player)
	local chain = chains[player]
	if not profile or not chain then
		return
	end
	local now = os.clock()
	local snapshot: Types.StateSnapshot = {
		juice = profile.juice,
		upgrades = table.clone(profile.upgrades),
		bestHeight = profile.bestHeight,
		tutorialDone = profile.tutorialDone,
		equippedFruit = profile.equippedFruit,
		ownedFruits = table.clone(profile.ownedFruits),
		ripeness = table.clone(profile.ripeness),
		fruitBounces = table.clone(profile.fruitBounces),
		bounce = {
			running = chain.running,
			seed = chain.seed,
			hop = chain.state.hop,
			height = chain.state.height,
			combo = chain.state.combo,
			sugar = chain.state.sugar,
			megaLeft = math.max(0, chain.megaUntil - now),
			legsCatchable = if now < chain.legWindowUntil then chain.legsCatchable else 0,
		},
	}
	stateRemote:FireClient(player, snapshot)

	local values = leaderValues[player]
	if values then
		-- Display only. Nothing ever reads these back.
		values.juice.Value = math.min(math.floor(profile.juice), 2 ^ 53)
		values.best.Value = math.floor(profile.bestHeight)
	end
end

local function pay(profile: Types.PlayerProfile, amount: number)
	profile.juice += amount
	profile.totalJuiced += amount
end

-- Run every hop whose landing (plus squash and jitter slack) is in the past.
-- Returns true if anything was paid or changed that the client should hear.
-- Finalizes every hop whose launch has passed. `slack` is how long past each
-- launch we wait for a late tap (NETWORK_JITTER unless told otherwise).
local function advance(
	profile: Types.PlayerProfile,
	chain: Chain,
	now: number,
	slack: number?
): boolean
	if not chain.running then
		return false
	end
	local changed = false
	local fruit = RunLogic.fruitStats(profile)
	local fruitId = ShopLogic.fruitStats(profile).id
	local legLevel = RunLogic.level(profile.upgrades, "LegMaterial")
	local superLevel = RunLogic.level(profile.upgrades, "CritChance")
	for _ = 1, MAX_CATCHUP_HOPS do
		local state = chain.state
		local hopTime = RunLogic.hopTime(state.height, state.mega)
		if now <= chain.launchedAt + hopTime + (slack or Config.NETWORK_JITTER) then
			return changed
		end
		local landedMega = state.mega
		local nextLaunch = chain.launchedAt + hopTime
		local outcome = RunLogic.nextHop(
			state,
			chain.tap,
			chain.seed,
			legLevel,
			superLevel,
			fruit,
			nextLaunch < chain.megaUntil
		)
		chain.tap = nil
		chain.launchedAt = nextLaunch
		-- Bounce mastery: every fruit counts its own hops (Shiny, Golden, Rainbow).
		profile.fruitBounces[fruitId] = (profile.fruitBounces[fruitId] or 0) + 1

		if landedMega then
			-- The Mega Bounce just landed: legs fly off and can be tapped.
			chain.legWindowUntil = nextLaunch + Config.LEG_CATCH_WINDOW
			chain.legsCatchable = RunLogic.sockets(RunLogic.level(profile.upgrades, "Sockets"))
			changed = true
		end
		if outcome.mega then
			chain.megaUntil = nextLaunch
				+ RunLogic.flightTime(outcome.height, true)
				+ Config.MEGA_DURATION
		end
		if outcome.kind == "boing" then
			pay(profile, outcome.juice)
			profile.bestHeight = math.max(profile.bestHeight, outcome.height)
			changed = true
		end
	end
	-- Fell far behind (e.g. a long pause): restart cleanly.
	chain.launchedAt = now
	chain.tap = nil
	return true
end

-- A bounce can only start at a station.
local function isAtTable(player: Player): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	local range = Config.TABLE_USE_RANGE + 6
	for _, pad in CollectionService:GetTagged(Config.TABLE_TAG) do
		if pad:IsA("BasePart") then
			local flat = (pad.Position - root.Position) * Vector3.new(1, 0, 1)
			if flat.Magnitude <= range then
				return true
			end
		end
	end
	return false
end

-- Remote handlers (validate first, then mutate) --------------------------------

local function onStartBounce(player: Player)
	if not RateLimit.allow(player, "StartBounce", 1, 3) then
		return
	end
	local profile = PlayerData.get(player)
	local chain = chains[player]
	if not profile or not chain then
		return
	end
	local now = os.clock()
	advance(profile, chain, now) -- bank anything owed before restarting
	if not isAtTable(player) then
		chain.running = false
		sendState(player)
		return
	end
	local fresh = newChain(now, true)
	-- The seed is kept, so a client that restarts before it hears back from us
	-- still rolls the same Super BOINGs. (It already knows the seed anyway.)
	fresh.seed = chain.seed
	-- Progress carries over a restart: combo, Sugar Rush and an active rush.
	fresh.state.combo = chain.state.combo
	fresh.state.sugar = chain.state.sugar
	fresh.megaUntil = chain.megaUntil
	chains[player] = fresh
	sendState(player)
end

local function onTap(player: Player, perfect: unknown, hop: unknown)
	if not RateLimit.allow(player, "Tap", 12, 6) then
		return
	end
	if typeof(perfect) ~= "boolean" or typeof(hop) ~= "number" or hop ~= hop then
		return
	end
	local profile = PlayerData.get(player)
	local chain = chains[player]
	if not profile or not chain or not chain.running then
		return
	end
	local now = os.clock()
	local changed = advance(profile, chain, now)
	-- The tap names the hop it is for. If the client has already launched the
	-- next hop but we are still holding the last one open for late taps, close
	-- it now, as long as it has landed on our clock, so the tap lands on the
	-- right hop.
	if hop == chain.state.hop + 1 then
		changed = advance(profile, chain, now, -Config.DWELL) or changed
	end
	if changed then
		sendState(player)
	end
	if hop ~= chain.state.hop or chain.tap ~= nil then
		return -- for a hop that's gone or not started, or a second tap
	end
	-- Accept the client's Perfect only if our own clock agrees (with slack).
	local landing = chain.launchedAt + RunLogic.flightTime(chain.state.height, chain.state.mega)
	local fruit = RunLogic.fruitStats(profile)
	local sweet = RunLogic.sweetSpot(RunLogic.level(profile.upgrades, "SweetSpot"), fruit)
	chain.tap = perfect and RunLogic.isPerfectTap(now - landing, sweet, Config.NETWORK_JITTER)
end

local function onCatchLeg(player: Player)
	if not RateLimit.allow(player, "CatchLeg", 10, 8) then
		return
	end
	local profile = PlayerData.get(player)
	local chain = chains[player]
	if not profile or not chain then
		return
	end
	local now = os.clock()
	advance(profile, chain, now)
	if now > chain.legWindowUntil + Config.NETWORK_JITTER or chain.legsCatchable <= 0 then
		return
	end
	chain.legsCatchable -= 1
	pay(profile, Config.LEG_CATCH_BONUS * RunLogic.fruitStats(profile).value)
	sendState(player)
end

-- Lifecycle -------------------------------------------------------------------

local function onProfileLoaded(player: Player, _profile: Types.PlayerProfile)
	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	local juice = Instance.new("IntValue")
	juice.Name = "Juice"
	juice.Parent = leaderstats
	local best = Instance.new("IntValue")
	best.Name = "Best Bounce"
	best.Parent = leaderstats
	leaderstats.Parent = player
	leaderValues[player] = { juice = juice, best = best }

	chains[player] = newChain(os.clock(), false)
	sendState(player)
end

-- Public API (also used by DevCheats) -----------------------------------------

function FruitRun.sendState(player: Player)
	sendState(player)
end

-- Settle the bounce with the current stats. FruitStand calls this before any
-- purchase or equip changes them, so client and server switch together.
function FruitRun.settle(player: Player)
	local profile = PlayerData.get(player)
	local chain = chains[player]
	if profile and chain then
		advance(profile, chain, os.clock())
	end
end

function FruitRun.grantJuice(player: Player, amount: number)
	local profile = PlayerData.get(player)
	if profile then
		profile.juice = math.max(0, profile.juice + amount)
		sendState(player)
	end
end

function FruitRun.setAllUpgrades(player: Player, toMax: boolean)
	local profile = PlayerData.get(player)
	if not profile then
		return
	end
	for id, def in Config.UPGRADES :: any do
		profile.upgrades[id] = if toMax then def.maxLevel else nil
	end
	sendState(player)
end

function FruitRun.fillSugar(player: Player)
	local chain = chains[player]
	if chain then
		chain.state.sugar = 1 - Config.SUGAR_PER_PERFECT
		sendState(player)
	end
end

function FruitRun.init()
	stateRemote = Net.event("StateSnapshot")
	Net.event("StartBounce").OnServerEvent:Connect(onStartBounce)
	Net.event("Tap").OnServerEvent:Connect(onTap)
	Net.event("CatchLeg").OnServerEvent:Connect(onCatchLeg)
	PlayerData.ProfileLoaded:Connect(onProfileLoaded)
end

function FruitRun.start()
	Players.PlayerRemoving:Connect(function(player)
		chains[player] = nil
		leaderValues[player] = nil
	end)

	-- Pay out hops for everyone, tapping or not.
	while true do
		task.wait(TICK)
		local now = os.clock()
		for player, chain in chains do
			local profile = PlayerData.get(player)
			if profile and advance(profile, chain, now) then
				sendState(player)
			end
		end
	end
end

return FruitRun
