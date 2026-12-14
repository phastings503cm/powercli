#Requires -Version 5.1
<#
.SYNOPSIS
    Configures PowerCLI for the current user: PowerShell prompt, Windows Terminal, WSL and font.
.DESCRIPTION
    The MSI installer runs this script with -Options built from its checkboxes. It
    can also be run by hand from an unpacked release zip:

        powershell -ExecutionPolicy Bypass -File .\scripts\Install-PowerCli.ps1 -All -Theme nord

.PARAMETER Options
    MSI form: "pwsh=1;wsl=1;wt=1;font=1;policy=1" (empty value = off).
#>
[CmdletBinding()]
param(
    [string]$Theme = 'classic',
    [string]$Options,
    [switch]$PowerShell,
    [switch]$Wsl,
    [switch]$WindowsTerminal,
    [switch]$Font,
    [switch]$ExecutionPolicy,
    [switch]$All
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path $env:LOCALAPPDATA 'PowerCLI'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$log = Join-Path $logDir 'install.log'
function Log([string]$msg) {
    $line = '{0:u}  {1}' -f (Get-Date), $msg
    Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    Write-Output $msg
}

# Decide what to do.
$want = @{ pwsh = $false; wsl = $false; wt = $false; font = $false; policy = $false }
if ($Options) {
    foreach ($pair in $Options.Split(';')) {
        $kv = $pair.Split('=', 2)
        if ($kv.Count -eq 2 -and $want.ContainsKey($kv[0].Trim())) { $want[$kv[0].Trim()] = [bool]$kv[1].Trim() }
    }
}
elseif ($All -or -not ($PowerShell -or $Wsl -or $WindowsTerminal -or $Font -or $ExecutionPolicy)) {
    foreach ($k in @($want.Keys)) { $want[$k] = $true }
}
else {
    $want.pwsh = [bool]$PowerShell; $want.wsl = [bool]$Wsl; $want.wt = [bool]$WindowsTerminal
    $want.font = [bool]$Font; $want.policy = [bool]$ExecutionPolicy
}

Log "PowerCLI install from $root (theme=$Theme; $(($want.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '))"
Import-Module (Join-Path $root 'PowerCliPrompt\PowerCliPrompt.psd1') -Force

if (-not (Get-PowerCliTheme -Name $Theme)) {
    Log "Unknown theme '$Theme', using classic"
    $Theme = 'classic'
}

$failures = 0
function Step([string]$name, [scriptblock]$action) {
    try {
        & $action 6>&1 | ForEach-Object { Log "  $_" }
        Log "[ok] $name"
    }
    catch {
        $script:failures++
        Log "[failed] ${name}: $($_.Exception.Message)"
    }
}

Step 'Save theme' {
    Set-PowerCliConfig -Key theme -Value $Theme
    New-Item -Path 'HKCU:\Software\PowerCLI' -Force | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\PowerCLI' -Name Theme -Value $Theme
}
if ($want.font) { Step 'Install MesloLGS NF font' { Install-PowerCliFont } }
if ($want.policy) { Step 'Allow profile scripts' { Enable-PowerCliScriptExecution } }
if ($want.pwsh) { Step 'PowerShell profile' { Install-PowerCliProfile } }
if ($want.wt) {
    Step 'Windows Terminal' {
        if (Test-PowerCliWindowsTerminal) { Update-PowerCliWindowsTerminal -Theme $Theme -Verbose 4>&1 }
        else {
            # Still drop the scheme fragment so it appears once Terminal is installed.
            Update-PowerCliWindowsTerminal -Theme $Theme -SettingsPath @()
            'Windows Terminal not found; color schemes were registered for when it is installed.'
        }
    }
}
if ($want.wsl) {
    Step 'WSL' {
        if (Test-PowerCliWsl) { Install-PowerCliWsl -Theme $Theme -Verbose 4>&1 }
        else { 'WSL has no Linux distributions; skipped. Run Install-PowerCliWsl after installing one.' }
    }
}

Log "Finished with $failures failure(s). Log: $log"
# Never fail the MSI because an optional integration had trouble.
exit 0
