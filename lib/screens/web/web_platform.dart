// Browser-only hooks for the web screens. The real implementation needs
// `dart:js_interop`, which does not compile on the VM, so mobile builds and
// widget tests get the no-op stub instead.
export 'web_platform_stub.dart'
    if (dart.library.js_interop) 'web_platform_web.dart';
