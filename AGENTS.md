Project documentation is in docs\DESIGN.md
Godot binaries are in D:\.godot\bin\
Agent has no visual input: must NOT claim visual correctness; must ask the user for visual feedback and iterate.
Git: Create branch before first edit. Create the branch from a clean master copy of master. Before creating the branch, use gh to ensure there are no pending PRs on master. If there are unmerged PRs, halt and ask the user to merge the PR or confirm that work should continue with an unapplied PR. Commit at end of each milestone (steps). When a request is complete, push the branch to github and create a PR with gh. Never make changes to any tracked files in the master branch.
PowerShell — && is not supported (old version of PowerShell). Either use ; or run the commands separately
Focus on completing tasks one step at a time and iterating. Don't read too far ahead. Don't try to create tests if the feature has not been implemented yet.
