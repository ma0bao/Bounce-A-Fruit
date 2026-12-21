--!strict
-- Sound effects for the juice layer. One table of sound ids, so swapping in
-- real uploaded sounds (rbxassetid://...) is a one-line change per sound.
-- GUESS: the rbxasset:// ids below are sounds that ship with the Roblox client.
-- They are placeholders until we upload our own cartoon sounds.

local ContentProvider = game:GetService("ContentProvider")
local SoundService = game:GetService("SoundService")

export type SoundName =
	"boing"
	| "slam"
	| "pop"
	| "chime"
	| "coin"
	| "spring"
	| "whoosh"
	| "cheer"
	| "clatter"
	| "boop"
	| "splash"
	| "fanfare"
	| "drumroll"
	| "flop"

type SoundDef = {
	id: string,
	volume: number,
	speed: number, -- base PlaybackSpeed (pitch)
	voices: number, -- most copies playing at once
}

local DEFS: { [SoundName]: SoundDef } = {
	boing = { id = "rbxasset://sounds/action_jump.mp3", volume = 0.5, speed = 1.3, voices = 4 },
	slam = { id = "rbxasset://sounds/action_jump_land.mp3", volume = 0.6, speed = 1, voices = 3 },
	pop = { id = "rbxasset://sounds/clickfast.wav", volume = 0.5, speed = 1.2, voices = 4 },
	chime = {
		id = "rbxasset://sounds/electronicpingshort.wav",
		volume = 0.45,
		speed = 1,
		voices = 4,
	},
	coin = {
		id = "rbxasset://sounds/electronicpingshort.wav",
		volume = 0.25,
		speed = 2,
		voices = 6,
	},
	spring = { id = "rbxasset://sounds/action_jump.mp3", volume = 0.8, speed = 0.7, voices = 2 },
	whoosh = { id = "rbxasset://sounds/swoosh.wav", volume = 0.6, speed = 1, voices = 2 },
	cheer = { id = "rbxasset://sounds/victory.wav", volume = 0.5, speed = 1, voices = 1 },
	clatter = { id = "rbxasset://sounds/snap.wav", volume = 0.5, speed = 1, voices = 3 },
	boop = { id = "rbxasset://sounds/button.wav", volume = 0.5, speed = 1.4, voices = 3 },
	splash = { id = "rbxasset://sounds/impact_water.mp3", volume = 0.3, speed = 1.4, voices = 3 },
	fanfare = { id = "rbxasset://sounds/victory.wav", volume = 0.6, speed = 1.1, voices = 1 },
	drumroll = { id = "rbxasset://sounds/clickfast.wav", volume = 0.3, speed = 0.8, voices = 2 },
	flop = { id = "rbxasset://sounds/action_jump_land.mp3", volume = 0.6, speed = 0.6, voices = 1 },
}

local Sfx = {}

Sfx.volume = 1 -- master volume for effects, 0..1
Sfx.enabled = true

local folder: SoundGroup? = nil
local templates: { [SoundName]: Sound } = {}
local playing: { [SoundName]: number } = {}

local function ensureFolder(): SoundGroup
	if folder then
		return folder
	end
	local group = Instance.new("SoundGroup")
	group.Name = "Effects"
	group.Volume = 1
	group.Parent = SoundService
	folder = group
	return group
end

local function template(name: SoundName): Sound
	local existing = templates[name]
	if existing then
		return existing
	end
	local def = DEFS[name]
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = def.id
	sound.Volume = def.volume
	sound.SoundGroup = ensureFolder()
	templates[name] = sound
	return sound
end

-- Play a sound. pitch multiplies the base pitch; a little random variation is
-- added so repeated sounds don't grate. Returns nothing: fire and forget.
function Sfx.play(name: SoundName, pitch: number?, volume: number?)
	if not Sfx.enabled or Sfx.volume <= 0 then
		return
	end
	local def = DEFS[name]
	if not def then
		return
	end
	local count = playing[name] or 0
	if count >= def.voices then
		return
	end
	playing[name] = count + 1

	local sound = template(name):Clone()
	sound.PlaybackSpeed = def.speed * (pitch or 1) * (0.95 + math.random() * 0.1)
	sound.Volume = def.volume * (volume or 1) * Sfx.volume
	sound.Parent = ensureFolder()

	local released = false
	local function release()
		if released then
			return
		end
		released = true
		playing[name] = math.max(0, (playing[name] or 1) - 1)
		sound:Destroy()
	end
	sound.Ended:Once(release)
	sound:Play()
	-- Safety net if Ended never fires (the sound failed to load): wait for its
	-- real length once known, else a few seconds.
	local length = if sound.IsLoaded and sound.TimeLength > 0
		then sound.TimeLength / sound.PlaybackSpeed + 0.5
		else 6
	task.delay(length, release)
end

-- Load the sounds up front so the first boing isn't late.
function Sfx.preload()
	local list: { Instance } = {}
	for name in DEFS do
		table.insert(list, template(name))
	end
	task.spawn(function()
		ContentProvider:PreloadAsync(list)
	end)
end

return Sfx
