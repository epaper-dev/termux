# termux-rootbridge

**Ejecuta Claude Code en Android (Termux + proot-distro) con cada acción de root real confirmada dentro de Claude Code, y con inicios de sesión que simplemente funcionan.**

[English](README.md) · [Deutsch](README.de.md) · [Comparación con otros proyectos](docs/COMPARISON.md) · [Inicio de sesión y MCP](docs/LOGIN.md) · [Seguridad](SECURITY.md)

> **Versión 3.** El número exacto lo muestra `rootbridge version`. Nuevo: cada agente puede ejecutarse con su propio número de usuario de Android, [con y sin root](#con-y-sin-root).
> Las pruebas unitarias y de integración pasan (hook de guardia, hook de inicio de sesión,
> daemon, instaladores). Confirmado en un dispositivo (Hisense A9): la confirmación de root también en modo bypass, un
> inicio de sesión completo con la redirección automática a `localhost`, la apertura del navegador desde el invitado y
> la copia de enlaces al portapapeles de Android (mediante el daemon y con la tecla `c` a través de tmux). Pendiente de
> comprobar: el formato exacto de `tool_response` de las herramientas de inicio de sesión MCP. Consulta
> [qué está verificado](#qué-está-verificado).

## ¿Qué problema resuelve?

Si ejecutas Claude Code dentro de un invitado Ubuntu (proot-distro) en Termux, te encuentras con tres obstáculos:

1. **El root real de Android queda fuera de alcance.** `su` dentro de proot choca con Magisk. Este proyecto ejecuta un
   pequeño daemon *fuera* de proot que lanza `su -c` para el invitado, pero solo para los comandos que hayas confirmado.
2. **Quieres que Claude trabaje de forma autónoma** (sin preguntar por cada `ls`) **pero que nunca toque el sistema del
   teléfono sin preguntar.** Un hook convierte cada comando capaz de usar root (`androidsu`, `adb`, `fastboot`, `su`,
   `magisk`, ...) en una confirmación normal *dentro de Claude Code*, también en el modo bypass-permissions.
3. **Iniciar sesión es incómodo en un teléfono.** El enlace OAuth/MCP tiene cientos de caracteres, se parte en muchas
   líneas y al copiarlo se le cuelan espacios. Ahora el enlace se abre por ti en el navegador de Android, o se copia
   limpio con una sola tecla.

Ya no hay una segunda ventana de terminal ni ventana emergente (la v1 necesitaba ambas).

## Cómo funciona

```
Agente: Claude Code o Codex (invitado Ubuntu)     Termux (fuera de proot)
─────────────────────────────────────────────     ───────────────────────
Bash: androidsu 'id'
androidsu ── solicitud (archivo en ~/.rootbridge) ▶ rootbridge-daemon (sin ventana)
                                                  diálogo de Android "Android-Root: Claude Code"
                                                    ← respondes Sí / No, en Termux
                         ◀──────── resultado ──   Sí → su -c 'id'      No → rechazado (exit 99)
rootbridge-hook.py (PostToolUse, UserPromptSubmit)
  ◀── la nota del daemon: "el usuario rechazó `id`, sin rodeos"
```

<p align="center"><img src="docs/images/android-root-dialog.png" width="300" alt="El diálogo de Android: Android-Root: Claude Code, el comando y el plazo, con los botones NO y YES"></p>

El diálogo del daemon para una solicitud: quién pregunta, el comando, el plazo. (Los botones están en inglés aquí: la Termux:API estándar.
La Termux:API de este repositorio, `api/`, los muestra en el idioma del teléfono y cuenta el plazo atrás.)

* **Sin confirmación, no hay root.** El daemon de Termux muestra un diálogo de Android (`termux-dialog`, paquete `termux-api` y
  la app Termux:API) por cada solicitud de `androidsu`, con el comando y el agente que lo pide. La respuesta es la salida del
  propio diálogo, nunca un archivo que el invitado pueda escribir: ni Claude Code ni Codex pueden aprobar nada. Sin respuesta en
  `ASK_TIMEOUT` (120 s), sin diálogo o con un comando de más de 4000 caracteres: rechazado. Con la Termux:API de este repositorio (`api/`) el diálogo tiene los botones
  en el idioma del teléfono (Ja/Nein, Sí/No, si no Yes/No), un título que cuenta atrás hasta el plazo y se cierra solo, solo un
  toque en un botón lo responde, y suena el tono de notificación del teléfono (`ASK_SOUND=off` en la configuración de Termux lo
  quita; el modo silencio cuenta). Con cualquier otra Termux:API los botones están en inglés, no hay cuenta atrás ni tono, y un diálogo
  descartado (o tapado por el teclado) vuelve a aparecer hasta que pulses Yes o No; un Yes en menos de un segundo cuenta como descuido
  y se vuelve a preguntar.
* **Los rechazos llegan al agente.** El daemon deja una nota para el agente que preguntó (`~/.rootbridge/events/`) y el hook
  `rootbridge-hook.py` (PostToolUse y UserPromptSubmit, en los managed settings de Claude Code y en `/etc/codex/requirements.toml`
  para Codex) la entrega como contexto: rechazaste, sin rodeos (`su`, `adb`, archivos del puente).
* **Lo que cambia un comando root se guarda antes.** Antes de preguntar, el daemon lee en el comando qué archivos cambian
  (redirecciones, `sed -i`, `cp`, `mv`, `rm`, `chmod`, …) y lo dice en el diálogo, o avisa de que no puede saberlo (un
  script, `settings put`, `find -delete`, …). Tras tu Sí los guarda y solo entonces ejecuta el comando; si la copia falla
  (más de 50 MB, un error), no se ejecuta. Solo un archivo demasiado grande detrás de un enlace que crea el propio comando no lo detiene; la respuesta
  dice entonces que no se ha guardado. Las copias quedan 30 días en `/data/adb/rootbridge/backups`, que solo el root de
  Android lee y escribe; `rootbridge root-restore` las muestra y recupera una. Cubren lo que el comando nombra, no lo que
  hace un script por dentro ni lo que Android guarda en otro sitio.
* **El invitado está aislado de Termux.** Las sesiones de agentes y shells arrancan con `proot-distro login --isolated` y solo
  enlazan `~/.rootbridge`, el almacenamiento compartido (`/sdcard`) y, para voz, la cookie de PulseAudio: sin home de Termux, sin `usr`, sin daemon, sin el wrapper `su`
  (`GUEST_ISOLATE=off` en la configuración de Termux lo desactiva). Los hooks usan por eso el `python3` propio del invitado.
* **Autonomía para todo lo demás.** Lo que no tiene que ver con root (incluido `/sdcard`) se ejecuta sin preguntas.
* **Enlaces de inicio de sesión.** `/login`, `/mcp` y `claude mcp login <server>` abren el navegador mediante
  `BROWSER`/`xdg-open`; los resultados de `mcp__*__authenticate` se interceptan para que el enlace largo se abra y se
  copie en lugar de imprimirse.

## Requisitos

* Android con Termux (compilación de F-Droid/GitHub), `proot-distro` con un invitado Ubuntu y Claude Code instalado en
  el invitado (`curl -fsSL https://claude.ai/install.sh | bash`); `install.sh` prepara lo que falte de esto y de los paquetes de abajo
* Root (Magisk, KernelSU, ...) es opcional, ver la tabla de abajo
* Onyx Boox: en la vista de apps, en App Management → App Freeze, pon en Off los interruptores de **Termux** y **Termux:API**
  (también Termux:Boot y Termux:Widget si los usas). Con Termux:API congelada no aparece la solicitud de root y toda
  solicitud se rechaza; compruébalo de nuevo tras reinstalar una de estas apps. El interruptor es independiente del
  permiso para ejecutarse en segundo plano.
* Paquetes de Termux: `tmux proot-distro python coreutils util-linux`; opcional `termux-api` (+ la app Termux:API)
  para el portapapeles
* Paquetes del invitado: `python3` (hooks), coreutils con `sha256sum`, `od`, `timeout`
* Claude Code ≥ 2.1.295 (`onFailure: "block"` para los hooks)
* Codex (activado por defecto, `--no-codex` lo omite): `install.sh` lo instala con el instalador oficial; el plugin de
  Claude Code necesita además `git` y `nodejs` (≥ 18.18) en el invitado (la revisión previa al commit solo `git`), y Codex necesita
  `bubblewrap` (`bwrap`). El instalador configura estos paquetes con `apt`.

### Con y sin root

Un solo instalador para ambos: busca root por sí mismo y solo pregunta por lo que el teléfono puede hacer. `--no-root` / `--root` lo fijan a mano
(para un gestor de root que oculta `su`), guardado como `PHONE_ROOT=auto|on|off`. `rootbridge status` dice lo que encontró.

| | sin root | con root |
|---|---|---|
| Claude Code, Codex, OpenCode, enlaces de login, widgets, copia de seguridad | sí | sí |
| Dictado, pulsar para hablar (widget, barra de teclas), lectura en voz alta | sí, Android pide el micrófono | sí |
| Pulsación larga en Inicio | eliges Termux como asistente en los ajustes | lo pone el instalador |
| Android termina procesos en segundo plano | un interruptor en las opciones de desarrollador | lo pone el instalador |
| Tecla del auricular (pulsación larga) | eliges Termux para la búsqueda por voz de Android | leída como root, la configura el instalador |
| Tecla lateral | no | sí |
| Órdenes root con tu confirmación, y su copia | no, código 127 al instante | sí |
| Agentes con su propio número de usuario (`--separation`) | sí, cada uno en su propia app; confirmas cada app en Android | sí, instaladas por root |
| Hooks que ningún agente puede cambiar | con `--separation`: están en las apps; frena errores, no la intención | con `--separation`: pertenecen a root |

**Agentes separados sin root.** `bash install.sh --separation` descarga una pequeña app para cada agente instalado, y Android pregunta si se instala
(hace falta la app Termux de este repositorio). Después cada app pregunta una vez si este Termux puede usarla; ahí también permites el
almacenamiento compartido, la ejecución en segundo plano y, para Claude, el micrófono. Cada agente recibe una copia del invitado en su app, de 1 GB aproximadamente; el invitado
compartido (el de proot-distro, donde todos los agentes corren juntos sin la separación) se queda, y `--no-separation` devuelve tus conversaciones y tu trabajo. La carpeta común `/root/share` está en el almacenamiento compartido, donde otras apps pueden
leerla. Una versión nueva de los hooks es una versión nueva de las apps: el instalador la ofrece y tú la confirmas en Android. Lo que esto no
frena: [SECURITY.md](SECURITY.md).

## Instalación

En una shell de **Termux** (no dentro de proot), actualiza primero todos los paquetes; si pregunta por un archivo de configuración, pulsa Enter. Si no, es posible
que el nuevo `git` no arranque y muestre `CANNOT LINK EXECUTABLE`:

```bash
pkg upgrade -y
```

Después descarga el repositorio e inicia el instalador:

```bash
pkg install -y git
git clone --depth 1 --filter=blob:none --sparse https://github.com/epaper-dev/termux
cd termux
git sparse-checkout set rootbridge
cd rootbridge
bash install.sh
```

`epaper-dev/termux` también incluye las apps de Termux (`app/`, `float/` y otras, unos 110 MB). La descarga «sparse» solo descarga `rootbridge/` (unos 1,5 MB); el instalador no necesita nada más. Para actualizar más adelante basta con `rootbridge update`; no necesita el clon. También puedes usar un simple `git clone --depth 1 https://github.com/epaper-dev/termux`, que descargará todo el repositorio.

El instalador prepara por sí solo y sin preguntar lo que falte: los paquetes de Termux (`pkg install`), el invitado Ubuntu
(`proot-distro install`, una descarga de unos cientos de MB), `python3`, `curl` y los certificados en el invitado, y Claude Code
con el instalador oficial. Si el dispositivo ya lo tiene todo, solo se ejecuta la instalación normal. Tras un fallo, vuelve a
ejecutarlo. Sigue siendo manual: la autorización de root para Termux (tu gestor de root pregunta en la primera petición), abrir
Termux:Boot una vez, poner el widget **Claude** en la pantalla de inicio y el inicio de sesión de Claude (`/login`; el navegador
se abre solo). `--no-setup` no cambia nada de esto y solo indica lo que falta (`--no-deps-check` omite la parte de paquetes,
`--no-guest` la del invitado). `--setup`, la opción de versiones anteriores, se sigue aceptando y no hace nada adicional.

**El modo autónomo está activado por defecto** (`--autonomous yes`): el instalador pone `skipDangerousModePermissionPrompt` en el
`~/.claude/settings.json` del invitado, así que Claude Code no muestra el diálogo de aviso al pasar al modo bypass con
Shift+Tab. No cambia nada más. Claude sigue arrancando en el modo de tu configuración, el modo bypass se ejecuta dentro del
invitado proot y cada comando de root de Android sigue pidiendo confirmación (también en modo bypass). `--autonomous no` deja el
ajuste como está (un valor anterior se mantiene), `--autonomous ask` pregunta en un terminal.

Después inicia Claude Code con el widget **Claude**, o escribe `claude` (alias de `rootbridge attach claude`) en una shell de
Termux. `codex` abre la sesión de Codex y `ubuntu` abre una shell Ubuntu simple. Tras la instalación, ejecuta
`source ~/.bashrc` o abre una nueva ventana de Termux para cargar los atajos.
El primer arranque de Claude crea la sesión: inicia el daemon, ejecuta `claude update` (como máximo una vez cada 6 h) e
inicia Claude Code; los paquetes del invitado se actualizan después en segundo plano (ver abajo). Los arranques
posteriores solo se conectan a ella.
**Las ventanas normales de Termux siguen siendo shells simples** (con los colores cargados): nada se inicia solo. Con
Termux:Boot la sesión se crea en segundo plano tras un reinicio (`rootbridge start --no-attach`). Claude sigue
**arrancando en modo plan** (según tu `settings.json`); pulsa **Shift+Tab** para cambiar a *bypass permissions* (en un
teléfono, con la tecla **S-TAB** que el instalador añade a la fila de teclas extra de Termux, ver abajo).

**Almacenamiento, copia de seguridad y restauración.** Si Termux no tiene acceso a `/sdcard`, el instalador ejecuta
`termux-setup-storage` al empezar (Android pregunta); `openssl` (paquete `openssl-tool`) se instala si falta.
`rootbridge backup` guarda los ajustes y accesos de Termux y del invitado en `/sdcard/backup/termux`: `a.tgz` (ajustes),
`k.enc` (accesos, las configuraciones de rootbridge y los ajustes de git, Claude Code y Codex, cifrados con tu contraseña), `h` (sumas de verificación) y `m` (un
sello hecho con tu contraseña); la copia anterior queda en `previous/`. Qué se guarda está en una lista base
(rootbridge, git, claves SSH del invitado, Claude Code con sus plugins, Codex, OpenCode con su configuración, skills e inicios de sesión, tu voz para Articulino); tus propias líneas van en `~/.config/termux-rootbridge/backup.list` (viaja cifrada dentro de la copia: una restauración en una
instalación nueva la lee primero, así vuelve todo lo que nombra)
(`settings|secret termux|guest RUTA`, `exclude termux|guest RUTA`). `rootbridge restore` comprueba las sumas y el sello
con tu contraseña (otras apps pueden escribir en el almacenamiento compartido; una copia sin sello solo tras escribir
"ja"; un sello ausente, vacío o ilegible se rechaza; una copia antigua sin sello solo con `--legacy`), muestra qué va dónde, pregunta y luego copia, nunca a través de un enlace; no se ejecuta nada de la carpeta. Con los agentes separados, cada uno entrega y recibe sus propios archivos con su propio número de usuario; lo que solo nombra tu propia lista y ningún agente tiene (por ejemplo una clave de firma en `/root`) sale del invitado compartido y vuelve allí (para restaurar, todas las sesiones deben estar cerradas), y una copia sirve en ambos sentidos, con y sin separación. En una instalación nueva con copia, el instalador pregunta junto
con las demás preguntas si debe restaurarla al final.

**Las conversaciones y las carpetas de trabajo** solo se incluyen si lo pides, porque son grandes: `rootbridge backup --chats` guarda las
conversaciones de Claude Code, Codex y OpenCode, `--work` las carpetas de trabajo, con y sin root. Cada agente recibe para ello un archivo
propio, cifrado con tu contraseña (`chats-claude.enc`, `work-claude.enc` …), junto a los demás; una copia posterior sin estas opciones no los
toca, y conservan su contraseña (`restore` la pide si la nueva no sirve). Todas las sesiones deben estar cerradas. `rootbridge restore` pregunta por cada una, `rootbridge restore --chats --work` trae solo eso.
No se sobrescribe nada: un proyecto que ya está en la carpeta de trabajo va al lado, a `aus-sicherung-<hora>/`; una conversación que ya
existe se queda (las que faltan se añaden también a las bases de datos de Codex y OpenCode, si la versión coincide), o dejas que se sustituya, y la anterior queda en `~/.rootbridge-vor-wiederherstellung`.
La carpeta de trabajo común de una instalación sin separación pasa a Claude cuando los agentes están separados; si Claude no está allí, a
otro agente (`restore` pregunta si hay varios). En una instalación nueva el instalador indica al final la orden para ello; antes el invitado aún no está listo.

**Qué vuelve** lo eliges tú: `rootbridge restore` numera lo que restauraría, pregunta si se lleva la configuración del
dispositivo (archivo del dispositivo, fila de teclas de Termux y, en la configuración, el dispositivo, sus teclas, el
phantom process killer y el nombre en Remote Control; en otro dispositivo di que no: vuelven los accesos y el dispositivo
conserva la suya) y qué números se quedan fuera. `--no-device` deja fuera la configuración del dispositivo sin preguntar.

**Ubuntu o Debian como invitado** (`--distro ubuntu|debian`): en un dispositivo sin invitado el instalador pregunta una
vez (Enter: Ubuntu) y guarda `DISTRO` cuando el invitado ya está; el widget lleva su nombre. `ubuntu` y
`debian` abren cada uno la shell de ese invitado, y la del otro si no está instalado. Con un invitado instalado, `--distro` cambia: las sesiones terminan, el
invitado anterior se queda (se vuelve con `--distro` y su nombre, se elimina con `proot-distro remove NOMBRE`) y en una
terminal el instalador ofrece llevarse sus ajustes y accesos (una copia en `/sdcard/backup/termux-NOMBRE`, restaurada en
el nuevo invitado, con la selección de arriba) y la carpeta de trabajo (copiada si en el nuevo invitado está vacía) con las conversaciones de Claude Code (las que
faltan en el nuevo invitado, con la misma ruta de la carpeta de trabajo). En
un invitado sin uutils (Debian) los paquetes de coreutils no se retienen en las actualizaciones.

**Preguntas al principio.** El instalador hace todas sus preguntas al empezar, antes de instalar nada; después sigue
sin preguntar. En una shell interactiva de Termux cada pregunta aparece una sola vez: la respuesta queda en la
configuración de Termux y su opción la cambia después: Claude Code (`--claude`/`--no-claude`), Codex
(`--codex`/`--no-codex`; con los dos instalados, Codex revisa cada commit de Claude Code), el **idioma**
(`--language de|en`: el idioma de Claude Code, los textos de su CLAUDE.md y la voz que lee), el nombre del dispositivo
(`--remote-name NAME`), la **lectura en voz alta** (`--speak`/`--no-speak`) y el **dictado** (`--voice`/`--no-voice`)
por separado, las teclas de push to talk (solo con dictado) y el **phantom process killer** de Android
(`--phantom-killer-off`/`--phantom-killer-on`, necesita root). Este termina los procesos hijos de una app por encima de
32 («Trimming phantom processes»), entre ellos tmux con las sesiones. Desactivado, el instalador ejecuta
`rootbridge phantom-killer off` como root en cada ejecución (una actualización de Android puede revertirlo). Para que
Android no lo revierta solo, deja además de cargar ajustes del sistema a distancia (`device_config`), en todo el
teléfono; `on` lo deshace;
`rootbridge phantom-killer on|status` también funcionan a mano. Sin root: Opciones de desarrollador, «Inhabilitar
restricciones de procesos secundarios». Cada pregunta dice si necesita root. Con **solo lectura en voz alta** PulseAudio no abre ningún micrófono y el
invitado no puede cargar ninguno (no se pueden cargar módulos). Sí puede escuchar lo que los programas de Termux reproducen
por PulseAudio, en la práctica solo la propia lectura; las apps de Android, como los reproductores de música, no pasan por él.

Opciones: `--no-setup`, `--no-guest`, `--no-boot`, `--no-migrate`, `--no-colors`, `--no-widgets`, `--no-extra-keys`, `--autonomous yes|no|ask`,
`--remote-name NAME`, `--apt-upgrade 6h|<N>h|daily|always|off`, `--no-apt-upgrade`, `--claude-update 6h|<N>h|daily|always|off`,
`--no-claude-update`, `--codex-update 6h|<N>h|daily|always|off`, `--no-codex-update`, `--no-claude`, `--no-codex` (`--claude` / `--codex` vuelven a activar una herramienta, ver [Codex junto a Claude Code](#codex-junto-a-claude-code)), `--cross-session` / `--no-cross-session` (ver [Mensajes de tus otras sesiones](#mensajes-de-tus-otras-sesiones)). El instalador es idempotente, hace copia de seguridad de lo que modifica y migra el antiguo puente
con ventana emergente de la v1 si lo encuentra.

**Widgets.** Con la app Termux:Widget tienes cuatro accesos directos: **Claude** (conectarse a la sesión de Claude Code), **Claude neu** (una conversación nueva en lugar de la actual, pregunta antes), **Codex** (la ventana de Codex, ver
[Codex junto a Claude Code](#codex-junto-a-claude-code)) y **Ubuntu** o **Debian** (una shell simple del invitado; una para cada uno si ambos están instalados). El instalador los coloca en
`~/.shortcuts` junto con el icono del widget (`termux/shortcuts/icons/widget.png`, copiado a `~/.shortcuts/icons/<nombre>.png`,
el mismo para todos; `tools/make-widget-icon.py` lo genera a partir del logotipo `termux/shortcuts/icons/logo.png`). El icono
de colores de la versión anterior (`icons/legacy/widget-colour.png`) también se reemplaza por él. Los iconos
neutros `>_` de versiones anteriores (`termux/shortcuts/icons/legacy`) se reemplazan por él; cualquier otro icono que ya
exista nunca se reemplaza, así que puedes poner allí tu propio PNG; con los nombres anteriores («Claude Code» /
«Ubuntu Shell», «Claude >_» / «Ubuntu >_») un icono existente pasa al nombre nuevo y se eliminan los scripts antiguos.
Las copias de seguridad de los scripts de widgets y de arranque van a `~/.rootbridge/backups` (Termux:Widget lista cada
archivo de `~/.shortcuts` y Termux:Boot ejecuta cada archivo de `~/.termux/boot`). `--no-widgets` omite todo esto.

**Teclas extra.** El teclado de un teléfono no tiene Shift+Tab, y Claude Code cambia con él su modo de permisos (plan,
auto, bypass). Por eso el instalador configura la fila de teclas extra de Termux en `~/.termux/termux.properties` (dentro de
un bloque marcado; antes se hace una copia del archivo y después Termux recarga su configuración): dos filas de seis teclas,
`ESC` `CTRL` `S-TAB` `BKSP` `↑` `ENTER` y `KEYBOARD` `/` `TAB` `←` `↓` `→`. **S-TAB** envía Shift+Tab; **TAB** completa
comandos slash y archivos `@`. **KEYBOARD** muestra u oculta el teclado en pantalla (un teclado
oculto no vuelve a aparecer por sí solo; `ENTER`, las flechas, `ESC` y `S-TAB` siguen respondiendo a preguntas y menús).
Deslizar hacia arriba sobre `←` da `HOME` y sobre `→` da `END`. El mismo
bloque pone `volume-keys = volume`: las teclas de volumen cambian el volumen también con Termux delante (si no, Termux las usa
como CTRL y FN). Una fila propia (una línea `extra-keys` fuera de
nuestro bloque) nunca se sustituye; el instalador solo indica qué tecla añadir a mano (plantilla:
`termux/extra-keys.snippet`). `--no-extra-keys` omite todo esto y `uninstall.sh` elimina el bloque. Los colores de la fila
los fija Termux y no se pueden cambiar desde aquí.

**Conversación nueva.** Claude Code siempre continúa la última conversación. Una nueva empieza con `/clear`, o con el widget **Claude neu** o
`rootbridge new`: tras una pregunta termina la conversación actual y Claude Code arranca de cero en la misma ventana, con una sesión nueva de Remote Control
con el nombre del dispositivo (`/clear` conserva la antigua con su título). `/resume` recupera la conversación anterior.

**Fin de la sesión.** `/exit` (o Ctrl+C) en Claude Code lo termina todo: la ventana y la sesión de tmux se cierran,
`rootbridge attach` vuelve, y la ventana de Termux abierta por el widget **Claude** se cierra con ellas. No terminas en
la shell de Ubuntu. Solo si Claude Code termina con un código de error, la shell del invitado se queda abierta con un
aviso, para que el mensaje siga siendo legible (también cuando `claude` no está instalado).

**Actualizaciones de paquetes en el invitado.** Activadas por defecto: al iniciar un programa, `rootbridge` inicia también
`rootbridge-apt` en una sesión de tmux propia (`ubuntu-apt`, visible con `tmux attach -t ubuntu-apt`). Espera dos minutos y a
las actualizaciones de los programas, y después ejecuta `apt-get update` y `apt-get -y upgrade`, como máximo una vez cada
6 h tras un éxito (`APT_UPGRADE=6h`; p. ej. `12h` cambia el intervalo, `daily` = 24 h). Nunca retrasa el arranque y sigue
cuando el programa termina o tras `rootbridge stop`. Solo la descarga tiene
un límite de tiempo (`APT_TIMEOUT`, 600 s): dpkg nunca se interrumpe a medias. Lo que una ejecución interrumpida (reinicio,
Termux cerrado) dejó a medio instalar se repara primero. Si una ejecución no tuvo éxito, el siguiente arranque de un
programa lo avisa. Dos salvaguardas importan en proot-distro con
Ubuntu 26.04: dpkg recibe `-o DPkg::Path` incluyendo `/usr/local/bin`, porque los coreutils de uutils necesitan allí los
enlaces simbólicos con nombres GNU (si no, los scripts de mantenimiento abortan con «Security violation»), y los
paquetes de coreutils (`APT_HOLD`) se mantienen retenidos, porque actualizar el propio binario multicall rompe el
invitado. Registro: `/var/log/termux-rootbridge-apt.log` en el invitado; cada ejecución termina con una línea
`Ende: ok` (o el motivo), y una ejecución sin ella fue interrumpida; paquetes retenidos: `apt-mark showhold`. Se
desactiva con `bash install.sh --no-apt-upgrade` (se guarda en la configuración de Termux como `APT_UPGRADE`, de modo
que las instalaciones posteriores lo conservan, también con un invitado nuevo), o se ejecuta en cada arranque con
`--apt-upgrade always`. A mano: `rootbridge-apt` en el invitado. Todo lo instalado con `apt` queda cubierto, también `nodejs` y `npm` si los
añades; los paquetes globales de `npm -g` no. Claude Code es un binario nativo que `claude update` sustituye sin npm. Un
valor que ya está en `/etc/termux-rootbridge.conf` se conserva al instalar sin la opción; cambia un `daily` anterior una
vez con `bash install.sh --apt-upgrade 6h --claude-update 6h`.

**Espacio en disco en el invitado.** Claude Code y Codex conservan cada versión descargada (de 350 a 470 MB cada una):
`rootbridge-update` borra las antiguas en cada arranque y conserva la versión en uso y la otra más reciente (vuelta
atrás). Además, bajo proot los enlaces duros de `rust-coreutils` se desempaquetaron como unas 115 copias de un programa
de 10 MB (1,2 GB): el instalador del invitado convierte cada nombre que también tiene GNU coreutils en un enlace al
programa GNU (los 11 nombres solo de uutils, como `b3sum`, conservan su copia). `apt-get install --reinstall
rust-coreutils` recupera las copias. En total se liberan unos 2,7 GB en un invitado con algunas actualizaciones.

**`claude update`.** Mismas reglas que las actualizaciones de paquetes (`CLAUDE_UPDATE=6h|<N>h|daily|always|off`, por defecto
`6h`): el inicio de la sesión ejecuta `claude update` como máximo una vez cada 6 h tras un éxito (marca
`/var/lib/termux-rootbridge/claude-update-last-success` en el invitado). Una actualización fallida o interrumpida no
deja marca, muestra un aviso y Claude Code arranca igualmente; el siguiente arranque lo intenta de nuevo. Con el valor por defecto,
Claude Code puede ir hasta 6 horas por detrás de la última versión. `bash install.sh --no-claude-update` lo desactiva y
`--claude-update always` lo ejecuta en cada arranque (se guarda en la configuración de Termux como `CLAUDE_UPDATE`, de
modo que las instalaciones posteriores lo conservan, también con un invitado nuevo). Un `claude update` que ejecutes a
mano no crea la marca.

**Los plugins de Claude Code** siguen las mismas reglas (`PLUGIN_UPDATE`, por defecto `6h`; `--plugin-update M`, `--no-plugin-update`), pero en
segundo plano: lo hace un hook al iniciar una sesión (`rootbridge-update --plugins`, registro `/var/lib/termux-rootbridge/plugin-update.log`), y una versión nueva
vale a partir del siguiente arranque. Se trata de todos los plugins
activados, también los tuyos; no de los de claude.ai, los del propio Claude Code ni los de un solo proyecto. Primero se pregunta a Git si un marketplace
tiene algo nuevo, porque volver a cargarlo tarda medio minuto bajo proot. Tras `rootbridge update` o `install.sh` el siguiente arranque lo
comprueba enseguida. `rootbridge status` muestra las versiones y el último éxito. Los plugins son de otros desarrolladores y aquí nadie revisa una
versión nueva antes de que se ejecute: desactiva la actualización si no lo quieres. Codex actualiza sus plugins por sí mismo.

**Colores y tema.** El instalador no escribe ningún archivo de colores. La compilación E-Paper de Termux
(`epaper-dev/termux`) trae un esquema claro y uno oscuro y sigue el modo claro/oscuro del teléfono, así que el terminal es
claro en modo claro y oscuro en modo oscuro sin ningún archivo; `~/.termux/colors-light.properties`, `colors-dark.properties`
y `colors.properties` solo lo sobrescriben. Los archivos de colores que instalaron versiones anteriores (`colors.properties`
con la paleta clara, `colors-light.properties`) se eliminan si siguen exactamente como se instalaron, porque taparían el
esquema integrado; un archivo que hayas cambiado se conserva. `--no-colors` no toca los archivos de colores ni el tema de
Claude Code. El instalador configura `"theme": "custom:epaper"` en el archivo `~/.claude/settings.json` del invitado (las
demás claves se mantienen) y crea el tema **Auto epaper** (`~/.claude/themes/epaper.json`, basado en `light-ansi`, los 16 colores del esquema de Termux;
tu propio archivo se mantiene). La opción `auto` de Claude Code solo elige entre `light` o `dark`, así que Termux notifica
un cambio entre claro y oscuro (DECSET 2031) a tmux, cuyos hooks `client-light-theme` / `client-dark-theme` ejecutan
`rootbridge theme light|dark`: esto cambia el tema base entre `light-ansi` y `dark-ansi` (o
`light-daltonized`/`dark-daltonized`, `light`/`dark` si lo has configurado así). Una sesión
de Claude Code en marcha recoge el archivo de tema modificado y cambia los colores en directo (confirmado en el
dispositivo, sin reiniciar). `THEME_RESTART=on` en `~/.config/termux-rootbridge/config` es solo un recurso para una
versión que no lo haga: reinicia Claude Code con `--continue` (se interrumpe cualquier respuesta en curso).
`THEME_FOLLOW=off` desactiva los hooks. Puedes elegir otro tema en cualquier momento con `/theme`. Cada nueva shell interactiva de Termux ejecuta `termux-reload-settings`, y
también los accesos directos de Termux:Widget antes de conectarse. Otras compilaciones de Termux no traen un esquema claro;
allí copia un esquema a `~/.termux/colors.properties`.

**Nombre fijo en la vista Remote Control** (claude.ai/code): `bash install.sh --remote-name android`. **En un
dispositivo nuevo** (o tras borrar Termux) pasa la opción en la primera instalación, porque aún no hay una
configuración de Termux que pueda recordar el nombre. Después queda guardado allí (`REMOTE_NAME`), así que cada
instalación posterior lo reutiliza sin la opción (también con un invitado nuevo o tras `uninstall.sh`), y el instalador
del invitado escribe `CLAUDE_ARGS="--remote-control android --continue"`. `--remote-control NOMBRE` activa Remote
Control y titula la sesión en la vista Remote Control. Esa sesión de Remote Control se reutiliza tras reinicios y
`/clear` y conserva su nombre, también uno puesto con `/rename`. Para otro nombre basta un único `/rename NOMBRE`.
A propósito no hay `--name`: mostraría el nombre además en el marco del campo de entrada de la ventana de Claude Code.

## Codex junto a Claude Code

`install.sh` instala por defecto **Codex** (el agente de programación de OpenAI) junto a Claude Code. `--no-codex` lo
omite solo en esa ejecución. Una ejecución posterior sin esa opción restaura Codex, su acceso directo de Termux, su widget
y, con Claude Code, el hook de revisión, aunque estuviera guardado `TOOL_CODEX=off`.
`--no-claude` te deja solo Codex: sin Claude Code, sin Managed Settings, sin hooks, sin plugin (la guardia, el plugin
y la revisión previa al commit viven dentro de Claude Code); siempre queda al menos una de las dos herramientas.
La elección de Claude se conserva para instalaciones posteriores (`TOOL_CLAUDE`, se reactiva con `--claude`). `TOOL_CODEX`
guarda la selección actual para los lanzadores. Para restaurar una instalación existente ahora, ejecuta
`bash install.sh --codex` y después `source ~/.bashrc` en Termux o abre una ventana nueva.

* **Instalación.** En el invitado: `git`, `bubblewrap` (`bwrap`) y, con ambas herramientas, `nodejs` con `apt` (el plugin
  necesita Node.js 18.18 o superior), Codex con el instalador autónomo oficial (`chatgpt.com/codex/install.sh`, no
  interactivo, en `~/.local/bin`). El instalador escribe los hooks y declara el plugin en los Managed Settings
  (`extraKnownMarketplaces` con la fuente HTTPS y `enabledPlugins`), sin ejecutar `claude plugin …`.
  Claude Code descarga `codex@openai-codex` al arrancar; necesita red. Si aún no está activo, consulta `/plugin` y ejecuta
  `/reload-plugins` o reinicia Claude Code. El hook previo al commit bloquea los commits hasta que el plugin esté listo.
  Una segunda ejecución no usa la red si ya están los requisitos; instala `bwrap` si falta aunque Codex ya esté instalado.
  `--no-codex`, `--no-claude` y la desinstalación eliminan esta declaración y conservan las de otros plugins.
* **Widget «Codex»** y `rootbridge attach codex`: una sesión de tmux propia (`ubuntu-codex`), en una ventana propia de Termux. Bajo proot la sandbox
  bubblewrap de Codex falla en cada comando (`unsupported host mount`), por lo que Codex se ejecuta por defecto **sin su
  propia sandbox**: el instalador pone `CODEX_ARGS="--dangerously-bypass-approvals-and-sandbox"` en
  `/etc/termux-rootbridge.conf` (tus otros argumentos se conservan); `install.sh --no-codex-bypass` lo quita y recuerda la
  elección (`CODEX_BYPASS`). Codex no tiene root de Android propio: como Claude Code solo llega a root mediante `androidsu`,
  y el daemon te pregunta. El hook gestionado `rootbridge-hook.py` (`/etc/codex/requirements.toml`, sin revisión en `/hooks`;
  un `/etc/codex/requirements.toml` propio no se toca) le dice a Codex cuando has rechazado.
* **Inicio de sesión.** `rootbridge codex-login` ejecuta `codex login` con el traspaso al navegador (`--device-auth` si no
  hay navegador). `rootbridge status` muestra si Codex, su inicio de sesión, el plugin y el hook están en su sitio.
* **Ambos se mantienen al día.** Al arrancar cualquiera de las dos ventanas se ejecuta
  `rootbridge-update`: `claude update` y `codex update`, cada uno como mucho una vez cada 6 h
  tras un éxito (`CLAUDE_UPDATE` / `CODEX_UPDATE` = `6h|<N>h|daily|always|off`, marcas en `/var/lib/termux-rootbridge/`;
  `--codex-update M`, `--no-codex-update`). Si dos sesiones arrancan a la vez, esperan su turno (bloqueo), y un paso fallido
  nunca detiene el arranque. `nodejs` y `git` son paquetes de `apt`, así que `rootbridge-apt` (en segundo plano, ver arriba) los mantiene al día.
* **El plugin** se actualiza con los demás plugins de Claude Code (`PLUGIN_UPDATE`, ver arriba).
* **Revisión antes del commit.** Con ambas herramientas, un hook de los Managed Settings (`codex-precommit-review.py`,
  tiempo límite 1560 s, `onFailure: "block"`) hace que Codex revise cada `git commit` de Claude Code. Una primera línea `ALLOW`
  deja pasar el commit; `BLOCK`, o ninguna respuesta clara, lo detiene y entrega los hallazgos de Codex a Claude, que los
  corrige y vuelve a hacer commit. Es un bucle estricto: tras un `BLOCK` el mismo diff nunca pasa, solo un diff modificado
  que Codex apruebe después; un diff aprobado se recuerda. Falla cerrado: sin Codex o sin su inicio de sesión, o si Codex o
  `git` falla, el commit se bloquea. Codex revisa con `codex exec` **sin ninguna herramienta** (sin shell, parches, acceso a
  archivos, web ni servidores MCP; no se lee `~/.codex/config.toml`), porque bajo proot su sandbox no le impide escribir. El
  cambio va en la petición: los diffs (staged y unstaged), los archivos nuevos y, mientras quepan en 600.000 caracteres, los
  archivos cambiados. Un cambio mayor, un archivo nuevo que no se puede mostrar (un enlace, más de 1 MB) o una llamada a una
  herramienta de Codex bloquea el commit. Interruptor de emergencia, solo para ti: `rootbridge codex-off` / `codex-on`
  (reinicia Claude Code) o `CODEX_PRECOMMIT=off` en el entorno con el que arranca Claude Code. **Mientras no hayas iniciado
  sesión en Codex, todos los commits de Claude Code quedan bloqueados.** El hook descompone el comando como una shell y revisa un `git commit` que se ejecuta (también tras `cd`, con
  `git -C`, tras `sudo` / `env` / `time`, dentro de `bash -c '…'` y `$(…)`); el texto entre comillas o en heredocs no cuenta.
  No reconoce alias de git (`git ci`) ni scripts que hacen commit, y la revisión mira todo el árbol de trabajo
  (staged y unstaged, cambios binarios incluidos) y, si el mismo comando ejecuta `git add`, los archivos sin seguimiento
  que ese `git add` puede incorporar (no aparecen en ningún diff): los que nombran sus rutas, tal como git los asocia, o
  todos si no se puede saber (`git add -A`, una variable, `$(…)` o un patrón como `*.py` en los
  argumentos, `xargs`, una variable `GIT_` en el comando).
  Codex solo bloquea por gravedad alta (un fallo que rompe algo, una vulnerabilidad, un secreto, pérdida de datos, un
  error silenciado); lo menor llega como notas tras `ALLOW`. La revisión ve el árbol de trabajo tal como está al empezar
  el comando: lo que el mismo comando cambia antes del commit (`sed -i … && git commit -a`, un script de compilación) no
  queda cubierto.
  Codex revisa con esfuerzo `high` dentro de un presupuesto de 1500 s desde el inicio del hook (el tiempo límite del hook,
  1560 s, queda por encima, porque el corte propio de Claude Code termina un hook sin veredicto). Cada llamada a `git` tiene
  un límite de tiempo y de tamaño, el registro es privado (0600), se rota y no contiene argumentos de comandos, y lo que
  llega a Claude se limpia de caracteres de control, se acorta y se marca como texto ajeno. Por dispositivo, el entorno con
  el que arranca Claude Code puede fijar `CODEX_PRECOMMIT_TIMEOUT_S` (60-3000), `CODEX_PRECOMMIT_ATTEMPTS` (1-5),
  `CODEX_PRECOMMIT_GIT_TIMEOUT_S` (1-300) y `CODEX_PRECOMMIT_EFFORT` (`none` a `xhigh`, por defecto `high`) y
  `CODEX_PRECOMMIT_MODEL` (por defecto: el modelo Sol más nuevo con ese nivel de la lista de modelos de Codex
  `~/.codex/models_cache.json`, si no `gpt-6.1-sol`); sube el tiempo límite del hook en
  los Managed Settings junto con el presupuesto.
* **Datos.** El diff, los archivos cambiados y los archivos nuevos que el commit puede incorporar van a OpenAI, con la cuenta
  con la que iniciaste sesión. Durante la revisión Codex no lee nada más.

## OpenCode como tercera herramienta

`install.sh --opencode` añade **OpenCode** (desactivado por defecto; se pregunta una vez, se guarda como `TOOL_OPENCODE`,
`--no-opencode` lo quita de nuevo). Tiene una ventana de Termux y una sesión de tmux propias, `ubuntu-opencode` (widget
**OpenCode**, `opencode`, `rootbridge attach opencode`).

* **Instalación.** `setup-guest.sh` ejecuta el instalador oficial de OpenCode 2 (`opencode.ai/v2/install`, con
  `--no-modify-path`) en `~/.opencode/bin`, también en lugar de un OpenCode 1; el bloque de `~/.bashrc` del invitado pone el `PATH`. Inicio de sesión: `/connect` en la ventana de OpenCode.
* **Actualizaciones.** `rootbridge-update` compara al iniciar una sesión, como mucho cada 6 h, la versión instalada con la más
  nueva y vuelve a ejecutar el instalador si hay una nueva (`opencode upgrade` no actualiza nada en OpenCode 2)
  (`OPENCODE_UPDATE`, `--opencode-update M`, `--no-opencode-update`); la comprobación propia de OpenCode está desactivada.
* **Pautas.** Con `--guidelines` el bloque de calidad de código y números de versión también va a `~/.config/opencode/AGENTS.md`.
* **Quién revisa los commits.** `--reviewers codex|opencode|codex,opencode` (se guarda como `REVIEWERS`) elige quién revisa
  cada `git commit` de Claude Code. Con `codex,opencode` revisa Codex, y solo cuando avisa de que ha agotado su cuota revisa
  OpenCode en su lugar: con el modelo fijado en OpenCode, o con el primero que responda de los de
  `OPENCODE_REVIEW_MODEL` en la configuración del invitado (`proveedor/modelo`, separados por comas;
  `CODEX_PRECOMMIT_OPENCODE_MODEL` gana). El cambio va al proveedor de ese modelo, y los modelos gratuitos pueden guardarlo o
  entrenar con él. Cualquier otro fallo de Codex bloquea el commit. Los rechazos no se recuerdan: con la cuota agotada, OpenCode puede aprobar
  un diff que Codex rechazó antes. Con Claude Code,
  Codex y OpenCode instalados, el instalador pregunta una vez. Sin Codex revisa OpenCode. OpenCode revisa con un agente
  propio sin shell que solo lee una instantánea del hook: los diffs (staged y unstaged) y los archivos cambiados en su
  estado nuevo. Los enlaces, los archivos de más de 1 MB y los archivos de instrucciones (`AGENTS.md`, `CLAUDE.md`,
  `CONTEXT.md`, que OpenCode adjuntaría como instrucciones) quedan fuera, así un enlace del repositorio no puede enviar un
  archivo de otro sitio al proveedor; sus cambios se revisan en el diff. No carga
  la configuración ni los plugins del repositorio revisado. El modelo viene de la configuración de OpenCode, o de
  `CODEX_PRECOMMIT_OPENCODE_MODEL=proveedor/modelo`. Falla cerrado como con Codex: sin inicio de sesión la revisión bloquea.
  Interruptor de emergencia: `rootbridge review-off` / `review-on` (los nombres antiguos `codex-off` / `codex-on` siguen valiendo).
* **Datos.** El diff y lo que OpenCode lea en el árbol de trabajo van al proveedor con el que iniciaste sesión en OpenCode.

## Plugins AutoMode y Brewmod

`install.sh --mods` (desactivado salvo que se elija; con Claude Code el instalador pregunta una vez, por defecto sí, se guarda
como `MODS`, `--no-mods` lo desactiva) hace que Claude Code cargue dos plugins al arrancar: [AutoMode](https://github.com/mralexivy/AutoMode)
y Brewmod (`brewmod-plan-effort` de [claude-brewcode](https://github.com/kochetkov-ma/claude-brewcode)). Ambos se declaran en
la configuración gestionada como marketplaces por https, Rootbridge los actualiza (`PLUGIN_UPDATE`, ver arriba); nada de ellos está en este
repositorio y siguen la rama por defecto de sus repositorios. Sus opciones (`pluginConfigs` en
`~/.claude/settings.json`) se escriben donde aún no hay ninguna; lo que cambiaste se queda. Sustituyen la elección
automática del esfuerzo de versiones anteriores (effort-router): `install.sh` quita su declaración y su línea de
configuración (`EFFORT_AUTO`).

La configuración gestionada hace además que Brewmod se ejecute después de todos los demás plugins (`appendPlugins`; tus propias entradas se
quedan). Si no, AutoMode toma el esfuerzo que Brewmod sube en el modo de planificación por una elección tuya y deja de elegirlo. Sin root y con
agentes separados esta configuración está en la app de Claude, así que allí llega con la versión 8 de las apps.

## Mensajes de tus otras sesiones

`install.sh --cross-session` (desactivado por defecto; con Claude Code el instalador pregunta una vez, se guarda como
`CROSS_SESSION`, `--no-cross-session` lo desactiva) permite que tus otras sesiones de Claude Code, también en otros
equipos, envíen mensajes a esta sin preguntar: `crossSessionInbound: "accept"` e `isolatePeerMachines: false` en
`~/.claude/settings.json`. Si no, Claude Code retiene esos mensajes hasta que los apruebas mientras esta sesión omite
los permisos. Un mensaje puede dirigir esta sesión: actívalo solo si confías en todas esas sesiones. Las peticiones de
root te siguen preguntando.

## Uso diario

| Comando (Termux) | Qué hace |
|---|---|
| `rootbridge start` | daemon + sesión; `--no-attach` la crea en segundo plano (Termux:Boot lo ejecuta tras un reinicio) |
| `claude` / `rootbridge attach claude` | abrir la sesión de Claude Code o conectarse a la sesión activa (widget **Claude**) |
| `rootbridge new` | una conversación nueva con Claude Code en lugar de la actual (widget **Claude neu**; pregunta antes) |
| `codex` / `rootbridge attach codex` | conectarse a la sesión de Codex `ubuntu-codex` (widget **Codex**; se crea si falta), en una ventana propia de Termux |
| `ubuntu`, `debian` / `rootbridge shell [ubuntu\|debian]` | shell simple del invitado en este terminal (inicia el daemon para `androidsu`, pero no Claude Code ni una sesión de tmux; widgets «Ubuntu» y «Debian»). Sin nombre: el invitado de los agentes |
| `rootbridge attach` | abrir la herramienta predeterminada: Claude Code, o Codex si Claude Code no está instalado |
| `rootbridge status` | todo en una orden: el número de esta Rootbridge, qué está en marcha, la protección (con agentes separados intenta, como cada uno de ellos, cambiar los archivos protegidos, igual que `protect check`; tarda unos segundos), las apps de los agentes con su número, los programas y los inicios de sesión (con agentes separados, los del home de cada uno; mira si hay un inicio de sesión, no si sigue siendo válido), la voz y las últimas líneas de auditoría. Lo que te necesita lleva un `!` y aparece otra vez al final bajo «Zu tun» (por hacer) |
| `rootbridge root-restore [ID]` | archivos guardados antes de un comando root: listarlos, o ver una copia y recuperarla |
| `rootbridge agents-install [--yes] [CARPETA]` | las pequeñas apps (`rootbridge-agent-<nombre>.apk`, firmadas con la clave del conjunto de versiones; sin `CARPETA` descarga las de esta versión (`agents-apk/prebuilt`)) que dan a Claude Code, Codex y OpenCode un número de usuario con red y almacenamiento compartido: pregunta (con `--yes` no) e instala como root las que faltan. Sin root Android pregunta por cada una, y solo la reciben los agentes de esta instalación |
| `rootbridge agents-renew NOMBRE\|--check\|--update` | pone la app actual en lugar de la instalada de un agente separado y pasa sus archivos al nuevo número de usuario que Android asigna cuando cambia la clave de firma (pregunta, root; un agente por llamada; sin sesiones abiertas; antes, una copia de seguridad). Una ejecución interrumpida continúa en la siguiente. `--check` solo dice qué apps están anticuadas. `--update` instala encima las apps más nuevas con la misma clave de firma; el número y los archivos se quedan (el instalador también lo hace). Una app instalada más nueva que la de esta Rootbridge se queda |
| `rootbridge agents-uninstall NOMBRE\|--all` | quita las pequeñas apps de los agentes del teléfono (pregunta, root; se rechaza para un agente que aún corre separado: antes `separation off`) |
| `rootbridge separation setup` | copia el invitado a `/data/local/rootbridge`, donde lo posee el root de Android: allí ningún agente puede cambiar un programa, un hook ni un ajuste. La carpeta de trabajo antigua `/root/work` pasa a Claude en su primer arranque, cada agente recibe un home y una carpeta de trabajo propios con su número de usuario (todos comparten `/root/share`), y se copian proot y sus bibliotecas. Pregunta antes, exige que no haya sesiones; el invitado compartido queda como vuelta atrás (se repite tras instalar más apps). Sin root cada agente recibe su propia copia, en su app |
| `rootbridge separation off\|on [--keep-work\|--take-work] [--yes]`, `separation work\|remove [--discard-work]` | `off` hace que los agentes corran otra vez en el invitado compartido y se lleva lo que hicieron; `on` vuelve al invitado separado y se lleva lo nuevo del compartido, con y sin root: para cada agente sus conversaciones, memoria, planes, ajustes e inicios de sesión (Codex conserva el inicio de sesión de su invitado separado), para Claude también `/root/work`; ni programas, ni cachés, ni hooks. Vale el archivo más nuevo y no se borra nada; lo sustituido queda en `/root/.rootbridge-vor-rueckfuehrung/<hora>/` (`off`) o `/root/.rootbridge-vor-hinweg/<hora>/` (`on`). Si ambos lados cambiaron el trabajo, la orden se detiene: `--keep-work` deja la carpeta de trabajo del destino como está, `--take-work` la sustituye (la anterior va a la copia). `work` copia las carpetas de trabajo de todos los agentes al invitado compartido (`/root/work-from-<agente>`), `remove` borra el invitado separado (pregunta, solo tras `off`; no mientras quede trabajo en él, tampoco en las copias de `on`, salvo con `--discard-work`) |
| `rootbridge update` | busca en `main` una Rootbridge más nueva, la descarga (con suma de comprobación), termina las sesiones tras preguntar y ejecuta su instalador; después `guest` y `apt` para los agentes separados. Con y sin root |
| `rootbridge update guest\|apt` | solo los agentes separados: `guest` les lleva los programas, hooks y ajustes de esta Rootbridge, `apt` actualiza los paquetes de su invitado. No puede haber ninguna sesión en marcha |
| `rootbridge agent-run <agente> <comando>` | interno: lo que ejecuta una ventana de tmux tras `rootbridge separation setup`. Root prepara el home y la carpeta de intercambio del agente, y `su` arranca el invitado con el número de usuario del agente (véase `rootbridge start`) |
| `rootbridge login <server>` | `claude mcp login <server>` con traspaso al navegador |
| `rootbridge codex-login` | `codex login` con traspaso al navegador (`--device-auth` sin navegador). Agentes separados: un inicio de sesión para Codex y otro para la revisión de los commits de Claude; pregunta antes de repetir uno guardado |
| `rootbridge stop [--yes]` | termina los agentes, las shells abiertas del invitado (`rootbridge shell`) y el daemon, y espera a que las sesiones terminen. En un terminal dice qué está en marcha y pregunta antes; `--yes` no pregunta |
| `rootbridge guard-off` / `guard-on` | interruptor de emergencia para los hooks. Agentes separados: con root cambia también su copia (como `update guest`; no puede haber ninguna sesión abierta); sin root los hooks están en las apps y siguen activos |
| `opencode` / `rootbridge attach opencode` | conectarse a la sesión de OpenCode `ubuntu-opencode` (widget **OpenCode**; con `--opencode`) |
| `rootbridge review-off` / `review-on` | interruptor de emergencia de la revisión previa al commit (reinicia Claude Code; también `codex-off` / `codex-on`). Agentes separados: con root como `guard-off`, sin root a partir del siguiente inicio |
| `ptt start` / `stop` / `toggle` / `status` | pulsar para hablar: pulsa una tecla en la ventana de Claude Code para `/voice` (ver abajo) |
| `rootbridge voice start\|stop\|status\|grant` | PulseAudio y micrófono para `/voice`; `grant` da a Termux el permiso de micrófono de Android (root) |
| `rootbridge voice headset` | sin root: muestra la pregunta de Android sobre qué app recibe la tecla del auricular con el teléfono bloqueado |
| `rootbridge voice speak on\|off\|toggle\|stop\|status` | leer las respuestas en voz alta sí o no (`off` también termina la lectura en curso), `stop` solo la termina ahora |

Dentro de Claude Code no cambia nada: pide lo que quieras. Cuando Claude necesita root, ejecuta
`androidsu '<comando>'` y aparece una confirmación que muestra exactamente ese comando. Cada decisión queda en
`~/.rootbridge/audit.log`.

### Dictado por voz (`/voice`) y pulsar para hablar

Activado por defecto; `--no-voice` lo omite (se guarda como `VOICE`, una reinstalación conserva la elección). Necesita Claude Code. El instalador prepara:

* **`sox`** en el invitado (`rec`, con el que graba Claude Code) y **PulseAudio** en Termux. PulseAudio escucha solo en `127.0.0.1`, admite un cliente solo con su cookie
  (privada de Termux; el invitado recibe `PULSE_COOKIE`) y lleva el micrófono del teléfono (`~/.config/pulse/default.pa`: el archivo propio de Termux más la fuente del micrófono y 200 % de ganancia, porque la
  fuente «reconocimiento de voz» de Android suena baja). Arranca con la sesión (`rootbridge start` / `attach`); un `default.pa` propio se conserva.
  La sesión toma también el wake lock de Termux, para que una tecla funcione mientras el teléfono duerme; gasta algo de batería, y la notificación de Termux lo libera.
* **Ajustes de Claude Code**: `~/.claude/keybindings.json` recibe `meta+k` = `voice:pushToTalk` y `~/.claude/settings.json` recibe
  `"voice": {"enabled": true, "mode": "tap"}`. Ambos solo donde aún no has decidido nada (una asignación existente de la acción o un valor `voice` se conservan).
  `tap` encaja con ambos disparadores: la tecla lateral inicia al pulsar y envía al soltar; la pulsación larga de Inicio inicia y la siguiente envía
  (Android no avisa al soltar, así que entre medias hablas con las manos libres). Para iniciar, el campo de entrada debe estar vacío. `/voice hold`
  sigue funcionando con `ptt`, pero con la tecla lateral una pulsación corta se corta (las repeticiones empiezan 1,2 s después), y la pulsación larga de
  Inicio deja entonces el texto en el campo de entrada en lugar de enviarlo.
* **`ptt`**: `ptt start` pulsa la tecla por ti, `ptt stop` la suelta. `ptt toggle` inicia o detiene en una sola llamada (lo que ejecutan la pulsación larga de Inicio y el icono del lanzador). `ptt` sigue el modo de
  `/voice` de Claude Code (`PTT_MODE=auto`, el valor por defecto: lee `voice.mode` de los ajustes del invitado). En el modo `hold` repite Alt+K cada
  50 ms, como una tecla mantenida (Claude Code da la tecla por soltada si en 200 ms no llega nada, por eso cada ronda solo inicia `tmux`; las repeticiones empiezan `PTT_WARMUP` ms (1200) después de la primera
  tecla, porque entonces Claude Code inicia su grabador, y un temporizador de liberación que cae en ese momento termina la grabación una y otra vez; todas las teclas pasan por un cliente `tmux -C`, y si termina el grabador `rec` de Claude Code, las repeticiones paran), y solo tu propio
  `stop` termina la grabación; sin parada, las repeticiones terminan tras `PTT_MAX` segundos (120). En el modo `tap`, `start`, `stop` y `toggle` pulsan una vez
  y Claude Code decide: la primera pulsación inicia (la entrada debe estar vacía), la siguiente detiene y envía. `ptt` solo pulsa una tecla en una ventana de tmux (`PTT_TARGET`, por defecto
  `ubuntu:claude`; `PTT_KEY`, por defecto `M-k`) y sirve para cualquier programa que escuche una tecla. Un pitido agudo corto indica
  que la grabadora de Claude Code está en marcha (el micrófono está abierto, habla ya), uno más grave que terminó (`PTT_BEEP=off` en la
  configuración de Termux los desactiva).
* **Permiso de micrófono de Android** para Termux (un permiso en tiempo de ejecución: desaparece con cada nueva instalación de la app; las apps de Termux comparten
  un id de usuario y solo la **app Termux:API** declara `RECORD_AUDIO`, así que debe estar instalada). Necesita root:
  en un terminal el instalador lo pide (el gestor de root pregunta) y lo omite si el micrófono ya funciona; en una ejecución por script solo muestra
  el aviso. `rootbridge voice grant` lo concede en cualquier momento, `rootbridge voice status` muestra PulseAudio y el micrófono,
  `rootbridge voice start|stop` controlan el servidor de audio a mano.
* **Lectura en voz alta**: **Piper**, una salida de voz local sin red (en el invitado en `/opt/piper`, voz `de_DE-kerstin-medium`), lee las
  respuestas de Claude, o Articulino con tu propia voz una vez grabada (ver abajo). Un hook Stop en los managed settings le pasa cada respuesta, sin bloques de código, tablas, URL ni marcas de Markdown;
  el sonido va por el mismo PulseAudio que el micrófono. Un hook PreToolUse lee además las notas breves de Claude entre dos llamadas a
  herramientas («Ich baue jetzt …»), cada una una vez, desde el registro de la sesión. Los textos se leen uno tras otro. Enviar un prompt nuevo no la corta; la siguiente
  respuesta va después. Cuando arranca `ptt` (pulsación larga en Inicio, tecla lateral) y mientras Claude Code graba, la lectura se pausa (si no,
  el micrófono grabaría la voz) y luego sigue donde se quedó. Tras la
  instalación la lectura está activada. Se cambia con el widget **Vorlesen** (sí/no, con un aviso; no también termina la lectura en curso) y
  el widget **Stopp** (silencio ahora), ambos en `~/.shortcuts/tasks/` (se ejecutan en segundo plano), o con
  `rootbridge voice speak on|off|toggle|stop`. Un prompt que es una frase de parada («Beende die Sprachausgabe», «Stoppe die Sprachausgabe», «Hör auf zu reden», «Beende das Vorlesen», «Stop reading aloud», «Stop the speech», «Stop talking now»; dicha o escrita, sin importar mayúsculas ni signos) termina la lectura y lo que espera al instante y no llega a Claude. Dictada se envía sola (varias palabras); la pulsación de push to talk ya pausa la lectura mientras tanto. «Schalte die Sprachausgabe aus» / «Turn speech off» desactiva la lectura (como `rootbridge voice speak off`), «Schalte die Sprachausgabe ein», «Starte das Vorlesen» / «Turn speech on» la vuelve a activar. «Lies weiter vor» / «Fahre mit dem Vorlesen fort» sigue con el último texto desde la frase donde se detuvo, «Wiederhole den letzten Satz» lee esa frase otra vez, «Wiederhole den Text nochmal» el texto entero. Un texto que espera su turno más de 2 minutos se descarta sin leer. `rootbridge voice speak first` lee solo una versión corta de cada respuesta: su primer párrafo entero y la última pregunta más abajo (el archivo
  `~/.rootbridge/speak-first`; la primera instalación con voz lo activa, `SPEAK_SHORT=set` en la configuración lo recuerda), `all` vuelve a leerla entera. Un plan (modo de planificación) siempre se lee entero, pero sin los comandos, rutas y demás código que contiene.
  Para que la versión corta lleve la respuesta, el bloque del instalador en `~/.claude/CLAUDE.md` (plantilla `guest/templates/speech.claude.md`) pide
  primero un resumen de cinco frases como mucho y todas las preguntas al final. Si Claude Code responde en alemán
  (`"language": "german"` en `~/.claude/settings.json`), se usan las plantillas alemanas (`*.de.claude.md`). En el invitado `rootbridge-speak "texto"` lee cualquier texto y `rootbridge-speak --stop` lo
  termina, `rootbridge-speak --record` graba tu voz. Otra voz de Piper: `PIPER_VOICE` (ruta del archivo `.onnx`, con su `.onnx.json` al lado). En el A9 Piper tarda más o menos lo que
  dura el texto; entrega frase a frase.
  Los términos ingleses (Pull Request, Commit, Branch, Hook, …) se pronuncian en inglés: `guest/claude/speak-english.txt` los
  lista con su transcripción fonética en `[[…]]` (formas alemanas como «gemergt» con una grafía alemana, «gemörtscht»); otra palabra: una
  línea allí (palabra, tabulador, sustitución) y de nuevo `install-guest.sh` (sobrescribe la copia instalada junto a `speak.py`).
  **Con tu propia voz:** `setup-guest.sh` instala también Articulino (`/opt/articulino`, unos 230 MB); graba tu voz en el invitado con
  `rootbridge-speak --record` (habla con calma unos 10 s; en una sesión separada de Claude la nueva grabación vale solo para Claude; `rootbridge separation off` la lleva al invitado compartido si es más nueva, `on` no trae ninguna de vuelta). A partir de ahí un pequeño servicio (`speak-server.py`, unos 500 MB mientras
  funciona; termina tras 30 minutos sin texto) lee con tu voz; el primer texto tras su arranque tarda unos 5 s más. Sin grabación o sin
  Articulino lee Piper si está instalado: la configuración lo instala solo cuando falta Articulino, sin micrófono (`--no-voice`), si rechazaste la grabación con «nie» o con `bash install.sh --piper` (uno ya instalado se queda; tras «nie» llega con el próximo `bash install.sh --setup`, que la respuesta indica); hasta la grabación no se lee nada. Si falta la grabación (por ejemplo tras una reinstalación), el arranque de Claude Code la pide: `j` graba en el
  acto, Enter o `n` vuelve a preguntar en el próximo arranque, «nie» ya nunca (el archivo `voice-never` junto a `voice.wav`); sin respuesta Claude Code arranca a los 60 s.
  **Música y llamadas:** mientras lee, el daemon de Termux pide el foco de audio para voz a la Termux:API de este repositorio, así
  Android baja la música (como con una app de navegación) y la vuelve a subir después; durante una llamada no se lee nada, y una llamada
  entrante termina la lectura. Con la Termux:API estándar la música sigue sonando.
  Cada reproductor decide cómo reacciona: en Poweramp «Short Audio Focus Change» (ajustes, Audio, Audio Focus) debe estar activado; en un Xperia (Android 9) entonces hizo una pausa en vez de bajar el volumen.

**Disparadores sin root** (la app Termux de este repositorio, `app/`, muestra «Termux push to talk» a Android; cada uno ejecuta `ptt toggle`: un
solo evento, el primero empieza a hablar y el siguiente lo detiene):
* **Órdenes de voz para la lectura**: estas frases, dichas o escritas (sin importar mayúsculas ni signos), no llegan a Claude;
  Claude Code muestra en su lugar brevemente qué pasó. «Welche Sprachbefehle gibt es» muestra esta lista en Claude Code.
  * Parar (y lo que espera): «Beende die Sprachausgabe», «Stoppe die Sprachausgabe», «Stopp die Sprachausgabe», «Beende die Sprachansage», «Stoppe die Sprachansage», «Stoppe jetzt die Sprachansage», «Beende das Vorlesen», «Stoppe das Vorlesen», «Stopp das Vorlesen», «Hör auf zu reden», «Höre auf zu reden», «Hör auf zu sprechen», «Höre auf zu sprechen», «Hör auf zu lesen», «Höre auf zu lesen», «Hör auf vorzulesen», «Höre auf vorzulesen», «Stop reading aloud», «Stop the speech», «Stop talking now»
  * Seguir (desde la frase interrumpida): «Lies weiter vor», «Lese weiter vor», «Lies bitte weiter vor», «Lies den Text weiter», «Fahre mit dem Vorlesen fort», «Continue reading aloud»
  * Repetir la última frase: «Wiederhole den letzten Satz», «Lies den letzten Satz nochmal», «Lies den letzten Satz noch mal», «Repeat the last sentence»
  * Repetir el texto entero: «Wiederhole den Text nochmal», «Wiederhole den Text noch mal», «Lies das nochmal vor», «Lies das noch mal vor», «Wiederhole die letzte Ausgabe», «Repeat the last text», «Wiederhole den Text», «Lies es nochmal vor», «Lese es nochmal vor», «Lies es noch mal vor», «Lese es noch mal vor», «Lies nochmal vor», «Lese nochmal vor», «Lies noch mal vor», «Lese noch mal vor»
  * Desactivar: «Schalte die Sprachausgabe aus», «Schalte das Vorlesen aus», «Schalte die Sprachausgabe ab», «Schalte das Vorlesen ab», «Sprachausgabe dauerhaft aus», «Turn speech off», «Turn reading off», «Switch speech off»
  * Activar de nuevo: «Schalte die Sprachausgabe ein», «Schalte die Sprachausgabe an», «Schalte das Vorlesen ein», «Schalte das Vorlesen an», «Starte die Sprachausgabe», «Starte das Vorlesen», «Turn speech on», «Turn reading on», «Switch speech on»
  * Leer la última respuesta entera una vez, sin código: «Lies alles vor», «Lese alles vor», «Lies mir alles vor», «Lese mir alles vor», «Lies die ganze Antwort vor», «Lies mir die ganze Antwort vor», «Lies den gesamten Text vor», «Lies mir den gesamten Text vor», «Lese mir den gesamten Text vor», «Read everything aloud», «Read the whole answer», «Lese den kompletten Text», «Lies den kompletten Text», «Lese den kompletten Text vor», «Lies den kompletten Text vor», «Lese den ganzen Text», «Lies den ganzen Text», «Lese den ganzen Text vor», «Lies den ganzen Text vor», «Lies mir den ganzen Text vor», «Lies die komplette Antwort vor», «Read the whole text»
  * Desde ahora siempre respuestas enteras (como `rootbridge voice speak all`): «Lies immer alles vor», «Lies mir immer alles vor», «Lese immer alles vor», «Lies ab jetzt alles vor», «Lies ab jetzt immer alles vor», «Always read everything», «Always read the whole answer»
  * Desde ahora solo la versión corta (como `rootbridge voice speak first`): «Lies nur die Kurzfassung vor», «Lies immer nur die Kurzfassung vor», «Lies ab jetzt nur die Kurzfassung vor», «Lies die Kurzfassung vor», «Lies mir die Kurzfassung vor», «Lese mir die Kurzfassung vor», «Lies nur die Zusammenfassung vor», «Lies nur das Wichtigste vor», «Read only the summary», «Read only the short version», «Always read only the summary»
  * Mostrar esta lista: «Welche Sprachbefehle gibt es», «Zeige die Sprachbefehle», «Zeig mir die Sprachbefehle», «Zeige mir die Sprachbefehle», «Show the speech commands»
  * Escrito es más corto: `/speak on`, `/speak off`, `/speak stop`, `/speak all` (respuestas enteras a partir de ahora), `/speak short` (solo la versión corta a partir de ahora) y `/speak status` (muestra lo que está ajustado).
* **Pulsación larga de Inicio**: Ajustes, Apps, Apps predeterminadas, Asistente digital, «Termux push to talk». Algunos teléfonos no muestran esa
  opción (el Hisense A9 no); la app es un asistente válido de todos modos, y con root lo configuras tú mismo:
  `rootbridge voice assistant on` (se deshace con `off`, se comprueba con `status`). «Forzar detención» de Termux en la información de la
  app le quita el rol, y la pulsación larga ya no hace nada: vuelve a ejecutar `rootbridge voice assistant on`.
* **El icono «Termux push to talk»** en el lanzador, también como botón en la pantalla de inicio y para ajustes que asignan una app a una tecla.

**«Listening» pero sin texto:** un grabador (`rec`) que Claude Code dejó abierto (anthropics/claude-code#110732) se queda con el sonido,
y cada grabación nueva recibe silencio. `ptt start` en modo hold termina ese grabador antes de su primera tecla, y `ptt stop` vuelve a mirar
3,5 s después, para que el micrófono no se quede encendido tras detener.

Los ajustes de accesibilidad del A9 solo ofrecen acciones fijas para su tecla lateral (borrar pantalla, música, inicio, menú, luz de fondo,
nada), ninguna app: para la tecla lateral usa `--sidekey` (abajo).

**Las teclas en la instalación:** en una terminal `install.sh` pregunta por cada tecla aún sin decidir: la tecla lateral (`--sidekey`,
por defecto no), la pulsación larga en Inicio (`--home-key`, por defecto sí) y la tecla del auricular (`--headset`, por defecto sí). La
respuesta se guarda en la configuración (`SIDEKEY`, `HOMEKEY`, `HEADSET`) y las ejecuciones siguientes ya no preguntan; las formas `--no-…`
desactivan una tecla. La misma ejecución lo deja todo listo: un lector para la tecla lateral y otro para la del auricular y el rol de asistente para
Inicio (root; en cada ejecución, por si «Forzar detención» lo quitó). Sin terminal no pregunta y nombra la orden para Inicio.

**Archivo del dispositivo** (`--device ID|none`): dónde está una tecla depende del dispositivo, así que el instalador lo toma de un
archivo en [devices/](devices/README.md), con el nombre del fabricante y el modelo de la partición vendor (`devices/hisense-hlte556n.conf`
para el Hisense A9; una imagen de sistema propia informa nombres propios en `ro.product.*`). En una terminal pregunta una vez si usar el
archivo encontrado (se guarda como `DEVICE`) e instala sus líneas válidas como `~/.config/termux-rootbridge/device.conf`, donde
`sidekey-ptt` y `headset-ptt` leen el dispositivo de entrada y el código de la tecla. Las preguntas por las teclas se mantienen; no
pregunta por una tecla que el archivo no describe. Para un dispositivo sin archivo nombra el archivo que se puede crear. Sin archivo del
dispositivo, los lectores usan los valores del Hisense A9. Cuando pregunta el nombre para Remote Control, propone el `NAME` del archivo
(`hisense-a9`), si no `<fabricante>-<modelo>` del dispositivo, si no `android`.

**Prueba de rendimiento:** antes de las preguntas el instalador mide núcleos, frecuencia, memoria, espacio libre y un breve conteo en
bash. `rootbridge perf` lo muestra de nuevo, con una valoración para la lectura en voz alta, el router S1 y los comandos de voz con
Skejja. En un dispositivo demasiado débil propone «no» para la lectura en voz alta (se puede decir que sí igualmente).

**Tecla lateral del Hisense A9** (`--sidekey`, desactivada por defecto, se guarda como `SIDEKEY`): mantener la tecla lateral = grabar, soltar = parar. El instalador coloca
`sidekey-ptt` en `$PREFIX/bin`; mantiene un `cat` de root sobre `/dev/input/event2` (la tecla, código 766) y llama a `ptt start` / `ptt stop`.
La pulsación corta y la doble siguen con la app E-Ink; ajusta su pulsación larga a «Nothing». `rootbridge start|attach` arrancan el lector (una instancia),
`--no-sidekey` lo elimina. Es un puente hasta que la app E-Ink y la app de Termux lo hagan por sí mismas.
La **tecla de un auricular con cable** alterna (una pulsación larga empieza, suelta y habla, la siguiente pulsación larga envía: la tecla
cortocircuita el micrófono mientras se mantiene; una pulsación corta sigue reproduciendo y pausando la música): un lector propio, `headset-ptt` (`--headset`), lee como root las teclas del conector del auricular (el dispositivo «… Button Jack», `KEY_MEDIA`),
también con el teléfono bloqueado. Toma el dispositivo para sí, de modo que Android ya no ve una pulsación larga (antes la música se
pausaba y reanudaba mientras se mantenía la tecla, y se iniciaba la búsqueda por voz); las pulsaciones cortas y dobles y subir/bajar
el volumen llegan a Android a través de un dispositivo virtual («rootbridge headset»). Cuando el lector termina, el dispositivo vuelve a Android.

**Sin root**, la app Termux de este repositorio recibe la búsqueda por voz que Android inicia con una pulsación larga de la tecla del auricular. En la primera
pulsación larga Android pregunta por la app: elige «Termux push to talk» y «Siempre». Para el teléfono bloqueado y la
pantalla apagada Android pregunta otra vez, pero la pregunta no se ve en la pantalla de bloqueo. Por eso, ábrela en Termux con el teléfono desbloqueado y elige lo mismo (el instalador pregunta si lo quieres y entonces lo hace; a mano, después de `rootbridge stop`, o Claude escucharía):

```bash
rootbridge voice headset
```

Con esta segunda elección puedes hablar con Claude Code mientras el teléfono está bloqueado, y también quien tenga el auricular ([SECURITY.md](SECURITY.md)); si no lo quieres, no la hagas. Desde entonces
otros botones que inician esa búsqueda por voz (por ejemplo, el micrófono de una barra de búsqueda) también activan push to talk; la elección se
deshace en los ajustes de Android, Aplicaciones, Termux, «Abrir de forma predeterminada». Si Android pregunta una y otra vez aunque elegiste «Siempre», otra app también toma la pulsación
larga. En Poweramp la opción «Disable default long press» (ajustes, Headset/Bluetooth) debe estar desactivada.

## Inicios de sesión y enlaces MCP

Versión corta (detalles y solución de problemas: [docs/LOGIN.md](docs/LOGIN.md)):

* En un cuadro de inicio de sesión pulsa **`c`**: Claude Code copia el enlace al portapapeles de Android (necesita los
  ajustes de tmux que añade el instalador).
* `/login`, `/mcp` y `claude mcp login` **abren el navegador por sí solos**.
* Para los conectores de claude.ai (herramientas `authenticate`), un hook abre el enlace y Claude imprime una nota de
  una línea en lugar de la URL larga. `AUTH_OPEN=copy` solo copia, `AUTH_OPEN=off` lo desactiva.

## Configuración

Termux: `~/.config/termux-rootbridge/config` (se interpreta como datos, nunca se ejecuta): `DISTRO`, `WORKDIR`,
`SESSION`, `ASK_TIMEOUT`, `ASK_SOUND`, `GUEST_ISOLATE`, `SU_ARGS` (`-c` o `-mm -c`), `AUTOSTART_DELAY`, `REMOTE_NAME`, `APT_UPGRADE`, `CLAUDE_UPDATE`, `CODEX_UPDATE`, `TOOL_CLAUDE` y `TOOL_CODEX`
(todos los lee `install.sh`).
Invitado: `/etc/termux-rootbridge.conf`: `BRIDGE_DIR`, `WORKDIR`, `AUTH_OPEN`, `AUTH_REPLACE_OUTPUT`,
`CLAUDE_ARGS`, `APT_UPGRADE` (`6h`, `<N>h`, `daily`, `always`, `off`), `APT_TIMEOUT` (segundos para
la descarga de los paquetes, por defecto 600), `APT_HOLD` (paquetes retenidos en la actualización), `CLAUDE_UPDATE` (`6h`, `<N>h`,
`daily`, `always`, `off`), `CODEX_UPDATE` (mismos valores), `CODEX_ARGS` (argumentos adicionales para Codex), `CODEX_PRECOMMIT` (`off` = sin revisión previa al commit, lo pone `rootbridge codex-off`), `TOOL_CLAUDE` / `TOOL_CODEX` / `TOOL_OPENCODE` (`on` / `off`), `OPENCODE_UPDATE` (mismos valores que `CODEX_UPDATE`; también `PLUGIN_UPDATE`), `OPENCODE_ARGS` (argumentos adicionales para OpenCode), `REVIEWERS` (`codex`, `opencode` o `codex,opencode`), `MODS` (`on` u `off`), `NOFILE_LIMIT` (ver abajo). `VOICE` / `SIDEKEY` (`on` / `off`). Solo en la configuración de Termux: `PTT_TARGET`, `PTT_KEY`, `PTT_MODE` (`auto` / `hold` / `tap`), `PTT_INTERVAL` (ms), `PTT_MAX` (s), ver `ptt help`.

`NOFILE_LIMIT` (por defecto `2048`, `0` = dejar el límite como está) es el límite de descriptores de archivo con el que
se inicia Claude Code. Claude Code cierra todos los descriptores hasta ese límite tras cada fork, y bajo proot cada
`close()` es una llamada al sistema interceptada, así que el valor por defecto de Android (32768) añadía de 2,5 a 4 s a
cada proceso iniciado: cada hook y cada llamada a una herramienta tardaba de 4 a 9 s en lugar de bastante menos de un
segundo. `rootbridge-claude` y la función `claude()` lo reducen solo para Claude (nunca lo aumentan); la shell que lo
rodea conserva el suyo.

`CLAUDE_ARGS` en el archivo del invitado contiene argumentos adicionales para el inicio de la sesión
(`rootbridge-claude`), p. ej. `CLAUDE_ARGS="--remote-control android --continue"` para mostrar la sesión como
«android» en la vista Remote Control y reanudar la última sesión (`install.sh --remote-name` escribe y actualiza esta
línea; los demás argumentos que contenga se mantienen). La función de shell `claude()` solo lee de ella el nombre de
Remote Control (nunca `--continue`) y lo omite para `-p`, `--version` y `--help`.

## Qué está verificado

| Verificado con pruebas automáticas | Pendiente de comprobar en un dispositivo real |
|---|---|
| Hook de avisos (12 pruebas): solo las notas del propio agente, Claude Code y Codex, texto limpio, silencioso ante errores | Forma de `tool_response` de las herramientas de inicio de sesión MCP; `updatedToolOutput` |
| Daemon: decide el diálogo (sí, no, descartado, fallido, sin respuesta, ausente, uno a la vez), agente que pregunta, notas para el hook, archivos falsificados no cuentan, comandos largos, validación de URL | — |
| Hook de inicio de sesión (19 pruebas: formas de respuesta, reglas de URL, modos) | — |
| Instaladores: raíz de staging, idempotencia, migración de la v1, desinstalación | — |
| OpenCode como tercera herramienta: instalador del invitado, `REVIEWERS`, `rootbridge-update`, sesión y estado, `install.sh --opencode` / `--reviewers`; OpenCode como revisor y los dos juntos (`opencode` simulado) | `opencode run` y `/connect` en un dispositivo; los permisos del agente de revisión en una sesión real |
| Codex junto a Claude Code: opciones de instalación y la elección guardada, pasos de actualización con marcas y bloqueo, ventanas de tmux, `codex-login` / `codex-off` / `status`, el bucle de revisión previa al commit (`codex` simulado) | `codex-login` y el widget **Codex** en un dispositivo; `claude plugin update`, `codex update` y `onFailure: "block"` tras un fallo del hook; `bwrap` en otros dispositivos |
| Voz y tecla lateral: opciones del instalador y la elección guardada, `default.pa` (la nuestra, la tuya, actualización con copia), `rootbridge voice`, ajustes y asignación de teclas en el invitado sin sobrescribir las tuyas, `sox` y Piper solo con Claude Code, lectura en voz alta (interruptor, parada de un proceso real, widgets, hooks; `tests/test_speak.py` con stubs de `piper` / `play`, el servicio de Articulino y `articulino_onnx`), desinstalación (stubs de `pulseaudio` / `pactl` / `su` / `pkg`) | el micrófono con hardware real, el sonido de Piper y Articulino en el altavoz, la descarga de Articulino, `pm grant` con root real (aviso de Magisk), `sidekey-ptt` con la tecla real, el permiso de micrófono tras una nueva instalación de Termux |

Confirmado en un dispositivo (Hisense A9, 04/11/2026): instalador, colores y tema, actualización de apt,
`claude update`, límite de descriptores de archivo, widgets, fin de la sesión con `/exit`, la confirmación de root en modo bypass (el hook preguntó en Claude Code y `androidsu` solo
se ejecutó tras la respuesta), un `/login` completo con la redirección automática a `localhost` (sin código que pegar), apertura del navegador desde
el invitado y copia de enlaces al portapapeles de Android (`--copy-only` mediante el daemon y la tecla `c` a través de
tmux).

Confirmado en un teléfono sin root (Sony Xperia, Android 9, 27/12/2026, Claude Code y Codex): agentes separados, cada uno en su propia app,
`rootbridge protect check`, la revisión de commits con Codex (un commit aceptado, uno defectuoso bloqueado), la lectura en voz alta y `rootbridge update apt`. El dictado
funciona; de vez en cuando Claude Code terminó allí una grabación con «lost the microphone», y la causa aún no se conoce.

Ejecutar las pruebas: `python3 -I -m unittest discover -s tests && bash tests/test_daemon.sh`.

## Límites

Esto protege contra acciones **involuntarias**, no contra un agente hostil: el root del invitado comparte el home de
Termux con el daemon. Consulta [SECURITY.md](SECURITY.md) para la lista honesta.

## Desinstalación

```bash
bash uninstall.sh      # conserva ~/.rootbridge (registro de auditoría, copias de seguridad) y la configuración
```

Elimina los widgets (también **Codex**), los programas y los hooks, la revisión previa al commit de Codex incluida. Codex
en sí, su inicio de sesión (`~/.codex`) y el plugin permanecen en el invitado.

## Proyectos relacionados y créditos

Otras formas de llevar Claude Code a Android: resuelven la *instalación*, este proyecto resuelve la *confirmación de
root, el arranque y los inicios de sesión* por encima de ella:
[bd-loser/claude-code-termux](https://github.com/bd-loser/claude-code-termux),
[ferrumclaudepilgrim/claude-code-android](https://github.com/ferrumclaudepilgrim/claude-code-android),
[Crypt0Shmipt0/root-aicli](https://github.com/Crypt0Shmipt0/root-aicli). Detalles en
[docs/COMPARISON.md](docs/COMPARISON.md). Sin afiliación con Anthropic.

## Licencia

[MIT](LICENSE). Las apps de los agentes contienen además proot (GPL, versión 2 o posterior), libtalloc (LGPL, versión 3 o posterior) y libandroid-shmem (BSD) de
los paquetes de Termux; las versiones y las fuentes están en [agents-apk/prebuilt/CONTENTS.md](agents-apk/prebuilt/CONTENTS.md).
