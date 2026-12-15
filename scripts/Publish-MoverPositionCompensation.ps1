<#
.SYNOPSIS
    Exports the MoverPositionCompensation function block as PLCopen XML and,
    optionally, publishes it as a GitHub release.

.DESCRIPTION
    Manual release step for this repository.

    1. Reads the version from <ProjectVersion> in PLC.plcproj (the same value
       F_GetVersion is generated from).
    2. Opens the solution headless in TwinCAT XAE through the Automation
       Interface, builds the PLC project and fails if the build has errors.
    3. Exports MoverPositionCompensation, including its methods and properties,
       with ITcPlcOpenImportExport2.PlcOpenExport2 to
       artifacts\MoverPositionCompensation_v<version>.xml.
    4. With -Release, creates the GitHub release v<version> on the current
       commit and attaches the XML, as a release workflow would. Needs the
       GitHub CLI (gh), signed in, a clean working tree and a pushed HEAD.

    Run it in an STA PowerShell host (Windows PowerShell 5.1 and pwsh 7 both
    are by default) on a machine with TwinCAT XAE installed.

.PARAMETER Release
    Also create the GitHub release and upload the export.

.PARAMETER Draft
    With -Release: create the release as a draft.

.PARAMETER Prerelease
    With -Release: mark the release as a pre-release.

.PARAMETER Version
    Overrides the version read from PLC.plcproj. Not allowed with -Release, so
    a release tag always matches the version compiled into the PLC.

.PARAMETER OutputDirectory
    Where the XML is written. Default: <repo>\artifacts (git-ignored).

.PARAMETER SkipBuild
    Export without building first.

.PARAMETER DteProgId
    COM ProgID of the XAE shell / Visual Studio to drive.

.PARAMETER ShowIde
    Show the XAE window while the script runs (useful for debugging).

.EXAMPLE
    .\scripts\Publish-MoverPositionCompensation.ps1
    Builds and exports artifacts\MoverPositionCompensation_v1.0.0.xml.

.EXAMPLE
    .\scripts\Publish-MoverPositionCompensation.ps1 -Release -WhatIf
    Runs every check and the export, then shows the release it would create.

.EXAMPLE
    .\scripts\Publish-MoverPositionCompensation.ps1 -Release
    Exports and publishes release v1.0.0 with the XML attached.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Release,
    [switch]$Draft,
    [switch]$Prerelease,
    [string]$Version,
    [string]$OutputDirectory,
    [switch]$SkipBuild,
    [string]$DteProgId = 'TcXaeShell.DTE.17.0',
    [string]$BuildConfiguration = 'Release|TwinCAT RT (x64)',
    [switch]$ShowIde
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# --- Project constants ---------------------------------------------------------
$RepoRoot       = Split-Path -Parent $PSScriptRoot
$SolutionPath   = Join-Path $RepoRoot 'ExternalPositionControl.sln'
$PlcProjPath    = Join-Path $RepoRoot 'ExternalPositionControl\PLC\PLC.plcproj'
$PlcTreePath    = 'TIPC^PLC^PLC Project'
$PouSelection   = 'Source.MoverPositionCompensation'   # dot path inside the PLC project
$PouName        = 'MoverPositionCompensation'
$TagPrefix      = 'v'

if (-not $OutputDirectory) { $OutputDirectory = Join-Path $RepoRoot 'artifacts' }

# --- Helpers -------------------------------------------------------------------
function Invoke-Git {
    $out = & git -C $RepoRoot @args 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed: $out" }
    $out
}

function Get-PlcProjectInfo {
    [xml]$proj = Get-Content -LiteralPath $PlcProjPath -Raw
    $ns = @{ m = 'http://schemas.microsoft.com/developer/msbuild/2003' }
    $node = Select-Xml -Xml $proj -Namespace $ns -XPath '//m:PropertyGroup/m:ProjectVersion' | Select-Object -First 1
    if (-not $node) { throw "No <ProjectVersion> in $PlcProjPath." }
    $title = Select-Xml -Xml $proj -Namespace $ns -XPath '//m:PropertyGroup/m:Title' | Select-Object -First 1
    $libs = Select-Xml -Xml $proj -Namespace $ns -XPath '//m:PlaceholderReference/@Include' |
        ForEach-Object { $_.Node.Value }
    [pscustomobject]@{
        Version   = $node.Node.InnerText.Trim()
        Title     = if ($title) { $title.Node.InnerText.Trim() } else { 'PLC' }
        Libraries = @($libs)
    }
}

function Assert-ReleasePreconditions([string]$Tag) {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        throw 'GitHub CLI (gh) not found. Install it (winget install GitHub.cli) and run "gh auth login".'
    }
    & gh auth status *> $null
    if ($LASTEXITCODE -ne 0) { throw 'gh is not signed in. Run "gh auth login".' }

    $dirty = Invoke-Git status --porcelain
    if ($dirty) { throw "Working tree is not clean; commit or discard changes first:`n$($dirty -join "`n")" }

    Invoke-Git fetch --quiet --tags origin | Out-Null
    $head = (Invoke-Git rev-parse HEAD).Trim()
    if (-not (Invoke-Git branch -r --contains $head)) {
        throw "HEAD ($($head.Substring(0,7))) is not on any remote branch. Push it first so the release tag points at a published commit."
    }

    if (Invoke-Git ls-remote --tags origin "refs/tags/$Tag") {
        throw "Tag $Tag already exists on origin. Bump <ProjectVersion> in PLC.plcproj (Project Information) before releasing."
    }
    Push-Location $RepoRoot
    try {
        & gh release view $Tag *> $null
        if ($LASTEXITCODE -eq 0) { throw "A GitHub release named $Tag already exists." }
    } finally { Pop-Location }

    $head
}

# Retries COM calls XAE rejects while busy (RPC_E_CALL_REJECTED), as in
# Beckhoff's Automation Interface samples.
function Register-MessageFilter {
    if (-not ('TcAutomation.MessageFilter' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace TcAutomation {
    [ComImport, Guid("00000016-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IOleMessageFilter {
        [PreserveSig] int HandleInComingCall(int dwCallType, IntPtr hTaskCaller, int dwTickCount, IntPtr lpInterfaceInfo);
        [PreserveSig] int RetryRejectedCall(IntPtr hTaskCallee, int dwTickCount, int dwRejectType);
        [PreserveSig] int MessagePending(IntPtr hTaskCallee, int dwTickCount, int dwPendingType);
    }
    public class MessageFilter : IOleMessageFilter {
        public static void Register() { IOleMessageFilter old; CoRegisterMessageFilter(new MessageFilter(), out old); }
        public static void Revoke()   { IOleMessageFilter old; CoRegisterMessageFilter(null, out old); }
        int IOleMessageFilter.HandleInComingCall(int t, IntPtr h, int tick, IntPtr info) { return 0; }
        int IOleMessageFilter.RetryRejectedCall(IntPtr h, int tick, int type) { return type == 2 ? 99 : -1; }
        int IOleMessageFilter.MessagePending(IntPtr h, int tick, int type) { return 2; }
        [DllImport("Ole32.dll")]
        private static extern int CoRegisterMessageFilter(IOleMessageFilter newFilter, out IOleMessageFilter oldFilter);
    }
}
'@
    }
    [TcAutomation.MessageFilter]::Register()
}

function Export-PlcOpenXml([string]$Target) {
    if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
        throw 'The TwinCAT Automation Interface needs an STA thread. Run in Windows PowerShell or pwsh without -MTA.'
    }

    Register-MessageFilter
    $dte = $null
    try {
        Write-Host "Starting $DteProgId ..."
        $dte = New-Object -ComObject $DteProgId
        $dte.SuppressUI = -not $ShowIde
        $dte.MainWindow.Visible = [bool]$ShowIde
        $dte.UserControl = $false

        Write-Host "Opening $SolutionPath ..."
        $sln = $dte.Solution
        $sln.Open($SolutionPath)

        $tcProject = $null
        for ($i = 1; $i -le $sln.Projects.Count; $i++) {
            $p = $sln.Projects.Item($i)
            if ($p.FullName -like '*.tsproj') { $tcProject = $p; break }
        }
        if (-not $tcProject) { throw 'No TwinCAT project (.tsproj) in the solution.' }

        if (-not $SkipBuild) {
            Write-Host "Building ($BuildConfiguration) ..."
            $sln.SolutionBuild.BuildProject($BuildConfiguration, $tcProject.UniqueName, $true)
            $failed = $sln.SolutionBuild.LastBuildInfo
            # LastBuildInfo = number of projects that failed. The Error List
            # (DTE2.ToolWindows) is not reachable through PowerShell's late
            # binding, so the details have to be looked up in XAE.
            if ($failed -ne 0) {
                throw "Build of $BuildConfiguration failed. Open the solution in XAE to see the errors, or rerun with -ShowIde."
            }
            Write-Host 'Build succeeded.'
        }

        $sysMan = $tcProject.Object
        $plc = $sysMan.LookupTreeItem($PlcTreePath)

        if (Test-Path -LiteralPath $Target) { Remove-Item -LiteralPath $Target -Force -WhatIf:$false }
        Write-Host "Exporting $PouSelection -> $Target"
        $plc.PlcOpenExport2($Target, $PouSelection, $true)
    }
    finally {
        if ($dte) {
            try { $dte.Solution.Close($false) } catch { }
            try { $dte.Quit() } catch { }
            [void][Runtime.InteropServices.Marshal]::ReleaseComObject($dte)
        }
        [TcAutomation.MessageFilter]::Revoke()
    }

    if (-not (Test-Path -LiteralPath $Target)) { throw "Export reported success but $Target was not written." }
    [xml]$exported = Get-Content -LiteralPath $Target -Raw
    $pou = $exported.GetElementsByTagName('pou') | Where-Object { $_.name -eq $PouName }
    if (-not $pou) { throw "$Target does not contain a POU named $PouName." }
}

# --- Main ----------------------------------------------------------------------
$info = Get-PlcProjectInfo
if ($Version) {
    if ($Release) { throw '-Version cannot be used with -Release; change <ProjectVersion> in PLC.plcproj instead.' }
} else {
    $Version = $info.Version
}
if ($Release -and $Version -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') {
    throw "ProjectVersion '$Version' is not a numeric version (x.y.z)."
}
if (($Draft -or $Prerelease) -and -not $Release) { Write-Warning '-Draft/-Prerelease only apply with -Release.' }

$tag = "$TagPrefix$Version"
Write-Host "$($info.Title) version $Version (tag $tag)"

# Check everything about the release before spending a minute in XAE.
$commit = if ($Release) { Assert-ReleasePreconditions $tag } else { $null }

# -WhatIf only previews the GitHub release; the export itself always runs.
New-Item -ItemType Directory -Force -Path $OutputDirectory -WhatIf:$false | Out-Null
$xmlFile = Join-Path (Resolve-Path $OutputDirectory) "$($PouName)_$tag.xml"

# Opening and building in XAE rewrites tracked project files (TMC hash,
# mapping ids, option formatting). If the tree was clean, put them back so a
# release run leaves nothing behind; otherwise leave the user's edits alone.
$wasClean = -not (Invoke-Git status --porcelain --untracked-files=no)
try {
    Export-PlcOpenXml $xmlFile
}
finally {
    $touched = @(Invoke-Git diff --name-only)
    if ($touched) {
        if ($wasClean) {
            Invoke-Git checkout -- @touched | Out-Null
            Write-Verbose "Reverted XAE changes to: $($touched -join ', ')"
        } else {
            Write-Warning "XAE may have rewritten tracked files in your working tree; review with 'git diff'."
        }
    }
}
Write-Host "Exported: $xmlFile" -ForegroundColor Green

if (-not $Release) { return }

$notes = @"
PLCopen XML export of the ``$PouName`` function block from $($info.Title) $tag.

Import it in TwinCAT XAE: right-click the PLC project, **Import PLCopenXML...**.

The export contains only the function block (with its methods and properties). Add these libraries to the importing project:

$(($info.Libraries | ForEach-Object { "- $_" }) -join "`n")
"@

$ghArgs = @('release', 'create', $tag, $xmlFile,
            '--target', $commit,
            '--title', "$($info.Title) $tag",
            '--notes', $notes,
            '--generate-notes')
if ($Draft)      { $ghArgs += '--draft' }
if ($Prerelease) { $ghArgs += '--prerelease' }

if ($PSCmdlet.ShouldProcess("GitHub release $tag at $($commit.Substring(0,7))", "Create and upload $(Split-Path -Leaf $xmlFile)")) {
    Push-Location $RepoRoot
    try {
        & gh @ghArgs
        if ($LASTEXITCODE -ne 0) { throw "gh release create failed (exit $LASTEXITCODE)." }
    } finally { Pop-Location }
    Invoke-Git fetch --quiet --tags origin | Out-Null
    Write-Host "Released $tag." -ForegroundColor Green
}
