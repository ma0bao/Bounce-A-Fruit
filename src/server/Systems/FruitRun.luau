--!strict
-- The core loop, server side: one run per player.
--   tap  -> launch the fruit off the fork bed, or bounce it as it lands
--   tap the fruit in the air -> throw a fork; it sticks (up to the Quiver size)
--   miss a landing -> the fruit drops and loses half its forks
--   Juice It -> pay bounces x forks x fork value x fruit value, start a new run
-- Also owns Juice spending (upgrades) and the state snapshot sent to clients.
--
-- Trust model: the client simulates the fruit and reports taps. The server
-- keeps its own clock for every run and only accepts a bounce near the moment
-- its own copy of the fruit lands (with NETWORK_JITTER slack), only accepts a
-- fork while its copy is airborne, and computes every payout and price itself.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local RateLimit = require(script.Parent.Parent.Util.RateLimit)

type Run = {
	phase: Types.RunPhase,
	launchedAt: number, -- os.clock() of the last accepted launch or bounce
	flight: number, -- flight time fixed at that launch
	bouncePoints: number,
	forks: number,
	golden: boolean,
	combo: number,
	streak: number, -- bounces since the last launch from rest
	crits: number,
	drops: number,
	lastStabAt: number,
}

local DROP_CHECK_INTERVAL = 0.1

local rng = Random.new()
local runs: { [Player]: Run } = {}
local juiceValues: { [Player]: IntValue } = {}

local stateRemote: RemoteEvent

local FruitRun = {}

-- Helpers ---------------------------------------------------------------------

local function newRun(): Run
	return {
		phase = "resting",
		launchedAt = 0,
		flight = 0,
		bouncePoints = 0,
		forks = 0,
		golden = rng:NextNumber() < Config.GOLDEN_CHANCE,
		combo = 0,
		streak = 0,
		crits = 0,
		drops = 0,
		lastStabAt = 0,
	}
end

local function forkColor(profile: Types.PlayerProfile): Color3
	local materials = Config.FORK_MATERIALS
	local level = RunLogic.level(profile.upgrades, "ForkMaterial")
	return materials[math.clamp(level + 1, 1, #materials)].color
end

local function render(player: Player, profile: Types.PlayerProfile, run: Run)
	Plots.setForks(player, run.forks, forkColor(profile))
	Plots.setGolden(player, run.golden)
end

local function sendState(player: Player)
	local profile = PlayerData.get(player)
	local run = runs[player]
	if not profile or not run then
		return
	end
	local snapshot: Types.StateSnapshot = {
		juice = profile.juice,
		upgrades = table.clone(profile.upgrades),
		run = {
			phase = run.phase,
			bouncePoints = run.bouncePoints,
			forks = run.forks,
			golden = run.golden,
			combo = run.combo,
			streak = run.streak,
			crits = run.crits,
			drops = run.drops,
		},
		plotName = Plots.getPlotName(player),
	}
	stateRemote:FireClient(player, snapshot)

	local juiceValue = juiceValues[player]
	if juiceValue then
		-- Display only. Nothing ever reads this back.
		juiceValue.Value = math.min(profile.juice, 2 ^ 53)
	end
end

-- If the server's copy of the fruit has already fallen, apply the drop.
-- Returns true if a drop happened.
local function resolveDrop(
	player: Player,
	profile: Types.PlayerProfile,
	run: Run,
	now: number
): boolean
	if run.phase ~= "airborne" then
		return false
	end
	if now - run.launchedAt <= RunLogic.dropTime(run.flight, Config.NETWORK_JITTER) then
		return false
	end
	run.phase = "resting"
	run.combo = 0
	run.streak = 0
	run.forks = math.floor(run.forks * Config.DROP_KEEP_FRACTION)
	run.drops += 1
	render(player, profile, run)
	return true
end

local function launch(profile: Types.PlayerProfile, run: Run, now: number)
	run.phase = "airborne"
	run.launchedAt = now
	run.flight = RunLogic.flightTime(RunLogic.level(profile.upgrades, "Springiness"), run.forks)
end

-- Remote handlers (validate first, then mutate) --------------------------------

local function onBounce(player: Player, perfect: unknown)
	if not RateLimit.allow(player, "Bounce", 6, 3) then
		return
	end
	if typeof(perfect) ~= "boolean" then
		return
	end
	local profile = PlayerData.get(player)
	local run = runs[player]
	if not profile or not run then
		return
	end

	local now = os.clock()
	if resolveDrop(player, profile, run, now) then
		-- This tap was a late bounce; the fruit already fell. Tell the client.
		sendState(player)
		return
	end

	if run.phase == "resting" then
		launch(profile, run, now)
		sendState(player)
		return
	end

	local result = RunLogic.classifyTap(now - run.launchedAt, run.flight, Config.NETWORK_JITTER)
	if result == "early" or result == "late" then
		return
	end
	-- The client says whether it saw a perfect tap; we accept that claim only
	-- if our own timing (with jitter slack) also calls it perfect.
	local isPerfect = perfect and result == "perfect"
	run.combo = if isPerfect then run.combo + 1 else 0
	local crit = rng:NextNumber()
		< RunLogic.critChance(RunLogic.level(profile.upgrades, "CritChance"))
	if crit then
		run.crits += 1
	end
	run.bouncePoints += RunLogic.bouncePoints(isPerfect, run.combo, crit)

	run.streak += 1
	if table.find(Config.STREAK_BONUS_FORKS_AT, run.streak) then
		local quiver = RunLogic.quiverSize(RunLogic.level(profile.upgrades, "Quiver"))
		if run.forks < quiver then
			run.forks += 1
			render(player, profile, run)
		end
	end
	launch(profile, run, now)
	sendState(player)
end

local function onStab(player: Player)
	if not RateLimit.allow(player, "Stab", 8, 3) then
		return
	end
	local profile = PlayerData.get(player)
	local run = runs[player]
	if not profile or not run then
		return
	end

	local now = os.clock()
	if resolveDrop(player, profile, run, now) then
		sendState(player)
		return
	end
	if run.phase ~= "airborne" then
		return
	end
	if now - run.lastStabAt < Config.STAB_COOLDOWN * 0.8 then
		return
	end
	if run.forks >= RunLogic.quiverSize(RunLogic.level(profile.upgrades, "Quiver")) then
		return
	end

	run.forks += 1
	run.lastStabAt = now
	render(player, profile, run)
	sendState(player)
end

local function onJuiceIt(player: Player)
	if not RateLimit.allow(player, "JuiceIt", 2, 2) then
		return
	end
	local profile = PlayerData.get(player)
	local run = runs[player]
	if not profile or not run then
		return
	end

	resolveDrop(player, profile, run, os.clock())
	if run.bouncePoints == 0 and run.forks == 0 then
		-- Nothing to juice. Also stops rerolling for a golden fruit for free.
		return
	end

	local payout = RunLogic.payout(
		run.bouncePoints,
		run.forks,
		RunLogic.level(profile.upgrades, "ForkMaterial"),
		run.golden
	)
	profile.juice += payout
	profile.totalJuiced += payout
	profile.bestPayout = math.max(profile.bestPayout, payout)

	local fresh = newRun()
	runs[player] = fresh
	render(player, profile, fresh)
	sendState(player)
end

local function onBuyUpgrade(player: Player, id: unknown)
	if not RateLimit.allow(player, "BuyUpgrade", 4, 4) then
		return
	end
	if typeof(id) ~= "string" or #id > 32 then
		return
	end
	if (Config.UPGRADES :: any)[id] == nil then
		return
	end
	local profile = PlayerData.get(player)
	if not profile then
		return
	end

	local level = profile.upgrades[id] or 0
	local cost = RunLogic.upgradeCost(id, level)
	if cost == nil or profile.juice < cost then
		sendState(player) -- resync a client that thought it could afford it
		return
	end

	profile.juice -= cost
	profile.upgrades[id] = level + 1
	sendState(player)
end

-- Lifecycle -------------------------------------------------------------------

local function onProfileLoaded(player: Player, profile: Types.PlayerProfile)
	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	local juiceValue = Instance.new("IntValue")
	juiceValue.Name = "Juice"
	juiceValue.Parent = leaderstats
	leaderstats.Parent = player
	juiceValues[player] = juiceValue

	Plots.assign(player)
	local run = newRun()
	runs[player] = run
	render(player, profile, run)
	sendState(player)
end

-- Public API (also used by DevCheats) -----------------------------------------

function FruitRun.sendState(player: Player)
	sendState(player)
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

function FruitRun.init()
	stateRemote = Net.event("StateSnapshot")
	Net.event("Bounce").OnServerEvent:Connect(onBounce)
	Net.event("Stab").OnServerEvent:Connect(onStab)
	Net.event("JuiceIt").OnServerEvent:Connect(onJuiceIt)
	Net.event("BuyUpgrade").OnServerEvent:Connect(onBuyUpgrade)
	PlayerData.ProfileLoaded:Connect(onProfileLoaded)
end

function FruitRun.start()
	Players.PlayerRemoving:Connect(function(player)
		runs[player] = nil
		juiceValues[player] = nil
	end)

	-- Catch drops for players who simply stop tapping.
	while true do
		task.wait(DROP_CHECK_INTERVAL)
		local now = os.clock()
		for player, run in runs do
			local profile = PlayerData.get(player)
			if profile and resolveDrop(player, profile, run, now) then
				sendState(player)
			end
		end
	end
end

return FruitRun
