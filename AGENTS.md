Project documentation is in docs\DESIGN.md
Godot binaries are in D:\.godot\bin\
Build Runbook can be found in docs\ANDROID_BUILD.md
Agent has no visual input: must NOT claim visual correctness; must ask the user for visual feedback and iterate.
Git: Before the first edit, do a 'git checkout master; git pull' and then use gh to check for any pending PRs on master. If there are unapplied PRs on master then halt and ask the user for guidance. Then create a branch from master. Do not make any changes to tracked files in master. You are not allowed to edit master.
PowerShell — && is not supported (old version of PowerShell). Either use ; or run the commands separately. The execution policy prevents running scripts; bypass the execution policy.
Focus on completing tasks one step at a time and iterating. Don't read too far ahead. Don't try to create tests if the feature has not been implemented yet.
