import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Shows the browser's camera prompt. The stream is opened only to trigger the
/// prompt and is stopped straight away.
Future<bool> requestBrowserCamera() =>
    _openAndStop(web.MediaStreamConstraints(video: true.toJS));

/// Shows the browser's microphone prompt, the same way.
Future<bool> requestBrowserMicrophone() =>
    _openAndStop(web.MediaStreamConstraints(audio: true.toJS));

Future<bool> _openAndStop(web.MediaStreamConstraints constraints) async {
  try {
    final stream = await web.window.navigator.mediaDevices
        .getUserMedia(constraints)
        .toDart;
    for (final track in stream.getTracks().toDart) {
      track.stop();
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// Shows the browser's notification prompt.
Future<bool> requestBrowserNotifications() async {
  try {
    final answer = await web.Notification.requestPermission().toDart;
    return answer.toDart == 'granted';
  } catch (_) {
    return false;
  }
}
