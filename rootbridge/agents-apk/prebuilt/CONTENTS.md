# What is inside the three apps (looked at with `python3 -I`, zipfile, 2026-12-25)

The files are binary (the repository keeps them as Base64 text, `*.apk.b64`; `base64 -d` gives the `.apk` that the sums below belong to), so this is what a reader can check without opening them. Every app is a zip of five files:
`AndroidManifest.xml` (about 2 KB), `resources.arsc` (40 bytes) and the signature `META-INF/{MANIFEST.MF,EPAPER-R.SF,EPAPER-R.RSA}`. There is **no
`classes.dex`** (no code at all), no `lib/`, no `assets/`, no `res/`.

The manifest of each app names `dev.epaper.rootbridge.agent.<name>`, version 2, minimum SDK 26, target SDK 28, the label `Rootbridge <name>`,
`hasCode` and `allowBackup` (both false) and these permissions: `INTERNET`, `READ_EXTERNAL_STORAGE`, `WRITE_EXTERNAL_STORAGE`, and only in the
app of Claude `RECORD_AUDIO`. No `activity`, `service`, `receiver` or `provider`: the app has no component that could run.

| file | SHA-256 | package |
|---|---|---|
| `rootbridge-agent-claude.apk` | `85c819f0f11c1963abf636d9b111a55404e4592061c1b783cfcb64e1e9d8f9c3` | `dev.epaper.rootbridge.agent.claude` |
| `rootbridge-agent-codex.apk` | `add95a5456aa773816a41acc1b235f3c9c372ead30860a2f571537ffe59ae99a` | `dev.epaper.rootbridge.agent.codex` |
| `rootbridge-agent-opencode.apk` | `6fbcf95626e7a5a6915f92235633f26d5161576dcf406430dade9ad41d243927` | `dev.epaper.rootbridge.agent.opencode` |

The source of the manifest is `../AndroidManifest.xml.in`; `../build.sh` makes, signs and checks the apps (it fails when an app has other
permissions than these).
