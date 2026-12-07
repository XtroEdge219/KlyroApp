// The browser's own permission prompts exist only on web; elsewhere this
// resolves to a stub that never asks.
export 'browser_permissions_stub.dart'
    if (dart.library.js_interop) 'browser_permissions_web.dart';
