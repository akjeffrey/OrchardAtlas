import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orchard_atlas/application/extensions.dart';
import 'package:orchard_atlas/domain/extensions.dart';
import 'package:orchard_atlas/ui/sourdough_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orchard_atlas/domain/sourdough.dart';

void main() {
  final bake = DateTime(2028, 1, 1, 9);
  final fed = DateTime(2027, 12, 28, 10);
  final counter = Starter('one', 'Rye', false, fed, [bake]);
  final cold = counter.copyWith(fridge: true);
  test('Storage changes maintenance and prep, preserving oven time', () {
    expect(counter.nextFeed, DateTime(2027, 12, 29, 10));
    expect(cold.nextFeed, DateTime(2028, 1, 4, 10));
    final steps = counter.schedule(bake);
    expect(steps.first.$1, DateTime(2027, 12, 31, 10));
    expect(steps[1].$1, DateTime(2027, 12, 31, 16));
    expect(
      steps.skip(2).take(4).map((s) => s.$1.difference(steps[1].$1).inMinutes),
      [30, 60, 90, 120],
    );
    expect(steps.last.$1, bake);
    expect(cold.schedule(bake).first.$1, DateTime(2027, 12, 30, 22));
    expect(cold.schedule(bake).skip(1), steps);
  });
  test(
    'Named starter and multiple dates survive storage in chronological order',
    () {
      final later = bake.add(const Duration(days: 3));
      final saved = cold.copyWith(name: 'Wheat', bakes: [later, bake]);
      final restored = Starter.read(saved.toMap());
      expect(restored.name, 'Wheat');
      expect(restored.bakes, [bake, later]);
      expect(restored.nextFeed, cold.nextFeed);
      expect(counter.name, 'Rye');
    },
  );
  testWidgets('Read-only users can see starter schedules without editing', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          viewOnlyOrchardProvider.overrideWithValue(true),
          recordsProvider(RecordKind.sourdough).overrideWith(
            (ref) => Stream.value([
              cold
                  .copyWith(
                    bakes: [DateTime.now().add(const Duration(days: 3))],
                  )
                  .toMap(),
            ]),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SourdoughPane())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Rye'), findsOneWidget);
    expect(find.text('Take out of fridge and feed'), findsOneWidget);
    expect(find.text('Plan bake'), findsNothing);
    expect(find.text('Fed now'), findsNothing);
  });
}
