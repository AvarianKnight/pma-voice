## Secondary radio

Players can be in two radio channels at the same time: their primary radio and their secondary radio.

* Players **hear both** radios at the same time.
* Players **talk on one** radio at a time: `+radiotalk` (default `LMENU`) talks on the primary radio, `+radiotalk2` (default `CAPITAL`) on the secondary radio. While talking on one radio the other key is ignored.
* A player can't be in the same channel on both radios, trying to do so gets rejected and the radio that was being changed is reset to 0.
* Channel checks (`addChannelCheck`) apply to both radios.
* The secondary radio has its own volume and submix. By default its mirrored to the primary radio (primary is louder on the left side, secondary louder on the right side) so players can tell them apart, set `voice_mirrorSecondaryRadio` to 0 to disable this.

All of the existing radio exports, events and state bags keep working and are for the primary radio.

### Convars

| ConVar                             | Default                    | Description                                                  | Parameter(s) |
|------------------------------------|----------------------------|--------------------------------------------------------------|--------------|
| voice_defaultSecondaryRadio        | CAPITAL                    | The default key to talk on the secondary radio. *NOTE: Only affects players that never had the key bound before.* | string |
| voice_defaultSecondaryRadioVolume  | voice_defaultRadioVolume   | The default volume of the secondary radio (1 - 100)          | int          |
| voice_mirrorSecondaryRadio         | 1                          | Puts the secondary radio louder on the right side (primary radio is louder on the left) | int |

### Client exports

```lua
-- joins channel 2 on the secondary radio
exports['pma-voice']:setSecondaryRadioChannel(2)
-- same as setSecondaryRadioChannel
exports['pma-voice']:addPlayerToSecondaryRadio(2)
-- leaves the secondary radio
exports['pma-voice']:removePlayerFromSecondaryRadio()
-- current channels
local primary = exports['pma-voice']:getRadioChannel()
local secondary = exports['pma-voice']:getSecondaryRadioChannel()
-- volume of the secondary radio (0 - 100)
exports['pma-voice']:setSecondaryRadioVolume(50)
local volume = exports['pma-voice']:getSecondaryRadioVolume()
```

### Server exports

```lua
-- sets the players secondary radio channel (0 to remove them)
exports['pma-voice']:setPlayerSecondaryRadio(source, 2)
-- setPlayerRadio also takes the radio slot as a optional third argument (1 = primary, 2 = secondary)
exports['pma-voice']:setPlayerRadio(source, 2, 2)
```

### State bags

| State Bag             | Description                                                    | Return Type |
|-----------------------|----------------------------------------------------------------|-------------|
| secondaryRadioChannel | The players current secondary radio channel, or 0 for none     | int         |
| secondaryRadio        | The players secondary radio volume                             | int         |

### Events

`pma-voice:radioActive` now has the radio slot as a second argument:

```lua
AddEventHandler("pma-voice:radioActive", function(radioTalking, slot)
	-- slot is 1 for the primary radio, 2 for the secondary radio
end)
```

The client side net events `pma-voice:addPlayerToRadio`, `pma-voice:removePlayerFromRadio` and `pma-voice:setTalkingOnRadio` have the radio channel as a extra last argument, `pma-voice:syncRadioData`, `pma-voice:clSetPlayerRadio` and `pma-voice:radioChangeRejected` have the radio slot.
