--!strict
-- Pure Fruit Stand math, shared so the shop can show prices and the server
-- can charge them. The server's answer is the only one that counts.

local Config = require(script.Parent.Parent.Config)
local Fruits = require(script.Parent.Parent.Fruits)
local Types = require(script.Parent.Parent.Types)

-- The fields of a profile (or a snapshot) that fruit stats depend on.
export type FruitState = {
	equippedFruit: string,
	ownedFruits: { [string]: boolean },
	ripeness: { [string]: number },
	fruitBounces: { [string]: number },
}

export type Mastery = "None" | "Shiny" | "Golden" | "Rainbow"

-- Everything the run needs to know about the equipped fruit.
export type FruitStats = {
	id: string,
	value: number, -- Juice per bounce multiplier: fruit x ripeness x mastery
	heightMult: number,
	critBonus: number,
	sweetSpotMult: number,
}

local ShopLogic = {}

-- Bounce mastery (design doc "Fruits"): every fruit counts its own bounces.
ShopLogic.MASTERY = table.freeze({
	table.freeze({ name = "Shiny" :: Mastery, bounces = 1000, bonus = 0.1 }),
	table.freeze({ name = "Golden" :: Mastery, bounces = 10000, bonus = 0.5 }),
	table.freeze({ name = "Rainbow" :: Mastery, bounces = 100000, bonus = 1.5 }),
})

-- Fruit fields of a snapshot or profile, tolerating one without them.
function ShopLogic.stateOf(snapshot: any): FruitState
	local raw = snapshot :: any
	return {
		equippedFruit = if typeof(raw.equippedFruit) == "string"
			then raw.equippedFruit
			else Fruits.STARTER,
		ownedFruits = if typeof(raw.ownedFruits) == "table" then raw.ownedFruits else {},
		ripeness = if typeof(raw.ripeness) == "table" then raw.ripeness else {},
		fruitBounces = if typeof(raw.fruitBounces) == "table" then raw.fruitBounces else {},
	}
end

function ShopLogic.owns(state: FruitState, id: string): boolean
	return id == Fruits.STARTER or state.ownedFruits[id] == true
end

function ShopLogic.ripeness(state: FruitState, id: string): number
	return state.ripeness[id] or 0
end

function ShopLogic.ripenessMultiplier(level: number): number
	return 1 + math.clamp(level, 0, Fruits.MAX_RIPENESS) * Fruits.RIPENESS_STEP
end

-- Price of the next Ripeness level for a fruit, or nil when maxed or unknown.
function ShopLogic.ripenessCost(id: string, currentLevel: number): number?
	local fruit = Fruits.get(id)
	if not fruit or currentLevel >= Fruits.MAX_RIPENESS or currentLevel < 0 then
		return nil
	end
	local base = math.max(Fruits.RIPENESS_MIN_COST, fruit.cost * Fruits.RIPENESS_COST_FRACTION)
	return math.floor(base * Fruits.RIPENESS_GROWTH ^ currentLevel)
end

-- Price to buy a fruit, or nil if it can't be bought (unknown, or the starter).
function ShopLogic.fruitCost(id: string): number?
	local fruit = Fruits.get(id)
	if not fruit or fruit.cost <= 0 then
		return nil
	end
	return fruit.cost
end

-- Mastery tier for a bounce count, its Juice bonus, and the next tier's goal (nil at Rainbow).
function ShopLogic.mastery(bounces: number): (Mastery, number, number?)
	local name: Mastery = "None"
	local bonus = 0
	local nextGoal: number? = ShopLogic.MASTERY[1].bounces
	for index, tier in ShopLogic.MASTERY do
		if bounces >= tier.bounces then
			name = tier.name
			bonus = tier.bonus
			local nextTier = ShopLogic.MASTERY[index + 1]
			nextGoal = if nextTier then nextTier.bounces else nil
		end
	end
	return name, bonus, nextGoal
end

function ShopLogic.fruitStats(state: FruitState): FruitStats
	local id = if ShopLogic.owns(state, state.equippedFruit)
		then state.equippedFruit
		else Fruits.STARTER
	local fruit = Fruits.getOrStarter(id)
	local _, masteryBonus = ShopLogic.mastery(state.fruitBounces[id] or 0)
	return {
		id = fruit.id,
		value = fruit.value
			* ShopLogic.ripenessMultiplier(ShopLogic.ripeness(state, id))
			* (1 + masteryBonus),
		heightMult = fruit.heightMult,
		critBonus = fruit.critBonus,
		sweetSpotMult = fruit.sweetSpotMult,
	}
end

-- The cheapest fruit not owned yet, for the "next goal" bar. Nil when all are owned.
function ShopLogic.nextFruit(state: FruitState): Fruits.Fruit?
	for _, fruit in Fruits.LIST do
		if not ShopLogic.owns(state, fruit.id) then
			return fruit
		end
	end
	return nil
end

export type Purchase = { kind: "upgrade" | "fruit" | "ripeness", id: string, cost: number }

-- The cheapest thing the stand sells right now: an upgrade level, a new fruit,
-- or Ripeness for the equipped fruit. Nil when everything is maxed.
-- Used by the HUD's Shop button and the tutorial's "you can buy something" nudge.
function ShopLogic.cheapestNext(snapshot: Types.StateSnapshot): Purchase?
	-- Required here, not at the top: RunLogic requires this module.
	local RunLogic = require(script.Parent.RunLogic) :: any
	local state = ShopLogic.stateOf(snapshot)
	local best: Purchase? = nil
	local function consider(kind: "upgrade" | "fruit" | "ripeness", id: string, cost: number?)
		local current = best
		if cost and (current == nil or cost < current.cost) then
			best = { kind = kind, id = id, cost = cost }
		end
	end
	for _, id in Config.UPGRADE_ORDER do
		consider("upgrade", id, RunLogic.upgradeCost(id, snapshot.upgrades[id] or 0))
	end
	local fruit = ShopLogic.nextFruit(state)
	if fruit then
		consider("fruit", fruit.id, fruit.cost)
	end
	local equipped = ShopLogic.fruitStats(state).id
	consider(
		"ripeness",
		equipped,
		ShopLogic.ripenessCost(equipped, ShopLogic.ripeness(state, equipped))
	)
	return best
end

return table.freeze(ShopLogic)
