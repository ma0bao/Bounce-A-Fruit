--!strict
-- The one list of remote names. The server creates these at startup (see Net).
--   ChargeStart()            client -> server  started holding Slam (server times the hold)
--   Slam()                   client -> server  released Slam
--   Reslam(perfect: boolean) client -> server  tapped as the fruit lands
--   Catch()                  client -> server  bank the pot
--   Repair()                 client -> server  refit popped legs between runs
--   BuyUpgrade(id: string)   client -> server
--   TutorialDone()           client -> server  finished or skipped the tutorial
--   StateSnapshot(snapshot)  server -> client

export type RemoteName =
	"ChargeStart"
	| "Slam"
	| "Reslam"
	| "Catch"
	| "Repair"
	| "BuyUpgrade"
	| "TutorialDone"
	| "StateSnapshot"
export type DevRemoteName = "DevCommand"

local Remotes = {}

Remotes.NAMES = table.freeze({
	"ChargeStart",
	"Slam",
	"Reslam",
	"Catch",
	"Repair",
	"BuyUpgrade",
	"TutorialDone",
	"StateSnapshot",
}) :: { RemoteName }

-- Created only when running in Studio. See server/Systems/DevCheats.
Remotes.DEV_NAMES = table.freeze({ "DevCommand" }) :: { DevRemoteName }

return table.freeze(Remotes)
