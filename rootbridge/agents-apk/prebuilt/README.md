# Prebuilt agent apps

`rootbridge-agent-claude.apk.b64`, `-codex.apk.b64` and `-opencode.apk.b64`: the three small apps of `../build.sh` (package
`dev.epaper.rootbridge.agent.<name>`, only the INTERNET permission, no code, no screen). `bash install.sh --separation` installs the ones
that are missing; The files lie here as Base64 text (so that a review can read them, and a diff shows a change); the installer decodes them into a
folder of its own (`base64 -d`), `SHA256SUMS` (the sums of the decoded `.apk` files) is checked there first, and `rootbridge agents-install` shows the sums again before it hands the files to Android.

**What proves they are the right files:** only the CI run, not this folder. `SHA256SUMS` lies in the same repository as the apps and guards
against damaged files, not against a changed repository. The run prints the checksums of the apps it built (log and run summary of the
workflow, since the change that added them) and keeps the apps as the artifact `rootbridge-agent-apps` for 14 days; the apps here are from
run 50403146725, whose log has the certificate only: compare them with the artifact of that run while it is there, or build new ones. Never take
new app files over from the repository alone.

They come from one run of the workflow `rootbridge_agents_apk` (run 50403146725, the key of that run: the signing key is not the one of the
release set). An app that is installed already is not touched. To build them again: `bash build.sh <folder>`, then `base64 -w 76 rootbridge-agent-<name>.apk > rootbridge-agent-<name>.apk.b64` for each,
and write the new sums of the `.apk` files into `SHA256SUMS`.
