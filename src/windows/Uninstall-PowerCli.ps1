#Requires -Version 5.1
<#
.SYNOPSIS
    Removes the PowerCLI per-user integrations (run by the MSI on uninstall).
    Your config in %APPDATA%\PowerCLI is kept.
#>
[CmdletBinding()]
param([switch]$KeepFont)
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'PowerCliPrompt\PowerCliPrompt.psd1') -Force

function Try-Step([string]$name, [scriptblock]$action) {
    try { & $action 6>&1 | Out-String | Write-Output; Write-Output "[ok] $name" }
    catch { Write-Output "[failed] ${name}: $($_.Exception.Message)" }
}

Try-Step 'PowerShell profile' { Uninstall-PowerCliProfile }
Try-Step 'Windows Terminal' { Remove-PowerCliWindowsTerminal }
Try-Step 'WSL' { if (Test-PowerCliWsl) { Uninstall-PowerCliWsl } }
if (-not $KeepFont) { Try-Step 'Font' { Uninstall-PowerCliFont } }
Try-Step 'Registry' { Remove-Item -Path 'HKCU:\Software\PowerCLI' -Recurse -Force -ErrorAction SilentlyContinue }
exit 0
