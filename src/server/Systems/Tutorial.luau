--!strict
-- Saves the "tutorial done" flag. The client runs the tutorial itself (see
-- client/Controllers/TutorialController); the server only records that it
-- finished or was skipped, so it never shows again. Nothing here pays out,
-- so a client that fires TutorialDone early only skips its own tutorial.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)
local PlayerData = require(script.Parent.PlayerData)
local FruitRun = require(script.Parent.FruitRun)
local RateLimit = require(script.Parent.Parent.Util.RateLimit)

local Tutorial = {}

local function onTutorialDone(player: Player)
	if not RateLimit.allow(player, "TutorialDone", 1, 2) then
		return
	end
	local profile = PlayerData.get(player)
	if not profile or profile.tutorialDone then
		return
	end
	profile.tutorialDone = true
	FruitRun.sendState(player)
end

-- Studio QA (DevCheats "resetTutorial"): show the tutorial again.
function Tutorial.reset(player: Player)
	local profile = PlayerData.get(player)
	if profile then
		profile.tutorialDone = false
		FruitRun.sendState(player)
	end
end

function Tutorial.init()
	Net.event("TutorialDone").OnServerEvent:Connect(onTutorialDone)
end

return Tutorial
