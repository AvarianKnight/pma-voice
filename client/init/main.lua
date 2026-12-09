local mutedPlayers = {}

-- we can't use GetConvarInt because its not a integer, and theres no way to get a float... so use a hacky way it is!
local volumes = {
	-- people are setting this to 1 instead of 1.0 and expecting it to work.
	['radio'] = GetConvarInt('voice_defaultRadioVolume', 60) / 100,
	['secondaryRadio'] = GetConvarInt('voice_defaultSecondaryRadioVolume', GetConvarInt('voice_defaultRadioVolume', 60)) / 100,
	['call'] = getDefaultCallVolume() / 100,
	['click_on'] = GetConvarInt('voice_onClickVolume', 10) / 100,
	['click_off'] = GetConvarInt('voice_offClickVolume', 3) / 100,
}

radioEnabled, radioPressed, mode = true, false, GetConvarInt('voice_defaultVoiceMode', 2)
-- every player on any of our radios -> if they're currently talking to us, built from radioSlots
radioData = {}
callData = {}
submixIndicies = {}
--- per radio slot data
--- channel: the channel we want to be on (set as soon as we ask the server)
--- syncedChannel: the channel the members table belongs to (set once the server syncs us)
--- members: [serverId] = isTalking
--- moduleType: the volume & submix used for this radio
radioSlots = {
	[RADIO_PRIMARY] = { channel = 0, syncedChannel = 0, members = {}, moduleType = 'radio' },
	[RADIO_SECONDARY] = { channel = 0, syncedChannel = 0, members = {}, moduleType = 'secondaryRadio' },
}
-- the radio slot we're currently talking on, or nil
activeRadioSlot = nil

--- backwards compatibility, 'phone' got renamed to 'call'
local volumeTypeAliases = {
	['phone'] = 'call',
}
--- function setVolume
--- Toggles the players volume
---@param volume number between 0 and 100
---@param volumeType string the volume type (currently radio & call) to set the volume of (opt)
function setVolume(volume, volumeType)
	type_check({ volume, "number" })
	local volumeFraction = volume / 100
	volumeType = volumeTypeAliases[volumeType] or volumeType

	if volumeType then
		local volumeTbl = volumes[volumeType]
		if volumeTbl then
			LocalPlayer.state:set(volumeType, volume, true)
			if volumeType == 'call' then
				LocalPlayer.state:set('phone', volume, true)
			end
			volumes[volumeType] = volumeFraction
			resyncVolume(volumeType, volumeFraction)
		else
			error(('setVolume got a invalid volume type %s'):format(volumeType))
		end
	else
		for volumeType, _ in pairs(volumes) do
			volumes[volumeType] = volumeFraction
			LocalPlayer.state:set(volumeType, volume, true)
		end
		LocalPlayer.state:set('phone', volume, true)
		resyncVolume("all", volumeFraction)
	end
end

exports('setRadioVolume', function(vol)
	setVolume(vol, 'radio')
end)
exports('getRadioVolume', function()
	return volumes['radio'] * 100
end)
exports('setSecondaryRadioVolume', function(vol)
	setVolume(vol, 'secondaryRadio')
end)
exports('getSecondaryRadioVolume', function()
	return volumes['secondaryRadio'] * 100
end)
exports("setCallVolume", function(vol)
	setVolume(vol, 'call')
end)
exports('getCallVolume', function()
	return volumes['call'] * 100
end)
exports('setMicClickOnVolume', function(vol)
	setVolume(vol, 'click_on')
end)
exports('getMicClickOnVolume', function()
	return volumes['click_on'] * 100
end)
exports('setMicClickOffVolume', function(vol)
	setVolume(vol, 'click_off')
end)
exports('getMicClickOffVolume', function()
	return volumes['click_off'] * 100
end)


-- default submix incase people want to fiddle with it.
-- freq_low = 389.0
-- freq_hi = 3248.0
-- fudge = 0.0
-- rm_mod_freq = 0.0
-- rm_mix = 0.16
-- o_freq_lo = 348.0
-- o_freq_hi = 4900.0

local radioEffectId = CreateAudioSubmix('Radio')
SetAudioSubmixEffectRadioFx(radioEffectId, 0)
-- This is a GetHashKey on purpose, backticks break treesitter in nvim :|
SetAudioSubmixEffectParamInt(radioEffectId, 0, GetHashKey('default'), 1)
SetAudioSubmixOutputVolumes(
	radioEffectId,
	0,
	1.0 --[[ frontLeftVolume ]],
	0.25 --[[ frontRightVolume ]],
	0.0 --[[ rearLeftVolume ]],
	0.0 --[[ rearRightVolume ]],
	1.0 --[[ channel5Volume ]],
	1.0 --[[ channel6Volume ]]
)
AddAudioSubmixOutput(radioEffectId, 0)
submixIndicies['radio'] = radioEffectId

-- the secondary radio uses the same effect, but by default its mirrored (louder on the right side)
-- so players can tell which radio someone is talking on, set `voice_mirrorSecondaryRadio` to 0 to disable this.
local mirrorSecondaryRadio = GetConvarInt('voice_mirrorSecondaryRadio', 1) == 1
local secondaryRadioEffectId = CreateAudioSubmix('SecondaryRadio')
SetAudioSubmixEffectRadioFx(secondaryRadioEffectId, 0)
SetAudioSubmixEffectParamInt(secondaryRadioEffectId, 0, GetHashKey('default'), 1)
SetAudioSubmixOutputVolumes(
	secondaryRadioEffectId,
	0,
	mirrorSecondaryRadio and 0.25 or 1.0 --[[ frontLeftVolume ]],
	mirrorSecondaryRadio and 1.0 or 0.25 --[[ frontRightVolume ]],
	0.0 --[[ rearLeftVolume ]],
	0.0 --[[ rearRightVolume ]],
	1.0 --[[ channel5Volume ]],
	1.0 --[[ channel6Volume ]]
)
AddAudioSubmixOutput(secondaryRadioEffectId, 0)
submixIndicies['secondaryRadio'] = secondaryRadioEffectId

local callEffectId = CreateAudioSubmix('Call')
SetAudioSubmixOutputVolumes(
	callEffectId,
	1,
	0.10 --[[ frontLeftVolume ]],
	0.50 --[[ frontRightVolume ]],
	0.0 --[[ rearLeftVolume ]],
	0.0 --[[ rearRightVolume ]],
	1.0 --[[ channel5Volume ]],
	1.0 --[[ channel6Volume ]]
)
AddAudioSubmixOutput(callEffectId, 1)
submixIndicies['call'] = callEffectId

-- Callback is expected to return data in an array, this is for compatibility sake with js, index 0 should be the name and index 1 should be the submixId
-- the callback is sent the effectSlot it can register to, not sure if this is needed, but its here for safety
exports("registerCustomSubmix", function(callback)
	local submixTable = callback()
	type_check({ submixTable, "table" })
	local submixName, submixId = submixTable[1], submixTable[2]
	type_check({ submixName, "string" }, { submixId, "number" })
	logger.info("Creating submix %s with submixId %s", submixName, submixId)
	submixIndicies[submixName] = submixId
end)
TriggerEvent("pma-voice:registerCustomSubmixes")

--- export setEffectSubmix
--- Sets a user defined audio submix for radio and phonecall effects
---@param type string either "call", "radio" or "secondaryRadio"
---@param effectId number submix id returned from CREATE_AUDIO_SUBMIX
exports("setEffectSubmix", function(type, effectId)
	type_check({ type, "string" }, { effectId, "number" })
	type = volumeTypeAliases[type] or type
	if submixIndicies[type] then
		submixIndicies[type] = effectId
	end
end)

function restoreDefaultSubmix(plyServerId)
	local submix = Player(plyServerId).state.submix
	local submixEffect = submixIndicies[submix]
	if not submix or not submixEffect then
		MumbleSetSubmixForServerId(plyServerId, -1)
		return
	end
	MumbleSetSubmixForServerId(plyServerId, submixEffect)
end

-- used to prevent a race condition if they talk again afterwards, which would lead to their voice going to default.
local disableSubmixReset = {}
--- function toggleVoice
--- Toggles the players voice
---@param plySource number the players server id to override the volume for
---@param enabled boolean if the players voice is getting activated or deactivated
---@param moduleType string the volume & submix to use for the voice.
function toggleVoice(plySource, enabled, moduleType)
	if mutedPlayers[plySource] then return end
	logger.verbose('[main] Updating %s to talking: %s with submix %s', plySource, enabled, moduleType)
	local distance = currentTargets[plySource]
	if enabled and (not distance or distance > 4.0) then
		MumbleSetVolumeOverrideByServerId(plySource, enabled and volumes[moduleType])
		if GetConvarInt('voice_enableSubmix', 1) == 1 then
			if moduleType then
				disableSubmixReset[plySource] = true
				if submixIndicies[moduleType] then
					MumbleSetSubmixForServerId(plySource, submixIndicies[moduleType])
				end
			else
				restoreDefaultSubmix(plySource)
			end
		end
	elseif not enabled then
		if GetConvarInt('voice_enableSubmix', 1) == 1 then
			-- garbage collect it
			disableSubmixReset[plySource] = nil
			SetTimeout(250, function()
				if not disableSubmixReset[plySource] then
					restoreDefaultSubmix(plySource)
				end
			end)
		end
		MumbleSetVolumeOverrideByServerId(plySource, -1.0)
	end
end

--- updates a players voice, radio talking wins over calls, if they're in neither their voice gets reset
---@param plySource number the players server id
function updatePlayerVoice(plySource)
	if plySource == playerServerId then return end
	local moduleType = isRadioEnabled() and getRadioTalkingType(plySource)
	if moduleType then
		toggleVoice(plySource, true, moduleType)
	elseif callData[plySource] then
		toggleVoice(plySource, true, 'call')
	else
		toggleVoice(plySource, false, 'radio')
	end
end

--- resyncs the call/radio/etc volume to the new volume
--- volumes[] is already updated at this point, so we just have to re-apply everyones voice
function resyncVolume(_volumeType, _newVolume)
	for tgt, _ in pairs(radioData) do
		updatePlayerVoice(tgt)
	end
	for tgt, _ in pairs(callData) do
		if radioData[tgt] == nil then
			updatePlayerVoice(tgt)
		end
	end
end

---Adds players voices to the local players listen channels allowing them to
---communicate at long range, ignoring proximity range.
---
---@diagnostic disable-next-line: undefined-doc-param
---@param targets table expects multiple tables to be sent over
function addVoiceTargets(...)
	local targets = { ... }
	local addedPlayers = {
		[playerServerId] = true
	}

	for i = 1, #targets do
		for id, _ in pairs(targets[i]) do
			-- we don't want to log ourself, or listen to ourself
			if addedPlayers[id] and id ~= playerServerId then
				logger.verbose('[main] %s is already target don\'t re-add', id)
				goto skip_loop
			end
			if not addedPlayers[id] then
				logger.verbose('[main] Adding %s as a voice target', id)
				addedPlayers[id] = true
				MumbleAddVoiceTargetPlayerByServerId(voiceTarget, id)
			end
			::skip_loop::
		end
	end
end

--- function playMicClicks
---plays the mic click if the player has them enabled.
---@param clickType boolean whether to play the 'on' or 'off' click.
function playMicClicks(clickType)
	if micClicks ~= true then return logger.verbose("Not playing mic clicks because client has them disabled") end
	-- TODO: Add customizable radio click volumes
	sendUIMessage({
		sound = (clickType and "audio_on" or "audio_off"),
		volume = (clickType and volumes['click_on'] or volumes['click_off'])
	})
end

--- check if player is muted
exports('isPlayerMuted', function(source)
	return mutedPlayers[source]
end)

--- getter for mutedPlayers
exports('getMutedPlayers', function()
	return mutedPlayers
end)

--- toggles the targeted player muted
---@param source number the player to mute
function toggleMutePlayer(source)
	if mutedPlayers[source] then
		mutedPlayers[source] = nil
		MumbleSetVolumeOverrideByServerId(source, -1.0)
	else
		mutedPlayers[source] = true
		MumbleSetVolumeOverrideByServerId(source, 0.0)
	end
end

exports('toggleMutePlayer', toggleMutePlayer)

--- function setVoiceProperty
--- sets the specified voice property
---@param type string what voice property you want to change (only takes 'radioEnabled' and 'micClicks')
---@param value any the value to set the type to.
function setVoiceProperty(type, value)
	if type == "radioEnabled" then
		radioEnabled = value
		handleRadioEnabledChanged(value)
		sendUIMessage({
			radioEnabled = value
		})
	elseif type == "micClicks" then
		micClicks = value == true or value == "true"
		SetResourceKvp('pma-voice_enableMicClicks', tostring(micClicks))
	end
end

exports('setVoiceProperty', setVoiceProperty)
-- compatibility
exports('SetMumbleProperty', setVoiceProperty)
exports('SetTokoProperty', setVoiceProperty)


-- cache their external servers so if it changes in runtime we can reconnect the client.
local externalAddress = ''
local externalPort = 0
CreateThread(function()
	while true do
		Wait(500)
		-- only change if what we have doesn't match the cache
		if GetConvar('voice_externalAddress', '') ~= externalAddress or GetConvarInt('voice_externalPort', 0) ~= externalPort then
			externalAddress = GetConvar('voice_externalAddress', '')
			externalPort = GetConvarInt('voice_externalPort', 0)
			MumbleSetServerAddress(GetConvar('voice_externalAddress', ''), GetConvarInt('voice_externalPort', 0))
		end
	end
end)


if gameVersion == 'redm' then
	function on_key_up() end

	local KEY_F11 = 0x7A

	RegisterRawKeymap("pma-voice_proximityCycle", on_key_up, function()
		ExecuteCommand('cycleproximity')
	end, KEY_F11, true)

	local KEY_LEFT_ALT = 0xA4

	RegisterRawKeymap("pma-voice_radioTalk", function()
			ExecuteCommand('+radiotalk')
	end, function()
			ExecuteCommand('-radiotalk')
	end, KEY_LEFT_ALT, true)
end

--- handles initializiation for whenever radio or call data changes
--- calls should always be last because they're assumed to always be enabled so
--- theres no delay in talking.
function handleRadioAndCallInit()
	for tgt, _ in pairs(radioData) do
		updatePlayerVoice(tgt)
	end

	for tgt, _ in pairs(callData) do
		if radioData[tgt] == nil then
			updatePlayerVoice(tgt)
		end
	end
end
