#!/bin/sh
# Prepares a Linux or macOS computer to build and run an application: system packages, Bun, submodules and locked packages.
# An application runs its own copy of this file, because the shared repository is not there before the first run. Keep the copies equal to tools/project-setup.sh in karatala-ts.
# scripts/setup.conf in the application names the application, its Bun version and the parts it needs. tools/AGENTS.md in karatala-ts describes the file.
# It needs no Bun at the start. Installed parts are skipped, so it is safe to run it again.
# Usage: sh scripts/setup.sh [--check]
#   --check  shows what is installed and what is missing, and changes nothing. The exit code is 1 when something is missing.
set -u

say() { printf '%s\n' "$1"; }
fail() { printf '\nSetup stopped: %s\n' "$1" >&2; exit 1; }
has() { command -v "$1" >/dev/null 2>&1; }

# Succeeds when version $1 is the same as version $2 or newer.
at_least() {
  printf '%s %s\n' "$1" "$2" | awk '{ split($1, have, "."); split($2, need, "."); for (idx = 1; idx <= 3; idx++) if (have[idx] + 0 != need[idx] + 0) exit ((have[idx] + 0 > need[idx] + 0) ? 0 : 1) }'
}

check_only=false
case "${1:-}" in
  "") ;;
  --check) check_only=true ;;
  *) fail "The option '$1' is not known. Use no option, or --check to see what is missing." ;;
esac

cd "$(dirname "$0")/.." || fail "Cannot open the project folder. Run the command from the project folder: sh scripts/setup.sh"
[ -f scripts/setup.ts ] || fail "The file scripts/setup.ts is missing. Clone the complete project with Git and run setup again."

[ -f scripts/setup.conf ] || fail "The file scripts/setup.conf is missing. Clone the complete project with Git and run setup again."
setting() { tr -d '\r' < scripts/setup.conf | sed -n "s/^$1=//p" | head -n 1; }

application=$(setting name)
bun_version=$(setting bun)
[ -n "$application" ] && [ -n "$bun_version" ] || fail "scripts/setup.conf has no name or no Bun version. Add both lines, for example name=KoMandir and bun=1.4.4, and run setup again."
cmake_version=$(setting cmake)

system=$(uname -s)
manager=none
missing=""
need_bun=false
need_rust=false
need_command_line_tools=false

case "$system" in Linux) parts=$(setting linux) ;; *) parts=$(setting macos) ;; esac
for part in $parts; do
  case "$system $part" in
    *" cmake") [ -n "$cmake_version" ] || fail "scripts/setup.conf asks for cmake without its version. Add a line such as cmake=3.25 and run setup again." ;;
    *" cpp"|*" rust"|"Linux audio"|"Linux x11"|"Linux webview"|"Linux file-dialog"|"Linux gio") ;;
    *) fail "scripts/setup.conf has the part '$part', which setup does not know on this system. Known parts on Linux: cmake, cpp, audio, x11, webview, file-dialog, gio, rust. On macOS: cmake, cpp, rust." ;;
  esac
done
needs() { case " $parts " in *" $1 "*) ;; *) return 1 ;; esac; }

found() { say "  [ok]      $1"; }
absent() { say "  [missing] $1"; }
add() { case " $missing " in *" $1 "*) ;; *) missing="$missing $1" ;; esac; }

need_command() { # command, package
  if has "$1"; then found "$1"; else absent "$1 (package $2)"; add "$2"; fi
}

package_installed() {
  case "$manager" in
    apt) [ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null)" = installed ] ;;
    dnf) rpm -q "$1" >/dev/null 2>&1 ;;
    pacman) pacman -Q "$1" >/dev/null 2>&1 ;;
  esac
}

need_packages() {
  for package in "$@"; do
    if package_installed "$package"; then found "$package"; else absent "$package"; add "$package"; fi
  done
}

need_file_dialog() {
  if has zenity || has kdialog; then found "file dialogs (zenity or kdialog)"; else absent "file dialogs (package zenity)"; add zenity; fi
}

find_bun() {
  if has bun; then command -v bun; elif [ -x "${BUN_INSTALL:-$HOME/.bun}/bin/bun" ]; then printf '%s\n' "${BUN_INSTALL:-$HOME/.bun}/bin/bun"; fi
}

find_brew() {
  if has brew; then command -v brew; return; fi
  for path in /opt/homebrew/bin/brew /usr/local/bin/brew; do if [ -x "$path" ]; then printf '%s\n' "$path"; return; fi; done
}

describe_linux_parts() {
  printf 'git, curl, unzip, bash, xdg-utils'
  for part in $parts; do
    case "$part" in
      cmake) printf ', CMake %s or newer' "$cmake_version" ;;
      cpp) printf ', a C++17 compiler, make' ;;
      audio) printf ', the development package of ALSA' ;;
      x11) printf ', the development package of libX11' ;;
      webview) printf ', the development packages of WebKitGTK 4.1, GTK 3, libsoup 3 and libxdo' ;;
      file-dialog) printf ', zenity or kdialog' ;;
      gio) printf ', gio (part of GLib)' ;;
      rust) printf ', Rust from https://rustup.rs' ;;
    esac
  done
}

inspect_linux() {
  os_release=${SETUP_OS_RELEASE:-/etc/os-release}
  names=" "
  [ -r "$os_release" ] && names=$(. "$os_release"; printf ' %s %s ' "${ID:-}" "${ID_LIKE:-}")
  case "$names" in
    *" debian "*|*" ubuntu "*) manager=apt ;;
    *" arch "*) manager=pacman ;;
    " fedora "*) manager=dnf ;;
    *) fail "This Linux system is not known to setup. It knows Ubuntu, Linux Mint, Debian, Fedora and Arch. Install these parts with your package manager: $(describe_linux_parts). Then install Bun $bun_version from https://bun.sh and run: bun run setup" ;;
  esac
  say "System packages ($manager):"
  need_command git git; need_command curl curl; need_command unzip unzip
  if needs cmake; then need_command cmake cmake; fi
  case "$manager" in
    apt)
      need_packages ca-certificates
      if needs cpp; then need_command c++ build-essential; need_command make build-essential; fi
      if needs audio; then need_packages libasound2-dev; fi
      if needs x11; then need_packages libx11-dev; fi
      if needs webview; then need_packages libwebkit2gtk-4.1-dev libgtk-3-dev libsoup-3.0-dev libxdo-dev; fi
      if needs gio; then need_command gio libglib2.0-bin; fi ;;
    dnf)
      if needs cpp; then need_command c++ gcc-c++; need_command make make; fi
      if needs audio; then need_packages alsa-lib-devel; fi
      if needs x11; then need_packages libX11-devel; fi
      if needs webview; then need_packages webkit2gtk4.1-devel gtk3-devel libsoup3-devel libxdo-devel; fi
      if needs gio; then need_command gio glib2; fi ;;
    pacman)
      if needs cpp; then need_command c++ gcc; need_command make make; fi
      if needs audio; then need_packages alsa-lib; fi
      if needs x11; then need_packages libx11; fi
      if needs webview; then need_packages webkit2gtk-4.1 gtk3 libsoup3 xdotool; fi
      if needs gio; then need_command gio glib2; fi ;;
  esac
  if needs file-dialog; then need_file_dialog; fi
  need_command xdg-open xdg-utils
}

inspect_macos() {
  say "System tools:"
  if xcode-select -p >/dev/null 2>&1; then found "Xcode command-line tools"; else absent "Xcode command-line tools"; need_command_line_tools=true; fi
  if needs cmake; then need_command cmake cmake; fi
}

inspect_bun() {
  bun=$(find_bun)
  if [ -z "$bun" ]; then absent "Bun $bun_version"; need_bun=true; return; fi
  current=$("$bun" --version 2>/dev/null)
  if at_least "$current" "$bun_version"; then found "Bun $current"; else absent "Bun $bun_version (installed: $current)"; need_bun=true; fi
}

find_cargo() {
  if has cargo; then command -v cargo; elif [ -x "${CARGO_HOME:-$HOME/.cargo}/bin/cargo" ]; then printf '%s\n' "${CARGO_HOME:-$HOME/.cargo}/bin/cargo"; fi
}

inspect_rust() {
  needs rust || return 0
  cargo=$(find_cargo)
  if [ -n "$cargo" ] && current=$("$cargo" --version 2>/dev/null); then found "Rust ($current)"; else absent "Rust"; need_rust=true; fi
}

inspect_project() {
  project_ready=true
  say "Project:"
  if has git && submodules=$(git -c submodule.recurse=false submodule status --recursive 2>/dev/null) && ! printf '%s\n' "$submodules" | grep -q '^-'; then found "submodules"; else absent "submodules"; project_ready=false; fi
  if [ -d node_modules ]; then found "packages (node_modules)"; else absent "packages (node_modules)"; project_ready=false; fi
}

check_cmake() {
  needs cmake && has cmake || return 0
  current=$(cmake --version | sed -n 's/^cmake version \([0-9.]*\).*/\1/p')
  at_least "$current" "$cmake_version"
}

as_root() {
  if [ "$(id -u)" = 0 ]; then "$@"; return; fi
  has sudo || fail "Administrator rights are necessary, but sudo is not installed. Run this command as root, then run setup again: $*"
  sudo "$@"
}

install_linux() {
  # The list has only package names without spaces, so it is split on purpose.
  # shellcheck disable=SC2086
  case "$manager" in
    apt)
      as_root apt-get update || say "Note: the package list was not fully updated. Setup continues with the list that is available."
      as_root apt-get install -y $missing ;;
    dnf) as_root dnf install -y $missing ;;
    pacman) as_root pacman -Syu --needed $missing ;;
  esac || fail "The system packages were not installed. Read the message above, check the network and run setup again. Packages:$missing"
}

install_macos() {
  if [ -n "$missing" ]; then
    brew=$(find_brew)
    if [ -z "$brew" ]; then
      download https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
      /bin/bash "$installer" || fail "Homebrew was not installed. Read the message above, or install CMake from https://cmake.org/download/ and run setup again."
      rm -f "$installer"
      brew=$(find_brew)
      [ -n "$brew" ] || fail "Homebrew was not found after its installation. Open a new terminal and run setup again."
      note_brew=true
    fi
    "$brew" install cmake || fail "CMake was not installed. Read the message above, check the network and run setup again."
    PATH="$(dirname "$brew"):$PATH"
  fi
  if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install
    fail "macOS opened a window to install the Xcode command-line tools. Click Install, wait until it finishes, then run setup again."
  fi
}

# Downloads a complete installer file before it runs, so a broken connection cannot run a part of it.
download() {
  installer=$(mktemp) || fail "Cannot create a temporary file. Free some disk space and run setup again."
  curl -fsSL "$1" -o "$installer" || { rm -f "$installer"; fail "Cannot download $1. Check the network and run setup again."; }
}

install_bun() {
  download https://bun.sh/install
  bash "$installer" "bun-v$bun_version" || { rm -f "$installer"; fail "Bun was not installed. Read the message above, check the network and run setup again."; }
  rm -f "$installer"
  bun=${BUN_INSTALL:-$HOME/.bun}/bin/bun
  [ -x "$bun" ] || fail "Bun was not found in $bun after its installation. Install Bun $bun_version from https://bun.sh and run setup again."
}

install_rust() {
  download https://sh.rustup.rs
  sh "$installer" -y || { rm -f "$installer"; fail "Rust was not installed. Read the message above, check the network and run setup again."; }
  rm -f "$installer"
  cargo=$(find_cargo)
  [ -n "$cargo" ] && "$cargo" --version >/dev/null || fail "Rust was not found in ${CARGO_HOME:-$HOME/.cargo}/bin after its installation. Install it from https://rustup.rs and run setup again."
}

case "$system" in
  Linux) inspect_linux ;;
  Darwin) inspect_macos ;;
  *) fail "This system ($system) is not known to setup. On Windows run: powershell -ExecutionPolicy Bypass -File scripts/setup.ps1" ;;
esac
inspect_bun
inspect_rust
inspect_project
old_cmake="CMake is too old. The build needs CMake $cmake_version or newer. Use a newer system version (Ubuntu 24.04, Linux Mint 22 or Debian 12), or install CMake from https://cmake.org/download/, then run setup again."

if $check_only; then
  check_cmake || fail "$old_cmake"
  if [ -n "$missing" ] || $need_bun || $need_rust || $need_command_line_tools || ! $project_ready; then say ""; say "Some parts are missing. To install them, run: sh scripts/setup.sh"; exit 1; fi
  say ""; say "Everything is installed."
  exit 0
fi

say ""
say "Setup will do this:"
[ -z "$missing" ] || { if [ "$system" = Darwin ]; then say "  - install with Homebrew:$missing (Homebrew is installed first when it is missing)"; else say "  - install with $manager:$missing"; fi; }
[ "$manager" = pacman ] && [ -n "$missing" ] && say "  - update the complete system, because Arch does not support partial updates; pacman asks before it starts"
$need_command_line_tools && say "  - install the Xcode command-line tools"
$need_bun && say "  - install Bun $bun_version in ${BUN_INSTALL:-$HOME/.bun} with the official installer from bun.sh"
$need_rust && say "  - install the stable Rust in ${CARGO_HOME:-$HOME/.cargo} with the official installer from rustup.rs"
say "  - download missing submodules and install the locked packages"
say "The system can ask for your password. Setup does not read or save it."
say ""

note_brew=false
if [ "$system" = Darwin ]; then install_macos; elif [ -n "$missing" ]; then install_linux; fi
check_cmake || fail "$old_cmake"
if $need_bun; then install_bun; fi
if $need_rust; then install_rust; fi
PATH="$(dirname "$bun"):$PATH"
if needs rust; then PATH="$(dirname "$cargo"):$PATH"; fi
export PATH
"$bun" run setup || fail "The project was not prepared. Follow the message above and run setup again."

say ""
say "Done. System packages, Bun $("$bun" --version), submodules and project packages are ready."
if [ -n "$(setting node)" ] && has node && ! at_least "$(node --version | sed 's/^v//')" "$(setting node)"; then say "Note: your Node.js $(node --version) is too old for the build. Install a newer Node.js from https://nodejs.org or remove the old one; the build also works without Node.js."; fi
if $note_brew; then say "Note: follow the 'Next steps' of Homebrew above, so that the build can find cmake."; fi
if $need_bun || $need_rust; then say "Close VS Code and all terminals and open them again, so that they find the new programs. If 'bun' or 'cargo' is still not found, log out and log in."; fi
say "Next: run the task $application: Build (desktop) in VS Code."
