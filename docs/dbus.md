# Session D-Bus control API

Use [inzonectl](inzonectl.md) or the GUI to access the Swift profile and headset controllers over the
user session bus. The GUI uses this API through asynchronous calls.

| Component | Identifier |
| --- | --- |
| Bus | Session bus |
| Service | `dev.zeroday0619` |
| Object path | `/dev/zeroday0619` |
| Interface | `dev.zeroday0619.Control1` |
| State schema version | `1` |

Current clients send `SetProfileOptionsWithResult`, `ApplyPresetWithResult`
and `CreateProfileWithResult` for edits and creation. They take the same
arguments as the original methods below. The service retains the original
names for older clients. If the current service lacks a result-bearing
method, clients must request an upgrade without retrying the legacy method.
That prevents an old service from activating an inactive profile or
creating a profile without returning its identifier.

`org.freedesktop.DBus.Properties.GetAll` returns an empty dictionary for
`Control1`. The interface exposes its state through methods and signals.

## Read current state

```sh
busctl --user call dev.zeroday0619 \
  /dev/zeroday0619 dev.zeroday0619.Control1 GetState
```

The Qt-free `make install` target installs the service, D-Bus activation file and
user unit. The activation file starts the systemd user unit
`inzone-control.service` on the first request. No system bus policy or root
service is required. D-Bus introspection is available at the object path.

The GUI keeps a session-bus subscription to `StateChanged`. It combines pending
notifications into one refresh after local edits finish. Each call uses its own
connection with a 90-second reply timeout. The five-second refresh also covers
watcher changes and connection recovery.
The service serializes requests and owns one HID connection. It subscribes
before reading a snapshot and ignores notifications at or below each event's
readback revision. A missed notification triggers a fresh snapshot. USB
disconnects invalidate cached status. Reconnect attempts back off from
250 ms to 5 seconds. A confirmed wireless disconnect clears the fields while
keeping the dongle connection available for reconnection. After a disconnect
the next check is due within two seconds. Incomplete reads retry after two
seconds and back off to the normal 15-second interval. If signal preparation
fails, the service retries after one second without repeating a device write.

## Methods and notifications

Queries never emit a signal. Each successful mutation returns the updated state
as a UTF-8 JSON string and emits `StateChanged(s stateJSON)`. Only the reply
includes operation-specific `result` fields such as `id` or `effect` (`saved` or
`applied`). Signals contain no imported files, exported data or reply metadata.

| Method | Input signature | Arguments |
| --- | --- | --- |
| `GetState` | empty | None |
| `ActivateProfile` | `s` | Profile identifier, or `restore` |
| `SetProfileOptions` | `ss` | Profile identifier, partial JSON options object |
| `SetDeviceField` | `si` | Device field name, integer value |
| `SetPlaybackVolume` | `si` | Expected active sink name and volume in percent (0 to 100). The service rechecks both the profile and the default sink under the switch lock. |
| `SetHostField` | `si` | Host audio field name, integer value |
| `CreateProfile` | `ss` | New display name, base profile identifier |
| `CloneProfile` | `ss` | Source identifier and optional name. An empty name preserves the source name. |
| `RenameProfile` | `ss` | Custom profile identifier, new display name |
| `DeleteProfile` | `s` | Inactive, unreferenced custom profile identifier |
| `ApplyPreset` | `ss` | Profile identifier, Sony preset identifier |
| `BindApplication` | `ssi` | Executable name/path, profile identifier, priority (-1000 to 1000) |
| `RemoveApplication` | `s` | Executable name/path |
| `SetAutomationEnabled` | `b` | Enable or disable the existing automatic profile service |

### File and personalization methods

| Method | Input | Output | Behavior |
| --- | --- | --- | --- |
| `ExportSettings` | empty | `s` | Query the saved settings as JSON |
| `ImportSettings` | `s` | `s` | Validate and save settings JSON, then reapply an active built-in profile |
| `ListWindows` | `h` | `s` | Query Windows entries with one-based indices |
| `ImportWindows` | `shi` | `s` | Update a profile using the file and one-based index |
| `ExportWindows` | `s` | `h` | Export a profile by ID |
| `ImportWindowsCollection` | `h` | `s` | Append profiles with new IDs |
| `ReplaceWindowsCollection` | `h` | `s` | Replace the custom collection and preserve referenced IDs |
| `ExportWindowsCollection` | empty | `h` | Export the custom collection |
| `ImportPersonalization` | `hhb` | `s` | Import the HKI and BA descriptors. The boolean explicitly authorizes replacement. |
| `ResetPersonalization` | empty | `s` | Revert profiles to standard filters |
| `RetryPersonalizationCleanup` | empty | `s` | Retry cleanup of retired banks |
| `GetPersonalizationCleanupStatus` | empty | `s` | Query pending cleanup entries |

Clients open local files and publish exports atomically. Each input descriptor
must reference a regular file of at most 16 MiB. The service takes a bounded
copy from offset zero without changing the sender's offset. Input seals are
optional. The service returns Windows exports in sealed memory files.

Both CLI names use the same service as the GUI. Hardware changes also emit
`StateChanged`. The independent automation watcher is visible through periodic
`GetState` calls.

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
| Lock unavailable before a write | `dev.zeroday0619.Error.Busy` |
| Device unavailable before a write | `dev.zeroday0619.Error.DeviceUnavailable` |
| Unconfirmed device write or failed refresh after a mutation | `dev.zeroday0619.Error.OutcomeUnknown`. Refresh before taking further action. |
| Controller failure | `dev.zeroday0619.Error.OperationFailed` with the underlying diagnostic |
| Malformed method signature | D-Bus rejects the request before dispatch |

String limits are 4 KiB for the first argument and 64 KiB for the second,
measured in UTF-8 bytes. `ImportSettings` and `ExportSettings` allow 64 KiB of
settings JSON. When a method fails, clients should preserve their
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
| `preset_equalizers` | Object mapping Sony preset identifiers to their ten band gains in dB, for previewing a preset before `ApplyPreset`. Empty when the preset bank is not installed. |
| `device` | Headset status with `connected`, hardware `fields`, and available battery, firmware, microphone, and Bluetooth state. An H9 II model report adds `device_name` with the product name, including the FNATIC Edition when identified. |
| `device.incomplete_reports` | Optional list of report names that timed out. Only uninterrupted observations retain their last verified values and revisions. A disconnect or notification gap clears that history. |
| `device_stale`, `device_age_ms` | A busy device lock allows reuse of a connected snapshot for less than 15 seconds. Its age is in milliseconds. A disconnect or other read failure clears the cache. |
| `device_fields` | Array of metadata objects with `name`, `label`, `values`, and `labels` |
| `supports_playback_volume` | Whether the service distinguishes the active playback output from hardware volume controls. |
| `playback_sink` | Current default sink when it matches the active INZONE profile. Omitted when the route cannot be verified. |
| `host_levels` | `playback_volume` tracks `playback_sink`. The hardware fields `game_volume`, `chat_volume`, `mic_volume` and `mic_mute` remain independent. |
| `automation_rules_error`, `automation_status_error` | Separate diagnostics for loading rules and querying the systemd unit. The combined `automation_error` remains available to older clients. |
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

## Embedded Swift transport

[InzoneBus](../Sources/InzoneBus/) implements the client, introspection,
server loop and descriptor transfers in Embedded Swift. It calls libsystemd
directly. [InzoneDBus.h](../Sources/CInzoneDBus/include/InzoneDBus.h) declares
the ABI shared by the GUI and service. The original `inzone_dbus_call` entry
point remains available. `inzone_dbus_call_full` accepts descriptors and
returns the D-Bus error name separately. Callers release strings with
`inzone_dbus_free` and close each received descriptor.
