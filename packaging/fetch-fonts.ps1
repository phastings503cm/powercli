<#
.SYNOPSIS Downloads the MesloLGS NF fonts (Apache License 2.0) used by the installers.
#>
param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference = 'Stop'
$base = 'https://github.com/romkatv/powerlevel10k-media/raw/master'
New-Item -ItemType Directory -Force -Path $Destination | Out-Null
foreach ($style in 'Regular', 'Bold', 'Italic', 'Bold Italic') {
    $name = "MesloLGS NF $style.ttf"
    $out = Join-Path $Destination $name
    if (-not (Test-Path -LiteralPath $out)) {
        Invoke-WebRequest -Uri "$base/$([uri]::EscapeDataString($name))" -OutFile $out -UseBasicParsing
    }
}
Copy-Item (Join-Path $PSScriptRoot 'fonts-LICENSE.txt') (Join-Path $Destination 'LICENSE.txt') -Force
Write-Host "Fonts ready in $Destination"
