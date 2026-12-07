import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

/// What survives if Android ends the app while the camera is open.
///
/// Phones free memory for the camera app by killing background apps. When the
/// user comes back, StudyBuddy starts again from scratch and shows Home, which
/// looked like "the app jumped to Home after taking a photo". Two small records
/// let the app find its way back to the Scan screen:
///  * a *marker* written just before the camera opens and cleared the moment it
///    returns — if it is still there at start-up, the camera never answered;
///  * a *draft* with the pages the user had already confirmed.
class ScanSessionStore {
  ScanSessionStore._();

  static const _markerKey = 'scan_capture_pending_v1';
  static const _draftKey = 'scan_draft_v1';

  /// A marker older than this is a stale leftover, not a lost photo.
  static const markerLife = Duration(hours: 2);

  /// Stay well inside what SharedPreferences handles comfortably.
  static const maxDraftBytes = 6 * 1024 * 1024;

  /// Tests keep the records in memory (preferences need real async I/O).
  @visibleForTesting
  static Map<String, String>? memory;

  static Future<_Store?> _prefs() async {
    final m = memory;
    if (m != null) return _Store.memory(m);
    try {
      return _Store.prefs(await SharedPreferences.getInstance());
    } catch (_) {
      return null;
    }
  }

  /// Call right before the camera or photo chooser opens.
  static Future<void> markCapturing(String owner) async {
    final p = await _prefs();
    await p?.setString(
      _markerKey,
      jsonEncode({'owner': owner, 'at': DateTime.now().millisecondsSinceEpoch}),
    );
  }

  /// Call as soon as the camera has answered (photo, cancel or error).
  static Future<void> clearMarker() async {
    final p = await _prefs();
    await p?.remove(_markerKey);
  }

  /// True when the camera was opened for [owner] and never reported back.
  static Future<bool> wasInterrupted(String owner, {DateTime? now}) async {
    final p = await _prefs();
    final raw = p?.getString(_markerKey);
    if (raw == null) return false;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      if (m['owner'] != owner) return false;
      final at = DateTime.fromMillisecondsSinceEpoch(
        (m['at'] as num).toInt(),
      );
      return (now ?? DateTime.now()).difference(at) <= markerLife;
    } catch (_) {
      return false;
    }
  }

  /// Keeps the confirmed pages of an unfinished scan. Pass an empty list to
  /// remove the draft. Returns false when the pages are too big to keep.
  static Future<bool> saveDraft(String owner, List<Uint8List> pages) async {
    final p = await _prefs();
    if (p == null) return false;
    if (pages.isEmpty) {
      await p.remove(_draftKey);
      return true;
    }
    final total = pages.fold<int>(0, (n, b) => n + b.length);
    if (total > maxDraftBytes) return false;
    await p.setString(
      _draftKey,
      jsonEncode({
        'owner': owner,
        'pages': [for (final b in pages) base64Encode(b)],
      }),
    );
    return true;
  }

  static Future<List<Uint8List>> loadDraft(String owner) async {
    final p = await _prefs();
    final raw = p?.getString(_draftKey);
    if (raw == null) return const [];
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      if (m['owner'] != owner) return const [];
      return [
        for (final s in (m['pages'] as List).cast<String>()) base64Decode(s),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> clearDraft() async {
    final p = await _prefs();
    await p?.remove(_draftKey);
  }

  /// Forget everything (sign-out, finished scan).
  static Future<void> clearAll() async {
    final p = await _prefs();
    await p?.remove(_markerKey);
    await p?.remove(_draftKey);
  }
}

/// The three calls this store needs, over preferences or a test map.
class _Store {
  _Store.prefs(SharedPreferences p)
    : getString = p.getString,
      setString = ((k, v) async {
        await p.setString(k, v);
      }),
      remove = ((k) async {
        await p.remove(k);
      });

  _Store.memory(Map<String, String> m)
    : getString = ((k) => m[k]),
      setString = ((k, v) async {
        m[k] = v;
      }),
      remove = ((k) async {
        m.remove(k);
      });

  final String? Function(String key) getString;
  final Future<void> Function(String key, String value) setString;
  final Future<void> Function(String key) remove;
}
