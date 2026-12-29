# What is inside the apps (looked at with `python3 -I`, zipfile, 2026-12-29)

The apps lie in the release that `RELEASE` names, so this is what a reader can check without loading them. Version 6, built from commit bb909622.

## The code and the files

The same in every app of this version, byte for byte: `classes.dex`, and under `lib/arm64-v8a/` the rest. The third column says where a file comes from, or its place in the
guest. Those with a place in the guest are what `../make-guest-files.sh` makes from `../../guest` (made again from that commit and compared: equal; its list needs the sorting of `LC_ALL=C.UTF-8`). The files of Termux are
equal to the ones in the packages whose checksums `../build.sh` names, `classes.dex` is new in this version (`Guest.java` closes the folder of
the skill `/speak`). New against version 5 are also `speak.py`, the skill and the list of the files. In the three apps only the manifest and the signature differ.
Version 6 was not tried on a phone when this was written.

```
96860d78f55a8ad3d4146eb704ae3935c876ec0a0b44d77316a0c63f2ce304d5  classes.dex  ../src, built by ../build.sh
84475798e07c8174dbbfaec70a827fdb02f19ffa69a589380c13e7507fd0e731  libandroid-shmem.so  libandroid-shmem 0.7 of Termux
ef18c93524913172a5858f62945233c31a63e729ff21635a797a2703dba003a2  libproot-loader.so  proot 5.1.107.106 of Termux
b1e7e4c58043d0d2d1f995d4727952d860130e62d3eaca222f5efe72682701c7  libproot.so  proot 5.1.107.106 of Termux, asks for libtalloc.so instead of libtalloc.so.2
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
14f646cb3347117ab6226344b530fd74d39489de96bbdede2069849903a7e101  librbf-rootbridge-update.so  /usr/local/bin/rootbridge-update
c3d03e2d23c5d34d9ac306eb33925dbbe64880914f57e5788f6a26064717cf22  librbf-settings-codex-review-managed-settings.json.so  /etc/claude-code/managed-settings.json
482e7b4b1ed8f4e139f6de1315efb76cebf71470551445dc794238308356284e  librbf-settings-codex-review-mods-managed-settings.json.so  /etc/claude-code/managed-settings.json
883fb78fda82a5423105c0fb8b7a2854701c966b37c1389c1ed375b5a2822c42  librbf-settings-codex-review-mods-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
6938fa1d4ed01f97892c096f3d8155395ad5d7e38b783542e186383d35a338bd  librbf-settings-codex-review-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
1ac56cabe63d51ce5bc1dd415b54ec015c6c78dc7e35cbbd9ac112063dbfc2f7  librbf-settings-managed-settings.json.so  /etc/claude-code/managed-settings.json
1805a6688772ac06f7cf989a8f5fc39ecbfda78ee15bcf02df79e6467fb993ed  librbf-settings-mods-managed-settings.json.so  /etc/claude-code/managed-settings.json
a7a5580a13001db47b1547e282cf2f71f7b3211284ff4e7ffa1f41df4013d77e  librbf-settings-mods-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
d3c84b5b88580583832fbba3820b3ffd9a7992cc856b6b876b2b9fa546d9af7d  librbf-settings-review-managed-settings.json.so  /etc/claude-code/managed-settings.json
4bf0dddd1c34eae0f22cb2ea54807de6b4b8dbe96f91267f15a7ed16c3d1670a  librbf-settings-review-mods-managed-settings.json.so  /etc/claude-code/managed-settings.json
bbed19cbc870cb28fbbca6ee5ebe55c0d70fbf2bbc8bf8e4fef560b7dafca6c0  librbf-settings-review-mods-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
8d2c689d2cf5e274e96e04972ae4ca90d7c2706eecc36463bf8dfff2ce372954  librbf-settings-review-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
001f1fec191bf9d9ec18dc22d8febe390ece3c16eb6205dda2e6d935b2868625  librbf-settings-speak-managed-settings.json.so  /etc/claude-code/managed-settings.json
9fea66f004b9eb72c50bf21e4e940e46dec03c69c55ae5810d87ac851233be6c  librbf-speak-english.txt.so  /usr/local/lib/termux-rootbridge/speak-english.txt
414e2f635e0799e868a814cd7173d0ffb7731ae4f7431dbfe9f5307eb3977f9d  librbf-speak-server.py.so  /usr/local/lib/termux-rootbridge/speak-server.py
2ee490f7ba7a786c9923c6287aef1da82a45092ca488b360752c34a585d8f0c2  librbf-speak.py.so  /usr/local/lib/termux-rootbridge/speak.py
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

SHA-256 `ead150f5112377d66d9670f35fc8d7aa9c90b62247527d02168b062753b0d09e`

```
<manifest android:versionCode="6" android:versionName="6.0" android:compileSdkVersion="37" android:compileSdkVersionCodename="DEV" package="dev.epaper.rootbridge.agent.claude" platformBuildVersionCode="37" platformBuildVersionName="DEV">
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

SHA-256 `9368154d334add8c36c4cfe2cf12a6afb368078e4315a18dc28b17f5ac34383a`

```
<manifest android:versionCode="6" android:versionName="6.0" android:compileSdkVersion="37" android:compileSdkVersionCodename="DEV" package="dev.epaper.rootbridge.agent.codex" platformBuildVersionCode="37" platformBuildVersionName="DEV">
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

SHA-256 `4f9a27a77f7bef531bd3ad3187ca8c318ec77d16dfff141a27ec8596a19da2d9`

```
<manifest android:versionCode="6" android:versionName="6.0" android:compileSdkVersion="37" android:compileSdkVersionCodename="DEV" package="dev.epaper.rootbridge.agent.opencode" platformBuildVersionCode="37" platformBuildVersionName="DEV">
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
