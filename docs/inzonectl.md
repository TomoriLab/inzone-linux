# inzonectl

`inzonectl` is an Embedded Swift client for the [session D-Bus service](dbus.md).
Run it as the desktop user. Commands share the GUI's control path. No command
opens a HID device or takes the headset lock. The service maintains a single
observation stream for the USB dongle. Repeated status calls share its snapshot.
When a headset write cannot be confirmed, the service reads back the state
without repeating the write.

## Getting started

```sh
inzonectl status
inzonectl profile list
inzonectl profile create "Evening" music
inzonectl profile set music playback_frames 256
inzonectl profile activate music
inzonectl --json device status
```

Use the ID printed by `profile create` or `profile clone` to address a custom
profile. Editing an inactive profile only saves it. Activating a profile changes
routing and can briefly interrupt audio. To clear an explicit block size, run
`inzonectl profile set music playback_frames null`.

## Commands

```text
inzonectl [--json] COMMAND

status
profile list | activate ID | restore | create NAME [BASE] | clone ID [NAME]
profile rename ID NAME | delete ID | set ID KEY JSON_VALUE
preset list | apply ID PRESET
settings show | import FILE | export FILE
device status | set FIELD VALUE
host status | set FIELD VALUE
automation list | bind APP PROFILE [PRIORITY] | remove APP | enable | disable
windows list FILE | import PROFILE FILE INDEX | export PROFILE FILE
windows append FILE | replace FILE | export-collection FILE [--force]
personalize import HKI BA [--replace] | reset | cleanup | cleanup-status
gui
```

- No arguments and `--help` print usage. `gui` launches the desktop executable
  next to the client. It detaches from all three standard streams so programs
  capturing the client output can finish immediately.
- `profile set` accepts one JSON value. Quote strings for both the shell and
  JSON, for example `inzonectl profile set music sound_mode '"standard"'`.
- `host set playback_volume 35` verifies the current INZONE output before
  adjusting it. `game_volume` and `chat_volume` control the hardware outputs.
- Device status includes the installed firmware versions when available.
  Firmware update operations are unsupported.
- Application rules accept priorities from -1000 to 1000. The independent
  `inzone-tools auto-watch` process applies these rules under the profile lock.
- `settings show` and `settings export` use `ExportSettings` to read only saved
  overrides. The size limit for a settings file is 64 KiB.
- Windows profile indices start at 1. `windows append` assigns new IDs.
  `windows replace` replaces the custom collection and checks active profiles
  and automation references. Collection export requires `--force` to overwrite.
- Windows and personalization inputs must be regular files up to 16 MiB
  each. The client sends descriptors over the session bus. `--replace`
  explicitly authorizes replacing existing personal filters.
- The client writes exports through a temporary file in the destination
  directory. Missing parents are created with mode 0700. Exported files have mode 0600.

## Script interface

`--json` prints one compact UTF-8 document and a newline to stdout on both
success and failure. Diagnostics about legacy user units go to stderr.
The following examples show a successful profile creation and a busy service.

```json
{"version":1,"ok":true,"data":{"id":"c8a12122-a351-40c0-90e0-e542e37a5768"}}
```

```json
{"version":1,"ok":false,"error":{"code":"busy","message":"Another operation holds switch.lock."}}
```

Use `data` for the selected result. Profile and Windows lists are arrays.
`status` returns the full state. A successful observation of a disconnected
headset is a successful query. A device or automation read failure returns
exit 1. Cached device results include `device_stale` and `device_age_ms`.
Host queries with no usable levels fail when the backend reports an error.
Partial results keep the available levels and write the diagnostic to stderr.
If output fails, check state before repeating any command that changes data.

An older service cannot accept the result-bearing profile commands. Update
the service and restart it before retrying. A missing creation ID, malformed
reply or lost connection after a write is an uncertain outcome (exit 5).

| Exit | Meaning |
| ---: | --- |
| 0 | Success |
| 1 | Local I/O or operation failure |
| 2 | Invalid arguments or request |
| 3 | Bus, service or required method unavailable |
| 4 | Busy before a write. The request may be retried. |
| 5 | Outcome uncertain. Read the state before deciding whether to retry. |

## Compatibility

`inzone-profile` translates legacy flags to the same Embedded Swift request
code. It keeps the original stdout formats and reports deprecation on stderr.
The compatibility command keeps the multiline JSON layout and exits with 1
on failure. Its `--gui` mode waits for the desktop and also checks
`~/.local/bin` when no sibling is available. `--auto-config` reads saved rules
even when the running state of the automation unit is unavailable. Use `inzonectl --json`
for detailed status codes.

| Legacy invocation | Current command |
| --- | --- |
| `inzone-profile music` | `inzonectl profile activate music` |
| `inzone-profile --set fps drc 1` | `inzonectl profile set fps drc 1` |
| `inzone-profile --device-status` | `inzonectl device status` |
| `inzone-profile --auto-bind game fps 10` | `inzonectl automation bind game fps 10` |
| `inzone-profile --gui` | `inzonectl gui` |

The old `--auto-watch` and `--run-filter-chain` unit commands forward to
the sibling `inzone-tools` binary. The retired `--tui` flag returns an error.

## Installation and diagnostics

`make install` provides the CLI, service and activation files without Qt.
`make gui-install` adds the optional desktop. The Debian package includes both.
After upgrading a running service, use
`systemctl --user try-restart inzone-control.service`. Set `INZONE_DEBUG=1`
in the service environment to enable diagnostics.

The profile watcher and filter-chain launcher run as separate `inzone-tools`
processes. A warning from `status` identifies old per-user units that still
invoke `inzone-profile`. Refresh the setup before removing the compatibility
command.
