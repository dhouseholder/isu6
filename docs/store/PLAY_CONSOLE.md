# Space Avatar — Google Play publishing runbook

Internal tech demo release: `build\Space Avatar.aab` (v1.0 / versionCode 1, arm64-v8a, targetSdk 36).
Flow: **internal → closed → production**.

## Assets (all in `docs/store/`)

| Asset | File | Spec |
|---|---|---|
| App icon | `icon_512.png` | 512×512 PNG |
| Feature graphic | `feature_graphic_1024x500.png` | 1024×500 |
| Phone screenshots | `shots\shot1.png` … `shots\shot4.png` | 1080×1920 (9:16 portrait) |

> All art is placeholder (DESIGN.md §9.4); shipped as-is by decision. The title card
> reads "Property of Vengde Soft — Not for Distribution" — internal demo only, do not
> promote publicly.

## Before you start — you need

- [ ] Your **contact email** (required in the listing)
- [ ] **Tester email(s)** for the internal track (min 1 — your own works; max 300)
- [ ] Tester email(s) or a public URL for the closed track (later)
- [ ] Access to the Play Console with an active, verified developer account ✓ (done)

## Step 1 — Create the app

1. [play.google.com/console](https://play.google.com/console) → **Create app** (left sidebar).
2. Name: `Space Avatar` · Default language: `English (United States)` · App type: `App` · Category: `Strategy`.
3. Accept the terms (Developer Distribution Agreement, Play data policy).

## Step 2 — Store listing

Tab: **Store listing → Phone**.

- **App name**: `Space Avatar`
- **Short description** (paste as-is, 78 chars):

  > Pilot a space shrimp across a seeded hex-galaxy. Turn-based jumps, fuel, fog of war.

- **Full description** (paste as-is):

  ```text
  SPACE AVATAR (working title; also known as "Space Shrimp" / ISU-6) is an early tech demo of a turn-based space exploration game, built in Godot 4.7.

  You pilot a small ship — drawn, for now, as a space shrimp — across a procedurally generated galaxy of 721 hexes. Most of the galaxy is empty space. You can only see 3 hexes around the ship, and every jump burns fuel, so exploring is a series of choices about where to spend a limited budget.

  HOW IT PLAYS
  • Seeded, deterministic galaxies: the same seed always generates the same map, the same systems and the same fuel costs.
  • Turn-based movement: pick an adjacent hex as your destination, then press End Turn. One jump per turn.
  • Every jump costs 1–11 fuel (two dice, minus one). You start with 200 fuel — about 33 jumps.
  • Fog of war: hexes in sight are shown in full colour, remembered hexes stay on the map dimmed, and the rest is dark fog.
  • Tap a visible system to open the info panel: name, planet type, danger level and resources.

  WHAT'S IN THIS BUILD
  • Title screen and exploration world
  • 721-hex seeded galaxy with star systems, nebulae and asteroid fields
  • Fog of war with visible / remembered / unseen states
  • Fuel bar HUD and system info panel

  CURRENT LIMITS (it's a demo)
  • No win condition, and running out of fuel has no effect yet.
  • Resources and danger levels are displayed but not usable.
  • Artwork, music and sound effects are placeholder.

  This is an internal tech demo build (v1.0, code 1).
  ```

- **Upload assets**: feature graphic, app icon, and the 4 phone screenshots (`shots\shot1.png`–`shot4.png`).
- **Contact email**: your email.
- **Privacy policy**: not needed (the app collects no data — no networking, ads or analytics). Leave blank if the form allows; if it blocks, point it at the developer account page.

## Step 3 — App content

Tab: **App content**.

- **Target audience**: General audiences = Yes. Content suitable for children under 13 = **No** (not a kids' app).
- **Content rating (IARC)** — answer **No** to every item:
  - Cartoon or realistic violence / blood: No
  - Nudity or sexual references: No
  - Profanity: No
  - Fearing content / horror or disturbing: No
  - Alcohol, drugs or tobacco (references, use, unsimulated): No
  - Simulated or realistic gambling: No
  - In-game purchases: No
  - In-game chat / user-generated content / downloadable interactive features: No
  - Third-party ads / links: No
  - → Resulting rating: **E (Everyone)**.
- **Data safety**: "Does your app collect or share data?" → **No data collected or shared**. (No further questions.)
- **In-app purchases**: none. **Ads**: none.
- **Content rights**: you own this content (the game is your own; media is royalty-free placeholder).

## Step 4 — Internal testing (first upload)

1. Tab **Release** (or Testing) → **Internal testing** → **Create release** → **Upload**.
2. Upload `build\Space Avatar.aab`. Version name: `1.0` (versionCode 1 is baked in).
3. **Testers**: add your email(s) (internal track = email list, max 300).
4. Save as **Draft**, then **Rollout to internal testing**.
5. Review is fast (usually hours to a day). Track status shows *In testing* / *Active*.
6. Testers install via the **test link** (email/QR in the track). Note: an **AAB cannot be sideloaded**. Fallback for a quick manual check: `build\test\Space Avatar (debug).apk`.

## Step 5 — Closed testing

1. **Closed testing** → **Create closed testing** track.
2. Testers: email list (max 10,000) or a public opt-in URL — your choice.
3. **Promote instead of re-uploading**: Internal testing track → **Promote** → pick the closed track → select release `1.0 (code 1)` → Promote. (Same versionCode, no re-upload.)
4. Wait for the promoted release to pass review on the new track.

## Step 6 — Production

1. **Production** → **Promote** from the closed track → same release `1.0 (code 1)`.
2. Rollout: choose **Staged rollout** starting at **10%**, watch **Play vitals** (crash rate, ANR, stuck rate) in the *Diagnostics* tab for a few days, then **Roll out to 100%**.
3. Production review typically takes 1–7 days (usually 1–2).

## After launch — do not forget

- **Every future upload needs a higher versionCode** (next = 2) and a new version name; re-export the AAB from the editor (see `docs/ANDROID_BUILD.md` §5/§9).
- **Play App Signing** is enabled on first upload and permanently binds the app to the upload certificate. The release keystore `D:\.godot\keys\spaceavatar.keystore` (CN=Vengde Soft, SHA-1 `BB:2D:…:2A`) must never be lost or deleted — password is in your password manager.
- Target SDK is already 36 (Android 16) — satisfies Play's Aug 31 2026 requirement.
