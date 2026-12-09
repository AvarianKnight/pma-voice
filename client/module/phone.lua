local callChannel = 0

RegisterNetEvent('pma-voice:syncCallData', function(callTable, channel)
	callData = callTable
	handleRadioAndCallInit()
end)

RegisterNetEvent('pma-voice:addPlayerToCall', function(plySource)
	callData[plySource] = true
	updatePlayerVoice(plySource)
end)

RegisterNetEvent('pma-voice:removePlayerFromCall', function(plySource)
	if plySource == playerServerId then
		local oldCallData = callData
		callData = {}
		for tgt, _ in pairs(oldCallData) do
			-- keeps their radio voice if they're talking to us on the radio
			updatePlayerVoice(tgt)
		end
		MumbleClearVoiceTargetPlayers(voiceTarget)
		addVoiceTargets(getRadioTargets(), callData)
	else
		callData[plySource] = nil
		updatePlayerVoice(plySource)
		if MumbleIsPlayerTalking(PlayerId()) then
			MumbleClearVoiceTargetPlayers(voiceTarget)
			addVoiceTargets(getRadioTargets(), callData)
		end
	end
end)

function setCallChannel(channel)
	if not areCallsEnabled() then return end
	TriggerServerEvent('pma-voice:setPlayerCall', channel)
	callChannel = channel
	sendUIMessage({
		callInfo = channel
	})
end

exports('setCallChannel', setCallChannel)
exports('SetCallChannel', setCallChannel)

exports('addPlayerToCall', function(_call)
	local call = tonumber(_call)
	if call then
		setCallChannel(call)
	end
end)
exports('removePlayerFromCall', function()
	setCallChannel(0)
end)

RegisterNetEvent('pma-voice:clSetPlayerCall', function(_callChannel)
	if not areCallsEnabled() then return end
	callChannel = _callChannel
end)
