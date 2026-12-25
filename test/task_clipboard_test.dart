import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orchard_atlas/application/providers.dart';
import 'package:orchard_atlas/data/local_trial_repository.dart';
import 'package:orchard_atlas/data/work_mapping.dart';
import 'package:orchard_atlas/domain/work.dart';
import 'package:orchard_atlas/domain/task_edits.dart';
import 'package:orchard_atlas/domain/task_clipboard.dart';
import 'package:orchard_atlas/ui/task_clipboard_screen.dart';

void main() {
  final now = DateTime(2028, 1, 1);
  test('Copied duration headers and escaped arrays preserve all ten tasks', () {
    const note = r'Path C:\[seed] "mix" 🌻';
    final item = jsonEncode({
      'title': 'Plant flowers',
      'notes': note,
      'reminderDays': [0],
      'startDate': '2027-05-15',
      'includedTargets': [],
      'excludedTargets': [],
    });
    final escaped = item.replaceAll('[0]', r'\[0\]').replaceAll('[]', r'\[\]');
    final entries = List.filled(10, escaped).join(', ');
    final body = '{"items": \\[ $entries \\] }';
    for (final header in ['', 'Worked for 13s\n\n', 'Worked for 1m 13s\r\n']) {
      final rows = parseClipboard(header + body, 'farm', now);
      expect(rows, hasLength(10));
      expect(rows.last.plan.notes, note);
      expect(rows.first.reminders, [0]);
    }
    expect(
      parseClipboard('Worked for 13s\n$item', 'farm', now).single.plan.notes,
      note,
    );
    expect(
      () => parseClipboard('Ignore this\n$body', 'farm', now),
      throwsFormatException,
    );
    expect(
      () => parseClipboard('$body $body', 'farm', now),
      throwsFormatException,
    );
  });
  const batch =
      '''{"items":[{"title":"01 Prepare","kind":"project","startDate":"2035-06-02","endDate":"2035-06-04"},{"title":"02 Check","kind":"task","startDate":"2035-06-08","repeat":"weekly","repeatEvery":2}]}''';
  test('Template, fenced JSON and export round trip', () {
    final template = gptTemplate(now, true);
    final sample = template.substring(
      template.indexOf('{'),
      template.indexOf('\nUse kind'),
    );
    final first = parseClipboard(sample, 'farm', now).single;
    expect(first.project, isTrue);
    expect(first.reminders, [0]);
    final rows = parseClipboard('```json\n$batch\n```', 'farm', now);
    expect(rows.first.plan.endDate, '2035-06-04');
    final copied = parseClipboard(clipboardJson(rows), 'farm', now);
    expect(copied.last.plan.id, isNot(rows.last.plan.id));
    expect(copied.last.toJson(), rows.last.toJson());
  });
  test('Invalid items reject the batch', () {
    for (final bad in [
      {'startDate': '2028-02-30'},
      {'repeat': 'weekly'},
      {'repeatEvery': 0},
      {
        'reminderDays': [366],
      },
      {'due': 'tomorrow'},
      {'kind': 'delete'},
      {'startDate': '2028-01-02', 'endDate': '2028-01-01'},
    ]) {
      expect(
        () => parseClipboard(
          jsonEncode([
            {'title': 'OK'},
            {'title': 'Invalid', ...bad},
          ]),
          'farm',
          now,
        ),
        throwsFormatException,
      );
    }
  });
  test('Every other week survives storage and editing', () {
    final p = parseClipboard(batch, 'farm', now).last.plan;
    final saved = WorkMapping.readPlan('farm', p.id, WorkMapping.plan(p));
    final edited = editPlan(
      saved,
      title: 'Inspect',
      notes: '',
      dueDate: p.dueDate,
      now: now,
    );
    expect(occurrenceDates(edited, DateTime(2035, 7, 7)), [
      '2035-06-08',
      '2035-06-22',
      '2035-07-06',
    ]);
  });
  testWidgets(
    'Review without writes, save mixed items, export and flag duplicates',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final repo = LocalTrialRepository.open(
        await SharedPreferences.getInstance(),
      );
      var clip = batch;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': clip};
        if (call.method == 'Clipboard.setData') clip = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            orchardRepositoryProvider.overrideWithValue(repo),
            authRepositoryProvider.overrideWithValue(TrialAuthRepository()),
            placeProvider.overrideWith((ref) async => repo.place),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () => openTaskClipboard(c),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        await t.tap(find.text(text));
        await t.pumpAndSettle();
      }

      await tap('Open');
      await tap('Paste & review');
      expect(repo.tasks, isEmpty);
      await tap('Create 2 selected');
      expect(
        repo.tasks.map((t) => t.title),
        containsAll(['01 Prepare', '02 Check']),
      );
      await tap('Open');
      await tap('Export selected');
      await tap('Select visible');
      await tap('Projects');
      await tap('Select visible');
      await tap('Copy 2 selected');
      expect(
        parseClipboard(clip, 'farm', now).where((r) => r.project).length,
        1,
      );
      await tap('Paste & review');
      expect(find.text('Create 0 selected'), findsOneWidget);
    },
  );
}
