import 'package:orchard_atlas/application/extensions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orchard_atlas/application/providers.dart';
import 'package:orchard_atlas/data/local_trial_repository.dart';
import 'package:orchard_atlas/domain/cookbook.dart';
import 'package:orchard_atlas/domain/extensions.dart';
import 'package:orchard_atlas/ui/cookbook.dart';

void main() {
  const profile = {
    'title': 'Thin slices',
    'freeze': '4.5',
    'dry': '10',
    'extra': '0.25',
    'pressure': '500',
    'temperature': '110',
    'unit': '°F',
  };
  const recipe = Recipe(
    'original',
    {
      'title': 'Pears',
      'ingredients': 'Ripe pears',
      'links': 'https://example.org',
    },
    [],
    [profile],
  );
  test('Shared copies retain profile settings and use a new local ID', () {
    final copy = Recipe.parse('copy', recipe.encode());
    expect(copy.id, 'copy');
    expect(durationLabel(copy.cycles.single), '14 h 45 min');
    expect(copy.summary(profile: 0), contains('110°F'));
    expect(copy.summary(profile: 0), contains('Ripe pears'));
    expect(copy.summary(), isNot(contains('Thin slices')));
  });
  test('Reject invalid shares and unsafe links', () {
    for (final value in [
      '{}',
      recipe.encode().replaceFirst('https://example.org', 'file:///tmp/bad'),
      recipe.encode().replaceFirst('500', 'NaN'),
      recipe.encode().replaceFirst('4.5', '-1'),
    ]) {
      expect(() => Recipe.parse('id', value), throwsFormatException);
    }
  });
  Future<LocalTrialRepository> setup(
    WidgetTester t, {
    bool freeze = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final repo = LocalTrialRepository.open(
      await SharedPreferences.getInstance(),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          orchardRepositoryProvider.overrideWithValue(repo),
          authRepositoryProvider.overrideWithValue(TrialAuthRepository()),
          placeProvider.overrideWith((ref) async => repo.place),
        ],
        child: MaterialApp(
          home: Scaffold(body: Cookbook(freeze: freeze)),
        ),
      ),
    );
    await t.pumpAndSettle();
    return repo;
  }

  testWidgets(
    'Preview before importing and open the linked recipe from Freeze Dry',
    (t) async {
      await setup(t, freeze: true);
      const channel = MethodChannel('orchard_atlas/recipes');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => recipe.encode(),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.tap(find.text('Import'));
      await t.pumpAndSettle();
      expect(find.text('Review import'), findsOneWidget);
      expect(
        ProviderScope.containerOf(
          t.element(find.byType(Cookbook, skipOffstage: false)),
          listen: false,
        ).read(recordsProvider(RecordKind.cookbook)).requireValue,
        isEmpty,
      );
      await t.scrollUntilVisible(
        find.text('Import as a new recipe'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Import as a new recipe'));
      await t.pumpAndSettle();
      expect(find.text('Pears · Thin slices'), findsOneWidget);
      await t.tap(find.text('Pears · Thin slices'));
      await t.pumpAndSettle();
      expect(find.text('Planned total · 14 h 45 min'), findsOneWidget);
    },
  );
  testWidgets('Create and save a recipe', (t) async {
    await setup(t);
    await t.tap(find.text('Add recipe'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).first, 'Apple butter');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(find.text('Apple butter'), findsOneWidget);
    expect(
      (ProviderScope.containerOf(
            t.element(find.byType(Cookbook, skipOffstage: false)),
            listen: false,
          ).read(recordsProvider(RecordKind.cookbook)).requireValue)
          .single['payload'],
      contains('Apple butter'),
    );
  });

  testWidgets('Create a linked cycle and share the settings with its recipe', (
    t,
  ) async {
    await setup(t, freeze: true);
    await t.tap(find.text('Add profile'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).first, 'Pears');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    final fields = find.byType(TextFormField);
    final inputs = ['Thin slices', '4.5', '500', '110', '10', '0.25'];
    for (final (i, v) in inputs.indexed) {
      await t.ensureVisible(fields.at(i));
      await t.enterText(fields.at(i), v);
    }
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(find.text('Planned total · 14 h 45 min'), findsOneWidget);
    const channel = MethodChannel('orchard_atlas/recipes');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    MethodCall? sent;
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent = call;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.tap(find.byTooltip('Share'));
    await t.pumpAndSettle();
    await t.tap(find.text('Send to OrchardAtlas'));
    await t.pumpAndSettle();
    expect(sent?.method, 'share');
    final copy = Recipe.parse('recipient', sent!.arguments['file']);
    expect(copy.title, 'Pears');
    expect(copy.cycles.single['pressure'], '500');
  });
}
