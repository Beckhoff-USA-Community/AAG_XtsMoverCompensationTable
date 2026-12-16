# About This Repository

This is a sample implementation of utilizing the `I_XtsExternalPosition` interface to create a compensation lookup table. This can be used in situations where an application needs to account for tooling tolerances on a per mover basis.

## Tested with

| Component | Version |
|:--|:--|
| TwinCAT XAE | 3.1 Build 4026.29 |
| TF5850 TwinCAT 3 XTS Extension | 4.4.10 (TcIoXts driver 4.4.45.0) |
| Tc3_XTS_Utility library | 4.4.20.0 |

## Adding MoverPositionCompensation to an existing project

1. Download `MoverPositionCompensation_v<version>.xml` from the [Releases](https://github.com/Beckhoff-USA-Community/AAG_XtsMoverCompensationTable/releases) page.
2. Make sure the PLC project references the `Tc3_XTS_Utility` library (**References > Add library...**). The function block uses its `I_XtsExternalPosition`, `I_TcIoXtsProcessingUnit`, `OTCID` and `HRESULT` types.
3. In the Solution Explorer, right-click the PLC project (or a folder in it) and choose **Import PLCopenXML...**. Select the downloaded file, keep `MoverPositionCompensation` checked in the dialog and click **OK**. Its methods and properties are imported with it.
4. Declare an instance. The generic parameter is the number of movers on the system:

   ```
   VAR
       XtsEnvironment       : FB_TcIoXtsEnvironment;
       PositionCompensation : MoverPositionCompensation<5>;
   END_VAR
   ```

5. Once the XTS environment is initialized, initialize the block with the processing unit. `Initialize` returns `TRUE` when the mover OTCIDs are valid (consecutive, descending in steps of 16#10):

   ```
   IF XtsEnvironment.P_IsInitialized THEN
       PositionCompensation.Initialize(XtsEnvironment.XpuTcIo(1));
   END_IF
   ```

6. Load each mover's offset with `PositionCompensation.SetOffsetFromMoverIndex(MoverIndex, NewOffset)` (mover index from 1). The offsets are stored in a `VAR PERSISTENT` array inside the block, so they survive a restart once persistent data is saved.
7. Switch the compensation on for a parameter set, and off again with `0`:

   ```
   XtsEnvironment.ParameterSet(1).Encoder.SetExternalPositionInterface(PositionCompensation);  // on
   XtsEnvironment.ParameterSet(1).Encoder.SetExternalPositionInterface(0);                     // off
   ```

[`ExternalPositionControl/PLC/MAIN.TcPOU`](ExternalPositionControl/PLC/MAIN.TcPOU) in this repository shows the full sequence.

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
