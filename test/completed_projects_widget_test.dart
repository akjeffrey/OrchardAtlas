import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orchard_atlas/application/providers.dart';
import 'package:orchard_atlas/data/local_trial_repository.dart';
import 'package:orchard_atlas/domain/extensions.dart';
import 'package:orchard_atlas/domain/models.dart';
import 'package:orchard_atlas/domain/task_projects.dart';
import 'package:orchard_atlas/ui/projects_screen.dart';

void main() {
  testWidgets(
    'completed projects are a subpage and project deletion requires explicit confirmation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repo = LocalTrialRepository.open(
        await SharedPreferences.getInstance(),
      );
      for (final id in ['Active project', 'Finished project']) {
        repo.saveTask(
          OrchardTask(
            id: id,
            propertyId: repo.place.id,
            title: id,
            createdAt: DateTime.now(),
            status: id == 'Finished project'
                ? TaskStatus.completed
                : TaskStatus.open,
          ),
        );
        await repo.putRecord(
          repo.place.id,
          RecordKind.taskAppearance,
          id,
          TaskAppearance(isProject: true).toMap(),
        );
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orchardRepositoryProvider.overrideWithValue(repo),
            authRepositoryProvider.overrideWithValue(TrialAuthRepository()),
            placeProvider.overrideWith((ref) async => repo.place),
          ],
          child: const MaterialApp(home: Scaffold(body: ProjectsPane())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Active project'), findsOneWidget);
      expect(find.text('Finished project'), findsNothing);
      await tester.tap(find.text('Completed projects'));
      await tester.pumpAndSettle();
      expect(find.text('Finished project'), findsOneWidget);
      expect(find.text('Active project'), findsNothing);
      await tester.tap(find.text('Finished project'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit task & reminders'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Delete entire project'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Delete entire project'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete entire project').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Delete entire project?'), findsOneWidget);
      await tester.tap(find.text('Keep project'));
      await tester.pumpAndSettle();
      expect(
        repo.tasks.where((t) => t.id == 'Finished project').single.status,
        TaskStatus.completed,
      );
      await tester.tap(find.text('Delete entire project').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Delete entire project'),
      );
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Finished project'), findsNothing);
      expect(find.textContaining('No completed projects yet'), findsOneWidget);
      final plans = await tester.runAsync(
        () => repo.watchTaskPlans(repo.place.id).first,
      );
      expect(plans!.single.deleted, true);
      expect(
        repo.tasks.where((t) => t.id == 'Finished project').single.status,
        TaskStatus.completed,
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
