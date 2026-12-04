import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// `web/index.html` sets `window.__softwareRendering` when WebGL is missing or
/// backed by a software rasteriser (SwiftShader, llvmpipe, Basic Render Driver).
bool softwareRendering() {
  try {
    return globalContext.getProperty<JSAny?>('__softwareRendering'.toJS) ==
        true.toJS;
  } catch (_) {
    return false;
  }
}
