--!strict
-- The core loop, server side: one run per player (design doc "Core loop").
--   hold Slam  -> ChargeStart; release -> Slam: launch at a height set by the charge
--   tap as it lands -> Reslam: keep it bouncing; perfect re-slams build a combo
--   every landing can pop a leg; under MIN_LEGS the fruit flops (bank half the pot)
--   every bounce adds to the pot; Catch banks all of it
--   Repair refits popped legs between runs
-- Also owns Juice spending (upgrades) and the state snapshot sent to clients.
--
-- Trust model: the client animates the fruit and reports input. The server
-- times the charge itself (ChargeStart to Slam), keeps its own clock for each
-- bounce, accepts a re-slam only near the moment its copy of the fruit lands
-- (with NETWORK_JITTER slack), rolls crits and leg pops itself, and computes
-- every payout and price.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Net = require(ReplicatedStorage.Shared.Net)
local RunLogic = require(ReplicatedStorage.Shared.Util.RunLogic)
local Types = require(ReplicatedStorage.Shared.Types)
local PlayerData = require(script.Parent.PlayerData)
local RateLimit = require(script.Parent.Parent.Util.RateLimit)

type Run = {
	phase: Types.RunPhase,
	chargeStartedAt: number?, -- set while Slam is held (idle only)
	baseHeight: number, -- slam height; every re-slam bounces this high before boosts
	height: number, -- this bounce, after boosts
	launchedAt: number,
	flight: number,
	crit: boolean, -- this bounce is a crit (its landing can't pop a leg)
	goldenBounce: boolean,
	overloadPending: boolean, -- the next landing follows a red-zone slam
	pot: number,
	combo: number,
	bounces: number, -- counts up for the whole session, never resets
	golden: boolean,
	pops: number,
	lastBank: number,
	banks: number,
}

local SETTLE_CHECK_INTERVAL = 0.1
local MAX_CHARGE_HOLD = 10 -- seconds; a charge held longer is dropped

local rng = Random.new()
local runs: { [Player]: Run } = {}
local leaderValues: { [Player]: { juice: IntValue, best: IntValue } } = {}

local stateRemote: RemoteEvent

local FruitRun = {}

-- Helpers ---------------------------------------------------------------------

local function newRun(previous: Run?): Run
	return {
		phase = "idle",
		chargeStartedAt = nil,
		baseHeight = 0,
		height = 0,
		launchedAt = 0,
		flight = 0,
		crit = false,
		goldenBounce = false,
		overloadPending = false,
		pot = 0,
		combo = 0,
		golden = rng:NextNumber() < Config.GOLDEN_CHANCE,
		-- Counters the client watches for changes carry over between runs.
		bounces = if previous then previous.bounces else 0,
		pops = if previous then previous.pops else 0,
		lastBank = if previous then previous.lastBank else 0,
		banks = if previous then previous.banks else 0,
	}
end

local function sockets(profile: Types.PlayerProfile): number
	return RunLogic.sockets(RunLogic.level(profile.upgrades, "Sockets"))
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
		bestHeight = profile.bestHeight,
		tutorialDone = profile.tutorialDone,
		run = {
			phase = run.phase,
			legs = profile.legs,
			pot = run.pot,
			combo = run.combo,
			bounces = run.bounces,
			height = run.height,
			crit = run.crit,
			goldenBounce = run.goldenBounce,
			golden = run.golden,
			pops = run.pops,
			lastBank = run.lastBank,
			banks = run.banks,
		},
	}
	stateRemote:FireClient(player, snapshot)

	local values = leaderValues[player]
	if values then
		-- Display only. Nothing ever reads these back.
		values.juice.Value = math.min(profile.juice, 2 ^ 53)
		values.best.Value = math.floor(profile.bestHeight)
	end
end

local function bank(profile: Types.PlayerProfile, run: Run, amount: number)
	local juice = math.floor(amount)
	profile.juice += juice
	profile.totalJuiced += juice
	run.lastBank = juice
	run.banks += 1
end

-- A run starts only at a bounce table. Small slack for movement and lag.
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

-- Launch one bounce: roll the crit, apply boosts, add to the pot.
local function bounce(profile: Types.PlayerProfile, run: Run, now: number)
	local crit = rng:NextNumber()
		< RunLogic.critChance(RunLogic.level(profile.upgrades, "CritChance"))
	local goldenBounce = RunLogic.isGoldenBounce(run.combo)
	local height = RunLogic.bounceHeight(run.baseHeight, crit, goldenBounce)

	run.phase = "airborne"
	run.crit = crit
	run.goldenBounce = goldenBounce
	run.height = height
	run.launchedAt = now
	run.flight = RunLogic.flightTime(height)
	run.bounces += 1
	run.pot += RunLogic.bounceJuice(height, run.combo, crit, run.golden)
	profile.bestHeight = math.max(profile.bestHeight, height)
end

-- The fruit lands. Rolls for a popped leg; returns true if the fruit flopped.
local function land(profile: Types.PlayerProfile, run: Run, landing: RunLogic.Landing): boolean
	local chance = RunLogic.popChance(
		landing,
		run.overloadPending,
		run.crit,
		RunLogic.level(profile.upgrades, "Grip")
	)
	run.overloadPending = false
	if profile.legs > 0 and rng:NextNumber() < chance then
		profile.legs -= 1
		run.pops += 1
	end
	if profile.legs < Config.MIN_LEGS then
		bank(profile, run, run.pot * Config.FLOP_KEEP_FRACTION)
		run.pot = 0
		run.combo = 0
		run.phase = "flopped"
		return true
	end
	return false
end

-- If nobody re-slammed in time, the server's copy of the fruit settles on the
-- table: a hard landing, the combo resets, and the run waits for a new slam.
-- Returns true if anything changed.
local function resolveSettle(profile: Types.PlayerProfile, run: Run, now: number): boolean
	if run.phase ~= "airborne" then
		return false
	end
	if now - run.launchedAt <= RunLogic.settleTime(run.flight, Config.NETWORK_JITTER) then
		return false
	end
	run.combo = 0
	if not land(profile, run, "missed") then
		run.phase = "idle"
	end
	return true
end

-- Remote handlers (validate first, then mutate) --------------------------------

local function onChargeStart(player: Player)
	if not RateLimit.allow(player, "ChargeStart", 4, 4) then
		return
	end
	local profile = PlayerData.get(player)
	local run = runs[player]
	if not profile or not run then
		return
	end
	if resolveSettle(profile, run, os.clock()) then
		sendState(player)
	end
	if run.phase == "idle" and profile.legs >= Config.MIN_LEGS then
		run.chargeStartedAt = os.clock()
	end
end

local function onSlam(player: Player)
	if not RateLimit.allow(player, "Slam", 4, 4) then
		return
	end
	local profile = PlayerData.get(player)
	local run = runs[player]
	if not profile or not run then
		return
	end
	local startedAt = run.chargeStartedAt
	run.chargeStartedAt = nil
	local now = os.clock()
	if not startedAt or run.phase ~= "idle" or profile.legs < Config.MIN_LEGS then
		return
	end
	local held = now - startedAt
	if held > MAX_CHARGE_HOLD or not isAtTable(player) then
		sendState(player)
		return
	end

	-- The server times the hold itself; the client never says how charged it was.
	local charge = RunLogic.chargeFromHold(held)
	run.baseHeight = RunLogic.slamHeight(charge, RunLogic.level(profile.upgrades, "LegMaterial"))
	run.overloadPending = RunLogic.isOverload(charge)
	run.combo = 0
	bounce(profile, run, now)
	sendState(player)
end

local function onReslam(player: Player, perfect: unknown)
	if not RateLimit.allow(player, "Reslam", 6, 3) then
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
	if resolveSettle(profile, run, now) then
		-- Too late: the fruit already settled. Tell the client.
		sendState(player)
		return
	end
	if run.phase ~= "airborne" then
		return
	end

	local sweet = RunLogic.sweetSpot(
		RunLogic.level(profile.upgrades, "SweetSpot"),
		profile.legs,
		sockets(profile)
	)
	local result =
		RunLogic.classifyTap(now - run.launchedAt, run.flight, sweet, Config.NETWORK_JITTER)
	if result == "early" or result == "late" then
		return
	end
	-- The client says whether it saw a perfect tap; we accept that claim only
	-- if our own timing (with jitter slack) also calls it perfect.
	local isPerfect = perfect and result == "perfect"
	if land(profile, run, if isPerfect then "perfect" else "good") then
		sendState(player)
		return
	end
	run.combo = if isPerfect then run.combo + 1 else 0
	bounce(profile, run, now)
	sendState(player)
end

local function onCatch(player: Player)
	if not RateLimit.allow(player, "Catch", 2, 2) then
		return
	end
	local profile = PlayerData.get(player)
	local run = runs[player]
	if not profile or not run then
		return
	end
	resolveSettle(profile, run, os.clock())
	if run.phase == "flopped" or run.pot <= 0 then
		sendState(player)
		return
	end
	bank(profile, run, run.pot)
	runs[player] = newRun(run)
	sendState(player)
end

local function onRepair(player: Player)
	if not RateLimit.allow(player, "Repair", 2, 2) then
		return
	end
	local profile = PlayerData.get(player)
	local run = runs[player]
	if not profile or not run then
		return
	end
	resolveSettle(profile, run, os.clock())
	if run.phase == "airborne" then
		return
	end
	local missing = sockets(profile) - profile.legs
	if missing <= 0 then
		return
	end
	-- Pay what you can; a broke player still gets their legs back.
	profile.juice -= math.min(profile.juice, RunLogic.repairCost(missing))
	profile.legs = sockets(profile)
	if run.phase == "flopped" then
		runs[player] = newRun(run)
	end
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

	local socketsBefore = sockets(profile)
	profile.juice -= cost
	profile.upgrades[id] = level + 1
	-- New sockets come with legs in them.
	profile.legs += sockets(profile) - socketsBefore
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

	runs[player] = newRun(nil)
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
	profile.legs = sockets(profile)
	sendState(player)
end

function FruitRun.init()
	stateRemote = Net.event("StateSnapshot")
	Net.event("ChargeStart").OnServerEvent:Connect(onChargeStart)
	Net.event("Slam").OnServerEvent:Connect(onSlam)
	Net.event("Reslam").OnServerEvent:Connect(onReslam)
	Net.event("Catch").OnServerEvent:Connect(onCatch)
	Net.event("Repair").OnServerEvent:Connect(onRepair)
	Net.event("BuyUpgrade").OnServerEvent:Connect(onBuyUpgrade)
	PlayerData.ProfileLoaded:Connect(onProfileLoaded)
end

function FruitRun.start()
	Players.PlayerRemoving:Connect(function(player)
		runs[player] = nil
		leaderValues[player] = nil
	end)

	-- Settle fruit for players who simply stop tapping.
	while true do
		task.wait(SETTLE_CHECK_INTERVAL)
		local now = os.clock()
		for player, run in runs do
			local profile = PlayerData.get(player)
			if profile and resolveSettle(profile, run, now) then
				sendState(player)
			end
		end
	end
end

return FruitRun
