#!/bin/zsh
# Packs the built app for a GitHub release. install.sh downloads the full zip, or for an update the one without
# speech models: it moves them over from the installed app, and the signature then proves that they are the right ones.
set -euo pipefail
cd "${0:A:h:h}"; rm -rf dist; mkdir -p dist/lite
ditto -c -k --keepParent "build/Auto Rils.app" dist/Auto-Rils.zip
cp -Rc "build/Auto Rils.app" dist/lite/; rm -rf "dist/lite/Auto Rils.app/Contents/Resources/models"
ditto -c -k --keepParent "dist/lite/Auto Rils.app" dist/Auto-Rils-bez-modela.zip; rm -rf dist/lite
cd dist; for z in *.zip; do shasum -a 256 $z | tee $z.sha256; done; du -h *.zip
