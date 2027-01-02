# Session D-Bus control API

Use `inzone-service` to access the Swift profile and headset controllers over the
user session bus. The GUI uses this API through asynchronous calls.

| Component | Identifier |
| --- | --- |
| Bus | Session bus |
| Service | `dev.zeroday0619` |
| Object path | `/dev/zeroday0619` |
| Interface | `dev.zeroday0619.Control1` |
| State schema version | `1` |

## Read current state

```sh
busctl --user call dev.zeroday0619 \
  /dev/zeroday0619 dev.zeroday0619.Control1 GetState
```

The Qt-free `make install` target installs the service, D-Bus activation file and
user unit. The activation file starts the systemd user unit
`inzone-control.service` on the first request. No system bus policy or root
service is required. D-Bus introspection is available at the object path.

The GUI opens a separate connection for each call with a 90-second reply timeout.
The service executes requests serially and releases the HID device between
requests. Device writes and direct CLI access wait up to five seconds for the
device lock. Background reads never wait for the lock.

## Methods and notifications

Every method returns a UTF-8 JSON state document as D-Bus type `s`. A successful
mutation also emits `StateChanged(s stateJSON)`.

| Method | Input signature | Arguments |
| --- | --- | --- |
| `GetState` | empty | None |
| `ActivateProfile` | `s` | Profile identifier, or `restore` |
| `SetProfileOptions` | `ss` | Profile identifier, partial JSON options object |
| `SetDeviceField` | `si` | Device field name, integer value |
| `SetPlaybackVolume` | `si` | Expected active sink name and volume in percent (0 to 100). The service rechecks both the profile and the default sink under the switch lock. |
| `SetHostField` | `si` | Host audio field name, integer value |
| `CreateProfile` | `ss` | New display name, base profile identifier |
| `RenameProfile` | `ss` | Custom profile identifier, new display name |
| `DeleteProfile` | `s` | Inactive, unreferenced custom profile identifier |
| `ApplyPreset` | `ss` | Profile identifier, Sony preset identifier |
| `BindApplication` | `ssi` | Executable name/path, profile identifier, priority (-1000 to 1000) |
| `RemoveApplication` | `s` | Executable name/path |
| `SetAutomationEnabled` | `b` | Enable or disable the existing automatic profile service |

Clients must refresh periodically to observe changes made through the CLI,
headset buttons, or automatic switching. Those changes appear in `GetState` but
do not emit this service's signal.

### Accepted values

- `SetProfileOptions` accepts the same keys and validation as the CLI: `drc`,
  `output_alc`, `mic_agc`, `hrtf`, `eq`, `eq_enable`, `sound_mode`, `base_eq`, and `playback_frames`.
  Set `playback_frames` to JSON `null` to clear an override.
  `SetProfileOptions` and `ApplyPreset` save inactive profiles without switching
  audio or cancelling automation. Editing the active profile reapplies it.
- `device_fields` in the state document supplies device field names, allowed
  values, and labels. Device writes use the existing verified HID operations.
  `ambient_level` and `voice_focus` require Ambient Sound mode.
- Host fields are `game_volume`, `chat_volume`, and `mic_volume` (0 to 100), and
  `mic_mute` (0 or 1).
- Firmware versions are read-only. The API has no firmware update method.

### Errors and limits

| Condition | Result |
| --- | --- |
| Invalid arguments | `dev.zeroday0619.Error.InvalidRequest` |
| Lock unavailable before a device write | `dev.zeroday0619.Error.Busy` |
| Controller failure | `dev.zeroday0619.Error.OperationFailed` with the underlying diagnostic |
| Malformed method signature | D-Bus rejects the request before dispatch |

String limits are 4 KiB for the first argument and 64 KiB for the second,
measured in UTF-8 bytes. When a method fails, clients should preserve their
previous state and display the diagnostic.

## State document

| Key | Contents |
| --- | --- |
| `version` | Integer schema version |
| `supports_inactive_edits` | When true, editing an inactive profile preserves routing and automation. Older services omit this flag and may switch profiles on edit. |
| `active_profile` | Active identifier, or `original` when original routing is active or configuration is absent. An unreadable configuration leaves this value empty and sets `profile_error`. |
| `profiles` | Array of objects with `id`, `name`, `template`, `built_in`, and `options` |
| `playback_frame_choices` | Allowed numeric frame sizes. Each profile reports `template_playback_frames`, `playback_frames_inherited` and the resolved `options.playback_frames`. These per-profile values replace the global `default_playback_frames`. |
| `presets` | Object mapping Sony preset identifiers to display names |
| `device` | Headset status with `connected`, hardware `fields`, and available battery, firmware, microphone, and Bluetooth state. An H9 II model report adds `device_name` with the product name, including the FNATIC Edition when identified. |
| `device_stale`, `device_age_ms` | A busy device lock allows reuse of a connected snapshot for less than 15 seconds. Its age is in milliseconds. A disconnect or other read failure clears the cache. |
| `device_fields` | Array of metadata objects with `name`, `label`, `values`, and `labels` |
| `playback_sink` | Current default sink when it matches the active INZONE profile. Omitted when the route cannot be verified. |
| `host_levels` | `playback_volume` tracks `playback_sink`. The hardware fields `game_volume`, `chat_volume`, `mic_volume` and `mic_mute` remain independent. |
| `automation` | Object containing `enabled` and a `rules` array of `app`, `profile`, and `priority` objects |
| `profile_error`, `device_error`, `audio_error`, `automation_error` | Empty string on success; otherwise the diagnostic for that subsystem. `audio_error` starts with the unmet requirement when PipeWire is older than 1.4 or WirePlumber older than 0.5 |

A disconnected or unavailable headset does not prevent access to the profile
collection or configuration.

## Test without hardware

Start an isolated session with hardware and audio operations disabled:

```sh
dbus-run-session -- inzone-service --offline
```

Offline mode supports state, custom profile collection, and application-rule
operations in the selected home directory. It rejects profile activation, DSP
changes, hardware writes, and automation service changes. Use a temporary `HOME`
for integration tests to isolate saved settings.

## C client API

`Sources/CInzoneDBus/include/InzoneDBus.h` accepts only the listed methods. Calls
return zero on success and a negative error code on failure. Release returned
owned strings with `inzone_dbus_free`. SwiftPM and the Qt GUI CMake build share
the same C module.
