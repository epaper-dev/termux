# What is inside the three apps (looked at with `python3 -I`, zipfile, 2026-12-21)

The files are binary (the repository keeps them as Base64 text, `*.apk.b64`; `base64 -d` gives the `.apk` that the sums below belong to), so this is what a reader can check without opening them. Every app is a zip of five files:
`AndroidManifest.xml` (about 1.5 KB), `resources.arsc` (40 bytes) and the signature `META-INF/{MANIFEST.MF,AGENTS.SF,AGENTS.RSA}`. There is **no
`classes.dex`** (no code at all), no `lib/`, no `assets/`, no `res/`.

The strings of the manifest of each app are: `manifest`, `package`, `application`, `permission`, the name `dev.epaper.rootbridge.agent.<name>`,
`android.permission.INTERNET`, the label `Rootbridge`, `hasCode` (false), `allowBackup`, and the SDK numbers. No `activity`, `service`,
`receiver`, `provider` and no second permission: the app has no component that could run, and it asks for the network only.

| file | SHA-256 | package |
|---|---|---|
| `rootbridge-agent-claude.apk` | `c39b20ad6b22e5d6288ec9953ae5a1f6e4e23a4bfbdfe365d4efbb7734f3c1d0` | `dev.epaper.rootbridge.agent.claude` |
| `rootbridge-agent-codex.apk` | `4c2430c93e6f6ceebe57e246bfa731904de7be1662da42367f6ce635d6bd9486` | `dev.epaper.rootbridge.agent.codex` |
| `rootbridge-agent-opencode.apk` | `79d8ded226d4c7dbe591f0a1a16107159c92fe7034ad2a86e305e65af653ad18` | `dev.epaper.rootbridge.agent.opencode` |

The source of the manifest is `../AndroidManifest.xml.in`; `../build.sh` makes, signs and checks the apps (it fails when INTERNET is missing).
