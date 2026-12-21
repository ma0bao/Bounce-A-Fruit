--!strict
-- Tunable gameplay values. NOTE: replicated to clients — nothing secret here,
-- and the server never trusts a client-reported value from this file.
-- GUESS: every number below is a first pass for feel, taken from or inspired
-- by the design doc v0.1 placeholders. Tune in playtests.

return table.freeze({
	-- Saving
	AUTOSAVE_INTERVAL = 60, -- seconds between autosaves per player

	-- Fruit (Orchard zone only for now)
	FRUIT_VALUE = 1,
	GOLDEN_CHANCE = 0.05, -- chance a new run's fruit is golden
	GOLDEN_MULTIPLIER = 5,

	-- Bounce physics. Shared so client visuals and server timing agree.
	BOUNCE_VELOCITY = 30, -- studs/s upward at launch
	GRAVITY = 70, -- studs/s^2 with no forks
	WEIGHT_PER_FORK = 0.03, -- each stuck fork adds 3% gravity: shorter hops, tighter timing
	SPRINGINESS_PER_LEVEL = 0.06, -- each Springiness level adds 6% launch speed

	-- Timing windows in seconds, measured from the landing moment.
	EARLY_WINDOW = 0.25, -- a tap this long before landing still bounces
	LATE_WINDOW = 0.2, -- the fruit sits on the forks this long before it drops
	SWEET_SPOT = 0.07, -- within this of landing is a perfect bounce
	NORMAL_POINTS = 1,
	PERFECT_POINTS = 2,

	-- Combos (design doc "Combos and crits"): each perfect bounce in a row adds
	-- COMBO_STEP to a multiplier on bounce points, up to x3. A non-perfect
	-- bounce or a drop resets it.
	COMBO_STEP = 0.1,
	COMBO_CAP = 20, -- 1 + 20 x 0.1 = x3

	-- Crit bounces: the server rolls on every bounce. A crit multiplies that bounce's points.
	BASE_CRIT_CHANCE = 0.05,
	CRIT_CHANCE_PER_LEVEL = 0.02,
	CRIT_MULTIPLIER = 5,

	-- A free fork when the run's bounce streak (bounces since launch or drop) hits these.
	STREAK_BONUS_FORKS_AT = table.freeze({ 10, 25, 50 }),
	-- Server-side slack for network jitter when checking client timing.
	NETWORK_JITTER = 0.15,

	-- Forks
	STAB_COOLDOWN = 0.2,
	DROP_KEEP_FRACTION = 0.5, -- a drop keeps half the forks (rounded down)
	FORK_MATERIALS = table.freeze({
		table.freeze({ name = "Plastic", value = 1, color = Color3.fromRGB(240, 240, 240) }),
		table.freeze({ name = "Steel", value = 3, color = Color3.fromRGB(170, 178, 190) }),
	}),
	QUIVER_SIZES = table.freeze({ 5, 8, 12, 16, 20, 25, 30, 40 }), -- max forks per run by level

	-- Upgrades. Cost of level n+1 = floor(baseCost * growth ^ n).
	UPGRADES = table.freeze({
		ForkMaterial = table.freeze({
			displayName = "Steel Forks",
			maxLevel = 1,
			baseCost = 400,
			growth = 1,
		}),
		Quiver = table.freeze({ displayName = "Quiver", maxLevel = 7, baseCost = 40, growth = 1.7 }),
		Springiness = table.freeze({
			displayName = "Springiness",
			maxLevel = 10,
			baseCost = 60,
			growth = 1.5,
		}),
		CritChance = table.freeze({
			displayName = "Crit Chance",
			maxLevel = 5,
			baseCost = 150,
			growth = 1.8,
		}),
	}),
	UPGRADE_ORDER = table.freeze({ "Quiver", "Springiness", "CritChance", "ForkMaterial" }),

	-- World. Bounce tables are shared: anyone can use any table, and each
	-- player sees only their own fruit (decided in the map thread).
	TABLE_TAG = "BounceTable", -- CollectionService tag on each table's Pad
	TABLE_USE_RANGE = 16, -- studs from a Pad's centre to use that table
	FRUIT_RADIUS = 2,
	FORK_BED_HEIGHT = 3.5, -- top of the fork tines above the Pad surface
	MAX_VISUAL_FORKS = 40, -- must be >= the largest quiver size
})
