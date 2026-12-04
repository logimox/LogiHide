#!/bin/bash
# Build a separate OmniShell provider; installation does not approve program trust.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-$HOME/.config/omniwm-dev}"
SOURCE="$ROOT/Integrations/OmniWM"
STAGING="$ROOT/build/omniwm-component/logihide"
DEST="$CONFIG/shell/widgets/logihide"
mkdir -p "$STAGING" "$(dirname "$DEST")"
xcrun swiftc -swift-version 5 -O "$SOURCE/Provider.swift" -o "$STAGING/provider"
chmod 755 "$STAGING/provider"
codesign --force --sign - "$STAGING/provider"
codesign --verify --strict "$STAGING/provider"
cp "$SOURCE/logihide/component.luau" "$STAGING/component.luau"
cp "$SOURCE/logihide/component.manifest.luau" "$STAGING/component.manifest.luau"
if [ -e "$DEST" ]; then
    BACKUP="$CONFIG/shell/backups/logihide-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$(dirname "$BACKUP")"
    mv "$DEST" "$BACKUP"
    echo "Previous component: $BACKUP"
fi
ditto "$STAGING" "$DEST"
echo "Installed component: $DEST"
echo 'Add "logihide" to a bar lane in shell/shell.luau, then approve its program in OmniWM.'
