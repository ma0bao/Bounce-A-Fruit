--!strict
-- Pure run and economy math, shared so the client can predict and display.
-- The server's result is the only one that counts.

local Config = require(script.Parent.Parent.Config)
local Types = require(script.Parent.Parent.Types)

local RunLogic = {}

function RunLogic.level(upgrades: Types.UpgradeLevels, id: Types.UpgradeId): number
	return upgrades[id] or 0
end

-- Upgrades ------------------------------------------------------------------------

function RunLogic.legMaterial(level: number)
	local materials = Config.LEG_MATERIALS
	return materials[math.clamp(level + 1, 1, #materials)]
end

function RunLogic.sockets(level: number): number
	local counts = Config.SOCKET_COUNTS
	return counts[math.clamp(level + 1, 1, #counts)]
end

function RunLogic.critChance(level: number): number
	return Config.BASE_CRIT_CHANCE + level * Config.CRIT_CHANCE_PER_LEVEL
end

-- Cost of the next level, or nil when maxed or unknown.
function RunLogic.upgradeCost(id: string, currentLevel: number): number?
	local def = (Config.UPGRADES :: any)[id]
	if not def or currentLevel >= def.maxLevel then
		return nil
	end
	return math.floor(def.baseCost * def.growth ^ currentLevel)
end

function RunLogic.repairCost(missingLegs: number): number
	return math.max(0, missingLegs) * Config.REPAIR_COST_PER_LEG
end

-- Slam and bounce ------------------------------------------------------------------

function RunLogic.chargeFromHold(heldSeconds: number): number
	return math.clamp(heldSeconds / Config.CHARGE_TIME, 0, 1)
end

function RunLogic.isOverload(charge: number): boolean
	return charge >= Config.RED_ZONE
end

-- Base height of a slam (and of every re-slam that follows it).
function RunLogic.slamHeight(charge: number, legMaterialLevel: number): number
	local maxHeight = RunLogic.legMaterial(legMaterialLevel).maxHeight
	local fraction = Config.MIN_CHARGE_HEIGHT
		+ (1 - Config.MIN_CHARGE_HEIGHT) * math.clamp(charge, 0, 1)
	local height = maxHeight * fraction
	if RunLogic.isOverload(charge) then
		height *= Config.OVERLOAD_HEIGHT_BONUS
	end
	return height
end

function RunLogic.isGoldenBounce(combo: number): boolean
	return table.find(Config.GOLDEN_BOUNCE_AT, combo) ~= nil
end

-- Height of one bounce after crit and Golden Bounce boosts.
function RunLogic.bounceHeight(baseHeight: number, crit: boolean, goldenBounce: boolean): number
	local height = baseHeight
	if crit then
		height *= Config.CRIT_HEIGHT_BONUS
	end
	if goldenBounce then
		height *= Config.GOLDEN_BOUNCE_HEIGHT
	end
	return math.min(height, Config.MAX_BOUNCE_HEIGHT)
end

function RunLogic.launchVelocity(height: number): number
	return math.sqrt(2 * Config.GRAVITY * height)
end

-- Seconds from a bounce until the fruit lands again.
function RunLogic.flightTime(height: number): number
	return 2 * RunLogic.launchVelocity(height) / Config.GRAVITY
end

function RunLogic.comboMultiplier(combo: number): number
	return 1 + math.min(combo, Config.COMBO_CAP) * Config.COMBO_STEP
end

-- Juice one bounce adds to the pot: height x fruit value x combo x boosts.
function RunLogic.bounceJuice(height: number, combo: number, crit: boolean, golden: boolean): number
	local fruit = Config.FRUIT_VALUE * (if golden then Config.GOLDEN_MULTIPLIER else 1)
	return height
		* fruit
		* RunLogic.comboMultiplier(combo)
		* (if crit then Config.CRIT_MULTIPLIER else 1)
end

-- Timing ----------------------------------------------------------------------------

function RunLogic.sweetSpot(sweetLevel: number, legs: number, sockets: number): number
	local legFactor = Config.SWEET_SPOT_MIN_LEG_FACTOR
		+ (1 - Config.SWEET_SPOT_MIN_LEG_FACTOR) * math.clamp(legs / math.max(sockets, 1), 0, 1)
	return (Config.SWEET_SPOT + sweetLevel * Config.SWEET_SPOT_PER_LEVEL) * legFactor
end

-- Classify a re-slam `elapsed` seconds after the last bounce.
-- `slack` widens every window (the server passes NETWORK_JITTER; the client 0).
function RunLogic.classifyTap(
	elapsed: number,
	flight: number,
	sweet: number,
	slack: number
): Types.TapResult
	local fromLanding = elapsed - flight
	if fromLanding < -(Config.EARLY_WINDOW + slack) then
		return "early"
	end
	if fromLanding > Config.LATE_WINDOW + slack then
		return "late"
	end
	if math.abs(fromLanding) <= sweet + slack then
		return "perfect"
	end
	return "good"
end

-- How long after the last bounce the fruit settles if nobody re-slams.
function RunLogic.settleTime(flight: number, slack: number): number
	return flight + Config.LATE_WINDOW + slack
end

-- Legs ------------------------------------------------------------------------------

export type Landing = "perfect" | "good" | "missed"

-- Chance that this landing pops a leg.
function RunLogic.popChance(
	landing: Landing,
	overload: boolean,
	crit: boolean,
	gripLevel: number
): number
	if crit then
		return 0 -- a crit landing never pops a leg
	end
	local chance = if landing == "perfect"
		then Config.POP_CHANCE_PERFECT
		elseif landing == "good" then Config.POP_CHANCE_GOOD
		else Config.POP_CHANCE_MISSED
	if overload then
		chance += Config.POP_CHANCE_OVERLOAD
	end
	return math.clamp(chance * (1 - gripLevel * Config.GRIP_PER_LEVEL), 0, 1)
end

return table.freeze(RunLogic)
