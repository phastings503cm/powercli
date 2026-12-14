PowerCLI: powerline prompt with git for zsh and bash
====================================================

Install:   double-click "Install PowerCLI.pkg" and pick the options you want
           (font, zsh, bash, Terminal.app/iTerm2 colors).

Then open a new terminal window. Useful commands:

  powercli theme list                 preview all themes
  powercli theme set gruvbox --terminal
                                      switch theme and recolor Terminal/iTerm2
  powercli config set glyphs ascii    use plain characters (no special font)
  powercli config set segments 'cwd git root'
                                      choose which segments to show
  powercli doctor                     check the setup

Uninstall: double-click "Uninstall PowerCLI.command".

If macOS says the package can't be opened because it is from an unidentified
developer (unsigned builds), right-click it and choose Open.
