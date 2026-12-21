--!strict
-- Shared type definitions. Types that cross the client/server boundary
-- (remote payloads, profile schema) live here so both sides agree.

export type UpgradeId = "LegMaterial" | "Sockets" | "SweetSpot" | "CritChance"

-- Upgrade levels by id. Missing ids mean level 0.
export type UpgradeLevels = { [string]: number }

-- What we persist per player. Plain JSON-safe values only.
export type PlayerProfile = {
	version: number,
	juice: number,
	upgrades: UpgradeLevels,
	totalJuiced: number,
	bestHeight: number,
	-- Fruit Stand (see shared/Fruits and Util/ShopLogic)
	equippedFruit: string,
	ownedFruits: { [string]: boolean }, -- the starter is always owned, stored or not
	ripeness: { [string]: number }, -- Ripeness level by fruit id, 0 to Fruits.MAX_RIPENESS
	fruitBounces: { [string]: number }, -- bounces by fruit id, for mastery tiers
	tutorialDone: boolean, -- finished or skipped the first-time tutorial
}

-- Fruit numbers the bounce uses. The Fruit Stand decides them per fruit.
export type FruitStats = {
	value: number, -- Juice multiplier
	heightMult: number,
	critBonus: number, -- added to the Super BOING chance
	sweetSpotMult: number,
}

export type HopKind = "idle" | "boing"

-- One hop of the bounce chain, as the server decided it.
export type BounceSnapshot = {
	running: boolean,
	seed: number, -- shared seed for Super BOING rolls
	hop: number, -- index of the hop in flight
	height: number, -- its height
	combo: number,
	sugar: number, -- Sugar Rush meter, 0..1
	megaLeft: number, -- seconds of Mega rush left when this was sent
	legsCatchable: number, -- flying legs that can still be tapped for a bonus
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
	tutorialDone: boolean,
	bounce: BounceSnapshot,
}

return nil
