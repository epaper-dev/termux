# Probe app: the user separation without root

With root, Claude Code, Codex and OpenCode run under the user numbers of three small apps (`../agents-apk`). Without root Termux cannot
start a program under the number of another app, but an app can start one itself. This app tries that out: it brings proot and a small guest
(Alpine) and starts it under its own number. It is only a test, nothing of Rootbridge uses it, and it does not touch the agents or their apps.

Six questions, answered by the button "Bericht":

1. Can it be installed through the ordinary window of Android, and does Termux find it?
2. Does it get the storage, the battery exception and the microphone through ordinary windows?
3. Does the guest run with network, and can it be used in a window of Termux?
4. Does it go on while the screen is dark? (a sign of life every 30 seconds; the report names the longest gap)
5. Do recording and sound work straight from the app, also while Termux is in front?
6. Can the agent change a hook that lies in the APK?

## Use

    bash build.sh <folder>                      # on a computer with the Android SDK, a JDK, python3 and curl
    cp rootbridge-probe.apk /sdcard/Download/   # on the phone, in Termux; then tap the file in the file manager

With a Termux from this repository that has `ApkInstaller`, `termux-open rootbridge-probe.apk` does the same without the copy. Any other Termux
ends in "There was a problem parsing the package" unless `allow-external-apps` is on. Leave that setting off.

In the app the buttons 1 to 4 from the top. A window of the guest in Termux: `python3 window.py`, then tap "Öffnen" in the app. The report also
lies in `Download/rootbridge-probe.txt`. To remove everything: uninstall the app (its guest goes with it).

## Result on a Hisense A9 (Android 14)

| Question | Result |
| --- | --- |
| 1. Installation | Through the ordinary window; the app has a user number of its own, and Termux opens it. |
| 2. Permissions | Storage, battery exception and microphone, all through ordinary windows. |
| 3. Guest | Network, storage and a window in Termux work. |
| 4. Dark screen | 116 signs of life in 59 minutes, longest gap 139 seconds, always online. A whole night is not measured. |
| 5. Sound | The recording has sound, also while the app is in the background, and the playback was heard. |
| 6. Hook | Unchanged after the attacks from the guest and without proot; the APK is not writable. The other programs of the guest can be replaced. |

In the window `id` says root: proot only pretends that. The real number is the one in the report.

## What it does not show

- The hook and proot lie in the folder of the app that belongs to Android. The other programs of the guest belong to the agent, which can
  replace them, and it can end the app. With root they belong to root: that stays the stronger protection.
- Any app can ask for a window, so the app asks the user each time. The real apps would need a permission that only apps with the same
  signature hold.
- The app targets SDK 28 like Termux: a newer target may not run programs from its own files.
