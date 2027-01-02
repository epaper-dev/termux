# Changelog

## 3.0.0 (was 2.1.2-dev, in between 2.2.0-dev)

**New: the separation of the agents, with and without root.** Claude Code, Codex and OpenCode can run under their own Android user numbers,
so that no agent can change the hooks or other important files. Each one has a home, a login and a work folder of its own, and a small app
that Android knows it by. With root the agents share one guest that root owns; without root each app holds a guest of its own. Microphone and sound go
through the apps as well (`rootbridge agents-install`, `separation setup|on|off|work|remove`, `protect`, `update`, `backup`, `restore`).

The version goes up from 2.1.2 to 3.0.0 because the structure is a new one, not because something old stops working: without the
separation everything works as in 2.1.2, and `--no-separation` leads back. Besides: Claude reads its answers aloud; the microphone goes off
after a push-to-talk stop; root commands save the files they change; Termux without clang.

Tried on two phones: a Hisense A9 (Android 14, with root) and a Sony Xperia (Android 9, without root).

### Added
* **`rootbridge update` updates Rootbridge itself**, with and without root and also without the separation. It looks for a higher number on `main`, loads the archive of that
  release, checks its checksum, ends the sessions after asking, and runs the installer; then the separated agents get the new programs and packages as before. Without a newer one
  only the latter happens. An installation that did not get done starts again with the next `rootbridge update`. `git pull` and the clone are no longer needed. Tests: `tests/test_update.sh`.
* **The version number goes up with every merge into `main`.** It stood still for weeks while the software changed. It now lies in `VERSION`, and GitHub raises its last part after each merge
  (`.github/workflows/rootbridge_version.yml`, with the logic of <https://github.com/yurijde/versioning>); a large pull request there asks which part goes up. Each number is a release too. Other branches count nothing.
  `rootbridge status` also shows the numbers of the installed agent apps, and says when one is out of date. The guidelines for the agents (`--guidelines`) tell them to do the same in other
  projects. All of it with and without root. Tests: `tests/test_noroot.sh`, `tests/test_apps_noroot.sh`, `tests/test_codex.sh`, `tests/test_voice.sh`.
* **The plugins of Claude Code stay current.** They were fetched once and never again. A hook at the start of a session now updates all enabled ones in the background
  (`rootbridge-update --plugins`), at most once per 6 h (`PLUGIN_UPDATE`, `--plugin-update M`, `--no-plugin-update`); what is new counts from the next start. Git is asked
  first whether a marketplace has anything new, because loading one anew takes half a minute under proot. After `rootbridge update` or `install.sh` the next start looks at once; a failure never stops the start.
  `rootbridge status` shows the versions and the last success. Without root and with separated agents it needs version 8 of the apps. Codex updates its own
  plugins itself. Tests: `tests/test_plugin_update.sh`, `tests/test_mods.sh`, `tests/test_update.sh`, `tests/test_apps_noroot.sh`.
* **`rootbridge separation on` brings along what is new in the shared guest**, with and without root: for each agent its own conversations, memory, plans, settings and
  logins (Codex keeps the login of its separated guest), for Claude also `/root/work`. The newer file counts, what it replaces is kept in
  `/root/.rootbridge-vor-hinweg/<time>/`. When both sides changed the work it stops until `--keep-work` or `--take-work` decides; when something fails the agents
  stay in the shared guest. `install.sh --separation` after a way back goes this way too, instead of asking for a new copy. Tests: `tests/test_separation_end.sh`,
  `tests/test_separation_apps.sh`, `tests/test_install_separation.sh`, `tests/test_noroot.sh`.
* **`/speak on|off|stop|all|short|status`**, typed in Claude Code, switches the reading aloud like the spoken sentences and never reaches Claude. Claude Code
  refuses a command that it does not know before any hook sees it, so the installer adds a managed skill (`/etc/claude-code/.claude/skills/speak`) with the protected
  files. With root: `rootbridge update`; without root and with separated agents it needs version 6 of the apps. Tests: `tests/test_speak.py`,
  `tests/test_voice.sh`, `tests/test_own_policy.py`, `tests/test_update.sh`, `tests/test_agent_app_files.sh`.
* **A restore of modes checks the kind of each name** (`rootbridge root-restore`, with root): a mode saved for a file no longer goes onto a folder that
  stands there now (it took its search right and still reported success); nothing is restored then. Backups from before have no types and are restored as before.
  Test: `tests/test_rootbackup.py`.
* **The build of the agent apps keeps the packages of Termux** (proot and two libraries, `RB_DEB_CACHE`; the workflow keeps them between its runs and
  checks their sums each time): a new version in the archive of Termux deletes the old one, and the build then broke with a 404.
* **The dialog for a root request comes with the notification sound of the phone** (`ASK_SOUND=off` turns it off; silent mode counts). The sound is part of the
  dialog of our Termux:API (`api/`, extra `input_sound`), so it needs a build of it from this version on; any other one stays silent. Only with
  root: without it there is no such dialog. Test: `tests/test_daemon.sh`.
* **The emergency switches work for separated agents**: with root `guard-off|on` and `review-off|on` change the shared guest and then the protected copy, as
  `rootbridge update guest` does (no session may run). Without root `review-off|on` counts from the next start on, and `guard-off` says that the hooks
  lie in the apps. Tests: `tests/test_update.sh`, `tests/test_separation_apps.sh`.
* **A new conversation with one tap** (widget `Claude neu`, `rootbridge new`; with and without root): after a question it ends the running conversation and
  starts Claude Code afresh in the same window, so there is still only one. After `/clear` Claude Code keeps its Remote Control session with the old title; a new
  start makes a new one, under the name of the device. `/resume` brings the old conversation back. Tests: `tests/test_rootbridge_shell.sh`, `tests/test_widgets.sh`.
* **The app of Claude tries again when Android refuses the microphone** (`agents-apk`, version 5), for two seconds, instead of ending the recording at once ("lost the microphone").
  `rootbridge voice status` names when and why it failed the last time. The three apps come from the release `agent-apps-8` (with proot 5.1.107.107). Test: `tests/test_voice.sh`.
* **The headset key without root** (the Termux app of this repository, `app/`): a long press starts push to talk, the next one sends, as with root.
  Android starts its voice search on that press, and Termux can be chosen for it now ("Termux push to talk", "Always"). The installer says so on a phone without root.
  It works with the phone locked as well, after a second choice: the installer asks for it, `rootbridge voice headset` brings it up again. `SECURITY.md` says what
  that means. Confirmed on an Xperia (Android 9).
  Tests: `PttAssistActivityTest`, `tests/test_noroot.sh`.
* **A session takes the wake lock of Termux** (with voice dictation on, with and without root), so that the headset key works while the phone sleeps. Until
  now only Termux:Boot took it, after a restart of the phone. Test: `tests/test_voice.sh`.
* **Separated agents without root** (`install.sh --separation`; `agents-apk/README.md`): each agent has a guest of its own in its app, and the app starts the
  sessions after a pairing that you confirm. The window in Termux shows them; login links and the switches of reading aloud go over the same
  connection. `rootbridge separation setup|off|on|work|remove`, `rootbridge backup|restore` and
  `rootbridge stop` work on such a phone; the way back checks first whether there is room for it. The hooks and the settings of the agents
  lie in the apps, where an agent cannot change them. `rootbridge agents-install`, `agents-renew`, `update` and `protect check` work there too:
  Android asks before it installs an app. The installer offers all of it, and gives an app only to the agents that are installed.
  With root everything stays as it is.
* **Sound through the agents' apps** (`agents-apk`, version 4): the app of a separated agent plays what is read aloud and the tones of push to talk, and
  the one of Claude records for `/voice`. So separated agents without root can dictate as well, and with root Claude needs no PulseAudio cookie any more. With an
  older app or guest everything goes through Termux as before.
* **Rootbridge loads the apps of the agents from a release** (`rootbridge agents-install`, `agents-renew`; `agents-apk/prebuilt`) and compares them with the checksums of the repository, which no
  longer holds the files themselves. Only when they are needed and not there yet; without a network the installed apps stay.
* **The separated agents get the shared storage (`/sdcard`)**, all three, to read and write. Their apps (`agents-apk`, version 2) ask for it, and
  `agents-install` grants it; take it away in Android's settings, and the next session starts without the folder. An app of version 1 goes on as
  before, without the storage. The app of Claude also declares the microphone. `SECURITY.md` says what the
  agents can see and delete there. Without root nothing changes: the agents have the storage already.
* **`rootbridge agents-renew NAME`** replaces the app of a separated agent by the current one and gives the files of the agent to its new user
  number (another signing key means another number). It keeps the old app until all is done and puts it back when the new one cannot be
  installed; a run that was cut off is carried on by the next one. `--check` names the apps that are out of date, and so does the installer.
  Without root the command says that there is nothing to renew.
* **`rootbridge agents-renew --update`** installs newer apps of the agents over the old ones when they carry the same signing key (user number
  and files stay). The installer does it at each run with separated agents; an app with another key is only named, as before.
* **The apps of the agents carry the key of the release set**, no longer a throwaway key: a later version can be installed over them, and
  `agents-install` refuses an app with another certificate.
* **A probe app for the separation without root** (`probe-apk/`): it starts a small guest of its own under its own user number and reports
  what an ordinary phone allows: storage, microphone, sound, a window in Termux, running on while the screen is dark, and whether the agent can
  change a hook that lies in the APK. Only a test; nothing of Rootbridge uses it.
* **Conversations and work folders in the backup, when you ask for them**: `rootbridge backup --chats --work`, with and without root and from
  one variant to the other. Each agent gets files of its own (`chats-<agent>.enc`, `work-<agent>.enc`), encrypted with your password and written
  and read in one stream, so their size does not matter; each part is checked before it is used. No session may run meanwhile. `restore`
  asks for each kind (or brings only them back, with the same options) and overwrites nothing: a project that is in the work
  folder already goes beside it into `aus-sicherung-<time>/`; a conversation that is here stays, or it is kept in
  `~/.rootbridge-vor-wiederherstellung` when you let it be replaced. The backup without the options is as small as before.
* **`rootbridge backup` and `rootbridge restore` work with separated agents**, and a backup of either variant can be restored on the other.
  Each agent hands over its own files, and gets them back, under its own user number (`rootbridge-agent-files.py` in the guest); root
  touches no path of an agent. The git and GitHub logins come from Claude's home and go to every agent, its settings of git to
  no other (git runs programs that they name; each agent gets its own ones back, and the name and e-mail for commits where it has none); the SSH keys of each agent
  go back to that agent only (in a guest without separation those of Codex and OpenCode wait in `~/.ssh-codex` and `~/.ssh-opencode`; `separation
  off` puts them there too, and a changed `.bashrc` of an agent as `~/.bashrc-<agent>`). A restore is all or nothing over Termux, the guest and all agents; what it replaces is
  kept in `~/.rootbridge-vor-wiederherstellung`. The login and settings of the OpenCode that reviews Claude's commits stay apart from those of
  OpenCode: in a guest without separation they lie in `claude-reviewer` below `~/.config`, `~/.local/share` and `~/.local/state`, and the review
  hook uses them when they are there (delete the three folders, and it uses OpenCode's own login again). The list of your own protected files is saved too, and `SEPARATION` counts as the device's
  configuration. With separated agents `REVIEWERS` stays as it is on this phone: Claude's home has the programs of those reviewers.
  The su of Magisk loses the output of a pipe while the errors go to a terminal, and the backup stopped; the errors take a pipe now, too.
  What no agent has (the files of your own list, the adb keys) comes from the shared guest and goes back there, not into Claude's home.
* More sentences stop the reading: "Hör auf zu sprechen", "Hör auf zu lesen", "Hör auf vorzulesen" (also with "Höre"). `AGENTS.md` (new,
  `CLAUDE.md` points to it) holds the rule for them: a voice command that reaches an agent because it is missing goes into the list, in all
  the places that hold it; the text about reading aloud in the CLAUDE.md of the guest says so too.
* "Schalte das Vorlesen ab" and "Schalte die Sprachausgabe ab" switch the reading off, like the sentences with "aus" (the first one reached Claude). Without root
  and with separated agents it needs version 7 of the apps. Tests: `tests/test_speak.py`, `tests/test_voice.sh`.
* **A phone without root is a variant of its own.** Termux always brings a `su`, a script that only looks for the real one, so every phone
  counted as rooted: the installer asked for keys and the separation, and commands failed late. Now the real `su` is looked for (never
  started), `--root` / `--no-root` (`PHONE_ROOT=auto|on|off`) decide it by hand, and without root the installer leaves out what cannot work,
  `voice assistant` and `phantom-killer` open the page of Android's settings, a root request is answered with 127 at once, and
  `rootbridge status` has a line about it. `voice grant` first lets Android itself ask for the microphone (Termux:API), also with root.
  A "no" there stands; `voice grant --root` sets the permission with root.
* **The separation in one go with the normal installer.** `bash install.sh` asks once (on a terminal, default no; stored as `SEPARATION`)
  whether the agents should run under their own user numbers, or `--separation` says yes. Then the installer puts the apps that are missing
  on the phone (the three small files of `agents-apk/prebuilt`, kept as Base64 text and decoded by the installer, from one run of the workflow `rootbridge_agents_apk`; `SHA256SUMS` is
  checked first, and `rootbridge agents-install` shows the sums again before it hands the files to Android; an app that is installed
  already is left as it is), copies the guest and protects the hooks (`rootbridge agents-install --yes DIR`, `rootbridge separation setup
  --yes`: the question of the installer has said all of it). A run that is cut off is carried on by the next one. `bash install.sh
  --no-separation` is the way back (`rootbridge separation off`). `rootbridge agents-uninstall NAME|--all` takes the apps off the phone
  (asks, root; refused for an agent that still runs separated); `bash uninstall.sh` takes the separation back (as before) and asks about the
  apps too (without a terminal it prints the command).
  `separation off` and `separation on` store the choice (`SEPARATION`), so a plain installer run after the way back does not
  set the separation up again; `separation off --yes` skips the question (what `--no-separation` uses); the installer ends with an error
  status when the separation or its way back could not be done.

### Changed
* **`rootbridge status` is the one command to ask how things are.** It is in short sections now (what runs, protection, guest, voice, the last three audit lines), marks what
  needs you with `!` and names it once more at the end, or says "Alles in Ordnung". With separated agents it includes the check of the protected files: it tries as each
  agent to change them (`rootbridge protect check`, which stays), and with root it says whether they are immutable. An agent that gives no answer counts as not checked. Without
  root the check runs in the apps; without the separation there is none. Tests: `tests/test_agent_run.sh`, `tests/test_apps_noroot.sh`, `tests/test_codex.sh`.
* **`rootbridge status` reads the programs and logins of the separated agents in their own homes.** It read the shared guest, which is only the source for updates then: "Alles
  in Ordnung" could stand there while a separated agent had no login. Each agent now says it in the same start that checks the protected files; for Claude also its hooks and
  the logins of its reviewers, without which its commits are blocked. An agent that says nothing counts as not checked. New for everybody: the login of Claude Code (a key
  in its settings counts too). Only whether a login is there is read, not whether it is still valid. With and without root. Tests: `tests/test_agent_run.sh`, `tests/test_apps_noroot.sh`.
* **The guest of proot-distro is called the shared guest** (was: the old guest) in the messages, the installer and the guides: without the separation all agents run in it
  together. The other one is the separated guest. The old guest is now only the one that a change of the distribution (`--distro`) leaves behind.
* **`rootbridge stop` asks before it ends anything** (with and without root): on a terminal it names the running agents and the open shells of the guest
  (`rootbridge shell`), and ends all of them or nothing. `--yes` does not ask. Until now it ended the agents at once and said nothing about a shell, and the
  next backup, update or switch refused. Without a terminal it ends the agents as before and names an open shell. `uninstall.sh` and the
  installer (setting up the separation) ask as well and stop there after a no. Tests: `tests/test_rootbridge_shell.sh`, `tests/test_noroot.sh`, `tests/test_install_separation.sh`.
* **`rootbridge separation off` gives the microphone back to PulseAudio at once.** While the app of Claude records, PulseAudio has none; after the way back
  `rootbridge status` called it missing until the next start of Claude. When Termux lacks the permission, it says so. Test: `tests/test_separation_end.sh`.
* **A plan is read aloud without its code**: commands, paths and keys in the text are left out, and so is a line that is mostly code; a single plain word in
  code marks stays. Without root it needs version 6 of the agents' apps. Test: `tests/test_speak.py`.
* **`rootbridge stop` waits until the sessions it ended are really gone** (up to 15 seconds; with separated agents as root, which sees them),
  so that a backup or an update right after it no longer refuses. Without root it waits for the sessions that Termux sees.
* **`rootbridge backup --chats --work` and `restore` show in a terminal how far they are**, and Ctrl-C ends them with one line that says what is
  saved instead of a Python traceback.
* **Every separated agent has SSH keys of its own.** The first start copied `~/.ssh` into the home of every agent; now only Claude gets it, and
  keys that you make in the home of Codex or OpenCode stay there. The GitHub login still goes to all of them, the
  settings of git and gh to Claude only (Codex and OpenCode start with your name, your mail address and the login). A home that is filled already
  keeps its copy until you delete it.
* The `$` of the Termux prompt has the colour of the text. Termux paints it bright white, which is white on white on the light E-Paper
  scheme and only an outline with Android's high-contrast text; the block of the installer in `.bashrc` changes that colour and nothing else.
* **`rootbridge separation off` brings everything back into the shared guest first** (the way back is two-track: one can go back at any time, with
  the conversation and the memory). Before the agents leave the separation, root merges what they made into the shared guest: the homes
  (conversations, memory, plans, settings, logins; no `.cache`, no programs such as `.codex/packages`, `.opencode/bin`, `.local/bin`, no
  `.bashrc`/`.profile` that setup made from `/etc/skel`) into `/root`. A file is taken only when it is not there or newer; the older file
  that it replaces is kept (once) in `/root/.rootbridge-vor-rueckfuehrung/<time>/`, which belongs to the Termux user; nothing is deleted, no
  link is followed or copied; a database goes together with its journal as one set. The work folder of Claude goes back to `/root/work`
  as a whole (never file by file, so that a repository does not get loose refs of one side and packed refs of the other): when only the
  agent changed it since the last return or the setup, the old folder goes into the backup and the agent's folder takes its place; when
  both changed it, nothing is done and the message says what to do (`rootbridge separation off --keep-work` completes the switch and keeps `/root/work` as the user merged it, and a change the agent makes after that is a conflict again; `--take-work` puts the agent's folder in its place, the old one goes into the backup). Logins (they rotate their refresh tokens) come along as the newer file wins: the one that was refreshed last is the valid one, and it can be invalid on the other side after going back and forth (`rootbridge codex-login`). A failure leaves the agents separated; running it again changes
  nothing. The work folders of the other agents and the shared folder stay in the copy (`rootbridge separation work`).
* **The beeps of push to talk are three times as loud** (`ptt` in Termux and `rootbridge-ptt-watch` in the separated guest; found on the
  device: the high tone was hard to hear over music).

### Added
* **`FOCUS_HOLD`: how long the music stays down** after the last text read aloud or the last recording (seconds, 0 to 60, default 2, was a fixed
  4 seconds; found on the device: the music came back late). `RB_FOCUS_HOLD` (rounds) stays as an override for tests.
* **Protected files in the guest of the separation** (sixth piece of the user separation, first half). `rootbridge protect on`
  (run at the end of `rootbridge separation setup`) makes the hooks and their settings (`/etc/claude-code`,
  `/etc/codex`, `/etc/termux-rootbridge.conf`, `/usr/local/lib/termux-rootbridge`) and the programs of the guest scripts in the copy
  of the guest owned by root without write for others, with the immutable flag (`chattr +i`: not even root can change, rename or
  delete them until `rootbridge protect off`); the folders that hold only protected files carry the flag too (they cannot be renamed
  or emptied), the shared ones above (`/usr/local/bin`) are owned by root and closed to others without it, because other programs need them. A file system without that flag still
  has owner and modes (an agent has no root in the guest); `on` says so. `rootbridge protect add|remove PATH` keeps your own
  list (`~/.config/termux-rootbridge/protect.list`, paths in the guest), `status` and `list` show what is protected. `rootbridge protect check`
  puts a test into the exchange folder of each agent and runs it in the guest under that agent's number: it tries to open each
  protected file for writing, set its mode, rename it and create a file in its folder (what deleting would need), undoes what
  works at once and reports every way that did. Links are never followed. Tests: `tests/test_protect.sh`, `tests/test_agent_run.sh`.
  A copy with the flag cannot be deleted until `rootbridge protect off` has run.
  The updates of the copy are `rootbridge update` (below).

* **`rootbridge update` for the separated guest** (sixth piece of the user separation, second half). A copy that `rootbridge separation setup`
  made does not follow `bash install.sh` (that updates the shared guest): `rootbridge update guest` copies the programs, hooks and
  settings of `guest-sync.list` (the guest scripts, `/usr/local/lib/termux-rootbridge`, `/etc/claude-code`, `/etc/codex`,
  `/etc/termux-rootbridge.conf`: so also the new `rootbridge-speak-play` and `speak.py` for a copy made before) from the shared guest into
  the copy, as root, each file made beside its place and renamed into it, never through a link, a folder of the list mirrored (what the
  shared guest does not have any more goes). The `protect` flag is taken off for it and set again, also when the copy fails.
  `rootbridge update apt` asks first, then runs `rootbridge-apt` in the copy as Android root now (under proot, no container: only a few
  devices and `/proc`, no `/sys`; the interval of `APT_UPGRADE` does not hold back a run that is asked for; `off` still does); without a word both, the programs first. No session may run, and none starts meanwhile. The tools of the agents
  keep updating themselves at the start of a session (`rootbridge-update` under the number of the agent, in its own home). Modes: what
  the source has without write for group and others, and no more read than a file in the copy had. `bash install.sh` runs again while the
  agents are separated: it refreshes the shared guest (the source of the programs) and says to run `rootbridge update` next; another distribution
  (`--distro`) is still refused then. Test:
  `tests/test_update.sh`.

* **`rootbridge separation on`**: after `off` (or when the list of the agents is gone) the copy of the guest is used again. `setup` refuses a
  finished copy that is not active, and `remove` refuses while work lies in it: there was no way back into the copy. `on` asks, root checks
  that the copy is finished (`.complete`), that no session runs and which agents still have their app under the number the copy knows
  (`rootbridge-separation-end.sh agents`), and the list of the agents is written from that. What the shared guest got since the move is not
  in the copy. The message of `setup` names `on`. A refused `setup` no longer closes the folder of a finished copy (mode 700 shut the agents out); `on` opens it again (711). Test: `tests/test_separation_end.sh`.
* **Its own `/tmp` for each agent** (found in the first start in the separated guest: Claude Code could not use `/tmp/claude-0`, which the
  copy had taken over from the shared guest, owned by root). Each agent gets a `/tmp` of its own (`tmp/<agent>/guest`, bound over `/tmp` of
  the guest, owned by its number, mode 1777). `tmp/<agent>` is root's now (group = the number of the agent, mode 710: the agent only
  walks through it and cannot rename or replace what is in it); the temporary folder of proot moved to `tmp/<agent>/proot`. Claude takes over the `/tmp` of the copy at its first start, as it takes the old work folder,
  so the files of the conversations that go on are there; the copy keeps an empty `/tmp`; Codex and OpenCode start with an empty one.
* **`rootbridge separation setup` with a big work folder** (found in the first run on the device: "find: exec sh: Argument list too long"
  with about 40,000 files in `/root/work`). The root scripts no longer use `find ... -exec cmd {} +` for the work folder and the links
  of the guest: `find -print0` writes a list and `xargs -0 -n 200` hands the paths over in batches (the toybox `find` of Android hands
  over more than `execve` takes). The same in the first start of an agent (`rootbridge-agent-start.sh`). Test: `tests/test_separation.sh`
  (450 files, a name with a line break).
* **Push to talk in the separated guest: the music goes down while recording, and the beeps** (found on the device: recording worked, but the
  music was not turned down and the high tone "speak now" was missing). Termux does not see the recorder of an agent's session, where `ptt`
  and the daemon looked for it. The new guest program `rootbridge-ptt-watch` (started by `rootbridge-claude` with `RB_PTT_WATCH=on`, which
  `rootbridge agent-run` sets for Claude with the microphone) watches the recorder in the guest, puts its pid into `recording` of the
  exchange folder (touched every second; the daemon counts it while it is fresh, `rb_exchange_recorders`, and asks for the audio focus), and
  with `PTT_BEEP=on` plays the two tones through the 8 kHz input of PulseAudio (`RB_PTT_BEEP=on`). It is a protected and synced program
  (`protect`, `update`). Not covered: hold mode of `ptt` and the clean-up of left-over recorders still look for the recorder in Termux.
  Tests: `tests/test_ptt_watch.py`, `tests/test_daemon_exchange.sh`, `tests/test_agent_run.sh`.
* **Microphone for Claude in the separated guest** (`/voice`, found missing in the first real run on the device). With `VOICE=on`, Claude
  (not Codex, not OpenCode) gets a copy of the PulseAudio cookie that only its own group reads, bound over the placeholder of the Termux
  cookie in the guest, and `PULSE_SERVER=127.0.0.1` / `PULSE_COOKIE` in its session; `rootbridge-claude` already used the cookie when it
  was readable. `VOICE=off` removes the copy at the next start. Claude can then record whenever it likes (SECURITY.md). Test:
  `tests/test_agent_run.sh`.
* **The way back from the separation** (sixth piece of the user separation, last part): `rootbridge separation off` (root checks first that no session runs, a shell outside tmux included; the agents start in the old
  guest again; the copy stays but is outdated, so a new separation needs `remove` and `setup`), `separation work` (the work of each
  agent from its work folder into `/root/work-from-<agent>` of the shared guest, the shared folder into `/root/share-from-separation`, old
  work that no agent took over into `/root/work-from-unclaimed`; owned by Termux, links stay links, nothing overwritten) and `separation remove [--discard-work]` (deletes
  `/data/local/rootbridge` after taking the immutable flag off; refuses while a session runs, while the folder is not root's or not one
  of the separation, and while work or shared files lie in it unless `--discard-work`). Root work is `rootbridge-separation-end.sh` (only
  Android's own tools). `uninstall.sh` runs `off` and `remove` on a terminal, else it prints the commands; it uninstalls nothing while the separation is still there. Test: `tests/test_separation_end.sh`.
* **`rootbridge theme` and `rootbridge status` know the separated guest** (sixth piece of the user separation, third part). The theme
  file `epaper.json` is in the home of Claude, which only its number can enter: `rootbridge theme light|dark` now runs
  `rootbridge-theme-edit.sh` in the guest under that number (as the command itself, handed over as base64, like the protection check;
  root is not involved and touches nothing that an agent controls), and restarts Claude Code as before with `THEME_RESTART=on`. The same
  script changes the file of the shared guest when the agents are not separated. `rootbridge status` names the separation, its agents and the
  copy, and calls the guest of proot-distro the shared guest, the source of `rootbridge update`; the details of the copy are `rootbridge
  protect status` and `protect check`. Tests: `tests/test_agent_run.sh`, `tests/test_theme_follow.sh`.

### Changed
* **AutoMode and Brewmod instead of effort-router.** `--mods` / `--no-mods` (asked once with Claude Code, default yes, stored
  as `MODS`) declares the plugins AutoMode (github.com/mralexivy/AutoMode) and Brewmod (`brewmod-plan-effort` of
  github.com/kochetkov-ma/claude-brewcode) in the managed settings, as marketplaces fetched over https without auto update;
  nothing of them is copied. `--effort-auto` and `EFFORT_AUTO` are gone: the next install takes the effort-router declaration
  and the `EFFORT_AUTO` line out and keeps declarations of yours. The options of both plugins (`pluginConfigs` in
  `~/.claude/settings.json`, as set up on the author's device) are written where none are set yet; options you changed stay.
  `rootbridge status` names the plugins. Test:
  `tests/test_mods.sh` (was `tests/test_effort.sh`)
* **Codex reviews the commits, OpenCode stands in when Codex has no quota left.** With `REVIEWERS=codex,opencode` both reviewed
  every commit at the same time and both had to say `ALLOW`, so an empty Codex quota blocked every commit. Now Codex reviews
  alone, and only when an error event of `codex exec --json` says that its usage limit is reached, OpenCode reviews in its
  place: with the model set in OpenCode, or with the first that answers of the models in `OPENCODE_REVIEW_MODEL` of the guest
  config (a comma-separated list, for example `openrouter/z-ai/glm-5.3:free,opencode/deepseek-v4.1-flash-free`). Any
  other failure of Codex still blocks, and an approval by the stand-in is not remembered. Codex reviews at effort `high` by
  default (was `xhigh`). Of the untracked files, a `git add` in the same command now brings only those into the review that
  its pathspecs name (git matches them with `git ls-files`, so the rules are its own; `-f` includes ignored files, `-u`
  none); when that cannot be told (`-A` without a path, a variable, `$(…)`, `{a,b}`, a pattern such as `*.d` (the shell takes a folder it finds
  with everything in it, git matches the pattern against files only) or a redirection in the arguments,
  `xargs`, `env`, an option of git itself, a `GIT_` variable in the command, another folder than the commit) every untracked
  file counts, as before. A `git add -f` that cannot be told (or one with an option the hook does not know, as it may be
  `-f`) blocks, because it can take ignored files that no listing holds: run `git add` and `git commit` as two commands. A file that OpenCode's snapshot leaves out (link, large, instruction or config file) blocks only when such an add
  can take it. Tests: `tests/test_codex_precommit.py`, `tests/test_codex_precommit_hardening.py`.
* **The music stays down between two texts and goes down only when the sound is ready.** The daemon released the audio focus
  as soon as a player was gone, so music swelled for about two seconds between two texts (634 of 920 pauses in one day's
  `daemon.log` were three seconds or shorter), and it asked for it when a player took its turn, two to three seconds before the
  first sound. Now the player writes `speak-ready` (its pid) once its first sound is computed and waits for the focus only
  then; the daemon asks for it at that point and releases it after `RB_FOCUS_HOLD` rounds (8, four seconds) without a player
  or recorder. The player computes up to four sentences ahead (was two), so a busy phone (music, a test run) can fall behind
  for a while without a gap: Articulino computes at a quarter of the speaking time when idle, but slower than speech when all
  cores are busy. Tests: `tests/test_voice.sh`, `tests/test_speak.py`.
* **Piper only when Articulino cannot read.** `setup-guest.sh` installs Articulino first and Piper only when Articulino
  is missing (a failed download), without the microphone (`--no-voice`) or when you said "nie" to recording your voice (then with the next `bash install.sh --setup`, which the answer names); until the recording, which the first start
  of Claude Code asks for, nothing is read. `install.sh` no longer counts Piper as part of a complete guest once the voice can be recorded, and
  `speak.py` reads with Articulino without Piper. A Piper that is there stays and gets the voice of the chosen language;
  `bash install.sh --piper` adds it beside Articulino. After a restore that brought "nie" back, the guest is set up
  again, so Piper is there at once. A first sentence without audio no longer drops the whole answer. Tests: `tests/test_voice.sh`, `tests/test_speak.py`.
* **No ShellCheck in the guest any more.** `setup-guest.sh` no longer installs `shellcheck`, and `install.sh` no longer
  counts it as part of a complete guest; the scripts are checked in the CI. An installed one stays.
* **The package upgrade runs in the background, after the tool.** `rootbridge` starts `rootbridge-apt` in a tmux session of
  its own (`ubuntu-apt`), so the start no longer waits for it. It survives the end of the tool and `rootbridge stop`. Tests: `tests/test_apt_upgrade.sh`.

### Fixed
* **The session list of Termux names a session that you started by typing.** `claude`, `codex` or `debian` typed in Termux left its entry without a name; only the
  widgets have one. It has the name of the widget now ("Claude", "Codex", "OpenCode", "Ubuntu", "Debian") and below it the folder, and nothing again once you are back in the
  shell; a session of a widget shows the folder as well. Name and folder together need the Termux app of the next release set (it knows OSC 1): the earlier one
  shows the name alone, and for a typed guest shell the folder alone. With and without root. Tests: `tests/test_rootbridge_shell.sh`, `OperatingSystemControlTest`.
* **Each installed guest has its widget and its command.** With Debian as the guest the widget "Ubuntu" went, although Ubuntu was still installed, and `ubuntu` opened Debian.
  There is one widget for each installed guest now, and `rootbridge shell [ubuntu|debian]`, `ubuntu` and `debian` open the one they name (the other one when it
  is not installed, and say so). The agents run in the guest of `DISTRO` as before. Tests: `tests/test_distro.sh`, `tests/test_rootbridge_shell.sh`.
* **Plan mode no longer switches off the effort choice of AutoMode.** Brewmod raises the effort in plan mode, AutoMode saw only the raised one, took it for a choice of
  yours and kept it. The managed settings now let Brewmod run after the other plugins (`appendPlugins`; entries of your own there stay). With root:
  `rootbridge update guest`; without root and with separated agents it needs version 8 of the apps. Tests: `tests/test_mods.sh`, `tests/test_own_policy.py`.
* **The way back with root keeps the links of the work folder readable.** What `rootbridge separation off` and `separation work` copied as root had another label (SELinux) than
  the files of Termux, and Android then refuses to read a link: git named the links as changed, and the next `rootbridge separation on` stopped with "Cannot readlink:
  Permission denied". The copies get the label of the shared guest now, and `on` repairs the links in `/root/work` that an earlier way back left without it. Without
  root Termux makes the files itself, nothing changes there. Seen on a Hisense A9 (Android 14). Test: `tests/test_separation_end.sh`.
* **A root command that writes through a link which it makes itself is saved as well** (`ln -sfn new /x/l && echo … > /x/l`, only with root): the backup is made
  before the link moves, so it held the file behind the old link, and the one that was overwritten was lost. Now the file behind the new link is saved too; the
  dialog names it, or warns when the text does not tell where the link leads. If such a file is too large
  for the backup (50 MB), the command runs all the same, and its answer says that the file is not saved. Tests: `tests/test_rootbackup.py`, `tests/test_daemon.sh`.
* **The way back works on Android 9 without root.** `rootbridge separation off` (and `install.sh --no-separation`) stopped with "liegt nicht im gemeinsamen Gast: nichts getan", nothing
  was changed. The `readlink -f` of older Android versions opens every folder on the way for reading, which an app may not do in `/data`. Without root Rootbridge uses the programs
  of Termux there now; as root still only Android's own. Tests: `tests/test_separation_apps.sh`, `tests/test_separation_end.sh`.
* **The installer does not wait for the sound without end.** It stood still at "Sprache (/voice), Vorlesen und Tasten" on an Xperia. `pactl`, the start of PulseAudio and the
  question to the app of Claude had no time limit, or a long one. Now each has one. A PulseAudio that runs but does not answer is started anew; when that does not help, the
  installer says so and goes on without the microphone. `rootbridge voice status` names it too. Which of them it was on that phone is not known. Test: `tests/test_voice.sh`.
* **An app of an agent that is newer than the one of this Rootbridge stays.** It was called out of date and got the older one offered, which Android refuses as a downgrade (with
  and without root). Tests: `tests/test_apps_noroot.sh`, `tests/test_agent_renew.sh`.
* **The installer says when the separation of the agents was not done.** Too little room was reported as open windows, and the last lines said
  "Fertig". Now the last line names the reason, and a lack of room says how much is missing (with and without root). Without root the room is checked before Android asks for the
  apps. Seen on a phone with 2.8 GB free.
* **Separated agents without root on Android 8 to 10.** The copy of the guest into the app ended with `chown 0:0 ... Operation not permitted`: the `tar` of
  these versions always sets the owner. The files now belong to the number of the app from the start. No new apps are needed.
* **`rootbridge codex-login` with separated agents** says how many logins there are and for whom, and asks before it repeats one that is stored.
* **Dictation of a separated Claude on Android 8 and 9.** It ended with "lost the microphone": there only one app can record, and PulseAudio held the
  microphone all the time. It now lets go of it while Claude records through its own app.
* **`rootbridge protect check` without root** no longer reports the file `no-microphone` as missing.
* **Separated agents without root need less room.** The copies have to leave 1.5 GB free, no longer 3 GB: too much to ask of a phone with 22 GB.
* **The installer names the agents that are not separated yet**, for example after an app was not paired in time.
* **The backup of a file of the guest keeps the old values.** When one run of the installer changed a file more than once, each change overwrote the backup of the one before.
* **The watcher of push to talk needs less of the processor** (`rootbridge-ptt-watch`, only in a separated session): it read the command line
  of every process twenty times a second, about 16 % of a core on the A9 all the time. A process that it knows is not read again.
* **Claude's notes between tool calls are read when they appear, not after the tool.** Claude Code writes a note into the transcript only when
  its PreToolUse hooks have ended, and the hook that reads it waited for exactly that, 2 s before every tool call, and gave up: a note
  before a root request came after the request had run out. The hook now ends at once and waits in the background; tool calls start sooner, too.
  And the player gets the word that it may play about half a second sooner: Termux asks Android once instead of twice.
* **Claude Code and Codex start in the guest of the separation.** There `/proc/self` was a folder with only `fd` in it
  (proot, because the bindings of `/proc/self/fd` came before `/proc`), so `/proc/self/cwd` and `/proc/self/exe` did not exist:
  Claude Code stopped with "Path /root/work does not exist", Codex could not find its own program. `/proc` now comes first. The
  start also runs from `/`, no longer from the home of Termux, which the number of the agent may not enter (proot stopped with
  "can't chdir to ... Permission denied").
* **`rootbridge help` shows the whole list again**, it ended at `voice speak`.
* **Codex reviews the commits again.** Under proot the sandbox of Codex did not start in a Debian guest, so Codex saw
  nothing, still answered `ALLOW` and the hook counted it. The review now runs `codex exec` without any tool (the sandbox
  would not keep it from writing under proot) and gets the change in the request; a change it cannot be shown, or a tool
  call, blocks the commit. It no longer needs the Codex plugin or `node`. Tests: `tests/test_codex_precommit.py`.
* **An apt upgrade is no longer left half done.** The 600 s of `APT_TIMEOUT` stopped dpkg in the middle of unpacking on a
  slow e-reader (`perl-base` half installed), and every later run failed. The limit now counts for the download only, a
  half done installation is repaired first, and a run that did not succeed is reported at the next start. Tests:
  `tests/test_apt_upgrade.sh`.
* **Recording your voice anew works in a separated session with root** (`rootbridge-speak --record`): the voice that root hands to the agents lies in a folder
  of root, so nothing could be saved there. The new one now goes into the home of Claude and is used from the next text on; Codex keeps the one it was given.
  Without root it always went into the home. With root: `rootbridge update`. Tests: `tests/test_speak.py`, `tests/test_agent_run.sh`.

### Added
* **`termux-open app.apk` installs an app through the ordinary window of Android** (the Termux app of this repository, `app/`), without root:
  Termux hands the APK to the package installer itself, so `allow-external-apps` can stay off. A message names the result.
* **Messages from your other sessions, if you want them** (`--cross-session`, off by default, asked once with Claude
  Code, stored as `CROSS_SESSION`): the guest's `~/.claude/settings.json` gets `crossSessionInbound: "accept"` and
  `isolatePeerMachines: false`, so your other Claude Code sessions, also on other machines, reach this one without the
  approval that Claude Code asks for while a session bypasses permissions. `--no-cross-session` takes both out again
  while they still are exactly these, and so does `uninstall.sh`. Test: `tests/test_cross_session.sh`
* **Reading aloud works in the sessions of the separation** (fifth piece of the user separation). The agents get no PulseAudio
  cookie (with it they could record, and control the streams of others). Claude and Codex play through `rootbridge-speak-play`
  (`RB_SPEAK_PLAY`, installed with the speech output by `install-guest.sh`), which sends the raw sound to inputs of PulseAudio
  that take nothing else: `termux/pulse/default.pa` loads a `module-simple-protocol-tcp` per rate (8000, 16000, 22050 and
  24000 Hz; port 47000 + rate / 100, `127.0.0.1` only, `playback=true record=false`, after `.nofail`). The program sends at the
  pace of the sound (at most 0.25 s ahead), so a stop is heard at once (measured on the A9: 0.5 s until the sound has run out),
  and waits for the end of the sound like `play`. Reading aloud works with the voice assistant on too, and OpenCode gets none of
  it. Run `bash install.sh` again after the update: it writes the new `default.pa` and restarts PulseAudio, and
  `rootbridge separation setup` again for a guest copy that was made before (it has no `rootbridge-speak-play`: root reports
  `audio=play` only for a guest that has it, and without it the agent gets no sound). The program is set only while PulseAudio
  itself holds the four inputs (`rb_play_inputs_ok`: the server runs and lists the four `module-simple-protocol-tcp` ports), checked
  at every start of a session: another app that had taken a port first, so that PulseAudio could not, would otherwise get the sound. Without the program the session gets
  `RB_SPEAK_PLAY=/bin/false` (and a note on the terminal), never the `play` of the guest: that one would use the native port. Every app on the phone
  can reach those ports and play sound (not record); this is in `SECURITY.md`. For Claude and Codex root also copies the recorded
  voice for Articulino (`audio/voice-<agent>.wav`, readable only by root and the group of that agent's own number), bound at
  `/usr/local/share/rootbridge-voice/voice.wav` and named in `RB_SPEAK_VOICE_SAMPLE`; the file that is bound over is made by
  root in the copy of the guest (real folders only, mode 755). The switches `rootbridge voice speak off|on|first|all` and the
  marks `speak-stopped` and `speak-hold` (mode 666, so that the guest can touch them too) are put into the exchange folder of
  each agent; switches set in Termux before the folder existed come along with the first start of the agent, and `toggle` and
  `status` read the state in the folder of Claude. A switch that Termux has made already counts as on for `speak.py`
  (`switch()` no longer opens it for writing). A sentence that `speak.py` leaves in `prompt-clear` is read only from the folder
  of Claude (the input line is in its window), moved into the stage first and read only as a small ordinary file (a link goes, a
  folder is left alone). `speak.py` makes `speak.pid`, `speak-ready` and `prompt-clear` mode 644 (an agent has umask 007, and the
  daemon would not be able to read them). The audio focus and the call guard work for the player of an agent too: the daemon
  takes `speak.pid` and `speak-ready` of the exchange folder for the player while both are fresh (10 s, not in the future; the
  player touches them every 2 s, `keep_fresh` in `speak.py`; its process is in another user number's `/proc`, which Termux does
  not see), turns the music down, answers in `speak-focus`, and a phone call stops the reading through the stop mark. As Termux
  cannot signal that process, the player watches the stop mark itself and ends its process group when a stop comes. Not yet:
  the microphone (`/voice`, ptt, recorders) does not work in separated sessions (see the entry on the microphone), and a guest copy that was made before this
  piece is not brought up to date (the player and the new `speak.py` are copied by `install-guest.sh` into the copy; running that
  against an existing copy is the update step of the next piece, protection and updates; no separated guest exists on a device
  yet, so a copy that was made before is only a copy of a test). Test: `tests/test_speak_play.py`,
  `tests/test_agent_run.sh`, `tests/test_daemon_exchange.sh`, `tests/test_speak.py`.
* **The daemon answers the agents of the separation through their exchange folders** (fourth piece of the user separation).
  After `rootbridge separation setup`, `androidsu` and `rootbridge-open` of an agent work again: the daemon looks at
  `bridge/<agent>` of each agent of the flag file, next to the bridge directory, and the folder tells who asks (the dialog
  says Claude Code, Codex or OpenCode; no process of an app is visible to Termux). The agent can put links and folders into
  its folder, so a request is first moved into a folder of Termux that no guest sees (`stage`, made by `rootbridge-agent-start.sh` under the same folder as the exchange folders, so a move into it is a rename that copies nothing, whatever the encryption of the phone does) and is read only if it is an
  ordinary file (a link or a folder is refused with 98, nothing behind it is read); while 8 requests of an agent are still
  being handled (each has a stage file of its own), no further one of it is taken. Without the stage (a setup of before) the
  folders are left alone. The daemon never creates a file in an
  exchange folder by name: answers (`res-*`, `ack-*`, `open-res-*`), the heartbeat `.alive` and the notes are made in the
  stage and moved over with `mv -T`, which replaces a link instead of following it (mode 644: only Termux and the
  agent can reach the folder). A refusal leaves a note `event-any-*` in the folder, which the hook of Claude Code and Codex
  now takes as well as `events/<pid>-*` (Termux does not know the pid of the agent; the hook is a file of the guest, so it
  reaches the copy of the separation only with the guest installation that `separation setup` copies). `androidsu` and
  `rootbridge-open` write their request with mode 644 whatever the umask (007 for an agent under its own user number), as the
  daemon is another user number and could not read it otherwise. Test: `tests/test_daemon_exchange.sh`.
* **After `rootbridge separation setup`, the agents start under the user number of their app** (third piece of the user
  separation). `rootbridge start|attach|shell|login|codex-login` open the session with `rootbridge agent-run <agent> <command>`:
  root first gets the start ready (`rootbridge-agent-start.sh`), then `su` starts proot under the agent's user number with the
  groups 3003 (internet) and 5700 (the shared folder), and a umask of 007 so that what an agent leaves in the shared folder is
  writable for the others. The guest sees the home as `/root`, the agent's own work folder as `/root/work` (nobody else gets
  in: the first start of Claude takes over the old work folder that the move left behind, the others start empty), the folder
  all agents share as `/root/share` (the way to hand something to another agent) and the exchange folder (owned by Termux,
  the agent's number as its group, the SELinux label of `~/.rootbridge`) where the bridge directory lies in Termux. The setup writes the agents it found to `~/.config/termux-rootbridge/separation` (one name per line); while that
  file is there, a tool without an app of its own does not start (`rootbridge agents-install`).
  The home of an agent is built once from `/root` of the guest, from named paths only (no shell history, no recorded voice,
  no other folders of `.config` and `.local`; a link in the template is never followed): the GitHub login and the
  SSH keys for all agents (the shell files come from the template of the system, `/etc/skel`, with a PATH line, not from `/root`, where a tool may keep a key in an export), the program, data and login of a tool only for its agent. Claude's home also gets the
  program and settings of the reviewers that `REVIEWERS` in the config of the guest names, Codex and OpenCode, not their
  conversations and not the settings of OpenCode and Codex (a provider setting or an authorization header may hold a key); no login of the reviewers is copied (a refresh token in two homes would let a refresh in one cancel the
  other), so after the move `rootbridge codex-login` logs in each home that has an app on its
  own, Codex's and Claude's, and OpenCode as a reviewer in Claude's home needs its own settings and `opencode auth login` (`--with-api-key` reads the key once for both; Claude's only when `REVIEWERS` names Codex, which root reads from the config
  of the guest before anything starts in Claude's home).
  Repositories live in the work folder of one agent, so no agent can plant a git hook for another; what is handed over in `/root/share`
  is the receiver's to check. The state of the guest
  scripts (`/var/lib/termux-rootbridge`: locks, the stamps of the updates) is a folder of its own for each agent, as the one
  of the guest is root's. Only `/root/work` is carried over: with another `WORKDIR` (Termux config or config of the guest)
  neither the move nor a start happens. A copy is only ever activated in the run that made it: the shared guest goes on being used
  until then, so a finished copy that is not active is old and `separation setup` refuses it (nothing is overwritten, nothing is
  lost; to start anew remove the folder as root after saving the work folders), and a copy that this script began and no run
  finished (`.building`) is made again. An app that was installed again with another user number stops the setup before
  anything changes (the files of the agent belong to the old number), and so does a number that Android gave to another agent after
  the app of the first was removed (the record of an agent without an app stays in `agents`).
  Each start asks Android for the number of the app and refuses when it is not the one
  stored (Android may give a number away after an uninstall), and `rootbridge start` says so when the new session ends at once.
  `rootbridge codex-login --with-api-key` wants the key on its standard input, not
  typed at the terminal.
  Not yet: `/sdcard` is not bound in (the numbers of the apps have no storage
  permission; the work lives in `/root/work`), the package update of the guest does not start (the system is root's),
  `backup`, `restore`, `guard-on|off`, `review-on|off` (`codex-on|off`) and `theme` refuse (they change the shared guest, which
  the agents no longer run in), `install.sh` leaves the guest alone (only `--no-guest` runs: what it would change in the
  guest does not reach the copy), and `status` still looks at the shared guest. To be seen on the device: a new hard link made
  by an agent (proot's emulation writes into `/.l2s` of the guest, which an agent cannot write). Test:
  `tests/test_agent_run.sh`.
* **`rootbridge separation setup` moves the guest to where the agents will run under their own user numbers** (second piece of the
  user separation; until the next piece the agents still run in the shared guest). The command asks, then copies the guest to `/data/local/rootbridge`
  as Android root: root owns everything there, so no agent can change a program, a hook or a setting; the hard links of proot
  become files; `/root/work` moves out into a folder that only root enters until the first start of Claude takes it over; each installed agent app gets a
  home that only its user number enters; proot, its loader and its libraries are copied (the prefix of Termux is closed to
  other user numbers). It refuses while a session runs (a copy of a guest in use is half written) and when less than 3 GB
  would stay free. The shared guest stays as the way back. Run again, it copies nothing a second time and adds the homes of
  apps installed since. Test: `tests/test_separation.sh`.
* **`rootbridge agents-install DIR` installs the apps of the agents** (first piece of the user separation; nothing uses them yet).
  On Android a process gets network only if its user number belongs to an installed app with the INTERNET permission, so
  Claude Code, Codex and OpenCode each get a small app that holds nothing else (`rootbridge-agent-<name>.apk`, built by
  `rootbridge/agents-apk/build.sh`, in CI by the workflow Rootbridge agent apps). The command shows the SHA-256 of each app
  (to compare with the build log of the CI), asks, copies each app into a folder that only root reaches, checks it against
  that checksum, installs it as Android root (through a pipe: the package manager reads no file of the shared storage) and
  gives it the battery exception, without which app standby blocks the network of an app that was never opened.
  Test: `tests/test_agents_install.sh`.
* **Files are saved before a root command changes them.** The daemon reads the files from the command, the dialog says what
  is saved first (or warns that it cannot tell), and a failed backup means the command does not run. The backups lie in
  `/data/adb/rootbridge/backups` for 30 days; `rootbridge root-restore` lists them and brings one back. SECURITY.md now says
  that the guest can reach the memory of Termux processes (proot hides files, not processes). Tests:
  `tests/test_rootbackup.py`, `tests/test_daemon.sh`.
* **A headset that is plugged in is found within seconds** (before: up to a minute, one root call per try). The root
  lookup of `keyreader.py` now waits for the device itself and ends with its reader. Test: `tests/test_sidekey.py`
* **OpenCode 2.** `setup-guest.sh` installs OpenCode 2 (`opencode.ai/v2/install`) and replaces an OpenCode 1 with it;
  `rootbridge-update` runs that installer again when opencode.ai names a newer version (`opencode upgrade` updates
  nothing in a curl installation of OpenCode 2). The review hook tells the two apart by `opencode --version`: OpenCode 2
  runs with `--standalone` (the shared background service would use its own config), its directory set through `PWD`
  (it has no `--dir`), its permissions as ordered rules (`external_directory` denied at the end; OpenCode 2 allows it by
  default), and the pieces of its answer joined per part. The snapshot also leaves out `opencode.json(c)`, `.opencode/`
  and `.claude/` (OpenCode 2 has no `OPENCODE_PURE`).
* **Device file of the Onyx Boox Max Lumi** (`devices/onyx-maxlumi.conf`): the hardware Home button talks while it is held
  and wakes the device (new key `SIDEKEY_WAKE`), the key of a USB-C headset toggles. The headset reader takes its device
  also on kernels before 4.5 (without `UI_DEV_SETUP` the virtual device is set up the old way). With `APP_FREEZE=boox` the
  installer ends with the manual step that keeps Onyx's app freeze away from the Termux apps (also in the READMEs).
  Tests: `tests/test_sidekey.py`, `tests/test_device.sh`
* **The effort of each request, chosen automatically.** `--effort-auto effort-router` (off by default, asked once with Claude
  Code, stored as `EFFORT_AUTO`) declares the plugin effort-router (github.com/cfitzgerald-pd/effort-router, pinned to
  commit bd3496ca) in the managed settings, through a marketplace of the type `settings`; nothing of it is copied. Claude
  classifies each request and invokes one of its effort skills for the turn. Our plugin declarations (Codex, effort-router)
  are now one list in the merge of the managed settings: switching one off removes only its own entries.
  `rootbridge status` names it. A local classifier (s1-llm-auto-router) was measured on the Hisense A9 and left out for
  now: 7.4 s to load, 420 MB, and German requests came out too easy. Test: `tests/test_effort.sh`
* **OpenCode as a third tool, and a choice of who reviews the commits.** `--opencode` (off by default, asked once, stored as
  `TOOL_OPENCODE`) installs OpenCode with its official installer into `~/.opencode/bin`, with a session of its own
  (`ubuntu-opencode`, widget **OpenCode**, `opencode`), `opencode upgrade` in `rootbridge-update` (`OPENCODE_UPDATE`,
  `--opencode-update`), the code quality block in `~/.config/opencode/AGENTS.md`, its login in the backup and its lines in
  `rootbridge status`. `--reviewers codex|opencode|codex,opencode` (`REVIEWERS`; asked once when all three tools are there)
  chooses who reviews every `git commit` of Claude Code: with both, the two run at the same time and each must say `ALLOW`;
  without Codex, OpenCode reviews. OpenCode reviews through `opencode run` with an agent of its own that has no shell and
  reads only a snapshot of the change (the diffs and the changed files, no links anywhere on their path, no files over
  1 MB, no `AGENTS.md`/`CLAUDE.md`/`CONTEXT.md`): OpenCode checks "outside" before it resolves links and attaches nested
  instruction files, so neither a link nor a file of the repository can send data out or steer the verdict. It loads no
  config or plugins of the repository under review. An approval counts only for the same choice of reviewers. The Codex plugin is declared only with Codex, the review hook with any reviewer
  (`managed-settings.review.template.json`). `rootbridge review-off` / `review-on` name the switch for any reviewer
  (`codex-off` / `codex-on` stay). Tests: `tests/test_opencode.sh`, `tests/test_codex_precommit.py`, `tests/test_setup.sh`
* **The guest gets the GitHub CLI** (`gh`, from apt like `openssh-client`; its login already came back with the backup),
  and **the backup keeps your voice for Articulino** (`~/.local/share/rootbridge`, encrypted, with a "nie" to recording
  it): a new guest no longer asks for it again.
* **Ubuntu or Debian as the guest, also as a switch.** `--distro ubuntu|debian`; on a device without a guest the installer
  asks once (Enter: Ubuntu) and stores `DISTRO` once the guest is there (a new config no longer writes `DISTRO=ubuntu`).
  The widget of the guest shell is named after it, and `debian` opens it like `ubuntu`. With an installed guest
  `--distro` switches: the sessions stop, the old guest stays (back with `--distro`, `proot-distro remove` names it), and
  on a terminal the installer offers a backup of the old guest (`/sdcard/backup/termux-<old>`), restored into the new one,
  and the work folder, copied into an empty one, with the conversations of Claude Code the new guest lacks (same work folder path; the private notes only
  through the restore). A failed backup switches nothing. The guest installer holds the coreutils
  packages back from upgrades only in a guest with uutils: in Debian the hold would keep coreutils from its security
  updates. Tests: `tests/test_distro.sh`, `tests/test_apt_upgrade.sh`
* **`rootbridge restore` asks what comes back.** It numbers what it would restore, asks whether to take the device
  configuration (device file, Termux keys row, and in the config `DEVICE`, the keys, the phantom process killer and the
  Remote Control name; on another device: no, and the config keeps this device's lines) and which numbers to leave out.
  `--no-device` leaves the device configuration out without asking. Test: `tests/test_backup.py`
* **Device files.** `devices/<manufacturer>-<model>.conf` describes the keys of a device: the input device and code of the side key
  and of the headset key, how a long press on Home arrives, the long press time, a label and a suggested name. `install.sh` reads
  manufacturer and model from the vendor partition first (a GSI like the one on the Hisense A9 reports `QUALCOMM` in `ro.product.*`),
  asks once whether to use the file it found (`DEVICE`, `--device ID|none`) and installs its valid lines as `device.conf` next to the
  config; `keyreader.py --check` leaves out every other line. `sidekey-ptt` and `headset-ptt` read device and code from it (a name is
  looked up as root, as for the headset before); without a device file they keep the values of the Hisense A9, the first file
  (`devices/hisense-hlte556n.conf`). The questions about the keys stay; a key the file does not describe is not asked for and gets no
  reader, and the assistant role for Home is set only with `HOMEKEY_METHOD=assistant`. The Remote Control name question suggests the
  `NAME` of the file, else `<manufacturer>-<model>`. `device.conf` is in the backup, so a restore brings the keys back with `DEVICE`.
  Tests: `tests/test_device.sh`, `tests/test_sidekey.py`, `tests/test_backup.py`
* **Performance check.** Before the questions the installer measures cores, the highest clock, memory, free space, the dot product
  of the CPU and a short count in bash (`rb_perf`, bash only: python3 may not be there yet) and judges reading aloud, the S1 router and
  Skejja voice commands; on a device that is too weak, reading aloud is suggested as no. `rootbridge perf` shows it. Tests:
  `tests/test_perf.sh`, `tests/test_device.sh`
* **The plugins of Claude Code in the backup.** The base list takes `~/.claude/plugins/` (the lists of installed plugins and marketplaces, `cache/`,
  `data/`, `store/`) into `k.enc`, so that they run again after a restore, logins they keep included. The copies of the marketplaces
  (`marketplaces/`, about 100 MB) stay out: Claude Code loads them again. The chat history (`projects/`) is not saved. Test: `tests/test_backup.py`.
* **`rootbridge backup` and `rootbridge restore`.** Settings and logins of Termux and the guest into
  `/sdcard/backup/termux` (`a.tgz`, `k.enc` encrypted with your password by openssl (also the settings of git, Claude Code and Codex), `h` checksums, `m` a seal: HMAC
  over the checksums with a key from your password; the earlier backup script's backups stay readable) and back; the
  previous backup stays in `previous/` until the new one is complete (one your password cannot check moves to
  `kept-<time>/`); links are not followed (skipped and named). The base list also takes plans, scripts, commands, agents, `.codex/AGENTS.md`, `.bashrc` (token) and the adb keys. Your own list travels inside `k.enc`: a restore on a
  new installation reads it first, so everything it names comes back, and it is put back for the next backup. What is saved: a base list (`termux/lib/backup.list`) and your
  lines in `~/.config/termux-rootbridge/backup.list`. restore runs nothing from that folder (other apps can write there):
  it reads each file once, checks the checksums and the seal (a missing, empty or unreadable one is refused; an older backup without one only with `--legacy` and a typed "ja"), honours `exclude` lines, shows what goes
  where and asks, unpacks only the files and folders the lists name (no links) with tarfile's `data` filter, checks every target first and then
  copies into the Termux home and the guest only, never through a link. The settings of git, Claude Code and Codex and the configs of Termux and the guest go into `k.enc`: they can hold tokens. All files are written beside their targets first and then replaced together; a failure puts the originals back. Tests:
  `tests/test_backup.py`.
* **SSH in the guest.** The guest gets `openssh-client` (setup-guest.sh; the installer sets the guest up again when `ssh` is missing),
  and the base list of the backup takes `~/.ssh` of the guest (keys, config, known hosts) into `k.enc`; a restore keeps
  their rights (`0600`, folder `0700`). Test: `tests/test_backup.py`, `tests/test_setup.sh` (B1b, A2f).
* **Phone storage, openssl and the backup in the installer.** Without access to `/sdcard` the installer runs
  `termux-setup-storage` at the start (on a terminal, with `--setup`); `openssl` (`openssl-tool`) is installed when
  missing. A backup in `/sdcard/backup/termux` on a fresh installation (no guest yet) is offered with the other
  questions and restored by `rootbridge restore` once the guest is set up, before its configuration: the choices of
  this run (tools, voice, language, Codex sandbox) stay, the restored configs only add what is missing. Tests: `tests/test_remote_name.sh`.
* **The language, German or English.** The installer asks once (`--language de|en`, stored as `LANGUAGE`; default
  German) and sets it in one go: Claude Code's `language` (written when you choose in that run, else only where none is
  set), the texts in its CLAUDE.md (German or English templates), and the voice that reads aloud: Piper
  `de_DE-kerstin-medium` or `en_US-lessac-medium`, Articulino in that language (`speak-server.py` takes it from
  `speak.py`); the list of English words for a German voice is left out in English. Tests: `tests/test_remote_name.sh`,
  `tests/test_voice.sh`, `tests/test_speak.py`.
* **`rootbridge phantom-killer off|on|status`.** Android's phantom process killer ends tmux with the sessions when an app
  has more than 32 child processes. `off` switches it off as root (as the developer option "Disable child process
  restrictions", and keeps `device_config` from setting it back: Android then loads no system settings from remote, for
  the whole phone; the question says so), `on` gives Android's defaults back. The installer asks
  once (`PHANTOM_KILLER`, `--phantom-killer-off` / `--phantom-killer-on`) and sets `off` on every run on a terminal.
  Tests: `tests/test_voice.sh`.
* **Beeps for the voice commands, and whole answers by voice.** After a sentence of `speak.py --command` two short beeps
  say how it went: high when it was done (on, go on, repeat, switched), low when it stopped, switched off or had nothing
  to do (the tones of `ptt`, twice). "Lies mir alles vor" / "Lies mir den gesamten Text vor" / "Read the whole answer"
  read the newest answer whole once, also after its short version (`speak-answer.<session>` in the bridge directory); "Lies immer
  alles vor" / "Always read everything" read whole answers (without code) from now on, "Lies nur die Kurzfassung vor" /
  "Read only the summary" only the short version again (`speak-first`, as `rootbridge voice speak all|first`). Tests:
  `tests/test_speak.py`.
* **"Welche Sprachbefehle gibt es" shows all voice commands.** Claude Code shows the sentences to stop, go on, repeat and
  switch reading, by what they do (`speak.py --command`, `HELP_PHRASES`); the READMEs list them as well (a test keeps
  them complete), and the block for `~/.claude/CLAUDE.md` tells Claude about them, so it can name the right sentence
  when one reaches it. The sentences are written as they are shown (`*_SENTENCES`) and compared without case and marks.
* **Go on reading, or hear it again.** "Lies weiter vor" / "Fahre mit dem Vorlesen fort" go on with the last text at the
  sentence where it was stopped, "Wiederhole den letzten Satz" reads that sentence again, "Wiederhole den Text nochmal" the
  whole text (sentences that `speak.py --command` keeps from Claude, like the stop sentences; long enough that Claude Code
  sends them by itself). They take the place of what is read now: the texts that wait, a plan for instance, come
  afterwards. For this the player reads sentence by sentence: Articulino one request per sentence, Piper through
  `speak.py --piper-worker` (the voice loaded once, the audio of each sentence with its length), the next sentence made
  while one plays; it notes the text and its sentence in `speak-last` in the bridge directory. Tests:
  `tests/test_speak.py`, `tests/test_voice.sh`.
* **Plans are read aloud in full.** Before ExitPlanMode the PreToolUse hook reads the whole plan (`tool_input.plan`) after
  the note, also with `speak first`; the text for `~/.claude/CLAUDE.md` (`templates/speech*.claude.md`) asks for plans
  that are easy to listen to. Tests: `tests/test_speak.py`.
* **Texts that wait too long are dropped.** A text that waited more than 2 minutes for its turn (for instance behind a
  recording that did not end) is out of date: its player leaves unread and says so in the log. What is being read goes on to
  the end. Tests: `tests/test_speak.py`.
* **Say a stop sentence to end the reading.** A prompt that is a stop sentence ("Beende die Sprachausgabe", "Stoppe die
  Sprachausgabe", "Hör auf zu reden", "Beende das Vorlesen", "Stop reading aloud", "Stop the speech", "Stop talking now"; case and marks aside)
  ends what is being read and what waits at once (a new `UserPromptSubmit` hook, `speak.py --command`) and is kept from
  Claude. "Schalte die Sprachausgabe aus|ein", "Starte das Vorlesen" / "Turn speech off|on" switch reading off for good or on again the same
  way. Sentences, not single words: Claude Code sends a dictated prompt of several words by itself; any other prompt goes on as before and does not cut off the reading. Claude Code keeps a blocked prompt in its input line; the daemon in Termux empties
  it (Ctrl+U through tmux, `rb_prompt_clear`, only for the known sentences) while it still holds just that sentence. Tests: `tests/test_speak.py`,
  `tests/test_voice.sh`.
* **A long press on the headset key no longer pauses the music.** Android saw the key as well and sent each repeat
  of the held key to the music app, which paused and played by turns (and started its voice search). The root reader
  of `headset-ptt` (`headset-ptt --grab DEV`) now takes the device for itself (`EVIOCGRAB`) and passes the rest on
  through a virtual device (`/dev/uinput`, "rootbridge headset"): a short press as one click on its release, louder and
  quieter as they come. Without uinput or the grab it reads as before (the reason is in the log). Tests:
  `tests/test_sidekey.py`.
* **The headset key has a reader of its own.** `headset-ptt` reads the key of a wired headset, `sidekey-ptt` only the
  side key of the Hisense A9; what both need (root readers, long press, log, lock) is in `keyreader.py` next to
  `rootbridge-lib.sh`. `rootbridge start|attach` start each reader that is chosen (`SIDEKEY`, `HEADSET`), `install.sh`
  installs and starts them one by one, `uninstall.sh` removes both. Tests: `tests/test_sidekey.py`, `tests/test_voice.sh`.
* **Texts are read one after another.** A new answer or note no longer cuts off the one being read: each player takes a
  ticket in `~/.rootbridge/speak-queue` and reads when the older ones are done (tickets of dead players go). A stop
  (`rootbridge voice speak stop`, the widget "Stopp") ends the one that reads, and the waiting ones see it in
  `speak-stopped` and end too. Tests: `tests/test_speak.py`.
* **Reading pauses while you speak.** While Claude Code records for `/voice`, and for up to 3 s after `ptt start` (it puts
  `speak-hold` in place with `rb_speak_hold` before its key), the player hands no more audio to `play` and goes on afterwards
  where it stopped; answers that come meanwhile wait their turn instead of being dropped. The player holds itself: a stop
  signal does not hold a process under proot. It feeds `play` in pieces of 4 KiB through a pipe of that size, SoX buffers
  4 KiB (`--buffer`) and PulseAudio 200 ms (`PULSE_LATENCY_MSEC`): that rest is heard while Claude Code starts its recorder
  after the key. `ptt start` no longer ends what is being read. Tests: `tests/test_speak.py`,
  `tests/test_ptt.sh`.
* **Sending a prompt no longer cuts off the reading.** The UserPromptSubmit hook (`speak.py --stop`) is gone from the
  managed settings: with push to talk the end of the recording sends the text, and the paused answer could never go on.
  Now it is read to the end and the next answer comes after it; quiet at once still with the widget "Stopp" or
  `rootbridge voice speak stop`. A new installation takes the hook out of existing managed settings. Tests: `tests/test_voice.sh`.
* **Music quieter while you speak.** The daemon holds the audio focus for speech also while Claude Code records for `/voice`
  (its recorder `rec ... --buffer 1024 -t raw`, found by `rb_find_recorders`, which `ptt` now shares), not only while the guest
  reads aloud; with `VOICE=off` only for reading aloud. Tests: `tests/test_voice.sh`.
* **The installer starts the daemon.** `install.sh` stops a running daemon for the new code and now starts it again at the end
  (before: only with the next session or `rootbridge start`, and until then nothing was read aloud).
* **The guidelines in German.** When Claude Code answers in German (`"language": "german"` in `~/.claude/settings.json`), the
  installer's block in `~/.claude/CLAUDE.md` uses the German texts (`guest/templates/*.de.claude.md`): English rules pulled the
  answers, and with them the voice, into English now and then. Tests: `tests/test_voice.sh`.
* **The installer asks for the keys.** On a terminal `install.sh` asks about each push-to-talk key nobody decided yet: the side
  key (`--sidekey`, default no), a long press on Home (`--home-key`, default yes) and the headset key (`--headset`, default yes); the
  answer is stored (`SIDEKEY`, `HOMEKEY`, `HEADSET`). The same run installs and starts the key reader for the chosen keys
  (`SIDEKEY_KEYS` of `sidekey-ptt`: the side key and the headset key are now separate) and makes Termux the assistant for Home with
  `rootbridge voice assistant on` (root, on every run; `--no-home-key` takes the role back). Tests: `tests/test_voice.sh`,
  `tests/test_sidekey.py`.
* **The start asks for the missing voice.** With Articulino installed but no `voice.wav` (after a new installation), `rootbridge-claude`
  runs `rootbridge-speak --offer-record` before Claude Code: `j` records at once, Enter or `n` asks again at the next start, "nie" never again
  (`voice-never` next to the voice). Silent without a terminal; without an answer (Termux:Boot, `rootbridge start --no-attach`)
  Claude Code starts after 60 s (`RB_SPEAK_OFFER_SECONDS`). Tests: `tests/test_speak.py`.
* **Answers written to be read aloud.** With voice, the installer's block in `~/.claude/CLAUDE.md` also carries
  `guest/templates/speech.claude.md`: a summary of at most five sentences first, every question to the user at the very end. The first
  installation with voice switches reading aloud to that short version (`speak-first`; `SPEAK_SHORT=set` in the config, so
  `rootbridge voice speak all` stays your choice). Code quality and this text share one block, so the file is written once per run.
  Tests: `tests/test_voice.sh`, `tests/test_codex.sh`.
* **Beeps for push to talk.** After `ptt start` a short high beep (800 Hz) says that Claude Code's recorder runs and has opened the
  microphone (speak now), a lower, longer one (400 Hz) that it ended (by `ptt stop` or by Claude Code). Only the watcher of the newest
  start beeps. Played with `pacat` through PulseAudio; `PTT_BEEP=off` in the Termux config turns them off. Tests: `tests/test_ptt.sh`.
* **`rootbridge voice speak first` reads the whole first paragraph.** No longer at most three sentences: the information of the
  summary came across cut off. Still the last question further down. Tests: `tests/test_speak.py`.
* **Push to talk with the key of a wired headset.** `sidekey-ptt` also reads the buttons of the headset jack (the input device whose name
  has "Button Jack", found in `/sys/class/input`; `KEY_MEDIA`) as root: a long press runs `ptt toggle` (the first starts, the next sends; the key shorts the microphone while it is
  held, so holding it to talk records nothing), also with the phone locked. A
  short press stays with the music. A long press also starts Android's voice search; no app should answer it (on the A9 that was
  Whisper). Each device has a `su -c cat` of its own (Magisk ends a `su -c` at once whose shell starts readers in the background); the
  end of one ends the others and the reader starts over, also when the root lookup of the headset fails. Tests: `tests/test_sidekey.py`
  (the reader had none).
* **Reading aloud (part of `--voice`).** `setup-guest.sh` installs Piper (pip `piper-tts` in a venv, `/opt/piper`) and the voice
  `de_DE-kerstin-medium`; `python3-venv` comes from apt when the guest cannot make a venv. `install-guest.sh` installs
  `guest/claude/speak.py` and `rootbridge-speak` and adds two hooks to the managed settings: Stop reads `last_assistant_message` aloud
  (without code blocks, tables, URLs and Markdown marks, in a detached process group, a new answer ends the old one), UserPromptSubmit ends
  it. The switch is the file `~/.rootbridge/speak-off` (on by default), set with `rootbridge voice speak on|off|toggle|stop|status` and the
  widgets `tasks/Vorlesen` (toggle, toast) and `tasks/Stopp`. `ptt start` and `ptt toggle` (long press on Home, side key) end what is being
  read before the microphone starts. Termux ends the player through `speak.pid`, only when that pid really is the player (`speak.py --run`
  in its command line; the guest can write the file). `--no-voice` removes the command, the hooks and the widgets; Piper stays in the
  guest. `install.sh` runs `setup-guest.sh` again when Piper or the voice is missing. Tests: `tests/test_speak.py` (new),
  `tests/test_voice.sh`, `tests/test_ptt.sh`, `tests/test_codex.sh`.

* **Reading aloud: only the first sentence, if you like.** `rootbridge voice speak first` makes the Stop hook read only the first sentence
  of each answer (the file `~/.rootbridge/speak-first`; up to the first `.`, `!` or `?` of the first paragraph, not after a number, a single
  letter or an abbreviation like "z. B."); `all` reads the whole answer again, `status` shows it. `rootbridge-speak` on the command line
  still reads everything. Tests: `tests/test_speak.py`, `tests/test_voice.sh`.

* **Reading aloud: what Claude is doing right now.** A third hook, PreToolUse (`speak.py --progress`), reads Claude's short notes between
  tool calls ("Ich baue jetzt …") as they come: the newest assistant text since your last prompt, from the end of `transcript_path` (it
  waits up to 2 s for its tool call to be written there), each once (its id in `~/.rootbridge/speak-progress`, under a lock for parallel
  tool calls, not through a link). A stop while it waits (`--stop`, and `rb_speak_stop` of `ptt` and the widgets, which touch
  `~/.rootbridge/speak-stopped`) or the switch turned off cancels it. The same switches as the Stop hook (`speak-off`, `speak-first`).
  Tests: `tests/test_speak.py`, `tests/test_voice.sh`.

* **Reading aloud: English words in English.** `speak.py` hands the words of `guest/claude/speak-english.txt` (Pull Request, Commit,
  Merge, Branch, Hook, Check, …; word, tab, replacement, case matters) to Piper as espeak-ng en-us phonemes (`[[…]]`), so the German voice
  says them in English, and German forms of English verbs as they are said ("gemergt" as "gemörtscht"); everything else stays German ("grün"). `install-guest.sh` installs the list next to `speak.py`
  (`RB_SPEAK_ENGLISH` points elsewhere). Tests: `tests/test_speak.py`, `tests/test_voice.sh`.

* **Reading aloud in your own voice (Articulino).** `setup-guest.sh` installs Articulino (`eigenhand/Articulino-DE-EN-Realtime-Stream-TTS-ONNX`,
  int8, a fixed revision checked against its `SHA256SUMS`) in a venv (`/opt/articulino`); when that fails the setup goes on and Piper
  reads, and `install.sh` runs the setup again while the model is missing. `rootbridge-speak --record` records your voice (12 s from the microphone, silence cut, at least 3 s, in
  `~/.local/share/rootbridge/voice.wav`). With both, `speak.py` reads through `guest/claude/speak-server.py`: it keeps the model and
  the voice loaded (started with the first text, about 5 s; then the first sentence comes after about 0.7 s; about 500 MB; ends after
  30 minutes without a text), takes the text on a socket and sends the audio sentence by sentence, English words of the list in
  `[en]…[/en]`. A stop ends the player, not the server. Without the voice, or when the server does not come up, Piper reads as before.
  Tests: `tests/test_speak.py` (stub server), `tests/test_voice.sh`.

* **Reading aloud: music turns down, a call ends it.** While the guest reads aloud (a live player in `speak.pid`), the daemon asks our
  Termux:API for the audio focus for speech (new `AudioFocus`: `request`, `release`, `status`; usage navigation guidance, transient, may
  duck): Android turns music (Deezer, …) down and up again afterwards (the release is asked again until Android confirms it, also
  after a daemon that was killed). The answer
  for each player goes to `~/.rootbridge/speak-focus`; the player waits up to 1.5 s for it and does not start during a phone or VoIP
  call, and a call that comes in (or the focus lost to one) ends the reading: PulseAudio would play right into it. The stock Termux:API
  never answers `AudioFocus`: the daemon then asks less and less often (up to once a minute) and music just plays on. A call that
  rings silently is seen too when Termux:API has the phone permission. Needs the Termux:API of this
  repository (`api/`). Tests: `tests/test_voice.sh`, `tests/test_speak.py`.

### Changed
* **More spoken sentences for "read it whole" and "read it again".** "Lese den kompletten Text", "Lies den ganzen Text vor",
  "Lies die komplette Antwort vor", "Read the whole text" read the newest answer whole; "Wiederhole den Text", "Lese nochmal vor",
  "Lies es noch mal vor" (and the forms with "nochmal" / "noch mal") read the last text again. They are listed in the READMEs; the
  list of the Termux daemon (input line) is the same. Test: `tests/test_speak.py`.
* **The short version reads the whole paragraph of the last question.** `speak first` read the first paragraph and the last question sentence alone, which was
  heard without its context. Now it reads the paragraph of that question; a question alone in its paragraph comes with the paragraph before it.
* **A line in the log says where the time to the first sound went.** `~/.cache/rootbridge-speak.log` gets one line per text, for example
  `Vorlesen: Warten 0.3 s, Fokus 0.4 s, Stimme bereit 0.0 s, erstes Audio 1.7 s, bis zum Ton 0.1 s; zusammen 2.5 s seit dem Hook (Articulino)`, and
  `Articulino gestartet nach 8.8 s` when a text had to start the server. A note between two tool calls writes a line too (`Zwischenstand <id> ...: wird gelesen` or why it was not read). The log is rotated at 256 KB (`rootbridge-speak.log.1` stays, the one before it goes; `RB_SPEAK_LOG_MAX` changes the limit), so it never grows past about 512 KB. Tests: `tests/test_speak.py`.
* **The pre-commit review says that it starts.** The review takes a while (over 30 s are usual), and Claude Code writes the note before the commit
  into the transcript, from where it is read aloud, only after the hook is done. So the review says "Codex prüft den Commit." (in English
  with the language `en`) when it starts, unless reading aloud is off. It never waits for the sentence and never fails because of it.
  Test: `tests/test_codex_precommit.py`.
* **No second Claude window; Codex goes on with its conversation.** The widget `Claude Neu` and `rootbridge attach claude -n/--new` are gone:
  the new conversation was a window of the session that the Termux window of the open Claude showed, and it needs
  the performance for the voice (reading aloud and dictation work in one window only). A new conversation starts with `/clear` (or `rootbridge new`, above). An
  installation that has the widget `Claude Neu` of rootbridge loses it (a copy goes to `~/.rootbridge/backups`). `rootbridge-codex` starts
  `codex resume --last` when Codex has a saved conversation (`CODEX_HOME/sessions`), as Claude Code starts with `--continue`.
  Tests: `tests/test_codex.sh`, `tests/test_rootbridge_shell.sh`, `tests/test_widgets.sh`.
* **Codex in a Termux window of its own.** Codex ran as a window of the same tmux session as Claude Code, so tapping the Codex widget
  took the Termux window of Claude, and when Codex ended that window showed Claude again. Codex now has its own tmux session
  `ubuntu-codex`: its own Termux window, which ends when Codex ends, like the Ubuntu shell. Claude Code keeps `ubuntu` (and ptt and
  the input line with it; the targets are written `=ubuntu`, so that tmux never takes `ubuntu` for `ubuntu-codex`); a Codex that still runs as a
  window of `ubuntu` stays there until it ends; a second tap on one tool still shows it in one window only. `rootbridge stop` and `status` know both.
  Tests: `tests/test_codex.sh`, `tests/test_rootbridge_shell.sh`.
* **The pre-commit review blocks less.** Codex blocks only for security, privacy and stability defects it is confident
  about (a long run on one commit needed over 25 rounds for edge cases); everything else, real edge cases too, comes as up to
  five notes after `ALLOW`. Every blocking finding carries a concrete fix, and the message to Claude says to weigh Codex's
  suggestions when fixing. Test: `tests/test_codex_precommit.py`.
* **The voice is ready when the answer comes.** Measured on the A9: after its 30 minutes idle the Articulino server needs about 9 s to load,
  so the first text after a pause came late. Sending a prompt now starts the server in the background (`speak.py --warm`, started by the
  hook of the prompt, nothing waits) or touches a running one, which starts its idle time again; not while reading is off, not for
  the spoken commands. Tests: `tests/test_speak.py`.
* **One Termux window for the session.** A widget tap (`Claude`, `Codex`, `Claude Neu`) opened another Termux session that
  attached to the same tmux session and only mirrored it, so the list filled with identical entries. Now `rootbridge attach`
  detaches the Termux sessions that already show the tmux session (they end) and shows it in the new one; the control client
  of push-to-talk stays. `Claude Neu` still opens a new conversation (a new tmux window). The `Ubuntu` widget is unchanged:
  each tap is its own shell. The Termux app (`TermuxTerminalSessionActivityClient.removeFinishedSession`) changes the
  view only when the session that ended was the one in front; otherwise a session that ended in the background
  would switch Termux to its neighbour (for example the Ubuntu shell). Needs the app of the next release set.
  Test: `tests/test_rootbridge_shell.sh`.
* **Reading aloud and voice dictation apart.** The installer asks for each once and installs only what was chosen:
  `--speak` / `--no-speak` (SPEAK: Piper, Articulino, the hooks that read aloud, the voice commands, the widgets
  "Vorlesen" and "Stopp", the speech block in CLAUDE.md) and `--voice` / `--no-voice` (VOICE: the microphone permission,
  keybindings and `voice` in Claude Code, the keys for push to talk). PulseAudio and sox come with either. A config from
  before it reads aloud as it dictates. `install-guest.sh` and `setup-guest.sh` take `--speak yes|no` (default: as
  `--voice`). With reading aloud only PulseAudio opens no microphone and the guest cannot load one (module loading is
  shut, the guest gets the cookie only from a server started that way); it can still listen to what Termux programs play
  through PulseAudio (accepted: in practice only the reading aloud). Tests: `tests/test_remote_name.sh`,
  `tests/test_voice.sh`.
* **The installer asks all its questions first.** Before anything is installed, on a terminal and each only once (the
  answer is stored, its option changes it): Claude Code and Codex (`TOOL_CLAUDE`, `TOOL_CODEX`; a stored `off` now counts
  for Codex too), the device name, the keys for push to talk, and Android's phantom process killer. Then it runs through.
  Tests: `tests/test_remote_name.sh`.
* **The installer asks for the device name only once.** A valid name in the Termux config (`REMOTE_NAME`) counts, like
  the keys for push to talk; `--remote-name NAME` changes it. Tests: `tests/test_remote_name.sh`.
* **The volume keys change the volume while Termux is in front.** The block of the installer in `~/.termux/termux.properties` (with
  the extra keys) sets `volume-keys = volume`; by default Termux takes them as CTRL and FN. Tests: `tests/test_extra_keys.sh`.
* **`rootbridge voice speak first` reads a short version instead of one sentence.** The first paragraph of an answer, at most three
  sentences, and the last question of the answer when it stands further down: one sentence was too little to work with, and a question
  at the end was never heard. The messages say "nur die Kurzfassung". Tests: `tests/test_speak.py`, `tests/test_voice.sh`.
* **The root dialog no longer shows the deadline as a clock time.** The countdown in the title says the same; the text is the command
  only. With a stock Termux:API (no countdown) the dialog says nothing about the deadline. Tests: `tests/test_daemon.sh`.
* **`/voice` is set up in `tap` mode instead of `hold`.** `tap` fits both triggers: the side key starts on press and sends on release, the
  long press on Home starts and the next one sends (Android reports no release; you talk hands-free in between). With `hold` the side key
  broke off on a short press (the repeats of `ptt` start 1.2 s late), and Home left the text in the input. Tested on the A9. As before, only
  a fresh setting: a `voice.mode` you set stays (`/voice hold` switches back; `ptt` follows the mode). README en/de/es updated.
  Tests: `tests/test_voice.sh`.
* **Termux packages without their recommendations.** `install.sh` passes `-o APT::Install-Recommends=false` to `pkg install`. `python`
  recommends `python-pip`, which recommends `clang`, `make` and `pkg-config`: on the A9 that brought `clang` with `libllvm`, `llvm`, `lld`,
  `libcompiler-rt` and `ndk-sysroot`, about 500 MB that nothing used (all auto-installed, no package depended on them; removed there with
  `apt remove --autoremove clang`). rootbridge needs none of them; `pkg install clang` brings them back for `pip install` of packages with
  C code. Tests: `tests/test_setup.sh`, `tests/test_voice.sh`.

### Fixed
* **Notes between tool calls that Claude Code keeps as narration are read aloud.** Some of the short notes Claude writes
  before a tool call stand in the transcript as a thinking block with text whose signature names it narration, not as
  text; the progress hook read only text and skipped them (64 of them in one session on the A9). It reads them now;
  real thinking has no text in the transcript and stays unread. Test: `tests/test_speak.py`
* **The backup keeps all of OpenCode.** It named `opencode.json`, but OpenCode writes `opencode.jsonc`, so the config with
  its providers was missing, and so were its skills, agents, commands, plugins, themes and `cli.json`. Now the whole
  `~/.config/opencode` is a secret (API keys can stand in the config), without `node_modules` and the package files
  OpenCode makes itself for its plugins; also `mcp-auth.json` (the OAuth logins of MCP servers) and the chosen model
  (`~/.local/state/opencode/model.json`). The conversations (`opencode.db`) stay out, as those of Claude Code do.
  Test: `tests/test_backup.py`
* **Music turned down while nothing was read; the phone slow while it read.** `daemon.log` now names every change of the
  audio focus once: what asked for it (the player or Claude Code's recorders, with their pids), Android's answer, the
  release, and when Termux:API does not answer, so the next time the cause shows. A pid in `speak.pid` that was gone
  wrote an error line every round (686 in a row on the A9): `< file 2>/dev/null` reports a failed redirection before
  stderr is redirected; the two are swapped. Articulino and the Piper worker compute at a lower priority (nice 10): they
  run ahead of what is played and slowed down Claude Code and Termux while reading; `play` keeps the normal priority.
  Tests: `tests/test_voice.sh`, `tests/test_speak.py`
* **`install.sh --sidekey` starts the side key reader right away.** Before, it was only installed and started by the next
  `rootbridge start` / `attach`; with a session already running the side key did nothing. The installer now ends a reader of an
  earlier install, waits until it is gone (it holds the lock; a new one without it would leave silently), starts the new one and
  checks that it runs (the root prompt comes once); it says so when the old one stays or the new one ends right away. The closing message no longer says "Modus hold": `ptt`
  follows the mode of `/voice` (hold or tap). Tests: `tests/test_voice.sh` (a `setsid` stub, so the test never starts the real reader).
* **Only one PulseAudio.** Seen on the A9: Android's microphone indicator stayed on with no recording, because three PulseAudio
  servers ran (two for 31 hours). `rootbridge voice start` asks `pulseaudio --check`, which only reads the pid file of the runtime folder;
  when that file is gone, the running server is not seen and another one starts. It does not get the port, but loads the microphone
  source anyway (`.nofail` in `default.pa`) and keeps the microphone on. `voice start` (also run by `rootbridge start` / `attach`) now
  ends all servers when more than one runs or when `--check` does not know the one that runs, then starts one; if one does not end,
  it starts none next to it. `voice stop` also ends servers without a pid file and fails when one stays, `pgrep` fails or the status of a living one cannot be read. Only the
  servers of Termux count: they are ended by pid, and a PulseAudio in a proot guest (traced by proot, `TracerPid` in
  `/proc/<pid>/status`) stays. `voice status` warns about more than one server and names one without a pid file. Tests:
  `tests/test_voice.sh` (the servers are sleep processes of the test, listed by a `pgrep` stub, so a test run never ends the real
  PulseAudio of the device it runs on); `test_rootbridge_shell.sh` and `test_codex.sh` stub `pulseaudio`, `pgrep` and `pkill`.
* **The microphone no longer stays on after `ptt stop`.** Seen on the A9: the first recording after `install.sh` gave no text, and after
  the stop "listening" went off but Android's microphone indicator stayed on: Claude Code had left a recorder behind
  (anthropics/claude-code#110732), which `ptt start` only ended at the next start. `ptt stop` (hold mode) now looks again 3.5 s later,
  unless a new start came, and ends the recorders of the stopped session that still run: only those new since the session started, as
  they are at the stop (`hold.recs`; the repeater keeps the ones from before in `hold.old`), so a recording started by hand (Alt+K) after
  the stop stays. The same guards as at `start` apply (below the pane process of the target window, no key for at least 3 s; a repeater
  ended by `stop` no longer rewrites the time of its last key). Tests: `tests/test_ptt.sh`.

## 2.1.1-dev (not released; installed from main on the Hisense A9)

Push to talk holds without flicker, ShellCheck in the guest, the Codex pre-commit review at `xhigh` with the newest Sol model.

### Fixed
* **Voice: "listening", but no text.** Claude Code can leave a recorder (`rec`) running (anthropics/claude-code#110732). On the A9 it
  kept the sound: PulseAudio in Termux gave it to that one client, and every new recording got silence (measured: the old `rec` wrote
  98 KB in 3 s, the new one 4 bytes). `ptt start` in hold mode now ends such a recorder before its first key, when it runs below the pane
  process of the target window (a recording in another session stays, without the window nothing is ended) and ptt sent its last key at
  least 3 s before (a hold recording lives only while keys come, so a quick stop and start leaves the recording that is still ending).
  Tap mode leaves recorders alone (a recording started by hand may run there). Tests: `tests/test_ptt.sh`,
  which now looks for recorders only in its own `PTT_PROC`, so it can never end a real recording.
* **The apt upgrade at the session start no longer hangs until its timeout.** `rootbridge-apt` runs in the tmux terminal, and
  `timeout` starts `apt-get` in a background process group. When packages were really upgraded, `apt-get` reset the terminal after
  dpkg, got `SIGTTOU` and stopped: the log ended with `Setting up libc-bin`, dpkg was done, and the start waited the whole
  `APT_TIMEOUT` (1800 s on a new install). `apt-get` now reads from `/dev/null`. Reproduced in the guest in tmux: 120 s and exit 124
  before, 12 s and exit 0 after. Tests: `tests/test_apt_upgrade.sh`.
* **`ptt` is reliable on the phone and follows Claude Code.** Claude Code takes a held key for released when no key event comes for 200 ms
  (`useVoice`: release timer), and the old repeater started `tmux`, `cat` in a subshell and `sleep` in every round: gaps of up to 220 ms, mean 160 to
  180 ms at an interval of 50 ms, which showed as "listening" flickering on and off. A round now starts only `tmux` (token read with `read`,
  pause with `read -t` on a fifo): mean 125 ms, longest 190 ms (measured with a stub `tmux` in the guest, where processes cost more than in Termux). `PTT_MODE=auto` is the
  new default: `ptt` reads `voice.mode` from the Claude Code settings of the guest and follows it, so a repeater can no longer meet a program in tap
  mode (every press toggles there). `ptt toggle` in tap mode presses once every time; Claude Code knows whether it records. An explicit `PTT_MODE=hold`
  or `tap` still wins. The repeats of `hold` begin `PTT_WARMUP` ms (default 1200, at most 1500) after the first key: Claude Code starts its recorder with
  that key (the checks of `sox` and `rec` block it for half a second on the phone) and arms its 200 ms release timer only with the second key (it waits
  2 s for that). A second key right after the first ran the timer into the stall and ended the recording over and over (22 starts instead of 3 in
  three runs of 5 s, measured with a second Claude Code in the guest at a steady 100 ms), which showed as "listening" flickering at the start. The repeater sends all keys through one `tmux -C` control client (no process per key; a
  process per key took up to 220 ms under proot) and watches the SoX recorder that Claude Code starts (`rec ... --buffer 1024 -t raw`): when it
  ends (or none starts), the repeater stops instead of starting a new recording. Measured with a fresh Claude Code in a guest tmux: 5 of 5
  recordings (the first one cold), 3 of 3 with a forced stall of 0.5 s, no recorder left behind. Tests: `tests/test_ptt.sh`.

### Changed
* **The guest is about 2.7 GB smaller.** Claude Code and Codex keep every version they downloaded (350 to 470 MB each);
  `rootbridge-update` now deletes the old ones at every start and keeps the version in use and the newest other one. Under
  proot the hard links of `rust-coreutils` were unpacked as about 115 copies of one 10 MB program (1.2 GB); the guest
  installer turns every name GNU coreutils has as well into a link to the GNU program (uutils refuses links to its own
  multicall program). Measured on the Hisense A9: 1.4 GB Codex, 1.05 GB Claude Code, 1.2 GB uutils. Tests: `tests/test_guest_slim.sh`.
* **`rootbridge voice assistant [on|off|status]`** sets, removes or shows "Termux push to talk" as Android's digital assistant (long press
  on Home; root, `cmd role`). "Force stop" of Termux in the app info drops the role (seen on the A9), and the long press then does nothing;
  this brings it back in one command. `status` reads `voice_interaction_service`, the service the long press starts (`cmd role
  get-role-holders` is missing on Android 11); reading needs root as well, so `rootbridge status` does not show it. Tests: `tests/test_voice.sh`.
* **ShellCheck in the guest.** `setup-guest.sh` installs `shellcheck` (`apt`) with or without Claude Code and Codex, so the agents can
  check their shell scripts the way the CI of this repository does; `install.sh` runs the guest setup again when it is missing.
  Tests: `tests/test_setup.sh` (A2e and the package lists).
* **The Codex pre-commit review runs with `xhigh` and the newest Sol model again.** `CODEX_PRECOMMIT_EFFORT` defaults to `xhigh`
  (was `high`), and the hook always passes `--model`: `CODEX_PRECOMMIT_MODEL`, or else the Sol model (`gpt-<version>-sol`) with the
  highest version that is listed and supports the effort, read from Codex' own model list (`$CODEX_HOME/models_cache.json`,
  refreshed by Codex), or else `gpt-6.1-sol`. Measured with `gpt-6.1-sol` and `xhigh`: median 146 s, at most 847 s, inside the
  budget of 1500 s. Tests: `tests/test_codex_precommit*.py`.
* **`APT_TIMEOUT` is 600 s again (was 1800 s).** The longer limit did not help: when dpkg hangs under proot (seen after
  `Setting up libc-bin`), it hangs past 1800 s as well and only delays the start by half an hour. The installer sets the former default
  `APT_TIMEOUT=1800` back to 600; other values stay. Tests: `tests/test_apt_upgrade.sh`.

## 2.1.0-dev (in release set set-20261116-20)

The Termux daemon asks you itself, in an Android dialog, for every root request (Claude Code and Codex), and the guest is cut off from Termux.

### Changed
* **Code quality guidelines for the agents** (`install.sh --guidelines`, on by default, `--no-guidelines` removes them; stored as
  `GUIDELINES`): a marked block (`<!-- >>> termux-rootbridge >>> -->`, text from `guest/templates/`) in the guest's
  `~/.claude/CLAUDE.md` (with Claude Code) and `~/.codex/AGENTS.md` (with Codex). Your own text in those files stays, a second
  run changes nothing, uninstall removes only the block. Tests: section 1 of `tests/test_codex.sh`.
* **Termux decides about Android root (Claude Code and Codex).** The daemon shows an Android dialog (`termux-dialog`, package
  `termux-api` and the Termux:API app) for every `androidsu` request, with the command and the agent that asked (read from
  the process tree); the answer is the output of the dialog, so the guest cannot approve anything. No answer within
  `ASK_TIMEOUT` (120 s, Termux config), a missing or failing dialog and a command over 4000 characters are refused; one
  dialog at a time. A dismissed dialog (a tap outside, the keyboard, another app) shows again until the deadline, and a Yes
  within `RB_ASK_MIN_MS` (1 s) of its appearing is asked again. The dialog is asked through the `termux-api` client with extras
  that the Termux:API of this repository understands: buttons in the language of the phone (`getprop`; Ja/Nein, Sí/No, else
  Yes/No), a title that counts down and a dialog that only a tap on a button answers (`api/`: `input_yes`, `input_no`,
  `input_timeout`, `input_timeout_text`, `input_modal`). Other Termux:API builds ignore them (English buttons, the deadline in
  the text). The agent is recognised by its process name (`comm`), not by `/proc/<pid>/exe`, which is no program under proot. The tickets are gone (`TICKET_TTL`, `tickets/`, `ROOTBRIDGE_TICKET`, the confirmation of `androidsu` on a
  terminal, `TTY_CONFIRM`), and with them the PreToolUse guards of the guest: `android-root-guard.py` and the Codex variant
  are removed, the installers delete them and the old ask rules of the managed settings. Audit decisions are `ALLOW`,
  `DENY-USER`, `ASK-TIMEOUT`, `ASK-FAIL`, `STALE`.
* **A refusal reaches the agent.** The daemon writes a note (`~/.rootbridge/events/<agent pid>-<ns>`); the new hook
  `rootbridge-hook.py` (PostToolUse and UserPromptSubmit) hands it to the agent as `additionalContext`: the user said no, no
  workarounds. Registered in the managed settings of Claude Code and, for Codex, as a managed hook in
  `/etc/codex/requirements.toml` (needs no `/hooks` review; one of your own stays untouched). `merge_managed` now removes the
  entries of earlier versions in every event.
* **The guest is cut off from Termux.** Agent sessions and shells (`rootbridge attach`, `shell`, `login`, `codex-login`, theme
  restart) open with `proot-distro login --isolated --bind ~/.rootbridge` (plus the shared storage `/sdcard` and the PulseAudio cookie with voice): no Termux
  home, `usr`, daemon or `su` wrapper in the guest. `GUEST_ISOLATE=off` (Termux config) restores the old behaviour. The
  hooks use the guest's own `python3` (`setup-guest.sh` installs it when only the python of Termux was there). The installer
  logins stay unisolated. `install.sh` also checks `termux-dialog`.
* **Codex without its own sandbox** (`install.sh --codex-bypass`, on by default, `--no-codex-bypass` turns it off; stored as
  `CODEX_BYPASS`). Under proot Codex' bubblewrap sandbox fails on every command (`unsupported host mount`), so the installer
  sets `CODEX_ARGS="--dangerously-bypass-approvals-and-sandbox"` (other `CODEX_ARGS` stay). Android root stays behind the
  dialog. Tests: section 1 of `tests/test_codex.sh`.
* **Push to talk without a special key** (the Termux app of this repository, `app/`): "Termux push to talk" runs `ptt toggle` and is offered as the
  digital assistant (a long press on Home) and as a launcher icon (also a home-screen button, and for settings that assign an app to a key). One
  event toggles, so it fits any button. The Hisense A9 does not list the assistant in its settings: set it with root (`cmd role add-role-holder
  --user 0 android.app.role.ASSISTANT com.termux`, see the README). The accessibility settings of the A9 offer only fixed actions for the side key,
  no app: `--sidekey` (root) stays for hold-to-record there.
* **The guest installer counts only what the guest has itself.** `setup-guest.sh` looks for `python3`, `curl`, `git`, `node` and `rec` as
  programs of the guest, not as Termux programs on the PATH (an isolated session does not see those).

## 2.0.0-dev (unreleased)

Rewrite. The tmux popup and the second Termux window are gone; confirmation happens inside Claude Code.

### Changed
* The guest scripts (`androidsu`, `rootbridge-claude`, `rootbridge-codex`, `rootbridge-update`, `rootbridge-apt`,
  `rootbridge-open`) share one library, `/usr/local/lib/termux-rootbridge/rootbridge-guest-lib.sh` (config reader,
  update intervals, session start and end), instead of a copy of each helper per script. `install.sh` installs it with
  the scripts; a script that cannot find it stops with a message (run `install.sh` again). The installers edit their marked
  blocks with one helper, `guest/lib/rbfile.py`, instead of five copies of the same code.
* The Codex pre-commit review hook is hardened and tunable per device. Every `git` call has a time limit and a size cap
  (a hanging `git` or an oversized diff blocks, never passes), the time budget counts from the start of the hook, the
  log is private (0600), rotated and free of command arguments, and what goes to Claude is cleaned of escape sequences and
  control characters, capped and marked as foreign text. The default effort is now `high` (was `xhigh`), the budget 1500 s
  and the hook timeout in the managed settings 1560 s (was 900 s). Measured with `gpt-6.1-sol`: with `xhigh` a review took
  up to 847 s from the start of the hook (over the old 840 s budget, so the verdict was lost); `high` used about a quarter
  of the reasoning tokens (mean 540 against 2394) and finished in 38-117 s. `CODEX_PRECOMMIT_TIMEOUT_S`,
  `CODEX_PRECOMMIT_ATTEMPTS`, `CODEX_PRECOMMIT_GIT_TIMEOUT_S` and `CODEX_PRECOMMIT_EFFORT` set them. The command parser
  now skips heredoc bodies inside `$( … )`: a single apostrophe in a commit message written as
  `git commit -m "$(cat <<'EOF' … EOF)"` used to end in a parse error, and the text-search fallback then reviewed the
  directory Claude Code was started in instead of the repository of the commit. Tests:
  `tests/test_codex_precommit_hardening.py`.
* A plain `install.sh` rerun now includes Codex again after an earlier `--no-codex`, restoring its CLI setup, Termux
  shortcut, widget and the Claude Code review hook. `--no-codex` applies to the current run; `TOOL_CODEX` still records
  that run's choice for the launchers. Claude's stored choice stays unchanged.
* Setup no longer runs `claude plugin marketplace add` or `claude plugin install`. It installs the hooks and declares
  `codex@openai-codex` and its HTTPS marketplace in managed settings, so Claude Code fetches the plugin at startup.
  Other plugin entries survive reinstall, tool opt-out and uninstall. Codex now gets the distribution's `bubblewrap`
  package (`bwrap`), including when rerunning the installer on an existing installation without it.
* Termux shell shortcuts now match their names: `ubuntu` opens a plain Ubuntu shell (`rootbridge shell`),
  `claude` opens the Claude Code session (`rootbridge attach claude`), and `codex` opens the Codex session
  (`rootbridge attach codex`). `claude -n` / `claude --new` starts a separate Claude conversation. Running the
  installer again replaces the old `ubuntu` alias; reload `~/.bashrc` or open a new Termux window afterwards.
* **Renamed `termux-root-bridge` to `termux-rootbridge`** (the command was already `rootbridge`): `/etc/termux-rootbridge.conf`,
  `/usr/local/lib/termux-rootbridge/`, `/var/lib/termux-rootbridge/`, `/var/log/termux-rootbridge-apt.log` in the guest,
  `~/.config/termux-rootbridge/config` and `$PREFIX/lib/termux-rootbridge/` in Termux, and the markers
  `# >>> termux-rootbridge >>>` in `~/.bashrc` and `~/.tmux.conf`. **There is no migration:** an installation under the
  old name is not found by the new installer. Remove it first (or set the device up fresh) and run `install.sh` again;
  keep `~/.rootbridge` (audit log, backups) and copy your old config over by hand if you changed it.
* New widget icon: `termux/shortcuts/icons/widget.png` (192x192, one icon for the **Claude** and the **Ubuntu** widget)
  replaces the neutral `>_` icons. `install.sh` installs it where no icon exists and in place of an icon that is exactly a
  default icon of an earlier version (kept as `termux/shortcuts/icons/legacy/{claude,ubuntu}.png` for this comparison; also
  under the earlier names "Claude >_" / "Ubuntu >_"); an icon you chose stays. `uninstall.sh` removes the new and the old
  default icons only. `tools/make-shortcut-icons.py` is gone (the legacy PNGs are fixed files now).
  `tests/test_widgets.sh` has 68 checks.
* Colours follow the phone, built into the app: the E-Paper Termux build (`epaper-dev/termux`, release `set-20261107-6`
  and later) has a light and a dark scheme built in and follows the phone's light/dark mode, so `install.sh` writes **no
  colour file** any more and `termux/colors-light.properties` is gone. Colour files that earlier versions installed
  (`colors.properties` with the light palette, `colors-light.properties`) are removed when they are still exactly as
  installed (SHA-256), a changed file stays with a note. `--no-colors` leaves colour files and the Claude Code theme alone.
  The Claude Code theme is now `auto` (it asks the terminal for its background colour) instead of `light-ansi`;
  `install-guest.sh --theme` accepts `auto`. Other Termux builds have no built-in light scheme.
  `tests/test_colors_theme.sh` now has 109 checks.
* E-Paper Termux build: the grey that Claude Code's ANSI themes use behind your messages (`userMessageBackground`) is
  a background shade now, `color7` #E4E4E4 in the light scheme and `color8` #404040 in the dark one: with "High contrast
  text" the text on it is solid black/white without a visible outline.
* tmux status line in the terminal colours (`status-style default`, active window bold, `termux/tmux.conf.snippet`)
  instead of black on green, which was hard to read on E-Ink in both modes.
* **Auto epaper** now uses the ANSI base (`light-ansi` / `dark-ansi`), i.e. the 16 colours of the Termux scheme: the
  E-Paper Termux build keeps them clear of the threshold of Android's "High contrast text" (on by default on many
  E-Ink phones), which drew the grey of the RGB themes as hollow letters. A theme file exactly as the previous version
  created it (`light-daltonized` / `dark-daltonized`) moves to the ANSI base, light or dark stays; a changed file stays.
  `tests/test_colors_theme.sh` has 118 checks.
* Claude Code theme **Auto epaper** (`custom:epaper`, new default instead of `auto`): `install-guest.sh --theme
  custom:epaper` creates `~/.claude/themes/epaper.json` with base `light-daltonized` (colour-blind friendly, easier to read
  on E-Ink) if it is missing. Claude Code's `auto` only picks `light`/`dark`, so the tmux hooks `client-light-theme` /
  `client-dark-theme` (`termux/tmux.conf.snippet`) run the new `rootbridge theme light|dark`, which switches only the
  light/dark part of the base (`-daltonized`, `-ansi` stay). Needs the E-Paper Termux build that reports light/dark
  (DECSET 2031, `CSI ? 996 n`). A running Claude Code session switches its colours live (confirmed on the device);
  `THEME_RESTART=on` in `~/.config/termux-rootbridge/config` is a fallback that restarts it
  (`rootbridge-claude --continue`), `THEME_FOLLOW=off` stops the switching. New `tests/test_theme_follow.sh` (25 checks), `tests/test_colors_theme.sh` has 114 checks.
* The apt upgrade and `claude update` at the session start now run at most once every **6 hours** (before: once per
  24 h). `APT_UPGRADE` and `CLAUDE_UPDATE` take `6h` (new default), any `<N>h` (1-999 hours), `daily` (= 24 h, as before),
  `always` or `off`; `install.sh --apt-upgrade` and `--claude-update` accept the same values. A value already in
  `/etc/termux-rootbridge.conf` stays, so switch an older `daily` once: `bash install.sh --apt-upgrade 6h --claude-update 6h`.
  npm is not part of this: `apt-get upgrade` covers everything installed with `apt` (`nodejs`/`npm` too, if added), global
  `npm -g` packages are not updated, and Claude Code is a native binary that `claude update` replaces.
* The Remote Control name defaults to `android`: a plain `install.sh` (no `--remote-name`) now writes
  `CLAUDE_ARGS="--remote-control android --continue"` into the guest config, so Remote Control is on at
  every start and the session is named. The guest installer also sets `remoteControlAtStartup: true` in
  `~/.claude/settings.json` (only if not set yet). `--remote-name NAME` still picks another name and is remembered.
  There is deliberately no `--name`: the Remote Control session is reused across restarts and `/clear` and keeps its
  title (also one set with `/rename`), while `--name` would show the name in the frame of the input field as well.
* `--autonomous yes` (the default) now also makes bypass mode the **start mode**: the installer sets
  `permissions.defaultMode` to `bypassPermissions` in the guest's `settings.json`, but only if no default mode is set yet
  (before, a fresh installation started in the normal mode and bypass was only selectable with Shift+Tab). Every
  Android-root command still asks. `--autonomous no` leaves it alone.
* New default model `opusplan` in the guest's `settings.json`, only if no model is set yet. New option
  `--model NAME|none`: writes the given model, `none` leaves the model alone.
* The guest installer **creates the working directory**: `WORKDIR` (default now `/root/work`, before `/root/workspace`).
  It was never created, so `rootbridge-claude` fell back to `/root` on a fresh installation. A `WORKDIR` already in
  `/etc/termux-rootbridge.conf` stays and is created; an unsafe one (`..`) falls back to `/root/work`.
  The old default `WORKDIR=/root/workspace` (guest conf and Termux config) is moved to `/root/work` when the folder
  `/root/workspace` does not exist (it never was created, so nobody uses it); an existing folder keeps its setting.
* All `settings.json` changes of one installer run are written in **one** go (`settings_queue` / `settings_apply` instead of
  one write per key): one backup at most, no intermediate versions, one warning for a broken file.
  `tests/test_autonomous.sh` (58 checks) covers the start mode, model, working directory and the pass-through in `install.sh`.
* `--autonomous` now defaults to `yes` (before: `ask`, which meant `no` without a terminal): the installer sets
  `skipDangerousModePermissionPrompt`, so Claude Code shows no warning dialog when you switch to bypass mode. Every
  Android-root command still asks. `no` leaves the setting alone, `ask` asks on a terminal; other values are rejected.
  `tests/test_autonomous.sh`.

### Added
* **Voice dictation and the side key in the installer** (`/voice` of Claude Code on a phone): `install.sh` now sets up everything that was
  device work before. **On by default, `--no-voice` leaves it out** (stored as `VOICE`): `sox` in the guest, PulseAudio in Termux
  (`~/.config/pulse/default.pa` from `termux/pulse/default.pa`: Termux' own file plus `module-native-protocol-tcp` listening on `127.0.0.1` only and
  admitting a client only with its cookie (no `auth-anonymous`, no `auth-ip-acl`: both let a client in without it) (the guest gets `PULSE_COOKIE`: `rootbridge-claude` and the `.bashrc` block), the
  microphone source `module-sles-source` and 200 % gain; a `default.pa` of your own stays, ours is replaced with a backup), started by
  `rootbridge start|attach`; in the guest `~/.claude/keybindings.json` (`meta+k` = `voice:pushToTalk`) and `"voice": {"enabled": true,
  "mode": "hold"}` in `~/.claude/settings.json`, each only where you have not decided yet. **Android's microphone permission** for Termux
  (`pm grant com.termux.api ... RECORD_AUDIO`, then `com.termux` as a fallback; root; the Termux apps share a user id and only Termux:API declares it) is asked for by the installer **only on a terminal** and only when the microphone does not work yet;
  `rootbridge voice grant|start|stop|status` do the steps by hand. **`--sidekey`** (off by default, stored as `SIDEKEY`) installs
  `sidekey-ptt`, the side key of the Hisense A9 as push to talk (a root `cat` on `/dev/input/event2`, `--no-sidekey` removes it); a bridge until
  the E-Ink app does it itself. Without Claude Code there is no voice part. `tests/test_voice.sh` has 122 checks.
* **`ptt`, push to talk for a program in a tmux window** (Termux, no root): `ptt start` / `stop` / `toggle` / `status`. It was made for
  Claude Code's `/voice` on a phone with an on-screen keyboard (no key can be held): bind `voice:pushToTalk` to `meta+k` in
  `~/.claude/keybindings.json`, set `/voice hold`, and something that calls `ptt start` on press and `ptt stop` on release
  (a side key, a widget) does the rest. In `hold` mode (default) `ptt start` repeats the key (`PTT_INTERVAL`, default 50 ms) until
  `ptt stop`, like a key held down; `tap` mode presses it once for each. Settings in the config (read as data): `PTT_TARGET`
  (default `<SESSION>:claude`), `PTT_KEY` (default `M-k`), `PTT_MODE`, `PTT_INTERVAL`, `PTT_MAX`. `tests/test_ptt.sh` has 39 checks.
* **Codex next to Claude Code**, on by default: `install.sh` installs `git`, `bubblewrap` and `nodejs` (`apt`) and Codex
  (the official standalone installer, non-interactive), each only when missing. The hooks and declaration of
  `codex@openai-codex` let Claude Code fetch its plugin at startup. `--no-codex` leaves it out, `--no-claude` gives a Codex-only installation (no Claude Code, managed
  settings, hooks, plugin or `claude()` function; at least one tool stays), `--claude` / `--codex` turn a tool on again. The
  current choice is stored in the Termux config (`TOOL_CLAUDE` / `TOOL_CODEX`) and in the guest config for the launchers.
  Codex is included on every `install.sh` run unless `--no-codex` is given again; Claude keeps its stored choice.
  `setup-guest.sh` takes `--claude yes|no` and `--codex yes|no`; `install-guest.sh` the same plus `--codex-update`.
* **Widget "Codex"** and `rootbridge attach codex`: the Codex window (`rootbridge-codex`) is a second window of the same tmux
  session; `rootbridge start [--no-attach] [claude|codex]` opens the session with either one (Codex on an installation
  without Claude Code). Codex starts with its own defaults, not in a bypass mode; `CODEX_ARGS` (guest config) adds options.
* **`rootbridge-update`** (guest): `claude update`, `codex update` and the plugin update at the start of **either**
  window, so both tools are current whichever one you start (they review each other). `CODEX_UPDATE=6h|<N>h|daily|always|off`
  (`install.sh --codex-update M` / `--no-codex-update`, stored in the Termux config) works like `CLAUDE_UPDATE`, with its own
  stamps; the steps run one at a time (`flock`) when both sessions start at once. `update_claude()` moved here from
  `rootbridge-claude`. `nodejs` and `git` are covered by `rootbridge-apt`.
* **Codex pre-commit review**: a PreToolUse hook in the managed settings (`guest/claude/codex-precommit-review.py`) lets Codex
  review every `git commit` of Claude Code. `ALLOW` as the first line lets it through, `BLOCK` or an unclear answer stops it and
  hands the findings to Claude. A strict loop: a diff that got a `BLOCK` is never waved through, only a changed diff that Codex
  approves is (and remembered). Fail closed (`onFailure: "block"`, timeout 900 s): without Codex login, plugin or `node`, or
  when Codex fails, the commit is blocked. Emergency switch for the user only: `rootbridge codex-off` / `codex-on`
  (`CODEX_PRECOMMIT=off` in the guest config, handed to Claude Code by `rootbridge-claude`) or `CODEX_PRECOMMIT=off` in the
  environment. `~/.claude/codex-precommit` (the approved diffs) is a protected path of the guard.
  The command is taken apart like a shell: a `git commit` that is run counts (also after `cd`, `git -C`, `sudo` / `env`, in
  `bash -c '…'` and `$(…)`), text in quotes and heredocs does not; a command it cannot take apart falls back to a text
  search. The plugin directory is chosen by version number (`1.0.10` after `1.0.9`). The review also covers binary changes (`git diff --binary`) and, when the same command runs
  `git add`, the untracked files it can bring in (listed to Codex, their content is part of the approval hash); a
  failing `git` blocks the commit. Codex blocks only for high severity; smaller findings come as notes after `ALLOW`.
  `tests/test_codex_precommit.py` pins the loop and the detection down with a stub `node`.
* `rootbridge codex-login [--device-auth]` (`codex login` with the browser hand-off), Codex lines in `rootbridge status`
  (program, login, plugin, hook; read from the files, nothing is started).
* New widget logo: `termux/shortcuts/icons/logo.png` (1024x1024 original) and `widget.png` (192x192, made from it with
  `tools/make-widget-icon.py`, standard library only). The coloured icon of the previous version moved to
  `icons/legacy/widget-colour.png`, so an installation that still has it gets the new one. The README headers use `logo.png`.
  Tests: `tests/test_codex.sh`, `tests/test_codex_precommit.py`, and the Codex cases of `test_setup.sh` and `test_widgets.sh`.
* Automatic setup in `install.sh`: what is missing gets installed first, without a question and without an option: the
  Termux packages (`pkg install -y`, only the missing ones), the Ubuntu guest (`proot-distro install`), and, through the new
  `guest/setup-guest.sh`, `python3` / `curl` / certificates in the guest (`apt-get`) and Claude Code (official installer).
  The guest is looked at from outside first, so a complete guest is not even entered for it. Idempotent, stops with a hint on every
  failure (run `bash install.sh` again). `--no-setup` only checks and tells you what is missing (the old behaviour;
  `--no-deps-check` skips the package part, `--no-guest` the guest part); `--setup` of the first draft is still
  accepted. The guest `~/.bashrc` block now puts `~/.local/bin` on the PATH. `tests/test_setup.sh` (87 checks, stubbed
  pkg / proot-distro / apt-get / curl on a PATH made of symlinks, so the result does not depend on the machine; mutation
  probes fail as expected); the install tests that run the guest part pass `--no-setup`.
* Termux extra keys row: `install.sh` sets it in `~/.termux/termux.properties` (marked block, backup first, reload only
  on a change, mode 600; `termux/extra-keys.snippet`). Two rows of six: `ESC` `CTRL` `S-TAB` `BKSP` `↑` `ENTER` and `KEYBOARD`
  `/` `TAB` `←` `↓` `→`. S-TAB sends Shift+Tab (a phone keyboard has none, Claude Code switches its permission mode with
  it), TAB completes slash commands and `@` files; KEYBOARD shows/hides the soft keyboard (ENTER and the arrows keep working without it); swipe up
  on `←` for HOME and on `→` for END. An `extra-keys` line of the user's own is never replaced (single or
  multi line). `--no-extra-keys`, removed by `uninstall.sh`. `backup()` no longer keeps empty files.
  `tests/test_extra_keys.sh` (90 checks, own parser for the layout, mutation probes fail as expected);
  the other install tests pass `--no-extra-keys` so they never count or trigger a reload.
* MIT `LICENSE`, linked from the READMEs (before: "not chosen yet").
* `README.es.md` rewritten for v2 (the version on GitHub still described the v1 popup); the three READMEs link to each other.
* `android-root-guard.py` — PreToolUse hook: confirmation for every Android-root execution, tickets bound to
  `sha256(<cmd>)`, tamper protection, fail-closed. 43 tests.
* `rootbridge-daemon` — headless, ticket-only, long commands (`ack` + unlimited wait for the result), URL opener.
  49 checks incl. an end-to-end run hook → `androidsu` → daemon.
* `auth-url-hook.py` — PostToolUse hook that opens/copies login links of `mcp__*__authenticate` results.
  19 tests.
* `rootbridge-open` as `BROWSER` / `xdg-open` in the guest; tmux clipboard settings for Claude Code's `c` key.
* `rootbridge` control program, session start via alias `ubuntu`, `rootbridge attach` or the widgets (`claude update` → Claude Code), Termux:Widget shortcuts,
  optional Termux:Boot script.
* Idempotent installers/uninstaller with change-only backups and a staging root; migration of the v1 bridge.
* `tests/headless-proof.sh` — run yourself to prove that the hook's `ask` holds in bypass-permissions mode.
* Guest `CLAUDE_ARGS` (`/etc/termux-rootbridge.conf`): the `claude()` function takes a `--remote-control <name>` from
  it, so manual starts show up under the same name as the autostart. `tests/test_claude_wrapper.sh` (22 checks, stubbed
  `claude`, staging root).

* `install.sh --remote-name NAME` (and `install-guest.sh --remote-name`): the Remote Control name is stored in the Termux
  config (`REMOTE_NAME`), reused by every later install (fresh guest, after `uninstall.sh`) and written to the guest
  `CLAUDE_ARGS` (`--remote-control NAME`, other arguments stay, a new line also gets `--continue`).
  `tests/test_remote_name.sh` (51 checks, stubbed `proot-distro`, fake HOME/PREFIX).

* Light colour scheme: `install.sh` writes `~/.termux/colors.properties` (`termux/colors.properties`; the previous file
  is kept as `*.bak-<timestamp>`, a changed file triggers `termux-reload-settings` at once). The `~/.bashrc` block runs
  `termux-reload-settings` in every new interactive Termux shell (not inside tmux), and the Termux:Widget shortcuts run
  it before they attach, so the colours are loaded before `claude update`. `install.sh --no-colors` skips the colours
  and the theme.
* Ordinary Termux windows are plain shells: the `~/.bashrc` block no longer runs `rootbridge start` (it started or
  attached to the Claude Code session in every window, and once the session ran there was no countdown to escape).
  Claude Code starts via the widget "Claude", alias `ubuntu`, `rootbridge attach` or, after a reboot, Termux:Boot
  (`rootbridge start --no-attach`). Re-running `install.sh` removes the old autostart from `~/.bashrc`;
  `ROOTBRIDGE_NO_AUTOSTART` is gone. `tests/test_colors_theme.sh` covers the block (reload only, nothing in tmux,
  migration of the old block).
* Widgets renamed to **"Claude"** and **"Ubuntu"** (before: "Claude Code" / "Ubuntu Shell"; briefly "Claude >_" / "Ubuntu >_",
  which the widget list cut off), now with icons.
  The repo files are `termux/shortcuts/claude` and `ubuntu` (a `>` in a file name breaks checkouts on Windows); `install.sh`
  installs them as `~/.shortcuts/Claude` / `Ubuntu`. Default icons `termux/shortcuts/icons/{claude,ubuntu}.png`:
  a neutral dark rounded square with a coloured `>_`, no logos, generated by `tools/make-shortcut-icons.py` (pure Python).
  An existing icon is never replaced; icons of ALL earlier names are carried over to the new ones, the old scripts (only if they
  contain `rootbridge`) are moved to `~/.rootbridge/backups`. The widgets are created even without a `~/.shortcuts` folder;
  `install.sh --no-widgets` skips them. Backups of files in `~/.shortcuts` and `~/.termux/boot` now go to
  `~/.rootbridge/backups` instead of `*.bak-*` next to the original — Termux:Widget lists EVERY file in `~/.shortcuts` (the
  backups showed up as widgets) and Termux:Boot runs EVERY file in `~/.termux/boot`. `uninstall.sh` removes our scripts under every
  name ("Claude" is generic: a script that does not call `rootbridge` stays) and only the default icons. `tests/test_widgets.sh` (62 checks; `rootbridge`/`tmux`/`pkill` stubs: `uninstall.sh` calls
  `rootbridge stop`).
* `rootbridge shell` (widget "Ubuntu") is a plain guest shell: it only starts the daemon (for `androidsu`) and runs
  `proot-distro login` in the current terminal. It used to call `session_create`, which started the Claude Code window
  (`rootbridge-claude`: apt, `claude update`, Claude Code) in the background and put the shell in front of it, so leaving the
  shell with `exit` dropped you into Claude Code. `tests/test_rootbridge_shell.sh` (19 checks, stub daemon/`tmux`/
  `proot-distro`): no tmux call, no `rootbridge-claude`, `attach` still creates the session.
* Claude Code theme: `install.sh` passes `--theme light-ansi` to `install-guest.sh`, which sets `"theme": "light-ansi"` in
  `~/.claude/settings.json` (the ANSI variant uses the 16 colours of `colors.properties`; the RGB theme `light` was hard to
  read in Termux) (new `settings_set` helper: other keys stay, nothing is written or backed up when the value
  is already there, a file that is not valid JSON is left alone). `install-guest.sh --theme NAME` accepts `dark`, `light`,
  `light-daltonized`, `dark-daltonized`, `light-ansi`, `dark-ansi`. `tests/test_colors_theme.sh` (92 checks, stubbed
  `proot-distro`, `termux-reload-settings` and `rootbridge`).

* Package updates in the guest: new `guest/bin/rootbridge-apt` (installed to `/usr/local/bin`), called by
  `rootbridge-claude` before `claude update`. It runs `apt-get update` + `apt-get -y upgrade` at the start of the session,
  **at most once per 24 h after a success** (`APT_UPGRADE=daily`, the default; `always` = every start, `off` = never).
  Safeguards for proot-distro/Ubuntu 26.04: `-o DPkg::Path` includes `/usr/local/bin` (the uutils coreutils need the
  GNU-named symlinks there, apt's default path lacks it), non-interactive with `--force-confold`/`--force-confdef`, short
  network timeouts, 120 s for the update and `APT_TIMEOUT` (default 600 s) for the upgrade, the coreutils packages
  (`APT_HOLD`, default `rust-coreutils gnu-coreutils coreutils-from-uutils coreutils`) are held back because upgrading the
  multicall binary breaks the guest, a failure, a timeout or a missing network never stops the start and leaves no
  success stamp (so the next start tries again), `dpkg --audit` is checked afterwards. Log:
  `/var/log/termux-rootbridge-apt.log` (cut at 256 KiB): the apt output plus the result lines (`apt: fertig.`, held
  packages, errors) and a closing line `=== <time> Ende: ok|update-fehlgeschlagen|upgrade-fehlgeschlagen|dpkg-audit-warnung`
  per run — a run that has a header but no `Ende:` line was interrupted (killed, reboot). On by default; `install.sh --no-apt-upgrade` (or
  `--apt-upgrade daily|always|off`) turns it off or changes it, the choice is stored in the Termux config
  (`APT_UPGRADE`) and reused by every later install, like `REMOTE_NAME`. `install-guest.sh --apt-upgrade MODE` sets
  `APT_UPGRADE` in `/etc/termux-rootbridge.conf` (an existing value stays without the option).
  `tests/test_apt_upgrade.sh` (143 checks; stub `apt-get`/`apt-mark`/`dpkg`/`dpkg-query`/`timeout`/`proot-distro`, real
  apt is never started).

* `claude update` at the session start runs at most once a day, like the apt upgrade: guest key `CLAUDE_UPDATE`
  (`daily` default, `always`, `off`), stamp `/var/lib/termux-rootbridge/claude-update-last-success` written only after a
  successful update (a failed or aborted one leaves none, the start goes on and the next start tries again).
  `install.sh --claude-update MODE` / `--no-claude-update` are stored in the Termux config (`CLAUDE_UPDATE`) and reused by
  every later install, also with a fresh guest; the guest installer takes `--claude-update MODE`. A value already in the
  guest config is kept. `tests/test_claude_update.sh` (125 checks, stubbed `claude` / `proot-distro`, the real
  `rootbridge-claude` is never run).
* The session ends with Claude Code: after `/exit` (exit code 0) or Ctrl+C (130) `rootbridge-claude` exits instead of
  starting `exec bash -l`, so the tmux window and session close, `rootbridge attach` returns and the Termux window of the
  "Claude" widget closes. Any other exit code (crash, kill) still opens the guest shell with a note naming the code, and
  so does a missing `claude` binary. New `after_claude()`; `tests/test_session_exit.sh` (28 checks, stub `claude` and stub
  `bash`, mutation probes fail as expected).

### Fixed
* The pre-commit review blocks commit commands with unquoted parentheses instead of using a directory changed
  inside a subshell to review an unrelated repository. Run the commit separately when this happens.
* If `apt-mark hold` fails for a protected package, the automatic upgrade is skipped and no success stamp is
  written. The next session retries the hold before upgrading.
* `tests/test_nofile_limit.sh` aborted in a session that runs with the lowered limit (a hard limit cannot be raised again).
  It now starts from `min(hard limit, 8192)`; lowering to 2048 is only observable above that (CI), everything else is.
* Every hook and tool call took 4-9 s: Claude Code closes every file descriptor up to `RLIMIT_NOFILE` after each fork,
  and under proot each `close()` is a trapped syscall (~80 us), so Android's limit of 32768 cost 2.5-4 s per started
  process (the guard itself needs 0.2 s; even an empty `true` hook took 4-8 s). `rootbridge-claude` and the `claude()`
  function now start Claude Code (and `claude update`) with `ulimit -n 2048` in a subshell: hook phase 12 s → 1.2 s, a
  whole test run 45 s → 10 s. Both limits have to go down (Bun raises the soft limit back to the hard one); the limit is
  never raised and the shell afterwards keeps its own. New guest key `NOFILE_LIMIT` (default 2048, `0` = off; an existing
  value is kept). `tests/test_nofile_limit.sh` (29 checks, stubbed `command`, staging root, the real `rootbridge-claude`
  is never run). Takes effect after `install.sh` and a restart of the Claude Code session.
* Leaked daemons: every `install.sh` run deleted the lock (`~/.rootbridge/.lock`) of the RUNNING daemon (the cleanup was meant
  for v1 leftovers), so the next `rootbridge start` spawned a second daemon while the old one kept polling — five were
  running on a device. Two daemons can race for one request (the ticket is single-use, but the second one may write a
  "refused" result for a command the first one executed). Now `install.sh` removes the lock only if it has no pid or the
  pid is dead; the daemon removes the lock only while it is its own (a leftover used to delete its successor's lock), checks
  in every poll that the lock still names it, takes a vanished lock again, and stops itself when another daemon owns it.
  `tests/test_daemon_lock.sh` (22 checks, real daemon loop in a temp dir, `pkill`/`pgrep`/`tmux` stubs). Daemons that are
  already running keep the old code: stop leftovers once with `kill -9 <pid>` (not `kill`: the old cleanup would delete the
  live daemon's lock), the one named in `~/.rootbridge/.lock/pid` stays.
* `install-guest.sh --root DIR` failed when the guest home did not exist below `DIR`.
* README listed `CLAUDE_ARGS` in the Termux config, but only the guest config is used for it.

### Removed
* `root-bridge-watch.sh`, `root-bridge-confirm.sh` (tmux popup), `ubuntu-toggle.sh`, `ubuntu-switch.sh`, v1 widgets.
  They stay available in the tag `v1.0.0`.

### Verified on a device
Hisense A9, 2026-11-04: installer, colours and theme, apt upgrade, `claude update`, the file-descriptor limit, widgets,
ending the session with `/exit`, the root prompt in bypass mode (live session in `bypassPermissions`: the hook answered
`ask` for `androidsu 'id'` 0.5 s after the call, the result came 5.6 s later, i.e. after the answer in Claude Code),
a complete `/login` with the automatic `localhost` redirect (no code to paste; new token, `claude auth status` logged
in), opening the browser from the guest (`BROWSER` → `rootbridge-open` → daemon → `termux-open-url`), copying a
214-character link into the Android clipboard through the daemon (`--copy-only`, pasted back byte for byte identical)
and the `c` key in the login dialog (OSC 52 through tmux).

### Not yet verified on a device
The `tool_response` shape of MCP login tools and `updatedToolOutput` for MCP tools. `tests/headless-proof.sh` (the automated version of the bypass check, with a stub instead of `su`) has
not been run on the device yet.

## 1.0.0

Popup based bridge (`androidsu` → watcher → tmux popup with `y` + Enter → `su -c`).
