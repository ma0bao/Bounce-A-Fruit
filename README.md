# Bounce a Fruit (prototype)

First playable for a Roblox simulator built on the Bouncy Apple trend: an apple
standing on fork legs, slammed into a bounce. Hold to charge a slam, time
re-slams as it lands to build combos, and catch it to bank the Juice before too
many legs pop out. Built with [Rojo](https://rojo.space). Art is placeholder parts.

The loop follows the design doc v0.1 ("Core loop", "Combos and crits",
"Controls on mobile and PC"). All numbers live in `src/shared/Config.luau` and
are guesses to tune in playtests.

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

Walk up to any bounce table. Tables are shared: everyone can use any table,
and each player sees only their own fruit.

| Action | PC | Phone / tablet | Gamepad |
| --- | --- | --- | --- |
| Slam (hold, then release) | Hold Space or left mouse | Hold the SLAM button | Hold A |
| Re-slam (as it lands) | Tap Space or click | Tap SLAM | A |
| Catch (bank the pot) | E or the button | Catch button | Y |
| Repair legs (between runs) | R or the button | Repair button | X |

- **Slam.** The meter fills in 1 second. More charge, higher bounce. The red
  zone bounces 25% higher but risks popping a leg on the first landing.
- **Re-slam.** Tap as the fruit lands. In the Sweet Spot it's a **perfect**
  re-slam: +0.1x combo each, up to x3. A mistimed one resets the combo. No
  re-slam at all and the fruit lands hard and stops.
- **Crits.** Every bounce has a 5% chance to crit: 5x Juice, 1.5x height, and
  its landing never pops a leg. Combos of 10, 25 and 50 give a Golden Bounce
  (3x height).
- **Legs.** Each landing can pop a leg (perfect re-slams are safe). Fewer legs
  means a smaller Sweet Spot. Under 3 legs the fruit flops: the run ends and
  you bank half the pot. Repair costs 3 Juice a leg, or is free if you're broke.
- **Pot.** Each bounce adds height x fruit value x combo x boosts. Catch banks
  all of it. A golden apple (5% of runs) pays 5x.
- **Upgrades:** Grip (fewer pops), Sweet Spot, Crit Chance, Leg Sockets
  (4, 6, 8 legs) and Legs (Plastic Fork, then Plastic Spoon for higher bounces).
  All bought at the Fruit Stand.

## The Fruit Stand

A striped stand behind the spawn, with a bouncing apple mascot on the roof.
Walk up and press **F** (or tap the prompt) to shop. The pink **SHOP** button on
the left opens it when you're close, or draws a glowing path to the stand when
you're not, and shows a **!** when you can afford something.

- **Fruits:** 12 fruits from the design doc, Apple to Starfruit. Each pays more
  Juice per bounce and has a trick (bigger Perfect window, more Super BOINGs,
  higher bounces, legs that never pop). Buying one equips it straight away, with
  an unboxing celebration. Owned fruits can be equipped from anywhere.
- **Ripeness:** each fruit levels 0 to 10 on its own, +10% Juice a level.
- **Mastery:** each fruit counts its bounces: Shiny at 1K (+10%), Golden at
  10K (+50%), Rainbow at 100K (+150%).
- **Legs** and **Boosts** tabs hold the upgrades above.

Prices and stats live in `src/shared/Fruits.luau` and are first guesses to tune.
**Using the Blender stand:** import `blender/export/fruit_shop.fbx` with
Studio's 3D Importer, anchor it, name the model `FruitStand` and put it in
`Workspace/Map`, with its front (-Z) facing the spawn. The server then uses its
`Shop_Counter` part (or any part named `Counter`) instead of building the
placeholder.

## Studio QA commands

In Studio only (the remote does not exist on live servers), from the Command
Bar set to Client:

```lua
game.ReplicatedStorage.Remotes.DevCommand:FireServer("grant", 10000)
game.ReplicatedStorage.Remotes.DevCommand:FireServer("maxUpgrades")
game.ReplicatedStorage.Remotes.DevCommand:FireServer("resetUpgrades")
game.ReplicatedStorage.Remotes.DevCommand:FireServer("allFruits")
game.ReplicatedStorage.Remotes.DevCommand:FireServer("resetFruits")
```

## Structure

- `src/shared` → ReplicatedStorage/Shared: `Config`, `Types`, `Remotes`, `Net`,
  `Util/RunLogic` (all game math, shared so client and server agree),
  `Util/RunLogic.spec` (TestEZ-style tests)
- `src/server` → ServerScriptService/Server
  - `Systems/PlayerData`: the only DataStore code. Session lock, retries with
    backoff, staggered autosave, save on leave and on shutdown, schema version.
  - `Systems/FruitRun`: the run loop (charge, slam, re-slam, leg pops, pot,
    catch, flop, repair), upgrade purchases, state sync.
  - `Systems/Tables`: tags every table. Uses `Workspace/Map/Plots` if the map
    exists (each child Model with a Part named `Pad` is a table, its top face
    the table top), otherwise builds a placeholder Orchard of 12 waist-high
    tables.
  - `Systems/FruitStand`: builds or finds the stand, and owns every purchase
    (fruits, Ripeness, upgrades). Checks you're at the stand.
  - `Systems/DevCheats`: Studio-only QA commands.
  - `Util/RateLimit`: per-player token buckets on every remote.
- `src/client` → StarterPlayerScripts/Client
  - `Controllers/FruitController`: the player's own bouncer (client-only):
    apple, fork legs, slam and bounce animation, input.
  - `Controllers/HudController`: Juice, pot, charge meter, buttons, upgrades,
    feedback pop-ups.

## Security posture

- The server owns Juice, legs, upgrades and every price and payout. Clients
  only send "charge started", "slam", "re-slam", "catch", "repair" and
  "buy upgrade <id>".
- The server times the charge itself (from "charge started" to "slam"), so a
  client can't claim a full charge. A run only starts at a table.
- The server keeps its own clock for each bounce. It accepts a re-slam only
  near the moment its copy of the fruit lands (with 0.15 s slack for network
  jitter), settles the fruit itself if no re-slam arrives, and rolls crits and
  leg pops itself.
- Known soft spots: a client can claim "perfect" for any re-slam inside the
  slack window, and a script can time re-slams perfectly. Both are bounded by
  flight time and rate limits.

## Checks

- Format: `stylua src`
- Lint: `selene src`
- Build: `rojo build -o BounceAFruit.rbxlx`
