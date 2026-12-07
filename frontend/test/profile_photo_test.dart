import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/avatar_service.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/widgets/app_loader.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/shared/profile_photo.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';

import 'test_helpers.dart';

/// A real PNG of the given size, drawn in-process.
Future<Uint8List> _png(int w, int h) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF16A34A),
  );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

class _FakePicker implements AvatarPicker {
  Uint8List? next;
  int calls = 0;

  @override
  Future<Uint8List?> pick() async {
    calls++;
    return next;
  }
}

const _pngMagic = [0x89, 0x50, 0x4e, 0x47];

void main() {
  late _FakePicker picker;
  setUp(() {
    picker = _FakePicker();
    AvatarPicker.instance = picker;
  });
  tearDown(() => AvatarPicker.instance = const PlatformAvatarPicker());

  group('prepareAvatar', () {
    testWidgets('crops to a square, caps the size and outputs PNG', (tester) async {
      await tester.runAsync(() async {
        final out = await prepareAvatar(await _png(1600, 900));
        expect(out.sublist(0, 4), _pngMagic);
        final img = (await (await ui.instantiateImageCodec(out)).getNextFrame()).image;
        expect(img.width, 512);
        expect(img.height, 512);
        expect(out.length, lessThanOrEqualTo(AvatarLimits.maxUploadBytes));
      });
    });

    testWidgets('never scales a small photo up', (tester) async {
      await tester.runAsync(() async {
        final out = await prepareAvatar(await _png(100, 60));
        final img = (await (await ui.instantiateImageCodec(out)).getNextFrame()).image;
        expect([img.width, img.height], [60, 60]);
      });
    });

    testWidgets('refuses files that are not images', (tester) async {
      await tester.runAsync(() async {
        await expectLater(
          prepareAvatar(Uint8List.fromList(utf8.encode('hello, not a picture'))),
          throwsA(isA<AvatarException>()),
        );
        await expectLater(prepareAvatar(Uint8List(0)), throwsA(isA<AvatarException>()));
      });
    });
  });

  group('AppState', () {
    test('offline: set, remove, and sign-out clears', () async {
      final s = AppState();
      s.signIn(const UserProfile(name: 'Jane Doe', email: 'j@x.y', role: UserRole.student));
      expect(s.avatarImage, isNull);
      await s.setAvatar(Uint8List.fromList([1, 2, 3]));
      expect(s.avatar, [1, 2, 3]);
      expect(s.avatarImage, isNotNull);
      await s.removeAvatar();
      expect(s.avatarImage, isNull);

      await s.setAvatar(Uint8List.fromList([9]));
      s.signOut();
      expect(s.avatarImage, isNull, reason: 'the next person must not inherit it');
    });

    test('server account: uploads, downloads on sign-in, keeps old photo on failure', () async {
      final calls = <String>[];
      var stored = Uint8List.fromList([7, 7, 7]);
      var failUpload = false;
      final client = MockClient((http.Request r) async {
        calls.add('${r.method} ${r.url.path}');
        http.Response json(Object b, [int c = 200]) =>
            http.Response(jsonEncode(b), c, headers: {'content-type': 'application/json'});
        if (r.url.path == '/api/bootstrap') {
          return json({
            'user': {
              'name': 'Ada',
              'email': 'a@b.c',
              'role': 'student',
              'avatarUpdatedAt': '2026-01-01T00:00:00.000Z',
            },
          });
        }
        if (r.url.path == '/api/me/avatar' && r.method == 'GET') {
          return http.Response.bytes(stored, 200, headers: {'content-type': 'image/png'});
        }
        if (r.url.path == '/api/me/avatar' && r.method == 'PUT') {
          if (failUpload) {
            return json({'error': {'code': 'too_large', 'message': 'That picture is too large.'}}, 413);
          }
          expect(r.headers['content-type'], 'application/octet-stream');
          stored = r.bodyBytes;
          return json({'avatarUpdatedAt': '2026-02-01T00:00:00.000Z'});
        }
        if (r.url.path == '/api/me/avatar' && r.method == 'DELETE') return json({'ok': true});
        return json({'error': {'code': 'not_found', 'message': 'nope'}}, 404);
      });
      final api = ApiClient(baseUrl: 'http://t', client: client, tokenStore: MemoryTokenStore());
      await api.setSession('a', 'r');
      final s = AppState(seed: false, api: api);
      s.signIn(const UserProfile(name: 'Ada', email: 'a@b.c', role: UserRole.student));
      for (var i = 0; i < 100; i++) {
        await Future<void>.value();
      }
      expect(s.avatar, [7, 7, 7], reason: 'loaded from the server on sign-in');

      await s.setAvatar(Uint8List.fromList([4, 5, 6]));
      expect(stored, [4, 5, 6]);
      expect(s.avatar, [4, 5, 6]);

      failUpload = true;
      await expectLater(
        s.setAvatar(Uint8List.fromList([8, 8])),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 413)),
      );
      expect(s.avatar, [4, 5, 6], reason: 'failed upload leaves the old photo');

      await s.removeAvatar();
      expect(s.avatarImage, isNull);
      expect(calls, contains('DELETE /api/me/avatar'));
    });

    // The "server": one stored picture that outlives every AppState below.
    Future<ApiClient> serverWith({
      required Uint8List Function() stored,
      Future<void> Function()? beforeGet,
      void Function(Uint8List)? onPut,
    }) async {
      final client = MockClient((http.Request r) async {
        http.Response json(Object b, [int c = 200]) =>
            http.Response(jsonEncode(b), c, headers: {'content-type': 'application/json'});
        if (r.url.path == '/api/bootstrap') {
          return json({
            'user': {
              'name': 'Ada',
              'email': 'a@b.c',
              'role': 'student',
              'avatarUpdatedAt': '2026-01-01T00:00:00.000Z',
            },
          });
        }
        if (r.url.path == '/api/me/avatar' && r.method == 'GET') {
          await beforeGet?.call();
          return http.Response.bytes(stored(), 200, headers: {'content-type': 'image/png'});
        }
        if (r.url.path == '/api/me/avatar' && r.method == 'PUT') {
          onPut?.call(r.bodyBytes);
          return json({'avatarUpdatedAt': '2026-02-01T00:00:00.000Z'});
        }
        return json({'error': {'code': 'not_found', 'message': 'nope'}}, 404);
      });
      final api = ApiClient(baseUrl: 'http://t', client: client, tokenStore: MemoryTokenStore());
      await api.setSession('a', 'r');
      return api;
    }

    Future<void> settle() async {
      for (var i = 0; i < 100; i++) {
        await Future<void>.value();
      }
    }

    const ada = UserProfile(name: 'Ada', email: 'a@b.c', role: UserRole.student);

    test('an upload survives a restart and a second device (new AppState, same account)', () async {
      var stored = Uint8List.fromList([1]);
      final api = await serverWith(stored: () => stored, onPut: (b) => stored = b);

      final first = AppState(seed: false, api: api);
      first.signIn(ada);
      await settle();
      await first.setAvatar(Uint8List.fromList([4, 5, 6]));
      first.signOut();
      expect(first.avatar, isNull);

      // "Reopen the app" / "log in on another phone": nothing local carries over.
      await api.setSession('a', 'r');
      final second = AppState(seed: false, api: api);
      second.signIn(ada);
      await settle();
      expect(second.avatar, [4, 5, 6], reason: 'loaded from the server, not from memory');
    });

    test('sign-in does not wait for the picture; a spinner shows while it downloads', () async {
      final gate = Completer<void>();
      final api = await serverWith(
        stored: () => Uint8List.fromList([7, 7]),
        beforeGet: () => gate.future,
      );
      final s = AppState(seed: false, api: api);
      s.signIn(ada);
      await settle();
      expect(s.user, isNotNull, reason: 'signed in while the photo is still on its way');
      expect(s.avatar, isNull);
      expect(s.avatarLoading, isTrue);

      gate.complete();
      await settle();
      expect(s.avatar, [7, 7]);
      expect(s.avatarLoading, isFalse);
    });

    test('a slow download never overwrites a photo uploaded in the meantime', () async {
      final gate = Completer<void>();
      final api = await serverWith(
        stored: () => Uint8List.fromList([1, 1]),
        beforeGet: () => gate.future,
      );
      final s = AppState(seed: false, api: api);
      s.signIn(ada);
      await settle();
      await s.setAvatar(Uint8List.fromList([9, 9]));
      gate.complete();
      await settle();
      expect(s.avatar, [9, 9]);
      expect(s.avatarLoading, isFalse);
    });

    test('other people\'s pictures are cached per version', () async {
      var fetches = 0;
      final client = MockClient((r) async {
        if (r.url.path.startsWith('/api/avatars/')) {
          fetches++;
          return http.Response.bytes([1, 2], 200);
        }
        return http.Response(jsonEncode({'user': {'name': 'T', 'email': 't@x.y', 'role': 'teacher'}}), 200,
            headers: {'content-type': 'application/json'});
      });
      final api = ApiClient(baseUrl: 'http://t', client: client, tokenStore: MemoryTokenStore());
      await api.setSession('a', 'r');
      final s = AppState(seed: false, api: api);
      final v1 = DateTime.utc(2026, 1, 1);
      expect(await s.userAvatar('u1', null), isNull);
      expect(await s.userAvatar('u1', v1), [1, 2]);
      expect(await s.userAvatar('u1', v1), [1, 2]);
      expect(fetches, 1);
      await s.userAvatar('u1', DateTime.utc(2026, 2, 1)); // new version → refetch
      expect(fetches, 2);
    });
  });

  group('AppAvatar', () {
    testWidgets('shows a spinner over the initials while the photo loads', (tester) async {
      await tester.pumpWidget(
        const CupertinoApp(home: Center(child: AppAvatar('AL', size: 80, loading: true))),
      );
      expect(find.text('AL'), findsOneWidget);
      expect(find.byType(AppSpinner), findsOneWidget);
    });

    testWidgets('unreadable image bytes fall back to the initials', (tester) async {
      await tester.pumpWidget(
        CupertinoApp(
          home: Center(
            child: AppAvatar('AL', size: 80, image: MemoryImage(Uint8List.fromList([1, 2, 3]))),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('AL'), findsOneWidget, reason: 'initials sit underneath the photo');
    });
  });

  group('screens', () {
    testWidgets('tapping the profile avatar opens the viewer; upload shows the photo', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      expect(state.avatarImage, isNull);

      await tester.tap(find.byType(ProfileAvatar));
      await tester.pumpAndSettle();
      expect(find.text('Profile photo'), findsOneWidget);
      expect(find.byKey(const Key('photo-large')), findsOneWidget);
      expect(find.text('Upload from device'), findsOneWidget);
      expect(find.text('Remove photo'), findsNothing);

      picker.next = await tester.runAsync(() => _png(300, 200));
      await tester.tap(find.text('Upload from device'));
      // Image decoding runs on the real event loop; give it time between frames.
      for (var i = 0; i < 40 && state.avatarImage == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(picker.calls, 1);
      expect(state.avatarImage, isNotNull);
      expect(find.text('Upload a new photo'), findsOneWidget);
      expect(find.text('Remove photo'), findsOneWidget);
      final large = tester.widget<AppAvatar>(find.byKey(const Key('photo-large')));
      expect(large.image, isNotNull);
      await tester.pump(const Duration(seconds: 5)); // toast timers
    });

    testWidgets('a file that is not an image shows a clear message', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      await tester.tap(find.byType(ProfileAvatar));
      await tester.pumpAndSettle();

      picker.next = Uint8List.fromList(utf8.encode('just text'));
      await tester.tap(find.text('Upload from device'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      expect(find.textContaining('isn’t a photo we can read'), findsOneWidget);
      expect(state.avatarImage, isNull);
    });

    testWidgets('cancelling the chooser changes nothing', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      await tester.tap(find.byType(ProfileAvatar));
      await tester.pumpAndSettle();
      picker.next = null;
      await tester.tap(find.text('Upload from device'));
      await tester.pumpAndSettle();
      expect(state.avatarImage, isNull);
      expect(find.text('Upload from device'), findsOneWidget);
    });

    testWidgets('removing the photo asks first and restores the initials', (tester) async {
      final s = AppState();
      s.signIn(const UserProfile(name: 'Jane Doe', email: 'j@x.y', role: UserRole.student));
      final png = await tester.runAsync(() => _png(64, 64));
      await tester.runAsync(() => s.setAvatar(png!));
      await pumpApp(tester, const ProfileAndSettingsScreen(), state: s);

      await tester.tap(find.byType(ProfileAvatar));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();

      expect(s.avatarImage, isNull);
      expect(find.text('Upload from device'), findsOneWidget);
    });
  });
}
