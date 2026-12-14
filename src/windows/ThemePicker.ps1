#Requires -Version 5.1
# Opens the PowerCLI theme picker window (Start menu shortcut target).
$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'PowerCliPrompt\PowerCliPrompt.psd1') -Force
Show-PowerCliThemePicker
