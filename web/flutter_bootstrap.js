{{flutter_js}}
{{flutter_build_config}}

// Do not register a new worker while retiring earlier installs.
(async () => {
  const config = window.attendEaseRendererConfig;
  const failed = () => window.dispatchEvent(new Event('attendease-boot-failed'));
  const mark = window.attendEaseMark || (() => {});
  mark('bootstrap');
  try {
    await _flutter.loader.load({
      config,
      // Flutter invokes this separately after load() has already resolved.
      async onEntrypointLoaded(initializer) {
        mark('entrypoint');
        try {
          const runner = await initializer.initializeEngine(config);
          mark('engine-ready');
          await runner.runApp();
        } catch {
          failed();
        }
      },
    });
  } catch {
    failed();
  }
})();
