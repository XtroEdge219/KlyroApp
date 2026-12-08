import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/data/question_bank.dart';
import 'package:studybuddy/core/widgets/topic_icon.dart';

void main() {
  test('report topics get their own icons', () {
    expect(TopicGlyph.of('Mechanics'), TopicGlyph.gear);
    expect(TopicGlyph.of('Electricity'), TopicGlyph.bolt);
    expect(TopicGlyph.of('Energy'), TopicGlyph.battery);
    expect(TopicGlyph.of('Waves'), TopicGlyph.waves);
    expect(TopicGlyph.of('Thermodynamics'), TopicGlyph.heat);
    expect(TopicGlyph.of('Plant Biology'), TopicGlyph.leaf);
    expect(TopicGlyph.of('Something new'), TopicGlyph.book);
  });

  test('every question-bank topic has a specific icon', () {
    for (final subject in QuestionBank.subjects) {
      for (final topic in QuestionBank.topicsFor(subject)) {
        expect(TopicGlyph.of(topic), isNot(TopicGlyph.book), reason: topic);
      }
    }
  });

  testWidgets('every glyph paints', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Wrap(
          children: [
            for (final g in TopicGlyph.values)
              SizedBox.square(
                dimension: 24,
                child: CustomPaint(
                  painter: TopicGlyphPainter(g, const Color(0xFF000000)),
                ),
              ),
            const TopicIcon('Waves'),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
