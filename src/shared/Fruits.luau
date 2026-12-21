--!strict
-- The fruit lineup, sold at the Fruit Stand (design doc v0.1, "Fruits").
-- Replicated to clients: display data and server-side stats only, nothing secret.
--
-- GUESS: every cost, value and bounce number is a first pass to tune in
-- playtests. Costs follow the doc's "about 10x per zone", with the second
-- fruit of each zone at about 1.7x the first. Zones don't gate purchases
-- yet (there are no zones in the game); `zone` is shown on the card.
--
-- Fields the bouncer drawing reads (FruitController):
--   color       main skin colour
--   accent      leaf / stem / stripe colour
--   size        diameter in studs (the apple is 2, see Config.FRUIT_RADIUS)
--   shape       "ball" | "tall" | "bunch" | "star", a hint for the placeholder mesh
--   bounceFeel  short words for the card: how it bounces
-- Fields the server reads (FruitRun via ShopLogic):
--   value         Juice multiplier per bounce
--   heightMult    multiplier on slam height
--   critBonus     added to Super BOING chance (0.05 = +5%)
--   sweetSpotMult multiplier on the Perfect window
--   noPops        landings never pop a leg

export type FruitShape = "ball" | "tall" | "bunch" | "star"

export type Fruit = {
	id: string,
	order: number,
	displayName: string,
	zone: string,
	cost: number, -- 0 for the starter
	value: number,
	heightMult: number,
	critBonus: number,
	sweetSpotMult: number,
	noPops: boolean,
	color: Color3,
	accent: Color3,
	size: number,
	shape: FruitShape,
	bounceFeel: string,
	trick: string,
}

local LEAF = Color3.fromRGB(80, 170, 60)

local LIST: { Fruit } = {
	{
		id = "Apple",
		order = 1,
		displayName = "Apple",
		zone = "Orchard",
		cost = 0,
		value = 1,
		heightMult = 1,
		critBonus = 0,
		sweetSpotMult = 1,
		noPops = false,
		color = Color3.fromRGB(214, 40, 40),
		accent = LEAF,
		size = 2,
		shape = "ball",
		bounceFeel = "Balanced, the starter",
		trick = "The classic bouncer!",
	},
	{
		id = "Pear",
		order = 2,
		displayName = "Pear",
		zone = "Orchard",
		cost = 150,
		value = 1.5,
		heightMult = 1,
		critBonus = 0,
		sweetSpotMult = 1.5,
		noPops = false,
		color = Color3.fromRGB(190, 220, 70),
		accent = LEAF,
		size = 2.1,
		shape = "tall",
		bounceFeel = "Wobbly and floppy",
		trick = "Bigger Perfect window. Easiest to time!",
	},
	{
		id = "Orange",
		order = 3,
		displayName = "Orange",
		zone = "Citrus Grove",
		cost = 1500,
		value = 3,
		heightMult = 1.05,
		critBonus = 0.05,
		sweetSpotMult = 1,
		noPops = false,
		color = Color3.fromRGB(255, 150, 30),
		accent = LEAF,
		size = 2.1,
		shape = "ball",
		bounceFeel = "Spins as it flies",
		trick = "+5% Super BOING chance",
	},
	{
		id = "Lemon",
		order = 4,
		displayName = "Lemon",
		zone = "Citrus Grove",
		cost = 2500,
		value = 4.5,
		heightMult = 0.85,
		critBonus = 0,
		sweetSpotMult = 1.2,
		noPops = false,
		color = Color3.fromRGB(255, 230, 60),
		accent = LEAF,
		size = 1.8,
		shape = "tall",
		bounceFeel = "Quick, low hops",
		trick = "Zesty! Extra Juice on every bounce",
	},
	{
		id = "Watermelon",
		order = 5,
		displayName = "Watermelon",
		zone = "Melon Patch",
		cost = 15000,
		value = 12,
		heightMult = 0.8,
		critBonus = 0,
		sweetSpotMult = 1,
		noPops = false,
		color = Color3.fromRGB(60, 160, 60),
		accent = Color3.fromRGB(30, 110, 40),
		size = 2.8,
		shape = "ball",
		bounceFeel = "Heavy, slow and low",
		trick = "Huge Juice per bounce",
	},
	{
		id = "Grapes",
		order = 6,
		displayName = "Grapes",
		zone = "Melon Patch",
		cost = 25000,
		value = 16,
		heightMult = 1,
		critBonus = 0.03,
		sweetSpotMult = 1.1,
		noPops = false,
		color = Color3.fromRGB(140, 70, 190),
		accent = LEAF,
		size = 2.2,
		shape = "bunch",
		bounceFeel = "A bunch that bounces together",
		trick = "+3% Super BOING chance",
	},
	{
		id = "Pineapple",
		order = 7,
		displayName = "Pineapple",
		zone = "Tiki Island",
		cost = 150000,
		value = 40,
		heightMult = 1,
		critBonus = 0,
		sweetSpotMult = 1,
		noPops = true,
		color = Color3.fromRGB(240, 190, 50),
		accent = Color3.fromRGB(60, 150, 60),
		size = 2.4,
		shape = "tall",
		bounceFeel = "Stiff and spiky",
		trick = "Legs never pop off!",
	},
	{
		id = "Coconut",
		order = 8,
		displayName = "Coconut",
		zone = "Tiki Island",
		cost = 250000,
		value = 55,
		heightMult = 1.3,
		critBonus = 0,
		sweetSpotMult = 1,
		noPops = false,
		color = Color3.fromRGB(120, 80, 50),
		accent = Color3.fromRGB(245, 240, 225),
		size = 2.2,
		shape = "ball",
		bounceFeel = "The highest bounce yet",
		trick = "Bounces 30% higher",
	},
	{
		id = "Mango",
		order = 9,
		displayName = "Mango",
		zone = "Lava Kitchen",
		cost = 1500000,
		value = 130,
		heightMult = 1.1,
		critBonus = 0,
		sweetSpotMult = 1.25,
		noPops = false,
		color = Color3.fromRGB(255, 120, 60),
		accent = Color3.fromRGB(230, 60, 60),
		size = 2.3,
		shape = "tall",
		bounceFeel = "Smooth, with a sunset trail",
		trick = "Bigger Perfect window",
	},
	{
		id = "Dragonfruit",
		order = 10,
		displayName = "Dragonfruit",
		zone = "Lava Kitchen",
		cost = 2500000,
		value = 170,
		heightMult = 1.15,
		critBonus = 0.08,
		sweetSpotMult = 1,
		noPops = false,
		color = Color3.fromRGB(240, 60, 150),
		accent = Color3.fromRGB(120, 200, 70),
		size = 2.3,
		shape = "tall",
		bounceFeel = "Fast, with a fire trail",
		trick = "+8% Super BOING chance",
	},
	{
		id = "CosmicPlum",
		order = 11,
		displayName = "Cosmic Plum",
		zone = "Star Pantry",
		cost = 15000000,
		value = 450,
		heightMult = 1.25,
		critBonus = 0,
		sweetSpotMult = 1.6,
		noPops = false,
		color = Color3.fromRGB(90, 50, 170),
		accent = Color3.fromRGB(150, 230, 255),
		size = 2.2,
		shape = "ball",
		bounceFeel = "Floaty, low gravity",
		trick = "Huge Perfect window",
	},
	{
		id = "Starfruit",
		order = 12,
		displayName = "Starfruit",
		zone = "Star Pantry",
		cost = 25000000,
		value = 600,
		heightMult = 1.3,
		critBonus = 0.1,
		sweetSpotMult = 1.2,
		noPops = true,
		color = Color3.fromRGB(255, 220, 70),
		accent = Color3.fromRGB(255, 255, 200),
		size = 2.3,
		shape = "star",
		bounceFeel = "Sparkly and star-shaped",
		trick = "+10% Super BOING and legs never pop!",
	},
}

local BY_ID = {} :: { [string]: Fruit }
for _, fruit in LIST do
	table.freeze(fruit)
	BY_ID[fruit.id] = fruit :: any
end

local Fruits = {}

Fruits.STARTER = "Apple"
Fruits.LIST = table.freeze(LIST)

-- Ripeness: each fruit levels up on its own. Each level adds RIPENESS_STEP
-- Juice per bounce (x1.1, x1.2 ... x2 at level 10). GUESS: tune.
Fruits.MAX_RIPENESS = 10
Fruits.RIPENESS_STEP = 0.1
Fruits.RIPENESS_GROWTH = 1.45
Fruits.RIPENESS_MIN_COST = 25
Fruits.RIPENESS_COST_FRACTION = 0.15 -- first level costs this share of the fruit's price

-- The fruit with this id, or nil for an unknown id.
function Fruits.get(id: string): Fruit?
	return BY_ID[id]
end

-- The fruit with this id, or the starter if the id is unknown.
function Fruits.getOrStarter(id: string?): Fruit
	local fruit = if id then BY_ID[id] else nil
	return fruit or BY_ID[Fruits.STARTER]
end

return table.freeze(Fruits)
