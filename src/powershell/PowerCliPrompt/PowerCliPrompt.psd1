@{
    RootModule           = 'PowerCliPrompt.psm1'
    ModuleVersion        = '1.0.0'
    GUID                 = '4c0d7c39-1d6e-4a9b-9f0e-6f5a2b8e7c11'
    Author               = 'PowerCLI contributors'
    CompanyName          = 'PowerCLI'
    Copyright            = '(c) PowerCLI contributors. MIT License.'
    Description          = 'Powerline-style prompt with git status for PowerShell, with Windows Terminal and WSL theming.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport    = @(
        'Enable-PowerCliPrompt', 'Disable-PowerCliPrompt', 'Get-PowerCliPromptText', 'Get-PowerCliPreviewText',
        'Get-PowerCliConfig', 'Set-PowerCliConfig', 'Get-PowerCliTheme', 'Set-PowerCliTheme', 'Show-PowerCliThemes',
        'Show-PowerCliThemePicker', 'ConvertTo-PowerCliRgb', 'Get-PowerCliGitStatus',
        'Get-PowerCliTerminalSettingsPath', 'Test-PowerCliWindowsTerminal', 'Get-PowerCliTerminalScheme', 'Update-PowerCliWindowsTerminal', 'Remove-PowerCliWindowsTerminal',
        'Get-PowerCliWslDistribution', 'Test-PowerCliWsl', 'Install-PowerCliWsl', 'Update-PowerCliWsl', 'Uninstall-PowerCliWsl',
        'Test-PowerCliFont', 'Install-PowerCliFont', 'Uninstall-PowerCliFont',
        'Get-PowerCliProfilePath', 'Install-PowerCliProfile', 'Uninstall-PowerCliProfile', 'Enable-PowerCliScriptExecution'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('prompt', 'powerline', 'git', 'theme', 'WindowsTerminal', 'WSL')
            LicenseUri = 'https://opensource.org/licenses/MIT'
        }
    }
}
