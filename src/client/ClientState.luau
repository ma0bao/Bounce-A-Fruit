--!strict
-- Latest server snapshot plus local feedback events, shared by controllers.
-- Rendering only: nothing here is authoritative.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Types = require(ReplicatedStorage.Shared.Types)

-- Feedback kinds the HUD knows how to show.
export type FeedbackKind =
	"perfect"
	| "good"
	| "crit"
	| "goldenBounce"
	| "pop"
	| "flop"
	| "settle"
	| "noTable"
	| "needRepair"

-- Play moments in the design doc's words. Fired by whichever controller owns
-- the bounce, read by the tutorial. One line at each place they happen:
--   boing       the fruit was launched by the player (any tap that bounces it)
--   perfect     a tap landed in the Perfect window
--   megaBounce  the big payoff bounce (Sugar Rush full; Golden Bounce for now)
--   legPopped   a leg flew off and can be caught (not fired yet: today's popped
--               legs can't be caught, so the tutorial shouldn't say "tap the fork")
--   legCaught   the player caught a flying leg
export type PlayEvent = "boing" | "perfect" | "megaBounce" | "legPopped" | "legCaught"

local ClientState = {}

ClientState.snapshot = nil :: Types.StateSnapshot?
ClientState.Changed = Signal.new() :: Signal.Signal<Types.StateSnapshot, Types.StateSnapshot?>
ClientState.Feedback = Signal.new() :: Signal.Signal<FeedbackKind>
ClientState.Played = Signal.new() :: Signal.Signal<PlayEvent>

-- Asked by the HUD (Juice It) so the fruit snaps back without waiting.
ClientState.ResetFruit = Signal.new() :: Signal.Signal<()>

Net.event("StateSnapshot").OnClientEvent:Connect(function(snapshot: Types.StateSnapshot)
	local previous = ClientState.snapshot
	ClientState.snapshot = snapshot
	ClientState.Changed:Fire(snapshot, previous)
end)

return ClientState
