set -e
export PATH=/home/user/flutter-sdk/bin:$PATH
cd /home/user/wt-web
rm -rf build/web
flutter build web --release -t lib/main_preview.dart --no-web-resources-cdn --no-wasm-dry-run 2>&1 | grep -E "Built|Error|error" || true
cd build/web
# No service worker / PWA manifest in the hosted preview.
rm -f flutter_service_worker.js manifest.json
# Only the full CanvasKit variant is loaded (canvasKitVariant: "full").
find canvaskit -mindepth 1 ! -name canvaskit.js ! -name canvaskit.wasm -exec rm -rf {} +
# Receipt-PDF import (pdfrx) is not usable offline in the preview.
rm -f assets/packages/pdfrx/assets/pdfium.wasm
grep -l "serviceWorker" flutter_bootstrap.js index.html || true
du -sh . ; find . -type f | wc -l
