--!strict
-- The one list of remote names. The server creates these at startup (see Net).
--   StartBounce()            client -> server  the fruit starts hopping on a stand
--   Tap(perfect: boolean, hop: number)  client -> server  turn hop `hop`'s landing into a BOING
--   CatchLeg()               client -> server  tapped a flying leg after a Mega Bounce
--   BuyUpgrade(id: string)   client -> server  (at the Fruit Stand)
--   BuyFruit(id: string)     client -> server  (at the Fruit Stand)
--   EquipFruit(id: string)   client -> server  (anywhere, fruits you own)
--   BuyRipeness(id: string)  client -> server  (at the Fruit Stand)
--   TutorialDone()           client -> server  finished or skipped the tutorial
--   StateSnapshot(snapshot)  server -> client

export type RemoteName =
	"StartBounce"
	| "Tap"
	| "CatchLeg"
	| "BuyUpgrade"
	| "BuyFruit"
	| "EquipFruit"
	| "BuyRipeness"
	| "TutorialDone"
	| "StateSnapshot"
export type DevRemoteName = "DevCommand"

local Remotes = {}

Remotes.NAMES = table.freeze({
	"StartBounce",
	"Tap",
	"CatchLeg",
	"BuyUpgrade",
	"BuyFruit",
	"EquipFruit",
	"BuyRipeness",
	"TutorialDone",
	"StateSnapshot",
}) :: { RemoteName }

-- Created only when running in Studio. See server/Systems/DevCheats.
Remotes.DEV_NAMES = table.freeze({ "DevCommand" }) :: { DevRemoteName }

return table.freeze(Remotes)
