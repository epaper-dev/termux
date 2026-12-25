# Prebuilt agent apps

`rootbridge-agent-claude.apk.b64`, `-codex.apk.b64` and `-opencode.apk.b64`: the three small apps of `../build.sh` (package
`dev.epaper.rootbridge.agent.<name>`, no code, no screen; the permissions for the network and the shared storage, for Claude also the
microphone). `bash install.sh --separation` installs the ones that are missing. The files lie here as Base64 text, so that a diff shows a
change; the installer decodes them into a folder of its own (`base64 -d`) and checks `SHA256SUMS` (the sums of the decoded `.apk` files).

**What proves they are the right files:** the signature. They carry the certificate of the release set, SHA-256
`4c689d55c5fc72eff11b211c28f650c0d2e332c39a0360935fb350565f924b62`; `rootbridge agents-install` refuses any other one, and Android refuses a
file whose signature does not fit. `SHA256SUMS` only guards against damaged files: it lies in the same repository. Never take new app files
over from the repository alone.

They come from run 51860845559 of the workflow `rootbridge_agents_apk` (`signing=release-key`), which prints the same checksums and the
certificate in its log. An app that is installed already is not touched.

To build them again: raise `versionCode` in `../AndroidManifest.xml.in`, run the workflow with `signing=release-key`, compare the artifact
`rootbridge-agent-apps` with the log of the run and look inside (`CONTENTS.md`). Then
`base64 -w 76 rootbridge-agent-<name>.apk > rootbridge-agent-<name>.apk.b64` for each, and write the new sums into `SHA256SUMS`.
