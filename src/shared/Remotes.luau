--!strict
-- The one list of remote names. The server creates these at startup (see Net).
--   Bounce(perfect: boolean)   client -> server  tap to launch or bounce
--   Stab()                     client -> server  tap the fruit in the air to throw a fork
--   JuiceIt()                  client -> server  cash in the run
--   BuyUpgrade(id: string)     client -> server
--   StateSnapshot(snapshot)    server -> client

export type RemoteName = "Bounce" | "Stab" | "JuiceIt" | "BuyUpgrade" | "StateSnapshot"
export type DevRemoteName = "DevCommand"

local Remotes = {}

Remotes.NAMES =
	table.freeze({ "Bounce", "Stab", "JuiceIt", "BuyUpgrade", "StateSnapshot" }) :: { RemoteName }

-- Created only when running in Studio. See server/Systems/DevCheats.
Remotes.DEV_NAMES = table.freeze({ "DevCommand" }) :: { DevRemoteName }

return table.freeze(Remotes)
