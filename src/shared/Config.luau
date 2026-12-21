--!strict
-- Tunable gameplay values. NOTE: replicated to clients — nothing secret here,
-- and the server never trusts a client-reported value from this file.
-- GUESS: every number below is a placeholder from the design doc ("Core loop",
-- "The bounce stand", "Effects", "Fun and replay"). Tune in playtests.
-- Design rule: the players are kids, so every tap works and nothing is ever lost.

return table.freeze({
	-- Saving
	AUTOSAVE_INTERVAL = 60, -- seconds between autosaves per player

	-- The bounce. The fruit always hops on its stand; a tap turns the next
	-- landing into a BOING (a big bounce that pays Juice).
	GRAVITY = 80, -- studs/s^2
	IDLE_HOP_HEIGHT = 1.2, -- the little hop when nobody taps
	DWELL = 0.12, -- seconds the fruit sits squashed on the pad between hops
	MAX_BOUNCE_HEIGHT = 120,

	-- Timing. A tap any time during a hop counts. Tapping when the ring meets
	-- the fruit's shadow (SWEET_SPOT before landing, through the dwell) is a PERFECT.
	SWEET_SPOT = 0.14,
	SWEET_SPOT_PER_LEVEL = 0.01,
	PERFECT_MULTIPLIER = 2,
	NETWORK_JITTER = 0.15, -- server-side slack when checking client timing

	-- Combos: +COMBO_STEP per Perfect in a row, up to COMBO_CAP Perfects (x3).
	COMBO_STEP = 0.1,
	COMBO_CAP = 20,

	-- Super BOING: rolled per bounce from a seed both sides share, so the
	-- client draws it from the start of the hop (no mid-air jumps).
	BASE_SUPER_CHANCE = 0.05,
	SUPER_CHANCE_PER_LEVEL = 0.02,
	SUPER_MULTIPLIER = 5, -- Juice
	SUPER_HEIGHT = 1.5,

	-- Sugar Rush: Perfects fill the meter; full triggers a Mega Bounce.
	SUGAR_PER_PERFECT = 0.1, -- 10 Perfects
	MEGA_HEIGHT = 3, -- the Mega Bounce itself
	MEGA_GRAVITY_SCALE = 0.5, -- slow-motion float on the Mega Bounce
	MEGA_DURATION = 5, -- seconds of rush after it
	MEGA_JUICE_MULTIPLIER = 2, -- every BOING during the rush

	-- Legs pop off on a Mega Bounce landing and snap back after a moment.
	-- Tapping a flying leg pays a bonus.
	LEG_CATCH_WINDOW = 3,
	LEG_CATCH_BONUS = 25, -- Juice per leg, times fruit value

	LEG_MATERIALS = table.freeze({
		table.freeze({
			name = "Plastic Fork",
			boingHeight = 8,
			color = Color3.fromRGB(35, 35, 40), -- black plastic, like the clip
		}),
		table.freeze({
			name = "Plastic Spoon",
			boingHeight = 11,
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
		SweetSpot = table.freeze({
			displayName = "Sweet Spot",
			maxLevel = 10,
			baseCost = 50,
			growth = 1.35,
		}),
		CritChance = table.freeze({
			displayName = "Super BOING",
			maxLevel = 10,
			baseCost = 80,
			growth = 1.4,
		}),
	}),
	UPGRADE_ORDER = table.freeze({ "SweetSpot", "CritChance", "Sockets", "LegMaterial" }),

	-- World. Tables are shared: anyone can use any table, and each player sees
	-- only their own fruit.
	TABLE_TAG = "BounceTable", -- CollectionService tag on each station's Pad
	TABLE_USE_RANGE = 14, -- studs from a Pad's centre to use that station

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
			upgrades = table.freeze({ "LegMaterial", "Sockets" }) :: { string },
		}),
		table.freeze({
			id = "Boosts",
			title = "Boosts",
			upgrades = table.freeze({ "SweetSpot", "CritChance" }) :: { string },
		}),
	}),

	-- Bouncer scale (design doc): 2-stud apple, legs reaching 4 studs across.
	FRUIT_RADIUS = 1,
	LEG_SPAN_RADIUS = 3, -- fork handles land this far out (needs a tabletop at least 6.2 wide)
	LEG_DROP = 2.2, -- long forks, about 3 studs, like the clip. Leg tips sit this far below where the legs enter the fruit

	-- Bounce stand: a round squishy pad on a short pedestal (design doc).
	-- GUESS: placeholder parts until the Blender stand model lands.
	STAND_HEIGHT = 2.6, -- lunch tabletop above the station's Pad (3 studs off the ground)
	STAND_RADIUS = 2.5, -- 5 studs across
	STAND_TOP_NAME = "StandTop", -- the part the fruit stands on
})
