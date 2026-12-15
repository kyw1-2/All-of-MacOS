# Audio 8.0.1: release checks and limits

This is a verification plan, not a listening-test result. Keep the source SHA, CI run IDs, signed release version/build, and installed process identity together. Do not infer sound quality from screenshots, a launch, or a count of passing tests.

## What 8.0.0 demonstrated

At `e7666a3a`, previews deliberately disabled the real engine. At the same time, the five sample rows in `AppAudioMixerService.previewSamples` all reported playback, three claimed applied processing, and none owned a tap. The `audio-outputs` contract checked only the two device fixtures. That explains how an off screen could look live **and pass CI**. It does not establish a hardware failure. Native playback can legitimately continue when AOM mixing is off.

## Before publishing

Run on the **same candidate SHA**. Use the full page matrix after shared shell/sidebar changes; name the extra audio fixtures explicitly because `extras=all` is the baseline set only.

```sh
gh workflow run tests.yml --ref "$branch"
gh workflow run ui-snapshots.yml --ref "$branch" -f scope=full \
  -f extras='audio-outputs audio-mixing-off audio-mixing-on'
```

Check the job conclusions, PNGs and corresponding JSON for both appearances. An on preview is simulated: it must never enable the real engine or write audio preferences. Read these assertions as UI or policy checks, not observations of physical devices.

| Scenario | Required evidence |
| --- | --- |
| Off / saved mix | Five sample rows, zero live meters, zero applied rows. App controls read as saved, not live. A writable native master remains usable; it does not claim AOM effects. |
| On / mixed outcomes | Three applied rows, two live meters. Muted, pending and failed cases are distinguishable. No success indication from a saved route alone. |
| In-flight work crosses off, sleep, wake or route change | Older gathers and delayed recoveries cannot reattach a stale tap. A failed process-list read is not proof of an empty list. Retry is bounded. |
| Mute-only remote session, then unmute with receiver unavailable | Release the muting tap rather than waiting silently. Do not change the system output or a different app's route to recover. |
| Route switch, recycled HAL ID or device reconnect during a drag | Reject stale writes and completions. Verify UID **and** ID; matching name alone is insufficient. Preserve preference when disconnected. |
| Delayed monitor-volume command | An unrelated display must never inherit a media-key write. Recheck the output binding when the queued write runs, not just when the key was pressed. Never invent an unmute level. |
| Short, missing, planar or surplus input; clear during resampling | Only complete frames count as capture. DSP advances on the rendered clock. Old resampling history cannot contaminate the new stream after a clear. |

Treat success from [AudioObjectSetPropertyData](https://developer.apple.com/documentation/coreaudio/audioobjectsetpropertydata%28_%3A_%3A_%3A_%3A_%3A_%3A%29) as a request, not confirmation. The SDK's `AudioHardware.h` describes asynchronous HAL property changes. Confirm the requested property on the **same** device before claiming success.

Apple documents that a [Core Audio process tap](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) can suppress native playback. Review teardown on every failure edge: [stop the specific IOProc](https://developer.apple.com/documentation/coreaudio/audiodevicestop%28_%3A_%3A%29), [remove its registration](https://developer.apple.com/documentation/coreaudio/audiodevicedestroyioprocid%28_%3A_%3A%29), and release only AOM-owned resources, including the tap. A mute-only session has no IOProc. The SDK's `AudioHardware.h` notes that [aggregate destruction](https://developer.apple.com/documentation/coreaudio/audiohardwaredestroyaggregatedevice%28_%3A%29) can complete asynchronously. An API call alone is not proof that teardown succeeded or that sound resumed.

## Installed release: non-disruptive smoke check

After the signed install and normal launch, run the following on the Mac, then repeat after a short observation interval. This checks signature integrity, version, process lifetime and the actual executable mapped by the process. Compare against the trusted release signer and the verified release artifact separately. A missing PID, multiple PIDs, or an inaccessible executable mapping is **not** a pass.

```sh
(
  set -eu
  app='/Applications/All of MacOS.app'
  bin="$app/Contents/MacOS/AllOfMacOS"
  info="$app/Contents/Info.plist"
  codesign --verify --deep --strict "$app"
  for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do
    /usr/libexec/PlistBuddy -c "Print :$key" "$info"
  done
  pid="$(pgrep -x -u "$(id -u)" AllOfMacOS)"
  case "$pid" in ''|*[!0-9]*) exit 1 ;; esac
  ps -ww -p "$pid" -o pid=,lstart=,comm=
  disk="$(stat -f %i "$bin")"
  live="$(/usr/sbin/lsof -a -p "$pid" -d txt -Fin |
    awk -v target="$bin" '/^i/{i=substr($0,2)} /^n/ && substr($0,2)==target {print i}')"
  test -n "$live" && test "$disk" = "$live" || exit 1
  printf 'Installed and running inode: %s\n' "$live"
)
```

Count only new AOM/coreaudiod incident reports since launch in the user and system DiagnosticReports folders. Scope unified logs to the new PID and launch time; summarize errors/faults without exporting raw messages, names or UIDs. AOM's event ring is in memory; absence of an `audio-events-*.json` export means **no export**, not zero events.

Do not change output, mute, volume, permissions, preferences or playback, restart Core Audio, or start a recording for this check. Without a separately authorized physical playback test, long-run continuity, audible restoration after failure, USB/Bluetooth reconnection, sleep/wake and AirPlay receiver behavior remain unverified.
