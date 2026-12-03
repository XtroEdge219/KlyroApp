import 'package:flutter/cupertino.dart';
import 'package:studybuddy/core/data/question_bank.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/screens/student/student_attempt_review.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';
import 'package:studybuddy/screens/student/student_library_and_upload.dart';
import 'package:studybuddy/screens/student/student_solver_and_mcqs.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';
import 'package:studybuddy/screens/teacher/teacher_analytics.dart';
import 'package:studybuddy/screens/teacher/teacher_home_and_classes.dart';
import 'package:studybuddy/screens/teacher/teacher_lesson_and_assessment.dart';
import 'package:studybuddy/screens/teacher/teacher_lessons.dart';
import 'package:studybuddy/screens/teacher/teacher_omr_and_grading.dart';

/// Developer screen index: opens any screen directly, using the live demo
/// data in [AppState] for ids and models.
class ScreenCatalogPage extends StatelessWidget {
  const ScreenCatalogPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    final classId = state.classes.isEmpty ? null : state.classes.first.id;
    final lessonId = state.lessons.isEmpty ? null : state.lessons.first.id;
    final examId = state.exams.isEmpty ? null : state.exams.first.id;
    final docId = state.docs.isEmpty ? null : state.docs.first.id;
    final attempt = state.attempts.isEmpty ? null : state.attempts.first;
    const config = TestConfig(subject: 'Physics');

    Widget row(
      String title,
      String subtitle,
      Widget? Function() build, {
      bool fullScreen = false,
    }) {
      return AppRow(
        title: title,
        subtitle: subtitle,
        chevron: true,
        onTap: () {
          final page = build();
          if (page == null) {
            AppToast.show(context, 'Nothing to open yet — create one first.');
            return;
          }
          fullScreen ? pushFullScreen(context, page) : pushPage(context, page);
        },
      );
    }

    return AppPage(
      title: 'Screen catalog',
      children: [
        AppSection(
          header: 'Student',
          children: [
            row('Home', 'Dashboard', () => const StudentHomeScreen()),
            row(
              'Study chat',
              'Grounded answers',
              () => AiStudyChatScreen(docId: docId),
            ),
            row('Library', 'Documents', () => const MyLibraryScreen()),
            row(
              'Upload material',
              'Add a document',
              () => const UploadMaterialScreen(),
            ),
            row(
              'Processing',
              'Indexing stages',
              () => docId == null ? null : ProcessingStatesScreen(docId: docId),
            ),
            row(
              'Problem solver',
              'Enter a problem',
              () => const SolveProblemInputScreen(),
            ),
            row(
              'Problem solution',
              'Step-by-step',
              () => const ProblemSolutionScreen(problem: '2x + 6 = 14'),
            ),
            row(
              'MCQ setup',
              'Practice options',
              () => const GenerateMcqsSetupScreen(),
            ),
            row(
              'MCQ practice',
              'Five physics questions',
              () => McqPracticeScreen(
                title: 'Physics practice',
                questions: QuestionBank.pick(
                  subject: 'Physics',
                  count: 5,
                  seed: 1,
                ),
              ),
              fullScreen: true,
            ),
            row(
              'Attempt results',
              'Latest attempt',
              () => attempt == null
                  ? null
                  : AttemptResultsScreen(attempt: attempt),
            ),
            row(
              'Attempt review',
              'Latest attempt',
              () => attempt == null
                  ? null
                  : AttemptReviewScreen(attempt: attempt),
            ),
            row(
              'Create test',
              'Mock exam setup',
              () => const CreateTestScreen(),
            ),
            row(
              'Test instructions',
              'Rules before starting',
              () => const TestInstructionsScreen(config: config),
            ),
            row(
              'Test taking',
              'Timed mock test',
              () => const TestTakingScreen(config: config),
              fullScreen: true,
            ),
            row(
              'Flashcards',
              'Deck review',
              () => const FlashcardsDeckScreen(),
            ),
            row(
              'Attempt history',
              'Past attempts',
              () => const AttemptHistoryScreen(),
            ),
            row(
              'Profile & settings',
              'Account',
              () => const ProfileAndSettingsScreen(),
            ),
          ],
        ),
        AppSection(
          header: 'Teacher',
          children: [
            row('Home', 'Dashboard', () => const TeacherHomeScreen()),
            row('Classes', 'All sections', () => const ClassesListScreen()),
            row(
              'Class detail',
              'Roster and exams',
              () =>
                  classId == null ? null : ClassDetailScreen(classId: classId),
            ),
            row('Lessons', 'Lesson plans', () => const LessonsScreen()),
            row(
              'Create lesson plan',
              '5E generator',
              () => CreateLessonPlanScreen(classId: classId),
            ),
            row(
              'Generated lesson',
              'First saved plan',
              () => lessonId == null
                  ? null
                  : GeneratedLessonScreen(lessonId: lessonId),
            ),
            row('Exams', 'All assessments', () => const ExamsListScreen()),
            row(
              'Assessment setup',
              'Generator',
              () => AssessmentGeneratorSetupScreen(classId: classId),
            ),
            row(
              'Assessment editor',
              'First exam',
              () => examId == null
                  ? null
                  : AssessmentEditorScreen(examId: examId),
            ),
            row(
              'Sets & OMR studio',
              'Print-ready sets',
              () => examId == null
                  ? null
                  : ExamBrandingSetsStudioScreen(examId: examId),
            ),
            row(
              'Submissions & grading',
              'Review scans',
              () => examId == null
                  ? null
                  : ExamSubmissionsAiGradingScreen(examId: examId),
            ),
            row(
              'Reports',
              'Class analytics',
              () => const TeacherAnalyticsReportsScreen(),
            ),
            row('Profile', 'Account', () => const TeacherProfileScreen()),
          ],
        ),
      ],
    );
  }
}
