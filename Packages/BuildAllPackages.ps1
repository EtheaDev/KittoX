<#
.SYNOPSIS
    Builds the KittoX packages with EVERY supported Delphi version: the check
    to run before a release.

.DESCRIPTION
    Builds KittoXCore and KittoXEnterprise (Win32 and Win64) and KittoXIDE
    (Win32) for Delphi 10.4, 11, 12 and 13, compiling the sources of this
    working copy (see -KittoxHome in BuildPackages.ps1), and prints a summary.

    Why: day-to-day work is compiled and tested with Delphi 13 only, so code
    that older compilers reject goes unnoticed. Release 4.3.0 shipped with
    packages that did not compile on 10.4, 11 and 12: an override of a method
    that exists only in Delphi 13, Int64 signatures that 10.4 declares as
    Integer, a string literal longer than 255 characters, an RTL method that
    came with Delphi 11, and a new unit added to the D12/D13 packages only.

    A Delphi version that is not installed is reported as SKIPPED; with
    -RequireAll it counts as a failure.

.PARAMETER BDSRoot
    Root folder of RAD Studio installations (default: C:\BDS\Studio).

.PARAMETER Config
    Build configuration: Debug or Release (default: Release).

.PARAMETER Target
    MSBuild target: Build or Rebuild (default: Rebuild, so that no stale .dcu
    can hide an error).

.PARAMETER RequireAll
    Fail when one of the four Delphi versions is not installed.

.EXAMPLE
    .\BuildAllPackages.ps1
    # Rebuilds every package with every installed Delphi version.

.EXAMPLE
    .\BuildAllPackages.ps1 -Target Build -RequireAll
#>
param(
    [string]$BDSRoot = "C:\BDS\Studio",

    [ValidateSet("Debug", "Release")]
    [string]$Config = "Release",

    [ValidateSet("Build", "Rebuild")]
    [string]$Target = "Rebuild",

    [switch]$RequireAll
)

# --- Explorer pause: when started from Explorer the window stays open at the end, so the errors can be read ---
if (-not $global:ExplorerPauseRegistered) {
    $global:ExplorerPauseRegistered = $true
    try {
        $ppid = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
        if ((Get-Process -Id $ppid -ErrorAction Stop).ProcessName -eq 'explorer') {
            Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action {
                Write-Host ''
                Write-Host 'Press Enter to close...'
                [void](Read-Host)
            } | Out-Null
        }
    } catch { }
}

$ErrorActionPreference = "Stop"

$BuildScript = Join-Path $PSScriptRoot "BuildPackages.ps1"
if (-not (Test-Path $BuildScript)) {
    Write-Error "BuildPackages.ps1 not found in $PSScriptRoot"
    exit 1
}

# Delphi version -> BDS folder. Keep in step with BuildPackages.ps1.
$Versions = [ordered]@{
    "D10_4" = "21.0"
    "D11"   = "22.0"
    "D12"   = "23.0"
    "D13"   = "37.0"
}

# Package -> platforms. The design-time package is Win32 only: it is what
# the 32-bit IDEs load, and the one built by the group projects.
$Packages = [ordered]@{
    "KittoXCore.dproj"       = @("Win32", "Win64")
    "KittoXEnterprise.dproj" = @("Win32", "Win64")
    "KittoXIDE.dproj"        = @("Win32")
}

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " BuildAllPackages - every Delphi version" -ForegroundColor Cyan
Write-Host " Config: $Config   Target: $Target" -ForegroundColor White
Write-Host "============================================" -ForegroundColor Cyan

$Results = @()
$StartTime = Get-Date

foreach ($ver in $Versions.Keys) {
    $bdsPath = Join-Path $BDSRoot $Versions[$ver]
    if (-not (Test-Path (Join-Path $bdsPath "bin\rsvars.bat"))) {
        Write-Host ""
        Write-Host "$ver not installed in $bdsPath - SKIPPED" -ForegroundColor Yellow
        $Results += [pscustomobject]@{ Delphi = $ver; Package = "(all)"; Platform = "-"; Status = "SKIPPED"; Seconds = 0 }
        continue
    }
    foreach ($pkg in $Packages.Keys) {
        foreach ($plat in $Packages[$pkg]) {
            Write-Host ""
            Write-Host "############################################" -ForegroundColor Magenta
            Write-Host "  $ver / $pkg / $plat / $Config" -ForegroundColor Magenta
            Write-Host "############################################" -ForegroundColor Magenta

            $stepStart = Get-Date
            & $BuildScript -DelphiVersion $ver -BDSRoot $BDSRoot -Platform $plat -Config $Config -Project $pkg -Target $Target
            $exitCode = $LASTEXITCODE
            $Results += [pscustomobject]@{
                Delphi   = $ver
                Package  = $pkg
                Platform = $plat
                Status   = if ($exitCode -eq 0) { "OK" } else { "FAIL" }
                Seconds  = [math]::Round(((Get-Date) - $stepStart).TotalSeconds, 1)
            }
        }
    }
}

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " SUMMARY" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
$Results | Format-Table -AutoSize | Out-String | Write-Host
Write-Host ("Total elapsed: {0:N1} s" -f ((Get-Date) - $StartTime).TotalSeconds) -ForegroundColor White

$Failed  = @($Results | Where-Object { $_.Status -eq "FAIL" }).Count
$Skipped = @($Results | Where-Object { $_.Status -eq "SKIPPED" }).Count
if ($Failed -gt 0) {
    Write-Host "$Failed builds FAILED" -ForegroundColor Red
    exit 1
}
if ($Skipped -gt 0 -and $RequireAll) {
    Write-Host "$Skipped Delphi versions not installed (-RequireAll)" -ForegroundColor Red
    exit 1
}
if ($Skipped -gt 0) {
    Write-Host "All builds SUCCEEDED, but $Skipped Delphi versions were not checked" -ForegroundColor Yellow
}
else {
    Write-Host "All builds SUCCEEDED on every Delphi version" -ForegroundColor Green
}
exit 0
