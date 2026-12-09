local radioNames = {}
local disableRadioAnim = false
local radioAnim = {
	dict = "random@arrests",
	anim = "generic_radio_enter",
}

---@return boolean isEnabled if radioEnabled is true and LocalPlayer.state.disableRadio is 0 (no bits set)
function isRadioEnabled()
	return radioEnabled and LocalPlayer.state.disableRadio == 0
end

--- finds the radio slot that currently holds the members of the channel
---@param channel number the radio channel
---@return number|nil slot the slot, or nil if we're not in that channel
local function getSlotByChannel(channel)
	if not channel or channel == 0 then return nil end
	for slot = 1, #radioSlots do
		if radioSlots[slot].syncedChannel == channel then
			return slot
		end
	end
	return nil
end

--- rebuilds radioData (every player on any of our radios -> if they're talking to us)
local function rebuildRadioData()
	local data = {}
	for slot = 1, #radioSlots do
		for ply, talking in pairs(radioSlots[slot].members) do
			data[ply] = data[ply] or talking
		end
	end
	radioData = data
end

--- gets the radio module type ('radio' or 'secondaryRadio') the player is talking to us on
---@param plySource number the players server id
---@return string|nil moduleType the module type, or nil if they're not talking on any of our radios
function getRadioTalkingType(plySource)
	for slot = 1, #radioSlots do
		local radioSlot = radioSlots[slot]
		if radioSlot.members[plySource] then
			return radioSlot.moduleType
		end
	end
	return nil
end

--- gets the players we're sending our voice to over the radio
---@return table targets the members of the radio we're talking on, or a empty table
function getRadioTargets()
	if radioPressed and activeRadioSlot and isRadioEnabled() then
		return radioSlots[activeRadioSlot].members
	end
	return {}
end

--- resets our voice targets to the radio we're talking on and our call
local function refreshVoiceTargets()
	MumbleClearVoiceTargetPlayers(voiceTarget)
	addVoiceTargets(getRadioTargets(), callData)
end

--- sends the current radio state to the ui
local function updateRadioUI()
	sendUIMessage({
		radioChannel = radioSlots[RADIO_PRIMARY].channel,
		secondaryRadioChannel = radioSlots[RADIO_SECONDARY].channel,
		radioEnabled = isRadioEnabled()
	})
end

local stopRadioTalk

--- clears all of the members of a radio slot, used when we leave a radio
---@param slot number the radio slot
local function clearRadioSlot(slot)
	local radioSlot = radioSlots[slot]
	logger.info('[radio] Left radio %s (slot %s), cleaning up.', radioSlot.syncedChannel, slot)
	if activeRadioSlot == slot then
		stopRadioTalk(slot)
	end
	local oldMembers = radioSlot.members
	radioSlot.members = {}
	radioSlot.syncedChannel = 0
	rebuildRadioData()
	for tgt, _ in pairs(oldMembers) do
		if tgt ~= playerServerId then
			if radioData[tgt] == nil then
				radioNames[tgt] = nil
			end
			updatePlayerVoice(tgt)
		end
	end
	refreshVoiceTargets()
	updateRadioUI()
end

--- event syncRadioData
--- syncs the current players on the radio to the client
---@param radioTable table the table of the current players on the radio
---@param localPlyRadioName string the local players name
---@param channel number the channel the radio table belongs to
---@param slot number the radio slot (1 = primary, 2 = secondary)
function syncRadioData(radioTable, localPlyRadioName, channel, slot)
	slot = slot or RADIO_PRIMARY
	local radioSlot = radioSlots[slot]
	if not radioSlot then return end
	radioSlot.members = radioTable
	radioSlot.syncedChannel = channel or radioSlot.channel
	rebuildRadioData()
	logger.info('[radio] Syncing radio table for radio %s (slot %s).', radioSlot.syncedChannel, slot)
	if GetConvarInt('voice_debugMode', 0) >= 4 then
		print('-------- RADIO TABLE --------')
		tPrint(radioData)
		print('-----------------------------')
	end

	if isRadioEnabled() then
		handleRadioAndCallInit()
	end

	updateRadioUI()
	if GetConvarInt("voice_syncPlayerNames", 0) == 1 then
		radioNames[playerServerId] = localPlyRadioName
	end
end

RegisterNetEvent('pma-voice:syncRadioData', syncRadioData)

--- event setTalkingOnRadio
--- sets the players talking status, triggered when a player starts/stops talking.
---@param plySource number the players server id.
---@param enabled boolean whether the player is talking or not.
---@param channel number the channel they're talking on
function setTalkingOnRadio(plySource, enabled, channel)
	local slot = getSlotByChannel(channel)
	if not slot then
		return logger.info("[radio] Ignoring setTalkingOnRadio for %s, we're not on radio %s", plySource, channel)
	end
	radioSlots[slot].members[plySource] = enabled
	rebuildRadioData()

	if not isRadioEnabled() then return logger.info("[radio] Ignoring setTalkingOnRadio. radioEnabled: %s disableRadio: %s", radioEnabled, LocalPlayer.state.disableRadio) end
	-- radio talking wins over calls, if they stopped talking and we're in a call with them, keep their call voice.
	updatePlayerVoice(plySource)
	playMicClicks(enabled)
end
RegisterNetEvent('pma-voice:setTalkingOnRadio', setTalkingOnRadio)

--- event addPlayerToRadio
--- adds a player onto the radio.
---@param plySource number the players server id to add to the radio.
---@param plyRadioName string the players name
---@param channel number the channel they joined
function addPlayerToRadio(plySource, plyRadioName, channel)
	local slot = getSlotByChannel(channel)
	if not slot then return end
	radioSlots[slot].members[plySource] = false
	rebuildRadioData()
	if GetConvarInt("voice_syncPlayerNames", 0) == 1 then
		radioNames[plySource] = plyRadioName
	end
	local isTalkingOnSlot = radioPressed and activeRadioSlot == slot
	logger.info('[radio] %s joined radio %s %s', plySource, channel,
		isTalkingOnSlot and " while we were talking, adding them to targets" or "")
	if isTalkingOnSlot then
		refreshVoiceTargets()
	end
end
RegisterNetEvent('pma-voice:addPlayerToRadio', addPlayerToRadio)

--- event removePlayerFromRadio
--- removes the player (or self) from the radio
---@param plySource number the players server id to remove from the radio.
---@param channel number the channel they left
function removePlayerFromRadio(plySource, channel)
	local slot = getSlotByChannel(channel)
	if not slot then return end
	if plySource == playerServerId then
		clearRadioSlot(slot)
		return
	end

	radioSlots[slot].members[plySource] = nil
	rebuildRadioData()
	if radioData[plySource] == nil then
		radioNames[plySource] = nil
	end
	updatePlayerVoice(plySource)
	if radioPressed and activeRadioSlot == slot then
		logger.info('[radio] %s left radio %s while we were talking, updating targets.', plySource, channel)
		refreshVoiceTargets()
	else
		logger.info('[radio] %s has left radio %s', plySource, channel)
	end
end

RegisterNetEvent('pma-voice:removePlayerFromRadio', removePlayerFromRadio)

RegisterNetEvent('pma-voice:radioChangeRejected', function(slot)
	slot = slot or RADIO_PRIMARY
	if not radioSlots[slot] then return end
	logger.info("The server rejected your radio change (slot %s).", slot)
	radioSlots[slot].channel = 0
	clearRadioSlot(slot)
end)

--- sets the local players channel for the radio slot and updates the server
---@param slot number the radio slot (1 = primary, 2 = secondary)
---@param channel number the channel to set the player to, or 0 to remove them.
local function setRadioSlotChannel(slot, channel)
	if GetConvarInt('voice_enableRadios', 1) ~= 1 then return end
	type_check({ channel, "number" })
	TriggerServerEvent('pma-voice:setPlayerRadio', channel, slot)
	radioSlots[slot].channel = channel
end

--- function setRadioChannel
--- sets the local players current (primary) radio channel and updates the server
---@param channel number the channel to set the player to, or 0 to remove them.
function setRadioChannel(channel)
	setRadioSlotChannel(RADIO_PRIMARY, channel)
end

--- function setSecondaryRadioChannel
--- sets the local players secondary radio channel and updates the server
---@param channel number the channel to set the player to, or 0 to remove them.
function setSecondaryRadioChannel(channel)
	setRadioSlotChannel(RADIO_SECONDARY, channel)
end

--- exports setRadioChannel
--- sets the local players current radio channel and updates the server
exports('setRadioChannel', setRadioChannel)
-- mumble-voip compatability
exports('SetRadioChannel', setRadioChannel)

--- exports removePlayerFromRadio
--- sets the local players current radio channel and updates the server
exports('removePlayerFromRadio', function()
	setRadioChannel(0)
end)

--- exports addPlayerToRadio
--- sets the local players current radio channel and updates the server
---@param _radio number the channel to set the player to, or 0 to remove them.
exports('addPlayerToRadio', function(_radio)
	local radio = tonumber(_radio)
	if radio then
		setRadioChannel(radio)
	end
end)

exports('getRadioChannel', function()
	return radioSlots[RADIO_PRIMARY].channel
end)

--- exports for the secondary radio
exports('setSecondaryRadioChannel', setSecondaryRadioChannel)

exports('removePlayerFromSecondaryRadio', function()
	setSecondaryRadioChannel(0)
end)

exports('addPlayerToSecondaryRadio', function(_radio)
	local radio = tonumber(_radio)
	if radio then
		setSecondaryRadioChannel(radio)
	end
end)

exports('getSecondaryRadioChannel', function()
	return radioSlots[RADIO_SECONDARY].channel
end)

--- exports toggleRadioAnim
--- toggles whether the client should play radio anim or not, if the animation should be played or notvaliddance
exports('toggleRadioAnim', function()
	disableRadioAnim = not disableRadioAnim
	TriggerEvent('pma-voice:toggleRadioAnim', disableRadioAnim)
end)

exports("setDisableRadioAnim", function(shouldDisable)
	disableRadioAnim = shouldDisable
end)

-- exports disableRadioAnim
--- returns whether the client is undercover or not
exports('getRadioAnimState', function()
	return disableRadioAnim
end)

--- check if the player is dead
--- seperating this so if people use different methods they can customize
--- it to their need as this will likely never be changed
--- but you can integrate the below state bag to your death resources.
--- LocalPlayer.state:set('isDead', true or false, false)
function isDead()
	if LocalPlayer.state.isDead then
		return true
	elseif IsPlayerDead(PlayerId()) then
		return true
	end
	return false
end

function isRadioAnimEnabled()
	if
		GetConvarInt('voice_enableRadioAnim', 1) == 1
		and not (GetConvarInt('voice_disableVehicleRadioAnim', 0) == 1
			and IsPedInAnyVehicle(PlayerPedId(), false))
		and not disableRadioAnim then
		return true
	end
	return false
end

--- starts talking on the radio slot
---@param slot number the radio slot (1 = primary, 2 = secondary)
local function startRadioTalk(slot)
	if GetConvarInt('voice_enableRadios', 1) ~= 1 then return end
	if isDead() then return end
	if not isRadioEnabled() then return end
	-- you can only talk on one radio at a time
	if radioPressed then return end
	local radioSlot = radioSlots[slot]
	if radioSlot.channel <= 0 then
		return logger.info("Player tried to talk but was not on a radio channel (slot %s)", slot)
	end
	logger.info('[radio] Start broadcasting on radio %s (slot %s), update targets and notify server.', radioSlot.channel, slot)
	radioPressed = true
	activeRadioSlot = slot
	refreshVoiceTargets()
	TriggerServerEvent('pma-voice:setTalkingOnRadio', true, slot)
	local shouldPlayAnimation = isRadioAnimEnabled()
	playMicClicks(true)
	-- localize here so in the off case someone changes this while its in use we
	-- still remove our dictionary down below here
	local dict = radioAnim.dict
	local anim = radioAnim.anim
	if shouldPlayAnimation then
		RequestAnimDict(dict)
	end
	CreateThread(function()
		TriggerEvent("pma-voice:radioActive", true, slot)
		LocalPlayer.state:set("radioActive", true, true);
		local checkFailed = false
		while radioPressed and activeRadioSlot == slot do
			local ped = PlayerPedId()
			if radioSlot.channel <= 0 or isDead() or not isRadioEnabled() or (GetConvarBool("voice_disableRadioWhenShooting", false) and IsPedShooting(ped)) then
				checkFailed = true
				break
			end
			if shouldPlayAnimation and HasAnimDictLoaded(dict) then
				if not IsEntityPlayingAnim(ped, dict, anim, 3) then
					TaskPlayAnim(ped, dict, anim, 8.0, 2.0, -1, 50, 2.0, false,
						false,
					false)
				end
			end
			SetControlNormal(0, 249, 1.0)
			SetControlNormal(1, 249, 1.0)
			SetControlNormal(2, 249, 1.0)
			Wait(0)
		end


		if checkFailed then
			logger.info("Canceling radio talking as the checks have failed.")
			stopRadioTalk(slot)
		end
		if shouldPlayAnimation then
			RemoveAnimDict(dict)
		end
	end)
end

--- stops talking on the radio slot
---@param slot number the radio slot (1 = primary, 2 = secondary)
stopRadioTalk = function(slot)
	if not radioPressed or activeRadioSlot ~= slot then return end
	radioPressed = false
	activeRadioSlot = nil
	refreshVoiceTargets()
	TriggerEvent("pma-voice:radioActive", false, slot)
	LocalPlayer.state:set("radioActive", false, true);
	playMicClicks(false)
	if GetConvarInt('voice_enableRadioAnim', 1) == 1 then
		StopAnimTask(PlayerPedId(), radioAnim.dict, radioAnim.anim, -4.0)
	end
	TriggerServerEvent('pma-voice:setTalkingOnRadio', false, slot)
end

RegisterCommand('+radiotalk', function()
	startRadioTalk(RADIO_PRIMARY)
end, false)

RegisterCommand('-radiotalk', function()
	stopRadioTalk(RADIO_PRIMARY)
end, false)

RegisterCommand('+radiotalk2', function()
	startRadioTalk(RADIO_SECONDARY)
end, false)

RegisterCommand('-radiotalk2', function()
	stopRadioTalk(RADIO_SECONDARY)
end, false)

if gameVersion == 'fivem' then
	RegisterKeyMapping('+radiotalk', 'Talk over Radio', 'keyboard', GetConvar('voice_defaultRadio', 'LMENU'))
	RegisterKeyMapping('+radiotalk2', 'Talk over Secondary Radio', 'keyboard', GetConvar('voice_defaultSecondaryRadio', 'CAPITAL'))
end

local function setRadioTalkAnim(dict, anim)
    type_check({dict, "string"}, {anim, "string"})
    if not DoesAnimDictExist(dict) then
      return error(("Dict: %s did not exist"):format(dict))
    end
    radioAnim.dict = dict
    radioAnim.anim = anim
end

exports('setRadioTalkAnim', setRadioTalkAnim)

--- event syncRadio
--- syncs the players radio, only happens if the radio was set server side.
---@param _radioChannel number the radio channel to set the player to.
---@param slot number the radio slot (1 = primary, 2 = secondary)
function syncRadio(_radioChannel, slot)
	if GetConvarInt('voice_enableRadios', 1) ~= 1 then return end
	slot = slot or RADIO_PRIMARY
	if not radioSlots[slot] then return end
	logger.info('[radio] radio set serverside update to radio %s (slot %s)', _radioChannel, slot)
	radioSlots[slot].channel = _radioChannel
end
RegisterNetEvent('pma-voice:clSetPlayerRadio', syncRadio)


--- handles "radioEnabled" changing
---@param isEnabled boolean whether radio is enabled or not
function handleRadioEnabledChanged(isEnabled)
	if isEnabled then
		handleRadioAndCallInit()
	else
		if activeRadioSlot then
			stopRadioTalk(activeRadioSlot)
		end
		-- we stay in the channels, we just don't hear them anymore
		for tgt, _ in pairs(radioData) do
			updatePlayerVoice(tgt)
		end
	end
	updateRadioUI()
end

--- adds the bit to the disableRadio bits
---@param bit number the bit to add
local function addRadioDisableBit(bit)
	local curVal = LocalPlayer.state.disableRadio or 0
	curVal = curVal | bit
	LocalPlayer.state:set("disableRadio", curVal, true)
end
exports("addRadioDisableBit", addRadioDisableBit)

--- removes the bit from disableRadio
---@param bit number the bit to remove
local function removeRadioDisableBit(bit)
	local curVal = LocalPlayer.state.disableRadio or 0
	curVal = curVal & (~bit)
	LocalPlayer.state:set("disableRadio", curVal, true)
end
exports("removeRadioDisableBit", removeRadioDisableBit)

