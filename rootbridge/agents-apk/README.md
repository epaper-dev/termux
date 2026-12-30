# The apps of the agents

One small app each for Claude Code, Codex and OpenCode (`dev.epaper.rootbridge.agent.<name>`). Android gives every app a user number of its own,
and an agent that runs under it cannot touch what belongs to another one.

- **With root** the app only lends its number and its permissions. Rootbridge starts the agent under that number (`agent_run` in
  `../termux/bin/rootbridge`).
- **Without root** nobody but the app can start a program under its number. So the app keeps a guest of its own and starts it with proot. Termux
  asks for a session, and its window shows it.

## A session without root

1. **Pairing, once:** `rootbridge-app-run.py pair` opens the app. It shows a number, Termux the same one, and after your yes Termux gets a
   secret. The app does nothing for a caller without it. The agent can read the secret (it has the number of the app), but it only opens
   the app that the agent is in already.
2. **A request:** `../termux/lib/rootbridge-app-run.py` waits on a port of `127.0.0.1` and starts the service of the app with the port, a
   token for this one connection, and the secret. Without the right secret the app does nothing, not even answer. Whoever connects shows the token.
3. **The guest:** its system, the home and the work folder come from Termux, each as a tar (`unpack`). A new system takes the place of the old one;
   a home and a work folder that are there belong to the agent and stay. The tar has to be made inside the guest and with
   `tar --hard-dereference`, and when it fails the app keeps nothing: outside, a hard link of proot is a link into a folder of Termux, and an app may not make hard links.
4. **The session:** the app starts proot with `guest/session.py`, which connects to Termux and runs the program, in a terminal of its own when
   Termux has one. Input, output, errors, the size of the window and the exit status go through as frames. When Termux ends, the session ends.
5. **The exchange folder** (login links, the switches of reading aloud, notes for the agent): Termux cannot see a folder of the app, so there is one on
   each side, and one session of the agent keeps both the same (`../termux/lib/rootbridge_exchange.py`). Only small ordinary files with plain names
   travel; what Termux gets is as little trusted as with root.
6. **The shared folder** `/root/share` is `rootbridge-share` in the storage of the phone. Every app with the permission for the storage can read it.

`remove` deletes the guest with the home and the work of the agent; Termux has to ask the user before.

`proot`, `session.py` and `rootbridge_exchange.py` lie in the folder of the app that belongs to Android (`lib/`), where the agent can only read them. The rest of the guest
belongs to the agent. The app takes no wake lock: whether the phone stays awake is up to Termux, as with root.

| File | What it is |
| --- | --- |
| `src/…/MainActivity.java` | the question before the pairing, and the permissions |
| `src/…/SessionService.java` | answers the requests: a session, a new guest, the state, the sound |
| `src/…/Sound.java` | the loudspeaker and the microphone for the agent |
| `src/…/Guest.java` | the guest below the files of the app, and proot |
| `src/…/Link.java`, `Pairing.java` | the connection to Termux, and the secret |
| `src/…/RootPairing.java` | the pairing without a question, only for root |
| `guest/session.py` | the other end of `rootbridge-app-run.py`, in the guest |
| `../termux/lib/rootbridge_exchange.py` | keeps the exchange folders the same, used by both ends |
| `prebuilt/` | the signed apps of this version: their release, checksums and contents |

## Build

`bash build.sh <folder>` (what it needs stands at its top; the workflow `rootbridge_agents_apk` runs it). To try the apps on a phone beside the real
ones, build them under another name, `PACKAGE=dev.epaper.rootbridge.agenttest LABEL="Rootbridge Test" bash build.sh <folder>`, and set
`RB_AGENT_PACKAGE` to that name in Termux. proot, libtalloc and libandroid-shmem come from the packages of Termux
(GPL-2.0, GPL-3.0 and BSD-3-Clause; the sources are at <https://github.com/termux/proot> and <https://github.com/termux/termux-packages>).

## The separation without root

`install.sh --separation` offers it. `rootbridge separation setup` pairs the apps and copies the shared guest into each (`../termux/lib/rootbridge-apps.sh`): the system for all, the home as with
root (`rootbridge-agent-home.sh`), the work folder for Claude. From then on the sessions run in the apps. `separation off` brings the homes and the work of
Claude back, `work` copies the work folders, `on` goes into the apps again and brings along what is new in the shared guest, `remove` deletes the guests in them.
What comes back lies in Termux for a moment, so `off` and `work` ask the apps for the sizes first and stop when there is no room. `rootbridge backup` and
`restore` need nothing of their own: their programs run in the apps like a session.

The hooks, the settings and the programs of Rootbridge lie in the APK, in a folder that only Android writes (`make-guest-files.sh` collects them: they are what
`../guest/install-guest.sh` installs). At each start the app puts them over their places in the guest, and closes `/etc/claude-code`, `/etc/codex` and
`/usr/local/lib/termux-rootbridge`: nothing can be put beside them (but into the empty folders above the skill `/speak`, for one session: a skill there can do no
more than one in the home). Termux names the settings that fit the switches and sends
`/etc/termux-rootbridge.conf` of the shared guest along. So a new version of the hooks is a new version of the app here.
Managed settings of your own (a rule in `managed-settings.json`, lines in `requirements.toml`, other files in those two folders) would not count there.
So nothing is dropped silently: with any of them in the shared guest, the setup and each start stop and name them (`../termux/lib/rootbridge-own-policy.py`).
This is weaker than with root. The agent cannot change these files, but the rest of the guest is its own: it can replace the Python that runs the hooks, move the
folders around them, and change the configuration until the next start. And it has the user number of the app: it can
read the secret of the pairing and start proot by itself, with other files in their places. Android does not tell a service who sent a request, so the app cannot
tell this from Termux. So the hooks here hold an agent that makes a mistake, not one that wants to get past them; for that, use the separation with root.

`rootbridge agents-install`, `agents-renew` and `update guest` hand an app to Android, which asks in its own window; Termux checks the certificate before and the
installed file after. Every app may read the file of another one, so Termux sees by itself which app is old. `rootbridge update apt` lets each agent update the packages
of its own guest, and `rootbridge protect check` tries in each app to change the protected files.

The apps that `prebuilt/` names are made for a release, with its key, not at each change of a hook.

## Sound

The app plays for Claude and Codex, and records for Claude (`/voice`), with root and without. At each start `rootbridge` asks for it (`rootbridge-app-run.py sound`)
and hands the way to it to the session (`RB_SOUND`, `../guest/lib/rbsound.py`); `rootbridge-speak-play`, `rootbridge-ptt-watch` and `../guest/lib/rec` connect there. The app lets in
only its own user number, so no other app hears or records anything, and it records only with `VOICE=on` and with the permission of Android. The name of
the socket is random. Another app may still see it and take it while the app does not run, so the app proves itself first, with a second random word that only Termux, the app and the
session know. Like everything else this needs the pairing. With root
nobody is asked for it: at the first start root brings the app a secret itself (`RootPairing.java`, a provider, because Android tells it who calls), and the app gives its sound
from the next start on.

Android may refuse the microphone for a moment: up to version 9 it does while any other recording runs, also the one before of this app. So the app tries again
for two seconds, at the start and in the middle of a recording. `rootbridge voice status` names when and why it failed the last time, also when it went on after that.

`rootbridge voice stop` ends the sound of the sessions that run, and returns when no app records any more; `voice start` brings it back.

With root an app or a guest from before goes on through PulseAudio in Termux: `rootbridge update guest` brings the programs, `agents-renew` the app. Root allows
Claude's app the microphone with `VOICE=on` and takes it away with `VOICE=off`, each at the next start. What you have decided in the settings of Android stays; without the
permission Claude records through Termux. Without root you allow it in the app, and only you can take it away: Rootbridge does not use it with `VOICE=off`, but
the agent has the number of the app, and with it the permission. An app from before has no microphone.