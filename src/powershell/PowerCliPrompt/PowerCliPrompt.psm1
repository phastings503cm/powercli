#Requires -Version 5.1
<#
    PowerCliPrompt - a powerline-style prompt with git status for PowerShell,
    plus helpers that apply PowerCLI themes to Windows Terminal and WSL.

    This file is deliberately pure ASCII: Windows PowerShell 5.1 reads
    BOM-less scripts in the ANSI code page, so glyphs are built from [char].
#>
Set-StrictMode -Version 2.0

# ------------------------------------------------------------------ paths
$script:ModuleRoot = $PSScriptRoot
$script:InstallRoot = Split-Path -Parent $PSScriptRoot
$script:IsWin = ($PSVersionTable.PSEdition -eq 'Desktop') -or ((Test-Path variable:IsWindows) -and $IsWindows)
$script:FontFace = 'MesloLGS NF'
$script:MarkBegin = '# >>> powercli >>>'
$script:MarkEnd = '# <<< powercli <<<'
$script:E = [string][char]27

function Get-PclConfigDir {
    if ($script:IsWin) { return (Join-Path $env:APPDATA 'PowerCLI') }
    $base = $env:XDG_CONFIG_HOME
    if (-not $base) { $base = Join-Path $HOME '.config' }
    return (Join-Path $base 'powercli')
}

function Get-PclConfigPath {
    if ($env:POWERCLI_CONFIG) { return $env:POWERCLI_CONFIG }
    return (Join-Path (Get-PclConfigDir) 'config')
}

function Get-PclThemeDirs {
    @(
        (Join-Path (Get-PclConfigDir) 'themes'),
        (Join-Path $script:InstallRoot 'themes'),
        (Join-Path (Split-Path -Parent $script:InstallRoot) 'themes')
    )
}

function Get-PclUnixDir {
    foreach ($d in @((Join-Path $script:InstallRoot 'unix'), (Join-Path (Split-Path -Parent $script:InstallRoot) 'shell'))) {
        if (Test-Path -LiteralPath (Join-Path $d 'install.sh')) { return $d }
    }
    return $null
}

# ------------------------------------------------------------ key=value files
function Read-PclKeyValue {
    param([Parameter(Mandatory)][string]$Path)
    $map = [ordered]@{}
    if (-not (Test-Path -LiteralPath $Path)) { return $map }
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        $line = $line.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        $i = $line.IndexOf('=')
        if ($i -lt 1) { continue }
        $k = $line.Substring(0, $i).Trim()
        if ($k -notmatch '^[A-Za-z0-9_]+$') { continue }
        $v = $line.Substring($i + 1).Trim()
        if ($v.Length -ge 2 -and $v.StartsWith("'") -and $v.EndsWith("'")) {
            $v = $v.Substring(1, $v.Length - 2).Replace("'\''", "'")
        }
        elseif ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) {
            $v = $v.Substring(1, $v.Length - 2)
        }
        $map[$k] = $v
    }
    return $map
}

function Write-PclTextFile {
    param([string]$Path, [string]$Text, [switch]$Bom)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($Bom.IsPresent)))
}

# ----------------------------------------------------------------- config
$script:ConfigDefaults = [ordered]@{
    POWERCLI_THEME         = 'classic'
    POWERCLI_GLYPHS        = 'powerline'
    POWERCLI_SEGMENTS      = 'venv user host ssh cwd git jobs exit root'
    POWERCLI_CWD_DEPTH     = '4'
    POWERCLI_NEWLINE       = '0'
    POWERCLI_GIT_UNTRACKED = '1'
}
$script:ConfigKeys = @{
    'theme' = 'POWERCLI_THEME'; 'glyphs' = 'POWERCLI_GLYPHS'; 'segments' = 'POWERCLI_SEGMENTS'
    'cwd-depth' = 'POWERCLI_CWD_DEPTH'; 'newline' = 'POWERCLI_NEWLINE'; 'git-untracked' = 'POWERCLI_GIT_UNTRACKED'
}

function Get-PowerCliConfig {
    <# .SYNOPSIS Returns the effective PowerCLI settings. #>
    [CmdletBinding()] param()
    $cfg = [ordered]@{}
    foreach ($k in $script:ConfigDefaults.Keys) { $cfg[$k] = $script:ConfigDefaults[$k] }
    $file = Read-PclKeyValue -Path (Get-PclConfigPath)
    foreach ($k in $file.Keys) { $cfg[$k] = $file[$k] }
    return $cfg
}

function Set-PowerCliConfig {
    <#
    .SYNOPSIS Changes a PowerCLI setting.
    .EXAMPLE Set-PowerCliConfig glyphs ascii
    .EXAMPLE Set-PowerCliConfig segments 'cwd git root'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, Position = 0)][ValidateSet('theme', 'glyphs', 'segments', 'cwd-depth', 'newline', 'git-untracked')][string]$Key,
        [Parameter(Mandatory, Position = 1)][AllowEmptyString()][string]$Value
    )
    $var = $script:ConfigKeys[$Key]
    switch ($Key) {
        'theme' { if (-not (Get-PowerCliTheme -Name $Value)) { throw "No such theme: $Value" } }
        'glyphs' { if ($Value -notin 'powerline', 'ascii') { throw "glyphs must be 'powerline' or 'ascii'" } }
        'newline' { if ($Value -notin '0', '1') { throw 'newline must be 0 or 1' } }
        'git-untracked' { if ($Value -notin '0', '1') { throw 'git-untracked must be 0 or 1' } }
        'cwd-depth' { if ($Value -notmatch '^\d+$') { throw 'cwd-depth must be a number' } }
    }
    $path = Get-PclConfigPath
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $path) {
        foreach ($l in [IO.File]::ReadAllLines($path)) { if (-not $l.StartsWith("$var=")) { $lines.Add($l) } }
    }
    $lines.Add(("{0}='{1}'" -f $var, $Value.Replace("'", "'\''")))
    if ($PSCmdlet.ShouldProcess($path, "Set $Key = $Value")) {
        Write-PclTextFile -Path $path -Text (($lines -join "`n") + "`n")
        Initialize-PowerCliState
    }
}

# ----------------------------------------------------------------- themes
function Get-PowerCliTheme {
    <#
    .SYNOPSIS Lists PowerCLI themes, or returns one by name.
    .EXAMPLE Get-PowerCliTheme | Format-Table Name, Description
    #>
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$Name)
    $seen = @{}
    $result = New-Object System.Collections.Generic.List[object]
    foreach ($dir in Get-PclThemeDirs) {
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($f in Get-ChildItem -LiteralPath $dir -Filter '*.theme' | Sort-Object Name) {
            $n = $f.BaseName
            if ($seen.ContainsKey($n)) { continue }
            if ($Name -and $n -ne $Name) { continue }
            $seen[$n] = $true
            # Every theme inherits missing keys from classic.
            $colors = @{}
            $classic = Join-Path $f.DirectoryName 'classic.theme'
            if ($n -ne 'classic' -and (Test-Path -LiteralPath $classic)) {
                $base = Read-PclKeyValue -Path $classic
                foreach ($k in $base.Keys) { $colors[$k] = $base[$k] }
            }
            $own = Read-PclKeyValue -Path $f.FullName
            foreach ($k in $own.Keys) { $colors[$k] = $own[$k] }
            $display = if ($own.Contains('NAME')) { $own['NAME'] } else { $n }
            $desc = if ($own.Contains('DESCRIPTION')) { $own['DESCRIPTION'] } else { '' }
            $result.Add([pscustomobject]@{
                    PSTypeName  = 'PowerCli.Theme'
                    Name        = $n
                    DisplayName = $display
                    Description = $desc
                    SchemeName  = "PowerCLI $display"
                    Path        = $f.FullName
                    Colors      = $colors
                })
        }
    }
    if ($Name) { if ($result.Count -eq 0) { return $null } else { return $result[0] } }
    return $result.ToArray()
}

# xterm-256 palette index -> @(r, g, b)
function ConvertTo-PowerCliRgb {
    param([Parameter(Mandatory)][int]$Index)
    $base16 = @(
        @(0, 0, 0), @(128, 0, 0), @(0, 128, 0), @(128, 128, 0), @(0, 0, 128), @(128, 0, 128), @(0, 128, 128), @(192, 192, 192),
        @(128, 128, 128), @(255, 0, 0), @(0, 255, 0), @(255, 255, 0), @(0, 0, 255), @(255, 0, 255), @(0, 255, 255), @(255, 255, 255))
    if ($Index -lt 16) { return , $base16[$Index] }
    if ($Index -lt 232) {
        $levels = @(0, 95, 135, 175, 215, 255)
        $i = $Index - 16
        return , @($levels[[math]::Floor($i / 36)], $levels[[math]::Floor($i / 6) % 6], $levels[$i % 6])
    }
    $g = 8 + 10 * ($Index - 232)
    return , @($g, $g, $g)
}

# ------------------------------------------------------------------ state
function Initialize-PowerCliState {
    $script:C = Get-PowerCliConfig
    $theme = Get-PowerCliTheme -Name $script:C.POWERCLI_THEME
    if (-not $theme) { $theme = Get-PowerCliTheme -Name 'classic' }
    $script:T = if ($theme) { $theme.Colors } else { @{} }
    $script:ThemeName = if ($theme) { $theme.Name } else { 'classic' }
    if ($script:C.POWERCLI_GLYPHS -eq 'ascii') {
        $script:G = @{
            Sep = ''; Thin = '/'; Branch = ''; Lock = 'RO'; Detached = '@'; Ahead = '^'; Behind = 'v'
            Staged = '+'; NotStaged = '*'; Untracked = '?'; Conflicted = '!'; Stash = 'S'; Fail = 'x'
            Jobs = '&'; Ssh = 'SSH'; Ellipsis = '...'
        }
    }
    else {
        $script:G = @{
            Sep = [string][char]0xE0B0; Thin = [string][char]0xE0B1; Branch = [string][char]0xE0A0 + ' '
            Lock = [string][char]0xE0A2; Detached = [string][char]0x27A6 + ' '; Ahead = [string][char]0x2B06
            Behind = [string][char]0x2B07; Staged = [string][char]0x2714; NotStaged = [string][char]0x270E
            Untracked = '+'; Conflicted = [string][char]0x273C; Stash = [string][char]0x2691
            Fail = [string][char]0x2718; Jobs = [string][char]0x2699; Ssh = [string][char]0x2301
            Ellipsis = [string][char]0x2026
        }
    }
    $script:HasGit = [bool](Get-Command git -CommandType Application -ErrorAction SilentlyContinue)
    $script:User = if ($env:USERNAME) { $env:USERNAME } elseif ($env:USER) { $env:USER } else { [Environment]::UserName }
    $script:HostName = ([Environment]::MachineName -split '\.')[0]
    $script:IsAdmin = $false
    if ($script:IsWin) {
        try {
            $id = [Security.Principal.WindowsIdentity]::GetCurrent()
            $script:IsAdmin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        }
        catch { $script:IsAdmin = $false }
    }
    elseif ((Get-Command id -ErrorAction SilentlyContinue) -and ((& id -u) -eq '0')) { $script:IsAdmin = $true }
}

# -------------------------------------------------------------- rendering
function Add-PclSegment {
    param([string]$Bg, [string]$Fg, [string]$Text)
    $e = $script:E
    $sb = $script:Sb
    if ($null -ne $script:PrevBg) {
        [void]$sb.Append("$e[48;5;${Bg}m")
        if ($script:PrevBg -eq $Bg) {
            [void]$sb.Append("$e[38;5;$($script:T['SEPARATOR_FG'])m").Append($script:G.Thin)
        }
        else {
            [void]$sb.Append("$e[38;5;$($script:PrevBg)m").Append($script:G.Sep)
        }
    }
    else {
        [void]$sb.Append("$e[48;5;${Bg}m")
    }
    [void]$sb.Append("$e[38;5;${Fg}m ").Append($Text).Append(' ')
    $script:PrevBg = $Bg
}

function Close-PclLine {
    $e = $script:E
    [void]$script:Sb.Append("$e[0m")
    if ($null -ne $script:PrevBg) {
        [void]$script:Sb.Append("$e[38;5;$($script:PrevBg)m").Append($script:G.Sep).Append("$e[0m")
    }
    $script:PrevBg = $null
}

function Add-PclCwd {
    param([string]$Path)
    $t = $script:T
    $sepChars = [char[]]@('\', '/')
    $max = 4
    [void][int]::TryParse([string]$script:C.POWERCLI_CWD_DEPTH, [ref]$max)
    $cmp = if ($script:IsWin) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $homeDir = $HOME.TrimEnd($sepChars)
    $rel = $null
    if ($homeDir -and $Path.TrimEnd($sepChars).Equals($homeDir, $cmp)) {
        Add-PclSegment $t['HOME_BG'] $t['HOME_FG'] '~'
        return
    }
    if ($homeDir -and $Path.StartsWith($homeDir, $cmp) -and $Path.Length -gt $homeDir.Length -and $sepChars -contains $Path[$homeDir.Length]) {
        Add-PclSegment $t['HOME_BG'] $t['HOME_FG'] '~'
        $rel = $Path.Substring($homeDir.Length + 1)
    }
    else {
        $rel = $Path
    }
    $parts = @($rel.Split($sepChars, [StringSplitOptions]::RemoveEmptyEntries))
    if ($parts.Count -eq 0) {
        Add-PclSegment $t['PATH_BG'] $t['CWD_FG'] $Path
        return
    }
    $n = $parts.Count
    $skipped = $false
    for ($i = 0; $i -lt $n; $i++) {
        if ($max -gt 0 -and ($n - $i - 1) -ge $max) {
            if (-not $skipped) { Add-PclSegment $t['PATH_BG'] $t['PATH_FG'] $script:G.Ellipsis; $skipped = $true }
            continue
        }
        $fg = if ($i -eq $n - 1) { $t['CWD_FG'] } else { $t['PATH_FG'] }
        Add-PclSegment $t['PATH_BG'] $fg $parts[$i]
    }
}

function Get-PowerCliGitStatus {
    <# .SYNOPSIS Returns git state for a directory (or $null outside a repository). #>
    [CmdletBinding()]
    param([string]$Path = (Get-Location).ProviderPath)
    if (-not $script:HasGit) { return $null }
    $ErrorActionPreference = 'Continue'
    # $LASTEXITCODE doesn't exist until a native command runs; strict mode forbids reading it then.
    $hadCode = Test-Path variable:global:LASTEXITCODE
    $saved = if ($hadCode) { $global:LASTEXITCODE } else { 0 }
    try {
        $dirs = @(& git -C $Path rev-parse --git-dir --git-common-dir 2>$null)
        if ($LASTEXITCODE -ne 0 -or $dirs.Count -lt 2) { return $null }
        $untracked = if ($script:C.POWERCLI_GIT_UNTRACKED -eq '0') { '--untracked-files=no' } else { '--untracked-files=normal' }
        $lines = @(& git -C $Path --no-optional-locks status --porcelain=v2 --branch $untracked 2>$null)
        if ($LASTEXITCODE -ne 0) { return $null }
    }
    finally {
        if ($hadCode) { $global:LASTEXITCODE = $saved }
        else { Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue }
    }

    $gd = [string]$dirs[0]; $cd = [string]$dirs[1]
    if (-not [IO.Path]::IsPathRooted($gd)) { $gd = Join-Path $Path $gd }
    if (-not [IO.Path]::IsPathRooted($cd)) { $cd = Join-Path $Path $cd }
    $s = [ordered]@{ Branch = ''; Oid = ''; Ahead = 0; Behind = 0; Staged = 0; NotStaged = 0; Untracked = 0; Conflicted = 0; Stash = 0; State = '' }
    foreach ($line in $lines) {
        if ($line.StartsWith('# branch.head ')) { $s.Branch = $line.Substring(14) }
        elseif ($line.StartsWith('# branch.oid ')) { $s.Oid = $line.Substring(13) }
        elseif ($line.StartsWith('# branch.ab ')) {
            if ($line -match '\+(\d+) -(\d+)') { $s.Ahead = [int]$Matches[1]; $s.Behind = [int]$Matches[2] }
        }
        elseif ($line.Length -ge 4 -and ($line[0] -eq '1' -or $line[0] -eq '2') -and $line[1] -eq ' ') {
            if ($line[2] -ne '.') { $s.Staged++ }
            if ($line[3] -ne '.') { $s.NotStaged++ }
        }
        elseif ($line.StartsWith('u ')) { $s.Conflicted++ }
        elseif ($line.StartsWith('? ')) { $s.Untracked++ }
    }
    $stashLog = Join-Path $cd 'logs/refs/stash'
    if (Test-Path -LiteralPath $stashLog) { $s.Stash = @([IO.File]::ReadAllLines($stashLog)).Count }
    if ((Test-Path -LiteralPath (Join-Path $gd 'rebase-merge')) -or (Test-Path -LiteralPath (Join-Path $gd 'rebase-apply'))) { $s.State = 'REBASE' }
    elseif (Test-Path -LiteralPath (Join-Path $gd 'MERGE_HEAD')) { $s.State = 'MERGE' }
    elseif (Test-Path -LiteralPath (Join-Path $gd 'CHERRY_PICK_HEAD')) { $s.State = 'PICK' }
    elseif (Test-Path -LiteralPath (Join-Path $gd 'REVERT_HEAD')) { $s.State = 'REVERT' }
    elseif (Test-Path -LiteralPath (Join-Path $gd 'BISECT_LOG')) { $s.State = 'BISECT' }
    return [pscustomobject]$s
}

function Add-PclGit {
    param($Status)
    if (-not $Status) { return }
    $t = $script:T; $g = $script:G
    if ($Status.Branch -eq '(detached)') {
        $label = $g.Detached + ($Status.Oid.Substring(0, [math]::Min(7, $Status.Oid.Length)))
    }
    else { $label = $g.Branch + $Status.Branch }
    if (($Status.Staged + $Status.NotStaged + $Status.Untracked + $Status.Conflicted) -gt 0) {
        Add-PclSegment $t['GIT_DIRTY_BG'] $t['GIT_DIRTY_FG'] $label
    }
    else { Add-PclSegment $t['GIT_CLEAN_BG'] $t['GIT_CLEAN_FG'] $label }
    if ($Status.State) { Add-PclSegment $t['GIT_STATE_BG'] $t['GIT_STATE_FG'] $Status.State }
    if ($Status.Ahead -gt 0) { Add-PclSegment $t['GIT_AHEAD_BG'] $t['GIT_AHEAD_FG'] ("{0}{1}" -f $Status.Ahead, $g.Ahead) }
    if ($Status.Behind -gt 0) { Add-PclSegment $t['GIT_BEHIND_BG'] $t['GIT_BEHIND_FG'] ("{0}{1}" -f $Status.Behind, $g.Behind) }
    if ($Status.Staged -gt 0) { Add-PclSegment $t['GIT_STAGED_BG'] $t['GIT_STAGED_FG'] ("{0}{1}" -f $Status.Staged, $g.Staged) }
    if ($Status.NotStaged -gt 0) { Add-PclSegment $t['GIT_NOTSTAGED_BG'] $t['GIT_NOTSTAGED_FG'] ("{0}{1}" -f $Status.NotStaged, $g.NotStaged) }
    if ($Status.Untracked -gt 0) { Add-PclSegment $t['GIT_UNTRACKED_BG'] $t['GIT_UNTRACKED_FG'] ("{0}{1}" -f $Status.Untracked, $g.Untracked) }
    if ($Status.Conflicted -gt 0) { Add-PclSegment $t['GIT_CONFLICTED_BG'] $t['GIT_CONFLICTED_FG'] ("{0}{1}" -f $Status.Conflicted, $g.Conflicted) }
    if ($Status.Stash -gt 0) { Add-PclSegment $t['GIT_STASH_BG'] $t['GIT_STASH_FG'] ("{0}{1}" -f $Status.Stash, $g.Stash) }
}

function Get-PowerCliPromptText {
    <# .SYNOPSIS Builds the prompt string (ANSI escapes included). #>
    [CmdletBinding()]
    param(
        [bool]$LastSuccess = $true,
        [int]$LastExitCode = 0,
        [string]$Path
    )
    if (-not (Test-Path variable:script:T) -or -not $script:T) { Initialize-PowerCliState }
    $t = $script:T; $g = $script:G
    $script:Sb = New-Object System.Text.StringBuilder
    $script:PrevBg = $null
    $isFs = $true
    if (-not $Path) {
        $loc = Get-Location
        $isFs = $loc.Provider.Name -eq 'FileSystem'
        $Path = if ($isFs) { $loc.ProviderPath } else { $loc.Path }
    }
    foreach ($seg in ([string]$script:C.POWERCLI_SEGMENTS -split '\s+')) {
        switch ($seg) {
            'venv' {
                $v = $null
                if ($env:VIRTUAL_ENV) { $v = Split-Path -Leaf $env:VIRTUAL_ENV }
                elseif ($env:CONDA_DEFAULT_ENV) { $v = $env:CONDA_DEFAULT_ENV }
                if ($v) { Add-PclSegment $t['VENV_BG'] $t['VENV_FG'] $v }
            }
            'user' {
                $bg = if ($script:IsAdmin) { $t['ROOT_USER_BG'] } else { $t['USER_BG'] }
                Add-PclSegment $bg $t['USER_FG'] $script:User
            }
            'host' { Add-PclSegment $t['HOST_BG'] $t['HOST_FG'] $script:HostName }
            'ssh' { if ($env:SSH_CLIENT -or $env:SSH_TTY) { Add-PclSegment $t['SSH_BG'] $t['SSH_FG'] $g.Ssh } }
            'cwd' { Add-PclCwd -Path $Path }
            'git' { if ($isFs) { Add-PclGit (Get-PowerCliGitStatus -Path $Path) } }
            'jobs' {
                $n = @(Get-Job -State Running -ErrorAction SilentlyContinue).Count
                if ($n -gt 0) { Add-PclSegment $t['JOBS_BG'] $t['JOBS_FG'] ("{0} {1}" -f $g.Jobs, $n) }
            }
            'time' { Add-PclSegment $t['TIME_BG'] $t['TIME_FG'] (Get-Date -Format 'HH:mm:ss') }
            'exit' {
                if (-not $LastSuccess) {
                    $txt = if ($LastExitCode -ne 0) { "{0} {1}" -f $g.Fail, $LastExitCode } else { $g.Fail }
                    Add-PclSegment $t['CMD_FAILED_BG'] $t['CMD_FAILED_FG'] $txt
                }
            }
            'root' {
                if ($script:C.POWERCLI_NEWLINE -eq '1' -and $null -ne $script:PrevBg) {
                    Close-PclLine
                    [void]$script:Sb.Append("`n")
                }
                $sym = if ($script:IsAdmin) { '#' } else { '>' }
                if ($LastSuccess) { Add-PclSegment $t['CMD_PASSED_BG'] $t['CMD_PASSED_FG'] $sym }
                else { Add-PclSegment $t['CMD_FAILED_BG'] $t['CMD_FAILED_FG'] $sym }
            }
        }
    }
    Close-PclLine
    [void]$script:Sb.Append(' ')
    return $script:Sb.ToString()
}

function Get-PowerCliPreviewText {
    <# .SYNOPSIS Renders a sample prompt for a theme. #>
    param([string]$Theme)
    $savedT = $null
    if (Test-Path variable:script:T) { $savedT = $script:T }
    if (-not (Test-Path variable:script:G) -or -not $script:G) { Initialize-PowerCliState }
    $th = Get-PowerCliTheme -Name $Theme
    if ($th) { $script:T = $th.Colors }
    $t = $script:T
    try {
        $script:Sb = New-Object System.Text.StringBuilder
        $script:PrevBg = $null
        Add-PclSegment $t['USER_BG'] $t['USER_FG'] 'you'
        Add-PclSegment $t['HOST_BG'] $t['HOST_FG'] 'pc'
        Add-PclSegment $t['HOME_BG'] $t['HOME_FG'] '~'
        Add-PclSegment $t['PATH_BG'] $t['PATH_FG'] 'code'
        Add-PclSegment $t['PATH_BG'] $t['CWD_FG'] 'project'
        Add-PclGit ([pscustomobject]@{ Branch = 'main'; Oid = ''; Ahead = 1; Behind = 0; Staged = 2; NotStaged = 1; Untracked = 3; Conflicted = 0; Stash = 1; State = '' })
        Add-PclSegment $t['CMD_PASSED_BG'] $t['CMD_PASSED_FG'] '>'
        Close-PclLine
        return $script:Sb.ToString()
    }
    finally { if ($savedT) { $script:T = $savedT } }
}

function Show-PowerCliThemes {
    <# .SYNOPSIS Prints every theme with a sample prompt. #>
    [CmdletBinding()] param()
    $current = (Get-PowerCliConfig).POWERCLI_THEME
    foreach ($th in Get-PowerCliTheme) {
        $mark = if ($th.Name -eq $current) { '*' } else { ' ' }
        Write-Host ("{0} {1,-16} {2}" -f $mark, $th.Name, $th.Description)
        Write-Host ('    ' + (Get-PowerCliPreviewText -Theme $th.Name))
    }
}

function Enable-PowerCliPrompt {
    <# .SYNOPSIS Replaces the PowerShell prompt with the PowerCLI prompt. #>
    [CmdletBinding()] param()
    Initialize-PowerCliState
    $function:global:prompt = {
        $pclOk = $global:?
        # Strict mode (inherited from the module) forbids reading an unset $LASTEXITCODE.
        $pclHad = Test-Path variable:global:LASTEXITCODE
        $pclCode = 0
        if ($pclHad -and $null -ne $global:LASTEXITCODE) { $pclCode = $global:LASTEXITCODE }
        try { Get-PowerCliPromptText -LastSuccess $pclOk -LastExitCode $pclCode }
        catch { "PS $($executionContext.SessionState.Path.CurrentLocation)> " }
        finally { if ($pclHad) { $global:LASTEXITCODE = $pclCode } }
    }
    if ($env:VIRTUAL_ENV_DISABLE_PROMPT -ne '1') { $env:VIRTUAL_ENV_DISABLE_PROMPT = '1' }
}

function Disable-PowerCliPrompt {
    <# .SYNOPSIS Restores a plain PowerShell prompt for this session. #>
    [CmdletBinding()] param()
    $function:global:prompt = { "PS $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) " }
}

# --------------------------------------------------------- Windows Terminal
function Get-PowerCliTerminalSettingsPath {
    <# .SYNOPSIS Returns settings.json paths of installed Windows Terminal flavors. #>
    [CmdletBinding()] param()
    if (-not $env:LOCALAPPDATA) { return @() }
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json')
    )
    return @($candidates | Where-Object { Test-Path -LiteralPath $_ })
}

function Test-PowerCliWindowsTerminal {
    if (@(Get-PowerCliTerminalSettingsPath).Count -gt 0) { return $true }
    if (-not $env:LOCALAPPDATA) { return $false }
    foreach ($p in @('Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe', 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe')) {
        if (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA $p)) { return $true }
    }
    return [bool](Get-Command wt.exe -ErrorAction SilentlyContinue)
}

# Strip // and /* */ comments and trailing commas (settings.json is JSONC).
function ConvertFrom-PclJsonc {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $sb = New-Object System.Text.StringBuilder($Text.Length)
    $inStr = $false; $esc = $false; $i = 0; $n = $Text.Length
    while ($i -lt $n) {
        $c = $Text[$i]
        if ($inStr) {
            [void]$sb.Append($c)
            if ($esc) { $esc = $false }
            elseif ($c -eq [char]'\') { $esc = $true }
            elseif ($c -eq [char]'"') { $inStr = $false }
            $i++; continue
        }
        if ($c -eq [char]'"') { $inStr = $true; [void]$sb.Append($c); $i++; continue }
        if ($c -eq [char]'/' -and $i + 1 -lt $n -and $Text[$i + 1] -eq [char]'/') {
            while ($i -lt $n -and $Text[$i] -ne [char]"`n") { $i++ }
            continue
        }
        if ($c -eq [char]'/' -and $i + 1 -lt $n -and $Text[$i + 1] -eq [char]'*') {
            $i += 2
            while ($i + 1 -lt $n -and -not ($Text[$i] -eq [char]'*' -and $Text[$i + 1] -eq [char]'/')) { $i++ }
            $i += 2; continue
        }
        [void]$sb.Append($c); $i++
    }
    $clean = $sb.ToString()
    # Trailing commas: walk again, outside strings only.
    $out = New-Object System.Text.StringBuilder($clean.Length)
    $inStr = $false; $esc = $false
    for ($i = 0; $i -lt $clean.Length; $i++) {
        $c = $clean[$i]
        if ($inStr) {
            [void]$out.Append($c)
            if ($esc) { $esc = $false } elseif ($c -eq [char]'\') { $esc = $true } elseif ($c -eq [char]'"') { $inStr = $false }
            continue
        }
        if ($c -eq [char]'"') { $inStr = $true; [void]$out.Append($c); continue }
        if ($c -eq [char]',') {
            $j = $i + 1
            while ($j -lt $clean.Length -and [char]::IsWhiteSpace($clean[$j])) { $j++ }
            if ($j -lt $clean.Length -and ($clean[$j] -eq [char]'}' -or $clean[$j] -eq [char]']')) { continue }
        }
        [void]$out.Append($c)
    }
    return $out.ToString()
}

function Get-PowerCliTerminalScheme {
    <# .SYNOPSIS Builds a Windows Terminal color scheme object from a theme. #>
    param([Parameter(Mandatory)]$Theme)
    $c = $Theme.Colors
    $map = [ordered]@{
        name = $Theme.SchemeName; background = 'TERM_BACKGROUND'; foreground = 'TERM_FOREGROUND'
        cursorColor = 'TERM_CURSOR'; selectionBackground = 'TERM_SELECTION'
        black = 'TERM_BLACK'; red = 'TERM_RED'; green = 'TERM_GREEN'; yellow = 'TERM_YELLOW'
        blue = 'TERM_BLUE'; purple = 'TERM_PURPLE'; cyan = 'TERM_CYAN'; white = 'TERM_WHITE'
        brightBlack = 'TERM_BRIGHT_BLACK'; brightRed = 'TERM_BRIGHT_RED'; brightGreen = 'TERM_BRIGHT_GREEN'
        brightYellow = 'TERM_BRIGHT_YELLOW'; brightBlue = 'TERM_BRIGHT_BLUE'; brightPurple = 'TERM_BRIGHT_PURPLE'
        brightCyan = 'TERM_BRIGHT_CYAN'; brightWhite = 'TERM_BRIGHT_WHITE'
    }
    $scheme = [ordered]@{}
    foreach ($k in $map.Keys) {
        if ($k -eq 'name') { $scheme[$k] = $map[$k] } else { $scheme[$k] = [string]$c[$map[$k]] }
    }
    return [pscustomobject]$scheme
}

function Set-PclProperty {
    param($Object, [string]$Name, $Value)
    if ($Object.PSObject.Properties[$Name]) { $Object.$Name = $Value }
    else { $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function Test-PclTargetProfile {
    param($Prof)
    $get = { param($n) if ($Prof.PSObject.Properties[$n]) { [string]$Prof.$n } else { '' } }
    $src = & $get 'source'; $cmd = & $get 'commandline'; $guid = & $get 'guid'; $name = & $get 'name'
    if ($src -match 'Wsl|PowershellCore|CanonicalGroupLimited') { return $true }
    if ($cmd -match '(?i)(powershell|pwsh|wsl)(\.exe)?') { return $true }
    if ($guid -eq '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}' -or $guid -eq '{574e775e-4f2a-5b96-ac1e-a2962a402336}') { return $true }
    if ($name -match '(?i)powershell|ubuntu|debian|kali|opensuse|suse|fedora|alpine|arch|oracle|almalinux|wsl') { return $true }
    return $false
}

# The GUID Windows Terminal itself gives a generated profile (UUIDv5 of the UTF-16LE name in the
# Terminal profile namespace), e.g. 'Ubuntu' -> {2c4de342-38b7-51cf-b940-2309a097f518}. Using it means
# a profile we add merges with the one Terminal generates later instead of duplicating it.
function Get-PclTerminalProfileGuid {
    param([Parameter(Mandatory)][string]$Name)
    $ns = [byte[]](0x2b, 0xde, 0x4a, 0x90, 0xd0, 0x5f, 0x40, 0x1c, 0x94, 0x92, 0xe4, 0x08, 0x84, 0xea, 0xd1, 0xd8)
    $data = $ns + [Text.Encoding]::Unicode.GetBytes($Name)
    $sha = [Security.Cryptography.SHA1]::Create()
    try { $h = $sha.ComputeHash([byte[]]$data) } finally { $sha.Dispose() }
    $h[6] = ($h[6] -band 0x0F) -bor 0x50
    $h[8] = ($h[8] -band 0x3F) -bor 0x80
    $hex = -join ($h[0..15] | ForEach-Object { $_.ToString('x2') })
    return '{' + $hex.Substring(0, 8) + '-' + $hex.Substring(8, 4) + '-' + $hex.Substring(12, 4) + '-' + $hex.Substring(16, 4) + '-' + $hex.Substring(20, 12) + '}'
}

# Adds a Windows Terminal profile for each WSL distribution that has none (imported distributions
# get no generated profile). Returns the new profiles.
function Get-PclMissingWslProfile {
    param([object[]]$List, [string[]]$Distribution)
    $new = @()
    foreach ($d in $Distribution) {
        if (-not $d) { continue }
        $guid = Get-PclTerminalProfileGuid $d
        $has = @($List | Where-Object {
                ($_.PSObject.Properties['guid'] -and [string]$_.guid -eq $guid) -or
                ($_.PSObject.Properties['name'] -and [string]$_.name -eq $d) -or
                ($_.PSObject.Properties['commandline'] -and [string]$_.commandline -match ('(?i)wsl(\.exe)?\s.*(-d|--distribution)\s+"?' + [regex]::Escape($d) + '"?(\s|$)'))
            }).Count -gt 0
        if ($has) { continue }
        $new += [pscustomobject]@{
            guid              = $guid
            name              = $d
            commandline       = 'wsl.exe -d ' + $(if ($d -match '\s') { '"' + $d + '"' } else { $d })
            startingDirectory = '~'
            hidden            = $false
        }
    }
    return $new
}

function Read-PclJsonFile {
    param([string]$Path)
    $raw = [IO.File]::ReadAllText($Path)
    if (-not $raw.Trim()) { return [pscustomobject]@{} }
    return (ConvertFrom-PclJsonc -Text $raw | ConvertFrom-Json)
}

function Update-PowerCliWindowsTerminal {
    <#
    .SYNOPSIS Applies a theme to Windows Terminal.
    .DESCRIPTION
        Installs every PowerCLI color scheme as a Windows Terminal fragment, then
        edits settings.json so PowerShell and WSL profiles use the theme's scheme
        and the MesloLGS NF font. The first edit keeps settings.json.powercli.bak.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$Theme = (Get-PowerCliConfig).POWERCLI_THEME,
        [string[]]$SettingsPath = (Get-PowerCliTerminalSettingsPath),
        [string]$FontFace = $script:FontFace,
        [switch]$SkipFragment
    )
    $th = Get-PowerCliTheme -Name $Theme
    if (-not $th) { throw "No such theme: $Theme" }
    $scheme = Get-PowerCliTerminalScheme -Theme $th

    if (-not $SkipFragment -and $env:LOCALAPPDATA) {
        $fragDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\PowerCLI'
        $all = @(Get-PowerCliTheme | ForEach-Object { Get-PowerCliTerminalScheme -Theme $_ })
        $json = [pscustomobject]@{ profiles = @(); schemes = $all } | ConvertTo-Json -Depth 8
        if ($PSCmdlet.ShouldProcess($fragDir, 'Write color scheme fragment')) {
            Write-PclTextFile -Path (Join-Path $fragDir 'powercli.json') -Text $json
        }
    }

    foreach ($path in @($SettingsPath | Where-Object { $_ })) {
        if (-not $PSCmdlet.ShouldProcess($path, "Apply theme $Theme")) { continue }
        $backup = "$path.powercli.bak"
        if ((Test-Path -LiteralPath $path) -and -not (Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $path -Destination $backup }
        $settings = if (Test-Path -LiteralPath $path) { Read-PclJsonFile -Path $path } else { [pscustomobject]@{} }

        # color scheme
        $schemes = @()
        if ($settings.PSObject.Properties['schemes'] -and $settings.schemes) {
            $schemes = @($settings.schemes | Where-Object { $_.name -ne $scheme.name })
        }
        $schemes += $scheme
        Set-PclProperty $settings 'schemes' ([object[]]$schemes)

        # profiles
        if (-not $settings.PSObject.Properties['profiles'] -or $null -eq $settings.profiles) {
            Set-PclProperty $settings 'profiles' ([pscustomobject]@{ defaults = [pscustomobject]@{}; list = @() })
        }
        $list = if ($settings.profiles -is [array]) { $settings.profiles }
        elseif ($settings.profiles.PSObject.Properties['list']) { @($settings.profiles.list) }
        else { @() }
        if ($settings.profiles -isnot [array]) {
            $added = @(Get-PclMissingWslProfile -List $list -Distribution @(Get-PowerCliWslDistribution))
            if ($added.Count -gt 0) {
                $list = @($list) + $added
                Set-PclProperty $settings.profiles 'list' ([object[]]$list)
                Write-Verbose ("Windows Terminal: added WSL profile(s): " + (($added | ForEach-Object { $_.name }) -join ', '))
            }
        }
        $matched = 0
        foreach ($p in $list) {
            if (-not (Test-PclTargetProfile $p)) { continue }
            Set-PclProperty $p 'colorScheme' $scheme.name
            if ($p.PSObject.Properties['font'] -and $p.font) { Set-PclProperty $p.font 'face' $FontFace }
            else { Set-PclProperty $p 'font' ([pscustomobject]@{ face = $FontFace }) }
            $matched++
        }
        if ($matched -eq 0 -and $settings.profiles -isnot [array]) {
            # No PowerShell/WSL profile written yet: fall back to the defaults.
            if (-not $settings.profiles.PSObject.Properties['defaults'] -or -not $settings.profiles.defaults) {
                Set-PclProperty $settings.profiles 'defaults' ([pscustomobject]@{})
            }
            $d = $settings.profiles.defaults
            Set-PclProperty $d 'colorScheme' $scheme.name
            if ($d.PSObject.Properties['font'] -and $d.font) { Set-PclProperty $d.font 'face' $FontFace }
            else { Set-PclProperty $d 'font' ([pscustomobject]@{ face = $FontFace }) }
        }
        Write-PclTextFile -Path $path -Text ($settings | ConvertTo-Json -Depth 64)
        Write-Verbose "Windows Terminal: $path ($matched profiles)"
    }
}

function Remove-PowerCliWindowsTerminal {
    <# .SYNOPSIS Removes PowerCLI schemes and font settings from Windows Terminal. #>
    [CmdletBinding(SupportsShouldProcess)]
    param([string[]]$SettingsPath = (Get-PowerCliTerminalSettingsPath), [string]$FontFace = $script:FontFace)
    if ($env:LOCALAPPDATA) {
        $fragDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\PowerCLI'
        if ((Test-Path -LiteralPath $fragDir) -and $PSCmdlet.ShouldProcess($fragDir, 'Remove fragment')) { Remove-Item -LiteralPath $fragDir -Recurse -Force }
    }
    $clean = {
        param($p)
        if ($p.PSObject.Properties['colorScheme'] -and ([string]$p.colorScheme).StartsWith('PowerCLI ')) {
            $p.PSObject.Properties.Remove('colorScheme')
            if ($p.PSObject.Properties['font'] -and $p.font -and $p.font.PSObject.Properties['face'] -and $p.font.face -eq $FontFace) {
                $p.font.PSObject.Properties.Remove('face')
                if (@($p.font.PSObject.Properties).Count -eq 0) { $p.PSObject.Properties.Remove('font') }
            }
        }
    }
    foreach ($path in @($SettingsPath | Where-Object { $_ -and (Test-Path -LiteralPath $_) })) {
        if (-not $PSCmdlet.ShouldProcess($path, 'Remove PowerCLI settings')) { continue }
        $settings = Read-PclJsonFile -Path $path
        if ($settings.PSObject.Properties['schemes'] -and $settings.schemes) {
            $settings.schemes = [object[]]@($settings.schemes | Where-Object { -not ([string]$_.name).StartsWith('PowerCLI ') })
        }
        if ($settings.PSObject.Properties['profiles'] -and $settings.profiles) {
            $list = if ($settings.profiles -is [array]) { $settings.profiles } elseif ($settings.profiles.PSObject.Properties['list']) { @($settings.profiles.list) } else { @() }
            foreach ($p in $list) { & $clean $p }
            if ($settings.profiles -isnot [array] -and $settings.profiles.PSObject.Properties['defaults'] -and $settings.profiles.defaults) { & $clean $settings.profiles.defaults }
        }
        Write-PclTextFile -Path $path -Text ($settings | ConvertTo-Json -Depth 64)
    }
}

# -------------------------------------------------------------------- WSL
function Get-PowerCliWslDistribution {
    <# .SYNOPSIS Lists installed WSL distributions (from the registry, no VM start). #>
    [CmdletBinding()] param()
    if (-not $script:IsWin) { return @() }
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (-not (Test-Path $key)) { return @() }
    $names = foreach ($k in Get-ChildItem -Path $key -ErrorAction SilentlyContinue) {
        $p = Get-ItemProperty -Path $k.PSPath -ErrorAction SilentlyContinue
        $n = if ($p -and $p.PSObject.Properties['DistributionName']) { [string]$p.DistributionName } else { $null }
        if ($n -and $n -notmatch '^(docker-desktop|rancher-desktop)') { $n }
    }
    return @($names)
}

function Test-PowerCliWsl {
    <# .SYNOPSIS True when WSL is installed with at least one Linux distribution. #>
    [CmdletBinding()] param()
    if (-not $script:IsWin) { return $false }
    if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { return $false }
    return (@(Get-PowerCliWslDistribution).Count -gt 0)
}

function Invoke-PclWsl {
    param([string]$Distribution, [string[]]$Arguments)
    # WSL prints warnings (e.g. failed drive mounts) on stderr; they must not stop the caller.
    $ErrorActionPreference = 'Continue'
    $out = & wsl.exe -d $Distribution @Arguments 2>&1
    $code = $LASTEXITCODE
    foreach ($l in @($out)) { if ("$l".Trim()) { Write-Verbose "[$Distribution] $l" } }
    return $code
}

# Runs a command in WSL with a file streamed to its stdin. Used when the distribution cannot see
# Windows drives (automount disabled in /etc/wsl.conf, or DrvFs unavailable). wsl.exe takes its
# command line literally, so every argument must be a plain token (no spaces or quotes).
function Invoke-PclWslStdin {
    param([string]$Distribution, [string[]]$Arguments, [string]$InputFile)
    foreach ($a in @($Distribution) + @($Arguments)) {
        if ($a -notmatch '^[A-Za-z0-9_./=:+-]+$') { throw "Invoke-PclWslStdin: unsupported argument '$a'" }
    }
    if ($InputFile -match '"') { throw 'Invoke-PclWslStdin: unsupported file name' }
    # cmd.exe "<" hands wsl.exe the file itself as stdin: byte-exact (a .NET stdin pipe would
    # start with a UTF-8 byte order mark on some systems).
    $wslCmd = (@('wsl.exe', '-d', $Distribution, '--exec') + @($Arguments)) -join ' '
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:SystemRoot\System32\cmd.exe"
    $psi.Arguments = '/d /s /c "' + $wslCmd + ' < "' + $InputFile + '""'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $errTask = $proc.StandardError.ReadToEndAsync()
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $proc.WaitForExit()
    foreach ($l in (($outTask.Result + "`n" + $errTask.Result) -replace [string][char]0, '') -split "`r?`n") {
        if ($l.Trim()) { Write-Verbose "[$Distribution] $l" }
    }
    return $proc.ExitCode
}

function Install-PowerCliWsl {
    <#
    .SYNOPSIS Installs the bash/zsh prompt into WSL distributions.
    .EXAMPLE Install-PowerCliWsl -Theme nord
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$Theme = (Get-PowerCliConfig).POWERCLI_THEME,
        [string[]]$Distribution = (Get-PowerCliWslDistribution)
    )
    $unix = Get-PclUnixDir
    if (-not $unix) { throw 'The PowerCLI unix payload was not found next to the module.' }
    if ($Theme -notmatch '^[A-Za-z0-9_-]+$') { throw "Invalid theme name: $Theme" }
    foreach ($d in $Distribution) {
        if (-not $PSCmdlet.ShouldProcess($d, 'Install PowerCLI prompt')) { continue }
        $script = 'command -v bash >/dev/null 2>&1 || { echo bash not found; exit 3; }; exec bash ./install.sh --yes --no-font --no-terminal --theme $1'
        $code = Invoke-PclWsl -Distribution $d -Arguments @('--cd', $unix, '--exec', 'sh', '-c', $script, 'sh', $Theme)
        if ($code -ne 0 -and $code -ne 3) {
            # The distribution may not see Windows drives: stream the files in as a tar archive.
            Write-Verbose "WSL ${d}: direct install failed (exit $code), streaming the files instead"
            $tar = Join-Path ([IO.Path]::GetTempPath()) ('powercli-wsl-' + [guid]::NewGuid().ToString('N') + '.tar')
            try {
                $parent = Split-Path -Parent $unix
                $leaf = Split-Path -Leaf $unix
                $entries = @($leaf, 'themes') + @(@('VERSION', 'fonts') | Where-Object { Test-Path -LiteralPath (Join-Path $parent $_) })
                & "$env:SystemRoot\System32\tar.exe" -cf $tar -C $parent @entries 2>&1 | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "tar.exe failed (exit $LASTEXITCODE)" }
                $stage = '/tmp/powercli-install-' + [guid]::NewGuid().ToString('N')
                $code = Invoke-PclWsl -Distribution $d -Arguments @('--exec', 'mkdir', '-p', $stage)
                if ($code -eq 0) { $code = Invoke-PclWslStdin -Distribution $d -Arguments @('tar', '-xf', '-', '-C', $stage) -InputFile $tar }
                if ($code -eq 0) { $code = Invoke-PclWsl -Distribution $d -Arguments @('--exec', 'bash', "$stage/$leaf/install.sh", '--yes', '--no-font', '--no-terminal', '--theme', $Theme) }
                [void](Invoke-PclWsl -Distribution $d -Arguments @('--exec', 'rm', '-rf', $stage))
            }
            finally { Remove-Item -LiteralPath $tar -Force -ErrorAction SilentlyContinue }
        }
        if ($code -eq 0) { Write-Host "WSL ${d}: PowerCLI installed" }
        else { Write-Warning "WSL ${d}: install failed (exit $code)" }
    }
}

function Update-PowerCliWsl {
    <# .SYNOPSIS Switches the theme inside WSL distributions that have PowerCLI. #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Theme,
        [string[]]$Distribution = (Get-PowerCliWslDistribution)
    )
    if ($Theme -notmatch '^[A-Za-z0-9_-]+$') { throw "Invalid theme name: $Theme" }
    foreach ($d in $Distribution) {
        if (-not $PSCmdlet.ShouldProcess($d, "Set theme $Theme")) { continue }
        $script = 'p=$HOME/.local/share/powercli/bin/powercli; [ -x $p ] || exit 4; exec $p theme set $1'
        $code = Invoke-PclWsl -Distribution $d -Arguments @('--exec', 'sh', '-c', $script, 'sh', $Theme)
        if ($code -eq 0) { Write-Host "WSL ${d}: theme set to $Theme" }
        elseif ($code -eq 4) { Write-Verbose "WSL ${d}: PowerCLI not installed, skipped" }
        else { Write-Warning "WSL ${d}: could not set theme (exit $code)" }
    }
}

function Uninstall-PowerCliWsl {
    <# .SYNOPSIS Removes the PowerCLI prompt from WSL distributions. #>
    [CmdletBinding(SupportsShouldProcess)]
    param([string[]]$Distribution = (Get-PowerCliWslDistribution))
    foreach ($d in $Distribution) {
        if (-not $PSCmdlet.ShouldProcess($d, 'Uninstall PowerCLI prompt')) { continue }
        $script = 'p=$HOME/.local/share/powercli/bin/powercli; [ -x $p ] || exit 0; exec $p uninstall --yes'
        [void](Invoke-PclWsl -Distribution $d -Arguments @('--exec', 'sh', '-c', $script))
    }
}

# ------------------------------------------------------------------ fonts
function Test-PowerCliFont {
    <# .SYNOPSIS True when the MesloLGS NF font is installed for this user or machine. #>
    [CmdletBinding()] param()
    if (-not $script:IsWin) { return $false }
    foreach ($key in @('HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts', 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Fonts')) {
        $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if ($props -and @($props.PSObject.Properties.Name | Where-Object { $_ -like 'MesloLGS NF*' }).Count -gt 0) { return $true }
    }
    return $false
}

function Install-PowerCliFont {
    <# .SYNOPSIS Installs the bundled MesloLGS NF font for the current user (no admin needed). #>
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$Source = (Join-Path $script:InstallRoot 'fonts'))
    if (-not $script:IsWin) { throw 'Install-PowerCliFont is for Windows; on macOS/Linux run: powercli font' }
    $fonts = @(Get-ChildItem -LiteralPath $Source -Filter '*.ttf' -ErrorAction SilentlyContinue)
    if ($fonts.Count -eq 0) { Write-Warning "No fonts found in $Source"; return }
    $dest = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $reg = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
    if (-not (Test-Path $reg)) { New-Item -Path $reg -Force | Out-Null }
    if (-not ('PowerCli.FontApi' -as [type])) {
        Add-Type -Namespace PowerCli -Name FontApi -MemberDefinition @'
[DllImport("gdi32.dll", CharSet = CharSet.Unicode)] public static extern int AddFontResourceW(string file);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr SendMessageTimeoutW(System.IntPtr hWnd, uint msg, System.IntPtr wParam, System.IntPtr lParam, uint flags, uint timeout, out System.IntPtr result);
'@ -ErrorAction SilentlyContinue
    }
    foreach ($f in $fonts) {
        $target = Join-Path $dest $f.Name
        if (-not $PSCmdlet.ShouldProcess($target, 'Install font')) { continue }
        try { Copy-Item -LiteralPath $f.FullName -Destination $target -Force -ErrorAction Stop }
        catch { Write-Verbose "Font in use, keeping existing copy: $target" }
        New-ItemProperty -Path $reg -Name ("{0} (TrueType)" -f $f.BaseName) -Value $target -PropertyType String -Force | Out-Null
        if ('PowerCli.FontApi' -as [type]) { [void][PowerCli.FontApi]::AddFontResourceW($target) }
    }
    if ('PowerCli.FontApi' -as [type]) {
        $r = [IntPtr]::Zero
        [void][PowerCli.FontApi]::SendMessageTimeoutW([IntPtr]0xffff, 0x001D, [IntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$r)
    }
    Write-Host "Installed font: $script:FontFace"
}

function Uninstall-PowerCliFont {
    [CmdletBinding(SupportsShouldProcess)] param()
    if (-not $script:IsWin) { return }
    $reg = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    $props = Get-ItemProperty -Path $reg -ErrorAction SilentlyContinue
    if (-not $props) { return }
    foreach ($name in @($props.PSObject.Properties.Name | Where-Object { $_ -like 'MesloLGS NF*' })) {
        $file = $props.$name
        if ($PSCmdlet.ShouldProcess($name, 'Remove font')) {
            Remove-ItemProperty -Path $reg -Name $name -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
        }
    }
}

# --------------------------------------------------------------- profiles
function Get-PowerCliProfilePath {
    <# .SYNOPSIS Profile scripts for Windows PowerShell 5.1 and PowerShell 7. #>
    [CmdletBinding()] param()
    if (-not $script:IsWin) { return @($PROFILE.CurrentUserCurrentHost) }
    $docs = [Environment]::GetFolderPath('MyDocuments')
    return @(
        (Join-Path $docs 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'),
        (Join-Path $docs 'PowerShell\Microsoft.PowerShell_profile.ps1')
    )
}

function Remove-PclBlock {
    param([string]$Text)
    $out = New-Object System.Collections.Generic.List[string]
    $skip = $false
    foreach ($l in ($Text -split "`r?`n")) {
        if ($l -eq $script:MarkBegin) { $skip = $true; continue }
        if ($l -eq $script:MarkEnd) { $skip = $false; continue }
        if (-not $skip) { $out.Add($l) }
    }
    return (($out -join "`r`n").TrimEnd())
}

function Install-PowerCliProfile {
    <# .SYNOPSIS Loads the PowerCLI prompt from your PowerShell profile(s). #>
    [CmdletBinding(SupportsShouldProcess)]
    param([string[]]$Path = (Get-PowerCliProfilePath))
    $psd1 = Join-Path $script:ModuleRoot 'PowerCliPrompt.psd1'
    $block = @(
        $script:MarkBegin
        '# Powerline-style prompt. Managed by PowerCLI; remove with Uninstall-PowerCliProfile.'
        ("`$__pcl = '{0}'" -f $psd1.Replace("'", "''"))
        'if (Test-Path -LiteralPath $__pcl) { Import-Module $__pcl; Enable-PowerCliPrompt }'
        'Remove-Variable __pcl -ErrorAction SilentlyContinue'
        $script:MarkEnd
    ) -join "`r`n"
    foreach ($p in $Path) {
        if (-not $PSCmdlet.ShouldProcess($p, 'Add PowerCLI prompt')) { continue }
        $existing = if (Test-Path -LiteralPath $p) { Remove-PclBlock ([IO.File]::ReadAllText($p)) } else { '' }
        $text = if ($existing) { $existing + "`r`n`r`n" + $block + "`r`n" } else { $block + "`r`n" }
        # BOM so Windows PowerShell 5.1 reads non-ASCII paths correctly.
        Write-PclTextFile -Path $p -Text $text -Bom
        Write-Host "PowerShell profile updated: $p"
    }
}

function Uninstall-PowerCliProfile {
    <# .SYNOPSIS Removes the PowerCLI block from your PowerShell profile(s). #>
    [CmdletBinding(SupportsShouldProcess)]
    param([string[]]$Path = (Get-PowerCliProfilePath))
    foreach ($p in $Path) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $raw = [IO.File]::ReadAllText($p)
        if ($raw -notmatch [regex]::Escape($script:MarkBegin)) { continue }
        if ($PSCmdlet.ShouldProcess($p, 'Remove PowerCLI prompt')) {
            $rest = Remove-PclBlock $raw
            Write-PclTextFile -Path $p -Text ($(if ($rest) { $rest + "`r`n" } else { '' })) -Bom
        }
    }
}

function Enable-PowerCliScriptExecution {
    <#
    .SYNOPSIS Lets profile scripts run (sets CurrentUser execution policy to RemoteSigned when it is Restricted).
    #>
    [CmdletBinding(SupportsShouldProcess)] param()
    if (-not $script:IsWin) { return }
    # Work out the policy a normal session gets, ignoring the Process scope: the MSI
    # runs this with -ExecutionPolicy Bypass, which would otherwise hide a Restricted default.
    $effective = 'Restricted'
    foreach ($scope in 'MachinePolicy', 'UserPolicy', 'CurrentUser', 'LocalMachine') {
        $p = [string](Get-ExecutionPolicy -Scope $scope)
        if ($p -ne 'Undefined') { $effective = $p; break }
    }
    if ($effective -notin 'Restricted', 'AllSigned') { Write-Verbose "Execution policy already allows profiles ($effective)"; return }
    if (-not $PSCmdlet.ShouldProcess('CurrentUser', 'Set execution policy RemoteSigned')) { return }
    # Set-ExecutionPolicy reports an error when a more specific scope (our Bypass) overrides it,
    # even though the CurrentUser value was saved, so check the result instead.
    Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser -Force -ErrorAction SilentlyContinue
    if ([string](Get-ExecutionPolicy -Scope CurrentUser) -eq 'RemoteSigned') {
        Write-Host 'Execution policy for CurrentUser set to RemoteSigned'
        foreach ($scope in 'MachinePolicy', 'UserPolicy') {
            if ([string](Get-ExecutionPolicy -Scope $scope) -ne 'Undefined') { Write-Warning "Group Policy ($scope) overrides this; profile scripts may still be blocked." }
        }
    }
    else { Write-Warning 'Could not change the execution policy (it may be set by Group Policy).' }
}

# ----------------------------------------------------------- theme switch
function Set-PowerCliTheme {
    <#
    .SYNOPSIS Switches the PowerCLI theme everywhere: PowerShell, Windows Terminal and WSL.
    .EXAMPLE Set-PowerCliTheme dracula
    .EXAMPLE Set-PowerCliTheme nord -SkipWsl
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ArgumentCompleter({ param($c, $p, $w) Get-PowerCliTheme | Where-Object Name -like "$w*" | ForEach-Object Name })]
        [string]$Name,
        [switch]$SkipTerminal,
        [switch]$SkipWsl
    )
    if (-not (Get-PowerCliTheme -Name $Name)) {
        throw "No such theme: $Name. Available: $((Get-PowerCliTheme).Name -join ', ')"
    }
    Set-PowerCliConfig -Key theme -Value $Name
    Write-Host "PowerShell prompt theme: $Name"
    if ($script:IsWin) {
        try { New-Item -Path 'HKCU:\Software\PowerCLI' -Force | Out-Null; Set-ItemProperty -Path 'HKCU:\Software\PowerCLI' -Name Theme -Value $Name }
        catch { Write-Verbose "registry: $_" }
        if (-not $SkipTerminal -and (Test-PowerCliWindowsTerminal)) {
            Update-PowerCliWindowsTerminal -Theme $Name
            Write-Host 'Windows Terminal updated'
        }
        if (-not $SkipWsl -and (Test-PowerCliWsl)) { Update-PowerCliWsl -Theme $Name }
    }
}

# ------------------------------------------------------------ theme picker
function Show-PowerCliThemePicker {
    <# .SYNOPSIS Opens a small window to preview and pick a theme. #>
    [CmdletBinding()] param()
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $themes = @(Get-PowerCliTheme)
    $current = (Get-PowerCliConfig).POWERCLI_THEME
    $toColor = { param($idx) $rgb = ConvertTo-PowerCliRgb -Index ([int]$idx); [System.Drawing.Color]::FromArgb($rgb[0], $rgb[1], $rgb[2]) }
    $hexColor = { param($hex) [System.Drawing.ColorTranslator]::FromHtml($hex) }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'PowerCLI Theme Picker'
    $form.Size = New-Object System.Drawing.Size(760, 430)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $list = New-Object System.Windows.Forms.ListBox
    $list.Location = New-Object System.Drawing.Point(12, 12)
    $list.Size = New-Object System.Drawing.Size(180, 330)
    foreach ($t in $themes) { [void]$list.Items.Add($t.DisplayName) }
    $form.Controls.Add($list)

    $preview = New-Object System.Windows.Forms.Panel
    $preview.Location = New-Object System.Drawing.Point(205, 12)
    $preview.Size = New-Object System.Drawing.Size(530, 120)
    $preview.BorderStyle = 'FixedSingle'
    $form.Controls.Add($preview)

    $desc = New-Object System.Windows.Forms.Label
    $desc.Location = New-Object System.Drawing.Point(205, 140)
    $desc.Size = New-Object System.Drawing.Size(530, 36)
    $form.Controls.Add($desc)

    $wslCount = @(Get-PowerCliWslDistribution).Count
    $chkTerm = New-Object System.Windows.Forms.CheckBox
    $chkTerm.Text = 'Apply colors and font to Windows Terminal (PowerShell and WSL profiles)'
    $chkTerm.Location = New-Object System.Drawing.Point(205, 185); $chkTerm.Size = New-Object System.Drawing.Size(530, 22)
    $chkTerm.Checked = Test-PowerCliWindowsTerminal
    $chkTerm.Enabled = $chkTerm.Checked
    $form.Controls.Add($chkTerm)
    $chkWsl = New-Object System.Windows.Forms.CheckBox
    $chkWsl.Text = if ($wslCount -gt 0) { "Apply to WSL ($wslCount distribution(s) found)" }
    elseif (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\wsl.exe')) { 'Apply to WSL (no Linux distribution installed yet)' }
    else { 'Apply to WSL (WSL is not installed)' }
    $chkWsl.Location = New-Object System.Drawing.Point(205, 210); $chkWsl.Size = New-Object System.Drawing.Size(530, 22)
    $chkWsl.Checked = $wslCount -gt 0
    $chkWsl.Enabled = $wslCount -gt 0
    $form.Controls.Add($chkWsl)

    $status = New-Object System.Windows.Forms.Label
    $status.Location = New-Object System.Drawing.Point(205, 245); $status.Size = New-Object System.Drawing.Size(530, 90)
    $form.Controls.Add($status)

    $apply = New-Object System.Windows.Forms.Button
    $apply.Text = 'Apply'; $apply.Location = New-Object System.Drawing.Point(560, 352); $apply.Size = New-Object System.Drawing.Size(80, 28)
    $form.Controls.Add($apply); $form.AcceptButton = $apply
    $close = New-Object System.Windows.Forms.Button
    $close.Text = 'Close'; $close.Location = New-Object System.Drawing.Point(655, 352); $close.Size = New-Object System.Drawing.Size(80, 28)
    $close.Add_Click({ $form.Close() })
    $form.Controls.Add($close); $form.CancelButton = $close

    $fontName = if (Test-PowerCliFont) { $script:FontFace } else { 'Consolas' }
    $preview.Add_Paint({
            param($s, $e)
            $i = $list.SelectedIndex
            if ($i -lt 0) { return }
            $c = $themes[$i].Colors
            $gfx = $e.Graphics
            $gfx.SmoothingMode = 'AntiAlias'
            $gfx.Clear((& $hexColor $c['TERM_BACKGROUND']))
            $font = New-Object System.Drawing.Font($fontName, 11)
            $segs = @(
                @('you', 'USER_BG', 'USER_FG'), @('pc', 'HOST_BG', 'HOST_FG'), @('~', 'HOME_BG', 'HOME_FG'),
                @('project', 'PATH_BG', 'CWD_FG'), @('main', 'GIT_DIRTY_BG', 'GIT_DIRTY_FG'),
                @('1^', 'GIT_AHEAD_BG', 'GIT_AHEAD_FG'), @('2+', 'GIT_STAGED_BG', 'GIT_STAGED_FG'),
                @('1*', 'GIT_NOTSTAGED_BG', 'GIT_NOTSTAGED_FG'), @('>', 'CMD_PASSED_BG', 'CMD_PASSED_FG'))
            $x = 10; $y = 20; $h = 26
            for ($k = 0; $k -lt $segs.Count; $k++) {
                $seg = $segs[$k]
                $w = [int]$gfx.MeasureString($seg[0], $font).Width + 12
                $bg = & $toColor $c[$seg[1]]
                $gfx.FillRectangle((New-Object System.Drawing.SolidBrush($bg)), $x, $y, $w, $h)
                $gfx.DrawString($seg[0], $font, (New-Object System.Drawing.SolidBrush((& $toColor $c[$seg[2]]))), $x + 6, $y + 4)
                $x += $w
                $nextBg = if ($k + 1 -lt $segs.Count) { & $toColor $c[$segs[$k + 1][1]] } else { & $hexColor $c['TERM_BACKGROUND'] }
                $gfx.FillRectangle((New-Object System.Drawing.SolidBrush($nextBg)), $x, $y, 12, $h)
                $pts = [System.Drawing.Point[]]@((New-Object System.Drawing.Point($x, $y)), (New-Object System.Drawing.Point(($x + 12), ($y + $h / 2))), (New-Object System.Drawing.Point($x, ($y + $h))))
                $gfx.FillPolygon((New-Object System.Drawing.SolidBrush($bg)), $pts)
                $x += 12
            }
            $fgc = & $hexColor $c['TERM_FOREGROUND']
            $gfx.DrawString('git status   # output in the theme''s terminal colors', $font, (New-Object System.Drawing.SolidBrush($fgc)), 10, 64)
            $ansi = 'TERM_RED', 'TERM_GREEN', 'TERM_YELLOW', 'TERM_BLUE', 'TERM_PURPLE', 'TERM_CYAN'
            for ($k = 0; $k -lt $ansi.Count; $k++) {
                $gfx.FillRectangle((New-Object System.Drawing.SolidBrush((& $hexColor $c[$ansi[$k]]))), 10 + $k * 30, 92, 24, 14)
            }
        })
    $list.Add_SelectedIndexChanged({
            $desc.Text = $themes[$list.SelectedIndex].Description
            $preview.Invalidate()
        })
    $apply.Add_Click({
            $i = $list.SelectedIndex
            if ($i -lt 0) { return }
            $name = $themes[$i].Name
            $form.Cursor = 'WaitCursor'
            try {
                Set-PowerCliTheme -Name $name -SkipTerminal:(-not $chkTerm.Checked) -SkipWsl:(-not $chkWsl.Checked) 6>&1 | Out-Null
                $status.Text = "Theme '$($themes[$i].DisplayName)' applied.`nOpen a new terminal tab to see it."
            }
            catch { $status.Text = "Error: $_" }
            finally { $form.Cursor = 'Default' }
        })

    $idx = [array]::IndexOf(@($themes | ForEach-Object Name), $current)
    $list.SelectedIndex = [math]::Max(0, $idx)
    [void]$form.ShowDialog()
}

Initialize-PowerCliState

Export-ModuleMember -Function @(
    'Enable-PowerCliPrompt', 'Disable-PowerCliPrompt', 'Get-PowerCliPromptText', 'Get-PowerCliPreviewText',
    'Get-PowerCliConfig', 'Set-PowerCliConfig', 'Get-PowerCliTheme', 'Set-PowerCliTheme', 'Show-PowerCliThemes',
    'Show-PowerCliThemePicker', 'ConvertTo-PowerCliRgb', 'Get-PowerCliGitStatus',
    'Get-PowerCliTerminalSettingsPath', 'Test-PowerCliWindowsTerminal', 'Get-PowerCliTerminalScheme', 'Update-PowerCliWindowsTerminal', 'Remove-PowerCliWindowsTerminal',
    'Get-PowerCliWslDistribution', 'Test-PowerCliWsl', 'Install-PowerCliWsl', 'Update-PowerCliWsl', 'Uninstall-PowerCliWsl',
    'Test-PowerCliFont', 'Install-PowerCliFont', 'Uninstall-PowerCliFont',
    'Get-PowerCliProfilePath', 'Install-PowerCliProfile', 'Uninstall-PowerCliProfile', 'Enable-PowerCliScriptExecution'
)
