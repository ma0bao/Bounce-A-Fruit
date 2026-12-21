--!strict
-- Loads the fork and spoon leg meshes (imported from Blender and uploaded to
-- the game owner's account) and puts them in ReplicatedStorage.Assets as
-- ForkLeg and SpoonLeg, for FruitController to clone. The .rbxm copies in
-- /assets are the source; Rojo can't read Studio's newest .rbxm format yet,
-- so the parts are made here from their asset ids instead.
--
-- If loading fails (no network in Studio, or the place belongs to someone who
-- can't use these assets), nothing is added and the client keeps building
-- forks from parts.

local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TEXTURE = "rbxassetid://116648304698738" -- black plastic, shared by both

local MESHES = {
	{ name = "ForkLeg", mesh = "rbxassetid://73524062880467" },
	{ name = "SpoonLeg", mesh = "rbxassetid://90911918102865" },
}

local LegMeshes = {}

-- Newer engines take a Content value here; older ones took the id string.
-- selene: allow(undefined_variable)
local ContentGlobal: any = Content

local function createMeshPart(meshId: string): MeshPart
	local id: any = if ContentGlobal then ContentGlobal.fromUri(meshId) else meshId
	return (AssetService :: any):CreateMeshPartAsync(id)
end

function LegMeshes.start()
	local folder = ReplicatedStorage:FindFirstChild("Assets")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Assets"
		folder.Parent = ReplicatedStorage
	end
	for _, entry in MESHES do
		if folder:FindFirstChild(entry.name) then
			continue
		end
		local ok, result = pcall(createMeshPart, entry.mesh)
		if not ok then
			warn(`[LegMeshes] couldn't load {entry.name}; using part-built legs: {result}`)
			continue
		end
		local part = result :: MeshPart
		part.Name = entry.name
		part.TextureID = TEXTURE
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.Parent = folder
	end
end

return LegMeshes
