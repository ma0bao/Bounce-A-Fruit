--!strict
-- Player persistence. The ONLY module that talks to DataStoreService.
-- Gameplay code reads and mutates the in-memory profile from PlayerData.get();
-- this module loads it (with a session lock), autosaves it, and saves on leave
-- and on server shutdown.
--
-- Hand-rolled on purpose so the prototype has zero dependencies. If the game
-- grows, swapping this for ProfileStore (wally: loleris/profilestore) is a
-- good idea; keep the same get()/ProfileLoaded API and nothing else changes.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Fruits = require(ReplicatedStorage.Shared.Fruits)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Types = require(ReplicatedStorage.Shared.Types)

type PlayerProfile = Types.PlayerProfile

type Session = {
	profile: PlayerProfile,
	persist: boolean, -- false only for the Studio fallback (no API access)
	busy: boolean, -- a write is in flight
	released: boolean, -- leaving; gameplay must stop touching the profile
	nextSaveAt: number,
}

type ClaimResult = "ok" | "locked" | "future" | "error"

local STORE_NAME = "PlayerData_v1"
local CURRENT_VERSION = 4
local LOCK_STALE_SECONDS = Config.AUTOSAVE_INTERVAL * 3
local LOCKED_ATTEMPTS = 5
local LOCKED_RETRY_DELAY = 4
local SHUTDOWN_WAIT = 25

-- game.JobId is empty in Studio; any unique id per server works for the lock.
local SERVER_ID = if game.JobId ~= ""
	then game.JobId
	else "studio-" .. HttpService:GenerateGUID(false)

local IS_STUDIO = RunService:IsStudio()

local store: DataStore? = nil
local sessions: { [Player]: Session } = {}
local inFlight = 0 -- loads and releases that shutdown must wait for

local PlayerData = {}

PlayerData.ProfileLoaded = Signal.new() :: Signal.Signal<Player, PlayerProfile>

-- Schema ----------------------------------------------------------------------

local function makeDefault(): PlayerProfile
	return {
		version = CURRENT_VERSION,
		juice = 0,
		upgrades = {},
		totalJuiced = 0,
		bestHeight = 0,
		equippedFruit = Fruits.STARTER,
		ownedFruits = {},
		ripeness = {},
		fruitBounces = {},
		tutorialDone = false,
	}
end

-- [fromVersion] = function(data) -> data. Add one per schema change.
local MIGRATIONS: { [number]: (any) -> any } = {
	-- v1 -> v2: the fork-throwing prototype became the slam loop. Its upgrades
	-- (ForkMaterial, Quiver, Springiness) no longer exist; Juice carries over.
	[1] = function(data)
		data.upgrades = {}
		data.bestPayout = nil
		return data
	end,
	-- v2 -> v3: tap-to-BOING. Legs are never lost now, and Grip is gone.
	[2] = function(data)
		data.legs = nil
		if typeof(data.upgrades) == "table" then
			data.upgrades.Grip = nil
		end
		return data
	end,
	-- v3 -> v4: the Fruit Stand. Everyone starts with the Apple equipped;
	-- sanitize() fills the new fields, so nothing to move.
	[3] = function(data)
		return data
	end,
}

local function isCount(value: unknown): boolean
	return typeof(value) == "number"
		and value == value
		and value >= 0
		and value < math.huge
		and value == math.floor(value)
end

local function isAmount(value: unknown): boolean
	return typeof(value) == "number" and value == value and value >= 0 and value < math.huge
end

-- Returns nil if the data was written by a newer server version.
local function migrate(data: any): any?
	if typeof(data) ~= "table" or typeof(data.version) ~= "number" then
		-- Unreadable shape: start from defaults rather than crash the load.
		warn("[PlayerData] stored profile had no version; using defaults")
		return makeDefault()
	end
	if data.version > CURRENT_VERSION then
		return nil
	end
	while data.version < CURRENT_VERSION do
		local step = MIGRATIONS[data.version]
		if not step then
			error(`missing migration from v{data.version}`)
		end
		data = step(data)
		data.version += 1
	end
	return data
end

-- Copy only known, valid fields into a fresh profile.
local function sanitize(data: any): PlayerProfile
	local profile = makeDefault()
	-- Juice can be fractional: payouts scale with height and fruit value.
	if isAmount(data.juice) then
		profile.juice = data.juice
	end
	if isAmount(data.totalJuiced) then
		profile.totalJuiced = data.totalJuiced
	end
	if
		typeof(data.bestHeight) == "number"
		and data.bestHeight == data.bestHeight
		and data.bestHeight >= 0
	then
		profile.bestHeight = math.min(data.bestHeight, Config.MAX_BOUNCE_HEIGHT)
	end
	if typeof(data.tutorialDone) == "boolean" then
		profile.tutorialDone = data.tutorialDone
	else
		-- Saved before the tutorial existed: anyone who has banked Juice knows the game.
		profile.tutorialDone = profile.totalJuiced > 0
	end
	if typeof(data.upgrades) == "table" then
		for id, def in Config.UPGRADES :: any do
			local level = data.upgrades[id]
			if isCount(level) then
				profile.upgrades[id] = math.min(level, def.maxLevel)
			end
		end
	end
	-- Fruit Stand: only known fruit ids, only counts, Ripeness capped.
	if typeof(data.ownedFruits) == "table" then
		for _, fruit in Fruits.LIST do
			if data.ownedFruits[fruit.id] == true and fruit.id ~= Fruits.STARTER then
				profile.ownedFruits[fruit.id] = true
			end
		end
	end
	if typeof(data.ripeness) == "table" then
		for _, fruit in Fruits.LIST do
			local level = data.ripeness[fruit.id]
			if isCount(level) and level > 0 then
				profile.ripeness[fruit.id] = math.min(level, Fruits.MAX_RIPENESS)
			end
		end
	end
	if typeof(data.fruitBounces) == "table" then
		for _, fruit in Fruits.LIST do
			local count = data.fruitBounces[fruit.id]
			if isCount(count) and count > 0 then
				profile.fruitBounces[fruit.id] = count
			end
		end
	end
	if
		typeof(data.equippedFruit) == "string"
		and Fruits.get(data.equippedFruit) ~= nil
		and (data.equippedFruit == Fruits.STARTER or profile.ownedFruits[data.equippedFruit])
	then
		profile.equippedFruit = data.equippedFruit
	end
	return profile
end

local function deepCopy<T>(value: T): T
	if typeof(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value :: any do
		copy[k] = deepCopy(v)
	end
	return copy :: any
end

-- DataStore helpers -----------------------------------------------------------

local function keyFor(player: Player): string
	return `player_{player.UserId}`
end

local function withRetry(attempts: number, label: string, fn: () -> ()): boolean
	local delaySeconds = 1
	for attempt = 1, attempts do
		local ok, err = pcall(fn)
		if ok then
			return true
		end
		warn(`[PlayerData] {label} attempt {attempt}/{attempts} failed: {err}`)
		if attempt < attempts then
			task.wait(delaySeconds)
			delaySeconds = math.min(delaySeconds * 2, 16)
		end
	end
	return false
end

-- Atomically read the profile and take the session lock in one UpdateAsync.
local function claim(player: Player): (ClaimResult, PlayerProfile?)
	local activeStore = store
	if not activeStore then
		return "error", nil
	end

	local result: ClaimResult = "error"
	local loaded: PlayerProfile? = nil

	local ok = withRetry(4, `load {player.UserId}`, function()
		activeStore:UpdateAsync(keyFor(player), function(old: any)
			-- Never yield in here. It may run more than once.
			result = "error"
			loaded = nil

			local lock = if typeof(old) == "table" then old.lock else nil
			if
				typeof(lock) == "table"
				and lock.jobId ~= SERVER_ID
				and os.time() - (tonumber(lock.time) or 0) < LOCK_STALE_SECONDS
			then
				result = "locked"
				return nil -- abort: another server still owns this profile
			end

			local stored = if typeof(old) == "table" and old.data ~= nil
				then old.data
				else makeDefault()
			local migrated = migrate(stored)
			if migrated == nil then
				result = "future"
				return nil
			end

			local profile = sanitize(migrated)
			result = "ok"
			loaded = profile
			return {
				data = profile,
				lock = { jobId = SERVER_ID, time = os.time() },
			}
		end)
	end)

	if not ok then
		return "error", nil
	end
	return result, loaded
end

-- Write the profile. `release` also clears the lock (leave / shutdown).
local function write(player: Player, session: Session, release: boolean): boolean
	if not session.persist then
		return true
	end
	local activeStore = store
	if not activeStore then
		return false
	end

	local snapshot = deepCopy(session.profile)
	local lostLock = false

	local ok = withRetry(if release then 5 else 3, `save {player.UserId}`, function()
		activeStore:UpdateAsync(keyFor(player), function(old: any)
			lostLock = false
			local lock = if typeof(old) == "table" then old.lock else nil
			if typeof(lock) == "table" and lock.jobId ~= SERVER_ID then
				-- Another server took over (our lock went stale). Never overwrite it.
				lostLock = true
				return nil
			end
			return {
				data = snapshot,
				lock = if release then nil else { jobId = SERVER_ID, time = os.time() },
			}
		end)
	end)

	if lostLock then
		warn(`[PlayerData] lost session lock for {player.UserId}; save skipped`)
		return false
	end
	return ok
end

-- Lifecycle -------------------------------------------------------------------

local function releaseSession(player: Player)
	local session = sessions[player]
	if not session or session.released then
		return
	end
	session.released = true
	inFlight += 1

	while session.busy do
		task.wait()
	end
	session.busy = true
	write(player, session, true)
	session.busy = false

	sessions[player] = nil
	inFlight -= 1
end

local function onPlayerAdded(player: Player)
	inFlight += 1

	local result: ClaimResult = "error"
	local profile: PlayerProfile? = nil
	for attempt = 1, LOCKED_ATTEMPTS do
		result, profile = claim(player)
		if result ~= "locked" or attempt == LOCKED_ATTEMPTS or player.Parent == nil then
			break
		end
		-- Their previous server is probably still saving. Give it a moment.
		task.wait(LOCKED_RETRY_DELAY)
	end

	local persist = true
	if result ~= "ok" or profile == nil then
		if IS_STUDIO and result == "error" then
			-- Usually "Enable Studio Access to API Services" is off, or the place
			-- is unpublished. Let the playtest run, but nothing will be saved.
			warn("[PlayerData] DataStore unavailable in Studio; this session will NOT save")
			profile = makeDefault()
			persist = false
		else
			-- Never play on a default profile over real data: the next save
			-- would wipe it. Kick instead.
			local reason = if result == "locked"
				then "Your data is still saving from another server. Please rejoin in a moment."
				elseif result == "future" then "This server is out of date. Please rejoin."
				else "Your data couldn't load. Please rejoin."
			if player.Parent then
				player:Kick(reason)
			end
			inFlight -= 1
			return
		end
	end

	local loadedProfile = profile :: PlayerProfile
	local session: Session = {
		profile = loadedProfile,
		persist = persist,
		busy = false,
		released = false,
		nextSaveAt = os.clock()
			+ Config.AUTOSAVE_INTERVAL
			+ (player.UserId % Config.AUTOSAVE_INTERVAL),
	}
	sessions[player] = session
	inFlight -= 1

	if player.Parent == nil then
		-- Left while we were loading: hand the lock straight back.
		releaseSession(player)
		return
	end

	PlayerData.ProfileLoaded:Fire(player, loadedProfile)
end

local function autosaveTick()
	local now = os.clock()
	for player, session in sessions do
		if not session.released and not session.busy and now >= session.nextSaveAt then
			session.busy = true
			session.nextSaveAt = now + Config.AUTOSAVE_INTERVAL
			task.spawn(function()
				write(player, session, false)
				session.busy = false
			end)
		end
	end
end

-- Public API ------------------------------------------------------------------

-- The live profile, or nil if not loaded yet or already leaving.
function PlayerData.get(player: Player): PlayerProfile?
	local session = sessions[player]
	if not session or session.released then
		return nil
	end
	return session.profile
end

function PlayerData.isPersistent(player: Player): boolean
	local session = sessions[player]
	return session ~= nil and session.persist
end

function PlayerData.init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		store = result
	else
		warn(`[PlayerData] could not open DataStore: {result}`)
	end
end

function PlayerData.start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(releaseSession)
	-- Players who joined before this ran (common in Studio).
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	game:BindToClose(function()
		for player in sessions do
			task.spawn(releaseSession, player)
		end
		local deadline = os.clock() + SHUTDOWN_WAIT
		while inFlight > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)

	while true do
		task.wait(1)
		autosaveTick()
	end
end

return PlayerData
