import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orchard_atlas/application/providers.dart';
import 'package:orchard_atlas/data/local_trial_repository.dart';
import 'package:orchard_atlas/domain/extensions.dart';
import 'package:orchard_atlas/domain/models.dart';
import 'package:orchard_atlas/domain/task_projects.dart';
import 'package:orchard_atlas/domain/work.dart';
import 'package:orchard_atlas/domain/taxonomy.dart';
import 'package:orchard_atlas/ui/projects_screen.dart';
import 'package:orchard_atlas/ui/tasks_screen.dart';

void separationTest(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, body, timeout: const Timeout(Duration(seconds: 30)));
void main() {
  Future<LocalTrialRepository> setup() async {
    SharedPreferences.setMockInitialValues({});
    return LocalTrialRepository.open(await SharedPreferences.getInstance());
  }

  Widget wrap(LocalTrialRepository repo, Widget child) => ProviderScope(
    overrides: [
      orchardRepositoryProvider.overrideWithValue(repo),
      authRepositoryProvider.overrideWithValue(TrialAuthRepository()),
      placeProvider.overrideWith((ref) async => repo.place),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
  separationTest(
    'Tasks excludes standalone, grouped and empty-definition projects',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = await setup();
      final now = DateTime.now();
      for (final title in ['Ordinary task', 'Standalone project']) {
        repo.saveTask(
          OrchardTask(
            id: title,
            propertyId: repo.place.id,
            title: title,
            createdAt: now,
          ),
        );
      }
      for (final id in ['Grouped project', 'Empty project']) {
        final p = TaskPlan(
          id: id,
          propertyId: repo.place.id,
          title: id,
          createdAt: now,
          target: id == 'Empty project' ? 'plants' : 'property',
        );
        repo.saveTaskPlan(p);
        for (final task in expandPlans(
          plans: [p],
          existing: [],
          plants: [],
          sections: [],
          crops: [],
          taxonomy: starterTaxonomy,
          now: now,
        )) {
          repo.saveTask(task);
        }
      }
      for (final id in [
        'Standalone project',
        'Grouped project',
        'Empty project',
      ]) {
        await repo.putRecord(
          repo.place.id,
          RecordKind.taskAppearance,
          id,
          TaskAppearance(isProject: true).toMap(),
        );
      }
      await tester.pumpWidget(wrap(repo, const TasksPane()));
      await tester.pumpAndSettle();
      expect(find.text('Ordinary task'), findsOneWidget);
      for (final id in [
        'Standalone project',
        'Grouped project',
        'Empty project',
      ]) {
        expect(find.text(id), findsNothing);
      }
    },
  );
  separationTest(
    'marking a task as Project hides it immediately and confirmed removal restores it to Tasks',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = await setup();
      repo.saveTask(
        OrchardTask(
          id: 'task',
          propertyId: repo.place.id,
          title: 'Build trellis',
          createdAt: DateTime.now(),
        ),
      );
      await tester.pumpWidget(wrap(repo, const TasksPane()));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mark as Project'));
      await tester.pumpAndSettle();
      expect(find.text('Build trellis'), findsNothing);
      expect(find.text('No tasks match these filters.'), findsOneWidget);
      await tester.pumpWidget(wrap(repo, const ProjectsPane()));
      await tester.pumpAndSettle();
      expect(find.text('Build trellis'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove Project action'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove project'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(wrap(repo, const TasksPane()));
      await tester.pumpAndSettle();
      expect(find.text('Build trellis'), findsOneWidget);
    },
  );
  separationTest(
    'standalone projects can complete and reopen entirely within Projects',
    (tester) async {
      final repo = await setup();
      repo.saveTask(
        OrchardTask(
          id: 'task',
          propertyId: repo.place.id,
          title: 'Build trellis',
          createdAt: DateTime.now(),
        ),
      );
      await repo.putRecord(
        repo.place.id,
        RecordKind.taskAppearance,
        'task',
        TaskAppearance(isProject: true).toMap(),
      );
      await tester.pumpWidget(wrap(repo, const ProjectsPane()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Build trellis'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mark task complete'));
      await tester.pumpAndSettle();
      expect(repo.tasks.single.status, TaskStatus.completed);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Build trellis'), findsNothing);
      await tester.tap(find.text('Completed projects'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Build trellis'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mark task incomplete'));
      await tester.pumpAndSettle();
      expect(repo.tasks.single.status, TaskStatus.open);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Build trellis'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Build trellis'), findsOneWidget);
    },
  );
}
