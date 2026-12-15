# PowerCLI

A fast, powerline-style prompt with **git** status for **zsh and bash on macOS**, and for
**PowerShell, WSL and Windows Terminal on Windows**. It ships with installers: a `.dmg` for
macOS and an interactive `.msi` for Windows.

```
 you  mac  ~  code  project   main  1⬆  2✔  1✎  3+  1⚑  $
```

- **Git**: branch (or detached commit), ahead/behind, staged, modified, untracked, conflicts,
  stash count, and REBASE/MERGE/PICK/REVERT/BISECT state. One `git status` call per prompt.
- **Segments**: virtualenv/conda, user, host, SSH, path (shortened), read-only, git, background
  jobs, time, last exit code, and `$`/`#`. Pick and order them yourself.
- **Themes**: `classic`, `solarized-dark`, `gruvbox`, `dracula`, `nord`. Each theme also carries
  a full terminal color scheme, used for Windows Terminal, iTerm2 and Terminal.app.
- **Shells**: bash 3.2+ (the macOS system bash), bash 5, zsh, Windows PowerShell 5.1, PowerShell 7.
- **Safe**: branch and directory names are never evaluated by the shell.

## Screenshots

Taken automatically by the Windows end-to-end CI jobs. Windows Server 2025 with a real Windows Terminal and WSL Ubuntu 24.04:

| Installer options (WSL detected) | Theme Picker |
|---|---|
| ![MSI options page](docs/screenshots/msi-options.png) | ![Theme Picker](docs/screenshots/theme-picker.png) |
| **Windows Terminal: PowerShell tab** | **Windows Terminal: WSL tab** |
| ![PowerShell tab](docs/screenshots/windows-terminal-powershell.png) | ![WSL tab](docs/screenshots/windows-terminal-wsl.png) |

On **Windows 11** (Windows 11 Enterprise 26200, real Windows Terminal, WSL Ubuntu 24.04):

| Installer options (WSL detected) | Theme Picker |
|---|---|
| ![Windows 11 options page](docs/screenshots/win11-msi-options.png) | ![Windows 11 Theme Picker](docs/screenshots/win11-theme-picker.png) |
| **Windows Terminal: PowerShell tab** | **Windows Terminal: WSL tab** |
| ![Windows 11 PowerShell tab](docs/screenshots/win11-windows-terminal-powershell.png) | ![Windows 11 WSL tab](docs/screenshots/win11-windows-terminal-wsl.png) |

On a Windows 11 machine with no WSL distribution the installer disables the WSL option and says why:

![Windows 11 options page without WSL](docs/screenshots/win11-msi-options-no-wsl.png)

## Install

### macOS

Download `PowerCLI-<version>.dmg` from
[Releases](../../releases), open it and run **Install PowerCLI.pkg**. The *Customize* step
lists checkboxes:

| Option | What it does |
|---|---|
| PowerCLI prompt | `/usr/local/share/powercli` and the `powercli` command (required) |
| MesloLGS NF font | Powerline font in `/Library/Fonts` |
| Enable for zsh | adds the prompt to `~/.zshrc` |
| Enable for bash | adds the prompt to `~/.bashrc` and `~/.bash_profile` |
| Set up Terminal.app and iTerm2 | font and background for Terminal.app, plus a full-color **PowerCLI** iTerm2 profile |

Open a new terminal window afterwards.

### Windows

Download `PowerCLI-<version>-x64.msi` and run it. Besides the license and install folder,
the wizard has an options page:

- **Theme** drop-down
- **PowerShell prompt** for Windows PowerShell 5.1 and PowerShell 7 (both profiles)
- **Allow profile scripts to run**: sets the CurrentUser execution policy to RemoteSigned
  only if scripts are currently blocked
- **Windows Terminal**: adds every PowerCLI color scheme and sets the chosen one, plus the
  MesloLGS NF font, on your PowerShell and WSL profiles. `settings.json` is backed up to
  `settings.json.powercli.bak` the first time.
- **Font**: MesloLGS NF, per user, no admin needed
- **WSL**: the installer checks whether WSL is installed and has a Linux distribution. If it
  does, the box is ticked and the bash/zsh prompt is installed inside **every distribution**.
  If it doesn't, the box is disabled and the page explains how to install WSL. Run *Repair*
  later to add it.

A **PowerCLI Theme Picker** shortcut goes in the Start menu. It previews the themes and
applies your pick to PowerShell, Windows Terminal and all WSL distributions at once.

Silent install:

```powershell
msiexec /i PowerCLI-1.0.0-x64.msi /qn THEME=nord
msiexec /i PowerCLI-1.0.0-x64.msi /qn THEME=gruvbox OPT_WSL_OFF=1 OPT_EXECPOLICY=""
```

Log: `%LOCALAPPDATA%\PowerCLI\install.log`.

### Linux, WSL or manual

```bash
tar xzf powercli-1.0.0.tar.gz
./powercli-1.0.0/install.sh            # interactive
./powercli-1.0.0/install.sh --yes --theme dracula --shells bash,zsh
```

This installs to `~/.local/share/powercli` and links `~/.local/bin/powercli`.

## Usage

### bash / zsh

```bash
powercli theme list                 # every theme with a live preview
powercli theme set dracula          # takes effect in the current shell
powercli theme set nord --terminal  # also recolor Terminal.app / iTerm2 (macOS)
powercli config                     # show settings
powercli config set segments 'venv cwd git exit root'
powercli config set glyphs ascii    # no powerline font needed
powercli config set newline 1       # put the $ on its own line
powercli config set cwd-depth 3
powercli config set git-untracked 0 # faster in huge repositories
powercli doctor                     # check font, shells, git
powercli deinit / powercli init     # toggle shell integration
```

Settings live in `~/.config/powercli/config`. Custom themes go in
`~/.config/powercli/themes/<name>.theme`; copy a bundled theme and change the
colors. Values are xterm-256 color indices, and a custom theme inherits any key it leaves
out from `classic`. Set `POWERCLI_DISABLE=1` to turn the prompt off for one shell.

### PowerShell

```powershell
Show-PowerCliThemes                    # previews
Set-PowerCliTheme dracula              # PowerShell + Windows Terminal + WSL
Set-PowerCliTheme nord -SkipWsl
Set-PowerCliConfig segments 'cwd git exit root'
Show-PowerCliThemePicker               # the GUI
Install-PowerCliWsl                    # (re)install into WSL distributions
Update-PowerCliWindowsTerminal -Theme gruvbox
```

Settings live in `%APPDATA%\PowerCLI\config` (same format as on Unix).

## Uninstall

- **macOS**: run *Uninstall PowerCLI.command* from the disk image, or
  `sudo /usr/local/share/powercli/uninstall.sh`.
- **Windows**: *Settings › Apps*. This removes the profile blocks, the Windows Terminal
  changes, the font and the WSL installs.
- **Manual**: `powercli uninstall`.

## Development

```
src/shell/powercli.sh      the bash/zsh prompt
src/shell/bin/powercli     CLI
src/shell/install.sh       Unix installer (also used inside WSL by the MSI)
src/themes/*.theme         themes (shared by every platform)
src/powershell/            PowerShell module (prompt, Windows Terminal, WSL, fonts, picker)
src/windows/               scripts the MSI runs
packaging/macos/           pkg + DMG
packaging/windows/         WiX v5 MSI
tests/                     shell tests + Pester tests
```

```bash
bash tests/prompt_test.sh && zsh tests/prompt_test.sh && bash tests/cli_test.sh
packaging/macos/build-dmg.sh          # -> dist/PowerCLI-<version>.dmg
pwsh packaging/windows/build-msi.ps1  # on Windows -> dist/PowerCLI-<version>-x64.msi
```

```powershell
Invoke-Pester ./tests
```

### Releases

`.github/workflows/release.yml` runs the full CI. It builds the DMG, the tarball, the MSI and
the Windows zip, then publishes a GitHub release with checksums. A release is triggered:

- **automatically** when a commit that changes `VERSION` lands on `main`,
- when a `v*` tag is pushed,
- or by hand from the Actions tab.

A version that already has a release is skipped.

Builds are unsigned by default. To sign and notarize the macOS package, add these repository
secrets: `MACOS_CERT_P12` (base64 .p12 holding the Developer ID Installer/Application
certificates), `MACOS_CERT_PASSWORD`, `MACOS_INSTALLER_IDENTITY`, `MACOS_APP_IDENTITY`,
`APPLE_ID`, `APPLE_TEAM_ID` and `APPLE_APP_PASSWORD`.

## Credits

Inspired by [powerline-shell](https://github.com/b-ryan/powerline-shell) and
[posh-git](https://github.com/dahlbyk/posh-git). The MesloLGS NF font (Apache-2.0) comes
from [powerlevel10k-media](https://github.com/romkatv/powerlevel10k-media) and is
downloaded at build time.
