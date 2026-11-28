import 'package:orchard_atlas/domain/models.dart';
import 'package:orchard_atlas/domain/taxonomy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orchard_atlas/application/assistant.dart';
import 'package:orchard_atlas/application/providers.dart';
import 'package:orchard_atlas/data/local_trial_repository.dart';
import 'package:orchard_atlas/domain/assistant.dart';
import 'package:orchard_atlas/domain/work.dart';
import 'package:orchard_atlas/ui/assistant_screen.dart';
import 'package:orchard_atlas/ui/shared_inbox_screen.dart';
import 'package:orchard_atlas/ui/tasks_screen.dart';

class FakeAssistant implements OrchardAssistant {
  Map<String, Object?>? context;
  @override
  Future<AssistantReply> ask(
    AiSettings settings,
    String question,
    Map<String, Object?> context,
  ) async {
    this.context = context;
    return AssistantReply('Inspect before pruning.', [
      TaskDraft(
        title: 'Prune fruit trees',
        notes: 'Only if needed',
        startDate: '2026-12-01',
        endDate: '2026-12-03',
        repeat: RepeatSchedule.yearly,
      ),
    ]);
  }
}

class MemoryInbox implements SharedResourceInbox {
  final links = <SharedResource>[
    const SharedResource(
      id: 'shared',
      url: 'https://pin.it/tree',
      text: 'Pruning idea https://pin.it/tree',
    ),
  ];
  @override
  Future<List<SharedResource>> read() async => List.of(links);
  @override
  Future<void> add(String text) async =>
      links.add(SharedResource.fromText('paste', text)!);
  @override
  Future<void> dismiss(String id) async => links.removeWhere((l) => l.id == id);
}

void assistantWidgetTest(
  String name,
  Future<void> Function(WidgetTester) body,
) => testWidgets(name, body, timeout: const Timeout(Duration(seconds: 30)));
void assistantTest(String name, Future<void> Function() body) =>
    test(name, body, timeout: const Timeout(Duration(seconds: 30)));

void main() {
  Future<LocalTrialRepository> setup() async {
    SharedPreferences.setMockInitialValues({});
    return LocalTrialRepository.open(await SharedPreferences.getInstance());
  }

  Widget wrap(
    LocalTrialRepository repo,
    FakeAssistant ai,
    MemoryInbox inbox, {
    bool shared = false,
  }) {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) =>
              shared ? const SharedInboxScreen() : const AssistantScreen(),
        ),
        GoRoute(
          path: '/tasks/new',
          builder: (_, state) =>
              TaskFormScreen(draft: state.extra as TaskDraft),
        ),
      ],
    );
    addTearDown(router.dispose);
    return ProviderScope(
      overrides: [
        orchardRepositoryProvider.overrideWithValue(repo),
        authRepositoryProvider.overrideWithValue(TrialAuthRepository()),
        placeProvider.overrideWith((ref) async => repo.place),
        trialModeProvider.overrideWithValue(true),
        assistantSettingsProvider.overrideWith(
          (ref) async => const AiSettings(apiKey: 'test-key'),
        ),
        orchardAssistantProvider.overrideWithValue(ai),
        sharedInboxRepositoryProvider.overrideWithValue(inbox),
      ],
      child: MaterialApp.router(routerConfig: router),
    );
  }

  assistantWidgetTest(
    'AI suggestions require review and explicit save; no orchard context is sent by default',
    (tester) async {
      final repo = await setup();
      final ai = FakeAssistant();
      await tester.pumpWidget(wrap(repo, ai, MemoryInbox()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'What should I do?');
      await tester.ensureVisible(find.text('Ask assistant'));
      await tester.tap(find.text('Ask assistant'));
      await tester.pumpAndSettle();
      expect(ai.context!.containsKey('plants'), false);
      expect(
        await tester.runAsync(() => repo.watchTaskPlans(repo.place.id).first),
        isEmpty,
      );
      await tester.scrollUntilVisible(
        find.text('Review task'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Review task'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review task').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Prune fruit trees'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Save task'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Save task'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save task').hitTestable());
      await tester.pumpAndSettle();
      final saved = await tester.runAsync(
        () => repo.watchTaskPlans(repo.place.id).first,
      );
      expect(saved!.single.repeat, RepeatSchedule.yearly);
      expect(saved.single.dueDate, '2026-12-01');
      expect(saved.single.endDate, '2026-12-03');
      expect(find.text('Created'), findsOneWidget);
    },
  );
  assistantWidgetTest(
    'shared link stays queued until its full task form is saved, then retains source offline',
    (tester) async {
      final repo = await setup();
      final inbox = MemoryInbox();
      await tester.pumpWidget(wrap(repo, FakeAssistant(), inbox, shared: true));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Create task'));
      await tester.tap(find.text('Create task'));
      await tester.pumpAndSettle();
      expect(inbox.links, hasLength(1));
      await tester.enterText(
        find.byType(TextField).first,
        'Try pruning technique',
      );
      await tester.scrollUntilVisible(
        find.text('Save task'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Save task'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save task').hitTestable());
      await tester.pumpAndSettle();
      expect(inbox.links, isEmpty);
      await tester.runAsync(() async {
        final reopened = LocalTrialRepository.open(
          await SharedPreferences.getInstance(),
        );
        expect(
          (await reopened.watchTaskPlans(repo.place.id).first).single.notes,
          contains('https://pin.it/tree'),
        );
        expect(
          (await reopened.watchTasks(repo.place.id).first).value.single.title,
          'Try pruning technique',
        );
      });
    },
  );
  assistantTest('orchard snapshot excludes private notes, coordinates, account IDs and credentials', () async {
    final repo = await setup();
    final taxon = starterTaxonomy.taxa.last.id;
    repo.savePlant(
      ManagedPlant(
        id: 'test-plant',
        propertyId: repo.place.id,
        name: 'Apple by gate',
        taxonId: taxon,
        location: Coordinates(42.123456, -71.123456),
        createdAt: DateTime.now(),
        notes: 'PRIVATE NOTE DO NOT SEND',
      ),
    );
    final container = ProviderContainer(
      overrides: [
        orchardRepositoryProvider.overrideWithValue(repo),
        authRepositoryProvider.overrideWithValue(TrialAuthRepository()),
        placeProvider.overrideWith((ref) async => repo.place),
        trialModeProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(assistantContextProvider, (_, _) {});
    addTearDown(subscription.close);
    final snapshot = await container.read(assistantContextProvider.future);
    expect(snapshot['orchard'], repo.place.name);
    expect(snapshot['plants'].toString(), contains('Apple by gate'));
    expect(snapshot.toString(), isNot(contains('PRIVATE NOTE')));
    expect(snapshot.toString(), isNot(contains('42.123456')));
    expect(snapshot.containsKey('ownerId'), false);
    expect(snapshot.containsKey('apiKey'), false);
  });
}
