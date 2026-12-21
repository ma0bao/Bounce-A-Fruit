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

local ClientState = {}

ClientState.snapshot = nil :: Types.StateSnapshot?
ClientState.Changed = Signal.new() :: Signal.Signal<Types.StateSnapshot, Types.StateSnapshot?>
ClientState.Feedback = Signal.new() :: Signal.Signal<FeedbackKind>

-- Asked by the HUD (Juice It) so the fruit snaps back without waiting.
ClientState.ResetFruit = Signal.new() :: Signal.Signal<()>

Net.event("StateSnapshot").OnClientEvent:Connect(function(snapshot: Types.StateSnapshot)
	local previous = ClientState.snapshot
	ClientState.snapshot = snapshot
	ClientState.Changed:Fire(snapshot, previous)
end)

return ClientState
