{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: window.attendEaseRendererConfig,
  serviceWorkerSettings: {
    serviceWorkerVersion: {{flutter_service_worker_version}}
  }
});
