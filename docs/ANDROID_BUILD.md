# Android release build — Google Play AAB

| | |
|---|---|
| **Target** | Google Play, package `com.vertigodynamics.spaceavatar` |
| **Engine** | Godot 4.7.2-stable |
| **Format** | AAB (App Bundle) via Gradle, arm64-v8a only |
| **Play requirements** | targetSdk 36, 16 KB page sizes (NDK 28.1) |
| **Signing** | Release keystore (PKCS12, alias `spaceavatar`) |
| **Document date** | 2026-12-04 |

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
# Stop Gradle forking its long-lived daemon: the daemon inherits the export's stdout
# pipe and holds it open after the build, so the export command never returns (section 11).
$env:GRADLE_OPTS = "-Dorg.gradle.daemon=false"

# once after any texture change:
godot --headless --path . --import

# the output folder must already exist — the CLI does not create it:
New-Item -ItemType Directory -Force -Path build | Out-Null
godot --headless --path . --export-release "Android" "build/Space Avatar.aab"
```

The first Gradle run downloads the Gradle distribution and the Android Gradle Plugin (about 1.1 GB into `%USERPROFILE%\.gradle`); later builds are fast. `--export-release` is the release export — the "With Debug" checkbox in the editor is a separate preset option, not a CLI flag.

**Before every upload, bump `version/code` and `version/name` in `export_presets.cfg`** — Play rejects an AAB whose versionCode is not higher than the current one on the track (see section 9).

If the export runs backgrounded or its shell report is missing, verify the result with `Test-AabBuild` (section 10) — never trust the background report.

For a quick on-device check instead of a Play upload, see section 12 (debug test APK — no release password needed).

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

---

## 10. Long builds: background runs and the completion check

The section 5 command can outlive a foreground shell window. Two timings to know:

| Step | Approximate duration |
|---|---|
| First Gradle run (downloads the Gradle distribution + Android Gradle Plugin, ~1.1 GB) | 30–60 min |
| Warm release export (cached Gradle/AGP) | 2–5 min (≈1 min observed 2026-12-04 with the daemon disabled, section 11) |
| `--import` after store-texture changes | under 1 min |

**Run warm builds foreground** with a 15-minute timeout; only the first (cold) build is worth backgrounding.

Two failure modes make the exit code of a backgrounded build unreliable (both observed 2026-12-03):

1. **A signing failure leaves the stale AAB in place.** A wrong keystore password or alias makes the exporter abort *before* Gradle runs, and the previously built AAB stays on disk, untouched. `build/Space Avatar.aab` still exists and still passes verification — its existence, or even a green `jarsigner -verify`, does not prove this build ran.
2. **Backgrounded shells report spurious errors.** A command moved to the background can be reported with `Shell.NotFoundError` on completion, no exit code — even when it succeeded (a fresh, valid AAB had been produced).

Conclusion: **never trust the background report — verify the artifact.** The check below is the single source of truth.

### The completion check

`jarsigner` proves integrity (complete, signed bundle), not freshness — the stale AAB verifies too. Combine four checks into one verdict:

1. No `java` / `Godot*` process running → the build isn't in flight. (Caveat: an open editor or any other Java app yields a false `IN-PROGRESS` — and an **idle Gradle daemon is the classic false positive**: it can outlive a finished build by up to 3 hours, so a `java` process is not evidence a build is in flight. Section 11.)
2. AAB `LastWriteTime` is newer than the moment the export command was launched → this file came from this run (this is what catches failure mode 1).
3. `jarsigner -verify` output contains `jar verified.` → the bundle is complete and signed.
4. Signer certificate SHA-1 matches the section 9 reference → the release key was actually used.

```powershell
function Test-AabBuild {
    param(
        [string]$AabPath = "build\Space Avatar.aab",
        [datetime]$BuildStart,        # set immediately before the export command
        [string]$Jarsigner = "C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot\bin\jarsigner.exe",
        [string]$Keytool   = "C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot\bin\keytool.exe",
        [string]$ExpectedSignerSha1 = "BB:2D:33:D1:4D:0E:12:DA:5B:87:01:C2:2A:78:22:D5:D8:6E:13:2A"
    )
    if (Get-Process -Name "java", "Godot*" -ErrorAction SilentlyContinue) { return "IN-PROGRESS" }
    if (-not (Test-Path $AabPath)) { return "MISSING" }
    if ((Get-Item $AabPath).LastWriteTime -lt $BuildStart) { return "STALE" }
    if (-not (& $Jarsigner -verify $AabPath 2>&1 | Select-String "jar verified\.")) { return "CORRUPT" }

    # The signer certificate lives at META-INF/SPACEAVA.RSA inside the AAB (section 6).
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $tmp = Join-Path $env:TEMP "spaceavatar_signer_$(Get-Random).cer"
    $zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $AabPath))
    try {
        $fs = [System.IO.File]::Create($tmp)
        $zip.GetEntry("META-INF/SPACEAVA.RSA").Open().CopyTo($fs)
        $fs.Close()
    } finally { $zip.Dispose() }
    $sha1 = (& $Keytool -printcert -file $tmp |
            Select-String "SHA1: ([0-9A-F]{2}(?::[0-9A-F]{2}){19})" | Select-Object -First 1).Matches[0].Groups[1].Value
    Remove-Item $tmp

    if ($sha1 -ne $ExpectedSignerSha1) { return "WRONG-SIGNER" }
    return "OK"
}
```

Usage (from the project root):

```powershell
$buildStart = Get-Date   # immediately before the export
& "D:\.godot\bin\Godot_v4.7.2-stable_win64_console.exe" --headless --path . --export-release "Android" "build/Space Avatar.aab"
Test-AabBuild -BuildStart $buildStart    # OK | IN-PROGRESS | STALE | CORRUPT | WRONG-SIGNER | MISSING
```

Gotcha: this JDK's `jarsigner -verify -verbose -certs` does **not** print the SHA-1 fingerprint (only the DN and validity period), which is why the check extracts the certificate and reads it with `keytool -printcert`.

### Status-checker automation (for backgrounded builds)

For cold builds, create a repeating automation that runs the check every 5 minutes and deletes itself when the build is handled. A **prompt action** is the right shape: unlike a bare shell action, it can stop itself and report the outcome.

```json
{
  "name": "aab-export-status-check",
  "trigger": { "type": "every", "every": "5 minutes" },
  "expires": "in 2 hours",
  "action": {
    "type": "prompt",
    "prompt": "Scheduled AAB build check. Define Test-AabBuild from docs/ANDROID_BUILD.md section 10 and run it on build/Space Avatar.aab with -BuildStart <ISO timestamp captured before the export>. Verdict OK: tell the user the build succeeded (include the bundle size), then find the automation named aab-export-status-check (automation list) and delete it. IN-PROGRESS or MISSING: stay silent. STALE, CORRUPT or WRONG-SIGNER: report the failure, then delete the automation."
  }
}
```

Rules:

- `expires` is mandatory — a repeating automation must be bounded, because a shell action cannot delete itself and even a prompt action must not run forever. Two hours comfortably covers a cold build.
- Embed the build-start timestamp in the prompt at creation time; the checker has no other way to know it.
- One checker per build. Deletion by name at the end of the run leaves the next build's checker free to start fresh.
- A code action (no model) can do the same with less spend, but the snippet must be inlined and it depends on the shell tool being in the Code Mode catalog — the prompt action is the safer default.

---

## 11. The Gradle daemon hang — why the export command never returns

**Investigated and fix verified 2026-12-04** (test APK export, Godot 4.7.2, Gradle 8.11.1, Windows PowerShell). This is the root cause behind the "background reports missing or spurious" symptoms in section 10 — the reports weren't spurious, the shell was waiting on a dead build forever. It is also a known Godot issue: [godotengine/godot#97049](https://github.com/godotengine/godot/issues/97049) — the export freezes, and `java` processes survive a force-quit of the editor.

### The symptom

The export command never returns — not after the build finishes, not minutes later, not ever. Meanwhile the APK/AAB is fully written at the export path and passes verification minutes into the "hang". The shell's completion report arrives only when the run is force-killed (and then looks like a spurious failure) or the machine reboots.

### The root cause

Godot runs `gradlew` with a stdout pipe and **reads it until EOF before exiting**. Anything that keeps the pipe open keeps Godot alive. The Gradle client JVM forks a **daemon** (`org.gradle.launcher.daemon.bootstrap.GradleDaemon`), and the daemon inherits the client's stdout handle. The build finishes, the client JVM exits — but the daemon, idle up to 3 hours by default, still holds the pipe. Godot never sees EOF and never exits. (Note: the pipe is Godot's own, so this happens even without any PowerShell pipeline; a `| Select-Object …` around the command just hangs too.)

Captured live on 2026-12-04:

| Time | Event |
|---|---|
| 22:51:23 | export command starts (Godot, PID 10000) |
| 22:51:30 | Gradle client (PID 14820) forks the daemon (PID 7896) |
| 22:52:09 | APK fully written at the export path, passes verification |
| ~22:52 | client 14820 exits; **Godot still running with no live child processes** — blocked on the pipe |
| 23:05 (~15 min later) | daemon 7896 still alive. `Stop-Process` on it → Godot exits within 5 s, the shell completes `EXIT: 0`, log ends `[ DONE ] export` |

The kill is the proof: removing the one process still holding the pipe unblocked the whole chain, and the "missing" shell report turned out to be a clean success.

### The fix (verified)

Run the Gradle build **in-process** so no daemon is ever forked. The client JVM exits with the build, the pipe closes, and the export command returns on its own:

```powershell
$env:GRADLE_OPTS = "-Dorg.gradle.daemon=false"
```

Set it alongside the other build env vars (section 5). Verified 2026-12-04: a warm test-APK export ran 23:14:40 → 23:15:38 (58 s), returned `EXIT: 0` by itself, and left no `java` / `Godot*` process behind; the APK re-verified (version 1.001 / code 2).

Persistent alternative: add `org.gradle.daemon=false` to `android/build/gradle.properties` (local, gitignored template file — re-add it if the template is ever reinstalled via *Project → Install Android Build Template*).

Trade-off: each build pays the JVM/Gradle startup cost instead of reusing the daemon. Irrelevant next to the minutes the hang costs.

### Unsticking an already-hung run

Do **not** force-kill Godot mid-build (that is how #97049's zombie `java` processes were born). Once the artifact exists and is fresh (section 10 checks 2–4), kill the orphaned daemon — closing the pipe unblocks Godot and the shell completes on its own:

```powershell
Get-CimInstance Win32_Process -Filter "Name='java.exe'" |
    Where-Object { $_.CommandLine -like "*GradleDaemon*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
```

`gradlew.bat --stop` from `android/build` does the same thing politely. Either way, verify the artifact per section 10 afterwards — while this hang is in play, the shell's exit code is not a signal.

---

## 12. Debug export — a test APK for on-device visual confirmation

For installing a build on a phone to check the UI, without a release password or a Play upload. (The section 5 flow builds the release AAB; this is the test-APK variant of it.)

- **Preset:** `Android (test APK)` (preset.1 in `export_presets.cfg`) — Gradle build, **APK** (`export_format=0`), output `build/test/Space Avatar (debug).apk`, its own `version/code` + `version/name` (kept separate from the release preset).
- **Command:** the same env vars as section 5 **minus the release-keystore ones**, plus `--export-debug` instead of `--export-release`:

  ```powershell
  $env:JAVA_HOME = "C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot"
  $env:ANDROID_HOME = "D:\Android\Sdk"
  $env:ANDROID_SDK_ROOT = "D:\Android\Sdk"
  $env:GRADLE_OPTS = "-Dorg.gradle.daemon=false"
  New-Item -ItemType Directory -Force -Path build\test | Out-Null
  godot --headless --path . --export-debug "Android (test APK)" "build/test/Space Avatar (debug).apk"
  ```

- **Signing:** no keystore password needed. The `keystore/*` fields are left empty and a debug export signs with Godot's auto-generated debug keystore at `%APPDATA%\Godot\keystores\debug.keystore` (CN=Godot, O=Stichting Godot).
- **Version:** bump `version/code` (and `version/name`) in the *test* preset before exporting — a device won't install a lower code over what it has.
- **Verify:** the section 10 checks still apply for freshness, but the AAB-specific `jarsigner` procedure does not. A debug APK verifies directly: `D:\Android\Sdk\build-tools\36.1.0\apksigner.bat verify --print-certs "<apk>"` (expect the CN=Godot debug certificate), and `aapt2 dump badging` shows the package, versionCode and versionName.
- **Timing:** warm, daemon off — about 1 minute (≈50 s observed 2026-12-05).
- **Gotcha — the signature differs from the release app.** The debug certificate is not the release certificate (section 9), so a phone that already has a release-signed build of `com.vertigodynamics.spaceavatar` will refuse the install (signature mismatch) — uninstall the app first. Debug builds are for device checks only; never upload one to Play.

### Uploading the test APK to Google Drive (rclone)

The test APK is distributed by putting it on Google Drive, not a Play track. rclone is already set up on this machine with one remote, `gdrive:`.

- **Binary:** `D:\.godot\tools\rclone\rclone.exe` — not on `PATH`; call it with the full path.
- **Upload** with `copy` (never `move` — the local build stays for verification and re-uploads):

  ```powershell
  & "D:\.godot\tools\rclone\rclone.exe" copy "build\test\Space Avatar (debug).apk" "gdrive:ISU-6/"
  ```

  `copy` **overwrites** any existing file with the same name on Drive — that is the default and the desired behavior; do **not** add `--ignore-existing`, which would silently keep the stale APK. The APK keeps its local file name, so each build replaces the previous one — the version bump (section 12) is what distinguishes builds on Drive.
- **Verify the upload.** `rclone copy` exits 0 only on success, but confirm the remote file matches the local one byte-for-byte:

  ```powershell
  & "D:\.godot\tools\rclone\rclone.exe" lsl "gdrive:ISU-6/"
  (Get-Item "build\test\Space Avatar (debug).apk").Length
  ```

  The two sizes must be equal (verified 2026-12-05: both 92,251,682 bytes).
- **Own client_id (since 2026-12-05):** the `gdrive:` remote uses its own Google OAuth client_id — `client_id`/`client_secret` in the `[gdrive]` section of `%APPDATA%\rclone\rclone.conf` — replacing rclone's shared one, which Google retired during 2026. The old retirement NOTICE no longer appears. If Drive access ever breaks (e.g. `invalid_grant`), re-authenticate with `rclone config reconnect gdrive:` and complete the sign-in in **Firefox** — Google blocks Edge with "This browser or app may not be secure". The OAuth client (Desktop app type, Google Drive API enabled) lives in a Google Cloud project; see <https://rclone.org/drive/#making-your-own-client-id> if it ever needs to be recreated.
