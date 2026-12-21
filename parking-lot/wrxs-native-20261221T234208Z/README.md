# WRXS native app parking lot

This is a recovery snapshot of unfinished local work. It is not a release.

## Contents

- `snapshot/mobile/`: complete tracked and new mobile source files, including the generated Xcode project, SpeechKit package and install helper.
- `snapshot/src/pages/Shopping.tsx`: matching web Shopping changes.
- `tracked-changes.patch`: binary-capable changes to previously tracked files relative to the base commit in manifest.json. New files are in snapshot/.
- `manifest.json`: base commit, original branch and SHA-256 checksums of copied files.

## Build status

The new native login, Today/Tasks, People, Results, Notes, Shopping, workspace settings, campaign management, pipeline routing, rich-text composer and delivery review are implemented in source. Builds and tests were deliberately deferred. XcodeGen only registered source references. The mobile README contains feature boundaries and remaining web flows. No live campaign sends were performed. No backend migration or deployment is included.

## Restore

Start a branch at the base_commit recorded in manifest.json. Copy the contents of snapshot/ over the repository root, preserving paths. This restores both modified and newly created files. Do not also apply tracked-changes.patch after copying: it is an alternative recovery/review aid for tracked changes. Then inspect the restored changes before building.

This backup branch adds only this parking-lot folder to its base tree. It does not activate the source changes at their normal paths or change the main branch.
