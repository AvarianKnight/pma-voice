
local msgpack_pack_args = msgpack.pack_args

local radioChecks = {}

--- checks if the player can join the channel specified
--- @param source number the source of the player
--- @param radioChannel number the channel they're trying to join
--- @return boolean if the user can join the channel
function canJoinChannel(source, radioChannel)
	if radioChecks[radioChannel] then
		return radioChecks[radioChannel](source)
	end
	return true
end

--- adds a check to the channel, function is expected to return a boolean of true or false
---@param channel number the channel to add a check to
---@param cb function the function to execute the check on
function addChannelCheck(channel, cb)
	local channelType = type(channel)
	local cbType = type(cb)
	if channelType ~= "number" then
		error(("'channel' expected 'number' got '%s'"):format(channelType))
	end
	if cbType ~= 'table' or not cb.__cfx_functionReference then
		error(("'cb' expected 'function' got '%s'"):format(cbType))
	end
	radioChecks[channel] = cb
	logger.info("%s added a check to channel %s", GetInvokingResource(), channel)
end

exports('addChannelCheck', addChannelCheck)

--- removes any check for the channel
---@param channel number the channel to add a check to
function removeChannelCheck(channel)
	local channelType = type(channel)
	if channelType ~= "number" then
		error(("'channel' expected 'number' got '%s'"):format(channelType))
	end
	radioChecks[channel] = nil
	logger.info("%s removed check for channel %s", GetInvokingResource(), channel)
end

exports("removeChannelCheck", removeChannelCheck)

local function radioNameGetter_orig(source)
	return GetPlayerName(source)
end
local radioNameGetter = radioNameGetter_orig

--- triggers an event for all of the players in the table while only doing msgpack
--- serialization once
local function triggerEventForRadioChannel(eventName, radioTbl, ...)
		local payload = msgpack_pack_args(...)
		for player, _ in pairs(radioTbl) do
			TriggerClientEventInternal(eventName, player, payload, payload:len())
		end
end

--- adds a check to the channel, function is expected to return a boolean of true or false
---@param cb function the function to execute the check on
function overrideRadioNameGetter(channel, cb)
	local cbType = type(cb)
	if cbType == 'table' and not cb.__cfx_functionReference then
		error(("'cb' expected 'function' got '%s'"):format(cbType))
	end
	radioNameGetter = cb
	logger.info("%s added a check to channel %s", GetInvokingResource(), channel)
end

exports('overrideRadioNameGetter', overrideRadioNameGetter)

--- maps a radio slot to its key in voiceData and its state bag
local radioSlots = {
	[RADIO_PRIMARY] = { data = 'radio', state = 'radioChannel' },
	[RADIO_SECONDARY] = { data = 'secondaryRadio', state = 'secondaryRadioChannel' },
}

--- validates the radio slot, defaults to the primary radio
---@param slot any the slot to validate
---@return number|nil slot the slot, or nil if its invalid
local function getRadioSlot(slot)
	if slot == nil then return RADIO_PRIMARY end
	slot = tonumber(slot)
	if slot and radioSlots[slot] then
		return slot
	end
	return nil
end

--- adds a player to the specified radion channel
---@param source number the player to add to the channel
---@param radioChannel number the channel to set them to
---@param slot number|nil the radio slot (1 = primary, 2 = secondary), defaults to primary
---@return boolean wasAdded if the player was successfuly added to the radio channel, or if it failed.
function addPlayerToRadio(source, radioChannel, slot)
	slot = slot or RADIO_PRIMARY
	if not canJoinChannel(source, radioChannel) then
		-- tell the client that their radio got reset
		TriggerClientEvent("pma-voice:radioChangeRejected", source, slot)
		return false
	end
	logger.verbose('[radio] Added %s to radio %s (slot %s)', source, radioChannel, slot)

	-- check if the channel exists, if it does set the varaible to it
	-- if not create it (basically if not radiodata make radiodata)
	radioData[radioChannel] = radioData[radioChannel] or {}
	local plyName = radioNameGetter(source)
	triggerEventForRadioChannel('pma-voice:addPlayerToRadio', radioData[radioChannel], source, plyName, radioChannel)
	voiceData[source] = voiceData[source] or defaultTable(source)
	voiceData[source][radioSlots[slot].data] = radioChannel
	radioData[radioChannel][source] = false
	TriggerClientEvent('pma-voice:syncRadioData', source, radioData[radioChannel],
		GetConvarInt("voice_syncPlayerNames", 0) == 1 and plyName, radioChannel, slot)
	return true
end

--- removes a player from the specified channel
---@param source number the player to remove
---@param radioChannel number the current channel to remove them from
---@param slot number|nil the radio slot (1 = primary, 2 = secondary), defaults to primary
function removePlayerFromRadio(source, radioChannel, slot)
	slot = slot or RADIO_PRIMARY
	logger.verbose('[radio] Removed %s from radio %s (slot %s)', source, radioChannel, slot)
	voiceData[source] = voiceData[source] or defaultTable(source)
	local plyVoice = voiceData[source]
	plyVoice[radioSlots[slot].data] = 0
	if not radioChannel or radioChannel == 0 then return end

	if plyVoice.radioTalking == radioChannel then
		plyVoice.radioTalking = nil
	end
	radioData[radioChannel] = radioData[radioChannel] or {}
	triggerEventForRadioChannel('pma-voice:removePlayerFromRadio', radioData[radioChannel], source, radioChannel)
	radioData[radioChannel][source] = nil
end

--- sets the players radio channel for the specified radio slot
---@param source number the player to set the channel of
---@param _radioChannel number the radio channel to set them to (or 0 to remove them from that radio)
---@param _slot number|nil the radio slot (1 = primary, 2 = secondary), defaults to primary
function setPlayerRadio(source, _radioChannel, _slot)
	if GetConvarInt('voice_enableRadios', 1) ~= 1 then return end
	voiceData[source] = voiceData[source] or defaultTable(source)
	local isResource = GetInvokingResource()
	local plyVoice = voiceData[source]
	local radioChannel = tonumber(_radioChannel)
	if not radioChannel then
		-- only full error if its sent from another server-side resource
		if isResource then
			error(("'radioChannel' expected 'number', got: %s"):format(type(_radioChannel)))
		else
			return logger.warn("%s sent a invalid radio, 'radioChannel' expected 'number', got: %s", source,
				type(_radioChannel))
		end
	end
	local slot = getRadioSlot(_slot)
	if not slot then
		if isResource then
			error(("'slot' expected 1 or 2, got: %s"):format(tostring(_slot)))
		else
			return logger.warn("%s sent a invalid radio slot: %s", source, tostring(_slot))
		end
	end
	local slotKeys = radioSlots[slot]
	local otherSlotKeys = radioSlots[slot == RADIO_PRIMARY and RADIO_SECONDARY or RADIO_PRIMARY]

	if isResource then
		-- got set in a export, need to update the client to tell them that their radio
		-- changed
		TriggerClientEvent('pma-voice:clSetPlayerRadio', source, radioChannel, slot)
	end

	local currentChannel = plyVoice[slotKeys.data]
	if currentChannel ~= 0 then
		removePlayerFromRadio(source, currentChannel, slot)
	end

	if radioChannel == 0 then
		Player(source).state[slotKeys.state] = 0
		return
	end

	-- you can't be in the same channel on both radios
	if radioChannel == plyVoice[otherSlotKeys.data] then
		logger.warn("%s tried to join radio %s on both radios at the same time, rejecting.", source, radioChannel)
		TriggerClientEvent("pma-voice:radioChangeRejected", source, slot)
		Player(source).state[slotKeys.state] = 0
		return
	end

	local wasAdded = addPlayerToRadio(source, radioChannel, slot)
	Player(source).state[slotKeys.state] = wasAdded and radioChannel or 0
end

exports('setPlayerRadio', setPlayerRadio)

--- sets the players secondary radio channel
---@param source number the player to set the channel of
---@param radioChannel number the radio channel to set them to (or 0 to remove them from their secondary radio)
function setPlayerSecondaryRadio(source, radioChannel)
	setPlayerRadio(source, radioChannel, RADIO_SECONDARY)
end

exports('setPlayerSecondaryRadio', setPlayerSecondaryRadio)

RegisterNetEvent('pma-voice:setPlayerRadio', function(radioChannel, slot)
	setPlayerRadio(source, radioChannel, slot)
end)

--- sends the talking state for a channel to everyone in that channel
local function setTalkingInChannel(source, radioChannel, talking)
	local radioTbl = radioData[radioChannel]
	-- only send it if they're actually in that channel
	if not radioTbl or radioTbl[source] == nil then return end
	radioTbl[source] = talking
	logger.verbose('[radio] Set %s to talking: %s on radio %s', source, talking, radioChannel)
	triggerEventForRadioChannel('pma-voice:setTalkingOnRadio', radioTbl, source, talking, radioChannel)
end

--- syncs the player talking across all radio members
---@param talking boolean sets if the palyer is talking.
---@param _slot number|nil the radio slot they're talking on, defaults to primary
function setTalkingOnRadio(talking, _slot)
	if GetConvarInt('voice_enableRadios', 1) ~= 1 then return end
	local source = source
	voiceData[source] = voiceData[source] or defaultTable(source)
	local plyVoice = voiceData[source]
	local slot = getRadioSlot(_slot)
	if not slot then return end
	talking = talking == true
	local radioChannel = plyVoice[radioSlots[slot].data]

	if talking then
		-- players can only talk on one radio at a time
		if plyVoice.radioTalking and plyVoice.radioTalking ~= radioChannel then
			setTalkingInChannel(source, plyVoice.radioTalking, false)
		end
		plyVoice.radioTalking = nil
		if radioChannel == 0 then return end
		plyVoice.radioTalking = radioChannel
		setTalkingInChannel(source, radioChannel, true)
	else
		if radioChannel == 0 then return end
		if plyVoice.radioTalking == radioChannel then
			plyVoice.radioTalking = nil
		end
		setTalkingInChannel(source, radioChannel, false)
	end
end

RegisterNetEvent('pma-voice:setTalkingOnRadio', setTalkingOnRadio)

AddEventHandler("onResourceStop", function(resource)
	for channel, cfxFunctionRef in pairs(radioChecks) do
		local functionRef = cfxFunctionRef.__cfx_functionReference
		local functionResource = string.match(functionRef, resource)
		if functionResource then
			radioChecks[channel] = nil
			logger.warn('Channel %s had its radio check removed because the resource that gave the checks stopped',
				channel)
		end
	end

	if type(radioNameGetter) == "table" then
		local radioRef = radioNameGetter.__cfx_functionReference
		if radioRef then
			local isResource = string.match(radioRef, resource)
			if isResource then
				radioNameGetter = radioNameGetter_orig
				logger.warn(
					'Radio name getter is resetting to default because the resource that gave the cb got turned off')
			end
		end
	end
end)
