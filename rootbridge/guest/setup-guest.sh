#!/bin/bash
# setup-guest.sh - runs INSIDE the guest (install.sh --setup calls it through proot-distro, before
# install-guest.sh). Makes a fresh Ubuntu ready for the bridge, without any question:
#   1. python3, curl and the CA certificates (apt-get; only when one is missing); git when Codex or OpenCode is part of
#      the installation (they review through git, and so does the pre-commit hook), plus bubblewrap for the sandbox of Codex;
#      nodejs when Claude Code and Codex are
#      (the Codex plugin of Claude Code is a node program, Node.js 18.18 or newer); sox for /voice
#      when Claude Code and voice are both part of it (Claude Code records through `rec`); openssh-client and gh (GitHub CLI)
#   2. Claude Code with the official installer (only when there is no claude yet)
#   3. Codex with the official standalone installer (only when there is no codex yet)
#   3b. OpenCode 2 with its official installer into ~/.opencode/bin (only with --opencode yes and when there is none yet,
#       or an OpenCode 1, which the installer of OpenCode 2 replaces)
#   4. Articulino for the speech output in your own voice (with Claude Code and voice): a venv (ARTICULINO_DIR) with its
#      runtime package and the int8 model of a fixed revision, checked against its SHA256SUMS. When it fails (network),
#      the setup goes on and Piper reads; the next setup tries again. The voice: rootbridge-speak --record
#   5. Piper, only when Articulino is missing, there is no microphone (--voice no) or you said "nie" to recording your
#      voice: pip package piper-tts in a venv (PIPER_DIR) and the
#      German voice de_DE-kerstin-medium (only what is missing; python3-venv from apt when venv cannot be made)
# The hooks and Codex plugin declaration are written by install-guest.sh. Claude Code fetches the plugin at
# session start; setup never invokes `claude plugin ...`.
# Idempotent: with everything in place it changes nothing and does not touch the network.
#
#   setup-guest.sh [--claude yes|no] [--codex yes|no] [--voice yes|no] [--speak yes|no]       (all default to yes)
#                  [--piper yes|no]                                                            (default no)
#                  [--opencode yes|no]                                                         (default no)
#     --voice: sox with the PulseAudio plugin (apt-get), which Claude Code's /voice records through; only with Claude Code
#     --speak: reading aloud (default: as --voice): sox (it plays), Articulino (step 4) and Piper (step 5)
#     --piper: Piper also where Articulino reads
#     --language de|en: the Piper voice (de_DE-kerstin-medium or en_US-lessac-medium; default de)
#
#   CLAUDE_INSTALL_URL        installer script of Claude Code (default https://claude.ai/install.sh)
#   CODEX_INSTALL_URL         installer script of Codex (default https://chatgpt.com/codex/install.sh)
#   OPENCODE_INSTALL_URL      installer script of OpenCode (default https://opencode.ai/v2/install)
#   ROOTBRIDGE_GUEST_HOME     home of the guest user (default /root, like install-guest.sh)
#   ROOTBRIDGE_CA_BUNDLE      certificate bundle to look for (default /etc/ssl/certs/ca-certificates.crt)
#   PIPER_DIR                 venv of Piper (default /opt/piper; the voices in its voices/)
#   ARTICULINO_DIR            venv of Articulino (default /opt/articulino; the model in its model/)

set -eu

HOME_DIR="${ROOTBRIDGE_GUEST_HOME:-/root}"
CA_BUNDLE="${ROOTBRIDGE_CA_BUNDLE:-/etc/ssl/certs/ca-certificates.crt}"
INSTALL_URL="${CLAUDE_INSTALL_URL:-https://claude.ai/install.sh}"
CODEX_URL="${CODEX_INSTALL_URL:-https://chatgpt.com/codex/install.sh}"
OPENCODE_URL="${OPENCODE_INSTALL_URL:-https://opencode.ai/v2/install}"
PIPER_DIR="${PIPER_DIR:-/opt/piper}"
PIPER_VOICE_NAME=de_DE-kerstin-medium   # speak.py reads this voice (German; --language en: en_US-lessac-medium)
ARTICULINO_DIR="${ARTICULINO_DIR:-/opt/articulino}"
ARTICULINO_REPO=eigenhand/Articulino-DE-EN-Realtime-Stream-TTS-ONNX
ARTICULINO_REV=a760ce8d513534111c7679751869fa4c45ef0e54   # 2026-10-15; a new one: check its SHA256SUMS and listen first
NEVER_RECORD="$HOME_DIR/.local/share/rootbridge/voice-never"   # "nie" to recording your voice for Articulino
CLAUDE_ON=yes; CODEX_ON=yes; OPENCODE_ON=no; VOICE_ON=yes; SPEAK_ON=""; PIPER_ON=no; LANGUAGE=de

say() { printf '%s\n' "$*"; }
die() { echo "setup-guest.sh: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
    case "$1" in
        --claude) [ $# -ge 2 ] || die "--claude braucht yes oder no"; CLAUDE_ON="$2"; shift 2 ;;
        --codex)  [ $# -ge 2 ] || die "--codex braucht yes oder no";  CODEX_ON="$2";  shift 2 ;;
        --opencode) [ $# -ge 2 ] || die "--opencode braucht yes oder no"; OPENCODE_ON="$2"; shift 2 ;;
        --voice)  [ $# -ge 2 ] || die "--voice braucht yes oder no";  VOICE_ON="$2";  shift 2 ;;
        --speak)  [ $# -ge 2 ] || die "--speak braucht yes oder no";  SPEAK_ON="$2";  shift 2 ;;
        --piper)  [ $# -ge 2 ] || die "--piper braucht yes oder no";  PIPER_ON="$2";  shift 2 ;;
        --language) [ $# -ge 2 ] || die "--language braucht de oder en"; LANGUAGE="$2"; shift 2 ;;
        *) echo "setup-guest.sh: unbekannte Option: $1" >&2; exit 2 ;;
    esac
done
for v in "$CLAUDE_ON" "$CODEX_ON" "$OPENCODE_ON"; do
    case "$v" in yes|no) ;; *) die "--claude / --codex / --opencode: erlaubt ist yes oder no" ;; esac
done
[ "$CLAUDE_ON$CODEX_ON$OPENCODE_ON" != nonono ] || die "mindestens eines von Claude Code, Codex und OpenCode muss yes sein"
case "$VOICE_ON" in yes|no) ;; *) die "--voice: erlaubt ist yes oder no" ;; esac
SPEAK_ON="${SPEAK_ON:-$VOICE_ON}"
case "$SPEAK_ON" in yes|no) ;; *) die "--speak: erlaubt ist yes oder no" ;; esac
case "$PIPER_ON" in yes|no) ;; *) die "--piper: erlaubt ist yes oder no" ;; esac
case "$LANGUAGE" in de) ;; en) PIPER_VOICE_NAME=en_US-lessac-medium ;; *) die "--language: erlaubt ist de oder en" ;; esac

TMPDIR_SETUP="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_SETUP"' EXIT

claude_present() { [ -x "$HOME_DIR/.local/bin/claude" ] || command -v claude >/dev/null 2>&1; }
# the codex in ~/.local/bin is a link with an absolute target (the standalone package under ~/.codex)
codex_present() { [ -x "$HOME_DIR/.local/bin/codex" ] || [ -L "$HOME_DIR/.local/bin/codex" ] || command -v codex >/dev/null 2>&1; }
opencode_present() { [ -x "$HOME_DIR/.opencode/bin/opencode" ]; }
articulino_ready() { [ -x "$ARTICULINO_DIR/bin/python3" ] && [ -s "$ARTICULINO_DIR/model/int8/voice.onnx" ]; }
# opencode_major: the major version of the installed opencode ("1 2.4.2" style output: the last word counts)
opencode_major() { local v; v="$("$HOME_DIR/.opencode/bin/opencode" --version 2>/dev/null | tail -n 1)" || true; v="${v##* }"; v="${v#v}"; printf '%s' "${v%%.*}"; }

# ------------------------------------------------------------------ 1. packages
say "== Gast: Voraussetzungen"
pkgs=""
# guest_has <command>: the guest has it itself, not only as a program of Termux on the PATH. Isolated sessions
# (rootbridge GUEST_ISOLATE) do not see Termux, so python3, curl and git of Termux would be gone there.
guest_has() { local p; p="$(command -v "$1" 2>/dev/null)" && [ "${p#/data/data/com.termux/}" = "$p" ]; }
guest_has python3 || pkgs="$pkgs python3"
guest_has curl    || pkgs="$pkgs curl"
[ -s "$CA_BUNDLE" ] || pkgs="$pkgs ca-certificates"
guest_has ssh || pkgs="$pkgs openssh-client"   # git over SSH, and the keys that rootbridge restore brings back
guest_has gh || pkgs="$pkgs gh"   # GitHub CLI (pull requests, CI runs), its login comes back with rootbridge restore
if [ "$CODEX_ON" = yes ] || [ "$OPENCODE_ON" = yes ]; then
    guest_has git || pkgs="$pkgs git"
fi
if [ "$CODEX_ON" = yes ]; then
    command -v bwrap >/dev/null 2>&1 || pkgs="$pkgs bubblewrap"
fi
if [ "$CLAUDE_ON" = yes ] && [ "$CODEX_ON" = yes ]; then
    guest_has node || pkgs="$pkgs nodejs"
fi
if [ "$CLAUDE_ON" = yes ] && { [ "$VOICE_ON" = yes ] || [ "$SPEAK_ON" = yes ]; }; then
    guest_has rec || pkgs="$pkgs sox libsox-fmt-pulse"   # rec records for /voice, play reads aloud
fi
if [ "$CLAUDE_ON" = yes ] && [ "$SPEAK_ON" = yes ]; then
    # Articulino and Piper go into a venv; the python3 of Ubuntu and Debian makes one only with python3-venv. Tried for
    # real: Debian's python3 has the ensurepip module, but without the package its venv fails ("ensurepip is not available")
    if { ! articulino_ready \
            || { [ ! -x "$PIPER_DIR/bin/piper" ] && { [ -e "$NEVER_RECORD" ] || [ "$VOICE_ON" != yes ] || [ "$PIPER_ON" = yes ]; }; }; } \
            && ! python3 -m venv "$TMPDIR_SETUP/venv-probe" >/dev/null 2>&1; then
        pkgs="$pkgs python3-venv"
    fi
fi
if [ -n "$pkgs" ]; then
    say "  apt-get install:$pkgs"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update || die "apt-get update ist fehlgeschlagen (Netz?). Erneut starten: bash install.sh --setup"
    # shellcheck disable=SC2086   # $pkgs is a list of package names on purpose
    apt-get install -y --no-install-recommends $pkgs \
        || die "apt-get install$pkgs ist fehlgeschlagen. Erneut starten: bash install.sh --setup"
else
    say "  python3, curl, Zertifikate und ssh sind da"
fi
# the plugin needs Node.js 18.18 or newer; only a warning (an older node is the user's own choice)
if [ "$CLAUDE_ON" = yes ] && [ "$CODEX_ON" = yes ] && command -v node >/dev/null 2>&1; then
    nv="$(node --version 2>/dev/null || true)"; nv="${nv#v}"
    nmaj="${nv%%.*}"; nrest="${nv#*.}"; nmin="${nrest%%.*}"
    if [[ "$nmaj" =~ ^[0-9]+$ ]] && [[ "$nmin" =~ ^[0-9]+$ ]] && { [ "$nmaj" -lt 18 ] || { [ "$nmaj" -eq 18 ] && [ "$nmin" -lt 18 ]; }; }; then
        say "  Hinweis: node $nv ist älter als 18.18 - das Codex-Plugin von Claude Code braucht mindestens 18.18."
    fi
fi

# ------------------------------------------------------------------ 2. Claude Code
if [ "$CLAUDE_ON" = yes ]; then
    say "== Gast: Claude Code"
    if claude_present; then
        say "  claude ist schon installiert"
    else
        tmp="$TMPDIR_SETUP/claude-install.sh"
        say "  lade den Installer: $INSTALL_URL"
        curl -fsSL "$INSTALL_URL" -o "$tmp" \
            || die "Download von $INSTALL_URL ist fehlgeschlagen (Netz?). Erneut starten: bash install.sh --setup"
        HOME="$HOME_DIR" bash "$tmp" \
            || die "Der Claude-Code-Installer ist fehlgeschlagen. Erneut starten: bash install.sh --setup"
        claude_present \
            || die "Der Claude-Code-Installer lief durch, aber es gibt kein claude ($HOME_DIR/.local/bin/claude)."
        say "  claude installiert: $HOME_DIR/.local/bin/claude"
    fi
fi

# ------------------------------------------------------------------ 3. Codex
if [ "$CODEX_ON" = yes ]; then
    say "== Gast: Codex"
    if codex_present; then
        say "  codex ist schon installiert"
    else
        tmp="$TMPDIR_SETUP/codex-install.sh"
        say "  lade den Installer: $CODEX_URL"
        curl -fsSL "$CODEX_URL" -o "$tmp" \
            || die "Download von $CODEX_URL ist fehlgeschlagen (Netz?). Erneut starten: bash install.sh --setup (ohne Codex: --no-codex)"
        # Non-interactive. ~/.local/bin is on the PATH of the installer, so it writes no PATH block into a shell
        # profile (the guest ~/.bashrc block of install-guest.sh takes care of the PATH).
        HOME="$HOME_DIR" CODEX_NON_INTERACTIVE=1 PATH="$HOME_DIR/.local/bin:$PATH" sh "$tmp" \
            || die "Der Codex-Installer ist fehlgeschlagen. Erneut starten: bash install.sh --setup (ohne Codex: --no-codex)"
        codex_present \
            || die "Der Codex-Installer lief durch, aber es gibt kein codex ($HOME_DIR/.local/bin/codex)."
        say "  codex installiert: $HOME_DIR/.local/bin/codex"
    fi
fi

# ------------------------------------------------------------------ 3b. OpenCode
if [ "$OPENCODE_ON" = yes ]; then
    say "== Gast: OpenCode"
    if opencode_present && [ "$(opencode_major)" != 1 ]; then
        say "  opencode ist schon installiert"
    else
        opencode_present && say "  OpenCode 1 gefunden: der Installer von OpenCode 2 ersetzt es (Einstellungen und Anmeldung bleiben)"
        tmp="$TMPDIR_SETUP/opencode-install.sh"
        say "  lade den Installer: $OPENCODE_URL"
        curl -fsSL "$OPENCODE_URL" -o "$tmp" \
            || die "Download von $OPENCODE_URL ist fehlgeschlagen (Netz?). Erneut starten: bash install.sh --setup (ohne OpenCode: --no-opencode)"
        # --no-modify-path: the guest ~/.bashrc block of install-guest.sh puts ~/.opencode/bin on the PATH
        HOME="$HOME_DIR" bash "$tmp" --no-modify-path </dev/null \
            || die "Der OpenCode-Installer ist fehlgeschlagen. Erneut starten: bash install.sh --setup (ohne OpenCode: --no-opencode)"
        opencode_present \
            || die "Der OpenCode-Installer lief durch, aber es gibt kein opencode ($HOME_DIR/.opencode/bin/opencode)."
        say "  opencode installiert: $HOME_DIR/.opencode/bin/opencode"
    fi
fi

# ------------------------------------------------------------------ 4. Articulino (speech output in your own voice)
if [ "$CLAUDE_ON" = yes ] && [ "$SPEAK_ON" = yes ]; then
    say "== Gast: Articulino (Vorlesen mit deiner Stimme)"
    if articulino_ready; then
        say "  Articulino ist schon installiert"
    else
        # the model into a staging folder, checked against its SHA256SUMS, installed from there, then moved into place:
        # an interrupted download never looks like a model
        say "  lade Articulino ($ARTICULINO_REPO, int8, etwa 230 MB)"
        stage="$ARTICULINO_DIR/.download"
        # plain HTTPS downloads, not the Xet client of huggingface_hub: on the A9 it failed under proot ("CAS Client
        # Error: error sending request") where Piper's download from the same hub went through
        if { [ -x "$ARTICULINO_DIR/bin/python3" ] || python3 -m venv "$ARTICULINO_DIR"; } \
            && "$ARTICULINO_DIR/bin/pip" install -q huggingface_hub \
            && rm -rf "$stage" \
            && HF_HUB_DISABLE_PROGRESS_BARS=1 HF_HUB_DISABLE_XET=1 "$ARTICULINO_DIR/bin/python3" -I -c 'import sys
from huggingface_hub import snapshot_download
snapshot_download(sys.argv[1], revision=sys.argv[2], local_dir=sys.argv[3], allow_patterns=[
    "config.json", "pyproject.toml", "README.md", "LICENSE", "NOTICE", "SHA256SUMS", "int8/*", "articulino_onnx/**"])' \
                "$ARTICULINO_REPO" "$ARTICULINO_REV" "$stage" \
            && (cd "$stage" && grep -E '  (int8|articulino_onnx)/' SHA256SUMS | sha256sum -c --quiet --strict) \
            && "$ARTICULINO_DIR/bin/pip" install -q "$stage" \
            && rm -rf "$stage/.cache" "$ARTICULINO_DIR/model" && mv "$stage" "$ARTICULINO_DIR/model"; then
            say "  Articulino installiert; deine Stimme aufnehmen: rootbridge-speak --record"
        else
            rm -rf "$stage"
            say "  Articulino ließ sich nicht installieren (Netz?); es liest Piper. Erneut: bash install.sh --setup"
        fi
    fi
fi

# ------------------------------------------------------------------ 5. Piper (speech output while Articulino cannot read)
# Only needed when Articulino is missing (a failed download), without a microphone (--voice no: no voice can be recorded),
# when you never want to record your voice, or when you ask for it (--piper yes). Until the recording (the first start of
# Claude Code asks for it) nothing is read. A Piper that is there stays and gets the voice of this language.
if [ "$CLAUDE_ON" = yes ] && [ "$SPEAK_ON" = yes ] && articulino_ready && [ "$VOICE_ON" = yes ] && [ "$PIPER_ON" = no ] \
        && ! [ -e "$NEVER_RECORD" ] && ! [ -x "$PIPER_DIR/bin/piper" ]; then
    say "== Gast: Piper wird nicht gebraucht (Articulino liest, sobald deine Stimme aufgenommen ist)"
elif [ "$CLAUDE_ON" = yes ] && [ "$SPEAK_ON" = yes ]; then
    say "== Gast: Piper (Vorlesen ohne Articulino oder ohne deine Stimme)"
    if [ -x "$PIPER_DIR/bin/piper" ]; then
        say "  piper ist schon installiert"
    else
        say "  pip install piper-tts in $PIPER_DIR"
        { python3 -m venv "$PIPER_DIR" && "$PIPER_DIR/bin/pip" install -q piper-tts; } \
            || die "Piper ließ sich nicht installieren (Netz?). Erneut starten: bash install.sh --setup (ohne Vorlesen: --no-speak)"
    fi
    voice="$PIPER_DIR/voices/$PIPER_VOICE_NAME"
    if [ -s "$voice.onnx" ] && [ -s "$voice.onnx.json" ]; then
        say "  Stimme $PIPER_VOICE_NAME ist da"
    else
        # into a fresh staging folder first (Piper's downloader keeps a partial file it finds), checked, then both moved
        # into place: an interrupted download never looks like a voice
        say "  lade die Stimme $PIPER_VOICE_NAME"
        stage="$PIPER_DIR/voices/.download"
        rm -rf "$stage"; mkdir -p "$stage"
        "$PIPER_DIR/bin/python3" -m piper.download_voices --download-dir "$stage" "$PIPER_VOICE_NAME" \
            && [ -s "$stage/$PIPER_VOICE_NAME.onnx" ] \
            && "$PIPER_DIR/bin/python3" -I -c 'import json, sys; int(json.load(open(sys.argv[1]))["audio"]["sample_rate"])' \
                "$stage/$PIPER_VOICE_NAME.onnx.json" \
            || { rm -rf "$stage"; die "Die Stimme $PIPER_VOICE_NAME ließ sich nicht laden (Netz?). Erneut starten: bash install.sh --setup"; }
        mv -f "$stage/$PIPER_VOICE_NAME.onnx.json" "$voice.onnx.json"
        mv -f "$stage/$PIPER_VOICE_NAME.onnx" "$voice.onnx"
        rm -rf "$stage"
    fi
fi
