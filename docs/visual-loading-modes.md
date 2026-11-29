# Switch Visual between native loading and AddinLoader

These steps apply to the current deployment on this machine. Use the folder for the Revit year you are switching, for example `%APPDATA%\Autodesk\Revit\Addins\2025`. Show file name extensions in Explorer before renaming files.

Revit must restart when switching modes. Reload All cannot unload the native add-in from the process.

## One-click switch

1. Save your work and close that Revit version.
2. Double-click `scripts\Switch-VisualMode.cmd` in the AddinLoader repository and enter the Revit year (for example `2025`, or `2024 2025`). Or run it from a command prompt with the year as an argument: `scripts\Switch-VisualMode.cmd 2025`. It accepts only 4-digit years and changes nothing if given anything else.
3. Read the output. It lists each rename and the mode that is now active (**Native** or **Loader**). If anything is unexpected, it stops, says what it found and changes nothing for that version.
4. Start Revit. For loader mode, do step 6 of [Return to AddinLoader](#return-to-addinloader).

Each run toggles to whichever mode is not active. The script reads the `FullClassName` inside `_VisualRevitAddin.addin` to tell the modes apart, checks every file before renaming, never overwrites or deletes a manifest, refuses to switch while that Revit version is running (or any `Revit.exe` whose path doesn't name its year), undoes its renames if the switch doesn't complete, leaves `AddinLoader.addin.loader-alias-disabled` alone, and handles 2022's missing per-user native manifest. From PowerShell you can also choose the mode, check it, or preview the renames:

```powershell
.\scripts\Switch-VisualMode.ps1 -RevitVersion 2025                  # toggle
.\scripts\Switch-VisualMode.ps1 -RevitVersion 2024,2025 -Mode Native # or -Mode Loader
.\scripts\Switch-VisualMode.ps1 -RevitVersion 2025 -Mode Status      # show the active mode, change nothing
.\scripts\Switch-VisualMode.ps1 -RevitVersion 2025 -WhatIf           # show the renames, change nothing
```

If PowerShell blocks the script, run it as `powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Switch-VisualMode.ps1 -RevitVersion 2025`, which is what the `.cmd` wrapper does.

## Manual steps

Use these if the script stops on something unexpected, or to see exactly what it does.

### Use native Visual loading

1. Save your work and close that Revit version.
2. Open `%APPDATA%\Autodesk\Revit\Addins\<year>`.
3. Rename `_VisualRevitAddin.addin` to `_VisualRevitAddin.addin.loader-mode`. In the current setup, this file contains the **AddinLoader** startup registration.
4. Rename `_VisualRevitAddin.addin.addinloader-disabled` to `_VisualRevitAddin.addin`. This restores the **VisualRevitAddin.Application** registration. For 2022, there is no saved per-user Visual manifest; skip this step and let Revit use its existing machine-wide Visual manifest.
5. Leave `AddinLoader.addin.loader-alias-disabled` disabled. Leave the DLL folders and loader settings in place.
6. Start Revit. Visual loads directly from its deployed add-in folder. The AddinLoader panel on the Add-Ins tab should be absent.

### Return to AddinLoader

1. Save your work and close that Revit version.
2. In the same folder, rename the restored native `_VisualRevitAddin.addin` to `_VisualRevitAddin.addin.addinloader-disabled`. Skip this step for 2022 if no per-user native manifest exists.
3. Rename `_VisualRevitAddin.addin.loader-mode` back to `_VisualRevitAddin.addin`.
4. Leave `AddinLoader.addin.loader-alias-disabled` disabled. The active loader manifest uses the Visual filename to override the machine-wide Visual manifest and prevent both copies starting.
5. Start Revit. The AddinLoader panel appears on the Add-Ins tab and Visual starts through the loader.
6. Open **AddinLoader → Application Loader** and confirm the watched DLL is `C:\Users\LJ\source\repos\Revit\VisualRevitAddin\bin\Debug Rxx\VisualRevitAddin.dll` for that version, with **Auto Reload** enabled. For Revit 2025, use `Debug R25`.

Build a watched Debug DLL without replacing the active startup manifest. From the Revit repository, for example:

```powershell
dotnet build VisualRevitAddin/VisualRevitAddin.csproj -c "Debug R25" -p:DeployAddin=false -p:PublishAddin=false -p:RepackAddin=false
```

The native mode uses the DLL referenced by its restored manifest; the loader mode uses the watched Debug DLL. Changing the loader's own code requires restarting Revit. Rebuilding Visual while using the loader triggers automatic reload.

If a filename is missing or already exists under the destination name, inspect the manifests before overwriting: the loader registration has `FullClassName` = `AddinLoader.App`; native Visual has `FullClassName` = `VisualRevitAddin.Application`. Original deployment backups are under `artifacts/validation/deployment-backup/` in the AddinLoader repository.
