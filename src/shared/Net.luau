--!strict
-- Thin wrapper around the remotes folder. The server creates every remote
-- from the list in Remotes; the client only ever waits for them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Remotes = require(script.Parent.Remotes)

local FOLDER_NAME = "Remotes"

local Net = {}

local function getFolder(): Instance
	if RunService:IsServer() then
		local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		if not folder then
			error("Net.setup() must run on the server before remotes are used")
		end
		return folder
	end
	return ReplicatedStorage:WaitForChild(FOLDER_NAME)
end

-- Server only: create the folder and every remote. Called once by init.server.
function Net.setup()
	assert(RunService:IsServer(), "Net.setup is server-only")
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	for _, name in Remotes.NAMES do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
	end
	if RunService:IsStudio() then
		for _, name in Remotes.DEV_NAMES do
			local remote = Instance.new("RemoteEvent")
			remote.Name = name
			remote.Parent = folder
		end
	end
	folder.Parent = ReplicatedStorage
end

function Net.event(name: Remotes.RemoteName): RemoteEvent
	local remote = if RunService:IsServer()
		then getFolder():FindFirstChild(name)
		else getFolder():WaitForChild(name)
	assert(remote and remote:IsA("RemoteEvent"), `missing remote {name}`)
	return remote
end

-- Returns nil outside Studio, where dev remotes do not exist.
function Net.devEvent(name: Remotes.DevRemoteName): RemoteEvent?
	if not RunService:IsStudio() then
		return nil
	end
	local remote = if RunService:IsServer()
		then getFolder():FindFirstChild(name)
		else getFolder():WaitForChild(name, 5)
	if remote and remote:IsA("RemoteEvent") then
		return remote
	end
	return nil
end

return Net
