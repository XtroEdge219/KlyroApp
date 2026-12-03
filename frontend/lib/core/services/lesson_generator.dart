import '../../models/models.dart';

/// How the teacher wants the lesson to be delivered.
enum LessonStyle { lecture, inquiry, handsOn }

extension LessonStyleLabel on LessonStyle {
  String get label => switch (this) {
    LessonStyle.lecture => 'Lecture',
    LessonStyle.inquiry => 'Inquiry',
    LessonStyle.handsOn => 'Hands-on',
  };

  String get activityTitle => switch (this) {
    LessonStyle.lecture => 'Independent practice',
    LessonStyle.inquiry => 'Group inquiry',
    LessonStyle.handsOn => 'Hands-on activity',
  };
}

enum _Domain { physics, maths, biology, cs, generic }

class _DomainText {
  final String lab;
  final String watch;
  final List<String> objectives;
  final List<String> hooks;
  final List<String> direct;
  final List<String> guided;

  const _DomainText({
    required this.lab,
    required this.watch,
    required this.objectives,
    required this.hooks,
    required this.direct,
    required this.guided,
  });
}

/// Deterministic, offline lesson-plan builder. The same inputs always give the
/// same plan; [variant] rotates the wording so "Regenerate" can offer another
/// version without any network call.
class LessonGenerator {
  LessonGenerator._();

  static const int minMinutes = 20;
  static const int maxMinutes = 120;

  /// Share of the lesson (percent) for Hook, Direct, Guided, Activity, Exit.
  static List<int> _weights(LessonStyle s) => switch (s) {
    LessonStyle.lecture => const [10, 35, 20, 25, 10],
    LessonStyle.inquiry => const [12, 18, 20, 40, 10],
    LessonStyle.handsOn => const [10, 18, 17, 45, 10],
  };

  /// Splits [total] minutes across five sections so the parts add up exactly
  /// (every section gets at least 3 minutes).
  static List<int> allocateMinutes(int total, LessonStyle style) {
    final w = _weights(style);
    final raw = [for (final p in w) total * p / 100];
    final mins = [for (final r in raw) r.floor()];
    var left = total - mins.fold<int>(0, (a, b) => a + b);
    final order = List<int>.generate(w.length, (i) => i)
      ..sort((a, b) {
        final c = (raw[b] - mins[b]).compareTo(raw[a] - mins[a]);
        return c != 0 ? c : a.compareTo(b);
      });
    var k = 0;
    while (left > 0) {
      mins[order[k % order.length]]++;
      left--;
      k++;
    }
    // Enforce the floor by borrowing from the longest section.
    for (var i = 0; i < mins.length; i++) {
      while (mins[i] < 3) {
        var big = 0;
        for (var j = 1; j < mins.length; j++) {
          if (mins[j] > mins[big]) big = j;
        }
        mins[big]--;
        mins[i]++;
      }
    }
    return mins;
  }

  static _Domain _detect(String topic, String subject) {
    final t = topic.toLowerCase();
    final s = subject.toLowerCase();
    bool has(List<String> keys, String text) => keys.any(text.contains);

    const physics = [
      'wave',
      'force',
      'energy',
      'motion',
      'newton',
      'electric',
      'magnet',
      'light',
      'optic',
      'momentum',
      'gravity',
      'heat',
      'thermo',
      'kinemat',
      'circuit',
      'velocity',
      'acceleration',
      'pressure',
      'sound',
      'physics',
    ];
    const maths = [
      'algebra',
      'equation',
      'calculus',
      'integral',
      'integrat',
      'deriv',
      'geometry',
      'trigonometr',
      'fraction',
      'function',
      'probabilit',
      'statistic',
      'matri',
      'number',
      'polynomial',
      'quadratic',
      'vector',
      'math',
    ];
    const bio = [
      'cell',
      'mitosis',
      'meiosis',
      'dna',
      'gene',
      'photosynth',
      'respirat',
      'ecosystem',
      'evolution',
      'organ',
      'enzyme',
      'mitochond',
      'protein',
      'biology',
      'bacteria',
    ];
    const cs = [
      'algorithm',
      'program',
      'code',
      'coding',
      'loop',
      'variable',
      'data structure',
      'array',
      'recursion',
      'sorting',
      'network',
      'database',
      'python',
      'software',
      'computer',
    ];

    if (has(physics, t)) return _Domain.physics;
    if (has(maths, t)) return _Domain.maths;
    if (has(bio, t)) return _Domain.biology;
    if (has(cs, t)) return _Domain.cs;
    if (has(['physics'], s)) return _Domain.physics;
    if (has(['math'], s)) return _Domain.maths;
    if (has(['bio'], s)) return _Domain.biology;
    if (has(['computer', 'cs', 'program'], s)) return _Domain.cs;
    return _Domain.generic;
  }

  static const Map<_Domain, _DomainText> _text = {
    _Domain.physics: _DomainText(
      lab: 'measurement task with simple equipment',
      watch: 'Watch for mixed-up units and sign conventions.',
      objectives: [
        'Define the key quantities in {t} and state their units.',
        'Apply the relevant equations to solve problems on {t}.',
        'Explain {t} using a labelled diagram and a real-world example.',
      ],
      hooks: [
        'Run a short demonstration related to {t}. Students predict what will happen before you reveal it; record predictions on the board.',
        'Pose a real-world puzzle about {t}: why does it behave this way? Students vote on an explanation with a show of hands.',
        'Show a graph about {t} with the axis labels hidden. Students suggest what each axis and feature must represent.',
      ],
      direct: [
        'Introduce the quantities, units and equations for {t}. Work one example on the board, labelling every step and unit.',
        'Build {t} from the demonstration: draw the model, derive the main relationship, then check it against a worked numerical example.',
        'Walk through {t} with two contrasting examples, one conceptual and one numerical, pausing to ask students to predict the next step.',
      ],
      guided: [
        'Pairs solve two scaffolded problems on {t}; circulate and check units, diagrams and sign conventions.',
        'Students complete a partly worked solution on {t}, filling in the missing steps, then compare with a neighbour.',
        'Mini whiteboards: pose four short {t} questions of rising difficulty and review answers together after each.',
      ],
    ),
    _Domain.maths: _DomainText(
      lab: 'card-sort and modelling task',
      watch: 'Watch for skipped steps and sign errors in working.',
      objectives: [
        'Recall the definitions and notation used for {t}.',
        'Carry out the standard method for {t} accurately, showing each step.',
        'Choose and justify a method when {t} appears in an unfamiliar problem.',
      ],
      hooks: [
        'Put one surprising problem on the board that needs {t}. Students try it for two minutes and share what they got stuck on.',
        'Show two worked solutions to a {t} problem, one with a hidden error. Students spot which is wrong and why.',
        'Start with a quick pattern-spotting task that leads naturally into {t}.',
      ],
      direct: [
        'Model the method for {t} with a worked example, thinking aloud at each decision. Then repeat with a variation.',
        'Introduce the rule behind {t}, show why it works with a small case, then apply it to a harder example.',
        'Compare two methods for {t}, discuss when each is efficient, and write the key steps as a checklist.',
      ],
      guided: [
        'Students attempt three graded {t} questions in pairs; you check the first line of working for each.',
        'Worked-example fading: the first {t} question is fully worked, the second half worked, the third blank.',
        'Mini whiteboards: students show working for four {t} questions and you correct misconceptions on the spot.',
      ],
    ),
    _Domain.biology: _DomainText(
      lab: 'model-building or microscope task',
      watch: 'Watch for confusing structure with function.',
      objectives: [
        'Name the main structures or stages involved in {t}.',
        'Explain how structure relates to function in {t}.',
        'Use correct scientific vocabulary to describe {t} in a short written answer.',
      ],
      hooks: [
        'Show an image or short clip connected to {t} and ask: what do you notice, and what do you wonder? Collect questions on the board.',
        'Pose an everyday-life question about {t}, then have students write a one-sentence hypothesis.',
        'Hand out an unlabelled diagram about {t}; students guess the parts before the lesson reveals them.',
      ],
      direct: [
        'Present {t} step by step with a clear diagram, naming each structure or stage and its role.',
        'Use an analogy to introduce {t}, then replace the analogy with the accurate terms and a labelled diagram.',
        'Sequence the stages of {t} on the board, linking each to what students saw in the hook.',
      ],
      guided: [
        'Students label and annotate a diagram of {t} in pairs, then explain it to another pair.',
        'Give a sorting task on {t}: match terms, descriptions and diagrams, then check answers as a class.',
        'Students complete a table on {t} with columns for what, where and why, with sentence starters provided.',
      ],
    ),
    _Domain.cs: _DomainText(
      lab: 'unplugged or live coding task',
      watch: 'Watch for off-by-one errors and unclear variable names.',
      objectives: [
        'Describe the idea behind {t} in plain language.',
        'Trace a short program or algorithm involving {t} by hand.',
        'Write or modify code that uses {t} and test it with sample inputs.',
      ],
      hooks: [
        'Give students a small task to do by hand, such as sorting a row of cards, and ask them to describe the steps. This leads into {t}.',
        'Show a short program that uses {t} and ask students to predict its output before running it.',
        'Show a program with a bug related to {t}; students find the line that is wrong.',
      ],
      direct: [
        'Live-code a small example of {t}, narrating each line, then trace it on the board with a table of variable values.',
        'Explain {t} with a flowchart first, then translate it into code line by line.',
        'Contrast a naive solution with one that uses {t}, and discuss why the second is clearer or faster.',
      ],
      guided: [
        'Pair programming: one student types, one directs, then swap. Task: extend the example on {t}.',
        'Students trace three short snippets on {t} by hand and compare with the actual output.',
        'Give a partly written program on {t} with gaps to fill in; students test it with three inputs.',
      ],
    ),
    _Domain.generic: _DomainText(
      lab: 'practical task',
      watch:
          'Watch for students copying definitions without understanding them.',
      objectives: [
        'Explain the main ideas of {t} in their own words.',
        'Apply what they learned about {t} to a new example.',
        'Evaluate their own understanding of {t} and name one remaining question.',
      ],
      hooks: [
        'Open with a short story, image or question that connects {t} to students’ lives and ask for first reactions.',
        'Run a quick true-or-false poll about {t} to surface what students already believe.',
        'Show an unusual example of {t} and ask students what it has in common with something they already know.',
      ],
      direct: [
        'Introduce the key terms and ideas of {t} with a clear example for each, and summarise them in three bullet points.',
        'Explain {t} in three steps, pausing after each to ask a check-for-understanding question.',
        'Present {t} through a worked example, then ask students to identify the key ideas.',
      ],
      guided: [
        'Pairs complete a structured task on {t} with sentence starters; circulate and prompt with questions.',
        'Students work through a short worked example on {t}, filling in missing steps, then compare answers.',
        'Think, pair, share: pose a question on {t}, give a minute to think, then discuss with a neighbour and share with the class.',
      ],
    ),
  };

  static const Map<LessonStyle, List<String>> _activity = {
    LessonStyle.lecture: [
      'Students work alone on a mixed set of questions on {t}, from routine to challenging. Early finishers write a question of their own. {watch}',
      'Silent practice: a short problem set on {t} with an answer key at the front for self-checking. {watch}',
      'Students complete a one-page practice sheet on {t}, marking their own work in a different colour and noting corrections. {watch}',
    ],
    LessonStyle.inquiry: [
      'In groups of three, students investigate an open question about {t}, plan how to test it and share a one-minute finding. {watch}',
      'Each group gets a different scenario for {t}, decides what evidence is needed and presents a claim with a reason. {watch}',
      'Groups design a small experiment or argument on {t}, then rotate to give feedback on another group’s idea. {watch}',
    ],
    LessonStyle.handsOn: [
      'Students carry out a {lab} on {t} in small groups, record what they find and explain it in two sentences. {watch}',
      'Stations activity: groups rotate through three short {lab} stations on {t}, writing one observation at each. {watch}',
      'Groups build or model something that shows {t} using a {lab}, then explain the result to the class. {watch}',
    ],
  };

  static const List<String> _exit = [
    'Three questions on {t}: one recall, one application and one explain-in-your-own-words. Collect at the door and sort into got it, nearly and not yet.',
    'On a slip of paper students write one thing they learned about {t}, one question they still have and one example of their own.',
    'Two short questions on {t} plus a confidence rating from 1 to 5. Use the results to plan the start of the next lesson.',
  ];

  static const int variantCount = 3;

  static String _fill(String template, String topic, _DomainText d) => template
      .replaceAll('{t}', topic)
      .replaceAll('{lab}', d.lab)
      .replaceAll('{watch}', d.watch);

  /// Builds the complete lesson plan.
  static LessonPlan generate({
    required String id,
    required String topic,
    required String subject,
    required String grade,
    required int durationMinutes,
    LessonStyle style = LessonStyle.lecture,
    String notes = '',
    String? classId,
    DateTime? createdAt,
    int variant = 0,
  }) {
    final cleanTopic = topic.trim();
    final title = cleanTopic.isEmpty
        ? 'Untitled lesson'
        : cleanTopic[0].toUpperCase() + cleanTopic.substring(1);
    final d = _text[_detect(cleanTopic, subject)]!;
    final dur = durationMinutes.clamp(minMinutes, maxMinutes);

    final objectives = <String>[
      for (final o in d.objectives) _fill(o, cleanTopic, d),
      for (final line in notes.split('\n'))
        if (line.trim().isNotEmpty) _cleanNote(line),
    ];

    return LessonPlan(
      id: id,
      title: title,
      subject: subject,
      grade: grade,
      durationMinutes: dur,
      objectives: objectives,
      sections: buildSections(
        topic: cleanTopic,
        subject: subject,
        grade: grade,
        durationMinutes: dur,
        style: style,
        variant: variant,
      ),
      createdAt: createdAt ?? DateTime.now(),
      classId: classId,
    );
  }

  static String _cleanNote(String line) {
    var s = line.trim().replaceFirst(RegExp(r'^[-*•]\s*'), '');
    if (s.isEmpty) return s;
    s = s[0].toUpperCase() + s.substring(1);
    return RegExp(r'[.!?]$').hasMatch(s) ? s : '$s.';
  }

  /// The five timed sections only (used by [generate] and [regenerate]).
  static List<LessonSection> buildSections({
    required String topic,
    required String subject,
    required String grade,
    required int durationMinutes,
    required LessonStyle style,
    int variant = 0,
  }) {
    final d = _text[_detect(topic, subject)]!;
    final mins = allocateMinutes(durationMinutes, style);
    String pick(List<String> options) =>
        _fill(options[variant % options.length], topic, d);

    final bodies = [
      pick(d.hooks),
      '${pick(d.direct)} Pitch the language for $grade.',
      pick(d.guided),
      pick(_activity[style]!),
      pick(_exit),
    ];
    final titles = [
      'Hook',
      'Direct instruction',
      'Guided practice',
      style.activityTitle,
      'Exit ticket',
    ];
    return [
      for (var i = 0; i < 5; i++)
        LessonSection(title: titles[i], minutes: mins[i], body: bodies[i]),
    ];
  }

  /// Reads the delivery style back from a plan (via its activity section).
  static LessonStyle styleOf(LessonPlan plan) {
    for (final s in plan.sections) {
      for (final st in LessonStyle.values) {
        if (s.title == st.activityTitle) return st;
      }
    }
    return LessonStyle.lecture;
  }

  /// Returns [plan] with freshly worded sections. The result always differs
  /// from the current wording; the objectives and metadata are kept.
  static LessonPlan regenerate(LessonPlan plan) {
    final style = styleOf(plan);
    final topic = plan.title;
    String signature(List<LessonSection> s) =>
        s.map((e) => '${e.title}|${e.minutes}|${e.body}').join('\n');
    final current = signature(plan.sections);
    List<LessonSection> variantSections(int v) => buildSections(
      topic: topic,
      subject: plan.subject,
      grade: plan.grade,
      durationMinutes: plan.durationMinutes,
      style: style,
      variant: v,
    );
    var currentIndex = -1;
    for (var v = 0; v < variantCount; v++) {
      if (signature(variantSections(v)) == current) currentIndex = v;
    }
    // Step to the next wording after the one currently in use.
    for (var o = 1; o <= variantCount; o++) {
      final sections = variantSections((currentIndex + o) % variantCount);
      if (signature(sections) != current) {
        return LessonPlan(
          id: plan.id,
          title: plan.title,
          subject: plan.subject,
          grade: plan.grade,
          durationMinutes: plan.durationMinutes,
          objectives: plan.objectives,
          sections: sections,
          createdAt: plan.createdAt,
          classId: plan.classId,
        );
      }
    }
    return plan;
  }
}
