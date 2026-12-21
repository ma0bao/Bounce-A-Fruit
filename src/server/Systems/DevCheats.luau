--!strict
-- QA commands for playtesting. The remote only exists in Studio (see Net), so
-- none of this is reachable in a live server.
-- From the client in Studio (Command Bar, set to Client):
--   game.ReplicatedStorage.Remotes.DevCommand:FireServer("grant", 10000)
--   game.ReplicatedStorage.Remotes.DevCommand:FireServer("maxUpgrades")
--   game.ReplicatedStorage.Remotes.DevCommand:FireServer("resetUpgrades")
--   game.ReplicatedStorage.Remotes.DevCommand:FireServer("sugar") -- next Perfect fires a Mega Bounce
--   game.ReplicatedStorage.Remotes.DevCommand:FireServer("allFruits")
--   game.ReplicatedStorage.Remotes.DevCommand:FireServer("resetFruits")
--   game.ReplicatedStorage.Remotes.DevCommand:FireServer("resetTutorial")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Net = require(ReplicatedStorage.Shared.Net)
local FruitRun = require(script.Parent.FruitRun)
local FruitStand = require(script.Parent.FruitStand)
local Tutorial = require(script.Parent.Tutorial)

local MAX_GRANT = 1e12

local DevCheats = {}

local function onCommand(player: Player, command: unknown, amount: unknown)
	if not RunService:IsStudio() then
		return
	end
	if typeof(command) ~= "string" then
		return
	end
	if command == "grant" then
		if typeof(amount) ~= "number" or amount ~= amount or math.abs(amount) > MAX_GRANT then
			return
		end
		FruitRun.grantJuice(player, math.floor(amount))
	elseif command == "maxUpgrades" then
		FruitRun.setAllUpgrades(player, true)
	elseif command == "resetUpgrades" then
		FruitRun.setAllUpgrades(player, false)
	elseif command == "sugar" then
		FruitRun.fillSugar(player)
	elseif command == "allFruits" then
		FruitStand.setAllFruits(player, true)
	elseif command == "resetFruits" then
		FruitStand.setAllFruits(player, false)
	elseif command == "resetTutorial" then
		Tutorial.reset(player)
	end
end

function DevCheats.init()
	local remote = Net.devEvent("DevCommand")
	if remote then
		remote.OnServerEvent:Connect(onCommand)
		warn("[DevCheats] Studio QA commands enabled")
	end
end

return DevCheats
