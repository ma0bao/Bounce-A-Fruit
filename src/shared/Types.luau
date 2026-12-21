--!strict
-- Shared type definitions. Types that cross the client/server boundary
-- (remote payloads, profile schema) live here so both sides agree.

export type UpgradeId = "ForkMaterial" | "Quiver" | "Springiness" | "CritChance"

-- Upgrade levels by id. Missing ids mean level 0.
export type UpgradeLevels = { [string]: number }

-- What we persist per player. Plain JSON-safe values only.
export type PlayerProfile = {
	version: number,
	juice: number,
	upgrades: UpgradeLevels,
	totalJuiced: number,
	bestPayout: number,
}

-- "resting": on the fork bed, the next tap launches it.
-- "airborne": in flight, the next tap near landing bounces it; a tap on the fruit throws a fork.
export type RunPhase = "resting" | "airborne"

export type RunSnapshot = {
	phase: RunPhase,
	bouncePoints: number, -- may be fractional with combos; payouts round down
	forks: number,
	golden: boolean,
	combo: number, -- perfect bounces in a row
	streak: number, -- bounces since the last launch from rest
	crits: number, -- crit bounces this run (lets the client spot a new crit)
	drops: number, -- times this run has dropped (lets the client spot a drop)
}

-- What the server sends the client to render. The client never sends this back.
export type StateSnapshot = {
	juice: number,
	upgrades: UpgradeLevels,
	run: RunSnapshot,
	plotName: string?, -- nil if the server had no free plot
}

export type TapResult = "early" | "good" | "perfect" | "late"

return nil
