import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/widgets/resettable_slider.dart';

void main() {
  testWidgets('double-tapping the slider resets it; a drag does not', (
    tester,
  ) async {
    var value = 0.7;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ResettableSlider(
              value: value,
              min: -1,
              max: 1,
              defaultValue: 0,
              onChanged: (v) => setState(() => value = v),
            ),
          ),
        ),
      ),
    );
    final slider = find.byType(Slider);

    await tester.drag(slider, const Offset(-80, 0));
    await tester.pumpAndSettle();
    expect(value, isNot(0));

    final center = tester.getCenter(slider) + const Offset(120, 0);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(value, 0);
  });

  testWidgets('double-tapping a label resets', (tester) async {
    var reset = false;
    await tester.pumpWidget(
      MaterialApp(
        home: ResetOnDoubleTap(
          onReset: () => reset = true,
          child: const Text('Brightness'),
        ),
      ),
    );
    await tester.tap(find.text('Brightness'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text('Brightness'));
    await tester.pumpAndSettle();
    expect(reset, isTrue);
  });
}
