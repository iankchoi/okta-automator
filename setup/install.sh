#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
HAMMERSPOON_CONFIG_DIR="$REPO_DIR/hammerspoon"
TARGET="$HOME/.hammerspoon"

echo "== Okta Auto-Verify setup =="

if ! brew list --cask hammerspoon >/dev/null 2>&1; then
  echo "Installing Hammerspoon..."
  brew install --cask hammerspoon
else
  echo "Hammerspoon already installed."
fi

if [ -e "$TARGET" ] || [ -L "$TARGET" ]; then
  if [ -L "$TARGET" ] && [ "$(readlink "$TARGET")" = "$HAMMERSPOON_CONFIG_DIR" ]; then
    echo "~/.hammerspoon already linked to this repo."
  else
    echo "ERROR: $TARGET already exists and is not linked to this repo's hammerspoon/ directory."
    echo "Refusing to overwrite an existing Hammerspoon config. Move or remove it yourself, then re-run this script."
    exit 1
  fi
else
  ln -s "$HAMMERSPOON_CONFIG_DIR" "$TARGET"
  echo "Linked ~/.hammerspoon -> $HAMMERSPOON_CONFIG_DIR"
fi

echo
echo "Your UMich Okta password will be stored in the macOS Keychain (never written to disk in this repo)."
read -s -p "UMich Okta password: " pw
echo
security add-generic-password -U -s "okta-automator" -a "okta-automator" -w "$pw"
unset pw
echo "Keychain entry saved."

echo "Launch-at-login is handled by hammerspoon/init.lua itself (hs.autoLaunch), not this script,"
echo "since the legacy System Events login-item call this script used to make silently fails on"
echo "current macOS. Launch Hammerspoon once now and it will register itself and self-heal on"
echo "every future config reload."

echo
echo "Two manual steps left:"
echo "1. Accessibility permission: a System Settings pane will open now. Enable Hammerspoon there."
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
echo "2. In Safari's Develop menu, enable \"Allow JavaScript from Apple Events\" (needed for the password-field detection to work)."
echo
echo "After both are done, reload Hammerspoon's config (menu bar icon -> Reload Config)."
