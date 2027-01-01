# The apps of this version

The three apps of `../build.sh` (`dev.epaper.rootbridge.agent.<name>`, version 8) lie in the GitHub release that `RELEASE` names, not in the repository. `rootbridge agents-install`
and `agents-renew` load the ones that are not there yet (the installer calls them) and keep only a file with the checksum in `SHA256SUMS`. What is in them: `CONTENTS.md`.

**What proves they are the right files:** the signature. They carry the certificate of the release set, SHA-256
`4c689d55c5fc72eff11b211c28f650c0d2e332c39a0360935fb350565f924b62`; `rootbridge agents-install` and `agents-renew` refuse any other one, and Android refuses a
file whose signature does not fit. `SHA256SUMS` ties a state of this repository to its apps: a file that was changed in the release is not taken.

They come from run 53193886476 of the workflow `rootbridge_agents_apk` (`signing=release-key`), which prints the same checksums and the certificate in its log.

To make new ones: raise `versionCode` in `../AndroidManifest.xml.in`, run the workflow with `signing=release-key`, compare the artifact `rootbridge-agent-apps` with the
log of the run, look inside, and try them on a phone. Then publish them as a new release (never replace the files of an old one: an earlier state of the repository
still asks for them), and write its tag into `RELEASE` (it ends with the `versionCode`: that is how Rootbridge
sees that an installed app is newer and leaves it), the new sums into `SHA256SUMS` and what is in them into `CONTENTS.md`.
