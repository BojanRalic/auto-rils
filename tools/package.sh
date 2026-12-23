#!/bin/zsh
# Packs the built app for a GitHub release: dist/Auto-Rils.zip and its checksum. install.sh downloads both.
set -euo pipefail
cd "${0:A:h:h}"; mkdir -p dist; rm -f dist/Auto-Rils.zip dist/Auto-Rils.zip.sha256
ditto -c -k --keepParent "build/Auto Rils.app" dist/Auto-Rils.zip
(cd dist && shasum -a 256 Auto-Rils.zip | tee Auto-Rils.zip.sha256); du -h dist/Auto-Rils.zip
