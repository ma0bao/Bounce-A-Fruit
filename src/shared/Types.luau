--!strict
-- Shared type definitions. Types that cross the client/server boundary
-- (remote payloads, profile schema) live here so both sides agree.

export type UpgradeId = "LegMaterial" | "Sockets" | "Grip" | "SweetSpot" | "CritChance"

-- Upgrade levels by id. Missing ids mean level 0.
export type UpgradeLevels = { [string]: number }

-- What we persist per player. Plain JSON-safe values only.
export type PlayerProfile = {
	version: number,
	juice: number,
	upgrades: UpgradeLevels,
	legs: number, -- legs still on the bouncer (popped legs stay off until repaired)
	totalJuiced: number,
	bestHeight: number,
	-- Fruit Stand (see shared/Fruits and Util/ShopLogic)
	equippedFruit: string,
	ownedFruits: { [string]: boolean }, -- the starter is always owned, stored or not
	ripeness: { [string]: number }, -- Ripeness level by fruit id, 0 to Fruits.MAX_RIPENESS
	fruitBounces: { [string]: number }, -- bounces by fruit id, for mastery tiers
}

-- "idle": on the table, hold Slam to start bouncing.
-- "airborne": in flight; tap as it lands to re-slam.
-- "flopped": fewer than MIN_LEGS legs; repair to play again.
export type RunPhase = "idle" | "airborne" | "flopped"

export type TapResult = "early" | "good" | "perfect" | "late"

export type RunSnapshot = {
	phase: RunPhase,
	legs: number,
	pot: number, -- may be fractional; banking rounds down
	combo: number, -- perfect re-slams in a row
	bounces: number, -- total bounces this session (lets the client match server heights)
	height: number, -- height of the current bounce, after crit and Golden Bounce boosts
	crit: boolean, -- the current bounce is a crit
	goldenBounce: boolean, -- the current bounce is a Golden Bounce
	golden: boolean, -- golden fruit this run
	pops: number, -- legs popped so far (lets the client spot a new pop)
	lastBank: number, -- Juice from the last Catch or flop
	banks: number, -- how many times this player has banked (lets the client spot a bank)
}

-- What the server sends the client to render. The client never sends this back.
export type StateSnapshot = {
	juice: number,
	upgrades: UpgradeLevels,
	bestHeight: number,
	equippedFruit: string,
	ownedFruits: { [string]: boolean },
	ripeness: { [string]: number },
	fruitBounces: { [string]: number },
	run: RunSnapshot,
}

return nil
