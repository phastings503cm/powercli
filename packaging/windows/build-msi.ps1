#Requires -Version 7
<#
.SYNOPSIS
    Builds dist/PowerCLI-<version>-x64.msi and dist/PowerCLI-<version>-windows.zip.
.EXAMPLE
    pwsh packaging/windows/build-msi.ps1 -Version 1.2.3
#>
[CmdletBinding()]
param(
    [string]$Version,
    [string]$OutDir,
    [string]$WixVersion = '5.0.2',
    [string]$ProjectUrl = 'https://github.com/powercli/powercli',
    [switch]$SkipMsi
)
$ErrorActionPreference = 'Stop'
$repo = Resolve-Path (Join-Path $PSScriptRoot '../..')
if (-not $Version) { $Version = (Get-Content (Join-Path $repo 'VERSION') -Raw).Trim() }
if (-not $OutDir) { $OutDir = Join-Path $repo 'dist' }
# MSI versions must be numeric: 1.2.3-beta.1 -> 1.2.3
$msiVersion = ($Version -replace '^v', '' -replace '[-+].*$', '')
if ($msiVersion -notmatch '^\d+\.\d+\.\d+$') { throw "Bad version '$Version'" }

$obj = Join-Path $repo 'obj/windows'
$payload = Join-Path $obj 'payload'
Remove-Item -LiteralPath $obj -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $payload, $OutDir | Out-Null

function Copy-Lf([string]$From, [string]$To) {
    # Files run inside WSL must have LF endings whatever git checked out.
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $To) | Out-Null
    $text = [IO.File]::ReadAllText($From) -replace "`r`n", "`n"
    [IO.File]::WriteAllText($To, $text, (New-Object System.Text.UTF8Encoding($false)))
}

Write-Host "Staging payload for $Version"
Copy-Item -Recurse (Join-Path $repo 'src/powershell/PowerCliPrompt') (Join-Path $payload 'PowerCliPrompt')
$psd1 = Join-Path $payload 'PowerCliPrompt/PowerCliPrompt.psd1'
(Get-Content $psd1 -Raw) -replace "ModuleVersion\s*=\s*'[^']*'", "ModuleVersion        = '$msiVersion'" | Set-Content $psd1 -NoNewline
New-Item -ItemType Directory -Force -Path (Join-Path $payload 'scripts') | Out-Null
Copy-Item (Join-Path $repo 'src/windows/*.ps1') (Join-Path $payload 'scripts')
foreach ($t in Get-ChildItem (Join-Path $repo 'src/themes/*.theme')) { Copy-Lf $t.FullName (Join-Path $payload "themes/$($t.Name)") }
Copy-Lf (Join-Path $repo 'src/shell/powercli.sh') (Join-Path $payload 'unix/powercli.sh')
Copy-Lf (Join-Path $repo 'src/shell/install.sh') (Join-Path $payload 'unix/install.sh')
Copy-Lf (Join-Path $repo 'src/shell/bin/powercli') (Join-Path $payload 'unix/bin/powercli')
[IO.File]::WriteAllText((Join-Path $payload 'VERSION'), "$Version`n")
[IO.File]::WriteAllText((Join-Path $payload 'unix/VERSION'), "$Version`n")
Copy-Item (Join-Path $repo 'LICENSE') (Join-Path $payload 'LICENSE.txt')
Copy-Item (Join-Path $repo 'README.md') (Join-Path $payload 'README.md')

# Fonts (MesloLGS NF, Apache-2.0) are fetched at build time, not committed.
& (Join-Path $repo 'packaging/fetch-fonts.ps1') -Destination (Join-Path $payload 'fonts')

# Portable zip (for installing without the MSI).
$zip = Join-Path $OutDir "PowerCLI-$Version-windows.zip"
Remove-Item $zip -ErrorAction SilentlyContinue
Compress-Archive -Path (Join-Path $payload '*') -DestinationPath $zip
Write-Host "Built $zip"
if ($SkipMsi) { return }

# License as RTF for the license dialog.
$lic = (Get-Content (Join-Path $repo 'LICENSE') -Raw) -replace '\\', '\\' -replace '\{', '\{' -replace '\}', '\}'
$rtf = Join-Path $obj 'License.rtf'
$body = ($lic -split "`r?`n" | ForEach-Object { $_ + '\par' }) -join "`n"
Set-Content -LiteralPath $rtf -Value "{\rtf1\ansi\deff0{\fonttbl{\f0 Segoe UI;}}\fs18`n$body`n}" -Encoding ascii

# WiX toolset
if (-not (Get-Command wix -ErrorAction SilentlyContinue)) {
    dotnet tool install --global wix --version $WixVersion
    $env:PATH += [IO.Path]::PathSeparator + (Join-Path $HOME '.dotnet/tools')
}
wix extension add -g "WixToolset.UI.wixext/$WixVersion"
wix extension add -g "WixToolset.Util.wixext/$WixVersion"

$msi = Join-Path $OutDir "PowerCLI-$Version-x64.msi"
wix build (Join-Path $PSScriptRoot 'PowerCLI.wxs') `
    -arch x64 `
    -ext WixToolset.UI.wixext -ext WixToolset.Util.wixext `
    -d "Version=$msiVersion" -d "PayloadDir=$payload" -d "LicenseRtf=$rtf" -d "ProjectUrl=$ProjectUrl" `
    -o $msi
if ($LASTEXITCODE -ne 0) { throw "wix build failed ($LASTEXITCODE)" }
Write-Host "Built $msi"
