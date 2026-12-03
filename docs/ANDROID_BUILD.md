# Android release build — Google Play AAB

| | |
|---|---|
| **Target** | Google Play, package `com.vertigodynamics.spaceavatar` |
| **Engine** | Godot 4.7.2-stable |
| **Format** | AAB (App Bundle) via Gradle, arm64-v8a only |
| **Play requirements** | targetSdk 36, 16 KB page sizes (NDK 28.1) |
| **Signing** | Release keystore (PKCS12, alias `spaceavatar`) |
| **Document date** | 2026-12-03 |

This is the runbook for producing the signed release AAB that gets uploaded to the Play Console. It records the steps that worked end-to-end (first successful build, 2026-12-03), including the gotchas that cost debugging time. Section 9 lists the exact values the first build produced, for comparison against future builds.

---

## 1. Toolchain (one-time setup)

Everything below lives outside the repo; none of it is committed.

- **JDK 17** — Temurin 17.0.21, at `C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot`
- **Android SDK** — at `D:\Android\Sdk`, with build-tools (35.0.1, 36.1.0), platform 35, CMake, and **NDK 28.1.13356709** (NDK r28+ compiles with 16 KB page alignment, which is why Play accepts the build)
- **Godot 4.7.2 editor** — at `D:\.godot\bin\`
- **Export templates** — `%APPDATA%\Godot\export_templates\4.7.2.stable\` (installed via the editor's Editor Settings)
- **Editor settings** — `editor_settings-4.7.tres` points `java_sdk_path` at the JDK and `android_sdk_path` at `D:/Android/Sdk` (needed for the editor GUI; the headless CLI uses the environment variables in section 5 instead)

## 2. Project settings

One project setting is required for Android export, and it has a trap.

**ETC2/ASTC compression must be enabled**, or the exporter refuses to run. The setting goes in `project.godot`:

```ini
[rendering]
textures/vram_compression/import_etc2_astc=true
```

**The trap:** in `project.godot` the section header is part of the key. Under `[rendering]`, the full key is already `rendering/textures/vram_compression/import_etc2_astc`. Writing the full path there double-prefixes it (`rendering/rendering/...`) and the line is silently ignored — `has_setting()` reports true, `get_setting()` returns the default. If the exporter keeps complaining about ETC2/ASTC after you "enabled" it, this is why.

## 3. Gradle build template

The preset uses a Gradle build, which needs Godot's Android source tree inside the project. The 4.7 layout is:

```
android/                      (gitignored — see .gitignore)
├── .build_version            contains exactly: 4.7.2.stable
└── build/
    ├── .gdignore             empty file
    ├── build.gradle
    ├── config.gradle
    ├── gradle/  gradlew  gradlew.bat  ...
    ├── res/  src/  libs/  assetPackInstallTime/
    └── ...
```

- In the editor GUI: *Project → Install Android Build Template* does all of this automatically.
- Headless/manual: extract `%APPDATA%\Godot\export_templates\4.7.2.stable\android_source.zip` into `android/build/`, then write `4.7.2.stable` to `android/.build_version` and create an empty `android/build/.gdignore`.
- The exporter validates `.build_version` against the running engine version and aborts the export if they disagree, so this file must be rewritten whenever the Godot version changes.

## 4. Export preset

`export_presets.cfg` (committed) defines the `Android` preset:

- Gradle build, `export_format=1` (**AAB**; 0 = APK)
- arm64-v8a only
- Package `com.vertigodynamics.spaceavatar`, name *Space Avatar*, version `1.0`
- Launcher icons and splash from `gfx/launcher/` (`main_192.png` full-bleed, adaptive foreground with the art centered in the 264×264 safe zone, solid background)
- **Signing via environment variables** — the keystore path/alias/password fields are empty in the preset; the exporter picks them up from `GODOT_ANDROID_KEYSTORE_RELEASE_PATH/USER/PASSWORD`, so no secret ever lands in the repo

## 5. Building the AAB

From the project root (PowerShell):

```powershell
$env:JAVA_HOME = "C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot"
$env:ANDROID_HOME = "D:\Android\Sdk"
$env:ANDROID_SDK_ROOT = "D:\Android\Sdk"
$env:GODOT_ANDROID_KEYSTORE_RELEASE_PATH = "D:\.godot\keys\spaceavatar.keystore"
$env:GODOT_ANDROID_KEYSTORE_RELEASE_USER = "spaceavatar"
$env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD = "<from password manager — never commit it>"

# once after any texture change:
godot --headless --path . --import

# the output folder must already exist — the CLI does not create it:
New-Item -ItemType Directory -Force -Path build | Out-Null
godot --headless --path . --export-release "Android" "build/Space Avatar.aab"
```

The first Gradle run downloads the Gradle distribution and the Android Gradle Plugin (about 1.1 GB into `%USERPROFILE%\.gradle`); later builds are fast. `--export-release` is the release export — the "With Debug" checkbox in the editor is a separate preset option, not a CLI flag.

**Before every upload, bump `version/code` and `version/name` in `export_presets.cfg`** — Play rejects an AAB whose versionCode is not higher than the current one on the track (see section 9).

## 6. Verifying the AAB

1. **Signature.** `jarsigner -verify "build\Space Avatar.aab"` must end with `jar verified.` (the AAB-level signature covers `BundleConfig.pb`, the module set, and all bundle metadata).
2. **Signer identity.** The certificate embedded in `META-INF/SPACEAVA.RSA` must match the release keystore — every future release of this app must carry the same certificate, so a mismatch means the wrong key was used. For this app the certificate is `CN=Vengde Soft, O=Vengde Soft, C=US` with SHA-1 `BB:2D:33:D1:4D:0E:12:DA:5B:87:01:C2:2A:78:22:D5:D8:6E:13:2A`; compare against `keytool -list -keystore D:\.godot\keys\spaceavatar.keystore`.
3. **Contents.** An AAB is a zip; extract it and read `base/manifest/AndroidManifest.xml` (binary AXML — the strings are readable directly, or use `aapt2 dump` on the extracted base module) to confirm package, versionCode, versionName, targetSdk. `base/` holds `dex/`, `lib/arm64-v8a/`, `res/`; game assets (including `assets.sparsepck`) live in the `assetPackInstallTime/` module — that two-module split is Godot 4.7's normal bundle layout, not a mistake.

Note: `apksigner verify` does **not** work directly on an AAB (it expects an APK and fails with "Missing AndroidManifest.xml") — that's why verification goes through `jarsigner` and the extracted modules.

## 7. Benign warnings

These appear during a healthy build and can be ignored:

- `Could not find version of build tools that matches Target SDK, using 35.0.1` — build-tools 36 is not required for the build
- `Detected another project.godot at res://android/src/instrumented/assets. The folder will be ignored.` — the instrumented-test copy in the template, skipped by design

## 8. Release keystore

- Location: `D:\.godot\keys\spaceavatar.keystore` (outside the repo, on purpose)
- Alias `spaceavatar`, RSA-2048, PKCS12, CN=Vengde Soft, O=Vengde Soft, C=US, 10000-day validity
- **The password is in the developer's password manager. It is not in this repo and must never be committed.** Losing it means every future release is un-signable with the original certificate — Play ties the app to the certificate of its first upload.

## 9. First build, 2026-12-03 (reference values)

| Property | Value |
|---|---|
| File | `build/Space Avatar.aab` |
| Size | 35.4 MB |
| Package | `com.vertigodynamics.spaceavatar` |
| versionName / versionCode | 1.0 / 1 |
| minSdk / targetSdk / compileSdk | 24 / 36 / 36 |
| ABIs | arm64-v8a |
| appCategory | game |
| extractNativeLibs | false |
| Signer SHA-1 | `BB:2D:33:D1:4D:0E:12:DA:5B:87:01:C2:2A:78:22:D5:D8:6E:13:2A` |
| Signer SHA-256 | `63:C8:C6:45:CE:29:47:E0:B7:25:61:40:5D:B2:EF:2E:45:87:3E:27:64:94:15:FC:00:27:3F:FE:0A:B2:2C:DF` |

For the next upload, bump the version (code and name) in `export_presets.cfg` before re-exporting — Play rejects an AAB whose versionCode is not higher than the current one on the track.
