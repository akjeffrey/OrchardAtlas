import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orchard_atlas/application/extensions.dart';
import 'package:orchard_atlas/application/providers.dart';
import 'package:orchard_atlas/application/task_projects.dart';
import 'package:orchard_atlas/data/local_trial_repository.dart';
import 'package:orchard_atlas/domain/extensions.dart';
import 'package:orchard_atlas/domain/task_projects.dart';
import 'package:orchard_atlas/ui/task_project_widgets.dart';
import 'package:orchard_atlas/ui/tasks_screen.dart';

import 'support/icon_fixture.dart';

class FakeTaskMedia implements TaskMediaRepository {
  final opened = <Uri>[];
  @override
  Future<void> open(Uri link) async => opened.add(link);
  @override
  Future<List<TaskMediaCandidate>> discover(Uri page) async => [
    TaskMediaCandidate(
      Uri.parse('https://example.com/clip.mp4'),
      TaskMediaKind.video,
    ),
  ];
  @override
  Future<Uint8List> thumbnail(TaskMediaCandidate candidate) async => iconPng();
}

class Gallery implements CameraRepository {
  @override
  Future<CapturedPhoto?> capture({required bool camera}) async =>
      CapturedPhoto(iconPng(), iconPng());
}

void projectWidgetTest(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, body, timeout: const Timeout(Duration(seconds: 30)));
void main() {
  Future<LocalTrialRepository> repo() async {
    SharedPreferences.setMockInitialValues({});
    return LocalTrialRepository.open(await SharedPreferences.getInstance());
  }

  projectWidgetTest('detected task URL opens through the link repository', (
    tester,
  ) async {
    final media = FakeTaskMedia();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [taskMediaProvider.overrideWithValue(media)],
        child: const MaterialApp(
          home: Scaffold(body: LinkedTaskText('https://example.com/reel/one')),
        ),
      ),
    );
    await tester.tap(find.text('https://example.com/reel/one'));
    await tester.pumpAndSettle();
    expect(media.opened.single.toString(), 'https://example.com/reel/one');
  });
  projectWidgetTest(
    'Project action preserves an existing task image and can be reversed',
    (tester) async {
      final r = await repo();
      await r.putRecord(
        r.place.id,
        RecordKind.taskAppearance,
        'task',
        TaskAppearance(image: iconPng()).toMap(),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orchardRepositoryProvider.overrideWithValue(r),
            authRepositoryProvider.overrideWithValue(TrialAuthRepository()),
            placeProvider.overrideWith((ref) async => r.place),
          ],
          child: const MaterialApp(
            home: Scaffold(body: TaskProjectAction('task')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mark as Project'));
      await tester.pumpAndSettle();
      final marked = await tester.runAsync(
        () => r.watchRecords(r.place.id, RecordKind.taskAppearance).first,
      );
      expect(TaskAppearance.read(marked!.single).isProject, true);
      expect(TaskAppearance.read(marked.single).image, iconPng());
      await tester.tap(find.byTooltip('Remove Project action'));
      await tester.pumpAndSettle();
      expect(find.text('Remove project?'), findsOneWidget);
      await tester.tap(find.text('Keep project'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove Project action'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove Project action'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove project'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Mark as Project'), findsOneWidget);
    },
  );
  projectWidgetTest(
    'adding a project saves gallery image and source notes offline through the full task form',
    (tester) async {
      final r = await repo();
      final router = GoRouter(
        initialLocation: '/new',
        routes: [
          GoRoute(
            path: '/new',
            builder: (_, _) => const TaskFormScreen(initialProject: true),
          ),
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('Saved project')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orchardRepositoryProvider.overrideWithValue(r),
            authRepositoryProvider.overrideWithValue(TrialAuthRepository()),
            placeProvider.overrideWith((ref) async => r.place),
            cameraProvider.overrideWithValue(Gallery()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Task title'),
        'Build trellis',
      );
      await tester.scrollUntilVisible(
        find.widgetWithText(TextField, 'Task notes'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Task notes'),
        'Source https://example.com/reel',
      );
      await tester.scrollUntilVisible(
        find.text('Choose task image from gallery'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Choose task image from gallery'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Choose task image from gallery').hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Save task'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Save task'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save task').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Saved project'), findsOneWidget);
      await tester.runAsync(() async {
        final reopened = LocalTrialRepository.open(
          await SharedPreferences.getInstance(),
        );
        final data =
            (await reopened
                    .watchRecords(r.place.id, RecordKind.taskAppearance)
                    .first)
                .single;
        expect(TaskAppearance.read(data).isProject, true);
        expect(TaskAppearance.read(data).image, iconPng());
        expect(
          (await reopened.watchTasks(r.place.id).first).value.single.notes,
          contains('https://example.com/reel'),
        );
      });
    },
  );
}
