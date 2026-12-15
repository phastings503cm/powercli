#Requires -Version 5.1
<#
.SYNOPSIS
    End-to-end Windows test (CI): drives the MSI wizard like a user with UI Automation,
    then checks PowerShell, Windows Terminal and WSL, then uses the Theme Picker window.
.PARAMETER Msi           path to the MSI
.PARAMETER Distribution  WSL distribution that must receive the prompt; leave empty on a machine
                         without WSL to check that the installer detects that and disables the option
.PARAMETER Shots         folder for screenshots
.PARAMETER Terminal      path to a real (unpackaged) WindowsTerminal.exe; it is started once so it
                         writes its own settings.json, which the installer must then update
#>
param(
    [Parameter(Mandatory)][string]$Msi,
    [string]$Distribution = '',
    [string]$Terminal,
    [string]$Shots = (Join-Path (Get-Location) 'screenshots')
)
$ErrorActionPreference = 'Stop'
$HasWsl = [bool]$Distribution
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
# Windows Installer dialogs expose plain Win32 controls (no UIA patterns), so they are
# driven with the same window messages a mouse/keyboard would generate.
Add-Type -Namespace PclE2E -Name W32 -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
[DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageW")] public static extern IntPtr SendMessageStr(IntPtr h, uint m, IntPtr w, string l);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
[DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
'@
$BM_GETCHECK = 0x00F0; $BM_CLICK = 0x00F5
$CB_GETCURSEL = 0x0147; $CB_SETCURSEL = 0x014E; $CB_FINDSTRINGEXACT = 0x0158; $CB_GETLBTEXT = 0x0148
$WM_COMMAND = 0x0111; $CBN_SELCHANGE = 1; $LB_SETCURSEL = 0x0186
function Get-Hwnd($el) { [IntPtr]$el.Current.NativeWindowHandle }
$A = [System.Windows.Automation.AutomationElement]
$Tree = [System.Windows.Automation.TreeScope]
New-Item -ItemType Directory -Force -Path $Shots | Out-Null
$script:checks = 0

function Assert($cond, [string]$what) {
    if (-not $cond) { throw "ASSERTION FAILED: $what" }
    $script:checks++
    Write-Host "  ok - $what"
}

function Save-Shot([string]$name, $el) {
    $file = Join-Path $Shots "$name.png"
    $hwnd = if ($el) { [IntPtr]$el.Current.NativeWindowHandle } else { [IntPtr]::Zero }
    if ($hwnd -ne [IntPtr]::Zero) {
        # Render the window itself (works even when another window, e.g. a first-run screen, covers it).
        $r = New-Object PclE2E.W32+RECT
        if ([PclE2E.W32]::GetWindowRect($hwnd, [ref]$r)) {
            $w = [Math]::Max(1, $r.Right - $r.Left); $h = [Math]::Max(1, $r.Bottom - $r.Top)
            $bmp = New-Object System.Drawing.Bitmap $w, $h
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $hdc = $g.GetHdc()
            $ok = [PclE2E.W32]::PrintWindow($hwnd, $hdc, 2)   # PW_RENDERFULLCONTENT
            $g.ReleaseHdc($hdc)
            if ($ok) { $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png) }
            $g.Dispose(); $bmp.Dispose()
            if ($ok) { return }
        }
    }
    $rect = if ($el) { $el.Current.BoundingRectangle } else { [System.Windows.Forms.Screen]::PrimaryScreen.Bounds }
    $w = [int][math]::Max(1, $rect.Width); $h = [int][math]::Max(1, $rect.Height)
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen([int]$rect.X, [int]$rect.Y, 0, 0, $bmp.Size)
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}

function Wait-Until([scriptblock]$probe, [int]$seconds, [string]$what) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        $r = & $probe
        if ($r) { return $r }
        Start-Sleep -Milliseconds 400
    }
    Save-Shot ("timeout-" + ($what -replace '[^A-Za-z0-9]+', '-')) $null
    throw "Timed out waiting for: $what"
}

function Get-Window([string]$title, [int]$seconds = 60) {
    Wait-Until {
        $A::RootElement.FindAll($Tree::Children, [System.Windows.Automation.Condition]::TrueCondition) |
            Where-Object { $_.Current.Name -eq $title } | Select-Object -First 1
    } $seconds "window '$title'"
}

function Show-Tree($root) {
    Write-Host '    --- UI Automation tree ---'
    foreach ($e in $root.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
        $c = $e.Current
        $pats = ($e.GetSupportedPatterns() | ForEach-Object { $_.ProgrammaticName -replace 'PatternIdentifiers.Pattern', '' }) -join ','
        Write-Host ("    {0,-22} class={1,-12} name='{2}' enabled={3} patterns={4}" -f $c.ControlType.ProgrammaticName, $c.ClassName, $c.Name, $c.IsEnabled, $pats)
    }
}

function Find-In($root, [string]$namePattern, [int]$seconds = 30, $Type = $null) {
    try { Find-InCore $root $namePattern $seconds $Type }
    catch { Show-Tree $root; throw }
}

function Find-InCore($root, [string]$namePattern, [int]$seconds, $Type) {
    Wait-Until {
        $root.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
            Where-Object {
                ($_.Current.Name -replace '&', '') -like $namePattern -and (
                    $null -eq $Type -or
                    ($Type -is [string] -and ($_.Current.ClassName -match $Type -or $_.Current.ControlType.ProgrammaticName -match $Type)) -or
                    ($Type -isnot [string] -and $_.Current.ControlType -eq $Type))
            } |
            Select-Object -First 1
    } $seconds "control '$namePattern'"
}

function Get-Pattern($el, $pattern) {
    $out = $null
    if ($el.TryGetCurrentPattern($pattern, [ref]$out)) { return $out }
    return $null
}

# Activate a control: UIA Invoke when supported, else focus + Space (what a keyboard user does).
function Push-Control($el) {
    $inv = Get-Pattern $el ([System.Windows.Automation.InvokePattern]::Pattern)
    if ($inv) { $inv.Invoke(); return }
    [void][PclE2E.W32]::PostMessage((Get-Hwnd $el), $BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero)
}

function Invoke-Button($root, [string]$name) {
    $b = Find-In $root $name 30 'Button'
    Wait-Until { $b.Current.IsEnabled } 30 "button '$name' enabled" | Out-Null
    Push-Control $b
}

function Find-Check($root, [string]$name, [int]$seconds = 30) {
    Find-In $root $name $seconds 'Button'
}

function Get-Toggle($el) {
    $t = Get-Pattern $el ([System.Windows.Automation.TogglePattern]::Pattern)
    if ($t) { return ($t.Current.ToggleState -eq 'On') }
    return ([int][PclE2E.W32]::SendMessage((Get-Hwnd $el), $BM_GETCHECK, [IntPtr]::Zero, [IntPtr]::Zero) -eq 1)
}

function Set-Toggle($el, [bool]$on) {
    if ((Get-Toggle $el) -eq $on) { return }
    $t = Get-Pattern $el ([System.Windows.Automation.TogglePattern]::Pattern)
    if ($t) { $t.Toggle() } else { Push-Control $el }
    Wait-Until { (Get-Toggle $el) -eq $on } 10 "checkbox '$($el.Current.Name)' = $on" | Out-Null
}

# The setup wizard's windows all share the title "PowerCLI Setup"; wait for a page by a control on it.
# Clicks a button in whichever "PowerCLI Setup" window currently has it (Windows Installer
# can replace the dialog window between finding a page and clicking).
function Invoke-SetupButton([string]$name, [int]$seconds = 60) {
    $b = Wait-Until {
        foreach ($x in @($A::RootElement.FindAll($Tree::Children, [System.Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.Name -eq 'PowerCLI Setup' })) {
            $hit = $x.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
                Where-Object { ($_.Current.Name -replace '&', '') -eq $name -and ($_.Current.ClassName -eq 'Button') -and $_.Current.IsEnabled } | Select-Object -First 1
            if ($hit) { return $hit }
        }
        $null
    } $seconds "setup button '$name'"
    Push-Control $b
}

function Wait-Page([string]$marker, [int]$seconds = 60) {
    Wait-Until {
        $w = $A::RootElement.FindAll($Tree::Children, [System.Windows.Automation.Condition]::TrueCondition) |
            Where-Object { $_.Current.Name -eq 'PowerCLI Setup' }
        foreach ($x in @($w)) {
            $hit = $x.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
                Where-Object { ($_.Current.Name -replace '&', '') -like $marker } | Select-Object -First 1
            if ($hit) { return $x }
        }
        $null
    } $seconds "setup page with '$marker'"
}

function Read-Json([string]$path) {
    # settings.json is JSONC: Windows Terminal writes whole-line // comments, which PS 5.1 cannot parse.
    ((Get-Content -LiteralPath $path) | Where-Object { $_ -notmatch '^\s*//' }) -join "`n" | ConvertFrom-Json
}

# Run a bash snippet in the distribution. The snippet goes through a file because
# Windows PowerShell 5.1 strips double quotes from native command arguments.
function Invoke-Wsl([string]$script) {
    # The script goes in on stdin (cmd.exe "<", byte-exact), so this works even when the
    # distribution cannot see Windows drives.
    $f = Join-Path $env:TEMP 'pcl-e2e-run.sh'
    [IO.File]::WriteAllText($f, ($script -replace "`r", '') + "`n", (New-Object System.Text.UTF8Encoding($false)))
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:SystemRoot\System32\cmd.exe"
    $psi.Arguments = '/d /s /c "wsl.exe -d ' + $Distribution + ' --exec bash -s < "' + $f + '""'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $p.WaitForExit()
    $res = ($outTask.Result.TrimEnd("`r", "`n")).Replace([string][char]0, '')
    if (-not $res) {
        Write-Host "    [Invoke-Wsl] exit=$($p.ExitCode) stdout=<$($outTask.Result)> stderr=<$(($errTask.Result).Replace([string][char]0, ''))>"
    }
    return $res
}

# ------------------------------------------------------------------ setup
$wtDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal'
$wtSettings = Join-Path $wtDir 'settings.json'
if ($Terminal) {
    Write-Host 'Precondition: real Windows Terminal'
    Assert (Test-Path -LiteralPath $Terminal) "WindowsTerminal.exe present ($Terminal)"
    Remove-Item -LiteralPath $wtDir -Recurse -Force -ErrorAction SilentlyContinue
    $wtProc = Start-Process -FilePath $Terminal -PassThru
    # First start: Terminal writes settings.json with its generated profiles (PowerShell, WSL, ...).
    Wait-Until { Test-Path -LiteralPath $wtSettings } 90 'Windows Terminal to write settings.json' | Out-Null
    Start-Sleep -Seconds 5
    foreach ($f in @(Get-ChildItem "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal*\LocalState\settings.json", $wtSettings -ErrorAction SilentlyContinue)) {
        $names = ((Read-Json "$f").profiles.list | ForEach-Object { "$($_.name) [$($_.source)]" }) -join '; '
        Write-Host "    $f -> $names"
    }
    Save-Shot '0-windows-terminal-before' $null
    Stop-Process -Id $wtProc.Id -Force -ErrorAction SilentlyContinue   # only the Terminal we started
    Start-Sleep -Seconds 2
    Write-Host '    WSL registrations seen by Windows Terminal generators:'
    Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue | ForEach-Object {
        $k = Get-ItemProperty $_.PSPath
        Write-Host "      $($_.PSChildName) name=$($k.DistributionName) state=$($k.State) version=$($k.Version) modern=$($k.Modern) flags=$($k.Flags)"
    }
    Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Windows Terminal\Fragments" -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "      fragment: $($_.FullName)" }
    Copy-Item -LiteralPath $wtSettings (Join-Path $Shots 'settings-before.json')
    Assert $true "Windows Terminal $((Get-Item $Terminal).VersionInfo.ProductVersion) wrote its own settings.json"
} else {
New-Item -ItemType Directory -Force -Path $wtDir | Out-Null
# A settings.json like the one Windows Terminal writes on first start.
@"
{
    "`$help": "https://aka.ms/terminal-documentation",
    "`$schema": "https://aka.ms/terminal-profiles-schema",
    "actions": [ { "command": { "action": "copy", "singleLine": false }, "id": "User.copy.644BA8F2", "keys": "ctrl+c" } ],
    "copyFormatting": "none",
    "copyOnSelect": false,
    "defaultProfile": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
    "profiles":
    {
        "defaults": {},
        "list":
        [
            { "commandline": "%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe", "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "hidden": false, "name": "Windows PowerShell" },
            { "commandline": "%SystemRoot%\\System32\\cmd.exe", "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}", "hidden": false, "name": "Command Prompt" },
            { "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}", "hidden": false, "name": "PowerShell", "source": "Windows.Terminal.PowershellCore" },
            { "guid": "{1e5a4c0d-6f2b-5b0e-9d43-6b8c2d1f0a11}", "hidden": false, "name": "$Distribution", "source": "Windows.Terminal.Wsl" }
        ]
    },
    // comment written by a user
    "schemes": [],
    "themes": []
}
"@ | Set-Content -LiteralPath $wtSettings -Encoding UTF8

}

$os = Get-CimInstance Win32_OperatingSystem
Write-Host "Machine: $($os.Caption) $($os.Version) ($env:PROCESSOR_ARCHITECTURE)"
$lxss = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue
if ($HasWsl) {
    Write-Host 'Precondition: WSL is installed with a distribution'
    Assert ($null -ne $lxss -and $lxss.PSObject.Properties['DefaultDistribution']) 'HKCU Lxss has a DefaultDistribution (what the MSI looks for)'
    Assert ((Invoke-Wsl 'echo hello') -match 'hello') "wsl.exe runs commands in $Distribution"
} else {
    Write-Host 'Precondition: no WSL distribution on this machine'
    Assert ($null -eq $lxss -or -not $lxss.PSObject.Properties['DefaultDistribution']) 'no WSL distribution registered'
}

# ------------------------------------------------------- the MSI wizard
Write-Host 'Running the installer UI'
$log = Join-Path $Shots 'msi-install.log'
$proc = Start-Process msiexec.exe -PassThru -ArgumentList '/i', "`"$Msi`"", '/l*v', "`"$log`""

$page = Wait-Page '*Next*' 120
Save-Shot '1-welcome' $page
Invoke-SetupButton 'Next'

$page = Wait-Page '*accept the terms*'
Save-Shot '2-license' $page
Set-Toggle (Find-Check $page '*accept the terms*') $true
Invoke-SetupButton 'Next'

$page = Wait-Page '*Choose a theme and integrations*'
Write-Host 'Options page'
$chkPwsh = Find-Check $page 'PowerShell prompt*'
$chkPolicy = Find-Check $page 'Allow profile scripts*'
$chkWt = Find-Check $page 'Windows Terminal:*'
$chkFont = Find-Check $page 'Install the MesloLGS NF*'
$chkWsl = Find-Check $page 'WSL: install the bash/zsh*'
Assert (Get-Toggle $chkPwsh) 'PowerShell checkbox is ticked by default'
Assert (Get-Toggle $chkPolicy) 'execution policy checkbox is ticked by default'
Assert (Get-Toggle $chkWt) 'Windows Terminal checkbox is ticked by default'
Assert (Get-Toggle $chkFont) 'font checkbox is ticked by default'
if ($HasWsl) {
    Assert ($chkWsl.Current.IsEnabled) 'WSL checkbox is enabled because WSL was detected'
    Assert (Get-Toggle $chkWsl) 'WSL checkbox is ticked because WSL was detected'
    Assert ($null -ne (Find-In $page 'WSL detected*' 5)) "'WSL detected' message is shown"
} else {
    Assert (-not $chkWsl.Current.IsEnabled) 'WSL checkbox is disabled because no WSL distribution was found'
    Assert (-not (Get-Toggle $chkWsl)) 'WSL checkbox is unticked because no WSL distribution was found'
    $note = $page.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
        Where-Object { ($_.Current.Name -like 'WSL is not installed*' -or $_.Current.Name -like 'WSL is installed but has no Linux distribution*') -and -not $_.Current.IsOffscreen } | Select-Object -First 1
    Assert ($null -ne $note) "installer explains why: '$(if ($note) { $note.Current.Name.Substring(0, [Math]::Min(60, $note.Current.Name.Length)) })...'"
    Assert ($null -eq ($page.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.Name -like 'WSL detected*' -and -not $_.Current.IsOffscreen } | Select-Object -First 1)) "'WSL detected' message is hidden"
}
if ($Terminal) {
    $miss = $page.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
        Where-Object { $_.Current.Name -like 'Windows Terminal was not found*' -and -not $_.Current.IsOffscreen } | Select-Object -First 1
    Assert ($null -eq $miss) "installer detected Windows Terminal (no 'not found' note)"
}
# Pick Nord from the theme drop-down: select it and send CBN_SELCHANGE, as a mouse pick does.
$comboBox = $page.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
    Where-Object { $_.Current.ClassName -eq 'ComboBox' -or $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::ComboBox } | Select-Object -First 1
Assert ($null -ne $comboBox) 'theme drop-down exists'
$h = Get-Hwnd $comboBox
$idx = [int][PclE2E.W32]::SendMessageStr($h, $CB_FINDSTRINGEXACT, [IntPtr](-1), 'Nord')
Assert ($idx -ge 0) "drop-down lists the Nord theme (index $idx)"
[void][PclE2E.W32]::SendMessage($h, $CB_SETCURSEL, [IntPtr]$idx, [IntPtr]::Zero)
$id = [PclE2E.W32]::GetDlgCtrlID($h)
[void][PclE2E.W32]::SendMessage([PclE2E.W32]::GetParent($h), $WM_COMMAND, [IntPtr](($CBN_SELCHANGE -shl 16) -bor $id), $h)
Start-Sleep -Milliseconds 500
Assert ([int][PclE2E.W32]::SendMessage($h, $CB_GETCURSEL, [IntPtr]::Zero, [IntPtr]::Zero) -eq $idx) 'theme drop-down shows Nord'
Save-Shot '3-options' $page
Invoke-SetupButton 'Next'

$page = Wait-Page '*Change*'
Save-Shot '4-folder' $page
Invoke-SetupButton 'Next'

$page = Wait-Page 'Install'
Save-Shot '5-ready' $page
Invoke-SetupButton 'Install'

$page = Wait-Page 'Finish' 600
Save-Shot '6-finished' $page
Invoke-SetupButton 'Finish'
$proc.WaitForExit(120000) | Out-Null
Assert ($proc.ExitCode -eq 0) "msiexec exit code 0 (got $($proc.ExitCode))"

Write-Host 'Per-user install log:'
Get-Content (Join-Path $env:LOCALAPPDATA 'PowerCLI\install.log') | ForEach-Object { "    $_" }

# ------------------------------------------------------- verify results
Write-Host 'Theme'
Assert ((Get-ItemProperty 'HKCU:\Software\PowerCLI').Theme -eq 'nord') 'theme picked in the drop-down (nord) was saved'

Write-Host 'PowerShell'
$doc = [Environment]::GetFolderPath('MyDocuments')
foreach ($p in 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1', 'PowerShell\Microsoft.PowerShell_profile.ps1') {
    Assert (Select-String -LiteralPath (Join-Path $doc $p) -SimpleMatch '>>> powercli >>>' -Quiet) "profile updated: $p"
}
& powershell.exe -NoLogo -Command 'if ((prompt) -match [char]0xE0B0) { exit 0 } else { exit 1 }'
Assert ($LASTEXITCODE -eq 0) 'new Windows PowerShell 5.1 session shows the powerline prompt'
if (Get-Command pwsh -ErrorAction SilentlyContinue) {
    & pwsh -NoLogo -Command 'if ((prompt) -match [char]0xE0B0) { exit 0 } else { exit 1 }'
    Assert ($LASTEXITCODE -eq 0) 'new PowerShell 7 session shows the powerline prompt'
}

Write-Host 'Windows Terminal'
$s = Read-Json $wtSettings
$byName = @{}; foreach ($p in $s.profiles.list) { $byName[$p.name] = $p }
Assert (@($s.schemes | Where-Object name -eq 'PowerCLI Nord').Count -eq 1) 'settings.json has the PowerCLI Nord scheme'
foreach ($n in @('Windows PowerShell', 'PowerShell', $Distribution | Where-Object { $_ })) {
    if (-not $byName.ContainsKey($n)) { Assert ($n -eq 'PowerShell') "profile '$n' exists"; continue }
    Assert ($byName[$n].colorScheme -eq 'PowerCLI Nord') "profile '$n' uses PowerCLI Nord"
    Assert ($byName[$n].font.face -eq 'MesloLGS NF') "profile '$n' uses MesloLGS NF"
}
Assert ($null -eq $byName['Command Prompt'].PSObject.Properties['colorScheme']) 'Command Prompt profile left alone'
if ($Terminal) {
    Copy-Item -LiteralPath $wtSettings (Join-Path $Shots 'settings-after-install.json')
    # Reopen the real Terminal: a PowerShell tab and a WSL tab, and check it accepted the file.
    $before = @(Get-Process WindowsTerminal -ErrorAction SilentlyContinue | ForEach-Object Id)
    $wtArgs = @('-p', '"Windows PowerShell"')
    if ($HasWsl) { $wtArgs += @(';', 'new-tab', '-p', "`"$Distribution`"") }
    $wtProc2 = Start-Process -FilePath $Terminal -PassThru -ArgumentList $wtArgs
    $wtWin = Wait-Until {
        $ids = @(Get-Process WindowsTerminal -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id } | ForEach-Object Id)
        $A::RootElement.FindAll($Tree::Children, [System.Windows.Automation.Condition]::TrueCondition) |
            Where-Object { $ids -contains $_.Current.ProcessId } | Select-Object -First 1
    } 60 'Windows Terminal window'
    Start-Sleep -Seconds 8
    if ($HasWsl) {
        Save-Shot '9-windows-terminal-wsl-tab' $wtWin
        [System.Windows.Forms.SendKeys]::SendWait('^{TAB}')
        Start-Sleep -Seconds 3
    }
    Save-Shot '9-windows-terminal-powershell-tab' $wtWin
    $warn = $wtWin.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
        Where-Object { $_.Current.Name -match 'Encountered errors|Failed to (load|parse) settings|settings could not be loaded' } | Select-Object -First 1
    Assert ($null -eq $warn) 'Windows Terminal loads the updated settings.json without errors'
    $texts = ($wtWin.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.Name }) -join "`n"
    if ($HasWsl) { Assert ($texts -match [regex]::Escape($Distribution)) "Windows Terminal opened a '$Distribution' tab" }
    else { Assert ($texts -match 'PowerShell') 'Windows Terminal opened a Windows PowerShell tab' }
    Get-Process WindowsTerminal -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id } | Stop-Process -Force
}
Assert (Test-Path "$wtSettings.powercli.bak") 'settings.json was backed up'
Assert (Test-Path (Join-Path $wtDir 'Fragments\PowerCLI\powercli.json')) 'scheme fragment installed'
Assert ($null -ne (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts').PSObject.Properties['MesloLGS NF Regular (TrueType)']) 'font registered for the user'

if ($HasWsl) {
    Write-Host 'WSL'
    Assert ((Invoke-Wsl '$HOME/.local/share/powercli/bin/powercli theme current') -match 'nord') "WSL ${Distribution}: powercli installed with theme nord"
    Assert ((Invoke-Wsl 'grep -c ">>> powercli >>>" ~/.bashrc') -match '^1') "WSL ${Distribution}: ~/.bashrc loads the prompt"
    $ps1 = Invoke-Wsl 'mkdir -p /tmp/demo && cd /tmp/demo && POWERCLI_FORCE=1 . ~/.local/share/powercli/powercli.sh && _pcl_prompt && printf %s "$_pcl_ps1" | sed "s/\x1b\[[0-9;]*m//g" | tr -d "\001\002"'
    Write-Host "    WSL prompt: $ps1"
    Assert ($ps1 -match 'demo' -and $ps1 -match [char]0xE0B0) "WSL ${Distribution}: prompt renders with path and powerline arrows"
}

# -------------------------------------------------- theme picker window
Write-Host 'Theme Picker'
$picker = Start-Process powershell.exe -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$env:ProgramFiles\PowerCLI\scripts\ThemePicker.ps1`""
$win = Get-Window 'PowerCLI Theme Picker' 90
# Select Gruvbox in the list (LB_SETCURSEL + LBN_SELCHANGE, as a click does).
$lb = Wait-Until { $win.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.ClassName -match 'LISTBOX' } | Select-Object -First 1 } 30 'theme list'
$lh = Get-Hwnd $lb
$li = [int][PclE2E.W32]::SendMessageStr($lh, 0x01A2, [IntPtr](-1), 'Gruvbox')   # LB_FINDSTRINGEXACT
Assert ($li -ge 0) "picker lists Gruvbox (index $li)"
# Click the row like a mouse would (WM_LBUTTONDOWN/UP at the item's position).
$ih = [int][PclE2E.W32]::SendMessage($lh, 0x01A1, [IntPtr]::Zero, [IntPtr]::Zero)   # LB_GETITEMHEIGHT
$y = $li * $ih + [int]($ih / 2)
$lp = [IntPtr](($y -shl 16) -bor 10)
[void][PclE2E.W32]::PostMessage($lh, 0x0201, [IntPtr]1, $lp)   # WM_LBUTTONDOWN (MK_LBUTTON)
[void][PclE2E.W32]::PostMessage($lh, 0x0202, [IntPtr]::Zero, $lp)   # WM_LBUTTONUP
Assert ($null -ne (Find-In $win 'Retro groove*' 10)) 'picker shows the Gruvbox description after selecting it'
# WinForms check boxes don't answer BM_GETCHECK; their effect is verified after Apply below.
if ($HasWsl) { Assert ($null -ne (Find-In $win 'Apply to WSL (1 distribution(s) found)' 10)) 'picker: found the WSL distribution' }
else { Assert ($null -ne (Find-In $win 'Apply to WSL (*' 10 'Button')) 'picker: explains that WSL has no distribution' ; Assert ($null -eq ($win.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.Name -like 'Apply to WSL (*found)' })) 'picker: does not claim a WSL distribution' }
Assert ($null -ne (Find-In $win 'Apply colors and font to Windows Terminal*' 10)) 'picker: offers Windows Terminal'
Start-Sleep -Milliseconds 500
Save-Shot '7-theme-picker' $win
Invoke-Button $win 'Apply'
$status = Find-In $win "Theme 'Gruvbox' applied*" 180
Save-Shot '8-theme-picker-applied' $win
Invoke-Button $win 'Close'
$picker.WaitForExit(30000) | Out-Null

Assert ((Get-ItemProperty 'HKCU:\Software\PowerCLI').Theme -eq 'gruvbox') 'picker saved gruvbox'
$s = Read-Json $wtSettings
if ($HasWsl) { Assert ((@($s.profiles.list | Where-Object name -eq $Distribution))[0].colorScheme -eq 'PowerCLI Gruvbox') 'picker updated Windows Terminal WSL profile' }
Assert ((@($s.profiles.list | Where-Object name -eq 'Windows PowerShell'))[0].colorScheme -eq 'PowerCLI Gruvbox') 'picker updated Windows Terminal PowerShell profile'
if ($HasWsl) { Assert ((Invoke-Wsl '$HOME/.local/share/powercli/bin/powercli theme current') -match 'gruvbox') "picker switched WSL $Distribution to gruvbox" }
& powershell.exe -NoLogo -Command 'if ((Get-PowerCliConfig).POWERCLI_THEME -eq ''gruvbox'') { exit 0 } else { exit 1 }'
Assert ($LASTEXITCODE -eq 0) 'new PowerShell session uses gruvbox'

# ------------------------------- WSL that cannot see Windows drives (automount off)
if ($HasWsl) {
    Write-Host 'WSL without Windows drives'
    Invoke-Wsl 'rm -rf ~/.local/share/powercli ~/.local/bin/powercli; printf "\n[automount]\nenabled=false\n" >> /etc/wsl.conf; echo done' | Out-Null
    & wsl.exe --terminate $Distribution | Out-Null
    Start-Sleep -Seconds 3
    Assert ((Invoke-Wsl 'if [ -d /mnt/c/Windows ]; then echo visible; else echo hidden; fi') -match 'hidden') "C: drive hidden from WSL $Distribution"
    $mod = Join-Path $env:ProgramFiles 'PowerCLI\PowerCliPrompt\PowerCliPrompt.psd1'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Import-Module '$mod'; Install-PowerCliWsl -Theme dracula -Distribution $Distribution -Verbose" 2>&1 | ForEach-Object { "    $_" }
    Assert ((Invoke-Wsl '$HOME/.local/share/powercli/bin/powercli theme current') -match 'dracula') "Install-PowerCliWsl streamed PowerCLI into $Distribution without drive access"
    Invoke-Wsl 'sed -i "/^\[automount\]$/,/^enabled=false$/d" /etc/wsl.conf; echo done' | Out-Null
    & wsl.exe --terminate $Distribution | Out-Null
}

Write-Host "All $script:checks checks passed."
