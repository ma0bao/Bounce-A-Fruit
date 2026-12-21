--!strict
-- Pure bounce and economy math, shared so client and server agree hop by hop.
-- The server's result is the only one that counts.

local Config = require(script.Parent.Parent.Config)
local Types = require(script.Parent.Parent.Types)
local ShopLogic = require(script.Parent.ShopLogic)

local RunLogic = {}

function RunLogic.level(upgrades: Types.UpgradeLevels, id: Types.UpgradeId): number
	return upgrades[id] or 0
end

-- Fruit ------------------------------------------------------------------------------

-- Stats of the equipped fruit (Fruits catalog x Ripeness x mastery), via ShopLogic.
-- `source` is a profile (server) or a snapshot (client).
function RunLogic.fruitStats(source: any): Types.FruitStats
	local stats = ShopLogic.fruitStats(ShopLogic.stateOf(source))
	return {
		value = stats.value,
		heightMult = stats.heightMult,
		critBonus = stats.critBonus,
		sweetSpotMult = stats.sweetSpotMult,
	}
end

-- Upgrades ---------------------------------------------------------------------------

function RunLogic.legMaterial(level: number)
	local materials = Config.LEG_MATERIALS
	return materials[math.clamp(level + 1, 1, #materials)]
end

function RunLogic.sockets(level: number): number
	local counts = Config.SOCKET_COUNTS
	return counts[math.clamp(level + 1, 1, #counts)]
end

function RunLogic.superChance(level: number, fruit: Types.FruitStats): number
	return Config.BASE_SUPER_CHANCE + level * Config.SUPER_CHANCE_PER_LEVEL + fruit.critBonus
end

function RunLogic.sweetSpot(level: number, fruit: Types.FruitStats): number
	return (Config.SWEET_SPOT + level * Config.SWEET_SPOT_PER_LEVEL) * fruit.sweetSpotMult
end

-- Cost of the next level, or nil when maxed or unknown.
function RunLogic.upgradeCost(id: string, currentLevel: number): number?
	local def = (Config.UPGRADES :: any)[id]
	if not def or currentLevel >= def.maxLevel then
		return nil
	end
	return math.floor(def.baseCost * def.growth ^ currentLevel)
end

-- Hops -------------------------------------------------------------------------------

function RunLogic.gravity(mega: boolean): number
	return Config.GRAVITY * (if mega then Config.MEGA_GRAVITY_SCALE else 1)
end

function RunLogic.launchVelocity(height: number, mega: boolean): number
	return math.sqrt(2 * RunLogic.gravity(mega) * height)
end

-- Seconds from launch to landing.
function RunLogic.flightTime(height: number, mega: boolean): number
	return 2 * RunLogic.launchVelocity(height, mega) / RunLogic.gravity(mega)
end

-- Seconds from one launch to the next (flight plus the squash on the pad).
function RunLogic.hopTime(height: number, mega: boolean): number
	return RunLogic.flightTime(height, mega) + Config.DWELL
end

-- Super BOING for hop `hop`, from the shared seed. Same answer on both sides.
function RunLogic.isSuper(seed: number, hop: number, chance: number): boolean
	return Random.new(seed * 7919 + hop):NextNumber() < chance
end

function RunLogic.comboMultiplier(combo: number): number
	return 1 + math.min(combo, Config.COMBO_CAP) * Config.COMBO_STEP
end

function RunLogic.boingHeight(
	legMaterialLevel: number,
	fruit: Types.FruitStats,
	super: boolean,
	mega: boolean
): number
	local height = RunLogic.legMaterial(legMaterialLevel).boingHeight * fruit.heightMult
	if super then
		height *= Config.SUPER_HEIGHT
	end
	if mega then
		height *= Config.MEGA_HEIGHT
	end
	return math.min(height, Config.MAX_BOUNCE_HEIGHT)
end

-- Juice for one BOING: height x fruit value x combo x Perfect x Super x Mega rush.
function RunLogic.boingJuice(
	height: number,
	fruit: Types.FruitStats,
	combo: number,
	perfect: boolean,
	super: boolean,
	rush: boolean
): number
	return height
		* fruit.value
		* RunLogic.comboMultiplier(combo)
		* (if perfect then Config.PERFECT_MULTIPLIER else 1)
		* (if super then Config.SUPER_MULTIPLIER else 1)
		* (if rush then Config.MEGA_JUICE_MULTIPLIER else 1)
end

-- Is a tap at `fromLanding` seconds (negative = before landing) a Perfect?
-- `slack` widens the window (the server passes NETWORK_JITTER; the client 0).
function RunLogic.isPerfectTap(fromLanding: number, sweet: number, slack: number): boolean
	return fromLanding >= -(sweet + slack) and fromLanding <= Config.DWELL + slack
end

export type HopState = {
	hop: number,
	height: number,
	mega: boolean, -- this hop is the Mega Bounce (slow float)
	combo: number,
	sugar: number,
}

export type HopOutcome = {
	kind: Types.HopKind,
	perfect: boolean,
	super: boolean,
	mega: boolean, -- the new hop is a Mega Bounce
	height: number,
	juice: number,
}

-- Decide the next hop after a landing. Both sides run this with the same
-- inputs, so they agree without waiting for each other.
--   state: the hop that just landed (mutated into the next one)
--   tap: nil (no tap), or whether the tap was Perfect
--   rush: a Mega rush is running at launch time
function RunLogic.nextHop(
	state: HopState,
	tap: boolean?,
	seed: number,
	legMaterialLevel: number,
	superLevel: number,
	fruit: Types.FruitStats,
	rush: boolean
): HopOutcome
	state.hop += 1
	if tap == nil then
		state.combo = 0
		state.height = Config.IDLE_HOP_HEIGHT
		state.mega = false
		return {
			kind = "idle",
			perfect = false,
			super = false,
			mega = false,
			height = state.height,
			juice = 0,
		}
	end

	local perfect = tap
	state.combo = if perfect then state.combo + 1 else 0
	if perfect then
		state.sugar = math.min(1, state.sugar + Config.SUGAR_PER_PERFECT)
	end
	local mega = state.sugar >= 1 - 1e-6
	if mega then
		state.sugar = 0
	end
	local super = RunLogic.isSuper(seed, state.hop, RunLogic.superChance(superLevel, fruit))
	local height = RunLogic.boingHeight(legMaterialLevel, fruit, super, mega)
	state.height = height
	state.mega = mega
	local juice = RunLogic.boingJuice(height, fruit, state.combo, perfect, super, rush or mega)
	return {
		kind = "boing",
		perfect = perfect,
		super = super,
		mega = mega,
		height = height,
		juice = juice,
	}
end

return table.freeze(RunLogic)
