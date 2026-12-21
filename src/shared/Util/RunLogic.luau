--!strict
-- Pure run and economy math, shared so the client can predict and display.
-- The server's result is the only one that counts.

local Config = require(script.Parent.Parent.Config)
local Types = require(script.Parent.Parent.Types)

local RunLogic = {}

function RunLogic.level(upgrades: Types.UpgradeLevels, id: Types.UpgradeId): number
	return upgrades[id] or 0
end

function RunLogic.launchVelocity(springLevel: number): number
	return Config.BOUNCE_VELOCITY * (1 + springLevel * Config.SPRINGINESS_PER_LEVEL)
end

function RunLogic.gravity(forks: number): number
	return Config.GRAVITY * (1 + forks * Config.WEIGHT_PER_FORK)
end

-- Seconds from a bounce until the fruit lands on the forks again.
function RunLogic.flightTime(springLevel: number, forks: number): number
	return 2 * RunLogic.launchVelocity(springLevel) / RunLogic.gravity(forks)
end

function RunLogic.quiverSize(level: number): number
	local sizes = Config.QUIVER_SIZES
	return sizes[math.clamp(level + 1, 1, #sizes)]
end

function RunLogic.forkValue(materialLevel: number): number
	local materials = Config.FORK_MATERIALS
	return materials[math.clamp(materialLevel + 1, 1, #materials)].value
end

-- Juice paid by Juice It: bounces x forks x fork value x fruit value.
function RunLogic.payout(
	bouncePoints: number,
	forks: number,
	materialLevel: number,
	golden: boolean
): number
	local fruit = Config.FRUIT_VALUE * (if golden then Config.GOLDEN_MULTIPLIER else 1)
	return math.floor(bouncePoints * forks * RunLogic.forkValue(materialLevel) * fruit)
end

-- Multiplier on bounce points from a streak of `combo` perfect bounces.
function RunLogic.comboMultiplier(combo: number): number
	return 1 + math.min(combo, Config.COMBO_CAP) * Config.COMBO_STEP
end

function RunLogic.critChance(critLevel: number): number
	return Config.BASE_CRIT_CHANCE + critLevel * Config.CRIT_CHANCE_PER_LEVEL
end

-- Points for one accepted bounce. `combo` is the streak including this bounce.
function RunLogic.bouncePoints(perfect: boolean, combo: number, crit: boolean): number
	local base = if perfect then Config.PERFECT_POINTS else Config.NORMAL_POINTS
	return base * RunLogic.comboMultiplier(combo) * (if crit then Config.CRIT_MULTIPLIER else 1)
end

-- Cost of the next level, or nil when maxed or unknown.
function RunLogic.upgradeCost(id: string, currentLevel: number): number?
	local def = (Config.UPGRADES :: any)[id]
	if not def or currentLevel >= def.maxLevel then
		return nil
	end
	return math.floor(def.baseCost * def.growth ^ currentLevel)
end

-- Classify a tap that happens `elapsed` seconds after the last bounce.
-- `slack` widens every window (the server passes NETWORK_JITTER; the client 0).
function RunLogic.classifyTap(elapsed: number, flight: number, slack: number): Types.TapResult
	local fromLanding = elapsed - flight
	if fromLanding < -(Config.EARLY_WINDOW + slack) then
		return "early"
	end
	if fromLanding > Config.LATE_WINDOW + slack then
		return "late"
	end
	if math.abs(fromLanding) <= Config.SWEET_SPOT + slack then
		return "perfect"
	end
	return "good"
end

-- How long after the last bounce the fruit counts as dropped.
function RunLogic.dropTime(flight: number, slack: number): number
	return flight + Config.LATE_WINDOW + slack
end

return table.freeze(RunLogic)
