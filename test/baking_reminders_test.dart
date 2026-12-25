import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orchard_atlas/application/dough.dart';
import 'package:orchard_atlas/application/extensions.dart';
import 'package:orchard_atlas/domain/models.dart';
import 'package:orchard_atlas/domain/sourdough.dart';
import 'package:orchard_atlas/ui/dough_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Custom rests drive both directions and every scheduled alert', () {
    final start = DateTime(2030, 1, 3, 7);
    const recipe = DoughRecipe({
      'fold2': 45,
      'revive': 60,
      'water': 320,
      'preheat': 30,
      'proof': 600,
    });
    const starter = Starter('id', 'Rye', true, null, []);
    final bake = starter.forecast(start, recipe);
    final steps = starter.schedule(bake, recipe);
    expect(steps.first.$1, start);
    expect(steps.last.$1, bake);
    expect(steps[4].$1.difference(steps[3].$1).inMinutes, 45);
    expect(steps[1].$1.difference(start).inHours, 1);
    expect(bake.difference(steps[steps.length - 2].$1).inMinutes, 30);
    final alerts = dueNotifications(
      [],
      [],
      start.subtract(const Duration(minutes: 1)),
      starters: [
        starter.copyWith(bakes: [bake]),
      ],
      recipe: recipe,
    );
    expect(
      alerts.map((a) => a['time']),
      steps.map((s) => s.$1.millisecondsSinceEpoch),
    );
    expect(alerts[2]['body'], contains('320 g water'));
    expect(
      dueNotifications(
        [],
        [],
        bake,
        starters: [
          starter.copyWith(bakes: [bake]),
        ],
      ),
      isEmpty,
    );
  });
  test(
    'Start day is automatic, including grouped projects, and deduplicated',
    () {
      final now = DateTime(2030, 2, 1);
      final tasks = [
        for (final id in ['a', 'b'])
          OrchardTask(
            id: id,
            propertyId: 'farm',
            createdAt: now,
            title: 'Project',
            dueDate: '2030-02-08',
            planId: 'project',
          ),
      ];
      expect(
        dueNotifications(tasks, [], now).single['time'],
        DateTime(2030, 2, 8, 9).millisecondsSinceEpoch,
      );
      final alerts = dueNotifications(tasks, [
        {
          'id': 'project',
          'offsets': [0, 1, 7],
        },
      ], now);
      expect(alerts, hasLength(3));
      expect(
        alerts.first['time'],
        DateTime(2030, 2, 1, 9).millisecondsSinceEpoch,
      );
    },
  );
  testWidgets('Sourdough edits survive reopening preferences', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const DoughSettings()),
              ),
              child: const Text('Settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '140');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(loadDough(await SharedPreferences.getInstance())['starter'], 140);
  });
}
