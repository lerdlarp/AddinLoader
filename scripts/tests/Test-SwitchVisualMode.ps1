<#
.SYNOPSIS
  Tests scripts\Switch-VisualMode.ps1 and scripts\Switch-VisualMode.cmd against fake manifests.

.DESCRIPTION
  Windows only. Points APPDATA and ProgramData at a temporary folder for the child processes, builds
  fake Revit add-in folders, runs the switch script with the PowerShell that runs this test
  (powershell.exe or pwsh), and checks exit codes and files. Exits 1 if any check fails.

.EXAMPLE
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Test-SwitchVisualMode.ps1
.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Test-SwitchVisualMode.ps1
#>
Set-StrictMode -Version 2.0
# Not Stop: stderr from child processes must not end the test; every check is explicit.
$ErrorActionPreference = 'Continue'

$ScriptsDir = Split-Path -Parent $PSScriptRoot
$SwitchPs1  = Join-Path $ScriptsDir 'Switch-VisualMode.ps1'
$SwitchCmd  = Join-Path $ScriptsDir 'Switch-VisualMode.cmd'
$ShellExe   = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName

$ActiveName  = '_VisualRevitAddin.addin'
$LoaderName  = '_VisualRevitAddin.addin.loader-mode'
$NativeName  = '_VisualRevitAddin.addin.addinloader-disabled'
$AliasName   = 'AddinLoader.addin.loader-alias-disabled'
$LoaderClass = 'AddinLoader.App'
$NativeClass = 'VisualRevitAddin.Application'

$script:Failures = 0
$script:Passes = 0

Write-Host "PowerShell $($PSVersionTable.PSVersion) ($ShellExe)"

$Root = Join-Path ([System.IO.Path]::GetTempPath()) ('SwitchVisualModeTest-' + [guid]::NewGuid().ToString('N'))
$AppDataDir = Join-Path $Root 'AppData'
$ProgramDataDir = Join-Path $Root 'ProgramData'

function Assert-True([bool] $Condition, [string] $Name) {
    if ($Condition) {
        $script:Passes++
        Write-Host "  PASS $Name" -ForegroundColor Green
    } else {
        $script:Failures++
        Write-Host "  FAIL $Name" -ForegroundColor Red
    }
}

function Get-YearFolder([int] $Year) {
    return (Join-Path $AppDataDir "Autodesk\Revit\Addins\$Year")
}

function New-Manifest([string] $Path, [string] $Class) {
    $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<RevitAddIns>
  <AddIn Type="Application">
    <Name>Test $Class</Name>
    <Assembly>Test.dll</Assembly>
    <FullClassName>$Class</FullClassName>
    <ClientId>11111111-2222-3333-4444-555555555555</ClientId>
    <VendorId>TEST</VendorId>
  </AddIn>
</RevitAddIns>
"@
    [System.IO.File]::WriteAllText($Path, $xml)
}

function Reset-Year([int] $Year, [string] $Layout) {
    # Layouts: Loader, Native, Loader2022 (no parked native manifest), Native2022 (no per-user native).
    $folder = Get-YearFolder $Year
    if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    New-Manifest (Join-Path $folder $AliasName) $LoaderClass
    switch ($Layout) {
        'Loader' {
            New-Manifest (Join-Path $folder $ActiveName) $LoaderClass
            New-Manifest (Join-Path $folder $NativeName) $NativeClass
        }
        'Native' {
            New-Manifest (Join-Path $folder $ActiveName) $NativeClass
            New-Manifest (Join-Path $folder $LoaderName) $LoaderClass
        }
        'Loader2022' {
            New-Manifest (Join-Path $folder $ActiveName) $LoaderClass
        }
        'Native2022' {
            New-Manifest (Join-Path $folder $LoaderName) $LoaderClass
        }
        default { throw "Unknown layout $Layout" }
    }
}

function Get-Snapshot([int] $Year) {
    # Every file in the year folder with its content hash, as one comparable string.
    $folder = Get-YearFolder $Year
    $lines = @()
    foreach ($file in @(Get-ChildItem -LiteralPath $folder -File | Sort-Object Name)) {
        $lines += "$($file.Name)=$((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash)"
    }
    return ($lines -join '|')
}

function Get-Class([int] $Year, [string] $Name) {
    # The FullClassName in a file, '' if it has none, $null if the file is absent.
    $path = Join-Path (Get-YearFolder $Year) $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $doc = New-Object System.Xml.XmlDocument
    $doc.Load($path)
    $node = $doc.SelectSingleNode('//FullClassName')
    if ($node) { return $node.InnerText.Trim() }
    return ''
}

function Test-Layout([int] $Year, [string] $Layout, [string] $Name) {
    $active = Get-Class $Year $ActiveName
    $loader = Get-Class $Year $LoaderName
    $native = Get-Class $Year $NativeName
    switch ($Layout) {
        'Loader'     { $ok = ($active -eq $LoaderClass) -and ($native -eq $NativeClass) -and ($null -eq $loader) }
        'Native'     { $ok = ($active -eq $NativeClass) -and ($loader -eq $LoaderClass) -and ($null -eq $native) }
        'Loader2022' { $ok = ($active -eq $LoaderClass) -and ($null -eq $native) -and ($null -eq $loader) }
        'Native2022' { $ok = ($null -eq $active) -and ($loader -eq $LoaderClass) -and ($null -eq $native) }
        default      { throw "Unknown layout $Layout" }
    }
    $alias = Get-Class $Year $AliasName
    Assert-True ($ok -and ($alias -eq $LoaderClass)) "$Name (files are in $Layout layout, alias manifest untouched)"
}

function Invoke-Switch([string[]] $Arguments) {
    # Runs the switch script in a child process, like the .cmd wrapper does.
    Write-Host "  > Switch-VisualMode.ps1 $($Arguments -join ' ')"
    $output = & $ShellExe -NoProfile -ExecutionPolicy Bypass -File $SwitchPs1 @Arguments 2>&1 | Out-String
    $code = $LASTEXITCODE
    foreach ($line in ($output -split "`r?`n")) { if ($line.Trim()) { Write-Host "    | $line" } }
    return [pscustomobject]@{ Code = $code; Output = $output }
}

function Invoke-Wrapper([string] $ArgumentText) {
    # Runs the .cmd wrapper through cmd.exe with stdin from nul, so prompts and pause return at once.
    Write-Host "  > Switch-VisualMode.cmd $ArgumentText"
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:WINDIR 'System32\cmd.exe'
    $psi.Arguments = '/d /s /c ""' + $SwitchCmd + '" ' + $ArgumentText + ' <nul"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $process = [System.Diagnostics.Process]::Start($psi)
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $output = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    $output += $stderrTask.Result
    foreach ($line in ($output -split "`r?`n")) { if ($line.Trim()) { Write-Host "    | $line" } }
    return [pscustomobject]@{ Code = $process.ExitCode; Output = $output }
}

function Find-CSharpCompiler {
    foreach ($framework in @('Framework64', 'Framework')) {
        $csc = Join-Path $env:WINDIR "Microsoft.NET\$framework\v4.0.30319\csc.exe"
        if (Test-Path -LiteralPath $csc) { return $csc }
    }
    return $null
}

function Start-FakeRevit([string] $Exe) {
    # Starts a harmless program named Revit.exe and waits until its path can be read.
    $process = Start-Process -FilePath $Exe -PassThru -WindowStyle Hidden
    for ($i = 0; $i -lt 100; $i++) {
        try {
            $process.Refresh()
            if ($process.MainModule.FileName) { return $process }
        } catch { }
        Start-Sleep -Milliseconds 100
    }
    return $process
}

function Stop-FakeRevit($Process) {
    if ($Process -and -not $Process.HasExited) {
        Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
        $Process.WaitForExit(10000) | Out-Null
    }
}

$savedAppData = $env:APPDATA
$savedProgramData = $env:ProgramData
$fakeRevit = $null
try {
    New-Item -ItemType Directory -Force -Path $AppDataDir, $ProgramDataDir | Out-Null
    $env:APPDATA = $AppDataDir
    $env:ProgramData = $ProgramDataDir

    Write-Host ''
    Write-Host 'Status'
    Reset-Year 2025 'Loader'
    $before = Get-Snapshot 2025
    $r = Invoke-Switch @('-RevitVersion', '2025', '-Mode', 'Status')
    Assert-True ($r.Code -eq 0) 'Status exits 0'
    Assert-True ($r.Output -match 'Active mode: Loader') 'Status reports loader mode'
    Assert-True ((Get-Snapshot 2025) -eq $before) 'Status changes nothing'
    Reset-Year 2025 'Native'
    $r = Invoke-Switch @('-RevitVersion', '2025', '-Mode', 'Status')
    Assert-True (($r.Code -eq 0) -and ($r.Output -match 'Active mode: Native')) 'Status reports native mode'

    Write-Host ''
    Write-Host 'Toggle loader -> native -> loader'
    Reset-Year 2025 'Loader'
    $r = Invoke-Switch @('-RevitVersion', '2025')
    Assert-True ($r.Code -eq 0) 'Toggle from loader exits 0'
    Test-Layout 2025 'Native' 'Toggle from loader gives native'
    Assert-True ($r.Output -match 'Start Revit 2025') 'Toggle reminds to start Revit'
    $r = Invoke-Switch @('-RevitVersion', '2025')
    Assert-True ($r.Code -eq 0) 'Toggle from native exits 0'
    Test-Layout 2025 'Loader' 'Toggle from native gives loader'

    Write-Host ''
    Write-Host '-Mode Native / -Mode Loader'
    Reset-Year 2025 'Loader'
    $r = Invoke-Switch @('-RevitVersion', '2025', '-Mode', 'Native')
    Assert-True ($r.Code -eq 0) '-Mode Native exits 0'
    Test-Layout 2025 'Native' '-Mode Native gives native'
    $before = Get-Snapshot 2025
    $r = Invoke-Switch @('-RevitVersion', '2025', '-Mode', 'Native')
    Assert-True (($r.Code -eq 0) -and ($r.Output -match 'Already in Native mode')) '-Mode Native when native says already'
    Assert-True ((Get-Snapshot 2025) -eq $before) '-Mode Native when native changes nothing'
    $r = Invoke-Switch @('-RevitVersion', '2025', '-Mode', 'Loader')
    Assert-True ($r.Code -eq 0) '-Mode Loader exits 0'
    Test-Layout 2025 'Loader' '-Mode Loader gives loader'

    Write-Host ''
    Write-Host '-WhatIf'
    Reset-Year 2025 'Loader'
    $before = Get-Snapshot 2025
    $r = Invoke-Switch @('-RevitVersion', '2025', '-WhatIf')
    Assert-True ($r.Code -eq 0) '-WhatIf exits 0'
    Assert-True ((Get-Snapshot 2025) -eq $before) '-WhatIf changes nothing'
    Assert-True ($r.Output -match 'What if') '-WhatIf prints what it would do'

    Write-Host ''
    Write-Host 'Several versions in one call (in-process)'
    Reset-Year 2024 'Loader'
    Reset-Year 2025 'Native'
    & $SwitchPs1 -RevitVersion 2024, 2025
    Assert-True ($LASTEXITCODE -eq 0) 'Two versions exit 0'
    Test-Layout 2024 'Native' 'Two versions: 2024 toggled to native'
    Test-Layout 2025 'Loader' 'Two versions: 2025 toggled to loader'

    Write-Host ''
    Write-Host 'Revit 2022 (no per-user native manifest)'
    $machineWideFolder = Join-Path $ProgramDataDir 'Autodesk\Revit\Addins\2022'
    New-Item -ItemType Directory -Force -Path $machineWideFolder | Out-Null
    Reset-Year 2022 'Loader2022'
    $r = Invoke-Switch @('-RevitVersion', '2022')
    Assert-True ($r.Code -eq 0) '2022 toggle from loader exits 0'
    Test-Layout 2022 'Native2022' '2022 toggle from loader parks the loader manifest only'
    Assert-True ($r.Output -match 'no manifest with VisualRevitAddin.Application was found') '2022 warns when no machine-wide manifest exists'
    New-Manifest (Join-Path $machineWideFolder $ActiveName) $NativeClass
    $r = Invoke-Switch @('-RevitVersion', '2022', '-Mode', 'Status')
    Assert-True (($r.Code -eq 0) -and ($r.Output -match 'Machine-wide manifest:')) '2022 status finds the machine-wide manifest'
    Assert-True ($r.Output -match 'Active mode: Native') '2022 status reports native mode'
    $r = Invoke-Switch @('-RevitVersion', '2022')
    Assert-True ($r.Code -eq 0) '2022 toggle from native exits 0'
    Test-Layout 2022 'Loader2022' '2022 toggle from native restores the loader manifest'
    Reset-Year 2022 'Loader'
    $r = Invoke-Switch @('-RevitVersion', '2022', '-Mode', 'Native')
    Assert-True ($r.Code -eq 0) '2022 with a parked native manifest exits 0'
    Test-Layout 2022 'Native' '2022 with a parked native manifest restores it'
    Assert-True (Test-Path -LiteralPath (Join-Path $machineWideFolder $ActiveName)) '2022 machine-wide manifest untouched'

    Write-Host ''
    Write-Host 'Refusals change nothing'
    Reset-Year 2025 'Loader'
    New-Manifest (Join-Path (Get-YearFolder 2025) $LoaderName) $LoaderClass
    $before = Get-Snapshot 2025
    $r = Invoke-Switch @('-RevitVersion', '2025')
    Assert-True ($r.Code -eq 1) 'Occupied .loader-mode destination exits 1'
    Assert-True ((Get-Snapshot 2025) -eq $before) 'Occupied .loader-mode destination changes nothing'

    Reset-Year 2025 'Native'
    New-Manifest (Join-Path (Get-YearFolder 2025) $NativeName) $NativeClass
    $before = Get-Snapshot 2025
    $r = Invoke-Switch @('-RevitVersion', '2025')
    Assert-True ($r.Code -eq 1) 'Occupied .addinloader-disabled destination exits 1'
    Assert-True ((Get-Snapshot 2025) -eq $before) 'Occupied .addinloader-disabled destination changes nothing'

    Reset-Year 2025 'Loader'
    New-Manifest (Join-Path (Get-YearFolder 2025) $NativeName) 'Something.Else'
    $before = Get-Snapshot 2025
    $r = Invoke-Switch @('-RevitVersion', '2025')
    Assert-True ($r.Code -eq 1) 'Mismatched FullClassName in parked native manifest exits 1'
    Assert-True ((Get-Snapshot 2025) -eq $before) 'Mismatched FullClassName in parked native manifest changes nothing'

    Reset-Year 2025 'Loader'
    New-Manifest (Join-Path (Get-YearFolder 2025) $ActiveName) 'Something.Else'
    $before = Get-Snapshot 2025
    $r = Invoke-Switch @('-RevitVersion', '2025')
    Assert-True ($r.Code -eq 1) 'Unknown FullClassName in active manifest exits 1'
    Assert-True ((Get-Snapshot 2025) -eq $before) 'Unknown FullClassName in active manifest changes nothing'

    Reset-Year 2025 'Native'
    [System.IO.File]::WriteAllText((Join-Path (Get-YearFolder 2025) $LoaderName), 'not xml')
    $before = Get-Snapshot 2025
    $r = Invoke-Switch @('-RevitVersion', '2025')
    Assert-True ($r.Code -eq 1) 'Unreadable parked loader manifest exits 1'
    Assert-True ((Get-Snapshot 2025) -eq $before) 'Unreadable parked loader manifest changes nothing'

    Reset-Year 2023 'Loader2022'
    $before = Get-Snapshot 2023
    $r = Invoke-Switch @('-RevitVersion', '2023')
    Assert-True ($r.Code -eq 1) 'Missing parked native manifest outside 2022 exits 1'
    Assert-True ((Get-Snapshot 2023) -eq $before) 'Missing parked native manifest outside 2022 changes nothing'

    $r = Invoke-Switch @('-RevitVersion', '2019')
    Assert-True ($r.Code -eq 1) 'Missing add-ins folder exits 1'

    Write-Host ''
    Write-Host 'A failed rename is undone'
    Reset-Year 2025 'Loader'
    $before = Get-Snapshot 2025
    # Readers are allowed, renames are not: the first rename succeeds, the second fails.
    $lock = [System.IO.File]::Open((Join-Path (Get-YearFolder 2025) $NativeName), 'Open', 'Read', 'Read')
    try {
        $r = Invoke-Switch @('-RevitVersion', '2025')
    } finally {
        $lock.Dispose()
    }
    Assert-True ($r.Code -eq 1) 'Failed second rename exits 1'
    Assert-True ($r.Output -match 'Undid rename') 'Failed second rename undoes the first'
    Assert-True ((Get-Snapshot 2025) -eq $before) 'Failed second rename leaves the files as they were'

    Write-Host ''
    Write-Host 'Wrapper'
    Reset-Year 2025 'Loader'
    $r = Invoke-Wrapper '2025'
    Assert-True ($r.Code -eq 0) 'Wrapper with 2025 exits 0'
    Test-Layout 2025 'Native' 'Wrapper with 2025 toggles to native'
    Reset-Year 2024 'Native'
    $r = Invoke-Wrapper '2024,2025'
    Assert-True ($r.Code -eq 0) 'Wrapper with 2024,2025 exits 0'
    Test-Layout 2024 'Loader' 'Wrapper with 2024,2025 toggles 2024'
    Test-Layout 2025 'Loader' 'Wrapper with 2024,2025 toggles 2025'

    Reset-Year 2024 'Loader'
    Reset-Year 2025 'Loader'
    $before = (Get-Snapshot 2024) + '#' + (Get-Snapshot 2025)
    foreach ($bad in @('', '2025 -WhatIf', '2024 Native', '2025)', '2025 *', '20251', '202', '"2025"', '2025;2024')) {
        $r = Invoke-Wrapper $bad
        Assert-True ($r.Code -eq 1) "Wrapper with [$bad] exits 1"
        Assert-True ($r.Output -match 'Nothing was changed') "Wrapper with [$bad] says nothing was changed"
        Assert-True (((Get-Snapshot 2024) + '#' + (Get-Snapshot 2025)) -eq $before) "Wrapper with [$bad] changes nothing"
    }

    Write-Host ''
    Write-Host 'Running Revit'
    $csc = Find-CSharpCompiler
    if (-not $csc) {
        Write-Warning 'csc.exe not found; skipping the running-Revit checks.'
    } else {
        $source = Join-Path $Root 'FakeRevit.cs'
        [System.IO.File]::WriteAllText($source, 'class FakeRevit { static void Main() { System.Threading.Thread.Sleep(600000); } }')
        $exeYear = Join-Path $Root 'Revit 2025\Revit.exe'
        $exeOdd = Join-Path $Root 'R2025\Revit.exe'
        New-Item -ItemType Directory -Force -Path (Split-Path $exeYear), (Split-Path $exeOdd) | Out-Null
        & $csc /nologo /target:exe "/out:$exeYear" $source | Out-Host
        Assert-True (($LASTEXITCODE -eq 0) -and (Test-Path -LiteralPath $exeYear)) 'Fake Revit.exe compiled'
        Copy-Item -LiteralPath $exeYear -Destination $exeOdd

        $fakeRevit = Start-FakeRevit $exeYear
        Reset-Year 2025 'Loader'
        Reset-Year 2024 'Loader'
        $before = Get-Snapshot 2025
        $r = Invoke-Switch @('-RevitVersion', '2025')
        Assert-True ($r.Code -eq 1) 'Switching 2025 while Revit 2025 runs exits 1'
        Assert-True ($r.Output -match 'Revit 2025 is running') 'Switching 2025 while Revit 2025 runs says so'
        Assert-True ((Get-Snapshot 2025) -eq $before) 'Switching 2025 while Revit 2025 runs changes nothing'
        $r = Invoke-Switch @('-RevitVersion', '2024')
        Assert-True ($r.Code -eq 0) 'Switching 2024 while Revit 2025 runs exits 0'
        Test-Layout 2024 'Native' 'Switching 2024 while Revit 2025 runs toggles 2024'
        Stop-FakeRevit $fakeRevit

        $fakeRevit = Start-FakeRevit $exeOdd
        Reset-Year 2024 'Loader'
        $before = Get-Snapshot 2024
        $r = Invoke-Switch @('-RevitVersion', '2024')
        Assert-True ($r.Code -eq 1) 'Switching 2024 while a Revit.exe without a year in its path runs exits 1'
        Assert-True ((Get-Snapshot 2024) -eq $before) 'Switching 2024 while a Revit.exe without a year in its path runs changes nothing'
        Stop-FakeRevit $fakeRevit
        $fakeRevit = $null
    }
} catch {
    $script:Failures++
    Write-Host "  FAIL unexpected error: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host $_.ScriptStackTrace
} finally {
    Stop-FakeRevit $fakeRevit
    $env:APPDATA = $savedAppData
    $env:ProgramData = $savedProgramData
    Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "$($script:Passes) passed, $($script:Failures) failed."
if ($script:Failures -gt 0) { exit 1 }
exit 0
