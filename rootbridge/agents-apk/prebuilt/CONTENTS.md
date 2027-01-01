# What is inside the apps (looked at with `python3 -I`, zipfile, 2027-01-01)

The apps lie in the release that `RELEASE` names, so this is what a reader can check without loading them. Version 8, built from commit 7ad1957c.

## The code and the files

The same in every app of this version, byte for byte: `classes.dex`, and under `lib/arm64-v8a/` the rest. The third column says where a file comes from, or its place in the
guest. Those with a place in the guest are what `../make-guest-files.sh` makes from `../../guest` (made again from that commit and compared: equal; its list needs the sorting of `LC_ALL=C.UTF-8`). The files of Termux are
equal to the ones in the packages whose checksums `../build.sh` names. New against version 7 are `rootbridge-update` and the twelve `managed-settings.json`;
`classes.dex`, proot and all other files are the same. In the three apps only the manifest and the signature differ.
Version 8 was not tried on a phone when this was written.

```
96860d78f55a8ad3d4146eb704ae3935c876ec0a0b44d77316a0c63f2ce304d5  classes.dex  ../src, built by ../build.sh
84475798e07c8174dbbfaec70a827fdb02f19ffa69a589380c13e7507fd0e731  libandroid-shmem.so  libandroid-shmem 0.7 of Termux
ef18c93524913172a5858f62945233c31a63e729ff21635a797a2703dba003a2  libproot-loader.so  proot 5.1.107.107 of Termux
351db5fca87ddb3afcef1d16e6d3106d1e905fff247d27c87bf20277438fbfe5  libproot.so  proot 5.1.107.107 of Termux, asks for libtalloc.so instead of libtalloc.so.2
d7ea012ad75ea52ca84e047798737e5bf62c911f18238922bc2ba590b76a8b54  librbexchange.so  ../../termux/lib/rootbridge_exchange.py
ffb581adfb7177dc85b8cad0b78b6f0183934bcf958c6cff9dfb2db2e6cfa243  librbf-SKILL.md.so  /etc/claude-code/.claude/skills/speak/SKILL.md
9b11f1717685b236152754514e98f6ec84ba80fe173ade223fcd6f5132c8d03a  librbf-androidsu.so  /usr/local/bin/androidsu
85b901050205cfce8dc6f25a16fdeea5dda2e2521c267e80cd2c7c2940d351d7  librbf-auth-url-hook.py.so  /usr/local/lib/termux-rootbridge/auth-url-hook.py
69eda2edc5c4321e0e7bc0d15d5ed0e6cfbcc956d8c6a9e27a7ab414aeb761e0  librbf-claude-conversation.py.so  /usr/local/lib/termux-rootbridge/claude-conversation.py
91a70811aeff65af8c3f32a7dd67da9bc48fd1ec99e17bcbf545b9429e11c81e  librbf-codex-precommit-review.py.so  /usr/local/lib/termux-rootbridge/codex-precommit-review.py
ff6cf91d2ed5b200f8902079a7eac8b927fa934dd63d28e05e04c3749437906c  librbf-language-de-language.so  /usr/local/lib/termux-rootbridge/language
33f757f68831dacec9df5fa6177b02f12886a8faf966550b493879d1ea8c19be  librbf-language-en-language.so  /usr/local/lib/termux-rootbridge/language
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  librbf-no-microphone-no-microphone.so  /usr/local/lib/termux-rootbridge/no-microphone
bc96b7175b8a331ee963ec7d740779eec4938795589a7edcca0f719e04b36f9a  librbf-rbsound.py.so  /usr/local/lib/termux-rootbridge/rbsound.py
2a440bb4043c2692c093eedb8d064129c4aa409b2ffba957922b995d6f1dadfc  librbf-rec.so  /usr/local/lib/termux-rootbridge/rec
a00f94adf72532ded6714f855590ede4c639d9f8197ae644695e90a2523b5672  librbf-requirements.toml.so  /etc/codex/requirements.toml
e73935cb24adcb53436cc20d8d8d3eb1061c1e190ad81b5571cb59b1caa54f8e  librbf-rootbridge-agent-files.py.so  /usr/local/lib/termux-rootbridge/rootbridge-agent-files.py
bf9f8056e4195fbadb36c87aa78a93baf5de782f25ef17657b13454e1f46fd6f  librbf-rootbridge-apt.so  /usr/local/bin/rootbridge-apt
cce9ec2ccdc64db65956a5f5d759620ff837345d5253fba60c5b31230a65685a  librbf-rootbridge-big-files.py.so  /usr/local/lib/termux-rootbridge/rootbridge-big-files.py
e8936bbbc8ff108348327491c0a1a254ff3005277131fda45b5233d8802a7d1f  librbf-rootbridge-claude.so  /usr/local/bin/rootbridge-claude
09863e2eff12e65d07facbd169bd37fda5e125333cfee9e08d17598bbdeb6caf  librbf-rootbridge-codex.so  /usr/local/bin/rootbridge-codex
864495bae919e62bbac6c6fd6d9d41f9a7530de97a1acae18cfcb6dc3bd2686f  librbf-rootbridge-guest-lib.sh.so  /usr/local/lib/termux-rootbridge/rootbridge-guest-lib.sh
c3284609e0a744fcadd7b2f6316006e809a12c81e003e9c19abe18c0170a428a  librbf-rootbridge-hook.py.so  /usr/local/lib/termux-rootbridge/rootbridge-hook.py
2769207fa6c9955a022178bf6512de5bd3c7e9b5fd716eccbdeab8dc58dfd8b3  librbf-rootbridge-open.so  /usr/local/bin/rootbridge-open
83b196cf2c39d0b90b5b1892db9767746a685c44335122f33b2f99fdff873575  librbf-rootbridge-opencode.so  /usr/local/bin/rootbridge-opencode
4b0ae52b083e8c52a9775b4acc677a3acf96f9a3e14596961e1e714a062d1c09  librbf-rootbridge-ptt-watch.so  /usr/local/bin/rootbridge-ptt-watch
6922f2f5268faf9b1f11f6225054931c41a2a31fe97ac0d8edd502dd92130350  librbf-rootbridge-speak-play.so  /usr/local/bin/rootbridge-speak-play
7dc8d14c449b82be7f950fe4879f0eb843a70437aba733fd84d144d63ac36aaf  librbf-rootbridge-speak.so  /usr/local/bin/rootbridge-speak
a36698efebd029287ae49fa602a80f9cc20d75299b50c8127919b29e241b95d0  librbf-rootbridge-update.so  /usr/local/bin/rootbridge-update
fdda951a9e8ab8fdc656444dba57bec2c95658c8f109339fcef249abfecfe644  librbf-settings-codex-review-managed-settings.json.so  /etc/claude-code/managed-settings.json
fd65de7f29a7937d95b05ebc312c05cd94c20ae7f295b8911b1957c16f6714ff  librbf-settings-codex-review-mods-managed-settings.json.so  /etc/claude-code/managed-settings.json
467a481bf86cfb35dc4323272f2601859023cff2589a3cfca84c6662e7de1f0c  librbf-settings-codex-review-mods-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
559f91b689c859cf8c89f5afa4065e687817e393b8cd1b71a83533260afb55e7  librbf-settings-codex-review-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
03a9361426aace3c0a9af23d0da572627db1326b5933f06ee23fee912cdeb4b7  librbf-settings-managed-settings.json.so  /etc/claude-code/managed-settings.json
1f64ec4d963e486455df911da1dda8722f5a18687f7a57375f2829c456fd42ae  librbf-settings-mods-managed-settings.json.so  /etc/claude-code/managed-settings.json
30be4a05f644287fc262a05c6bfeff9798b85f3a582cb22ae47bc3e2200c933a  librbf-settings-mods-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
972136a832bad0b1b01f31e3ec4e927f4a2989e7b973c1bbc73f8700fe742e11  librbf-settings-review-managed-settings.json.so  /etc/claude-code/managed-settings.json
7ac6bfec6d28f9b56f38de7f56cee97691a9636cbab17fb2bfad36f1959b0810  librbf-settings-review-mods-managed-settings.json.so  /etc/claude-code/managed-settings.json
325368f6ed7b86691ee2ab43451d5998b691de111fe4180cdee41787b4e710fa  librbf-settings-review-mods-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
de35c2b6a12186dff2010779b55e55fda2e116824ebaf12b5d38d2ce778740e5  librbf-settings-review-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
704869f038ec7d78ae2fefb72c7e99b75d643dfbbc1cbe8fc50aebe50ce96ce0  librbf-settings-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
9fea66f004b9eb72c50bf21e4e940e46dec03c69c55ae5810d87ac851233be6c  librbf-speak-english.txt.so  /usr/local/lib/termux-rootbridge/speak-english.txt
a413734c0ff0f26a3b1fde8527fa08b3b3b442e9d9446643b95b7f232037ecc7  librbf-speak-server.py.so  /usr/local/lib/termux-rootbridge/speak-server.py
3cbf642fb922c1133a00ed6c28ece01a362b929e6435fa67e1d2885d1cd9cec2  librbf-speak.py.so  /usr/local/lib/termux-rootbridge/speak.py
6cbcaa49de3d8a12829fb8019760b180e79dbf896653dd725eef2276da7032fe  librbfiles.so  the list of the files for the guest (../make-guest-files.sh)
0b52670959d67eaaf194253a7465fb3accd64f44f9e2f5e384dc1a4e3714c3b1  librbsession.so  ../guest/session.py
71983028b0c38e5e3efe635a3c249724d6af73dfee7c40731430b397599e6cb5  libtalloc.so  libtalloc 2.6.0 of Termux
```

proot is free software under the GPL (version 2 or later), libtalloc under the LGPL (version 3 or later), libandroid-shmem under a BSD licence; their sources and
the changes of Termux: <https://github.com/termux/proot> and <https://github.com/termux/termux-packages> (`packages/proot`, `libtalloc`, `libandroid-shmem`).

Besides them an app holds only its manifest, an empty `resources.arsc` (40 bytes) and the signature in `META-INF/`.

## The manifests

Decoded from the apps; the source is `../AndroidManifest.xml.in`. `../build.sh` fails when an app has other permissions than these.

### `rootbridge-agent-claude.apk`

SHA-256 `aaa9e869f7dc706dffce53fcd791984fcd4971f4b28df219979b90e5fe11f861`

```
<manifest android:versionCode="8" android:versionName="8.0" android:compileSdkVersion="37" android:compileSdkVersionCodename="DEV" package="dev.epaper.rootbridge.agent.claude" platformBuildVersionCode="37" platformBuildVersionName="DEV">
  <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="28">
  <uses-permission android:name="android.permission.INTERNET">
  <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE">
  <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE">
  <uses-permission android:name="android.permission.FOREGROUND_SERVICE">
  <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS">
  <uses-permission android:name="android.permission.RECORD_AUDIO">
  <application android:theme="@0x0103012b" android:label="Rootbridge claude" android:allowBackup="false" android:extractNativeLibs="true">
    <activity android:name="dev.epaper.rootbridge.agent.MainActivity" android:exported="true" android:launchMode="2">
      <intent-filter>
        <action android:name="android.intent.action.MAIN">
        <category android:name="android.intent.category.LAUNCHER">
    <service android:name="dev.epaper.rootbridge.agent.SessionService" android:exported="true">
    <provider android:name="dev.epaper.rootbridge.agent.RootPairing" android:exported="true" android:authorities="dev.epaper.rootbridge.agent.claude.pairing">
```

### `rootbridge-agent-codex.apk`

SHA-256 `bcf44ed06ad08f3a40717abdce0b8f0d4ec5428e6e2cf47b161a178b6cbb8d20`

```
<manifest android:versionCode="8" android:versionName="8.0" android:compileSdkVersion="37" android:compileSdkVersionCodename="DEV" package="dev.epaper.rootbridge.agent.codex" platformBuildVersionCode="37" platformBuildVersionName="DEV">
  <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="28">
  <uses-permission android:name="android.permission.INTERNET">
  <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE">
  <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE">
  <uses-permission android:name="android.permission.FOREGROUND_SERVICE">
  <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS">
  <application android:theme="@0x0103012b" android:label="Rootbridge codex" android:allowBackup="false" android:extractNativeLibs="true">
    <activity android:name="dev.epaper.rootbridge.agent.MainActivity" android:exported="true" android:launchMode="2">
      <intent-filter>
        <action android:name="android.intent.action.MAIN">
        <category android:name="android.intent.category.LAUNCHER">
    <service android:name="dev.epaper.rootbridge.agent.SessionService" android:exported="true">
    <provider android:name="dev.epaper.rootbridge.agent.RootPairing" android:exported="true" android:authorities="dev.epaper.rootbridge.agent.codex.pairing">
```

### `rootbridge-agent-opencode.apk`

SHA-256 `294350cb391f6ae2eb77e14d7d3871567ea1025606231bd87c5d920435239e78`

```
<manifest android:versionCode="8" android:versionName="8.0" android:compileSdkVersion="37" android:compileSdkVersionCodename="DEV" package="dev.epaper.rootbridge.agent.opencode" platformBuildVersionCode="37" platformBuildVersionName="DEV">
  <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="28">
  <uses-permission android:name="android.permission.INTERNET">
  <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE">
  <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE">
  <uses-permission android:name="android.permission.FOREGROUND_SERVICE">
  <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS">
  <application android:theme="@0x0103012b" android:label="Rootbridge opencode" android:allowBackup="false" android:extractNativeLibs="true">
    <activity android:name="dev.epaper.rootbridge.agent.MainActivity" android:exported="true" android:launchMode="2">
      <intent-filter>
        <action android:name="android.intent.action.MAIN">
        <category android:name="android.intent.category.LAUNCHER">
    <service android:name="dev.epaper.rootbridge.agent.SessionService" android:exported="true">
    <provider android:name="dev.epaper.rootbridge.agent.RootPairing" android:exported="true" android:authorities="dev.epaper.rootbridge.agent.opencode.pairing">
```
