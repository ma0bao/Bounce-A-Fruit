--!strict
-- Tunable gameplay values. NOTE: replicated to clients — nothing secret here,
-- and the server never trusts a client-reported value from this file.
-- GUESS: every number below is a placeholder from the design doc v0.1
-- ("Core loop", "Combos and crits", "Leg, fruit and table upgrades"). Tune in playtests.

return table.freeze({
	-- Saving
	AUTOSAVE_INTERVAL = 60, -- seconds between autosaves per player

	-- Fruit (Orchard only for now)
	FRUIT_VALUE = 1,
	GOLDEN_CHANCE = 0.05, -- chance a run starts with a golden fruit
	GOLDEN_MULTIPLIER = 5,

	-- Slam: hold to charge, release to slam.
	CHARGE_TIME = 1.0, -- seconds to fill the meter
	MIN_CHARGE_HEIGHT = 0.3, -- an instant tap still bounces this fraction of max height
	RED_ZONE = 0.85, -- charge at or above this overloads the legs
	OVERLOAD_HEIGHT_BONUS = 1.25, -- the reward for risking the red zone

	-- Bounce physics. Shared so client visuals and server timing agree.
	GRAVITY = 80, -- studs/s^2
	MAX_BOUNCE_HEIGHT = 120,

	-- Re-slam timing, in seconds from the landing moment.
	EARLY_WINDOW = 0.25, -- a tap this long before landing still re-slams
	LATE_WINDOW = 0.2, -- after landing the fruit settles if nobody re-slams
	SWEET_SPOT = 0.07, -- within this of landing is a perfect re-slam
	SWEET_SPOT_PER_LEVEL = 0.008,
	-- Fewer legs, smaller Sweet Spot: it scales from this fraction (no legs) to 1 (all legs).
	SWEET_SPOT_MIN_LEG_FACTOR = 0.6,
	NETWORK_JITTER = 0.15, -- server-side slack when checking client timing

	-- Combos: +COMBO_STEP per perfect re-slam in a row, up to COMBO_CAP perfects (x3).
	COMBO_STEP = 0.1,
	COMBO_CAP = 20,
	-- Golden Bounce: a sky-high launch when the combo reaches these.
	GOLDEN_BOUNCE_AT = table.freeze({ 10, 25, 50 }),
	GOLDEN_BOUNCE_HEIGHT = 3,

	-- Crits (Super Spring): rolled by the server on every bounce.
	BASE_CRIT_CHANCE = 0.05,
	CRIT_CHANCE_PER_LEVEL = 0.02, -- 5% up to 25% at level 10
	CRIT_MULTIPLIER = 5, -- Juice for that bounce
	CRIT_HEIGHT_BONUS = 1.5, -- extra-high launch

	-- Legs. Each landing can pop one leg; under MIN_LEGS the fruit flops.
	MIN_LEGS = 3,
	POP_CHANCE_PERFECT = 0,
	POP_CHANCE_GOOD = 0.06, -- mistimed re-slam
	POP_CHANCE_MISSED = 0.25, -- nobody re-slammed: a hard landing
	POP_CHANCE_OVERLOAD = 0.4, -- added on the first landing after a red-zone slam
	GRIP_PER_LEVEL = 0.07, -- each Grip level cuts pop chances by 7%
	FLOP_KEEP_FRACTION = 0.5, -- a flop banks half the pot
	REPAIR_COST_PER_LEG = 3, -- free if you can't afford it, so nobody gets stuck

	LEG_MATERIALS = table.freeze({
		table.freeze({
			name = "Plastic Fork",
			maxHeight = 8,
			color = Color3.fromRGB(240, 240, 240),
		}),
		table.freeze({
			name = "Plastic Spoon",
			maxHeight = 11,
			color = Color3.fromRGB(120, 190, 255),
		}),
	}),
	SOCKET_COUNTS = table.freeze({ 4, 6, 8 }),

	-- Upgrades. Cost of level n+1 = floor(baseCost * growth ^ n).
	UPGRADES = table.freeze({
		LegMaterial = table.freeze({
			displayName = "Legs",
			maxLevel = 1,
			baseCost = 250,
			growth = 1,
		}),
		Sockets = table.freeze({
			displayName = "Leg Sockets",
			maxLevel = 2,
			baseCost = 120,
			growth = 3,
		}),
		Grip = table.freeze({ displayName = "Grip", maxLevel = 10, baseCost = 40, growth = 1.35 }),
		SweetSpot = table.freeze({
			displayName = "Sweet Spot",
			maxLevel = 10,
			baseCost = 50,
			growth = 1.35,
		}),
		CritChance = table.freeze({
			displayName = "Crit Chance",
			maxLevel = 10,
			baseCost = 80,
			growth = 1.4,
		}),
	}),
	UPGRADE_ORDER = table.freeze({ "Grip", "SweetSpot", "CritChance", "Sockets", "LegMaterial" }),

	-- World. Tables are shared: anyone can use any table, and each player sees
	-- only their own fruit.
	TABLE_TAG = "BounceTable", -- CollectionService tag on each table's Pad
	TABLE_USE_RANGE = 14, -- studs from a Pad's centre to use that table

	-- Fruit Stand: the walk-up shop in the hub where every upgrade is bought.
	FRUIT_STAND_TAG = "FruitStand", -- CollectionService tag on each stand's Counter part
	FRUIT_STAND_PROMPT_RANGE = 12, -- studs; the ProximityPrompt that opens the shop
	FRUIT_STAND_BUY_RANGE = 30, -- studs; server-side check on every purchase (lag slack)
	-- Shop tabs. Fruits is its own tab; the rest list Config.UPGRADES ids.
	SHOP_TABS = table.freeze({
		table.freeze({ id = "Fruits", title = "Fruits", upgrades = table.freeze({}) :: { string } }),
		table.freeze({
			id = "Legs",
			title = "Legs",
			upgrades = table.freeze({ "LegMaterial", "Sockets", "Grip" }) :: { string },
		}),
		table.freeze({
			id = "Boosts",
			title = "Boosts",
			upgrades = table.freeze({ "SweetSpot", "CritChance" }) :: { string },
		}),
	}),

	-- Bouncer scale (design doc): 2-stud apple, legs reaching 4 studs across, 2.5 tall.
	FRUIT_RADIUS = 1,
	LEG_SPAN_RADIUS = 2,
	BOUNCER_HEIGHT = 2.5,
})
