# termux-rootbridge

**Run Claude Code on Android (Termux + proot-distro) with every real-root action confirmed inside Claude Code — and with logins that just work.**

[Deutsch](README.de.md) · [Español](README.es.md) · [Comparison with other projects](docs/COMPARISON.md) · [Login & MCP details](docs/LOGIN.md) · [Security](SECURITY.md)

> **Version 3.** `rootbridge version` shows the exact number. New: each agent can run under its own Android user number, [with and without root](#with-and-without-root).
> Unit and integration tests pass (notice hook, login hook, daemon, installers).
> Confirmed on a device (Hisense A9): the root prompt also in bypass mode, a complete `/login` including the automatic
> `localhost` redirect, opening the browser from the guest and copying links into the Android clipboard (through the
> daemon and with the `c` key through tmux). Still to check: the exact `tool_response` format of MCP login tools.
> See [what is verified](#what-is-verified).

## What problem does it solve?

If you run Claude Code inside an Ubuntu guest (proot-distro) in Termux, three things get in the way:

1. **Real Android root is out of reach.** `su` inside proot collides with Magisk. This project runs a small
   daemon *outside* proot that executes `su -c` for the guest — but only for commands you confirmed.
2. **You want Claude to work autonomously** (no question for every `ls`) **but never touch the phone's system
   unasked.** A hook turns every root-capable command (`androidsu`, `adb`, `fastboot`, `su`, `magisk`, ...)
   into an ordinary permission prompt *inside Claude Code* — also in bypass-permissions mode.
3. **Logins are painful on a phone.** The OAuth/MCP link is hundreds of characters long, wraps over many lines
   and picks up spaces when you copy it. The login link is now opened in the Android browser for you, or copied
   cleanly with one key.

There is no second terminal window and no popup any more (v1 needed one).

## How it works

```
Agent: Claude Code or Codex (Ubuntu guest)        Termux (outside proot)
──────────────────────────────────────────        ──────────────────────
Bash: androidsu 'id'
androidsu ── request (file in ~/.rootbridge) ──▶  rootbridge-daemon (headless)
                                                  Android dialog "Android-Root: Claude Code"
                                                    ← you answer Yes / No, in Termux
                         ◀──────── result ─────   yes → su -c 'id'     no → refused (exit 99)
rootbridge-hook.py (PostToolUse, UserPromptSubmit)
  ◀── the note of the daemon: "the user refused `id`, no workarounds"
```

<p align="center"><img src="docs/images/android-root-dialog.png" width="300" alt="The Android dialog: Android-Root: Claude Code, the command and the deadline, with the buttons NO and YES"></p>

The dialog of the daemon for one request: who asks, the command, the deadline. (The buttons are English here: the stock Termux:API.
The Termux:API of this repository, `api/`, shows them in the language of the phone and counts the deadline down.)

* **No confirmation, no root.** The daemon in Termux shows an Android dialog (`termux-dialog`, package `termux-api` and the
  Termux:API app) for every `androidsu` request, with the command and the agent that asked. Its answer is the output of
  the dialog itself, never a file the guest could write, so neither Claude Code nor Codex can approve anything. No answer
  within `ASK_TIMEOUT` (120 s), a missing dialog or a command longer than 4000 characters means refused. With the Termux:API of
  this repository (`api/`) the dialog has the buttons in the language of the phone (Ja/Nein, Sí/No, else Yes/No), a title that
  counts down to the deadline and closes itself then, only a tap on a button answers it, and the notification sound of the phone
  comes with it (`ASK_SOUND=off` in the Termux config turns that off; silent mode counts). With any other Termux:API build
  the buttons are English, there is no countdown and no sound, and a dialog you swipe away (or a keyboard that hides it) shows
  again until you tap Yes or No; a Yes within one second of the dialog appearing counts as a slip and is asked again.
* **Refusals reach the agent.** The daemon leaves a note for the agent that asked (`~/.rootbridge/events/`), and the hook
  `rootbridge-hook.py` (PostToolUse and UserPromptSubmit, in the managed settings of Claude Code and in
  `/etc/codex/requirements.toml` for Codex) hands it over as context: you said no, no workarounds (`su`, `adb`, bridge files).
* **What a root command changes is saved first.** Before it asks, the daemon reads from the command which files change
  (redirections, `sed -i`, `cp`, `mv`, `rm`, `chmod`, …) and says so in the dialog, or warns that it cannot tell (a script,
  `settings put`, `find -delete`, …). After your Yes it saves them, then runs the command; if saving fails (more than 50 MB,
  an error), the command does not run; only a file that is written through a link which the command makes itself does not stop it when it is too large, the answer then
  says that it is not saved. The backups lie in `/data/adb/rootbridge/backups`, which only Android root reads and
  writes, for 30 days; `rootbridge root-restore` lists them and brings one back. They cover what the command names, not what
  a script does inside it or what Android keeps elsewhere.
* **The guest is cut off from Termux.** Agent sessions and shells open with `proot-distro login --isolated` and bind in
  only `~/.rootbridge`, the shared storage (`/sdcard`) and, for voice, the PulseAudio cookie: no Termux home, no `usr`, no daemon, no `su` wrapper
  (`GUEST_ISOLATE=off` in the Termux config switches that off). The hooks therefore use the guest's own `python3`.
* **Autonomy elsewhere.** Anything that is not root-related (including `/sdcard`) runs without questions.
* **Login links.** `/login`, `/mcp`, `claude mcp login <server>` open the browser through `BROWSER`/`xdg-open`;
  `mcp__*__authenticate` results are intercepted so the long link is opened and copied instead of printed.

## Requirements

* Android with Termux (F-Droid/GitHub build), `proot-distro` with an Ubuntu guest, Claude Code installed in the guest
  (`curl -fsSL https://claude.ai/install.sh | bash`); `install.sh` sets up what is missing of this and of the packages below
* Root (Magisk, KernelSU, ...) is optional, see the table below
* Onyx Boox: in the app overview, under App Management → App Freeze, switch **Termux** and **Termux:API** off (also
  Termux:Boot and Termux:Widget if you use them). A frozen Termux:API shows no root request, so every request is refused;
  check again after reinstalling one of these apps. This switch is separate from the permission to run in the background.
* Termux packages: `tmux proot-distro python coreutils util-linux termux-api` and the Termux:API app: the dialog that asks
  you for every root request (without it every request is refused), the browser hand-off and the clipboard
* Guest packages: `python3` (the guest's own, for the hooks), coreutils with `sha256sum`, `od`, `timeout`
* Claude Code ≥ 2.1.295 (`onFailure: "block"` for hooks)
* Codex (on by default, `--no-codex` leaves it out): `install.sh` installs it with the official installer; the Claude Code
  plugin also needs `git` and `nodejs` (≥ 18.18) in the guest (the pre-commit review needs only `git`), and Codex needs `bubblewrap`
  (`bwrap`). The installer sets up these packages with `apt`.

### With and without root

One installer for both: it looks for root itself and asks only for what the phone can do. `--no-root` / `--root` decide it by hand (for a
root manager that hides `su`), stored as `PHONE_ROOT=auto|on|off`. `rootbridge status` says what was found.

| | without root | with root |
|---|---|---|
| Claude Code, Codex, OpenCode, login links, widgets, backup | yes | yes |
| Dictation, push to talk (widget, key bar), reading aloud | yes, Android asks for the microphone | yes |
| Long press on Home | you choose Termux as the assistant in the settings | set by the installer |
| Android ending background processes | a switch in the developer options | set by the installer |
| Headset key (long press) | you choose Termux for Android's voice search | read as root, set by the installer |
| Side key | no | yes |
| Root commands with your confirmation, and their backup | no, answered with code 127 at once | yes |
| Agents under their own user numbers (`--separation`) | yes, each in its own app; you confirm every app in Android | yes, installed by root |
| Hooks an agent cannot change | with `--separation`: they lie in the apps; holds mistakes, not intent | with `--separation`: root owns them |

**Separated agents without root.** `bash install.sh --separation` loads one small app for each installed agent, and Android asks whether to install it
(this needs the Termux app of this repository). Then each app asks once whether this Termux may use it; there you also allow the
shared storage, running in the background and, for Claude, the microphone. Each agent gets a copy of the guest in its app, about 1 GB each; the shared guest (the one of proot-distro, where all agents run together without the separation)
stays, and `--no-separation` brings your conversations and work back (`--separation` takes them along again). The shared folder `/root/share` lies on the shared storage, where other apps can read it.
A new version of the hooks is a new version of the apps: the installer offers it, and you confirm it in Android. What this does not
hold back: [SECURITY.md](SECURITY.md).

## Install

In a **Termux** shell (not inside proot), first update all Termux packages; if it asks about a configuration file, press Enter. Without this, the new `git` can
fail to start with `CANNOT LINK EXECUTABLE`:

```bash
pkg upgrade -y
```

Then load the repository and start the installer:

```bash
pkg install -y git
git clone --depth 1 --filter=blob:none --sparse https://github.com/epaper-dev/termux
cd termux
git sparse-checkout set rootbridge
cd rootbridge
bash install.sh
```

`epaper-dev/termux` also holds the Termux apps (`app/`, `float/` and others, about 110 MB). The sparse
checkout fetches only `rootbridge/` (about 1.5 MB), which is all the installer needs. To update later, run
`rootbridge update`; it does not need the clone. A plain `git clone --depth 1 https://github.com/epaper-dev/termux` works too and
gives you the whole repository.

The installer sets up what is missing, by itself and without asking: the Termux packages (`pkg install`), the Ubuntu guest
(`proot-distro install`, a download of a few hundred MB), `python3`, `curl` and the certificates in the guest, and Claude Code
with the official installer. On a device that has it all, only the normal installation runs. Run it again after a failure.
Still manual: the root grant for Termux (your root manager asks on the first request), opening Termux:Boot once, putting the
**Claude** widget on the home screen, and the Claude login (`/login`; the browser opens by itself). `--no-setup` changes
none of this and only tells you what is missing (`--no-deps-check` skips the package part, `--no-guest` the guest part).
`--setup`, the option of earlier versions, is still accepted and does nothing extra.

**Autonomous mode is on by default** (`--autonomous yes`): the installer sets `skipDangerousModePermissionPrompt` in the guest's
`~/.claude/settings.json`, so Claude Code shows no warning dialog for bypass mode, and `permissions.defaultMode` to
`bypassPermissions` (only if you have not set a default mode yet), so Claude Code **starts in bypass mode**. Bypass mode runs
inside the proot guest, and every Android-root command still asks for confirmation (also in bypass mode). `--autonomous no`
leaves both settings alone (a value set earlier stays), `--autonomous ask` asks on a terminal.

The installer also sets the **model** to `opusplan` (Opus plans, Sonnet works), again only if `settings.json` has no model
yet. `--model NAME` always writes the given model, `--model none` leaves it alone. And it creates the **working directory
`/root/work`** in the guest, where Claude Code starts (`WORKDIR` in `/etc/termux-rootbridge.conf`; a value you set there
stays). Before, the folder was never created, so a fresh installation started Claude Code in `/root`. An old default
`WORKDIR=/root/workspace` is moved to `/root/work` if the folder `/root/workspace` does not exist.

Then start Claude Code with the **Claude** widget, or type `claude` (alias for `rootbridge attach claude`) in a Termux
shell. `codex` opens the Codex session; `ubuntu` opens a plain Ubuntu shell. After installation, run `source ~/.bashrc`
or open a new Termux window to load the shortcuts.
The first Claude start creates the session: it starts the daemon, runs `claude update` (at most once every 6 hours) and
starts Claude Code; the guest's packages are updated in the background afterwards (see below). Later starts just attach
to it.
**Ordinary Termux windows stay plain shells** (with the colours loaded), nothing starts by itself. With Termux:Boot the
session is created in the background after a reboot (`rootbridge start --no-attach`). Claude **starts in bypass
mode** (with `--autonomous no`: in the mode of your `settings.json`); press **Shift+Tab** to switch modes (on a phone use the **S-TAB** key
the installer adds to the Termux extra keys row, see below).

**Phone storage, backup and restore.** When Termux has no access to `/sdcard`, the installer runs
`termux-setup-storage` at the start (Android asks); `openssl` (package `openssl-tool`) comes along when missing.
`rootbridge backup` saves the settings and logins of Termux and the guest into `/sdcard/backup/termux`: `a.tgz`
(settings), `k.enc` (logins, the rootbridge configs and the settings of git, Claude Code and Codex, encrypted with your password), `h` (checksums) and
`m` (a seal made with your password); the previous backup stays in `previous/`. What is saved is a base list (rootbridge,
git, SSH keys of the guest, Claude Code with its plugins, Codex, OpenCode with its config, skills and logins, your voice for Articulino); your own lines go into `~/.config/termux-rootbridge/backup.list` (it travels, encrypted, inside the backup: a restore on a
new installation reads it first, so everything it names comes back) (`settings|secret
termux|guest PATH`, `exclude termux|guest PATH`). `rootbridge restore` checks the checksums and the seal with your password
(other apps can write to the shared storage; a missing, empty or unreadable seal is refused, an older backup without
one only with `--legacy` and after you typed "ja"; `exclude` lines hold for restore too), shows what goes where,
asks, then copies, never through a link; nothing from the folder runs. With separated agents each one hands over and gets back its own files under its own user number; what only your own list names and no agent has (a signing key in `/root`, say) comes from the shared guest and goes back there (for a restore all sessions must be closed), and a backup fits both ways, with and without the separation. On a new installation with a backup the installer asks with the other questions whether to restore it at
the end.

**Conversations and work folders** come along only when you ask for them, because they are big: `rootbridge backup --chats` saves the
conversations of Claude Code, Codex and OpenCode, `--work` the work folders, with and without root. Each agent gets a file of its own for
them, encrypted with your password (`chats-claude.enc`, `work-claude.enc` …), beside the others; a later backup without the switches leaves
them as they are, with their password too (`restore` asks for it when the new one does not fit). All sessions must be closed. `rootbridge restore` asks for each of the two, `rootbridge restore --chats --work` brings only
them back. Nothing is overwritten: a project that is in the work folder already goes beside it into `aus-sicherung-<time>/`; a conversation
that is here already stays (missing ones are also added to the databases of Codex and OpenCode, when their versions match), or you let it be replaced, and the old one is kept in `~/.rootbridge-vor-wiederherstellung`.
The common work folder of an installation without the separation goes to Claude where the agents are separated; when Claude does not run
there, to another agent (`restore` asks when there are several). On a fresh installation the installer names the command for them at its end; the guest is not ready for them before.

**What comes back** is yours to choose: `rootbridge restore` numbers what it would restore, asks whether to take the
device configuration (device file, Termux keys row, and in the config the device, its keys, the phantom process killer
and the Remote Control name; on another device say no: you get the logins, the device keeps its own), and which numbers
to leave out. `--no-device` leaves the device configuration out without asking.

**Ubuntu or Debian as the guest** (`--distro ubuntu|debian`): on a device without a guest the installer asks once
(Enter: Ubuntu) and stores `DISTRO` once the guest is there; the widget is named after it. `ubuntu` and
`debian` each open the shell of that guest, and the other one when it is not installed. With an installed guest `--distro` switches: the sessions stop, the old guest stays
(back with `--distro` and its name, remove it with `proot-distro remove NAME`), and on a terminal the installer offers to
take its settings and logins along (a backup of it into `/sdcard/backup/termux-NAME`, restored into the new guest, which
asks what of it) and the work folder (copied into the new guest when that one is empty) with the conversations of Claude Code (the ones
the new guest lacks, when both use the same work folder path). In a guest without uutils
(Debian) the coreutils packages are not held back from upgrades.

**Questions first.** The installer asks all its questions at the start, before it installs anything; then it runs
through without asking. In an interactive Termux shell each question comes only once: the answer is stored in the Termux
config, and its option changes it later: Claude Code (`--claude`/`--no-claude`), Codex (`--codex`/`--no-codex`; with both
installed, Codex checks every commit of Claude Code), the **language** (`--language de|en`: the language of Claude Code,
the texts in its CLAUDE.md and the voice that reads aloud), the device name (`--remote-name NAME`), **reading aloud** (`--speak`/`--no-speak`) and **voice
dictation** (`--voice`/`--no-voice`) apart, the keys for push to talk (only with dictation) and Android's **phantom process
killer** (`--phantom-killer-off`/`--phantom-killer-on`, needs root) and the **separation of the agents** (`--separation`/`--no-separation`,
default no: the installer loads the small apps from a release of this repository (`agents-apk/prebuilt`), installs them, copies the guest and protects the
hooks, without root as described above; running sessions are ended for it; the shared guest stays, and `--no-separation` brings everything back, also the conversations and the work, and `--separation` after it takes along what is new).
The phantom process killer ends the child
processes of an app beyond 32 ("Trimming phantom processes"), tmux with the sessions among them. Switched off, the
installer runs `rootbridge phantom-killer off` as root on every run (an Android update may set it back). So that Android does not turn
it back by itself, it also stops loading system settings from remote (`device_config`), for the whole phone; `on` lifts
that again;
`rootbridge phantom-killer on|status` work by hand too. Without root: Developer options, "Disable child process
restrictions". A question says when it needs root. With **reading aloud only** PulseAudio opens no microphone and the
guest cannot load one (module loading is shut). It can still listen to what Termux programs play through PulseAudio, in
practice only the reading aloud itself; Android apps such as music players do not play through it.

Options: `--no-setup`, `--no-guest`, `--no-boot`, `--no-migrate`, `--no-colors`, `--no-widgets`, `--no-extra-keys`, `--autonomous yes|no|ask`, `--model NAME|none`, `--remote-name NAME`,
`--apt-upgrade 6h|<N>h|daily|always|off`, `--no-apt-upgrade`, `--claude-update 6h|<N>h|daily|always|off`, `--no-claude-update`, `--codex-update 6h|<N>h|daily|always|off`, `--no-codex-update`, `--no-claude`, `--no-codex`, `--cross-session` / `--no-cross-session` (see [Messages from your other sessions](#messages-from-your-other-sessions)), `--no-codex-bypass` (`--codex-bypass` turns Codex' sandbox-less mode back on), `--no-guidelines` (the code quality blocks in the guest's `~/.claude/CLAUDE.md` and `~/.codex/AGENTS.md` are on by default; your own text in those files stays, `--guidelines` turns them on again; stored as `GUIDELINES`; `--claude` / `--codex` turn a tool on again, see [Codex next to Claude Code](#codex-next-to-claude-code)). The installer is idempotent, backs up what it changes, and
migrates the old v1 popup bridge if it finds one.

**Widgets.** With the Termux:Widget app you get four shortcuts: **Claude** (attach to the Claude Code session), **Claude neu** (a new conversation in place of the running one, asks first), **Codex** (its own Termux window with its own tmux session `ubuntu-codex`, see
[Codex next to Claude Code](#codex-next-to-claude-code)) and **Ubuntu** or **Debian** (a plain shell of the guest; one for each, when both are installed). The installer puts them into
`~/.shortcuts` together with the widget icon (`termux/shortcuts/icons/widget.png`, copied to `~/.shortcuts/icons/<name>.png`,
the same one for all; `tools/make-widget-icon.py` makes it from the logo `termux/shortcuts/icons/logo.png`). The coloured
icon of the previous version (`icons/legacy/widget-colour.png`) is replaced by it too. The neutral `>_`
icons of earlier versions (`termux/shortcuts/icons/legacy`) are replaced by it, any other icon that already exists is never
replaced, so you can drop your own PNG there; with earlier names ("Claude Code" / "Ubuntu Shell", "Claude >_" / "Ubuntu >_") an existing icon
is carried over to the new name and the old scripts are removed. Backups of widget and boot scripts go to
`~/.rootbridge/backups` (Termux:Widget lists every file in `~/.shortcuts`, Termux:Boot runs every file in
`~/.termux/boot`). `--no-widgets` skips all of it.

**Extra keys.** A phone keyboard has no Shift+Tab, and Claude Code switches its permission mode (plan, auto, bypass) with it.
The installer therefore sets the Termux extra keys row in `~/.termux/termux.properties` (inside a marked block, the file is
backed up first, Termux reloads its settings afterwards): two rows of six keys,
`ESC` `CTRL` `S-TAB` `BKSP` `↑` `ENTER` and `KEYBOARD` `/` `TAB` `←` `↓` `→`. **S-TAB** sends Shift+Tab, **TAB** completes
slash commands and `@` files. **KEYBOARD** shows or hides the soft keyboard (a hidden keyboard does not reappear by itself;
`ENTER`, the arrows, `ESC` and `S-TAB` still answer prompts and menus). Swipe up on `←` for `HOME`, on `→` for `END`. The same
block sets `volume-keys = volume`: the volume keys change the volume also while Termux is in front (by default Termux takes them as
CTRL and FN). A row of your own (an `extra-keys` line outside our block) is never replaced, the installer
only tells you which key to add by hand (template: `termux/extra-keys.snippet`). `--no-extra-keys` skips all of this,
`uninstall.sh` removes the block. The colours of the bar are fixed by Termux and cannot be changed from here.

**New conversation.** Claude Code always goes on with the last conversation. A new one starts with `/clear`, or with the widget **Claude neu** or
`rootbridge new`: after a question the running conversation ends and Claude Code starts afresh in the same window, with a new Remote Control session under
the name of the device (`/clear` keeps the old one with its title). `/resume` brings the old conversation back.

**End of the session.** `/exit` (or Ctrl+C) in Claude Code ends everything: the tmux window and session close, `rootbridge attach`
returns, and the Termux window opened by the **Claude** widget closes with it. You do not land in the Ubuntu shell. Only if Claude Code
ends with an error code does the guest shell stay open, with a note, so the message stays readable (also when `claude` is not installed).

**Package updates in the guest.** On by default: when a tool starts, `rootbridge` also starts `rootbridge-apt` in a tmux
session of its own (`ubuntu-apt`, `tmux attach -t ubuntu-apt` shows it). It waits two minutes and for the tool updates, then
runs `apt-get update` and `apt-get -y upgrade` — at most once per 6 h after a success (`APT_UPGRADE=6h`; `12h` and so on set
another distance, `daily` = 24 h). It never delays the start and runs on when the tool ends or after `rootbridge stop`. Only the download has a time limit (`APT_TIMEOUT`, 600 s): dpkg is never stopped in the middle.
What an interrupted run (reboot, Termux ended) left half installed is repaired first. After a run that did not succeed, the
next start of a tool says so. Two
safeguards matter on proot-distro with Ubuntu 26.04: dpkg gets `-o DPkg::Path` including `/usr/local/bin`, because the
uutils coreutils need the GNU-named symlinks there (otherwise maintainer scripts abort with "Security violation"), and
the coreutils packages (`APT_HOLD`) are held back, because upgrading the multicall binary itself breaks the guest. Log:
`/var/log/termux-rootbridge-apt.log` in the guest — every run ends with a `Ende: ok` (or the reason) line, a run
without it was interrupted; held packages: `apt-mark showhold`. Turn it off with
`bash install.sh --no-apt-upgrade` (stored in the Termux config as `APT_UPGRADE`, so later installs keep it, also with a
fresh guest), or run it at every start with `--apt-upgrade always`. Run it by hand: `rootbridge-apt` in the guest. Everything installed with `apt` is covered, `nodejs` and `npm` included
if you add them; global packages from `npm -g` are not. Claude Code itself is a native binary that `claude update`
replaces, no npm involved. A value already in `/etc/termux-rootbridge.conf` stays when you run the installer without
the option; switch an older `daily` once with `bash install.sh --apt-upgrade 6h --claude-update 6h`.

**Disk space in the guest.** Claude Code and Codex keep every version they downloaded (350 to 470 MB each):
`rootbridge-update` deletes the old ones at every start and keeps the version in use and the newest other one (a way
back). And under proot the hard links of `rust-coreutils` were unpacked as about 115 copies of one 10 MB program
(1.2 GB): the guest installer turns every name that GNU coreutils has as well into a link to the GNU program (the 11
uutils-only names such as `b3sum` keep their copy). `apt-get install --reinstall rust-coreutils` brings the copies back.
Together this frees about 2.7 GB on a guest that has had a few updates.

**`claude update`.** Same rules as the package updates (`CLAUDE_UPDATE=6h|<N>h|daily|always|off`, default `6h`): the session
start runs `claude update` at most once per 6 h after a success (stamp
`/var/lib/termux-rootbridge/claude-update-last-success` in the guest). A failed or aborted update leaves no stamp, prints a
note and Claude Code starts anyway; the next start tries again. With the default Claude Code can be up to 6 hours behind the
newest version. `bash install.sh --no-claude-update` turns it off, `--claude-update always` runs it at every start (stored in
the Termux config as `CLAUDE_UPDATE`, so later installs keep it, also with a fresh guest). A `claude update` you run by
hand does not set the stamp.

**The plugins of Claude Code** follow the same rules (`PLUGIN_UPDATE`, default `6h`; `--plugin-update M`, `--no-plugin-update`), but in the
background: a hook at the start of a session (`rootbridge-update --plugins`, log `/var/lib/termux-rootbridge/plugin-update.log`) does it, and a new version counts from
the next start. All enabled plugins are meant, your own too; not those of
claude.ai, of Claude Code itself or of a single project. Git is asked first whether a marketplace has anything new, because loading one anew
takes half a minute under proot. After `rootbridge update` or `install.sh` the next start looks at once. `rootbridge status` shows the versions and
the last success. The plugins come from other developers and nobody here checks a new version before it runs: turn the update off if you do not
want that. Codex updates its own plugins itself.

**Colours and theme.** The installer writes no colour file. The E-Paper Termux build (`epaper-dev/termux`) has a light and a
dark scheme built in and follows the phone's light/dark mode, so the terminal is light in light mode and dark in dark mode
without any file; `~/.termux/colors-light.properties`, `colors-dark.properties` and `colors.properties` only override that.
Colour files that earlier versions installed (`colors.properties` with the light palette, `colors-light.properties`) are
removed when they are still exactly as installed, because they would override the built-in scheme; a file you changed
stays. `--no-colors` leaves colour files and the Claude Code theme alone. The installer sets `"theme": "custom:epaper"` in the
guest's `~/.claude/settings.json` (other keys stay) and creates the theme **Auto epaper**
(`~/.claude/themes/epaper.json`, base `light-ansi`: the 16 colours of the Termux scheme, which keeps them clear of
the "High contrast text" threshold; a file of yours stays). Claude Code's own `auto` only picks
`light` or `dark`, so Termux reports a change between light and dark (DECSET 2031) to tmux, whose hooks
`client-light-theme` / `client-dark-theme` run `rootbridge theme light|dark`: it switches the base between
`light-ansi` and `dark-ansi` (or `light-daltonized`/`dark-daltonized`, `light`/`dark` if you put that in). A running
Claude Code session picks up the changed theme file and switches its colours live (confirmed on the device, no restart).
`THEME_RESTART=on` in `~/.config/termux-rootbridge/config` is only a fallback for a version that does not: it restarts
Claude Code with `--continue` (an answer in progress is cut off). `THEME_FOLLOW=off` switches the hooks off. Pick another theme any time with `/theme`. Every new interactive Termux shell
runs `termux-reload-settings`, and so do the Termux:Widget shortcuts before they attach. Other Termux builds have no
built-in light scheme; copy a scheme to `~/.termux/colors.properties` there.

**Fixed name in the Remote Control view** (claude.ai/code): the default is `android`, so a plain `bash install.sh`
sets it. Another name: `bash install.sh --remote-name NAME`. That name is stored in the Termux config (`REMOTE_NAME`), so
every later install reuses it without the option — also with a fresh guest or after `uninstall.sh` — and the guest
installer writes
`CLAUDE_ARGS="--remote-control android --continue"`. `--remote-control NAME` turns Remote Control on and titles the
session in the Remote Control view. That Remote Control session is reused across restarts and `/clear` and keeps its
name, also one you set with `/rename`. For another name a single `/rename NAME` is enough. There is deliberately no
`--name`: it would also show the name in the frame of the input field in the Claude Code window. When the installer asks for
the name on a terminal, it suggests the `NAME` of the device file (`hisense-a9`), else `<manufacturer>-<model>` read from the
device, else `android`.

## Codex next to Claude Code

`install.sh` sets up **Codex** (OpenAI's coding agent) next to Claude Code by default. `--no-codex` leaves it out for that
run only. Running the installer again without that option restores Codex, its Termux shortcut, its widget and, with
Claude Code, the review hook, even if `TOOL_CODEX=off` was saved.
`--no-claude` gives you Codex alone: no Claude Code, no managed settings, no hooks, no plugin (the guard, the plugin and
the pre-commit review all live inside Claude Code), and one of the two tools always stays. The Claude choice stays saved
for later installs (`TOOL_CLAUDE`, re-enable with `--claude`). `TOOL_CODEX` records the current selection for the launchers.
To restore an existing installation immediately, run `bash install.sh --codex`, then `source ~/.bashrc` in Termux or open
a new window.

* **Installation.** In the guest: `git`, `bubblewrap` (`bwrap`) and, with both tools, `nodejs` with `apt` (the plugin needs
  Node.js 18.18 or newer), Codex with the official standalone installer (`chatgpt.com/codex/install.sh`, non-interactive,
  into `~/.local/bin`). The installer writes the hooks and declares the Codex plugin in managed settings
  (`extraKnownMarketplaces` with the HTTPS source and `enabledPlugins`), without running `claude plugin …`.
  Claude Code fetches `codex@openai-codex` itself at startup, which needs network access. If it is not active yet, check
  `/plugin` and run `/reload-plugins` or restart Claude Code. The pre-commit hook blocks commits until the plugin is ready.
  A second installer run does not use the network when all prerequisites are present; missing `bwrap` is also installed
  alongside an existing Codex. `--no-codex`, `--no-claude` and uninstall remove this plugin declaration, keeping other entries.
* **Widget "Codex"** and `rootbridge attach codex`: a second window in the same tmux session. Under proot the bubblewrap
  sandbox of Codex fails on every command (`unsupported host mount`, proot's mountinfo looks like a bind-mount alias), so
  by default Codex runs **without its own sandbox**: the installer sets `CODEX_ARGS="--dangerously-bypass-approvals-and-sandbox"`
  in `/etc/termux-rootbridge.conf` (other arguments of yours stay); `install.sh --no-codex-bypass` removes it again and keeps
  the choice (`CODEX_BYPASS`). Codex gets no Android root of its own: like Claude Code it reaches root only through
  `androidsu`, and the daemon asks you. The managed hook `rootbridge-hook.py` (`/etc/codex/requirements.toml`, no review
  needed in Codex' `/hooks`; an `/etc/codex/requirements.toml` of your own stays untouched) tells Codex when you said no.
* **Login.** `rootbridge codex-login` runs `codex login` with the browser hand-off (`--device-auth` when there is no
  browser). `rootbridge status` shows whether Codex, its login, the plugin and the hook are in place.
* **Both stay current.** Starting either window runs `rootbridge-update`: `claude update`,
  `codex update`, each at most once per 6 h after a success (`CLAUDE_UPDATE` / `CODEX_UPDATE` =
  `6h|<N>h|daily|always|off`, stamps in `/var/lib/termux-rootbridge/`; `--codex-update M`, `--no-codex-update`). Two
  sessions starting at once take turns (lock), and a failing step never stops the start. `nodejs` and `git` are `apt`
  packages, so `rootbridge-apt` (in the background, see above) keeps them current.
* **The plugin** is updated with the other plugins of Claude Code (`PLUGIN_UPDATE`, see above).
* **Pre-commit review.** With both tools, a hook in the managed settings (`codex-precommit-review.py`, timeout 1560 s,
  `onFailure: "block"`) lets Codex review every `git commit` of Claude Code. A first line `ALLOW` lets the commit through;
  `BLOCK`, or no clear answer, stops it and hands Codex's findings to Claude, which fixes them and commits again. It is a
  strict loop: after a `BLOCK` the same diff never passes, only a changed diff that Codex then approves; an approved diff is
  remembered. It fails closed: without Codex or its login, or when Codex or `git` fails, the commit is blocked.
  Codex reviews with `codex exec` **without any tool** (no shell, patches, file access, web or MCP servers;
  `~/.codex/config.toml` is not read), because under proot its sandbox does not keep it from writing. The change is in the
  request: the staged and unstaged diff, new files and, as far as they fit into 600,000 characters, the changed files. A
  larger change, a new file that cannot be shown (a link, over 1 MB) or a tool call of Codex blocks the commit.
  Emergency switch, for you only: `rootbridge codex-off` / `codex-on` (restart Claude Code), or `CODEX_PRECOMMIT=off` in the
  environment Claude Code starts with. **Until you have logged in to Codex, every commit of Claude Code is blocked.** The
  hook takes the command apart like a shell and reviews a `git commit` that is run (also after `cd`, with `git -C`,
  behind `sudo` / `env` / `time`, inside `bash -c '…'` and `$(…)`); text in quotes or heredocs does not count. Git aliases
  (`git ci`) and scripts that commit are not recognised, and the review looks at the whole working tree (staged and unstaged, binary changes included) plus, when the same command runs
  `git add`, the untracked files that add can bring in (they are in no diff): the ones its pathspecs name, as git matches
  them, or every untracked file when that cannot be told (`git add -A`, a variable, `$(…)` or a pattern such as `*.py` in the
  arguments, `xargs`, a `GIT_` variable in the command).
  Codex blocks only for security (a hole, a secret), privacy (data or logins sent where they should not go) and stability
  (a crash, a hang, data loss, broken functionality, a swallowed error), and only when it is confident; everything else, real
  edge cases too, comes as notes after `ALLOW`. Codex's suggested fixes go to Claude with the block and are weighed when fixing. When the review starts it says "Codex prüft den Commit" aloud (not with reading aloud off): it takes a while, and the note before the commit is read only after it. The review sees the working tree as it is when the command
  starts: what the same command changes before the commit (`sed -i … && git commit -a`, a build script) is not covered.
  Codex reviews at effort `high` within a budget of 1500 s from the start of the hook (the hook timeout of 1560 s stays
  above it, because Claude Code's own cut-off ends a hook without a verdict). Every `git` call has a time limit and a size
  cap, the log is private (0600) and rotated and holds no command arguments, and what goes to Claude is cleaned of control
  characters, capped and marked as foreign text. Per device, the environment Claude Code starts with can set
  `CODEX_PRECOMMIT_TIMEOUT_S` (60-3000), `CODEX_PRECOMMIT_ATTEMPTS` (1-5), `CODEX_PRECOMMIT_GIT_TIMEOUT_S` (1-300) and
  `CODEX_PRECOMMIT_EFFORT` (`none` to `xhigh`, default `high`) and `CODEX_PRECOMMIT_MODEL` (default: the newest Sol model with
  that effort in Codex' own model list `~/.codex/models_cache.json`, else `gpt-6.1-sol`); raise the hook timeout in the managed settings together with the budget.
* **Data.** The diff, the changed files and the new files the commit can bring in go to OpenAI, under the account you
  logged in with. Codex reads nothing else during the review.

## OpenCode as a third tool

`install.sh --opencode` adds **OpenCode** (off by default; asked once, stored as `TOOL_OPENCODE`, `--no-opencode` takes it
out again). It gets a Termux window and tmux session of its own, `ubuntu-opencode` (widget **OpenCode**, `opencode`,
`rootbridge attach opencode`).

* **Install.** `setup-guest.sh` runs the official installer of OpenCode 2 (`opencode.ai/v2/install`, with
  `--no-modify-path`) into `~/.opencode/bin`, also in place of an OpenCode 1; the guest's `~/.bashrc` block sets the `PATH`. Log in with `/connect` in the OpenCode window.
* **Updates.** `rootbridge-update` compares the installed with the newest version when a session starts, at most every
  6 h, and runs the installer again for a new one (`opencode upgrade` updates nothing in OpenCode 2) (`OPENCODE_UPDATE`,
  `--opencode-update M`, `--no-opencode-update`); OpenCode's own update check is off.
* **Guidelines.** With `--guidelines` the block about code quality and version numbers also goes into `~/.config/opencode/AGENTS.md`.
* **Who reviews the commits.** `--reviewers codex|opencode|codex,opencode` (stored as `REVIEWERS`) chooses who reviews every
  `git commit` of Claude Code. With `codex,opencode`, Codex reviews, and only when it reports that its usage limit is reached
  does OpenCode review in its place, with the model set in OpenCode, or with the first that answers of the
  models in `OPENCODE_REVIEW_MODEL` of the guest config (`provider/model`, separated by commas; `CODEX_PRECOMMIT_OPENCODE_MODEL`
  wins). The change goes to the provider of that model, and free models may store it or train on it. Any other failure of Codex blocks the commit. Rejections are not remembered: once the quota
  is used up, OpenCode can approve a diff that Codex rejected before. With Claude Code,
  Codex and OpenCode installed the installer asks once. Without Codex, OpenCode reviews. OpenCode reviews with an agent of
  its own that has no shell and reads only a snapshot the hook makes: the staged and unstaged diff and the changed files as
  they are now. Links, files over 1 MB and instruction files (`AGENTS.md`, `CLAUDE.md`, `CONTEXT.md`, which OpenCode
  would attach as instructions) stay out of it, so a link in the repository cannot send a file from elsewhere to the
  provider; their changes are reviewed through the diff. It loads no config or plugins of the repository under review. The model comes from OpenCode's config, or `CODEX_PRECOMMIT_OPENCODE_MODEL=provider/model`.
  Fail-closed as with Codex: without a login the review blocks. Emergency switch: `rootbridge review-off` / `review-on`
  (the old names `codex-off` / `codex-on` still work).
* **Data.** The diff and whatever OpenCode reads in the working tree go to the provider you logged OpenCode in with.

## Plugins AutoMode and Brewmod

`install.sh --mods` (off unless chosen; with Claude Code the installer asks once, default yes, stored as `MODS`,
`--no-mods` turns it off again) lets Claude Code load two plugins at startup: [AutoMode](https://github.com/mralexivy/AutoMode)
and Brewmod (`brewmod-plan-effort` of [claude-brewcode](https://github.com/kochetkov-ma/claude-brewcode)). Both are declared
in the managed settings as marketplaces fetched over https, updated by Rootbridge (`PLUGIN_UPDATE`, see above); nothing of them is in this repository, so
they follow the default branch of their repositories. Their options (`pluginConfigs` in
`~/.claude/settings.json`) are written where none are set yet; options you changed stay. They replace the automatic effort of
earlier versions (effort-router): `install.sh` takes its declaration and its config line (`EFFORT_AUTO`) away.

The managed settings also let Brewmod run after all other plugins (`appendPlugins`; entries of your own there stay). Otherwise AutoMode takes
the effort that Brewmod raises in plan mode for a choice of yours and stops choosing one itself. Without root and with separated agents these
settings are in Claude's app, so this comes with version 8 of the apps.

## Messages from your other sessions

`install.sh --cross-session` (off by default; with Claude Code the installer asks once, stored as `CROSS_SESSION`,
`--no-cross-session` turns it off again) lets your other Claude Code sessions, also on other machines, send messages to
this one without asking: `crossSessionInbound: "accept"` and `isolatePeerMachines: false` in `~/.claude/settings.json`.
Claude Code otherwise holds such messages for your approval while this session bypasses permissions. A message can steer
this session, so turn it on only if you trust all of those sessions. Root requests still ask you.

## Daily use

| Command (Termux) | What it does |
|---|---|
| `rootbridge start` | daemon + session; `--no-attach` creates it in the background (Termux:Boot runs that after a reboot) |
| `claude` / `rootbridge attach claude` | open the Claude Code session or attach to the running session (widget **Claude**) |
| `rootbridge new` | a new conversation with Claude Code in place of the running one (widget **Claude neu**; asks first) |
| `codex` / `rootbridge attach codex` | attach to the Codex session `ubuntu-codex` (widget **Codex**; created if it is missing), in a Termux window of its own |
| `ubuntu`, `debian` / `rootbridge shell [ubuntu\|debian]` | plain shell of the guest in this terminal (starts the daemon for `androidsu`, but no Claude Code and no tmux session; widgets "Ubuntu" and "Debian"). Without a name: the guest of the agents |
| `rootbridge attach` | open the default tool: Claude Code, or Codex on an installation without Claude Code |
| `rootbridge status` | everything in one command: the number of this Rootbridge, what runs, the protection (with separated agents it tries as each one to change the protected files, like `protect check`; that takes a few seconds), the apps of the agents with their number, the programs and logins (with separated agents those in the home of each one; it looks whether a login is there, not whether it is still valid), voice, the last audit lines. What needs you is marked with `!` and stands once more at the end under "Zu tun" (to do) |
| `rootbridge root-restore [ID]` | files saved before a root command changed them: list them, or show one backup and bring it back |
| `rootbridge agents-uninstall NAME\|--all` | takes the small agent apps off the phone again (asks, root; refused for an agent that still runs separated: `separation off` first) |
| `rootbridge agents-install [--yes] [DIR]` | the small apps (`rootbridge-agent-<name>.apk`, signed with the key of the release set; without `DIR` it loads the ones that belong to this version (`agents-apk/prebuilt`)) that give Claude Code, Codex and OpenCode a user number with network and the shared storage: asks (not with `--yes`), then installs the missing ones as root. Without root Android asks for each one, and only the agents of this installation get one |
| `rootbridge agents-renew NAME\|--check\|--update` | puts the current app in the place of the installed one of a separated agent, and gives the files of the agent to the new user number that Android hands out when the signing key changed (asks, root; one agent at a time; no session may run; make a backup first). A run that was cut off is carried on by the next one. `--check` only says which apps are out of date. `--update` installs newer apps with the same signing key over the old ones, number and files stay (the installer does this too). An installed app that is newer than the one of this Rootbridge stays |
| `rootbridge separation setup` | copies the guest to `/data/local/rootbridge`, where Android root owns it: no agent can change a program, a hook or a setting there. The old work folder `/root/work` goes to Claude at its first start, each agent gets a home and a work folder of its own under its own user number (and all share `/root/share`), proot and its libraries are copied. Asks first, needs no running session, the shared guest stays as the way back (run again after installing more apps). Without root each agent gets its own copy, in its app |
| `rootbridge separation off\|on [--keep-work\|--take-work] [--yes]`, `separation work\|remove [--discard-work]` | the way back and ahead again: `off` takes the agents out of the separation (root checks first that no session runs, also not a `rootbridge shell`; first everything the agents made goes back into the shared guest, so that the conversation goes on there: the homes (conversations, memory, plans, settings, logins; no caches and no programs) into `/root`, the work folder of Claude into `/root/work`, a file only when it is not there or newer, and what it replaces is kept in `/root/.rootbridge-vor-rueckfuehrung/<time>/`, nothing is deleted; when both changed `/root/work` the return stops and says so (`work` copies the agent's folder next to it; after merging by hand `off --keep-work` keeps `/root/work` as it is and completes the switch, a later change of the agent is a conflict again, unless `on` took `/root/work` along before; `off --take-work` puts the agent's folder in its place and keeps the old one in the backup); a login that was refreshed in the copy comes along, but one that the shared guest refreshed since may be invalid then (`rootbridge codex-login`); then they start in the shared guest again; the copy stays); `on` goes back into that copy and brings along what the shared guest got since, with and without root (asks, checks that the copy is finished, that no session runs and which agents still have their app): for each agent its own conversations, memory, plans, settings and logins (Codex keeps the login of its separated guest), for Claude also `/root/work`; no programs, no caches, and no hooks: those of the separated guest stay as they are. The newer file counts, what it replaces is kept in `/root/.rootbridge-vor-hinweg/<time>/` of the agent, nothing is deleted; when both changed the work it stops, and `on --keep-work` or `on --take-work` (the one of the shared guest) decides; when something fails the agents stay in the shared guest; `work` copies what the agents made in their work folders to `/root/work-from-<agent>` of the shared guest, the shared folder to `/root/share-from-separation` and the old work that no agent took over yet to `/root/work-from-unclaimed` (root, nothing is overwritten); `remove` deletes the copy, the homes and the work folders in `/data/local/rootbridge` (root, asks first, only after `off`, refuses while work lies in it, also in the backups of `on`, unless `--discard-work`; takes the immutable flag off first). `uninstall.sh` does `off` and `remove` for you and uninstalls nothing while the separation is still there. The three agent apps stay installed: `su -c 'pm uninstall dev.epaper.rootbridge.agent.claude'` (likewise `codex`, `opencode`) removes them |
| `rootbridge protect [on\|off\|status\|list\|add PATH\|remove PATH\|check]` | the protected files of the separated guest: the hooks and their settings (`/etc/claude-code`, `/etc/codex`, `/etc/termux-rootbridge.conf`, `/usr/local/lib/termux-rootbridge`) and the programs of the guest scripts get owner root, no write for others and the immutable flag (`chattr +i`; the folders that are only theirs carry it too, so they cannot be renamed), and so does every path you add with `add` (a path in the guest). `separation setup` runs `on` at the end; `off` takes the flag away for an update of the copy. `check` runs a test as each agent that tries to change, rename or delete them and reports every way that still works (root; no session needed) |
| `rootbridge update` | looks for a newer Rootbridge on `main`, loads it (checksum checked), ends the sessions after asking and runs its installer; then `guest` and `apt` for separated agents. With and without root |
| `rootbridge update guest\|apt` | the separated guest: `guest` brings the new programs, hooks and settings (`install.sh` puts them into the shared guest, the list is `guest-sync.list`) into the copy, with the `protect` flag taken off for it and set again; `apt` runs `rootbridge-apt` in the copy as Android root, now (asks first: the scripts of the packages run as root under proot, no container; only a few devices and `/proc` are in it) (root; no session may run; the tools of the agents update themselves at the start of a session, in their own home) |
| `rootbridge agent-run <agent> <command>` | internal: what a tmux window runs after `rootbridge separation setup`. Root gets the home and the exchange folder of the agent ready, then `su` starts the guest under the agent's user number (see `rootbridge start`) |
| `rootbridge login <server>` | `claude mcp login <server>` with browser hand-off |
| `rootbridge codex-login` | `codex login` with browser hand-off (`--device-auth` without a browser). Separated agents: one login for Codex and one for the review of Claude's commits; it asks before it repeats a stored one |
| `rootbridge stop [--yes]` | end the agents, open guest shells (`rootbridge shell`) and the daemon, and wait until the sessions are gone. On a terminal it says what is running and asks first; `--yes` does not ask |
| `rootbridge guard-off` / `guard-on` | emergency switch for the hooks. Separated agents: with root it changes their copy too (like `update guest`; no session may run), without root the hooks lie in the apps and stay on |
| `opencode` / `rootbridge attach opencode` | attach to the OpenCode session `ubuntu-opencode` (widget **OpenCode**; with `--opencode`) |
| `rootbridge review-off` / `review-on` | emergency switch for the pre-commit review (restart Claude Code; also `codex-off` / `codex-on`). Separated agents: with root like `guard-off`, without root from the next start on |
| `ptt start` / `stop` / `toggle` / `status` | push to talk: presses a key in the Claude Code window for `/voice` (see below) |
| `rootbridge voice start\|stop\|status\|grant` | PulseAudio and the microphone for `/voice`; `grant` gives Termux Android's microphone permission (root) |
| `rootbridge voice headset` | without root: brings up Android's question which app takes the headset key while the phone is locked |
| `rootbridge voice speak on\|off\|toggle\|stop\|status` | reading the answers aloud on or off (`off` also ends what is being read), `stop` only ends it now |

Inside Claude Code, nothing changes: ask for what you want. When Claude needs root it runs
`androidsu '<command>'` and you get a prompt showing exactly that command. Every decision lands in
`~/.rootbridge/audit.log`.

### Voice dictation (`/voice`) and push to talk

On by default; `--no-voice` leaves it out (stored as `VOICE`, so a reinstall keeps the choice). It needs Claude Code. The installer sets up:

* **`sox`** in the guest (`rec`, which Claude Code records through) and **PulseAudio** in Termux. PulseAudio listens on `127.0.0.1` only, lets a client in only with its cookie
  (private to Termux; the guest gets `PULSE_COOKIE`), and carries the phone's microphone (`~/.config/pulse/default.pa`: Termux' own file plus the microphone source and 200 % gain, since
  Android's "voice recognition" source is quiet). It starts with the session (`rootbridge start` / `attach`); a `default.pa` of your own stays.
  The session also takes the wake lock of Termux, so that a key works while the phone sleeps; that needs some battery, and Termux's notification releases it.
* **Claude Code's settings**: `~/.claude/keybindings.json` gets `meta+k` = `voice:pushToTalk`, and `~/.claude/settings.json` gets
  `"voice": {"enabled": true, "mode": "tap"}`. Both only where you have not decided yet (an existing binding for the action, or a `voice` value, stays).
  `tap` fits both triggers: the side key starts on press and sends on release, the long press on Home starts and the next one sends (Android
  reports no release, so you talk hands-free in between). The input has to be empty for a start. `/voice hold` still works with `ptt`, but with the
  side key a short press breaks off (the repeats begin 1.2 s late), and the long press on Home then leaves the text in the input instead of sending it.
* **`ptt`**: `ptt start` presses the key for you, `ptt stop` lets go. `ptt toggle` starts or stops in one call (what the Home long press and the launcher icon run). `ptt` follows the mode of
  Claude Code's `/voice` (`PTT_MODE=auto`, the default: it reads `voice.mode` from the settings of the guest). In `hold` mode it repeats Alt+K every
  50 ms, like a held key (Claude Code takes the key for released when none comes for 200 ms, so each round starts only `tmux`; the repeats begin `PTT_WARMUP` ms, 1200, after the first
  key, because Claude Code starts its recorder then and a release timer that runs into that moment ends the recording again and again; all keys go through one `tmux -C` client, and when Claude Code's recorder `rec` ends the repeats stop), and nothing but your own
  `stop` ends the recording; without a stop the repeats end after `PTT_MAX` seconds (120). In `tap` mode `start`, `stop` and `toggle` press once and
  Claude Code decides: the first press starts (the input has to be empty), the next one stops and sends. `ptt` only presses a key in a tmux window (`PTT_TARGET`, default `ubuntu:claude`; `PTT_KEY`,
  default `M-k`), so it fits any program that listens for one key. A short high beep says that Claude Code's recorder runs (the
  microphone is open, speak now), a lower one that it ended (`PTT_BEEP=off` in the Termux config turns them off).
* **Android's microphone permission** for Termux (a runtime permission: it is gone with every new installation of the app; the Termux apps share
  one user id and only the **Termux:API app** declares `RECORD_AUDIO`, so it must be installed). It needs root:
  on a terminal the installer asks for it (your root manager prompts) and skips it when the microphone already works; in a script run it
  prints the hint instead. `rootbridge voice grant` does it any time, `rootbridge voice status` shows PulseAudio and the microphone,
  `rootbridge voice start|stop` run the audio server by hand.
* **Reading aloud**: **Piper**, a local speech output without network (in the guest in `/opt/piper`, voice `de_DE-kerstin-medium`), reads
  Claude's answers, or Articulino in your own voice once you recorded it (see below). A Stop hook in the managed settings hands over every answer, without code blocks, tables, URLs and Markdown marks; the
  sound goes through the same PulseAudio as the microphone. A PreToolUse hook also reads Claude's short notes between tool calls ("Ich
  baue jetzt …"), each once, from the transcript of the session. Texts are read one after another. Sending a new prompt does not cut it off; the next
  answer comes after it. When `ptt` starts (long press on Home, side key) and while Claude Code records, the reading pauses, or the microphone
  would record the voice, and goes on afterwards where it stopped. Reading aloud is on
  after the installation. Switch it with the widget **Vorlesen** (on/off, with a toast; off also ends what is being read) and the widget
  **Stopp** (quiet now), both in `~/.shortcuts/tasks/` (they run in the background), or `rootbridge voice speak on|off|toggle|stop`. A prompt that is a stop sentence ("Beende die Sprachausgabe", "Stoppe die Sprachausgabe", "Hör auf zu reden", "Beende das Vorlesen", "Stop reading aloud", "Stop the speech", "Stop talking now"; spoken or typed, case and marks aside) ends the reading and what waits at once and does not go to Claude. Dictated, it is sent by itself (several words); a press of the push-to-talk key already pauses the reading meanwhile. "Schalte die Sprachausgabe aus" / "Turn speech off" switches reading off for good (like `rootbridge voice speak off`), "Schalte die Sprachausgabe ein", "Starte das Vorlesen" / "Turn speech on" on again. "Lies weiter vor" / "Fahre mit dem Vorlesen fort" goes on with the last text at the sentence where it was stopped, "Wiederhole den letzten Satz" reads that sentence again, "Wiederhole den Text nochmal" the whole text. A text that waited more than 2 minutes for its turn is dropped unread. `rootbridge voice speak first` reads only a short version of each answer: its whole first paragraph and the paragraph of the last question further down (a question alone in its paragraph comes with the paragraph before it; the file
  `~/.rootbridge/speak-first`; the first installation with voice switches it on, `SPEAK_SHORT=set` in the config remembers that), `all` the whole answer again. A plan (plan mode) is always read in full, but without the commands, paths and other code in it.
  So that the short version carries the answer, the installer's block in `~/.claude/CLAUDE.md` (template `guest/templates/speech.claude.md`) asks for
  a summary of at most five sentences first and every question to you at the very end. When Claude Code answers in German
  (`"language": "german"` in `~/.claude/settings.json`), the German templates (`*.de.claude.md`) are used instead. In the
  guest `rootbridge-speak "text"` reads any text, `rootbridge-speak --stop` ends it, `rootbridge-speak --record` records your voice. Another Piper voice: `PIPER_VOICE` (path of the `.onnx`
  file, its `.onnx.json` next to it). On the A9 Piper takes about as long as the text lasts; it delivers sentence by sentence.
  English terms (Pull Request, Commit, Branch, Hook, …) are said in English: `guest/claude/speak-english.txt` lists them with their
  phonemes in `[[…]]` (German forms like "gemergt" with a German spelling, "gemörtscht"); another word: a line there (word, tab, replacement),
  then `install-guest.sh` again (it overwrites the installed copy next to `speak.py`).
  **In your own voice:** `setup-guest.sh` also installs Articulino (`/opt/articulino`, about 230 MB); record your voice in the guest
  with `rootbridge-speak --record` (speak calmly for about 10 s; in a separated session of Claude the new recording is for Claude only; `rootbridge separation off` takes it along into the shared guest when it is newer, `on` brings none back). From then on a small server (`speak-server.py`, about 500 MB while it
  runs, it ends after 30 minutes without a text) reads with your voice; the first text after its start takes about 9 s longer; sending a prompt therefore starts it in the background (and keeps a running one), so it is ready when the answer comes. Without
  a recording, or when Articulino is missing, Piper reads if it is installed: the setup installs it only when Articulino is missing, without the microphone (`--no-voice`), when you said "nie" to the recording or with `bash install.sh --piper`
  (one already there stays; after "nie" it comes with the next `bash install.sh --setup`, which the answer names); until
  the recording nothing is read. When the recording is missing (after a new installation, say), the start of
  Claude Code asks for it: `j` records at once, Enter or `n` asks again at the next start, "nie" never again (the file `voice-never` next to `voice.wav`); without an answer Claude Code starts after 60 s.
  **Music and calls:** while it reads, the daemon in Termux asks the Termux:API of this repository for the audio focus for speech, so
  Android turns music down (like for a navigation app) and up again afterwards; during a phone call nothing is read, and a call that comes
  in ends the reading. The music goes down when the first sound of a text is ready (not while it is still being computed) and stays down for 2 seconds after the last text (`FOCUS_HOLD=` in the Termux config, 0 to 60 seconds), so it does not swell between two texts. With the stock Termux:API music just plays on.
  How a player answers is up to it: Poweramp needs "Short Audio Focus Change" on (settings, Audio, Audio Focus); on an Xperia (Android 9) it then paused instead of going down.

**Triggers without root** (the Termux app of this repository, `app/`, shows "Termux push to talk" to Android; each one runs `ptt toggle`: one
event, the first starts talking, the next stops):
* **Voice commands for reading aloud**: these sentences, spoken or typed (case and marks aside), do not go to Claude; Claude
  Code shows briefly what happened instead. "Welche Sprachbefehle gibt es" shows this list in Claude Code.
  * Stop (and what waits): "Beende die Sprachausgabe", "Stoppe die Sprachausgabe", "Stopp die Sprachausgabe", "Beende die Sprachansage", "Stoppe die Sprachansage", "Stoppe jetzt die Sprachansage", "Beende das Vorlesen", "Stoppe das Vorlesen", "Stopp das Vorlesen", "Hör auf zu reden", "Höre auf zu reden", "Hör auf zu sprechen", "Höre auf zu sprechen", "Hör auf zu lesen", "Höre auf zu lesen", "Hör auf vorzulesen", "Höre auf vorzulesen", "Stop reading aloud", "Stop the speech", "Stop talking now"
  * Go on (from the sentence that was stopped): "Lies weiter vor", "Lese weiter vor", "Lies bitte weiter vor", "Lies den Text weiter", "Fahre mit dem Vorlesen fort", "Continue reading aloud"
  * Repeat the last sentence: "Wiederhole den letzten Satz", "Lies den letzten Satz nochmal", "Lies den letzten Satz noch mal", "Repeat the last sentence"
  * Repeat the whole text: "Wiederhole den Text nochmal", "Wiederhole den Text noch mal", "Lies das nochmal vor", "Lies das noch mal vor", "Wiederhole die letzte Ausgabe", "Repeat the last text", "Wiederhole den Text", "Lies es nochmal vor", "Lese es nochmal vor", "Lies es noch mal vor", "Lese es noch mal vor", "Lies nochmal vor", "Lese nochmal vor", "Lies noch mal vor", "Lese noch mal vor"
  * Off for good: "Schalte die Sprachausgabe aus", "Schalte das Vorlesen aus", "Schalte die Sprachausgabe ab", "Schalte das Vorlesen ab", "Sprachausgabe dauerhaft aus", "Turn speech off", "Turn reading off", "Switch speech off"
  * On again: "Schalte die Sprachausgabe ein", "Schalte die Sprachausgabe an", "Schalte das Vorlesen ein", "Schalte das Vorlesen an", "Starte die Sprachausgabe", "Starte das Vorlesen", "Turn speech on", "Turn reading on", "Switch speech on"
  * Read the newest answer whole once, without code: "Lies alles vor", "Lese alles vor", "Lies mir alles vor", "Lese mir alles vor", "Lies die ganze Antwort vor", "Lies mir die ganze Antwort vor", "Lies den gesamten Text vor", "Lies mir den gesamten Text vor", "Lese mir den gesamten Text vor", "Read everything aloud", "Read the whole answer", "Lese den kompletten Text", "Lies den kompletten Text", "Lese den kompletten Text vor", "Lies den kompletten Text vor", "Lese den ganzen Text", "Lies den ganzen Text", "Lese den ganzen Text vor", "Lies den ganzen Text vor", "Lies mir den ganzen Text vor", "Lies die komplette Antwort vor", "Read the whole text"
  * From now on always whole answers (as `rootbridge voice speak all`): "Lies immer alles vor", "Lies mir immer alles vor", "Lese immer alles vor", "Lies ab jetzt alles vor", "Lies ab jetzt immer alles vor", "Always read everything", "Always read the whole answer"
  * From now on only the short version (as `rootbridge voice speak first`): "Lies nur die Kurzfassung vor", "Lies immer nur die Kurzfassung vor", "Lies ab jetzt nur die Kurzfassung vor", "Lies die Kurzfassung vor", "Lies mir die Kurzfassung vor", "Lese mir die Kurzfassung vor", "Lies nur die Zusammenfassung vor", "Lies nur das Wichtigste vor", "Read only the summary", "Read only the short version", "Always read only the summary"
  * Show this list: "Welche Sprachbefehle gibt es", "Zeige die Sprachbefehle", "Zeig mir die Sprachbefehle", "Zeige mir die Sprachbefehle", "Show the speech commands"
  * Typed, it is shorter: `/speak on`, `/speak off`, `/speak stop`, `/speak all` (whole answers from now on), `/speak short` (only the short version from now on) and `/speak status` (shows what is set).
* **Long press on Home**: Settings, Apps, Default apps, Digital assistant app, "Termux push to talk". Some phones do not show that choice (the
  Hisense A9 does not); the app is a valid assistant all the same, and with root you set it yourself:
  `rootbridge voice assistant on` (undo with `off`, check with `status`). "Force stop" of Termux in the app info drops the role, and the
  long press then does nothing: run `rootbridge voice assistant on` again.
* **The icon "Termux push to talk"** in the launcher, also as a button on the home screen, and for settings that let a key open an app.

**"Listening" but no text:** a recorder (`rec`) that Claude Code left behind (anthropics/claude-code#110732) keeps the sound, and every
new recording gets silence. `ptt start` in hold mode ends such a recorder before its first key, and `ptt stop` looks again 3.5 s later, so
the microphone does not stay on after a stop.

The accessibility settings of the A9 offer only fixed actions for its side key (clear screen, music, home, menu, backlight, nothing), no app: for the
side key use `--sidekey` below.

**The keys at installation:** on a terminal `install.sh` asks about each key nobody decided yet: the side key (`--sidekey`, default
no), a long press on Home (`--home-key`, default yes) and the headset key (`--headset`, default yes). The answer is stored in the config
(`SIDEKEY`, `HOMEKEY`, `HEADSET`) and later runs do not ask again; the `--no-…` forms switch a key off. The same run sets everything up:
a key reader each for the side and the headset key and the assistant role for Home (root; on every run, in case "Force stop" took it away).
Without a terminal it asks nothing and names the command for Home.

**Device file** (`--device ID|none`): where a key is depends on the device, so the installer takes it from a file in
[devices/](devices/README.md), named after the manufacturer and the model on the vendor partition (`devices/hisense-hlte556n.conf`
for the Hisense A9; a custom system image reports names of its own in `ro.product.*`). On a terminal it asks once whether to use the
file it found (stored as `DEVICE`) and installs its valid lines as `~/.config/termux-rootbridge/device.conf`, where `sidekey-ptt` and
`headset-ptt` read the input device and the key code. The questions about the keys stay; a key the file does not describe is not asked
for. A device without a file gets a note with the name of the file to add. Without a device file the readers use the values of the
Hisense A9.

**Performance check:** before the questions the installer measures cores, clock, memory, free space and a short count in bash.
`rootbridge perf` shows it again, with a verdict for reading aloud, the S1 router and Skejja voice commands. On a device that is too
weak, reading aloud is suggested as no (you can still say yes).

**Side key of the Hisense A9** (`--sidekey`, off by default, stored as `SIDEKEY`): hold the side key to record, let go to stop. The installer puts
`sidekey-ptt` into `$PREFIX/bin`; it keeps a root `cat` on `/dev/input/event2` (the key, scan code 766) and calls `ptt start` / `ptt stop`.
Short and double presses stay with the E-Ink app; set its long press to "Nothing". `rootbridge start|attach` start the reader (one instance), and
`--no-sidekey` removes it. It is a bridge until the E-Ink app and the Termux app do this themselves.
The **key of a wired headset** toggles instead (a long press starts, let go and speak, the next long press sends: the key shorts the
microphone while it is held; a short press still plays and pauses the music): a reader of its own, `headset-ptt`
(`--headset`), reads the buttons of the headset jack (the input device named "… Button Jack", `KEY_MEDIA`) as root, also with the phone locked.
It takes the device for itself, so Android no longer sees a long press (before, the music paused and played by turns while the key
was held, and Android's voice search started); short and double presses and louder/quieter reach Android through a virtual
device ("rootbridge headset"). When the reader ends, the device is Android's again.

**Without root** the Termux app of this repository takes the voice search that Android starts on a long press of the headset key. At the first long press
Android asks for the app: choose "Termux push to talk" and "Always". For the locked phone and the dark
screen Android asks a second time, but its question does not show on the lock screen. So bring it up in Termux with the phone unlocked, and choose the same (the installer asks whether you want that, and does it then; by hand after `rootbridge stop`, or Claude would listen):

```bash
rootbridge voice headset
```

With this second choice you can talk to Claude Code while the phone is locked, and so can whoever holds the headset ([SECURITY.md](SECURITY.md)); leave it out if you do not want that. From then on other
buttons that start this voice search (the microphone of a search bar, for example) do push to talk as well; Android's settings, Apps, Termux,
"Open by default" takes the choice back. If Android asks again and again although you chose "Always", another app takes the long press too. In
Poweramp the option "Disable default long press" (settings, Headset/Bluetooth) has to be off.

## Logins and MCP links

Short version (details and troubleshooting: [docs/LOGIN.md](docs/LOGIN.md)):

* In a login dialog press **`c`** — Claude Code copies the link to the Android clipboard (needs the tmux
  settings the installer adds).
* `/login`, `/mcp` and `claude mcp login` **open the browser by themselves**.
* For claude.ai connectors (`authenticate` tools) a hook opens the link and Claude prints a one-line note
  instead of the long URL. `AUTH_OPEN=copy` only copies, `AUTH_OPEN=off` disables it.

## Configuration

Termux: `~/.config/termux-rootbridge/config` (parsed as data, never executed): `DISTRO`, `WORKDIR`, `SESSION`,
`ASK_TIMEOUT`, `ASK_SOUND`, `GUEST_ISOLATE` (`on` / `off`), `SU_ARGS` (`-c` or `-mm -c`), `AUTOSTART_DELAY`, `REMOTE_NAME`, `APT_UPGRADE`, `CLAUDE_UPDATE`, `CODEX_UPDATE`, `TOOL_CLAUDE` and `TOOL_CODEX` (all read by `install.sh`).
Guest: `/etc/termux-rootbridge.conf`: `BRIDGE_DIR`, `WORKDIR`, `AUTH_OPEN`, `AUTH_REPLACE_OUTPUT`,
`CLAUDE_ARGS`, `APT_UPGRADE` (`6h`, `<N>h`, `daily`, `always`, `off`), `APT_TIMEOUT` (seconds for the
download of the packages, default 600), `APT_HOLD` (packages held back from the upgrade), `CLAUDE_UPDATE` (`6h`, `<N>h`, `daily`, `always`, `off`), `CODEX_UPDATE` (same values), `CODEX_ARGS` (extra arguments for Codex), `CODEX_PRECOMMIT` (`off` = no pre-commit review, set by `rootbridge codex-off`), `TOOL_CLAUDE` / `TOOL_CODEX` / `TOOL_OPENCODE` (`on` / `off`), `OPENCODE_UPDATE` and `PLUGIN_UPDATE` (same values as `CODEX_UPDATE`), `OPENCODE_ARGS` (extra arguments for OpenCode), `REVIEWERS` (`codex`, `opencode` or `codex,opencode`), `MODS` (`on` or `off`), `NOFILE_LIMIT` (see below). `VOICE` / `SIDEKEY` (`on` / `off`). Termux config only: `PTT_TARGET`, `PTT_KEY`, `PTT_MODE` (`auto` / `hold` / `tap`), `PTT_INTERVAL` (ms), `PTT_MAX` (s), see `ptt help`.

`NOFILE_LIMIT` (default `2048`, `0` = leave the limit alone) is the file-descriptor limit Claude Code is started with.
Claude Code closes every descriptor up to that limit after each fork, and under proot every `close()` is a trapped
syscall, so Android's default of 32768 added 2.5-4 s to every started process: each hook and tool call took 4-9 s
instead of well under a second. `rootbridge-claude` and the `claude()` function lower it for Claude only (never raise
it); the shell around it keeps its own limit.

`CLAUDE_ARGS` in the guest file holds extra arguments for the session start (`rootbridge-claude`), e.g.
`CLAUDE_ARGS="--remote-control android --continue"` to show the session as "android" in the Remote
Control view and resume the last session (`install.sh` writes and updates this line, name `android` by default; other
arguments in it stay). The `claude()` shell function reads only the Remote Control name from it (never `--continue`) and leaves it
out for `-p`, `--version` and `--help`.

## What is verified

| Verified by automated tests | Still to check on a real device |
|---|---|
| Notice hook (12 tests): notes of its own agent only, Claude Code and Codex, cleaned text, silent on errors | `additionalContext` of PostToolUse / UserPromptSubmit in Claude Code and Codex on a device |
| Daemon: the dialog decides (yes, no, dismissed, failed, no answer, missing, one at a time), the asking agent, notes for the hook, forged files do not count, long commands, URL validation | The Android dialog from the background daemon; `--isolated` guests with `claude` and `codex` |
| Login hook (19 tests: response shapes, URL rules, modes) | — |
| Installers: staging root, idempotence, v1 migration, uninstall | — |
| OpenCode as a third tool: guest installer, `REVIEWERS`, `rootbridge-update`, session and status, `install.sh --opencode` / `--reviewers`; OpenCode as the reviewer and both together (stub `opencode`) | `opencode run` and `/connect` on a device; the permissions of the review agent in a real session |
| Codex next to Claude Code: install options and the stored choice, update steps with stamps and lock, tmux windows, `codex-login` / `codex-off` / `status`, the pre-commit review loop (stub `codex`) | `codex-login` and the **Codex** widget on a device; `claude plugin update`, `codex update` and `onFailure: "block"` after a crash of the hook; `bwrap` on other devices |
| Voice and side key: install options and the stored choice, `default.pa` (ours, yours, update with backup), `rootbridge voice`, the guest settings and key binding without overwriting yours, `sox` and Piper only with Claude Code, reading aloud (switch, stopping a real process, widgets, hooks; `tests/test_speak.py` with stubs for `piper` / `play`, the Articulino server and `articulino_onnx`), uninstall (stubs for `pulseaudio` / `pactl` / `su` / `pkg`) | the microphone with real hardware, Piper's and Articulino's sound on the speaker, the download of Articulino, `pm grant` with real root (Magisk prompt), `sidekey-ptt` on the real key, Android's microphone permission after a new installation of Termux |

Confirmed on a device (Hisense A9, 2026-11-04): installer, colours and theme, apt upgrade, `claude update`, the
file-descriptor limit, widgets, ending the session with `/exit`, the root prompt in bypass mode (the hook asked inside Claude Code and `androidsu` ran only
after the answer), a complete `/login` with the automatic `localhost` redirect (no code to paste), opening the browser from the guest and copying links into the Android clipboard (`--copy-only` through the daemon, and the `c` key through tmux).

Confirmed on a phone without root (Sony Xperia, Android 9, 2026-12-27, Claude Code and Codex): separated agents, each in its own app, `rootbridge protect check`,
the commit review by Codex (one commit let through, a faulty one blocked), reading aloud, `rootbridge update apt`. Dictation works; now and
then Claude Code ended a recording there with "lost the microphone", and the cause is not known yet.

Run the tests: `python3 -I -m unittest discover -s tests && bash tests/test_daemon.sh`.

## Limits

This protects against **unintended** actions, not against a hostile agent: root in the guest shares the Termux
home with the daemon. See [SECURITY.md](SECURITY.md) for the honest list.

## Uninstall

```bash
bash uninstall.sh      # keeps ~/.rootbridge (audit log, backups) and the config
```

It removes the widgets (**Codex** too), the programs and the hooks, the Codex pre-commit review included. Codex itself, its
login (`~/.codex`) and the plugin stay in the guest.

## Related projects and credits

Other ways to get Claude Code onto Android — they solve *installation*, this project solves *root confirmation,
start-up and logins* on top of it: [bd-loser/claude-code-termux](https://github.com/bd-loser/claude-code-termux),
[ferrumclaudepilgrim/claude-code-android](https://github.com/ferrumclaudepilgrim/claude-code-android),
[Crypt0Shmipt0/root-aicli](https://github.com/Crypt0Shmipt0/root-aicli). Details in
[docs/COMPARISON.md](docs/COMPARISON.md). Not affiliated with Anthropic.

## License

[MIT](LICENSE). The apps of the agents also hold proot (GPL, version 2 or later), libtalloc (LGPL, version 3 or later) and libandroid-shmem (BSD) from
the packages of Termux; versions and sources are in [agents-apk/prebuilt/CONTENTS.md](agents-apk/prebuilt/CONTENTS.md).
