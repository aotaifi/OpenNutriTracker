{{flutter_js}}
{{flutter_build_config}}

// Preview build: no service worker, CanvasKit served from this folder.
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
    canvasKitVariant: "full",
    fontFallbackBaseUrl: "fonts-fallback/",
  },
});
