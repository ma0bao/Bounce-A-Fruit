# Bounce a Fruit (prototype)

First playable for a Roblox simulator built on the Bouncy Apple trend: an apple
standing on fork legs, bouncing on a squishy stand. Every tap makes it BOING,
tapping when the ring meets the fruit is a PERFECT, and Perfects fill a Sugar
Rush meter that launches a Mega Bounce. Made for kids: every tap works and
nothing is ever lost. Built with [Rojo](https://rojo.space). Art is placeholder
parts.

The loop follows the design doc ("Core loop", "The bounce stand", "Effects").
All numbers live in `src/shared/Config.luau` and are guesses to tune in playtests.

## Play it

**Quickest:** open `BounceAFruit.rbxlx` in Roblox Studio and press Play.

**With live sync (for editing code):**

1. Install the toolchain with [Rokit](https://github.com/rojo-rbx/rokit): `rokit install`
2. Run `rojo serve` in this folder.
3. In Studio, install the Rojo plugin, open a place, and click Connect.

**Saving in Studio:** publish the place, then turn on
Game Settings > Security > Enable Studio Access to API Services. Without that the
game still runs, warns in the output, and does not save.

## How it plays

Walk up to any bounce stand. Stands are shared: everyone can use any stand,
and each player sees only their own fruit, which hops on the stand by itself.

| Action | PC | Phone / tablet | Gamepad |
| --- | --- | --- | --- |
| BOING | Click anywhere or Space | Tap anywhere or the BOING button | A |
| Auto-BOING | Hold | Hold | Hold A |
| Grab a flying leg | Click it | Tap it | - |

- **BOING.** A tap any time during a hop turns the next landing into a big
  bounce that pays Juice right away. Every bounce starts from the pad.
- **PERFECT.** A ring shrinks onto the fruit as it falls and turns green when
  they meet. Tapping then is a PERFECT: 2x Juice, +0.1x combo (up to x3), and
  it fills Sugar Rush. Holding auto-taps, but only for Goods.
- **Super BOING.** 5% of BOINGs: 5x Juice and 1.5x height.
- **Mega Bounce.** 10 Perfects fill Sugar Rush: a 3x-high slow-motion bounce,
  then 5 seconds of 2x Juice. When it lands the legs fly off; tap them for
  bonus Juice before they snap back.
- **Upgrades:** Sweet Spot, Super BOING chance, Leg Sockets (more legs to grab)
  and Spoon legs (higher BOINGs). All bought at the Fruit Stand.

## The Fruit Stand

A striped stand behind the spawn, with a bouncing apple mascot on the roof.
Walk up and press **F** (or tap the prompt) to shop. The pink **SHOP** button on
the left opens it when you're close, or draws a glowing path to the stand when
you're not, and shows a **!** when you can afford something.

- **Fruits:** 12 fruits from the design doc, Apple to Starfruit. Each pays more
  Juice per bounce and has a trick (bigger Perfect window, more Super BOINGs,
  higher bounces). Buying one equips it straight away, with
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
game.ReplicatedStorage.Remotes.DevCommand:FireServer("sugar") -- next Perfect fires a Mega Bounce
game.ReplicatedStorage.Remotes.DevCommand:FireServer("allFruits")
game.ReplicatedStorage.Remotes.DevCommand:FireServer("resetFruits")
game.ReplicatedStorage.Remotes.DevCommand:FireServer("resetTutorial") -- show the tutorial again
```

## Structure

- `src/shared` → ReplicatedStorage/Shared: `Config`, `Types`, `Remotes`, `Net`,
  `Util/RunLogic` (all game math, shared so client and server agree),
  `Util/RunLogic.spec` (TestEZ-style tests)
- `src/server` → ServerScriptService/Server
  - `Systems/PlayerData`: the only DataStore code. Session lock, retries with
    backoff, staggered autosave, save on leave and on shutdown, schema version.
  - `Systems/FruitRun`: the bounce (hop chain, taps, payouts, Sugar Rush,
    Mega Bounce, leg bonus), state sync.
  - `Systems/Tables`: builds a bounce stand on every station and tags it. Uses
    `Workspace/Map/Plots` if the map exists (each child Model with a Part named
    `Pad` is a station; a `BounceStand` model already there is kept), otherwise
    builds a placeholder Orchard of 12 stations.
  - `Systems/FruitStand`: builds or finds the stand, and owns every purchase
    (fruits, Ripeness, upgrades). Checks you're at the stand.
  - `Systems/Tutorial`: saves the "tutorial done" flag (the `TutorialDone` remote).
  - `Systems/DevCheats`: Studio-only QA commands.
  - `Util/RateLimit`: per-player token buckets on every remote.
- `src/client` → StarterPlayerScripts/Client
  - `Controllers/FruitController`: the player's own bouncer (client-only):
    hop chain, squash and stretch, legs that stay planted on the pad, stand
    squish, timing ring, flying legs, input. Fires `ClientState` signals
    (Slammed, Landed, Juiced, MegaBounce, SugarRush, LegPopped, LegCaught,
    Played) for effects and the tutorial.
  - `Controllers/HudController`: Juice, combo, Sugar Rush meter, TAP! prompt,
    BOING button, upgrades, feedback pop-ups.
  - `Controllers/TutorialController`: the first-time tutorial. Icon cards walk
    a new player to a stand, then through tap, hold, a Perfect, Sugar Rush and
    their first buy at the Fruit Stand. Shows once; Skip (tap twice) any time.

## Security posture

- The server owns Juice, upgrades and every price and payout. Clients only
  send "start bouncing", "tap (perfect?)", "caught a leg" and "buy upgrade <id>".
- Lockstep clock: client and server run the same hop chain from the moment the
  client starts bouncing, with a server-made seed for Super BOINGs. The server
  keeps its own clock, takes at most one tap per hop, accepts a Perfect only
  if its own landing time agrees (with 0.15 s slack for network jitter), and
  pays out itself. If the two ever disagree the client restarts the chain.
- Bouncing can only start at a station. Leg bonuses are capped at one per leg,
  only in the few seconds after a Mega Bounce.
- Known soft spots: a client can claim Perfect for any tap inside the slack
  window, and a script can tap perfectly. Both are bounded by hop time and
  rate limits, and the payout per hop is fixed.

## Checks

- Format: `stylua src`
- Lint: `selene src`
- Build: `rojo build -o BounceAFruit.rbxlx`
