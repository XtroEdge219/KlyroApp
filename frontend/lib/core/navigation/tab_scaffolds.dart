import 'package:flutter/cupertino.dart';
import 'package:studybuddy/core/navigation/tab_nav.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';
import 'package:studybuddy/screens/student/student_library_and_upload.dart';
import 'package:studybuddy/screens/student/student_solver_and_mcqs.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';
import 'package:studybuddy/screens/teacher/teacher_analytics.dart';
import 'package:studybuddy/screens/teacher/teacher_home_and_classes.dart';
import 'package:studybuddy/screens/teacher/teacher_lesson_and_assessment.dart';
import 'package:studybuddy/screens/teacher/teacher_lessons.dart';

class _TabShell extends StatefulWidget {
  final List<GlassTabItem> tabs;
  final List<WidgetBuilder> pages;

  const _TabShell({required this.tabs, required this.pages});

  @override
  State<_TabShell> createState() => _TabShellState();
}

class _TabShellState extends State<_TabShell>
    with SingleTickerProviderStateMixin {
  late final List<GlobalKey<NavigatorState>> _navKeys = [
    for (var i = 0; i < widget.pages.length; i++) GlobalKey<NavigatorState>(),
  ];
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );
  int _index = 0;

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  void _select(int i) {
    if (i == _index) {
      // Tapping the active tab returns to its root, like UITabBarController.
      _navKeys[i].currentState?.popUntil((r) => r.isFirst);
      return;
    }
    setState(() => _index = i);
    _fade.forward(from: 0.35);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboardOpen = mq.viewInsets.bottom > 0;
    final reserved = GlassTabBar.height + GlassTabBar.gap + mq.padding.bottom;
    final content = MediaQuery(
      data: mq.copyWith(
        padding: mq.padding.copyWith(
          bottom: keyboardOpen ? mq.padding.bottom : reserved,
        ),
      ),
      child: FadeTransition(
        opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOut),
        child: IndexedStack(
          index: _index,
          children: [
            for (var i = 0; i < widget.pages.length; i++)
              CupertinoTabView(
                navigatorKey: _navKeys[i],
                builder: widget.pages[i],
              ),
          ],
        ),
      ),
    );

    return TabNav(
      currentIndex: _index,
      goTo: _select,
      child: Stack(
        children: [
          Positioned.fill(child: content),
          Positioned(
            left: 0,
            right: 0,
            bottom: GlassTabBar.gap + mq.padding.bottom,
            child: IgnorePointer(
              ignoring: keyboardOpen,
              child: AnimatedSlide(
                offset: keyboardOpen ? const Offset(0, 2) : Offset.zero,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                child: GlassTabBar(
                  items: widget.tabs,
                  currentIndex: _index,
                  onTap: _select,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Student shell: Home · Library · Solver · Practice · Profile.
class StudentMainTabScaffold extends StatelessWidget {
  const StudentMainTabScaffold({super.key});

  @override
  Widget build(BuildContext context) {
    return _TabShell(
      tabs: const [
        GlassTabItem('Home', CupertinoIcons.house, CupertinoIcons.house_fill),
        GlassTabItem('Library', CupertinoIcons.book, CupertinoIcons.book_fill),
        GlassTabItem(
          'Solver',
          CupertinoIcons.function,
          CupertinoIcons.function,
        ),
        GlassTabItem(
          'Practice',
          CupertinoIcons.checkmark_circle,
          CupertinoIcons.checkmark_circle_fill,
        ),
        GlassTabItem(
          'Profile',
          CupertinoIcons.person_crop_circle,
          CupertinoIcons.person_crop_circle_fill,
        ),
      ],
      pages: [
        (_) => const StudentHomeScreen(),
        (_) => const MyLibraryScreen(),
        (_) => const SolveProblemInputScreen(),
        (_) => const GenerateMcqsSetupScreen(),
        (_) => const ProfileAndSettingsScreen(),
      ],
    );
  }
}

/// Teacher shell: Home · Classes · Lessons · Exams · Reports.
class TeacherMainTabScaffold extends StatelessWidget {
  const TeacherMainTabScaffold({super.key});

  @override
  Widget build(BuildContext context) {
    return _TabShell(
      tabs: const [
        GlassTabItem(
          'Home',
          CupertinoIcons.rectangle_grid_2x2,
          CupertinoIcons.rectangle_grid_2x2_fill,
        ),
        GlassTabItem(
          'Classes',
          CupertinoIcons.person_2,
          CupertinoIcons.person_2_fill,
        ),
        GlassTabItem(
          'Lessons',
          CupertinoIcons.doc_text,
          CupertinoIcons.doc_text_fill,
        ),
        GlassTabItem(
          'Exams',
          CupertinoIcons.doc_checkmark,
          CupertinoIcons.doc_checkmark_fill,
        ),
        GlassTabItem(
          'Reports',
          CupertinoIcons.chart_bar,
          CupertinoIcons.chart_bar_fill,
        ),
      ],
      pages: [
        (_) => const TeacherHomeScreen(),
        (_) => const ClassesListScreen(),
        (_) => const LessonsScreen(),
        (_) => const ExamsListScreen(),
        (_) => const TeacherAnalyticsReportsScreen(),
      ],
    );
  }
}
