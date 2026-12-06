# Agent instructions

## Before any task
- Read `docs/DESIGN_SUMMARY.md` first — it explains game flow, core loop, galaxy, fleet, fuel, fog, UI, art, technical design).
- For Android builds/exports, follow `docs/ANDROID_BUILD.md`.
- If asked to "implement the Plan" and there is no plan in the conversation, then use the newest file in 'C:\Users\Shadow\.opencode\plan' as the plan.

## Git
1. `git checkout master; git pull`
2. `gh pr list --base master --state open`. If any PRs are open, stop and ask the user for guidance.
3. Create a branch from master (`feat/…`, `fix/…`, `chore/…`, `docs/…`). Never edit or commit to master.
4. After making changes: commit and test. If the test is successful then open a PR and immediately merge it. CI runs the test suite on every PR but don't wait for CI test suite to finish if local testing was successful; merge the PR.

## Build
After every successfully merged PR, build a debug export APK and upload it to Google Drive (`docs/ANDROID_BUILD.md` §12, including the rclone upload instructions there). Skip this step when the merged PR is itself a debug-build version bump — the build it produced already went to Drive, and building again would loop.

Debug export APKs (`docs/ANDROID_BUILD.md` §12): the `version/code`/`version/name` bump in `export_presets.cfg` is the only tracked change a debug build makes — do it on a branch and open a PR after the bump. The APK output is gitignored. Never bump versions directly on master. Instructions for rclone are in docs/ANDROID_BUILD.md

## Tools
- Godot 4.7.2 only. Use `D:/.godot/bin/Godot_v4.7.2-stable_win64_console.exe` for command-line and headless runs.
- Import first so new `class_name` scripts are registered:
  `D:/.godot/bin/Godot_v4.7.2-stable_win64_console.exe --headless --path . --import`
- Shell is Windows PowerShell 5.1: no `&&` (use `;`), use forward slashes in paths.
- Run scripts with `powershell -ExecutionPolicy Bypass -File <script>.ps1`.
- Powershell mangles quoting. Use text files / body files / ps1 script files when possible.

## Compaction
- If the user asks to compact the conversation, run the OpenCode CLI bundled with the desktop app against the current session (its id is in `$env:OPENCODE_SESSION_ID`):
  `& "C:\Users\Shadow\AppData\Local\Programs\ai.opencode.desktop\resources\opencode-cli.exe" api post /api/session/$env:OPENCODE_SESSION_ID/compact --data '{}'`

## Tests
- The suite is in `tests/` (see `docs/DESIGN.md` §10.2).
- Run all tests: `powershell -ExecutionPolicy Bypass -File tools/run_tests.ps1`
- Every test has a 30-second watchdog. Only raise a timeout via `TEST_TIMEOUTS` in `tests/test_galaxy_generator.gd`, with a comment explaining why.
- Regenerate the golden snapshot (`-- --update-golden`) only when a change to generation is intentional.
- Only write tests for features that already exist.

## Working style
- You cannot see the game. Never claim something looks right. Check the Godot output and logs, then ask the user for visual feedback and iterate.
- Work one step at a time; don't implement beyond the current step.
- When creating a plan, write separate steps for tests. Don't put tests in the same step as feature implementation.
- When implenting a plan, compact after completing a step, before starting a new step. There should be a single compaction in between steps.
