# Shared helpers for PowerCLI pkg postinstall scripts (sourced, runs as root).
PREFIX=/usr/local/share/powercli
PCL=$PREFIX/bin/powercli

console_user() {
  local u
  u=$(stat -f%Su /dev/console 2>/dev/null)
  case $u in '' | root | loginwindow | _mbsetupuser) return 1 ;; esac
  printf '%s' "$u"
}

# run_as_user CMD... — run a command as the logged-in user with their HOME.
run_as_user() {
  local u uid
  u=$(console_user) || { echo "PowerCLI: no console user; run '$PCL init' yourself"; return 0; }
  uid=$(id -u "$u")
  launchctl asuser "$uid" sudo -u "$u" -H "$@"
}
