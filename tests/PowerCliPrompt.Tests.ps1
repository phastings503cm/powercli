# Pester 5 tests for the PowerCliPrompt module. Run: Invoke-Pester ./tests
BeforeAll {
    $script:Repo = Split-Path -Parent $PSScriptRoot
    $script:Tmp = Join-Path ([IO.Path]::GetTempPath()) ("powercli-test-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:Tmp | Out-Null
    $env:POWERCLI_CONFIG = Join-Path $script:Tmp 'config'
    Import-Module (Join-Path $script:Repo 'src/powershell/PowerCliPrompt/PowerCliPrompt.psd1') -Force
    function Strip([string]$s) { ($s -replace "$([char]27)\[[0-9;]*m", '') }
}

AfterAll {
    Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:POWERCLI_CONFIG -ErrorAction SilentlyContinue
}

Describe 'Themes' {
    It 'finds all bundled themes' {
        $names = (Get-PowerCliTheme).Name
        $names | Should -Contain 'classic'
        $names | Should -Contain 'dracula'
        $names.Count | Should -BeGreaterOrEqual 5
    }
    It 'every theme defines every key classic defines' {
        $keys = (Get-PowerCliTheme classic).Colors.Keys
        foreach ($t in Get-PowerCliTheme) {
            foreach ($k in $keys) { $t.Colors.ContainsKey($k) | Should -BeTrue -Because "$($t.Name) needs $k" }
        }
    }
    It 'every theme is listed in the MSI theme combo box' {
        $wxs = Get-Content (Join-Path $script:Repo 'packaging/windows/PowerCLI.wxs') -Raw
        foreach ($t in Get-PowerCliTheme) { $wxs | Should -Match ('ListItem Value="{0}"' -f $t.Name) }
    }
    It 'exports every PowerCli command the Windows scripts call' {
        $exported = (Get-Module PowerCliPrompt).ExportedFunctions.Keys
        foreach ($f in Get-ChildItem (Join-Path $script:Repo 'src/windows/*.ps1')) {
            $text = Get-Content -LiteralPath $f.FullName -Raw
            foreach ($m in [regex]::Matches($text, '\b[A-Z][a-z]+-PowerCli[A-Za-z]+\b')) {
                $exported | Should -Contain $m.Value -Because "$($f.Name) calls it"
            }
        }
    }
    It 'maps xterm-256 indices to RGB' {
        (ConvertTo-PowerCliRgb 16) -join ',' | Should -Be '0,0,0'
        (ConvertTo-PowerCliRgb 231) -join ',' | Should -Be '255,255,255'
        (ConvertTo-PowerCliRgb 31) -join ',' | Should -Be '0,135,175'
        (ConvertTo-PowerCliRgb 244) -join ',' | Should -Be '128,128,128'
    }
    It 'builds a Windows Terminal scheme' {
        $s = Get-PowerCliTerminalScheme -Theme (Get-PowerCliTheme nord)
        $s.name | Should -Be 'PowerCLI Nord'
        $s.background | Should -Be '#2E3440'
        $s.brightWhite | Should -Match '^#[0-9A-F]{6}$'
    }
}

Describe 'Config' {
    It 'sets and reads values' {
        Set-PowerCliConfig theme gruvbox
        (Get-PowerCliConfig).POWERCLI_THEME | Should -Be 'gruvbox'
        Set-PowerCliConfig glyphs ascii
        (Get-PowerCliConfig).POWERCLI_GLYPHS | Should -Be 'ascii'
        Set-PowerCliConfig glyphs powerline
        Set-PowerCliConfig theme classic
    }
    It 'reads the bash-style quoting the powercli CLI writes' {
        Set-Content -LiteralPath $env:POWERCLI_CONFIG -Value "POWERCLI_SEGMENTS='cwd git root'`nPOWERCLI_THEME='nord'"
        $c = Get-PowerCliConfig
        $c.POWERCLI_SEGMENTS | Should -Be 'cwd git root'
        $c.POWERCLI_THEME | Should -Be 'nord'
        Remove-Item -LiteralPath $env:POWERCLI_CONFIG
    }
    It 'rejects unknown themes' {
        { Set-PowerCliConfig theme no-such-theme } | Should -Throw
    }
}

Describe 'Prompt' {
    BeforeAll {
        $script:GitRepo = Join-Path $script:Tmp 'repo'
        git init -q $script:GitRepo 2>$null
        git -C $script:GitRepo config user.email t@example.com
        git -C $script:GitRepo config user.name T
        git -C $script:GitRepo checkout -q -b main 2>$null
        Set-Content -LiteralPath (Join-Path $script:GitRepo 'a.txt') -Value 'one'
        git -C $script:GitRepo add a.txt
        git -C $script:GitRepo commit -qm init
    }
    It 'shows the branch of a clean repository' {
        $p = Strip (Get-PowerCliPromptText -Path $script:GitRepo)
        $p | Should -Match 'main'
    }
    It 'counts modified and untracked files' {
        Add-Content -LiteralPath (Join-Path $script:GitRepo 'a.txt') -Value 'two'
        Set-Content -LiteralPath (Join-Path $script:GitRepo 'b.txt') -Value 'new'
        $s = Get-PowerCliGitStatus -Path $script:GitRepo
        $s.NotStaged | Should -Be 1
        $s.Untracked | Should -Be 1
        git -C $script:GitRepo add a.txt
        (Get-PowerCliGitStatus -Path $script:GitRepo).Staged | Should -Be 1
    }
    It 'returns null outside a repository' {
        $outside = Join-Path $script:Tmp 'plain'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        Get-PowerCliGitStatus -Path $outside | Should -BeNullOrEmpty
    }
    It 'shows the exit code after a failure' {
        $p = Strip (Get-PowerCliPromptText -Path $script:Tmp -LastSuccess $false -LastExitCode 7)
        $p | Should -Match '7'
    }
    It 'uses powerline separators' {
        Get-PowerCliPromptText -Path $script:Tmp | Should -Match ([string][char]0xE0B0)
    }
    It 'renders previews for every theme' {
        foreach ($t in Get-PowerCliTheme) { Strip (Get-PowerCliPreviewText -Theme $t.Name) | Should -Match 'project' }
    }
    It 'works in a fresh session where $LASTEXITCODE does not exist yet' {
        $exe = (Get-Process -Id $PID).Path
        $psd1 = Join-Path $script:Repo 'src/powershell/PowerCliPrompt/PowerCliPrompt.psd1'
        $cmd = "Import-Module '$psd1'; Enable-PowerCliPrompt; if ((prompt) -match [char]0xE0B0) { exit 0 } else { exit 1 }"
        & $exe -NoProfile -NonInteractive -Command $cmd
        $LASTEXITCODE | Should -Be 0
    }
    It 'installs a global prompt function' {
        Enable-PowerCliPrompt
        (Get-Command prompt).ScriptBlock.ToString() | Should -Match 'Get-PowerCliPromptText'
        Disable-PowerCliPrompt
    }
}

Describe 'Windows Terminal settings' {
    BeforeEach {
        $script:Settings = Join-Path $script:Tmp 'settings.json'
        @'
// Windows Terminal settings with comments and trailing commas
{
    "$schema": "https://aka.ms/terminal-profiles-schema",
    "defaultProfile": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
    /* block comment */
    "profiles": {
        "defaults": {},
        "list": [
            { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell", "commandline": "powershell.exe", },
            { "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}", "name": "Command Prompt", "commandline": "cmd.exe" },
            { "guid": "{2c4de342-38b7-51cf-b940-2309a097f518}", "name": "Ubuntu", "source": "Windows.Terminal.Wsl", "font": { "size": 11 } },
            { "name": "url // not a comment", "commandline": "cmd.exe /k echo http://example.com" }
        ]
    },
    "schemes": [ { "name": "Mine", "background": "#000000" } ],
    "actions": []
}
'@ | Set-Content -LiteralPath $script:Settings
    }
    It 'applies scheme and font to PowerShell and WSL profiles only' {
        Update-PowerCliWindowsTerminal -Theme dracula -SettingsPath $script:Settings -SkipFragment
        $s = Get-Content -LiteralPath $script:Settings -Raw | ConvertFrom-Json
        ($s.schemes | Where-Object name -eq 'PowerCLI Dracula') | Should -Not -BeNullOrEmpty
        ($s.schemes | Where-Object name -eq 'Mine') | Should -Not -BeNullOrEmpty
        $byName = @{}; foreach ($p in $s.profiles.list) { $byName[$p.name] = $p }
        $byName['Windows PowerShell'].colorScheme | Should -Be 'PowerCLI Dracula'
        $byName['Ubuntu'].colorScheme | Should -Be 'PowerCLI Dracula'
        $byName['Ubuntu'].font.face | Should -Be 'MesloLGS NF'
        $byName['Ubuntu'].font.size | Should -Be 11
        $byName['Command Prompt'].PSObject.Properties['colorScheme'] | Should -BeNullOrEmpty
        $byName['url // not a comment'] | Should -Not -BeNullOrEmpty
        Test-Path "$($script:Settings).powercli.bak" | Should -BeTrue
    }
    It 'replaces the scheme when the theme changes' {
        Update-PowerCliWindowsTerminal -Theme dracula -SettingsPath $script:Settings -SkipFragment
        Update-PowerCliWindowsTerminal -Theme nord -SettingsPath $script:Settings -SkipFragment
        $s = Get-Content -LiteralPath $script:Settings -Raw | ConvertFrom-Json
        @($s.schemes | Where-Object name -eq 'PowerCLI Nord').Count | Should -Be 1
        ($s.profiles.list | Where-Object name -eq 'Ubuntu').colorScheme | Should -Be 'PowerCLI Nord'
    }
    It 'removes its changes' {
        Update-PowerCliWindowsTerminal -Theme nord -SettingsPath $script:Settings -SkipFragment
        Remove-PowerCliWindowsTerminal -SettingsPath $script:Settings
        $s = Get-Content -LiteralPath $script:Settings -Raw | ConvertFrom-Json
        @($s.schemes | Where-Object { $_.name -like 'PowerCLI *' }).Count | Should -Be 0
        $u = $s.profiles.list | Where-Object name -eq 'Ubuntu'
        $u.PSObject.Properties['colorScheme'] | Should -BeNullOrEmpty
        $u.font.size | Should -Be 11
        $u.font.PSObject.Properties['face'] | Should -BeNullOrEmpty
    }
    It 'computes the same profile GUIDs Windows Terminal generates' {
        InModuleScope PowerCliPrompt {
            Get-PclTerminalProfileGuid 'Ubuntu' | Should -Be '{2c4de342-38b7-51cf-b940-2309a097f518}'
            Get-PclTerminalProfileGuid 'Windows PowerShell' | Should -Be '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}'
        }
    }
    It 'adds a profile for a WSL distribution Terminal has none for, without duplicating existing ones' {
        Mock -ModuleName PowerCliPrompt Get-PowerCliWslDistribution { @('Ubuntu', 'Ubuntu-24.04') }
        Update-PowerCliWindowsTerminal -Theme nord -SettingsPath $script:Settings -SkipFragment
        Update-PowerCliWindowsTerminal -Theme nord -SettingsPath $script:Settings -SkipFragment
        $s = Get-Content -LiteralPath $script:Settings -Raw | ConvertFrom-Json
        @($s.profiles.list | Where-Object name -eq 'Ubuntu').Count | Should -Be 1
        $n = @($s.profiles.list | Where-Object name -eq 'Ubuntu-24.04')
        $n.Count | Should -Be 1
        $n[0].commandline | Should -Be 'wsl.exe -d Ubuntu-24.04'
        $n[0].guid | Should -Match '^\{[0-9a-f-]{36}\}$'
        $n[0].colorScheme | Should -Be 'PowerCLI Nord'
    }
    AfterEach { Remove-Item "$($script:Settings).powercli.bak" -ErrorAction SilentlyContinue }
}

Describe 'Profile integration' {
    It 'adds the block once and removes it cleanly' {
        $p = Join-Path $script:Tmp 'profile.ps1'
        Set-Content -LiteralPath $p -Value '# my stuff'
        Install-PowerCliProfile -Path $p 6>$null
        Install-PowerCliProfile -Path $p 6>$null
        $text = Get-Content -LiteralPath $p -Raw
        ([regex]::Matches($text, '>>> powercli >>>')).Count | Should -Be 1
        $text | Should -Match '# my stuff'
        Uninstall-PowerCliProfile -Path $p
        $text = Get-Content -LiteralPath $p -Raw
        $text | Should -Not -Match 'powercli'
        $text | Should -Match '# my stuff'
    }
}
