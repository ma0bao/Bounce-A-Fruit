# Bounce a Fruit (prototype)

First playable for a Roblox simulator built on the apple-and-fork game: bounce a
fruit on a bed of forks, stab it with forks for a bigger payout, and Juice It
before it drops. Built with [Rojo](https://rojo.space). Art is placeholder parts.

The loop follows the "Core loop", "Combos and crits" and "Controls" sections of
the game design doc v0.1. All numbers live in `src/shared/Config.luau` and are
guesses to tune in playtests.

## Play it

**Quickest:** open `BounceAFruit.rbxlx` in Roblox Studio and press Play.

**With live sync (for editing code):**

1. Install the toolchain with [Rokit](https://github.com/rojo-rbx/rokit): `rokit install`
2. Run `rojo serve` in this folder.
3. In Studio, install the Rojo plugin, open a place, and click Connect.

**Saving in Studio:** publish the place, then turn on
Game Settings > Security > Enable Studio Access to API Services. Without that the
game still runs, warns in the output, and does not save.

## How a run works

Walk up to any bounce table (the white pads with a bed of forks). Tables are
shared: everyone can use any table, and each player sees only their own fruit.

| Action | PC | Phone / tablet | Gamepad |
| --- | --- | --- | --- |
| Launch / bounce (as the fruit lands) | Click anywhere or Space | BOUNCE button or tap anywhere | A |
| Throw a fork (fruit in the air) | Click the fruit or F | Tap the fruit | X |
| Juice It (cash in) | E or the button | Juice It button | Y |

- The disc under the fruit turns **yellow** in the bounce window and **green**
  in the Sweet Spot. A Sweet Spot bounce is a **perfect** bounce worth 2x.
- Perfect bounces in a row build a **combo**, +0.1x each, up to x3.
- Every bounce has a 5% chance to **crit** for 5x.
- A **streak** of 10, 25 and 50 bounces gives a free fork.
- Each fork stuck adds weight: the fruit hops lower and the timing gets tighter.
- Miss a landing and the fruit **drops**: half the forks fall out and the combo resets.
- **Juice It** pays bounce points x forks x fork value x fruit value. A golden
  apple (5% of runs) pays 5x.
- Upgrades: **Quiver** (max forks), **Springiness** (higher hops, more time),
  **Crit Chance**, **Steel Forks** (3x value per fork).

## Studio QA commands

In Studio only (the remote does not exist on live servers), from the Command
Bar set to Client:

```lua
game.ReplicatedStorage.Remotes.DevCommand:FireServer("grant", 10000)
game.ReplicatedStorage.Remotes.DevCommand:FireServer("maxUpgrades")
game.ReplicatedStorage.Remotes.DevCommand:FireServer("resetUpgrades")
```

## Structure

- `src/shared` → ReplicatedStorage/Shared: `Config`, `Types`, `Remotes`, `Net`,
  `Util/RunLogic` (all game math, shared so client and server agree),
  `Util/RunLogic.spec` (TestEZ-style tests)
- `src/server` → ServerScriptService/Server
  - `Systems/PlayerData`: the only DataStore code. Session lock, retries with
    backoff, staggered autosave, save on leave and on shutdown, schema version.
  - `Systems/FruitRun`: the run loop, payouts, upgrade purchases, state sync.
  - `Systems/Tables`: builds the fork bed on every table and tags it. Uses
    `Workspace/Map/Plots` if the map exists (each child Model with a Part named
    `Pad` is a table), otherwise builds a placeholder Orchard of 12 tables.
  - `Systems/DevCheats`: Studio-only QA commands.
  - `Util/RateLimit`: per-player token buckets on every remote.
- `src/client` → StarterPlayerScripts/Client
  - `Controllers/FruitController`: the player's own fruit (client-only), its
    forks, timing and input.
  - `Controllers/HudController`: Juice, run stats, buttons, feedback pop-ups.

## Security posture

- The server owns Juice, forks, upgrades and every price and payout. Clients
  only send "bounce", "stab", "juice it" and "buy upgrade <id>". A run can
  only start when the player stands at a table.
- The server keeps its own clock for each run. It accepts a bounce only near
  the moment its copy of the fruit lands (with 0.15 s slack for network
  jitter), accepts forks only while its copy is airborne and the quiver has
  room, and drops the fruit itself if no bounce arrives in time.
- Known soft spots: a client can claim "perfect" for any bounce inside the
  slack window (at most 2x per bounce), and a script can time bounces
  perfectly. Both are bounded by flight time and rate limits, and an
  auto-bounce gamepass is planned anyway.

## Checks

- Format: `stylua src`
- Lint: `selene src`
- Build: `rojo build -o BounceAFruit.rbxlx`
