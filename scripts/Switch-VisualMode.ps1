<#
.SYNOPSIS
  Switches Visual between native loading and AddinLoader for one or more Revit versions.

.DESCRIPTION
  Renames the Visual manifests in %APPDATA%\Autodesk\Revit\Addins\<year>, as described in
  docs\visual-loading-modes.md:

    Loader mode  _VisualRevitAddin.addin                       FullClassName AddinLoader.App
                 _VisualRevitAddin.addin.addinloader-disabled  FullClassName VisualRevitAddin.Application
    Native mode  _VisualRevitAddin.addin                       FullClassName VisualRevitAddin.Application
                 _VisualRevitAddin.addin.loader-mode           FullClassName AddinLoader.App

  Revit 2022 has no per-user native manifest. There, native mode means that _VisualRevitAddin.addin is
  absent (parked as .loader-mode) and Revit loads its machine-wide Visual manifest.

  The active mode is read from the FullClassName inside the manifests, never from file names alone.
  Every file is checked before anything is renamed. If a file is missing, has an unexpected
  FullClassName, or a destination name is already taken, nothing is changed for that version.
  Manifests are never overwritten or deleted. AddinLoader.addin.loader-alias-disabled is left as it is.
  A version is not switched while that Revit version is running.

.PARAMETER RevitVersion
  One or more Revit years, for example 2025 or 2024,2025.

.PARAMETER Mode
  Native, Loader or Status. Without -Mode, switches to whichever mode is not active.

.EXAMPLE
  .\scripts\Switch-VisualMode.ps1 -RevitVersion 2025                 # toggle
.EXAMPLE
  .\scripts\Switch-VisualMode.ps1 -RevitVersion 2024,2025 -Mode Native
.EXAMPLE
  .\scripts\Switch-VisualMode.ps1 -RevitVersion 2025 -Mode Status
.EXAMPLE
  .\scripts\Switch-VisualMode.ps1 -RevitVersion 2025 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [ValidateRange(2000, 2100)]
    [int[]] $RevitVersion,

    [ValidateSet('Toggle', 'Native', 'Loader', 'Status')]
    [string] $Mode = 'Toggle'
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$ActiveName  = '_VisualRevitAddin.addin'
$LoaderName  = '_VisualRevitAddin.addin.loader-mode'
$NativeName  = '_VisualRevitAddin.addin.addinloader-disabled'
$AliasName   = 'AddinLoader.addin'
$LoaderClass = 'AddinLoader.App'
$NativeClass = 'VisualRevitAddin.Application'
$DocsHint    = 'Inspect the manifests by hand; see docs\visual-loading-modes.md.'

# Revit versions where native Visual is registered only by the machine-wide manifest.
$MachineWideNativeVersions = @(2022)

function Get-AddinsFolder([int] $Year) {
    return (Join-Path $env:APPDATA "Autodesk\Revit\Addins\$Year")
}

function Get-FullClassNames([string] $Path) {
    # Returns every FullClassName in a manifest. Throws a readable message if it isn't XML.
    try {
        $doc = New-Object System.Xml.XmlDocument
        $doc.XmlResolver = $null
        $doc.Load($Path)
    } catch {
        throw "Cannot read '$Path' as XML: $($_.Exception.Message)"
    }
    $names = @()
    foreach ($node in $doc.SelectNodes("//*[local-name()='FullClassName']")) {
        $names += $node.InnerText.Trim()
    }
    return ,$names
}

function Get-ManifestInfo([string] $Folder, [string] $Name) {
    $path = Join-Path $Folder $Name
    $info = [pscustomobject]@{ Name = $Name; Path = $path; Exists = $false; Classes = @(); Error = $null }
    if (Test-Path -LiteralPath $path) {
        $info.Exists = $true
        try { $info.Classes = Get-FullClassNames $path } catch { $info.Error = $_.Exception.Message }
    }
    return $info
}

function Get-ManifestKind($Info) {
    # Missing, Unreadable, Loader, Native or Other.
    if (-not $Info.Exists) { return 'Missing' }
    if ($Info.Error) { return 'Unreadable' }
    $classes = @($Info.Classes)
    $hasLoader = $classes -contains $LoaderClass
    $hasNative = $classes -contains $NativeClass
    if ($hasLoader -and -not $hasNative) { return 'Loader' }
    if ($hasNative -and -not $hasLoader) { return 'Native' }
    return 'Other'
}

function Format-Classes($Info) {
    if (-not $Info.Exists) { return '(not present)' }
    if ($Info.Error) { return '(unreadable XML)' }
    $classes = @($Info.Classes)
    if ($classes.Count -eq 0) { return '(no FullClassName)' }
    return ($classes -join ', ')
}

function Get-VisualState([int] $Year) {
    $folder = Get-AddinsFolder $Year
    $active = Get-ManifestInfo $folder $ActiveName
    $loader = Get-ManifestInfo $folder $LoaderName
    $native = Get-ManifestInfo $folder $NativeName

    $mode = 'Unknown'
    $machineWide = $false
    $reason = ''
    $activeKind = Get-ManifestKind $active
    if ($activeKind -eq 'Loader') {
        $mode = 'Loader'
    } elseif ($activeKind -eq 'Native') {
        $mode = 'Native'
    } elseif ($activeKind -eq 'Missing') {
        if (($MachineWideNativeVersions -contains $Year) -and
            ((Get-ManifestKind $loader) -eq 'Loader') -and -not $native.Exists) {
            $mode = 'Native'
            $machineWide = $true
        } else {
            $reason = "$ActiveName is missing."
        }
    } elseif ($activeKind -eq 'Unreadable') {
        $reason = $active.Error
    } else {
        $reason = "$ActiveName has FullClassName $(Format-Classes $active); expected $LoaderClass or $NativeClass."
    }

    return [pscustomobject]@{
        Year        = $Year
        Folder      = $folder
        Active      = $active
        Loader      = $loader
        Native      = $native
        Mode        = $mode
        MachineWide = $machineWide
        Reason      = $reason
    }
}

function Assert-Manifest($Info, [string] $ExpectedKind, [string] $ExpectedClass) {
    if (-not $Info.Exists) { throw "$($Info.Name) is missing." }
    if ($Info.Error) { throw $Info.Error }
    if ((Get-ManifestKind $Info) -ne $ExpectedKind) {
        throw "$($Info.Name) has FullClassName $(Format-Classes $Info); expected $ExpectedClass."
    }
}

function Assert-Absent($Info) {
    if ($Info.Exists -or (Test-Path -LiteralPath $Info.Path)) {
        throw "$($Info.Name) already exists and would be overwritten."
    }
}

function New-Move($From, $To) {
    return [pscustomobject]@{ From = $From.Path; To = $To.Path; FromName = $From.Name; ToName = $To.Name }
}

function Get-SwitchPlan($State, [string] $Target) {
    # Returns the renames, in order, that switch $State to $Target. Throws if any file is unexpected.
    # The active manifest has already been checked by Get-VisualState.
    $moves = @()
    if ($Target -eq 'Native') {
        Assert-Absent $State.Loader
        $nativeKind = Get-ManifestKind $State.Native
        if (($nativeKind -eq 'Missing') -and ($MachineWideNativeVersions -contains $State.Year)) {
            # No per-user native manifest: park the loader manifest and let the machine-wide one load.
            $moves += New-Move $State.Active $State.Loader
        } else {
            Assert-Manifest $State.Native 'Native' $NativeClass
            $moves += New-Move $State.Active $State.Loader
            $moves += New-Move $State.Native $State.Active
        }
    } else {
        Assert-Manifest $State.Loader 'Loader' $LoaderClass
        if ($State.MachineWide) {
            Assert-Absent $State.Active
            $moves += New-Move $State.Loader $State.Active
        } else {
            Assert-Absent $State.Native
            $moves += New-Move $State.Active $State.Native
            $moves += New-Move $State.Loader $State.Active
        }
    }
    return ,$moves
}

function Get-RevitRunningMessage([int] $Year) {
    # Returns $null when Revit $Year is not running, otherwise why switching is refused.
    # Fails closed: a Revit.exe is ignored only when its path names a different "Revit <year>".
    foreach ($process in @(Get-Process -Name 'Revit' -ErrorAction SilentlyContinue)) {
        $path = $null
        try { $path = $process.MainModule.FileName } catch { $path = $null }
        if (-not $path) {
            return "A Revit.exe process (PID $($process.Id)) is running and its path can't be read, so it may be Revit $Year. Close Revit and try again."
        }
        if (($path -match 'Revit (\d{4})') -and ([int]$Matches[1] -ne $Year)) {
            continue
        }
        if ($path -match "Revit $Year") {
            return "Revit $Year is running (PID $($process.Id), $path). Save your work, close it and try again."
        }
        return "A Revit.exe process (PID $($process.Id), $path) is running and its path doesn't name its Revit year, so it may be Revit $Year. Close Revit and try again."
    }
    return $null
}

function Undo-Moves($Done, [string] $Why) {
    # Reverses completed renames, last first. Throws if one can't be undone.
    $list = @($Done)
    for ($i = $list.Count - 1; $i -ge 0; $i--) {
        $move = $list[$i]
        try {
            [System.IO.File]::Move($move.To, $move.From)
            Write-Host "  Undid rename: $($move.ToName) -> $($move.FromName)"
        } catch {
            throw "$Why, and undoing $($move.ToName) -> $($move.FromName) also failed: $($_.Exception.Message) $DocsHint"
        }
    }
}

function Invoke-Moves($Moves) {
    # Renames in order. [IO.File]::Move never overwrites. If a rename fails, earlier ones are undone.
    $done = @()
    try {
        foreach ($move in $Moves) {
            [System.IO.File]::Move($move.From, $move.To)
            $done += $move
            Write-Host "  Renamed $($move.FromName) -> $($move.ToName)"
        }
    } catch {
        $err = $_.Exception.Message
        Undo-Moves $done "A rename failed ($err)"
        throw "A rename failed, nothing was changed: $err"
    }
}

function Get-MachineWideNativeManifest([int] $Year) {
    # Returns the path of a machine-wide manifest registering native Visual, or $null.
    if (-not $env:ProgramData) { return $null }
    $folder = Join-Path $env:ProgramData "Autodesk\Revit\Addins\$Year"
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { return $null }
    foreach ($file in @(Get-ChildItem -LiteralPath $folder -Filter '*.addin' -File -ErrorAction SilentlyContinue)) {
        try {
            if ((Get-FullClassNames $file.FullName) -contains $NativeClass) { return $file.FullName }
        } catch { }
    }
    return $null
}

function Write-ModeLine($State) {
    if ($State.Mode -eq 'Loader') {
        Write-Host "  Active mode: Loader ($LoaderClass from $ActiveName). Visual starts through AddinLoader." -ForegroundColor Green
    } elseif ($State.MachineWide) {
        Write-Host "  Active mode: Native (no per-user manifest; Revit loads the machine-wide Visual manifest)." -ForegroundColor Green
        $machineWide = Get-MachineWideNativeManifest $State.Year
        if ($machineWide) {
            Write-Host "  Machine-wide manifest: $machineWide"
        } else {
            Write-Host "  Warning: no manifest with $NativeClass was found in %ProgramData%\Autodesk\Revit\Addins\$($State.Year). Visual may not load." -ForegroundColor Yellow
        }
    } elseif ($State.Mode -eq 'Native') {
        Write-Host "  Active mode: Native ($NativeClass from $ActiveName). Visual loads from its deployed folder." -ForegroundColor Green
    } else {
        Write-Host "  Active mode: unknown. $($State.Reason)" -ForegroundColor Yellow
    }
    if (Test-Path -LiteralPath (Join-Path $State.Folder $AliasName)) {
        Write-Host "  Note: $AliasName is active here. The setup expects it to stay disabled as $AliasName.loader-alias-disabled. This script leaves it alone." -ForegroundColor Yellow
    }
}

function Write-Status($State) {
    Write-ModeLine $State
    foreach ($info in @($State.Active, $State.Native, $State.Loader)) {
        Write-Host ("    {0,-46} {1}" -f $info.Name, (Format-Classes $info))
    }
}

if (-not $env:APPDATA) {
    Write-Host 'APPDATA is not set. Run this script on Windows, as the user whose Revit add-ins you want to switch.' -ForegroundColor Red
    exit 1
}

$failed = $false
foreach ($year in $RevitVersion) {
    Write-Host ''
    Write-Host "Revit $year" -ForegroundColor Cyan
    try {
        $folder = Get-AddinsFolder $year
        if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
            throw "Add-ins folder not found: $folder"
        }
        Write-Host "  Folder: $folder"

        $state = Get-VisualState $year
        if ($Mode -eq 'Status') {
            Write-Status $state
            continue
        }
        if ($state.Mode -eq 'Unknown') {
            Write-Status $state
            throw "Can't tell which mode is active: $($state.Reason) Nothing was changed. $DocsHint"
        }

        $target = $Mode
        if ($target -eq 'Toggle') {
            if ($state.Mode -eq 'Native') { $target = 'Loader' } else { $target = 'Native' }
        }
        if ($state.Mode -eq $target) {
            Write-Host "  Already in $target mode. Nothing to change."
            Write-ModeLine $state
            continue
        }

        try {
            $moves = Get-SwitchPlan $state $target
        } catch {
            Write-Status $state
            throw "Can't switch to $target mode: $($_.Exception.Message) Nothing was changed. $DocsHint"
        }

        $running = Get-RevitRunningMessage $year
        if ($running) {
            if ($WhatIfPreference) {
                Write-Host "  Warning: $running" -ForegroundColor Yellow
            } else {
                throw "$running Nothing was changed."
            }
        }

        $description = (@($moves) | ForEach-Object { "$($_.FromName) -> $($_.ToName)" }) -join '; '
        if (-not $PSCmdlet.ShouldProcess($folder, "Switch Visual from $($state.Mode) to $target mode ($description)")) {
            continue
        }

        Write-Host "  Switching from $($state.Mode) to $target mode..."
        Invoke-Moves $moves

        $after = Get-VisualState $year
        if ($after.Mode -ne $target) {
            Write-Status $after
            $why = "After renaming, the active mode read as $($after.Mode) instead of $target"
            Undo-Moves $moves $why
            throw "$why. The renames were undone, nothing was changed. $DocsHint"
        }
        Write-ModeLine $after
        if ($target -eq 'Loader') {
            Write-Host "  Start Revit $year. The AddinLoader panel appears on the Add-Ins tab; check that Application Loader watches the Visual Debug DLL with Auto Reload on."
        } else {
            Write-Host "  Start Revit $year. The AddinLoader panel should be absent from the Add-Ins tab."
        }
    } catch {
        $failed = $true
        Write-Host "  $($_.Exception.Message)" -ForegroundColor Red
    }
}

if ($failed) { exit 1 }
exit 0
