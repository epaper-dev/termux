# Security

## What this project protects — and what it does not

termux-rootbridge makes **unintended** Android-root actions by an AI agent much less likely. It is **not** a
sandbox against a hostile agent or a compromised guest. Read the limits before relying on it.

### Protections

* **You confirm every root request, in Termux.** For each `androidsu` request the daemon shows an Android dialog
  (`termux-dialog`) with the command and the agent that asked (Claude Code, Codex or a shell, read from the process tree:
  a hint, not a decision). Your answer is the output of the dialog itself, never a file, so nothing in the guest can
  approve a request for you. Refused: no answer within `ASK_TIMEOUT` (120 s), a dialog that fails or is missing
  (`termux-api` and the Termux:API app), and a command longer than 4000 characters (what you see is all that runs).
  One dialog at a time. A dismissed dialog shows again and a Yes within one second of its appearing (a slip while typing) is asked
  again; with the Termux:API of this repository (`api/`) the dialog also counts down, closes itself at the deadline and only a tap on
  Yes or No answers it.
* **What a root command changes is saved first.** The daemon reads from the command which files change; the dialog names
  them, or warns that it cannot tell. After your Yes they are saved, then the command runs; a backup that fails (more than
  50 MB, an error, no confirmation from the backup script) means the command does not run. Only a file behind a link that the command makes
  itself does not stop it when it is too large: the dialog says so in general, the answer and the log name it. The backups lie in
  `/data/adb/rootbridge/backups`, which only Android root reads and writes, for 30 days; `rootbridge root-restore` brings
  them back, and refuses when a folder has become a link since. The root part runs with Android's own tools only, never with
  programs of Termux.
* **The guest does not see the files of Termux.** Agent sessions and shells open with `proot-distro login --isolated` and get only
  `~/.rootbridge` (the requests and the refusals), the shared storage (`/sdcard`, `/storage/emulated/0`: your phone files,
  as before, nothing of Termux) and, with voice, the PulseAudio cookie. They see neither the Termux home
  nor `usr`: not the daemon, not the `su` wrapper of Termux, not the files Termux runs at its next start (`.bashrc`,
  `~/.termux/boot`, shortcuts). The installer logins are not isolated: there you act, not an agent.
  `GUEST_ISOLATE=off` in the Termux config switches the isolation off (see the limits).
* **Refusals reach the agent.** The daemon leaves a note for the agent that asked, and the hook `rootbridge-hook.py` hands it
  over as context (PostToolUse, UserPromptSubmit; managed settings of Claude Code, `/etc/codex/requirements.toml` for
  Codex): you said no, do not look for a workaround. This only informs; it does not decide anything.
* **Daemon hardening.** Its configuration is parsed as data against a whitelist and never executed (the dialog program comes
  from the environment, not from the config). Only plain `https://` URLs are opened (no whitespace, quotes, control
  characters; ≤ 8 KiB; ≤ 10 per minute). Control characters are stripped from what the dialog shows.
* **Audit log.** Every decision is appended to `~/.rootbridge/audit.log` (`ALLOW`, `DENY-USER`, `ASK-TIMEOUT`, `ASK-FAIL`,
  `STALE`, `BACKUP`, `BACKUP-FAIL`, `ROOT-RESTORE`, ...). The guest can write that file: it is a record for you, not evidence against a hostile guest.
* **Codex pre-commit review.** With Claude Code and Codex installed, a second hook (`codex-precommit-review.py`, managed
  settings, `onFailure: "block"`) lets Codex review every `git commit` of Claude Code, a strict loop that fails closed (no
  login, plugin or `node`, or a failing Codex blocks the commit). The approved diffs live in `~/.claude/codex-precommit`. Only you switch it off: `rootbridge codex-off`. The hook's log and state live in a
  private directory (0700, files 0600), commands are logged by their first word and length only, every `git` call is bounded in
  time and size (a hanging `git` blocks instead of letting Claude Code's cut-off pass the commit unreviewed), and what goes to
  Claude is cleaned of control characters, capped and marked as foreign text.


### Known limits

* **The separation does not separate all logins.** Every separated agent has a copy of your GitHub login and can use it, and Claude has your
  SSH keys (Codex and OpenCode get none): it can log in wherever a key without a password opens a server. A home that was filled before
  this rule still has its copy of the keys.
* **Without root the hooks hold mistakes, not intent.** Without the separation an agent can change its own hooks and settings in the guest, and the pre-commit
  review with them. With it (`install.sh --separation`) they lie in the app of the agent, where it cannot change them. But the rest of the guest is its own, and so is the
  user number of the app: it can replace the Python that runs the hooks, or start proot by itself without them. Only with root somebody else owns the guest.
  The shared folder of the agents (`/root/share`) lies on the shared storage there, open to every app that may read it. The isolation from Termux works the same.
* **The dialog protects `androidsu`, the isolation protects the rest.** Without the isolation (`GUEST_ISOLATE=off`, or a
  session you opened by hand with plain `proot-distro login`) the guest runs as the Termux user and sees the Termux home and
  `usr`: an agent could overwrite the daemon, call the `su` wrapper of Termux directly, or plant files Termux runs later,
  and never meet a dialog. Keep the isolation on.
* **The isolated guest still runs as the Termux user, with `/dev`.** It has no `su` binary and no Termux files, but a
  process that talks to the root manager (Magisk) over its own socket would be outside this control. Revoke the root grant
  of Termux and use the dialog only if that matters to you; the project cannot close that gap.
* **proot hides the files of Termux, not its processes.** The guest runs as the same Android user as Termux and sees its
  processes in `/proc`; it can open their memory (`/proc/<pid>/mem`), the daemon's too, and so could probably change what
  the daemon does, up to a root command without your Yes. That the memory opens was checked on a Hisense A9, changing it was
  not tried. Nothing in proot closes this; only a guest that runs as another Android user would.
* **The backup covers what the command says.** It reads the text: redirections, `sed -i`, `cp`, `mv`, `rm`, `chmod` and
  their like. What a script does inside, Android's settings and packages (`settings put`, `pm`), a partition (`dd`) are not
  saved; the dialog then warns. A new file is not removed by a restore.
* **The bridge directory stays writable for the guest** (it has to be: the requests are files). A hostile process can create
  requests (each one costs you a dialog, you say no), forge notes (this can mislead the agent, it gives it no rights), and
  edit the audit log. It cannot forge your answer.
* **You approve a command, not what it does.** The dialog shows `androidsu 'sh /root/x.sh'` as that text; the script is a
  file the guest wrote and can contain anything. Approve what you understand.
* **`adb` has its own root** (`adb root`). There is no `adb` in the isolated guest; without the isolation nothing watches it.
* **Auto-opening of login links** follows links that MCP servers return. Only `https` URLs are opened; set
  `AUTH_OPEN=copy` or `off` if you do not trust a server.
* **Codex runs without its own sandbox.** Under proot the bubblewrap sandbox of Codex fails on every command, so the
  installer starts Codex with `--dangerously-bypass-approvals-and-sandbox` (`--no-codex-bypass` turns that off). Codex can
  then read and write the whole guest as root without approval questions of its own. What it cannot do, with the
  isolation on, is reach Termux or Android root without your answer in the dialog.
* **The pre-commit review sends your diff to OpenAI** (under the account you logged in to Codex with), and Codex's sandbox
  restricts writing, not reading: it can read more of the guest than the repository.
* **The review hook takes the command apart like a shell, nothing more.** It reviews a `git commit` that is run (also after
  `cd`, with `git -C`, behind `sudo` / `env` / `time`, in `bash -c '…'` and `$(…)`); text in quotes or heredocs does not count.
  Commands with an executable `git commit` and unquoted parentheses are blocked: the hook cannot reliably track
  directory changes across subshells. Run the commit separately instead. Quoted text and heredoc bodies do not count.
  It does not recognise git aliases (`git ci`), scripts or programs that commit for you, and `merge`, `rebase` or
  `cherry-pick`. A command it cannot take apart falls back to a text search, so a real commit is not missed. A `git` that fails blocks the commit (only "not a git repository" passes). Files that
  only a `git add` of the same command brings in are in no diff: they are listed to Codex and part of the approval hash.
  Codex blocks only for high severity (a bug that breaks something, a security hole, a secret, data loss, a swallowed
  error); smaller findings come as notes after `ALLOW`. The review sees the working tree as it is when the command
  starts: what the same command changes before the commit (`sed -i … && git commit -a`, a build script) is not covered. It also reads the
  approved-diff state from a file that a process in the guest could write, and nothing stops it. It is a safety net against
  slips, not a sandbox.
* **Protected files of the separated guest.** In the copy of the guest that `rootbridge separation setup` makes, root owns everything and an
  agent runs under the user number of its own app without root: it cannot change a program, a hook or a setting. `rootbridge protect on`
  adds the immutable flag to the hooks, the settings and the programs of the guest scripts and closes the folders above them, so that
  not even a root command that you confirm changes them by accident (`protect off` first); `rootbridge protect check` tries to change
  them as each agent and reports every way that works. This covers the files, not the course of a hook in the agent: an agent that acts on
  purpose can still avoid its own review (a commit from a script, a made-up approval file). The agent's own program and its home are its own
  and it can change them.
* **Updates of the separated guest.** `rootbridge update` copies programs, hooks and settings from the shared guest into the protected copy as
  Android root, and runs apt there as root. It trusts the shared guest: what stands there when you run it (it is yours, installed by
  `install.sh`) becomes root's files in the copy. A shell that still works in the shared guest could change them before; run `bash install.sh`
  first, then `rootbridge update`. `update guest` asks no dialog (you typed the command), takes no path through a link, and puts the
  `protect` flag back, also when it is cut short. `update apt` runs the maintainer scripts of the packages as **Android root** under proot,
  which is no container: it gets only `null`, `zero`, `full`, `random`, `urandom`, `tty` of `/dev` and `/proc`, no `/sys`, and asks first.
  What it installs is what the Debian or Ubuntu archive signs; a compromised archive or mirror would run as root there.
* **Voice and the side key.** PulseAudio (installed with the voice part) listens on `127.0.0.1` only and lets a client in only with its cookie
  (`~/.config/pulse/cookie`, private to Termux). Anonymous access would let every app on the phone record the microphone through Termux'
  permission, because every app reaches `127.0.0.1`; the isolated guest gets the cookie bound in (`PULSE_COOKIE`), so any process in
  the guest can record while PulseAudio runs. The agents under their own user numbers (`rootbridge separation setup`) get no cookie:
  they play through inputs that take raw sound and nothing else (`module-simple-protocol-tcp`, `127.0.0.1`, one port per rate, `record=false`;
  `rootbridge-speak-play` in the guest), so they can neither record nor control the streams of others. Every app on the phone can reach those
  ports and play sound through them (not record). **The microphone in separated sessions is Claude's alone, and only with `VOICE=on`:**
  `rootbridge-agent-start.sh` gives Claude a copy of the PulseAudio cookie that only its own group reads (`audio/cookie-claude`, bound over
  the placeholder of the Termux cookie), and Claude's session gets `PULSE_SERVER` and `PULSE_COOKIE`. With it Claude can record the microphone
  **whenever it likes** (not only while you hold ptt) and play and control streams, those of the reading aloud of the other agents too.
  Codex and OpenCode get no cookie. **With an app of version 4 or newer** the sound goes through the app of the agent instead (`agents-apk/README.md`): no cookie, no
  copy of it, no open port; the app lets in only its own user number. Claude can still record whenever it likes while its session runs, and its app holds the
  microphone permission itself, which its number could use without Termux too. With root `rootbridge-agent-start.sh` grants it at a start with `VOICE=on` and takes it away at
  one with `VOICE=off`, unless you have decided about it in Android's settings. Without root only you can take it away there. `rootbridge voice stop` ends the
  recordings of the sessions that run. The way back (`rootbridge separation off`) takes what the agents made into the shared guest, where nothing
  protects it (that is the old state): the settings and plugins of the home, the work folder. Programs of the agents (`.opencode/bin`,
  `.local/bin`, `.codex/packages`) are not taken; a hook or plugin that an agent wrote into its home is. The daemon learns that Claude records from a file `recording` in its exchange folder (the pid, touched
  every second by `rootbridge-ptt-watch` in the guest); a made-up or left-over file can only keep the music down for up to 10 s. `rootbridge voice stop` / `VOICE=off` takes the copy away at the next start. Do not enable it if you do not
  trust Claude Code with the microphone. A session gets the player only while PulseAudio itself holds the four ports (checked
  at every start); an app that grabbed a port before PulseAudio started could take the sound of a session that is already running. The microphone
  permission for Termux is granted with a root command (`pm grant ... RECORD_AUDIO`, to Termux:API and for the shared user id to every Termux app) that `install.sh` runs **only on a terminal**, where the root manager asks you,
  and `rootbridge voice grant` runs on request; neither goes through the Claude Code hook. `--sidekey` keeps a root `cat` on `/dev/input/event2` alive
  (reads the side key and the volume key, writes nothing); `--no-sidekey` or `uninstall.sh` removes it. `--headset` runs a root
  reader of its own (`headset-ptt --grab`) on the buttons of the headset jack: it takes that device for itself (`EVIOCGRAB`) and
  creates a virtual input device (`/dev/uinput`) that can send only the keys of the headset (volume, media, voice command), the
  ones headset-ptt hands it; both end with the reader. `--no-headset` or `uninstall.sh` removes it.
* **The headset key works while the phone is locked**, with and without root, on purpose: it is there to talk to Claude Code without
  taking the phone out. So whoever holds the headset (or plugs one in) can dictate a task to a running session without unlocking the phone. A root command still
  waits for your yes in the Android dialog. If you do not want that: with root `--no-headset`; without root answer the question of the installer with no and leave
  out the second choice, the one for the locked phone (README, "Without root"), or take it back in Android's settings (Apps, Termux, "Open by default"). A phone that has no other app
  for the voice search takes Termux without asking.
* **Bypass mode is bypass mode.** Everything not covered above runs unattended by design. Use it with projects
  and MCP servers you trust.

### The way ahead into the separation

`rootbridge separation on` takes conversations, settings and logins, and for Claude the work folder, out of the shared guest, where nothing protected them: an
agent there could have changed those of another one, and settings can name commands. Each agent gets only its own (and the logins that all share), into its home, which it
could write anyway. The protected files, hooks and programs of the separated guest are not touched. The shared guest packs the files itself; Termux unpacks them without
root, root only copies ordinary files and follows no link (without root this happens in the app, under the number of the agent). What is in the work folder is as trusted as the shared guest was.

### The way back from the separation

`rootbridge separation remove` deletes `/data/local/rootbridge` as Android root, without a way to undo it, after you answer yes. It refuses
when the folder is not root's or lacks the marks `separation setup` leaves, when a guest session runs, and while work or shared files of the agents are in it
(unless `--discard-work`). `separation work` copies that work into the shared guest with `cp -a` and `chown -h`: a link in it stays a link and
is never followed. The work of an agent is not trusted: look at it before you use it (it can hold scripts that run when you start them).

### The apps of the agents

The separation rests on three small apps (`dev.epaper.rootbridge.agent.claude`, `.codex`, `.opencode`; what is in them: `agents-apk/prebuilt/CONTENTS.md`): an agent runs under the
user number of its app and has what the app may do: the network and the shared storage (`/sdcard`), for Claude with `VOICE=on` also the microphone. Rootbridge loads them from a release of this
repository and keeps only files with the checksums that `install.sh` brought. `rootbridge agents-install` installs the missing ones as Android
root (the installer, after your yes), and only files that carry the certificate of the release set (`RB_AGENT_CERT` in `rootbridge-lib.sh`;
`rootbridge-apkcert.py` reads it, and Android checks that the signature fits and that the file holds the app its name says). An app that is **there already is trusted by its package
name**: it is not replaced, and its certificate is not compared. Code in an app of that name would run under the number that the agent gets,
and see what the agent sees. Installing such an app needs your yes in Android's installer or root, so look at what is installed under that
name before you separate (`rootbridge agents-install` says which ones it found). `rootbridge agents-renew --check` compares the installed
apps with the ones of this version, and `agents-renew NAME` replaces one: while its number is free (Android may give it to another app), the
folders of the agent belong to root, and the agent does not start before all of its files have the new number.

**The shared storage is open to all three agents**, to read, change and delete: photos, documents, downloads, and the backup in
`/sdcard/backup/termux` (its secrets are encrypted, but an agent can delete it: keep a second copy elsewhere). Keep nothing there that an agent
must not see, such as SSH keys. The folders of other apps in it (`Android/data`) stay closed since Android 11; on Android 10 and older
every app with this permission, so the agents too, can read them. To take the storage away from an agent: Android's
settings, app "Rootbridge <name>", permissions; its next session starts without the folder.

### Emergency switch

If the hooks block everything (for example `python3` is broken), run in Termux: `rootbridge guard-off`
(`guard-on` to restore). It renames the managed settings file inside the guest and logs the action. With separated agents (root) end the
sessions first (`rootbridge stop`); the change then goes into their protected copy. Without root the hooks lie in the apps and cannot be
switched off, only the review of the commits (`rootbridge review-off`).

## Reporting a vulnerability

Please do **not** open a public issue. Use GitHub's private vulnerability reporting for this repository
(Security → Report a vulnerability). Include the Claude Code version, Android version, the exact command and
what you expected. This is a one-person project: expect an answer within about a week.
