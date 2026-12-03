// Google's own "Sign in with Google" button exists only on web, where it is the
// one way to get an ID token. Everywhere else this resolves to a stub.
export 'google_web_button_stub.dart'
    if (dart.library.js_interop) 'google_web_button_web.dart';
