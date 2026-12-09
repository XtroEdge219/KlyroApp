import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/study_ai.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';
import 'package:studybuddy/screens/student/student_library_and_upload.dart';

import 'test_helpers.dart';

const _small = Size(320, 568);

Future<void> _settleToasts(WidgetTester tester) async {
  // Toasts use 2.2s / 3.5s timers; let them finish so no timer stays pending.
  await tester.pump(const Duration(seconds: 4));
}

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(
    f,
    200,
    scrollable: find.byType(Scrollable).first,
  );
}

Future<void> _sendChat(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(CupertinoTextField), text);
  await tester.pump();
  await tester.tap(find.byIcon(CupertinoIcons.arrow_up));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  group('StudyAi', () {
    final doc = AppState().docById('d1')!;

    test('grounded answer with citations when the doc matches', () {
      final r = StudyAi.reply(question: 'Explain superposition', doc: doc);
      expect(r.source, AnswerSource.notes);
      expect(r.citations, isNotEmpty);
      expect(
        r.citations.first,
        startsWith('Physics 101 — Waves & Optics · p. '),
      );
    });

    test('not found when grounded only, general otherwise', () {
      final a = StudyAi.reply(
        question: 'What is integration by parts?',
        doc: doc,
        groundedOnly: true,
      );
      expect(a.source, AnswerSource.notFound);
      final b = StudyAi.reply(
        question: 'What is integration by parts?',
        doc: doc,
        groundedOnly: false,
      );
      expect(b.source, AnswerSource.general);
      expect(b.text, contains('u dv'));
    });

    test('topic extraction and summary from pasted text', () {
      const text =
          'Photosynthesis converts light into chemical energy. '
          'Chlorophyll absorbs light in the chloroplast. Plants release oxygen.';
      expect(StudyAi.summarize(text), contains('Photosynthesis'));
      expect(
        StudyAi.extractTopics(text, title: 'Plant biology'),
        contains('Photosynthesis'),
      );
    });
  });

  group('Home', () {
    testWidgets('renders seeded data and the bell sheet marks all read', (
      tester,
    ) async {
      final state = await pumpApp(tester, const StudentHomeScreen());
      expect(find.text('Jane'), findsOneWidget);
      expect(
        find.textContaining(RegExp('^GOOD (MORNING|AFTERNOON|EVENING)\$')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Open profile'), findsOneWidget);
      expect(find.text('Day streak'), findsOneWidget);
      expect(find.text('Average score'), findsOneWidget);
      expect(find.text('Continue studying'), findsOneWidget);
      expect(find.text('Physics 101 — Waves & Optics'), findsOneWidget);
      expect(state.unreadCount, 2);
      expect(find.text('2'), findsWidgets); // badge

      await _scrollTo(tester, find.text('Waves Practice'));
      expect(find.text('Waves Practice'), findsOneWidget);
      await _scrollTo(tester, find.text('Weakest topics'));
      expect(find.bySemanticsLabel(RegExp(r'^Practice \S')), findsWidgets);

      await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byIcon(CupertinoIcons.bell_fill),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Weekly goal almost there'), findsOneWidget);
      await tester.tap(find.text('Mark all as read'));
      await tester.pumpAndSettle();
      expect(state.unreadCount, 0);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    });

    testWidgets('shows empty states without data and fits 320pt', (
      tester,
    ) async {
      final state = AppState(seed: false);
      await pumpApp(
        tester,
        const StudentHomeScreen(),
        size: _small,
        state: state,
      );
      expect(find.text('Your library is empty'), findsOneWidget);
      await _scrollTo(tester, find.text('No practice yet'));
      await _scrollTo(tester, find.text('No topic data yet'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('seeded home fits 320pt', (tester) async {
      await pumpApp(tester, const StudentHomeScreen(), size: _small);
      await _scrollTo(tester, find.text('Weakest topics'));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('Chat', () {
    testWidgets('send shows reply with source badge and citation sheet', (
      tester,
    ) async {
      final state = await pumpApp(tester, const AiStudyChatScreen(docId: 'd1'));
      expect(find.text('Try asking'), findsOneWidget);
      // An empty box offers voice chat; Send appears once there is text.
      expect(find.bySemanticsLabel('Start voice chat'), findsOneWidget);

      await _sendChat(tester, 'Explain superposition');
      expect(find.text('Explain superposition'), findsOneWidget);
      expect(state.chatFor('d1').length, 1);
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(state.chatFor('d1').length, 2);
      expect(find.textContaining('principle of superposition'), findsOneWidget);
      expect(find.text('From Uploaded Notes'), findsOneWidget);
      final chip = find.textContaining('Physics 101 — Waves & Optics · p.');
      expect(chip, findsWidgets);

      await tester.tap(chip.first);
      await tester.pumpAndSettle();
      expect(find.text('Source'), findsOneWidget);
      expect(find.text('Copy citation'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    });

    testWidgets('copy button under an answer copies it', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final state = await pumpApp(tester, const AiStudyChatScreen(docId: 'd1'));
      await _sendChat(tester, 'Explain superposition');
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();

      // Only answers get the button; the student's own words don't.
      final copy = find.bySemanticsLabel('Copy message');
      expect(copy, findsOneWidget);
      await tester.ensureVisible(copy);
      await tester.pump();
      await tester.tap(copy);
      await tester.pump();
      expect(copied, state.chatFor('d1').last.text);
      // Icon only: a tick replaces the copy icon for a moment, no words.
      expect(find.bySemanticsLabel('Copied'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.checkmark_alt), findsOneWidget);
      expect(find.text('Copy'), findsNothing);

      await tester.pump(const Duration(seconds: 2));
      expect(find.bySemanticsLabel('Copy message'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.doc_on_doc), findsOneWidget);
    });

    testWidgets('quick action creates flashcards', (tester) async {
      final state = await pumpApp(tester, const AiStudyChatScreen(docId: 'd1'));
      final before = state.flashcards.length;
      await _sendChat(tester, 'Explain superposition');
      await tester.pump(const Duration(milliseconds: 900));

      await tester.ensureVisible(find.text('Make flashcards'));
      await tester.pump();
      await tester.tap(find.text('Make flashcards'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.flashcards.length, before + 3);
      expect(find.text('3 flashcards added'), findsOneWidget);
      expect(find.text('View'), findsOneWidget);
      await _settleToasts(tester);

      // Explain simpler adds another answer.
      await tester.ensureVisible(find.text('Explain simpler'));
      await tester.pump();
      await tester.tap(find.text('Explain simpler'));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(state.chatFor('d1').last.text, contains('In simple terms'));
      expect(find.textContaining('In simple terms'), findsWidgets);
      await _settleToasts(tester);
    });

    testWidgets('not found offers general knowledge', (tester) async {
      final state = await pumpApp(tester, const AiStudyChatScreen(docId: 'd1'));
      await _sendChat(tester, 'What is integration by parts?');
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('Not Found in Notes'), findsOneWidget);
      await tester.tap(find.text('Answer from general knowledge').last);
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('General AI Knowledge'), findsOneWidget);
      expect(state.chatFor('d1').last.source, AnswerSource.general);
    });

    testWidgets('clear chat asks for confirmation', (tester) async {
      final state = await pumpApp(tester, const AiStudyChatScreen(docId: 'd1'));
      await _sendChat(tester, 'hello');
      await tester.pump(const Duration(milliseconds: 900));
      expect(state.chatFor('d1'), isNotEmpty);
      await tester.tap(find.bySemanticsLabel('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear chat'));
      await tester.pumpAndSettle();
      expect(find.text('Clear this chat?'), findsOneWidget);
      await tester.tap(find.text('Clear chat').last);
      await tester.pumpAndSettle();
      expect(state.chatFor('d1'), isEmpty);
    });

    // Attaching files, the camera and voice input: study_chat_attach_test.dart.
    testWidgets('attachment sheet offers a file or a photo', (tester) async {
      final state = await pumpApp(tester, const AiStudyChatScreen(docId: 'd1'));
      await tester.tap(find.bySemanticsLabel('Attach a file'));
      await tester.pumpAndSettle();
      expect(find.text('Attach to chat'), findsOneWidget);
      expect(find.text('Choose a file'), findsOneWidget);
      expect(find.text('Choose a photo'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.chatFor('d1'), isEmpty);
    });

    testWidgets('fits 320pt including long citations', (tester) async {
      await pumpApp(tester, const AiStudyChatScreen(docId: 'd1'), size: _small);
      await _sendChat(tester, 'Explain superposition');
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
    });
  });

  group('Library', () {
    testWidgets('search filters and delete asks for confirmation', (
      tester,
    ) async {
      final state = await pumpApp(tester, const MyLibraryScreen());
      expect(find.text('Library'), findsWidgets);
      expect(find.text('Calculus II — Integration Notes'), findsOneWidget);
      expect(find.text('Cell Biology — Lecture Slides'), findsOneWidget);

      await tester.enterText(find.byType(CupertinoSearchTextField), 'calculus');
      await tester.pump();
      expect(find.text('Calculus II — Integration Notes'), findsOneWidget);
      expect(find.text('Cell Biology — Lecture Slides'), findsNothing);

      await tester.enterText(find.byType(CupertinoSearchTextField), 'zzz');
      await tester.pump();
      expect(find.text('No matches'), findsOneWidget);

      await tester.enterText(find.byType(CupertinoSearchTextField), '');
      await tester.pump();
      // Subject filter chips.
      await tester.tap(find.widgetWithText(AppChip, 'Biology'));
      await tester.pump();
      expect(find.text('Cell Biology — Lecture Slides'), findsOneWidget);
      expect(find.text('Calculus II — Integration Notes'), findsNothing);
      await tester.tap(find.widgetWithText(AppChip, 'All'));
      await tester.pump();

      // Delete via long-press action sheet + confirm.
      await tester.longPress(find.text('Cell Biology — Lecture Slides'));
      await tester.pumpAndSettle();
      expect(find.text('Make flashcards'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.textContaining('This removes the document'), findsOneWidget);
      await tester.tap(find.text('Delete').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(state.docs.length, 2);
      expect(state.docById('d3'), isNull);
      await _settleToasts(tester);
    });

    testWidgets('make flashcards from a document', (tester) async {
      final state = await pumpApp(tester, const MyLibraryScreen());
      final before = state.flashcards.length;
      await tester.longPress(find.text('Physics 101 — Waves & Optics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make flashcards'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.flashcards.length, greaterThan(before));
      await _settleToasts(tester);
    });

    testWidgets('empty library shows upload call to action', (tester) async {
      await pumpApp(
        tester,
        const MyLibraryScreen(),
        state: AppState(seed: false),
        size: _small,
      );
      expect(find.text('Your library is empty'), findsOneWidget);
      expect(find.text('Add material'), findsWidgets);
    });

    testWidgets('source shortcuts open the upload form on that source', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const MyLibraryScreen(),
        state: AppState(seed: false),
      );
      await tester.tap(find.bySemanticsLabel('Web link, Articles & pages'));
      await tester.pumpAndSettle();
      expect(find.text('Add to library'), findsOneWidget);
      expect(
        tester.widget<UploadMaterialScreen>(find.byType(UploadMaterialScreen)).initialSource,
        UploadSource.link,
      );
    });

    testWidgets('fits 320pt', (tester) async {
      await pumpApp(tester, const MyLibraryScreen(), size: _small);
      expect(tester.takeException(), isNull);
    });
  });

  group('Upload', () {
    testWidgets('validates, adds a pasted-text doc and processes it', (
      tester,
    ) async {
      final state = await pumpApp(tester, const MyLibraryScreen());
      final before = state.docs.length;

      await tester.tap(find.byIcon(CupertinoIcons.add_circled_solid));
      await tester.pumpAndSettle();
      expect(find.text('Add to library'), findsOneWidget);
      AppButton button() => tester.widget<AppButton>(
        find.widgetWithText(AppButton, 'Add to library'),
      );
      expect(button().onPressed, isNull);

      // Paste text source.
      await tester.tap(find.text('Paste text'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Paste your notes here'),
        'Photosynthesis converts light into chemical energy. Chlorophyll '
        'absorbs light in the chloroplast. Plants release oxygen.',
      );
      await tester.pump();
      // Something to add, but no subject yet: the tap explains instead of
      // doing nothing, and nothing is added.
      expect(button().onPressed, isNotNull);
      await tester.tap(find.text('Add to library'));
      await tester.pumpAndSettle();
      expect(state.docs.length, before);
      expect(
        find.text('Choose a subject so you can find this later.'),
        findsOneWidget,
      );

      // Title validation.
      await tester.enterText(
        find.widgetWithText(
          CupertinoTextField,
          'e.g. Biology Chapter 3 notes',
        ),
        'ab',
      );
      await tester.pump();
      expect(
        find.text('Enter a title of at least 3 characters.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'ab'),
        'Plant biology notes',
      );
      await tester.pump();
      expect(
        find.text('Enter a title of at least 3 characters.'),
        findsNothing,
      );

      final bio = find.widgetWithText(AppChip, 'Biology');
      await _scrollTo(tester, bio);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -160));
      await tester.pump();
      await tester.tap(bio);
      await tester.pump();
      expect(button().onPressed, isNotNull);

      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 600));
      expect(state.docs.length, before + 1);
      final doc = state.docs.first;
      expect(doc.title, 'Plant biology notes');
      expect(doc.subject, 'Biology');
      expect(doc.kind, DocKind.note);
      expect(doc.topics, contains('Photosynthesis'));

      // Processing screen: steps then Done state.
      expect(find.text('Reading document'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Start chatting'), findsOneWidget);
      expect(find.text('Back to library'), findsOneWidget);

      await tester.tap(find.text('Start chatting'));
      await tester.pumpAndSettle();
      expect(find.text('Study chat'), findsOneWidget);
      expect(find.text('Plant biology notes'), findsWidgets);
    });

    testWidgets('upload content starts below the navigation bar', (tester) async {
      await pumpApp(tester, const UploadMaterialScreen());
      final bar = tester.getBottomLeft(find.byType(CupertinoNavigationBar)).dy;
      final top = tester.getTopLeft(find.text('Source')).dy;
      expect(top, greaterThanOrEqualTo(bar));
    });

    testWidgets('upload and processing fit 320pt', (tester) async {
      await pumpApp(tester, const UploadMaterialScreen(), size: _small);
      await tester.tap(find.text('Web link'));
      await tester.pump();
      await tester.tap(find.text('Paste text'));
      await tester.pump();
      expect(tester.takeException(), isNull);

      final state = AppState();
      final doc = state.addDoc(
        title: 'A really long document title that should wrap neatly on a small phone',
        subject: 'Computer Science',
        pages: 12,
        kind: DocKind.pdf,
        summary: 'Short summary.',
        topics: const ['Algorithms', 'Complexity'],
      );
      await pumpApp(
        tester,
        ProcessingStatesScreen(docId: doc.id),
        size: _small,
        state: state,
      );
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Start chatting'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
