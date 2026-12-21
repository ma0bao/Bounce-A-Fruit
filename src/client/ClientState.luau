--!strict
-- Latest server snapshot plus local bounce events, shared by controllers.
-- Rendering only: nothing here is authoritative.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Types = require(ReplicatedStorage.Shared.Types)

-- Short pop-up texts the HUD knows how to show.
export type FeedbackKind = "perfect" | "good" | "super" | "mega" | "noTable"

-- What a landing turned into.
export type LandingKind = "perfect" | "good" | "idle" | "super"

-- Tutorial moments, fired by FruitController and read by TutorialController:
--   boing       the player's tap launched the fruit
--   perfect     a tap landed in the Perfect window
--   megaBounce  Sugar Rush filled and fired a Mega Bounce
--   legPopped   a catchable leg flew off
--   legCaught   the player caught a flying leg
export type PlayedKind = "boing" | "perfect" | "megaBounce" | "legPopped" | "legCaught"

local ClientState = {}

ClientState.snapshot = nil :: Types.StateSnapshot?
ClientState.Changed = Signal.new() :: Signal.Signal<Types.StateSnapshot, Types.StateSnapshot?>
ClientState.Feedback = Signal.new() :: Signal.Signal<FeedbackKind>

-- os.clock() time the current Mega rush ends (0 when none). For trails and coin rain.
ClientState.megaUntil = 0

-- Bounce events for effects and the tutorial (fired by FruitController, local only).
ClientState.Slammed = Signal.new() :: Signal.Signal<Vector3, number> -- first BOING from idle hops: position, 1
ClientState.Landed = Signal.new() :: Signal.Signal<Vector3, LandingKind> -- each landing: where, and what it became
ClientState.Juiced = Signal.new() :: Signal.Signal<Vector3, number> -- each payout (predicted): where, how much
ClientState.MegaBounce = Signal.new() :: Signal.Signal<Vector3>
ClientState.SugarRush = Signal.new() :: Signal.Signal<number> -- meter 0..1 whenever it changes
ClientState.LegPopped = Signal.new() :: Signal.Signal<BasePart> -- each flying leg (tappable) as it flies off
ClientState.LegCaught = Signal.new() :: Signal.Signal<Vector3, number> -- tapped a flying leg: where, bonus
ClientState.Played = Signal.new() :: Signal.Signal<PlayedKind>

Net.event("StateSnapshot").OnClientEvent:Connect(function(snapshot: Types.StateSnapshot)
	local previous = ClientState.snapshot
	ClientState.snapshot = snapshot
	ClientState.Changed:Fire(snapshot, previous)
end)

return ClientState
