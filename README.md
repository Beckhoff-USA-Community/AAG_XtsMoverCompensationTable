# About This Repository

This repository is a collection of projects dedicated to Proof-Of-Concept work for .......

## Releasing

Releases ship `MoverPositionCompensation` as a PLCopen XML file. They are made by hand with `scripts/Publish-MoverPositionCompensation.ps1` on a machine with TwinCAT XAE (4026) installed.

1. Set the version under PLC project **Properties > Project Information** (this is `<ProjectVersion>` in `PLC.plcproj`), then commit and push.
2. Export only, to check the file:

   ```powershell
   .\scripts\Publish-MoverPositionCompensation.ps1
   ```

   This builds the PLC project and writes `artifacts\MoverPositionCompensation_v<version>.xml`.
3. Publish the GitHub release `v<version>` with the XML attached. This needs the [GitHub CLI](https://cli.github.com/) (`winget install GitHub.cli`, then `gh auth login`):

   ```powershell
   .\scripts\Publish-MoverPositionCompensation.ps1 -Release -WhatIf   # all checks + export, no release
   .\scripts\Publish-MoverPositionCompensation.ps1 -Release           # add -Draft or -Prerelease if wanted
   ```

   `-Release` refuses to run unless the working tree is clean, `HEAD` is pushed, and neither the tag nor the release exists yet.
