# termux-rootbridge

**Claude Code auf Android (Termux + proot-distro) – jede echte Root-Aktion wird direkt in Claude Code bestätigt, und Logins funktionieren ohne Kopierärger.**

[English](README.md) · [Español](README.es.md) · [Vergleich mit anderen Projekten](docs/COMPARISON.md) · [Login & MCP](docs/LOGIN.md) · [Sicherheit](SECURITY.md)

> **Version 3.** Die genaue Nummer zeigt `rootbridge version`. Neu: Jeder Agent kann unter einer eigenen Android-Benutzernummer laufen, [mit und ohne Root](#mit-und-ohne-root).
> Unit- und Integrationstests laufen (Guard-Hook, Login-Hook, Daemon, Installer).
> Auf einem Gerät bestätigt (Hisense A9): die Root-Rückfrage auch im Bypass-Modus, ein vollständiger Login mit
> automatischem `localhost`-Redirect, Browser-Öffnen aus dem Gast und Kopieren von Links in die Android-Zwischenablage
> (über den Daemon und mit der Taste `c` durch tmux). Noch zu prüfen: das genaue `tool_response`-Format der
> MCP-Login-Tools. Siehe [Was geprüft ist](#was-geprüft-ist).

## Welches Problem löst es?

Wer Claude Code in einem Ubuntu-Gast (proot-distro) in Termux betreibt, stößt auf drei Dinge:

1. **Echter Android-Root ist unerreichbar.** `su` in proot kollidiert mit Magisk. Ein kleiner Daemon *außerhalb*
   von proot führt `su -c` für den Gast aus, aber nur für bestätigte Befehle.
2. **Claude soll autonom arbeiten, aber nie ungefragt am System ändern.** Ein Hook macht aus jedem root-fähigen
   Befehl (`androidsu`, `adb`, `fastboot`, `su`, `magisk` ...) eine normale Rückfrage *in Claude Code* – auch im
   Bypass-Modus.
3. **Logins sind am Handy mühsam.** Der OAuth-/MCP-Link ist hunderte Zeichen lang, bricht über viele Zeilen um und
   bekommt beim Kopieren Leerzeichen. Der Link wird jetzt im Android-Browser geöffnet oder mit einer Taste sauber kopiert.

Es gibt kein zweites Terminal-Fenster und kein Popup mehr (v1 brauchte beides).

## Funktionsweise

```
Agent: Claude Code oder Codex (Ubuntu-Gast)       Termux (außerhalb proot)
───────────────────────────────────────────       ────────────────────────
Bash: androidsu 'id'
androidsu ── Anfrage (Datei in ~/.rootbridge) ─▶  rootbridge-daemon (ohne Fenster)
                                                  Android-Dialog „Android-Root: Claude Code“
                                                    ← du antwortest Ja / Nein, in Termux
                         ◀──────── Ergebnis ───   Ja → su -c 'id'      Nein → abgelehnt (Exit 99)
rootbridge-hook.py (PostToolUse, UserPromptSubmit)
  ◀── die Notiz des Daemons: „Der Nutzer hat `id` abgelehnt, keine Umgehung“
```

<p align="center"><img src="docs/images/android-root-dialog.png" width="300" alt="Der Android-Dialog: Android-Root: Claude Code, der Befehl und die Frist, mit den Tasten NO und YES"></p>

Der Dialog des Daemons für eine Anfrage: wer fragt, der Befehl, die Frist. (Die Tasten sind hier englisch: die normale Termux:API.
Die Termux:API dieses Repositorys, `api/`, zeigt sie in der Sprache des Telefons und zählt die Frist herunter.)

* **Keine Bestätigung, kein Root.** Der Daemon in Termux zeigt für jede `androidsu`-Anfrage einen Android-Dialog
  (`termux-dialog`, Paket `termux-api` und die App Termux:API) mit Befehl und anfragendem Agenten. Die Antwort ist die Ausgabe
  des Dialogs selbst, nie eine Datei, die der Gast schreiben könnte; weder Claude Code noch Codex können also etwas
  freigeben. Keine Antwort innerhalb von `ASK_TIMEOUT` (120 s), ein fehlender Dialog oder ein Befehl über 4000 Zeichen heißt: abgelehnt. Mit der Termux:API dieses Repositorys (`api/`) hat der Dialog die Tasten in der Sprache
  des Telefons (Ja/Nein, Sí/No, sonst Yes/No), einen Titel, der bis zur Frist herunterzählt und sich dann selbst schließt, nur ein
  Tippen auf eine Taste beantwortet ihn, und dazu kommt der Benachrichtigungston des Telefons (`ASK_SOUND=off` in der Termux-Konfig
  schaltet ihn ab; Lautlos gilt). Mit jeder anderen Termux:API stehen die Tasten auf Englisch, es gibt weder Countdown noch Ton, und ein
  weggewischter Dialog (oder eine Tastatur, die ihn verdeckt) erscheint neu, bis du Ja oder Nein tippst; ein Ja binnen einer Sekunde
  nach dem Erscheinen gilt als Versehen und wird neu gefragt.
* **Ablehnungen erreichen den Agenten.** Der Daemon legt eine Notiz für den anfragenden Agenten ab (`~/.rootbridge/events/`),
  und der Hook `rootbridge-hook.py` (PostToolUse und UserPromptSubmit, in den Managed Settings von Claude Code und in
  `/etc/codex/requirements.toml` für Codex) gibt sie als Kontext weiter: Du hast abgelehnt, keine Umgehung (`su`, `adb`, Bridge-Dateien).
* **Was ein Root-Befehl ändert, wird vorher gesichert.** Vor der Rückfrage liest der Daemon aus dem Befehl, welche Dateien
  sich ändern (Umleitungen, `sed -i`, `cp`, `mv`, `rm`, `chmod` …), und nennt sie im Dialog, oder warnt, dass er es nicht
  erkennen kann (ein Skript, `settings put`, `find -delete` …). Nach deinem Ja sichert er sie und führt erst dann den Befehl
  aus; scheitert die Sicherung (mehr als 50 MB, ein Fehler), läuft er nicht. Nur eine zu große Datei hinter einem Link, den der Befehl selbst anlegt, hält ihn nicht auf; die
  Antwort sagt dann, dass sie nicht gesichert ist. Die Sicherungen liegen 30 Tage in
  `/data/adb/rootbridge/backups`, das nur Android-Root liest und schreibt; `rootbridge root-restore` zeigt sie und holt eine
  zurück. Sie erfassen, was der Befehl nennt, nicht was ein Skript darin tut oder was Android anderswo speichert.
* **Der Gast ist von Termux abgeschnitten.** Agent-Sitzungen und Shells starten mit `proot-distro login --isolated` und binden nur
  `~/.rootbridge`, den gemeinsamen Speicher (`/sdcard`) und, für Voice, das PulseAudio-Cookie ein: kein Termux-Home, kein `usr`, kein Daemon, kein `su`-Wrapper
  (`GUEST_ISOLATE=off` in der Termux-Konfig schaltet das ab). Die Hooks nutzen deshalb das eigene `python3` des Gastes.
* **Autonom alles andere.** Was nicht root-relevant ist (auch `/sdcard`), läuft ohne Rückfrage.
* **Login-Links.** `/login`, `/mcp` und `claude mcp login <server>` öffnen den Browser über `BROWSER`/`xdg-open`.
  Ergebnisse von `mcp__*__authenticate` werden abgefangen: Der lange Link wird geöffnet und kopiert statt ausgegeben.

## Voraussetzungen

* Android mit Termux (F-Droid/GitHub-Build), `proot-distro` mit Ubuntu-Gast, Claude Code im Gast installiert (`install.sh` richtet fehlende Teile davon und die Pakete unten selbst ein)
* Root (Magisk, KernelSU, ...) ist nicht nötig, siehe die Tabelle unten
* Onyx Boox: in der App-Übersicht unter App-Management → App-Freeze die Schalter für **Termux** und **Termux:API** auf Off
  stellen (auch Termux:Boot und Termux:Widget, falls benutzt). Eine eingefrorene Termux:API zeigt keine Root-Rückfrage, jede
  Anfrage wird dann abgelehnt; nach einer Neuinstallation einer dieser Apps erneut prüfen. Der Schalter ist unabhängig von
  der Erlaubnis, im Hintergrund zu laufen.
* Termux-Pakete: `tmux proot-distro python coreutils util-linux`, optional `termux-api` (+ Termux:API-App) für die Zwischenablage
* Gast: `python3`, coreutils mit `sha256sum`, `od`, `timeout`
* Claude Code ≥ 2.1.295
* Codex (standardmäßig an, `--no-codex` lässt es weg): `install.sh` installiert es mit dem offiziellen Installer; das
  Claude-Code-Plugin braucht außerdem `git` und `nodejs` (≥ 18.18) im Gast (die Pre-Commit-Review nur `git`), Codex braucht
  `bubblewrap` (`bwrap`). Der Installer richtet diese Pakete per `apt` ein.

### Mit und ohne Root

Ein Installer für beides: Er sucht Root selbst und fragt nur nach dem, was das Telefon kann. `--no-root` / `--root` legen es von Hand fest (für
einen Root-Manager, der `su` versteckt), gespeichert als `PHONE_ROOT=auto|on|off`. `rootbridge status` sagt, was gefunden wurde.

| | ohne Root | mit Root |
|---|---|---|
| Claude Code, Codex, OpenCode, Login-Links, Widgets, Sicherung | ja | ja |
| Diktat, Push-to-Talk (Widget, Tastenleiste), Vorlesen | ja, Android fragt nach dem Mikrofon | ja |
| Langer Druck auf Home | du wählst Termux in den Einstellungen als Assistenten | setzt der Installer |
| Android beendet Hintergrundprozesse | ein Schalter in den Entwickleroptionen | setzt der Installer |
| Headset-Taste (Langdruck) | du wählst Termux für Androids Sprachsuche | als root gelesen, richtet der Installer ein |
| Seitentaste | nein | ja |
| Root-Befehle mit deiner Bestätigung und ihre Sicherung | nein, sofort Code 127 | ja |
| Agenten unter eigenen Benutzernummern (`--separation`) | ja, jeder in seiner eigenen App; du bestätigst jede App in Android | ja, installiert von Root |
| Hooks, die kein Agent ändern kann | mit `--separation`: sie liegen in den Apps; schützt vor Versehen, nicht vor Absicht | mit `--separation`: sie gehören Root |

**Getrennte Agenten ohne Root.** `bash install.sh --separation` lädt für jeden installierten Agenten eine kleine App, und Android fragt, ob sie
installiert werden soll (dafür ist die Termux-App dieses Repositorys nötig). Danach fragt jede App einmal, ob dieses Termux sie benutzen darf; dort
erlaubst du auch den gemeinsamen Speicher, das Laufen im Hintergrund und bei Claude das Mikrofon. Jeder Agent bekommt in seiner App eine Kopie des Gastes, je etwa 1 GB;
der gemeinsame Gast (der von proot-distro, in dem ohne Trennung alle Agenten zusammen laufen) bleibt, und `--no-separation` holt Gespräche und Arbeit zurück. Der gemeinsame Ordner `/root/share` liegt auf dem gemeinsamen Speicher, wo
ihn andere Apps lesen können. Eine neue Fassung der Hooks ist eine neue Fassung der Apps: der Installer bietet sie an, und du bestätigst sie in Android. Was das nicht
aufhält: [SECURITY.md](SECURITY.md).

## Installation

Aktualisiere in einer **Termux**-Shell (nicht in proot) zuerst alle Pakete; bei einer Frage nach einer Konfigurationsdatei drückst du Enter. Sonst startet das
neue `git` unter Umständen nicht und meldet `CANNOT LINK EXECUTABLE`:

```bash
pkg upgrade -y
```

Lade danach das Repository und starte den Installer:

```bash
pkg install -y git
git clone --depth 1 --filter=blob:none --sparse https://github.com/epaper-dev/termux
cd termux
git sparse-checkout set rootbridge
cd rootbridge
bash install.sh
```

`epaper-dev/termux` enthält auch die Termux-Apps (`app/`, `float/` und weitere, etwa 110 MB). Der
Sparse-Checkout holt nur `rootbridge/` (etwa 1,5 MB); mehr braucht der Installer nicht. Zum Aktualisieren später
genügt `rootbridge update`; den Klon braucht es dafür nicht. Ein einfaches
`git clone --depth 1 https://github.com/epaper-dev/termux` geht ebenfalls und lädt das ganze Repository.

Der Installer richtet selbst und ohne Rückfrage ein, was fehlt: die Termux-Pakete (`pkg install`), den Ubuntu-Gast
(`proot-distro install`, ein Download von einigen hundert MB), `python3`, `curl` und die Zertifikate im Gast sowie Claude Code
mit dem offiziellen Installer. Hat das Gerät schon alles, läuft nur die normale Installation. Nach einem Fehler einfach noch
einmal starten. Weiter von Hand: die Root-Freigabe für Termux (dein Root-Manager fragt bei der ersten Anfrage), Termux:Boot
einmal öffnen, das Widget **Claude** auf den Homescreen legen und die Claude-Anmeldung (`/login`; der Browser öffnet sich
von selbst). `--no-setup` ändert nichts davon und nennt nur, was fehlt (`--no-deps-check` überspringt den Paketteil,
`--no-guest` den Gastteil). `--setup`, die Option früherer Versionen, wird weiter angenommen und tut nichts Zusätzliches.

**Der autonome Modus ist standardmäßig an** (`--autonomous yes`): Der Installer setzt `skipDangerousModePermissionPrompt` in der
`~/.claude/settings.json` des Gasts, Claude Code zeigt dann keinen Warndialog für den Bypass-Modus, und `permissions.defaultMode`
auf `bypassPermissions` (nur, wenn du noch keinen Standardmodus gesetzt hast), sodass Claude Code **im Bypass-Modus startet**.
Der Bypass-Modus läuft im proot-Gast, und jeder Android-Root-Befehl fragt weiter nach (auch im Bypass-Modus). `--autonomous no`
lässt beide Einstellungen unberührt (ein früher gesetzter Wert bleibt), `--autonomous ask` fragt in einem Terminal.

Außerdem setzt der Installer das **Modell** auf `opusplan` (Opus plant, Sonnet arbeitet), ebenfalls nur, wenn die `settings.json`
noch keins enthält. `--model NAME` schreibt das angegebene Modell immer, `--model none` lässt es unberührt. Und er legt den
**Arbeitsordner `/root/work`** im Gast an, in dem Claude Code startet (`WORKDIR` in `/etc/termux-rootbridge.conf`; ein dort
gesetzter Wert bleibt). Vorher wurde der Ordner nie angelegt, sodass eine frische Installation Claude Code in `/root` startete.
Ein alter Standard `WORKDIR=/root/workspace` wird auf `/root/work` umgestellt, wenn der Ordner `/root/workspace` nicht existiert.

Danach Claude Code über das Widget **Claude** starten oder in einer Termux-Shell `claude` eingeben (Alias für
`rootbridge attach claude`). `codex` öffnet die Codex-Sitzung, `ubuntu` eine normale Ubuntu-Shell.
Nach einer Installation die Kurzbefehle mit `source ~/.bashrc` laden oder ein neues Termux-Fenster öffnen.
Der erste Claude-Start legt die Sitzung an: Daemon starten, `claude update` ausführen (höchstens alle 6 Stunden) und
Claude Code starten; die Pakete des Gasts werden danach im Hintergrund aktualisiert (siehe unten). Spätere Starts hängen
sich nur an. **Normale Termux-Fenster bleiben reine Shells** (mit geladenen Farben),
nichts startet von selbst. Mit Termux:Boot wird die Sitzung nach einem Neustart im Hintergrund angelegt
(`rootbridge start --no-attach`). Claude **startet im Bypass-Modus** (mit `--autonomous no`: im Modus deiner
`settings.json`); mit **Umschalt+Tab** wechselst du den Modus (am Handy mit der Taste **S-TAB**, die der Installer der
Termux-Zusatztastenleiste hinzufügt, siehe unten).

**Telefonspeicher, Sicherung und Wiederherstellung.** Fehlt Termux der Zugriff auf `/sdcard`, ruft der Installer gleich
zu Beginn `termux-setup-storage` auf (Android fragt); `openssl` (Paket `openssl-tool`) kommt bei Bedarf dazu.
`rootbridge backup` sichert die Einstellungen und Zugangsdaten von Termux und dem Gast nach `/sdcard/backup/termux`:
`a.tgz` (Einstellungen), `k.enc` (Zugangsdaten, die Konfigurationen von rootbridge und die Einstellungen von Git, Claude Code und Codex, mit deinem Passwort
verschlüsselt), `h` (Prüfsummen) und `m` (ein Siegel mit deinem Passwort); die vorige Sicherung bleibt in `previous/`. Was gesichert wird,
steht in einer Grundliste (rootbridge, Git, SSH-Schlüssel des Gasts, Claude Code mit seinen Plugins, Codex, OpenCode mit Konfiguration, Skills und Anmeldungen, deine Stimme für Articulino); eigene Zeilen kommen in
`~/.config/termux-rootbridge/backup.list` (sie reist verschlüsselt in der Sicherung mit: eine Wiederherstellung auf einer neuen
Installation liest sie zuerst ein, damit alles zurückkommt, was sie nennt) (`settings|secret termux|guest PFAD`, `exclude termux|guest PFAD`).
`rootbridge restore` prüft die Prüfsummen und das Siegel mit deinem Passwort (andere Apps können in den Telefonspeicher
schreiben; ein fehlendes, leeres oder unlesbares Siegel wird abgewiesen, eine ältere Sicherung ohne Siegel nur mit
`--legacy` und einem getippten „ja“; `exclude`-Zeilen gelten auch beim Zurückspielen), zeigt, was wohin kommt, fragt nach und spielt dann
zurück, nie durch einen Link hindurch; aus dem Ordner wird nichts ausgeführt. Laufen die Agenten getrennt, gibt jeder seine eigenen Dateien unter seiner eigenen Benutzernummer heraus und bekommt sie so zurück; was nur deine eigene Liste nennt und kein Agent hat (etwa ein Signaturschlüssel in `/root`), kommt aus dem gemeinsamen Gast und geht dorthin zurück (zum Wiederherstellen müssen alle Sitzungen geschlossen sein); eine Sicherung passt in beide Richtungen, mit und ohne Trennung. Bei einer neuen Installation mit Sicherung fragt der Installer mit den anderen Fragen, ob er sie am Ende
wiederherstellen soll.

**Gespräche und Arbeitsordner** sind nur auf Wunsch dabei, weil sie groß sind: `rootbridge backup --chats` sichert die Gespräche von
Claude Code, Codex und OpenCode, `--work` die Arbeitsordner, mit und ohne Root. Jeder Agent bekommt dafür eine eigene, mit deinem Passwort
verschlüsselte Datei (`chats-claude.enc`, `work-claude.enc` …) neben den anderen; eine spätere Sicherung ohne die Schalter lässt sie
unverändert, auch mit ihrem Passwort (`restore` fragt danach, wenn das neue nicht passt). Alle Sitzungen müssen geschlossen sein. `rootbridge restore` fragt nach beidem einzeln, `rootbridge restore --chats --work` holt nur
sie zurück. Überschrieben wird nichts: Ein Projekt, das es im Arbeitsordner schon gibt, kommt daneben nach `aus-sicherung-<Zeit>/`; ein
Gespräch, das es schon gibt, bleibt (fehlende kommen auch in die Datenbanken von Codex und OpenCode dazu, bei gleicher Version), oder du lässt es ersetzen, dann liegt das bisherige in `~/.rootbridge-vor-wiederherstellung`.
Der gemeinsame Arbeitsordner einer Installation ohne Trennung geht mit Trennung an Claude; läuft Claude dort nicht, an einen anderen
Agenten (`restore` fragt, wenn es mehrere sind). Bei einer Neuinstallation nennt der Installer am Ende den Befehl dafür; vorher ist der Gast noch nicht so weit.

**Was zurückkommt,** wählst du selbst: `rootbridge restore` nummeriert, was es zurückspielen würde, fragt, ob die
Gerätekonfiguration mitkommt (Gerätedatei, Termux-Tastenleiste und in der Konfig das Gerät, seine Tasten, der Phantom
Process Killer und der Name in Remote Control; auf einem anderen Gerät Nein sagen: dann kommen die Zugangsdaten, das
Gerät behält seine eigene), und welche Nummern wegbleiben. `--no-device` lässt die Gerätekonfiguration ohne Frage weg.

**Ubuntu oder Debian als Gast** (`--distro ubuntu|debian`): Auf einem Gerät ohne Gast fragt der Installer einmal (Enter:
Ubuntu) und speichert `DISTRO`, sobald der Gast da ist; das Widget heißt wie der Gast. `ubuntu` und `debian`
öffnen jeweils die Shell dieses Gasts, und die des anderen, wenn er nicht installiert ist. Mit installiertem Gast wechselt `--distro`: Die Sitzungen enden, der alte Gast bleibt
(zurück mit `--distro` und seinem Namen, entfernen mit `proot-distro remove NAME`), und auf einem Terminal bietet der
Installer an, seine Einstellungen und Zugangsdaten mitzunehmen (eine Sicherung nach `/sdcard/backup/termux-NAME`, im
neuen Gast zurückgespielt, mit der Auswahl oben) und den Arbeitsordner (kopiert, wenn er im neuen Gast leer ist) mit den Unterhaltungen von Claude Code (die dem neuen
Gast fehlen, bei gleichem Pfad des Arbeitsordners). In
einem Gast ohne uutils (Debian) werden die coreutils-Pakete nicht von Upgrades zurückgehalten.

**Fragen am Anfang.** Alle Fragen stellt der Installer gleich zu Beginn, bevor er etwas installiert; danach läuft er
ohne Rückfrage durch. Jede Frage kommt in einer interaktiven Termux-Shell nur einmal, die Antwort steht danach in der
Termux-Konfiguration, und die passende Option ändert sie später: Claude Code (`--claude`/`--no-claude`), Codex
(`--codex`/`--no-codex`; sind beide installiert, prüft Codex jeden Commit von Claude Code), die **Sprache**
(`--language de|en`: Sprache von Claude Code, die Texte in seiner CLAUDE.md und die Stimme zum Vorlesen), der Gerätename
(`--remote-name NAME`), **Vorlesen** (`--speak`/`--no-speak`) und **Spracheingabe** (`--voice`/`--no-voice`) getrennt,
die Tasten für Push to Talk (nur mit Spracheingabe) und der **Phantom Process Killer** von Android
(`--phantom-killer-off`/`--phantom-killer-on`, braucht Root). Dieser beendet die Kindprozesse einer App über 32
(„Trimming phantom processes“), darunter tmux mit den Sitzungen. Abgeschaltet setzt der Installer bei jedem Lauf per Root
`rootbridge phantom-killer off` (ein Android-Update kann es zurücksetzen). Damit Android das nicht von selbst zurückdreht,
hält es dabei das Nachladen von Systemeinstellungen aus der Ferne an (`device_config`), für das ganze Telefon; `on` hebt
das wieder auf; `rootbridge phantom-killer on|status` gibt es
auch von Hand. Ohne Root: Entwickleroptionen, „Beschränkungen für untergeordnete Prozesse deaktivieren“. Was Root
braucht, steht in der Frage dabei. Bei **nur Vorlesen** öffnet PulseAudio kein Mikrofon, und der Gast kann keins laden
(Module lassen sich nicht nachladen). Mithören kann er aber, was Termux-Programme über PulseAudio abspielen, also praktisch
nur das eigene Vorlesen; Android-Apps wie Musik-Player spielen nicht darüber.

Optionen: `--no-setup`, `--no-guest`, `--no-boot`, `--no-migrate`, `--no-colors`, `--no-widgets`, `--no-extra-keys`, `--autonomous yes|no|ask`, `--model NAME|none`, `--remote-name NAME`, `--cross-session` / `--no-cross-session` (siehe [Nachrichten anderer Sitzungen](#nachrichten-anderer-sitzungen)),
`--apt-upgrade 6h|<N>h|daily|always|off`, `--no-apt-upgrade`, `--claude-update 6h|<N>h|daily|always|off`, `--no-claude-update`, `--codex-update 6h|<N>h|daily|always|off`, `--no-codex-update`, `--no-claude`, `--no-codex` (`--claude` / `--codex` schalten ein Programm wieder an, siehe [Codex neben Claude Code](#codex-neben-claude-code)). Der Installer ist idempotent, sichert Geändertes und migriert die
alte v1-Popup-Bridge.

**Widgets.** Mit der App Termux:Widget gibt es vier Verknüpfungen: **Claude** (an die Claude-Code-Sitzung anhängen), **Claude neu** (eine neue Unterhaltung statt der laufenden, nach einer Rückfrage), **Codex** (eigenes Termux-Fenster mit eigener tmux-Sitzung `ubuntu-codex`, siehe
[Codex neben Claude Code](#codex-neben-claude-code)) und **Ubuntu** oder **Debian** (normale Shell des Gasts; für jeden eine, wenn beide installiert sind). Der Installer legt sie zusammen
mit dem Widget-Icon in `~/.shortcuts` ab (`termux/shortcuts/icons/widget.png`, kopiert nach `~/.shortcuts/icons/<Name>.png`,
für alle dasselbe; `tools/make-widget-icon.py` erzeugt es aus dem Logo `termux/shortcuts/icons/logo.png`). Das bunte Icon der
vorigen Version (`icons/legacy/widget-colour.png`) wird ebenfalls dadurch ersetzt. Die neutralen
`>_`-Icons früherer Versionen (`termux/shortcuts/icons/legacy`) werden dadurch ersetzt, jedes andere vorhandene Icon wird
nie ersetzt, du kannst also ein eigenes PNG dorthin legen; bei früheren Namen („Claude Code“ / „Ubuntu Shell“, „Claude >_“ / „Ubuntu >_“) wandert ein vorhandenes Icon auf den neuen Namen, und die alten Skripte werden entfernt. Sicherungen von
Widget- und Boot-Skripten landen in `~/.rootbridge/backups` (Termux:Widget listet jede Datei in `~/.shortcuts`,
Termux:Boot führt jede Datei in `~/.termux/boot` aus). `--no-widgets` überspringt das Ganze.

**Zusatztasten.** Eine Handy-Tastatur hat kein Umschalt+Tab, und Claude Code wechselt damit den Berechtigungsmodus (Plan,
Auto, Bypass). Der Installer setzt deshalb die Zusatztastenleiste von Termux in `~/.termux/termux.properties` (in einem
markierten Block, die Datei wird vorher gesichert, danach lädt Termux seine Einstellungen neu): zwei Zeilen mit je sechs Tasten,
`ESC` `CTRL` `S-TAB` `BKSP` `↑` `ENTER` und `KEYBOARD` `/` `TAB` `←` `↓` `→`. **S-TAB** sendet Umschalt+Tab, **TAB**
vervollständigt Slash-Befehle und `@`-Dateien. **KEYBOARD** blendet die Bildschirmtastatur ein oder aus (eine
ausgeblendete Tastatur kommt nicht von selbst zurück; `ENTER`, die Pfeile, `ESC` und `S-TAB` beantworten weiter Rückfragen
und Menüs). Wisch nach oben auf `←` ergibt `HOME`, auf `→` `END`. Derselbe Block setzt
`volume-keys = volume`: Die Lautstärketasten regeln die Lautstärke auch, wenn Termux vorne ist (sonst nimmt Termux sie als
CTRL und FN). Eine eigene Leiste (eine `extra-keys`-Zeile
außerhalb unseres Blocks) wird nie ersetzt, der Installer nennt dann nur die Taste, die du selbst ergänzen kannst (Vorlage:
`termux/extra-keys.snippet`). `--no-extra-keys` überspringt das Ganze, `uninstall.sh` entfernt den Block. Die Farben der
Leiste legt Termux fest, sie lassen sich von hier aus nicht ändern.

**Gerätename in Claude.** Der Installer fragt in einer interaktiven Termux-Shell einmal nach dem Namen für
Claude Remote Control, etwa `boox-max-lumi`; Enter übernimmt den Vorschlag: den `NAME` der Gerätedatei (`hisense-a9`), sonst
`<hersteller>-<modell>` aus den Angaben des Geräts, sonst `android`. Der Name bleibt in der
Termux-Konfiguration gespeichert und wird an den Ubuntu-Gast weitergegeben; spätere Läufe fragen nicht mehr.
Mit `bash install.sh --remote-name boox-max-lumi` setzt oder änderst du ihn ohne Nachfrage. Ohne Terminal wird der vorhandene
Name beziehungsweise `android` verwendet; bei einer Installation nur mit Codex entfällt die Frage.

**Fortsetzen und neue Unterhaltung.** Claude Code startet immer mit `--continue`, Codex mit `codex resume --last`
(nach der ersten gespeicherten Unterhaltung; die allererste startet frisch). Es gibt kein zweites Claude-Fenster.
Eine neue Unterhaltung beginnst du in Claude Code mit `/clear`, oder mit dem Widget **Claude neu** beziehungsweise
`rootbridge new`: Nach einer Rückfrage endet das laufende Gespräch, und Claude Code startet im selben Fenster frisch, mit einer neuen Remote-Control-Sitzung unter dem
Gerätenamen (`/clear` behält die alte samt Titel). Das alte Gespräch holst du mit `/resume` zurück. Beim Start mit `--continue` prüft
der Starter zuerst die lokal gespeicherten Unterhaltungen für den aktuellen Arbeitsordner. Fehlt eine passende Unterhaltung mit Nachrichten, startet Claude automatisch neu;
nach der ersten gespeicherten Unterhaltung wird wieder fortgesetzt. Die Prüfung berücksichtigt `CLAUDE_CONFIG_DIR`
und benötigt weder eine Anmeldung noch einen API-Aufruf.

**Ende der Sitzung.** `/exit` (oder Strg+C) in Claude Code beendet alles: Das tmux-Fenster und die tmux-Sitzung schließen sich,
`rootbridge attach` kehrt zurück, und das über das Widget **Claude** geöffnete Termux-Fenster schließt sich mit. Du landest nicht in der
Ubuntu-Shell. Nur wenn Claude Code mit einem Fehlercode endet, bleibt die Gast-Shell mit einem Hinweis offen, damit die Meldung lesbar bleibt (ebenso, wenn `claude` nicht installiert ist).

**Paket-Updates im Gast.** Standardmäßig an: Beim Start eines Programms startet `rootbridge` auch `rootbridge-apt` in einer
eigenen tmux-Sitzung (`ubuntu-apt`, ansehen mit `tmux attach -t ubuntu-apt`). Es wartet zwei Minuten und die Updates der
Programme ab und führt dann `apt-get update` und `apt-get -y upgrade` aus, höchstens einmal in 6 h nach einem Erfolg
(`APT_UPGRADE=6h`; `12h` usw. ändern den Abstand, `daily` = 24 h). Es verzögert den Start nie und läuft weiter, wenn das Programm
endet oder nach `rootbridge stop`. Ein Zeitlimit gilt nur für das Herunterladen
(`APT_TIMEOUT` in `/etc/termux-rootbridge.conf`, 600 s): dpkg wird nie mittendrin abgebrochen. Was ein unterbrochener Lauf
(Neustart, Termux beendet) halb installiert hinterlassen hat, wird zuerst repariert. War ein Lauf nicht erfolgreich, meldet
das der nächste Start eines Programms. Der Installer setzt den früheren Standard `APT_TIMEOUT=1800` auf 600; andere Werte
bleiben erhalten. Zwei Schutzmaßnahmen sind unter proot-distro mit Ubuntu 26.04 wichtig: dpkg bekommt
`-o DPkg::Path` mit `/usr/local/bin`, weil die uutils-coreutils dort die GNU-benannten Symlinks brauchen (sonst brechen
Maintainer-Skripte mit „Security violation“ ab), und die coreutils-Pakete (`APT_HOLD`) werden zurückgehalten, weil ein
Upgrade des Multicall-Binarys den Gast kaputt macht. Log: `/var/log/termux-rootbridge-apt.log` im Gast – jeder Lauf
endet mit einer Zeile `Ende: ok` (oder dem Grund), ein Lauf ohne sie wurde abgebrochen; gehaltene Pakete:
`apt-mark showhold`. Abschalten mit `bash install.sh --no-apt-upgrade` (wird in der Termux-Konfig als
`APT_UPGRADE` gespeichert, spätere Installationen behalten es, auch mit frischem Gast), bei jedem Start mit
`--apt-upgrade always`. Von Hand: `rootbridge-apt` im Gast. Alles, was per `apt` installiert ist, ist abgedeckt, auch `nodejs` und `npm`, falls du
sie nachinstallierst; globale Pakete aus `npm -g` nicht. Claude Code selbst ist ein natives Programm, das `claude update`
ohne npm ersetzt. Ein Wert, der schon in `/etc/termux-rootbridge.conf` steht, bleibt beim Installieren ohne Option
erhalten; ein älteres `daily` stellst du einmal mit `bash install.sh --apt-upgrade 6h --claude-update 6h` um.

**Speicherplatz im Gast.** Claude Code und Codex behalten jede heruntergeladene Version (je 350 bis 470 MB):
`rootbridge-update` löscht bei jedem Start die alten und behält die laufende und die neueste andere (Weg zurück). Und
unter proot wurden die harten Links von `rust-coreutils` als rund 115 Kopien eines 10-MB-Programms entpackt (1,2 GB):
Der Gast-Installer macht aus jedem Namen, den GNU coreutils auch hat, einen Link auf das GNU-Programm (die 11 Namen
nur aus uutils wie `b3sum` behalten ihre Kopie). `apt-get install --reinstall rust-coreutils` holt die Kopien zurück.
Zusammen werden so auf einem Gast nach einigen Updates rund 2,7 GB frei.

**`claude update`.** Gleiche Regeln wie bei den Paket-Updates (`CLAUDE_UPDATE=6h|<N>h|daily|always|off`, Standard `6h`): Der
Sitzungsstart führt `claude update` höchstens einmal in 6 h nach einem Erfolg aus (Stempel
`/var/lib/termux-rootbridge/claude-update-last-success` im Gast). Ein fehlgeschlagenes oder abgebrochenes Update hinterlässt
keinen Stempel, meldet es kurz und Claude Code startet trotzdem; der nächste Start versucht es erneut. Mit dem Standard kann
Claude Code bis zu 6 Stunden hinter der neuesten Version liegen. Abschalten mit `bash install.sh --no-claude-update`, bei
jedem Start mit `--claude-update always` (wird in der Termux-Konfig als `CLAUDE_UPDATE` gespeichert, spätere
Installationen behalten es, auch mit frischem Gast). Ein von Hand gestartetes `claude update` setzt den Stempel nicht.

**Die Plugins von Claude Code** folgen denselben Regeln (`PLUGIN_UPDATE`, Standard `6h`; `--plugin-update M`, `--no-plugin-update`), aber im
Hintergrund: Ein Hook beim Start einer Sitzung (`rootbridge-update --plugins`, Log `/var/lib/termux-rootbridge/plugin-update.log`) erledigt es, und eine neue Version
gilt ab dem nächsten Start. Gemeint sind alle eingeschalteten Plugins, auch deine
eigenen; nicht die von claude.ai, die von Claude Code selbst und die eines einzelnen Projekts. Zuerst wird Git gefragt, ob ein Marketplace
etwas Neues hat, denn ihn neu zu laden dauert unter proot eine halbe Minute. Nach `rootbridge update` oder `install.sh` sieht der nächste Start
sofort nach. `rootbridge status` zeigt die Versionen und den letzten Erfolg. Die Plugins kommen von anderen Entwicklern, und niemand prüft hier
eine neue Version, bevor sie läuft: Schalte das Update ab, wenn du das nicht willst. Codex aktualisiert seine Plugins selbst.

**Startzeit von Hooks und Tools.** Claude Code schließt nach jedem Prozessstart alle Dateideskriptoren bis zum
Limit (`ulimit -n`), und unter proot ist jedes `close()` ein abgefangener Syscall: Androids Standard von 32768 kostete
2,5 bis 4 s pro gestartetem Prozess, jeder Hook und jeder Tool-Aufruf brauchte 4 bis 9 s statt unter einer Sekunde.
`rootbridge-claude` und die Funktion `claude()` starten Claude Code deshalb mit `NOFILE_LIMIT` (Standard 2048, `0` =
nicht ändern; `/etc/termux-rootbridge.conf` im Gast). Das Limit wird nur gesenkt, nie erhöht, und nur für Claude: die
Shell drumherum behält ihres. Wirkt nach `install.sh` und einem Neustart der Claude-Code-Sitzung.

**Farben und Theme.** Der Installer schreibt keine Farbdatei. Der E-Paper-Build von Termux (`epaper-dev/termux`) bringt ein
helles und ein dunkles Schema mit und folgt dem Hell/Dunkel-Modus des Telefons: Das Terminal ist im Hellmodus hell und im
Dunkelmodus dunkel, ganz ohne Datei; `~/.termux/colors-light.properties`, `colors-dark.properties` und `colors.properties`
überschreiben das nur. Farbdateien, die frühere Versionen installiert haben (`colors.properties` mit der hellen Palette,
`colors-light.properties`), werden entfernt, solange sie noch genau so sind wie installiert, weil sie das eingebaute Schema
überdecken würden; eine Datei, die du geändert hast, bleibt. `--no-colors` lässt Farbdateien und das Claude-Code-Theme in
Ruhe. Außerdem setzt der Installer `"theme": "custom:epaper"` in der `~/.claude/settings.json` des Gasts (andere
Schlüssel bleiben) und legt das Theme **Auto epaper** an (`~/.claude/themes/epaper.json`, Basis `light-ansi`: die 16 Farben des Termux-Schemas, die dem Schwellwert von
„Text mit hohem Kontrast“ ausweichen; eine
eigene Datei bleibt). Claude Codes eigenes `auto` wählt nur `light` oder `dark`, deshalb meldet Termux einen Wechsel
zwischen hell und dunkel (DECSET 2031) an tmux, dessen Hooks `client-light-theme` / `client-dark-theme` dann
`rootbridge theme light|dark` aufrufen: Es stellt die Basis zwischen `light-ansi` und `dark-ansi` um (bzw.
`light-daltonized`/`dark-daltonized`, `light`/`dark`, wenn du das einträgst). Eine laufende
Claude-Code-Sitzung übernimmt die geänderte Theme-Datei und wechselt die Farben live (auf dem Gerät bestätigt, ohne
Neustart). `THEME_RESTART=on` in `~/.config/termux-rootbridge/config` ist nur eine Notlösung für eine Version, die das
nicht tut: Es startet Claude Code mit `--continue` neu (eine laufende Antwort bricht ab). `THEME_FOLLOW=off` schaltet die
Hooks ab. Ein anderes
Theme jederzeit mit `/theme`. Jede neue interaktive Termux-Shell führt
`termux-reload-settings` aus, ebenso die Termux:Widget-Verknüpfungen vor dem Anhängen. Andere Termux-Builds haben kein
eingebautes helles Schema; dort ein Schema nach `~/.termux/colors.properties` kopieren.

**Fester Name in der Remote-Control-Ansicht** (claude.ai/code): Standard ist `android`, ein einfaches `bash install.sh`
setzt ihn also. Anderer Name: `bash install.sh --remote-name NAME`. Dieser Name steht danach in der Termux-Konfig
(`REMOTE_NAME`) und wird bei jeder späteren Installation ohne Option wiederverwendet, auch bei frischem Gast oder nach
`uninstall.sh`; der Gast-Installer schreibt `CLAUDE_ARGS="--remote-control android --continue"`.
`--remote-control NAME` schaltet Remote Control ein und betitelt die Sitzung in der Remote-Control-Ansicht. Diese
Remote-Control-Sitzung wird über Neustarts und `/clear` wiederverwendet und behält ihren Namen, auch einen per
`/rename` vergebenen. Für einen anderen Namen genügt ein einmaliges `/rename NAME`. Ein `--name` gibt es bewusst nicht:
Es würde den Namen zusätzlich im Rahmen des Eingabefelds im Claude-Code-Fenster anzeigen.

## Codex neben Claude Code

`install.sh` richtet standardmäßig **Codex** (OpenAIs Coding-Agent) neben Claude Code ein. `--no-codex` lässt es nur für
diesen Aufruf weg. Ein späterer Aufruf ohne diesen Zusatz richtet Codex, Termux-Kurzbefehl, Widget und mit Claude Code
den Review-Hook wieder ein, auch wenn `TOOL_CODEX=off` gespeichert war.
`--no-claude` gibt dir Codex allein: kein Claude Code, keine Managed Settings, keine Hooks, kein Plugin (Guard, Plugin und
Pre-Commit-Review leben alle in Claude Code); eines der beiden Programme bleibt immer. Die Claude-Wahl bleibt für spätere
Installationen gespeichert (`TOOL_CLAUDE`, wieder an mit `--claude`). `TOOL_CODEX` hält die aktuelle Auswahl für die Starter
fest. Zum sofortigen Wiederherstellen einer bisherigen Installation: `bash install.sh --codex`, danach in Termux
`source ~/.bashrc` oder ein neues Fenster öffnen.

* **Installation.** Im Gast: `git`, `bubblewrap` (`bwrap`) und mit beiden Programmen `nodejs` per `apt` (das Plugin braucht
  Node.js 18.18 oder neuer), Codex mit dem offiziellen Standalone-Installer (`chatgpt.com/codex/install.sh`, nicht
  interaktiv, nach `~/.local/bin`). Der Installer schreibt die Hooks und deklariert das Codex-Plugin in den Managed
  Settings (`extraKnownMarketplaces` mit der HTTPS-Quelle und `enabledPlugins`), ohne `claude plugin …` auszuführen.
  Claude Code lädt `codex@openai-codex` beim Start selbst nach; dafür ist Netz nötig. Falls es noch nicht aktiv ist,
  prüfe `/plugin` und lade es mit `/reload-plugins` neu oder starte Claude Code erneut. Bis das Plugin bereit ist,
  blockiert der Pre-Commit-Hook Commits. Ein zweiter Installer-Lauf lädt nichts nach, wenn alle Voraussetzungen da sind;
  ein fehlendes `bwrap` wird auch bei bestehendem Codex nachinstalliert. `--no-codex`, `--no-claude` und die Deinstallation
  entfernen die eigene Plugin-Deklaration, andere Plugin-Einträge bleiben erhalten.
* **Widget „Codex“** und `rootbridge attach codex`: ein zweites Fenster in derselben tmux-Sitzung. Unter proot scheitert die
  bubblewrap-Sandbox von Codex bei jedem Befehl (`unsupported host mount`), deshalb läuft Codex standardmäßig **ohne eigene
  Sandbox**: Der Installer setzt `CODEX_ARGS="--dangerously-bypass-approvals-and-sandbox"` in `/etc/termux-rootbridge.conf`
  (eigene Argumente bleiben); `install.sh --no-codex-bypass` entfernt es wieder und merkt sich die Wahl (`CODEX_BYPASS`).
  Codex bekommt keinen eigenen Android-Root: Wie Claude Code erreicht es Root nur über `androidsu`, und der Daemon fragt dich.
  Der verwaltete Hook `rootbridge-hook.py` (`/etc/codex/requirements.toml`, in `/hooks` von Codex ohne Prüfung; eine eigene
  `/etc/codex/requirements.toml` bleibt unberührt) sagt Codex, wenn du abgelehnt hast.
* **Anmeldung.** `rootbridge codex-login` führt `codex login` mit der Browser-Übergabe aus (`--device-auth`, wenn es keinen
  Browser gibt). `rootbridge status` zeigt, ob Codex, seine Anmeldung, das Plugin und der Hook da sind.
* **Beide bleiben aktuell.** Der Start eines der beiden Fenster ruft `rootbridge-update` auf:
  `claude update` und `codex update`, jeweils höchstens alle 6 h nach einem Erfolg (`CLAUDE_UPDATE` /
  `CODEX_UPDATE` = `6h|<N>h|daily|always|off`, Stempel in `/var/lib/termux-rootbridge/`; `--codex-update M`,
  `--no-codex-update`). Starten zwei Sitzungen gleichzeitig, kommen sie nacheinander dran (Sperre), und ein fehlgeschlagener
  Schritt hält den Start nie auf. `nodejs` und `git` sind `apt`-Pakete, `rootbridge-apt` (im Hintergrund, siehe oben) hält sie also aktuell.
* **Das Plugin** wird mit den anderen Plugins von Claude Code aktualisiert (`PLUGIN_UPDATE`, siehe oben).
* **Pre-Commit-Review.** Mit beiden Programmen lässt ein Hook in den Managed Settings (`codex-precommit-review.py`, Timeout
  1560 s, `onFailure: "block"`) Codex jeden `git commit` von Claude Code prüfen. Eine erste Zeile `ALLOW` lässt den Commit
  durch; `BLOCK` oder keine klare Antwort hält ihn an und gibt Codex' Befunde an Claude, das sie behebt und erneut committet.
  Es ist eine strikte Schleife: Nach einem `BLOCK` kommt derselbe Diff nie durch, nur ein geänderter Diff, den Codex danach
  freigibt; ein freigegebener Diff wird gemerkt. Fail-closed: Ohne Codex oder seine Anmeldung, oder wenn Codex oder `git`
  scheitert, wird der Commit blockiert. Codex prüft mit `codex exec` **ohne jedes Werkzeug** (keine Shell, keine Patches,
  kein Dateizugriff, kein Web, keine MCP-Server; `~/.codex/config.toml` wird nicht gelesen), weil seine Sandbox ihn unter
  proot nicht am Schreiben hindert. Die Änderung steht in der Anfrage: die Diffs (staged und unstaged), neue Dateien und,
  soweit sie in 600.000 Zeichen passen, die geänderten Dateien. Eine größere Änderung, eine neue Datei, die sich nicht
  zeigen lässt (Link, über 1 MB), oder ein Werkzeugaufruf von Codex blockiert den Commit. Notausgang, nur für dich: `rootbridge codex-off` / `codex-on` (Claude Code neu
  starten) oder `CODEX_PRECOMMIT=off` in der Umgebung, mit der Claude Code startet. **Bis du dich bei Codex angemeldet hast,
  ist jeder Commit von Claude Code blockiert.** Der Hook zerlegt den Befehl wie eine Shell und prüft ein `git commit`, das ausgeführt wird (auch nach `cd`, mit
  `git -C`, hinter `sudo` / `env` / `time`, in `bash -c '…'` und `$(…)`); Text in Anführungszeichen oder Heredocs zählt nicht.
  Git-Aliase (`git ci`) und Skripte, die committen, erkennt er nicht, und die Prüfung betrachtet den ganzen Arbeitsbaum
  (staged und unstaged, Binäränderungen eingeschlossen) sowie, wenn derselbe Befehl `git add` ausführt, die noch nicht
  verfolgten Dateien, die dieses `git add` aufnehmen kann (sie stehen in keinem Diff): die, die seine Pfadangaben nennen, so
  wie git sie zuordnet, oder alle, wenn sich das nicht sagen lässt (`git add -A`, eine Variable, `$(…)` oder ein Muster wie `*.py` in
  den Argumenten, `xargs`, eine `GIT_`-Variable im Befehl).
  Codex blockiert nur bei Sicherheit (Lücke, Secret), Datenschutz (Daten oder Zugangsdaten gehen nach außen) und Stabilität
  (Absturz, Hänger, Datenverlust, kaputte Funktion, verschluckter Fehler) und nur, wenn es sich sicher ist; alles andere,
  auch echte Randfälle, kommt als Hinweis hinter `ALLOW`. Die Lösungsvorschläge von Codex gehen mit dem Block an Claude und
  werden bei der Behebung berücksichtigt. Beim Start sagt die Prüfung „Codex prüft den Commit“ an (nicht bei ausgeschaltetem Vorlesen): Sie dauert, und der Hinweistext vor dem Commit wird erst danach vorgelesen. Die Prüfung sieht den Arbeitsbaum, wie er beim
  Start des Befehls ist: Was derselbe Befehl vor dem Commit noch ändert (`sed -i … && git commit -a`, ein Build-Skript),
  ist nicht erfasst.
  Codex prüft mit Effort `high` innerhalb eines Budgets von 1500 s ab Start des Hooks (das Hook-Timeout von 1560 s liegt
  darüber, denn der eigene Abbruch von Claude Code beendet einen Hook ohne Urteil). Jeder `git`-Aufruf hat ein Zeitlimit und
  eine Größenkappe, das Log ist privat (0600), wird rotiert und enthält keine Befehlsargumente, und was an Claude geht,
  wird von Steuerzeichen befreit, gekürzt und als Fremdtext gekennzeichnet. Pro Gerät lassen sich in der Umgebung, mit der
  Claude Code startet, `CODEX_PRECOMMIT_TIMEOUT_S` (60-3000), `CODEX_PRECOMMIT_ATTEMPTS` (1-5),
  `CODEX_PRECOMMIT_GIT_TIMEOUT_S` (1-300) und `CODEX_PRECOMMIT_EFFORT` (`none` bis `xhigh`, Standard `high`) und
  `CODEX_PRECOMMIT_MODEL` (Standard: das neueste Sol-Modell mit dieser Stufe aus Codex' eigener Modellliste
  `~/.codex/models_cache.json`, sonst `gpt-6.1-sol`) setzen; das Hook-Timeout in den
  Managed Settings ist zusammen mit dem Budget anzuheben.
* **Daten.** Der Diff, die geänderten Dateien und die neuen Dateien, die der Commit aufnehmen kann, gehen an OpenAI, unter
  dem Konto, mit dem du dich angemeldet hast. Bei der Prüfung liest Codex nichts darüber hinaus.

## OpenCode als drittes Werkzeug

`install.sh --opencode` richtet **OpenCode** zusätzlich ein (standardmäßig aus; die Frage kommt einmal, gespeichert als
`TOOL_OPENCODE`, `--no-opencode` nimmt es wieder heraus). Es bekommt ein eigenes Termux-Fenster mit eigener tmux-Sitzung
`ubuntu-opencode` (Widget **OpenCode**, `opencode`, `rootbridge attach opencode`).

* **Installation.** `setup-guest.sh` lädt den offiziellen Installer von OpenCode 2 (`opencode.ai/v2/install`, mit
  `--no-modify-path`) nach `~/.opencode/bin`, auch anstelle eines OpenCode 1; der `~/.bashrc`-Block des Gasts setzt den `PATH`. Anmelden: `/connect` im OpenCode-Fenster.
* **Updates.** `rootbridge-update` vergleicht beim Start einer Sitzung, höchstens alle 6 h, die installierte mit der
  neuesten Version und lässt bei einer neuen den Installer erneut laufen (`opencode upgrade` aktualisiert in OpenCode 2 nichts)
  (`OPENCODE_UPDATE`, `--opencode-update M`, `--no-opencode-update`); OpenCodes eigene Update-Prüfung ist aus.
* **Richtlinien.** Mit `--guidelines` kommt der Block zu Codequalität und Versionsnummern auch nach `~/.config/opencode/AGENTS.md`.
* **Wer prüft die Commits.** `--reviewers codex|opencode|codex,opencode` (gespeichert als `REVIEWERS`) wählt, wer jeden
  `git commit` von Claude Code prüft. Bei `codex,opencode` prüft Codex, und nur wenn es meldet, dass sein Kontingent
  aufgebraucht ist, prüft OpenCode an seiner Stelle: mit dem Modell, das in OpenCode eingestellt ist, oder mit dem ersten, das antwortet,
  aus `OPENCODE_REVIEW_MODEL` in der Konfig des Gasts (`anbieter/modell`, durch Kommas getrennt;
  `CODEX_PRECOMMIT_OPENCODE_MODEL` gewinnt). Die Änderung geht an den Anbieter dieses Modells, und kostenlose Modelle dürfen
  sie oft speichern oder damit trainieren. Scheitert Codex aus einem anderen Grund, ist der Commit
  blockiert. Ablehnungen werden nicht gemerkt: Ist das Kontingent leer, kann OpenCode einen Diff freigeben, den Codex vorher
  abgelehnt hat. Sind
  Claude Code, Codex und OpenCode installiert, fragt der Installer einmal. Ohne Codex prüft OpenCode. OpenCode prüft mit einem
  eigenen Agenten ohne Shell, der nur einen Schnappschuss des Hooks liest: die Diffs (staged und unstaged) und die
  geänderten Dateien im neuen Stand. Links, Dateien über 1 MB und Anweisungsdateien (`AGENTS.md`, `CLAUDE.md`,
  `CONTEXT.md`, die OpenCode als Anweisungen anhängen würde) bleiben draußen; so kann ein Link im Repository keine Datei
  von anderswo an den Anbieter schicken. Ihre Änderungen prüft er im Diff.
  Konfiguration und Plugins des geprüften Repositorys lädt es dabei nicht. Das Modell wählt OpenCodes Konfiguration, oder
  `CODEX_PRECOMMIT_OPENCODE_MODEL=anbieter/modell`. Fail-closed wie bei Codex: Ohne Anmeldung blockiert die Prüfung.
  Notausgang: `rootbridge review-off` / `review-on` (die alten Namen `codex-off` / `codex-on` gehen weiter).
* **Daten.** Der Diff und was OpenCode im Arbeitsbaum liest, gehen an den Anbieter, bei dem du OpenCode angemeldet hast.

## Plugins AutoMode und Brewmod

`install.sh --mods` (standardmäßig aus; mit Claude Code fragt der Installer einmal, Vorgabe ja, gespeichert als `MODS`,
`--no-mods` schaltet es wieder ab) lässt Claude Code beim Start zwei Plugins laden: [AutoMode](https://github.com/mralexivy/AutoMode)
und Brewmod (`brewmod-plan-effort` aus [claude-brewcode](https://github.com/kochetkov-ma/claude-brewcode)). Beide stehen in
den Managed Settings als Marketplace über https, Rootbridge aktualisiert sie (`PLUGIN_UPDATE`, siehe oben); nichts davon liegt in diesem Repository, sie
folgen dem Standard-Branch ihrer Repositories. Ihre Optionen (`pluginConfigs` in
`~/.claude/settings.json`) werden dort geschrieben, wo noch keine stehen; was du geändert hast, bleibt. Sie ersetzen die automatische Effort-Wahl früherer
Versionen (effort-router): `install.sh` nimmt deren Eintrag und die Konfigzeile (`EFFORT_AUTO`) heraus.

Die Managed Settings lassen Brewmod außerdem nach allen anderen Plugins laufen (`appendPlugins`; eigene Einträge von dir bleiben dort stehen).
Sonst hält AutoMode den Effort, den Brewmod im Planmodus anhebt, für deine eigene Wahl und wählt selbst keinen mehr. Ohne Root und mit
getrennten Agenten liegen diese Einstellungen in Claudes App, das kommt dort also mit Version 8 der Apps.

## Nachrichten anderer Sitzungen

`install.sh --cross-session` (standardmäßig aus; mit Claude Code fragt der Installer einmal, gespeichert als
`CROSS_SESSION`, `--no-cross-session` schaltet es wieder ab) lässt deine anderen Claude-Code-Sitzungen, auch auf anderen
Rechnern, ohne Rückfrage Nachrichten an diese schicken: `crossSessionInbound: "accept"` und `isolatePeerMachines: false`
in `~/.claude/settings.json`. Sonst hält Claude Code solche Nachrichten zurück, bis du sie freigibst, solange diese
Sitzung im Bypass-Modus läuft. Eine Nachricht kann diese Sitzung steuern: schalte es nur ein, wenn du all diesen
Sitzungen traust. Root-Anfragen fragen weiterhin dich.

## Bedienung

| Befehl (Termux) | Wirkung |
|---|---|
| `rootbridge start` | Daemon + Session; mit `--no-attach` im Hintergrund (Termux:Boot ruft das nach einem Neustart auf) |
| `claude` / `rootbridge attach claude` | Claude-Code-Sitzung öffnen oder an die laufende Sitzung anhängen (Widget **Claude**) |
| `rootbridge new` | neue Unterhaltung mit Claude Code statt der laufenden (Widget **Claude neu**; fragt vorher) |
| `codex` / `rootbridge attach codex` | an die Codex-Sitzung `ubuntu-codex` anhängen (Widget **Codex**; wird angelegt, wenn sie fehlt), in einem eigenen Termux-Fenster |
| `ubuntu`, `debian` / `rootbridge shell [ubuntu\|debian]` | normale Shell des Gasts in diesem Terminal (startet den Daemon für `androidsu`, aber weder Claude Code noch eine tmux-Sitzung; Widgets „Ubuntu“ und „Debian“). Ohne Namen: der Gast der Agenten |
| `rootbridge attach` | Standardprogramm öffnen: Claude Code, bei einer Installation ohne Claude Code stattdessen Codex |
| `rootbridge status` | alles in einem Befehl: die Nummer dieser Rootbridge, was läuft, der Schutz (bei getrennten Agenten versucht er als jeder von ihnen, die geschützten Dateien zu ändern, wie `protect check`; das dauert einige Sekunden), die Apps der Agenten mit ihrer Nummer, die Programme und Anmeldungen (bei getrennten Agenten die im Home jedes einzelnen; er sieht nach, ob eine Anmeldung da ist, nicht, ob sie noch gilt), Sprache, die letzten Audit-Zeilen. Was dich braucht, ist mit `!` markiert und steht am Ende noch einmal unter „Zu tun“ |
| `rootbridge root-restore [ID]` | vor Root-Befehlen gesicherte Dateien: auflisten, oder eine Sicherung ansehen und zurückholen |
| `rootbridge agents-install [--yes] [ORDNER]` | die kleinen Apps (`rootbridge-agent-<Name>.apk`, signiert mit dem Schlüssel des Release-Satzes; ohne `ORDNER` lädt es die Apps, die zu dieser Version gehören (`agents-apk/prebuilt`)), die Claude Code, Codex und OpenCode eine Benutzernummer mit Netz und gemeinsamem Speicher geben: fragt (mit `--yes` nicht), installiert dann die fehlenden als Root. Ohne Root fragt Android bei jeder, und nur die Agenten dieser Installation bekommen eine |
| `rootbridge agents-renew NAME\|--check\|--update` | setzt die aktuelle App an die Stelle der installierten eines getrennten Agenten und überträgt seine Dateien auf die neue Benutzernummer, die Android bei einem anderen Signaturschlüssel vergibt (fragt, Root; ein Agent je Aufruf; es darf keine Sitzung laufen; vorher sichern). Ein abgebrochener Lauf geht beim nächsten Aufruf weiter. `--check` sagt nur, welche Apps veraltet sind. `--update` installiert neuere Apps mit gleichem Signaturschlüssel über die alten, Nummer und Dateien bleiben (das macht auch der Installer). Eine installierte App, die neuer ist als die von dieser Rootbridge, bleibt |
| `rootbridge agents-uninstall NAME\|--all` | nimmt die kleinen Apps der Agenten wieder vom Telefon (fragt, Root; abgelehnt für einen Agenten, der noch getrennt läuft: erst `separation off`) |
| `rootbridge separation setup` | kopiert den Gast nach `/data/local/rootbridge`, wo ihn Android-Root besitzt: dort kann kein Agent ein Programm, einen Hook oder eine Einstellung ändern. Der alte Arbeitsordner `/root/work` geht beim ersten Start an Claude, jeder Agent bekommt ein Home und einen eigenen Arbeitsordner unter seiner eigenen Benutzernummer (alle teilen `/root/share`), proot und seine Bibliotheken werden mitkopiert. Fragt vorher, braucht beendete Sitzungen, der gemeinsame Gast bleibt als Rückweg (nach weiteren App-Installationen nochmal ausführen). Ohne Root bekommt jeder Agent seine eigene Kopie, in seiner App |
| `rootbridge separation off\|on [--keep-work\|--take-work] [--yes]`, `separation work\|remove [--discard-work]` | `off` lässt die Agenten wieder im gemeinsamen Gast laufen und nimmt mit, was sie gemacht haben; `on` führt zurück in den getrennten Gast und nimmt mit, was seither im gemeinsamen Gast neu ist, mit und ohne Root: für jeden Agenten seine Gespräche, sein Gedächtnis, seine Pläne, Einstellungen und Anmeldungen (Codex behält die Anmeldung seines getrennten Gastes), für Claude auch `/root/work`; keine Programme, Zwischenspeicher und Hooks. Die neuere Datei gilt, gelöscht wird nichts; was ersetzt wird, liegt in `/root/.rootbridge-vor-rueckfuehrung/<Zeit>/` (`off`) oder `/root/.rootbridge-vor-hinweg/<Zeit>/` (`on`). Haben beide Seiten die Arbeit geändert, hält der Befehl an: `--keep-work` lässt den Arbeitsordner am Ziel, wie er ist, `--take-work` ersetzt ihn (der bisherige kommt in die Sicherung). `work` kopiert die Arbeitsordner aller Agenten in den gemeinsamen Gast (`/root/work-from-<Agent>`), `remove` löscht den getrennten Gast (fragt, nur nach `off`; nicht, solange Arbeit darin liegt, auch in den Sicherungen von `on`, außer mit `--discard-work`) |
| `rootbridge update` | sieht im Hauptzweig nach einer neueren Rootbridge, lädt sie (mit Prüfsumme), beendet nach Rückfrage die Sitzungen und startet ihren Installer; danach `guest` und `apt` für getrennte Agenten. Mit und ohne Root |
| `rootbridge update guest\|apt` | nur die getrennten Agenten: `guest` bringt ihnen die Programme, Hooks und Einstellungen dieser Rootbridge, `apt` aktualisiert die Pakete in ihrem Gast. Es darf keine Sitzung laufen |
| `rootbridge agent-run <Agent> <Befehl>` | intern: was ein tmux-Fenster nach `rootbridge separation setup` ausführt. Root macht das Home und den Austausch-Ordner des Agenten bereit, dann startet `su` den Gast unter der Benutzernummer des Agenten (siehe `rootbridge start`) |
| `rootbridge login <server>` | `claude mcp login <server>` mit Browser-Übergabe |
| `rootbridge codex-login` | `codex login` mit Browser-Übergabe (`--device-auth` ohne Browser). Getrennte Agenten: eine Anmeldung für Codex und eine für die Prüfung von Claudes Commits; vor dem Wiederholen einer gespeicherten fragt es nach |
| `rootbridge stop [--yes]` | beendet die Agenten, offene Shells des Gastes (`rootbridge shell`) und den Daemon und wartet, bis die Sitzungen zu sind. Auf einem Terminal nennt es, was läuft, und fragt vorher; `--yes` fragt nicht |
| `rootbridge guard-off` / `guard-on` | Notschalter für die Hooks. Getrennte Agenten: mit Root ändert er auch ihre Kopie (wie `update guest`; es darf keine Sitzung laufen), ohne Root liegen die Hooks in den Apps und bleiben an |
| `opencode` / `rootbridge attach opencode` | an die OpenCode-Sitzung `ubuntu-opencode` anhängen (Widget **OpenCode**; mit `--opencode`) |
| `rootbridge review-off` / `review-on` | Notschalter für die Pre-Commit-Review (Claude Code neu starten; auch `codex-off` / `codex-on`). Getrennte Agenten: mit Root wie `guard-off`, ohne Root ab dem nächsten Start |
| `ptt start` / `stop` / `toggle` / `status` | Push-to-Talk: drückt im Claude-Code-Fenster eine Taste für `/voice` (siehe unten) |
| `rootbridge voice start\|stop\|status\|grant` | PulseAudio und Mikrofon für `/voice`; `grant` gibt Termux die Mikrofon-Berechtigung von Android (Root) |
| `rootbridge voice headset` | ohne Root: ruft Androids Frage auf, welche App die Headset-Taste bei gesperrtem Handy bekommt |
| `rootbridge voice speak on\|off\|toggle\|stop\|status` | Vorlesen der Antworten an oder aus (`off` beendet auch, was gerade gelesen wird), `stop` nur das Lesen jetzt |

In Claude Code ändert sich nichts: Du sagst, was du willst. Braucht Claude Root, ruft es `androidsu '<befehl>'`
auf, und du siehst eine Rückfrage mit genau diesem Befehl. Jede Entscheidung steht in `~/.rootbridge/audit.log`.

### Sprachdiktat (`/voice`) und Push-to-Talk

Standardmäßig an; `--no-voice` lässt es weg (gespeichert als `VOICE`, eine Neuinstallation behält die Wahl). Es braucht Claude Code. Der Installer richtet ein:

* **`sox`** im Gast (`rec`, darüber nimmt Claude Code auf) und **PulseAudio** in Termux. PulseAudio hört nur auf `127.0.0.1`, lässt einen Client nur mit seinem Cookie
  ein (privat in Termux; der Gast bekommt `PULSE_COOKIE`) und trägt das Mikrofon des Telefons (`~/.config/pulse/default.pa`: Termux' eigene Datei plus die Mikrofonquelle und 200 % Verstärkung, weil die
  Android-Quelle „Spracherkennung“ leise ist). Es startet mit der Sitzung (`rootbridge start` / `attach`); eine eigene `default.pa` bleibt.
  Die Sitzung nimmt auch die Wachsperre (Wake Lock) von Termux, damit eine Taste im Schlaf des Handys ankommt; das kostet etwas Akku, und die Termux-Benachrichtigung gibt sie frei.
* **Einstellungen von Claude Code**: `~/.claude/keybindings.json` bekommt `meta+k` = `voice:pushToTalk`, `~/.claude/settings.json` bekommt
  `"voice": {"enabled": true, "mode": "tap"}`. Beides nur, wo du noch nichts entschieden hast (eine vorhandene Belegung der Aktion oder ein `voice`-Wert bleibt).
  `tap` passt zu beiden Auslösern: Die Seitentaste startet beim Drücken und schickt beim Loslassen ab, der Home-Langdruck startet und der nächste
  schickt ab (Android meldet kein Loslassen, dazwischen sprichst du freihändig). Zum Starten muss das Eingabefeld leer sein. `/voice hold` geht mit
  `ptt` weiterhin, aber mit der Seitentaste bricht ein kurzer Druck ab (die Wiederholung beginnt 1,2 s später), und der Home-Langdruck lässt den Text dann
  im Eingabefeld, statt ihn abzuschicken.
* **`ptt`**: `ptt start` drückt die Taste für dich, `ptt stop` lässt sie los. `ptt toggle` startet oder stoppt in einem Aufruf (das führen der Home-Langdruck und das Launcher-Symbol aus). `ptt` folgt dem Modus von
  `/voice` in Claude Code (`PTT_MODE=auto`, der Standard: es liest `voice.mode` aus den Einstellungen des Gastes). Im Modus `hold` wiederholt es Alt+K
  alle 50 ms, wie eine gehaltene Taste (Claude Code hält die Taste für losgelassen, wenn 200 ms nichts kommt, deshalb startet jede Runde nur `tmux`; die Wiederholungen beginnen `PTT_WARMUP` ms (1200) nach der ersten
  Taste, denn dann startet Claude Code seinen Recorder, und ein Loslass-Zeitgeber, der in diesen Moment läuft, beendet die Aufnahme immer wieder; alle Tasten laufen über einen `tmux -C`-Client, und endet Claudes Recorder `rec`, hören die Wiederholungen auf),
  und nur dein eigenes `stop` beendet die Aufnahme; ohne Stopp enden die Wiederholungen nach `PTT_MAX` Sekunden (120). Im Modus `tap` drücken `start`,
  `stop` und `toggle` je einmal, und Claude Code entscheidet: Der erste Druck startet (das Eingabefeld muss leer sein), der nächste stoppt und sendet. `ptt` drückt nur eine Taste in einem tmux-Fenster (`PTT_TARGET`, Standard
  `ubuntu:claude`; `PTT_KEY`, Standard `M-k`) und passt damit zu jedem Programm, das auf eine Taste hört. Ein kurzer hoher Ton sagt,
  dass Claude Codes Recorder läuft (das Mikrofon ist offen, jetzt sprechen), ein tieferer, dass er beendet ist (`PTT_BEEP=off` in der
  Termux-Konfig schaltet sie ab).
* **Mikrofon-Berechtigung von Android** für Termux (eine Laufzeit-Berechtigung: sie ist mit jeder Neuinstallation der App weg; die Termux-Apps teilen
  eine Benutzerkennung, und nur die **App Termux:API** deklariert `RECORD_AUDIO`, sie muss also installiert sein). Sie braucht Root:
  auf einem Terminal fragt der Installer danach (der Root-Manager meldet sich) und überspringt es, wenn das Mikrofon schon geht; in einem
  Skriptlauf gibt er nur den Hinweis aus. `rootbridge voice grant` holt sie jederzeit, `rootbridge voice status` zeigt PulseAudio und Mikrofon,
  `rootbridge voice start|stop` steuern den Audio-Server von Hand.
* **Vorlesen**: Claudes Antworten liest **Piper** vor, eine lokale Sprachausgabe ohne Netz (im Gast in `/opt/piper`, Stimme
  `de_DE-kerstin-medium`), oder Articulino mit deiner eigenen Stimme, sobald du sie aufgenommen hast (siehe unten). Ein Stop-Hook in den Managed Settings gibt jede Antwort weiter, ohne Codeblöcke, Tabellen und URLs und ohne
  Markdown-Zeichen; der Ton geht über dasselbe PulseAudio wie das Mikrofon. Ein PreToolUse-Hook liest außerdem Claudes kurze Zwischenstände
  zwischen zwei Werkzeugaufrufen („Ich baue jetzt …“) vor, jeden einmal, aus dem Sitzungsprotokoll. Die Texte kommen nacheinander dran. Abschicken eines neuen Prompts unterbricht es nicht,
  die nächste Antwort kommt danach dran. Wenn `ptt` startet (Home-Langdruck, Seitentaste) und solange Claude Code aufnimmt, pausiert das
  Vorlesen, sonst nähme das Mikrofon die Stimme auf, und geht danach an derselben Stelle weiter.
  Nach der Installation ist das Vorlesen an. Schalten: Widget **Vorlesen** (an/aus, mit Toast; aus beendet auch das laufende Lesen) und
  Widget **Stopp** (nur jetzt still), beide in `~/.shortcuts/tasks/` (sie laufen im Hintergrund), oder `rootbridge voice speak on|off|toggle|stop`. Ein Prompt, der ein Stoppsatz ist („Beende die Sprachausgabe“, „Stoppe die Sprachausgabe“, „Hör auf zu reden“, „Beende das Vorlesen“, „Stop reading aloud“, „Stop the speech“, „Stop talking now“; gesprochen oder getippt, Groß- und Kleinschreibung und Satzzeichen egal), beendet das Vorlesen samt Warteschlange sofort und geht nicht an Claude. Diktiert wird er von selbst abgeschickt (mehrere Wörter); der Druck auf die Push-to-Talk-Taste pausiert das Vorlesen schon währenddessen. „Schalte die Sprachausgabe aus“ / „Turn speech off“ schaltet das Vorlesen dauerhaft aus (wie `rootbridge voice speak off`), „Schalte die Sprachausgabe ein“, „Starte das Vorlesen“ / „Turn speech on“ wieder ein. „Lies weiter vor“ / „Fahre mit dem Vorlesen fort“ liest den letzten Text ab dem Satz weiter, bei dem er gestoppt wurde, „Wiederhole den letzten Satz“ liest diesen Satz noch einmal, „Wiederhole den Text nochmal“ den ganzen Text. Ein Text, der länger als 2 Minuten auf seinen Platz wartet, wird ungelesen verworfen.
  `rootbridge voice speak first` liest nur eine Kurzfassung jeder Antwort: den ganzen ersten Absatz und den Absatz der letzten Frage weiter unten (steht die Frage allein, mit dem Absatz davor) (Datei `~/.rootbridge/speak-first`; die erste Installation mit Sprache schaltet sie ein, `SPEAK_SHORT=set` in der Konfig merkt sich das), `all` wieder die ganze Antwort. Ein Plan (Planmodus) wird immer komplett vorgelesen, aber ohne die Befehle, Pfade und anderen Code darin.
  Damit die Kurzfassung trägt, steht im Block des Installers in `~/.claude/CLAUDE.md` (Vorlage `guest/templates/speech.claude.md`): zuerst eine
  Zusammenfassung von höchstens fünf Sätzen, Fragen an dich ganz am Ende. Antwortet Claude Code auf Deutsch (`"language": "german"` in
  `~/.claude/settings.json`), kommen die deutschen Vorlagen (`*.de.claude.md`), damit englische Regeln die Antworten nicht ins Englische ziehen.
  Im Gast liest `rootbridge-speak "Text"` beliebigen Text vor, `rootbridge-speak --stop` beendet ihn, `rootbridge-speak --record` nimmt deine Stimme auf. Eine andere Piper-Stimme: `PIPER_VOICE`
  (Pfad zur `.onnx`-Datei, die `.onnx.json` daneben). Auf dem A9 braucht Piper etwa so lange, wie der Text dauert; es liefert satzweise.
  Englische Fachbegriffe (Pull Request, Commit, Branch, Hook, …) spricht die Stimme englisch aus: `guest/claude/speak-english.txt`
  führt sie mit ihrer Lautschrift in `[[…]]` (eingedeutschte Formen wie „gemergt“ mit deutscher Schreibung, „gemörtscht“); ein weiteres Wort:
  dort eine Zeile (Wort, Tab, Ersatz), dann erneut `install-guest.sh` (es überschreibt die installierte Kopie neben `speak.py`).
  **Mit deiner eigenen Stimme:** `setup-guest.sh` installiert zusätzlich Articulino (`/opt/articulino`, etwa 230 MB); deine Stimme
  nimmst du im Gast mit `rootbridge-speak --record` auf (etwa 10 s ruhig sprechen; in einer getrennten Sitzung von Claude gilt die neue Aufnahme nur für Claude; `rootbridge separation off` nimmt sie in den gemeinsamen Gast mit, wenn sie neuer ist, `on` bringt keine zurück). Danach liest ein kleiner Dienst (`speak-server.py`,
  etwa 500 MB, solange er läuft; er beendet sich nach 30 Minuten ohne Text) mit deiner Stimme; der erste Text nach seinem Start braucht
  etwa 9 s länger; das Absenden eines Prompts startet ihn deshalb im Hintergrund (ein laufender bleibt länger an), er ist bereit, wenn die Antwort kommt. Ohne Aufnahme oder ohne Articulino liest Piper, wenn es installiert ist: die Einrichtung installiert es nur, wenn Articulino fehlt, ohne Mikrofon (`--no-voice`), wenn du die Aufnahme mit „nie“ abgelehnt hast oder mit `bash install.sh --piper` (ein vorhandenes bleibt; nach „nie“ kommt es mit dem nächsten `bash install.sh --setup`, das die Antwort nennt); bis zur Aufnahme wird nichts vorgelesen. Fehlt die Aufnahme (etwa nach einer Neuinstallation), fragt der Start
  von Claude Code danach: `j` nimmt gleich auf, Enter oder `n` fragt beim nächsten Start wieder, „nie“ nicht mehr (Datei `voice-never` neben `voice.wav`); ohne Antwort startet Claude Code nach 60 s.
  **Musik und Anrufe:** Während vorgelesen wird, holt der Daemon in Termux über die Termux:API dieses Repositorys den Audio-Fokus für
  Sprache; Android dreht Musik leiser (wie bei einer Navi-App) und danach wieder auf. Während eines Telefonats wird nichts vorgelesen, ein
  eingehender Anruf beendet das Vorlesen. Die Musik wird leiser, sobald der erste Ton eines Textes bereit ist (nicht schon, solange er noch gerechnet wird), und bleibt nach dem letzten Text zwei Sekunden leise (`FOCUS_HOLD=` in der Termux-Konfiguration, 0 bis 60 Sekunden), damit sie zwischen zwei Texten nicht anschwillt. Mit der Standard-Termux:API spielt die Musik einfach weiter.
  Wie ein Player darauf reagiert, entscheidet er selbst: In Poweramp muss die Option für kurze Audiofokus-Wechsel („Short Audio Focus Change“; Einstellungen, Audio, Audiofokus) an sein; auf einem Xperia (Android 9) pausierte es dann, statt leiser zu werden.

**Auslöser ohne Root** (die Termux-App dieses Repositorys, `app/`, zeigt Android „Termux push to talk“ an; jeder führt `ptt toggle` aus: ein
Ereignis, das erste startet das Sprechen, das nächste stoppt es):
* **Sprachbefehle fürs Vorlesen**: diese Sätze, gesprochen oder getippt (Groß- und Kleinschreibung und Satzzeichen egal), gehen
  nicht an Claude; Claude Code zeigt stattdessen kurz, was geschah. „Welche Sprachbefehle gibt es“ zeigt diese Liste in Claude Code.
  * Stoppen (samt Warteschlange): „Beende die Sprachausgabe“, „Stoppe die Sprachausgabe“, „Stopp die Sprachausgabe“, „Beende die Sprachansage“, „Stoppe die Sprachansage“, „Stoppe jetzt die Sprachansage“, „Beende das Vorlesen“, „Stoppe das Vorlesen“, „Stopp das Vorlesen“, „Hör auf zu reden“, „Höre auf zu reden“, „Hör auf zu sprechen“, „Höre auf zu sprechen“, „Hör auf zu lesen“, „Höre auf zu lesen“, „Hör auf vorzulesen“, „Höre auf vorzulesen“, „Stop reading aloud“, „Stop the speech“, „Stop talking now“
  * Weiterlesen (ab dem unterbrochenen Satz): „Lies weiter vor“, „Lese weiter vor“, „Lies bitte weiter vor“, „Lies den Text weiter“, „Fahre mit dem Vorlesen fort“, „Continue reading aloud“
  * Letzten Satz wiederholen: „Wiederhole den letzten Satz“, „Lies den letzten Satz nochmal“, „Lies den letzten Satz noch mal“, „Repeat the last sentence“
  * Ganzen Text wiederholen: „Wiederhole den Text nochmal“, „Wiederhole den Text noch mal“, „Lies das nochmal vor“, „Lies das noch mal vor“, „Wiederhole die letzte Ausgabe“, „Repeat the last text“, „Wiederhole den Text“, „Lies es nochmal vor“, „Lese es nochmal vor“, „Lies es noch mal vor“, „Lese es noch mal vor“, „Lies nochmal vor“, „Lese nochmal vor“, „Lies noch mal vor“, „Lese noch mal vor“
  * Dauerhaft aus: „Schalte die Sprachausgabe aus“, „Schalte das Vorlesen aus“, „Schalte die Sprachausgabe ab“, „Schalte das Vorlesen ab“, „Sprachausgabe dauerhaft aus“, „Turn speech off“, „Turn reading off“, „Switch speech off“
  * Wieder ein: „Schalte die Sprachausgabe ein“, „Schalte die Sprachausgabe an“, „Schalte das Vorlesen ein“, „Schalte das Vorlesen an“, „Starte die Sprachausgabe“, „Starte das Vorlesen“, „Turn speech on“, „Turn reading on“, „Switch speech on“
  * Letzte Antwort einmal ganz vorlesen, ohne Code: „Lies alles vor“, „Lese alles vor“, „Lies mir alles vor“, „Lese mir alles vor“, „Lies die ganze Antwort vor“, „Lies mir die ganze Antwort vor“, „Lies den gesamten Text vor“, „Lies mir den gesamten Text vor“, „Lese mir den gesamten Text vor“, „Read everything aloud“, „Read the whole answer“, „Lese den kompletten Text“, „Lies den kompletten Text“, „Lese den kompletten Text vor“, „Lies den kompletten Text vor“, „Lese den ganzen Text“, „Lies den ganzen Text“, „Lese den ganzen Text vor“, „Lies den ganzen Text vor“, „Lies mir den ganzen Text vor“, „Lies die komplette Antwort vor“, „Read the whole text“
  * Ab jetzt immer ganze Antworten (wie `rootbridge voice speak all`): „Lies immer alles vor“, „Lies mir immer alles vor“, „Lese immer alles vor“, „Lies ab jetzt alles vor“, „Lies ab jetzt immer alles vor“, „Always read everything“, „Always read the whole answer“
  * Ab jetzt nur die Kurzfassung (wie `rootbridge voice speak first`): „Lies nur die Kurzfassung vor“, „Lies immer nur die Kurzfassung vor“, „Lies ab jetzt nur die Kurzfassung vor“, „Lies die Kurzfassung vor“, „Lies mir die Kurzfassung vor“, „Lese mir die Kurzfassung vor“, „Lies nur die Zusammenfassung vor“, „Lies nur das Wichtigste vor“, „Read only the summary“, „Read only the short version“, „Always read only the summary“
  * Diese Liste zeigen: „Welche Sprachbefehle gibt es“, „Zeige die Sprachbefehle“, „Zeig mir die Sprachbefehle“, „Zeige mir die Sprachbefehle“, „Show the speech commands“
  * Getippt geht es auch kürzer: `/speak on`, `/speak off`, `/speak stop`, `/speak all` (ab jetzt ganze Antworten), `/speak short` (ab jetzt nur die Kurzfassung) und `/speak status` (zeigt, was eingestellt ist).
* **Langer Druck auf Home**: Einstellungen, Apps, Standard-Apps, Digitaler Assistent, „Termux push to talk“. Manche Telefone zeigen diese Auswahl
  nicht (das Hisense A9 nicht); die App ist trotzdem ein gültiger Assistent, und mit Root setzt du ihn selbst:
  `rootbridge voice assistant on` (zurück mit `off`, prüfen mit `status`). „Beenden erzwingen“ von Termux in den App-Infos nimmt Termux die
  Rolle, danach tut der lange Druck nichts mehr: wieder `rootbridge voice assistant on`.
* **Das Symbol „Termux push to talk“** im Launcher, auch als Knopf auf dem Homescreen und für Einstellungen, die einer Taste eine App zuweisen.

**„Listening“, aber kein Text:** Ein Recorder (`rec`), den Claude Code liegen gelassen hat (anthropics/claude-code#110732), behält den
Ton, und jede neue Aufnahme bekommt Stille. `ptt start` beendet im Modus hold einen solchen Recorder vor der ersten Taste, und `ptt stop`
schaut 3,5 s später noch einmal nach, damit das Mikrofon nach dem Stoppen nicht an bleibt.

Die Bedienungshilfen des A9 bieten für die Seitentaste nur feste Aktionen (Bildschirm leeren, Musik, Home, Menü, Hintergrundlicht, nichts), keine
App: Für die Seitentaste nimm `--sidekey` (unten).

**Die Tasten bei der Installation:** Auf einem Terminal fragt `install.sh` nach jeder Taste, über die noch nicht entschieden ist:
Seitentaste (`--sidekey`, Standard nein), langer Druck auf Home (`--home-key`, Standard ja) und Headset-Taste (`--headset`, Standard ja).
Die Antwort steht danach in der Konfig (`SIDEKEY`, `HOMEKEY`, `HEADSET`), spätere Läufe fragen nicht mehr; die `--no-…`-Formen schalten ab.
Der Installer richtet im selben Lauf alles ein: je einen Tasten-Leser für Seiten- und Headset-Taste und die Assistenten-Rolle für Home (Root;
bei jedem Lauf neu, falls „Beenden erzwingen“ sie genommen hat). Ohne Terminal fragt er nicht und nennt den Befehl für Home.

**Gerätedatei** (`--device ID|none`): Wo eine Taste liegt, hängt vom Gerät ab. Der Installer nimmt es deshalb aus einer Datei in
[devices/](devices/README.md), benannt nach Hersteller und Modell der Vendor-Partition (`devices/hisense-hlte556n.conf` für das
Hisense A9; ein eigenes System-Image meldet in `ro.product.*` eigene Namen). Auf einem Terminal fragt er einmal, ob er die gefundene
Datei verwenden soll (gespeichert als `DEVICE`), und legt ihre gültigen Zeilen als `~/.config/termux-rootbridge/device.conf` ab. Dort
lesen `sidekey-ptt` und `headset-ptt` Eingabegerät und Tastencode. Die Fragen nach den Tasten bleiben; nach einer Taste, die die Datei
nicht beschreibt, wird nicht gefragt. Für ein Gerät ohne Datei nennt der Installer den Namen der Datei, die man anlegen kann. Ohne
Gerätedatei nehmen die Leser die Werte des Hisense A9.

**Leistungsprüfung:** Vor den Fragen misst der Installer Kerne, Takt, Arbeitsspeicher, freien Platz und einen kurzen Rechentest in
Bash. `rootbridge perf` zeigt das jederzeit, mit einer Einschätzung für das Vorlesen, den S1-Router und Sprachbefehle mit Skejja. Auf
einem zu schwachen Gerät schlägt er beim Vorlesen Nein vor (Ja geht trotzdem).

**Seitentaste des Hisense A9** (`--sidekey`, standardmäßig aus, gespeichert als `SIDEKEY`): Seitentaste halten = aufnehmen, loslassen = stoppen. Der Installer legt
`sidekey-ptt` nach `$PREFIX/bin`; es hält ein root-`cat` auf `/dev/input/event2` (die Taste, Scancode 766) und ruft `ptt start` / `ptt stop`.
Kurz- und Doppeldruck bleiben bei der E-Ink-App; ihren Langdruck auf „Nothing“ stellen. `rootbridge start|attach` starten den Leser (eine Instanz),
`--no-sidekey` entfernt ihn. Es ist eine Brücke, bis die E-Ink-App und die Termux-App das selbst können.
Die **Taste eines Kabel-Headsets** schaltet um (Langdruck startet, loslassen und sprechen, der nächste Langdruck schickt ab: Die Taste
schließt beim Halten das Mikrofon kurz; ein kurzer Druck startet und stoppt weiter die Musik):
Ein eigener Leser, `headset-ptt` (`--headset`), liest die Tasten der Headset-Buchse (das Eingabegerät „… Button Jack“, `KEY_MEDIA`) als root, auch bei gesperrtem Handy.
Er nimmt das Gerät für sich, damit Android keinen Langdruck mehr sieht (vorher wechselte die Musik beim Halten zwischen Pause und
Abspielen, und Androids Sprachsuche startete); Kurz- und Doppeldruck sowie lauter/leiser kommen über ein virtuelles Gerät
(„rootbridge headset“) bei Android an. Endet der Leser, gehört das Gerät wieder Android.

**Ohne Root** übernimmt die Termux-App dieses Repositorys die Sprachsuche, die Android bei einem Langdruck auf die Headset-Taste startet. Beim ersten Langdruck
fragt Android nach der App: „Termux push to talk“ und „Immer“ wählen. Für das gesperrte Handy und den dunklen
Bildschirm fragt Android ein zweites Mal, zeigt die Frage auf dem Sperrbildschirm aber nicht. Ruf sie deshalb bei entsperrtem Handy in Termux auf und wähle dasselbe (der Installer fragt, ob du das willst, und macht es dann; von Hand nach `rootbridge stop`, sonst hört Claude mit):

```bash
rootbridge voice headset
```

Mit dieser zweiten Wahl kannst du mit Claude Code sprechen, während das Handy gesperrt ist, und jeder andere mit dem Headset auch ([SECURITY.md](SECURITY.md)); willst du das nicht, lass sie weg. Danach lösen auch
andere Knöpfe, die diese Sprachsuche starten (etwa das Mikrofon einer Suchleiste), Push to Talk aus; zurück geht es in den
Android-Einstellungen unter Apps, Termux, „Standardmäßig öffnen“. Fragt Android trotz „Immer“ jedes Mal neu, nimmt sich noch eine App den
Langdruck. In Poweramp muss die Option „Standardoption ‚lange drücken‘ deaktivieren“ (Einstellungen, Headset/Bluetooth) aus sein.

## Logins und MCP-Links

Kurzfassung (Details: [docs/LOGIN.md](docs/LOGIN.md)):

* Im Login-Dialog **`c`** drücken – Claude Code kopiert den Link in die Android-Zwischenablage (braucht die
  tmux-Einstellungen, die der Installer setzt).
* `/login`, `/mcp` und `claude mcp login` **öffnen den Browser selbst**.
* Bei claude.ai-Connectors (`authenticate`-Tools) öffnet ein Hook den Link, und Claude schreibt eine
  Kurzmeldung statt der langen URL. `AUTH_OPEN=copy` kopiert nur, `AUTH_OPEN=off` schaltet es ab.

## Was geprüft ist

| Durch automatische Tests belegt | Auf einem echten Gerät noch zu prüfen |
|---|---|
| Melde-Hook (12 Tests): nur Notizen des eigenen Agenten, Claude Code und Codex, bereinigter Text, still bei Fehlern | `tool_response`-Form der MCP-Login-Tools; `updatedToolOutput` |
| Daemon: der Dialog entscheidet (Ja, Nein, weggedrückt, gescheitert, keine Antwort, fehlend, einer nach dem anderen), anfragender Agent, Notizen für den Hook, gefälschte Dateien zählen nicht, lange Befehle, URL-Prüfung (Checks) | — |
| Login-Hook (19 Tests: Antwortformen, URL-Regeln, Modi) | — |
| Installer: Staging-Root, Idempotenz, v1-Migration, Deinstallation | — |
| OpenCode als drittes Werkzeug: Gast-Installer, `REVIEWERS`, `rootbridge-update`, Sitzung und Status, `install.sh --opencode` / `--reviewers`; OpenCode als Prüfer und beide zusammen (Stub-`opencode`) | `opencode run` und `/connect` auf einem Gerät; die Rechte des Prüf-Agenten in einer echten Sitzung |
| Codex neben Claude Code: Installationsoptionen und gespeicherte Wahl, Update-Schritte mit Stempeln und Sperre, tmux-Fenster, `codex-login` / `codex-off` / `status`, die Pre-Commit-Schleife (Stub-`codex`) | `codex-login` und das Widget **Codex** auf einem Gerät; `claude plugin update`, `codex update` und `onFailure: "block"` nach einem Absturz des Hooks; `bwrap` auf anderen Geräten |
| Sprache und Seitentaste: Installationsoptionen und gespeicherte Wahl, `default.pa` (unsere, deine, Update mit Backup), `rootbridge voice`, Einstellungen und Tastenbelegung im Gast ohne deine zu überschreiben, `sox` und Piper nur mit Claude Code, Vorlesen (Schalter, Stopp eines echten Prozesses, Widgets, Hooks; `tests/test_speak.py` mit Stubs für `piper` / `play`, den Articulino-Dienst und `articulino_onnx`), Deinstallation (Stubs für `pulseaudio` / `pactl` / `su` / `pkg`) | das Mikrofon mit echter Hardware, der Ton von Piper und Articulino am Lautsprecher, der Download von Articulino, `pm grant` mit echtem Root (Magisk-Rückfrage), `sidekey-ptt` an der echten Taste, die Mikrofon-Berechtigung nach einer Neuinstallation von Termux |

Auf einem Gerät bestätigt (Hisense A9, 04.11.2026): Installer, Farben und Theme, apt-Upgrade, `claude update`, das
Dateideskriptor-Limit, Widgets, Sitzungsende mit `/exit`, die Root-Rückfrage im Bypass-Modus (der Hook fragte in Claude Code, `androidsu` lief erst nach
der Antwort), ein vollständiger `/login` mit automatischem `localhost`-Redirect (ohne Code einzufügen), Browser-Öffnen aus dem Gast und Kopieren von Links in die
Android-Zwischenablage (`--copy-only` über den Daemon und die Taste `c` durch tmux).

Auf einem Telefon ohne Root bestätigt (Sony Xperia, Android 9, 27.12.2026, Claude Code und Codex): getrennte Agenten, jeder in seiner eigenen App,
`rootbridge protect check`, die Commit-Prüfung durch Codex (ein Commit durchgelassen, ein fehlerhafter blockiert), Vorlesen, `rootbridge update apt`. Das Diktat
funktioniert; ab und zu beendete Claude Code dort eine Aufnahme mit „lost the microphone“, die Ursache ist noch nicht bekannt.

Tests starten: `python3 -I -m unittest discover -s tests && bash tests/test_daemon.sh`.

## Grenzen

Das Projekt schützt vor **unbeabsichtigten** Aktionen, nicht vor einem feindlichen Agenten: Root im Gast teilt sich das
Termux-Home mit dem Daemon. Die ehrliche Liste steht in [SECURITY.md](SECURITY.md).

## Deinstallation

```bash
bash uninstall.sh      # behält ~/.rootbridge (Audit-Log, Sicherungen) und die Konfiguration
```

Er entfernt die Widgets (auch **Codex**), die Programme und die Hooks, die Codex-Pre-Commit-Review eingeschlossen. Codex selbst,
seine Anmeldung (`~/.codex`) und das Plugin bleiben im Gast.

## Verwandte Projekte

Andere Wege, Claude Code auf Android zu bringen, lösen die *Installation*; dieses Projekt löst *Root-Bestätigung,
Start und Logins* darüber: [bd-loser/claude-code-termux](https://github.com/bd-loser/claude-code-termux),
[ferrumclaudepilgrim/claude-code-android](https://github.com/ferrumclaudepilgrim/claude-code-android),
[Crypt0Shmipt0/root-aicli](https://github.com/Crypt0Shmipt0/root-aicli). Details: [docs/COMPARISON.md](docs/COMPARISON.md).
Nicht mit Anthropic verbunden.

## Lizenz

[MIT](LICENSE). Die Apps der Agenten enthalten außerdem proot (GPL, Version 2 oder später), libtalloc (LGPL, Version 3 oder später) und libandroid-shmem (BSD)
aus den Paketen von Termux; Fassungen und Quellen stehen in [agents-apk/prebuilt/CONTENTS.md](agents-apk/prebuilt/CONTENTS.md).
