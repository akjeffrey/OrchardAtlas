import "dart:convert";
import "dart:io";

import "package:orchard_atlas/domain/recipe_clipboard.dart";
import "package:orchard_atlas/data/recipe_photo.dart";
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
      expect(find.text('Thin slices'), findsOneWidget);
      await t.tap(find.text('Thin slices'));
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
    final repo = await setup(t, freeze: true);
    await repo.putRecord(repo.place.id, RecordKind.cookbook, 'pear', {
      'payload': recipe.withCycles([]).encode(),
    });
    await t.pumpAndSettle();
    await t.tap(find.text('Add profile'));
    await t.pumpAndSettle();
    final fields = find.byType(TextFormField);
    final inputs = ['Thin slices', '4.5', '500', '110', '10', '0.25'];
    for (final (i, v) in inputs.indexed) {
      await t.ensureVisible(fields.at(i));
      await t.enterText(fields.at(i), v);
    }
    final dropdown = find.byType(DropdownMenu<String>);
    await t.ensureVisible(dropdown);
    await t.pumpAndSettle();
    final input = find
        .descendant(of: dropdown, matching: find.byType(TextField))
        .first;
    await t.tap(input);
    await t.pumpAndSettle();
    await t.enterText(input, 'Pea');
    await t.pumpAndSettle();
    await t.tap(find.text('Pears').last);
    await t.pumpAndSettle();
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

  testWidgets('Unlinked profile saves directly with no recipe required', (
    t,
  ) async {
    await setup(t, freeze: true);
    await t.tap(find.text('Add profile'));
    await t.pumpAndSettle();
    final fields = find.byType(TextFormField);
    for (final (i, v) in ['Delicate', '4', '500', '110', '12'].indexed) {
      await t.ensureVisible(fields.at(i));
      await t.enterText(fields.at(i), v);
    }
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(find.text('Planned total · 16 h 0 min'), findsOneWidget);
    final row = ProviderScope.containerOf(
      t.element(find.byType(Cookbook, skipOffstage: false)),
      listen: false,
    ).read(recordsProvider(RecordKind.cookbook)).requireValue.single;
    expect(Recipe.parse('id', row['payload']).profileOnly, isTrue);
  });
  testWidgets('Line items become independent cooking checkboxes', (t) async {
    await setup(t);
    await t.tap(find.text('Add recipe'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).first, 'Bread');
    await t.ensureVisible(find.text('Add ingredient'));
    await t.tap(find.text('Add ingredient'));
    await t.pumpAndSettle();
    for (final (i, v) in ['Flour', 'Water', 'Mix'].indexed) {
      final field = find.byType(TextFormField).at(i + 4);
      await t.ensureVisible(field);
      await t.enterText(field, v);
    }
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cooking mode'));
    await t.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    await t.tap(find.text('Flour'));
    await t.pumpAndSettle();
    await t.tap(find.text('1. Mix'));
    await t.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    await t.tap(find.text('Reset'));
    await t.pumpAndSettle();
    expect(find.text('0 / 3'), findsOneWidget);
  });
  const reply = r'''Worked for 13s
```json
{"title":"Pear jam","yield":"3 jars","prep":"10 min","cook":"25 min","ingredients":\["Pears","Sugar"\],"directions":["Slice","Simmer"],"notes":"Chill","sourceUrl":"https://example.org/pear","photoUrl":"https://example.org/p.jpg","links":["https://example.org/tips"]}
```''';
  test('GPT web import keeps every field and one source link', () {
    final draft = RecipeDraft.parse(reply);
    expect(draft.fields, {
      'title': 'Pear jam',
      'yield': '3 jars',
      'prep': '10 min',
      'cook': '25 min',
      'ingredients': 'Pears\nSugar',
      'directions': 'Slice\nSimmer',
      'notes': 'Chill\n\nSource: https://example.org/pear',
      'links': 'https://example.org/tips',
    });
    expect(draft.photoUrl, 'https://example.org/p.jpg');
    expect(
      noteUrls('See (https://example.org/a). Also http://example.org/b!'),
      ['https://example.org/a', 'http://example.org/b'],
    );
    expect(
      RecipeDraft.parse(reply.replaceFirst('Chill', 'https://example.org/pear'))
          .fields['notes'],
      'https://example.org/pear',
    );
    for (final bad in [
      '{}',
      reply.replaceFirst('https://example.org/pear', 'file:///bad'),
      reply.replaceFirst('"Slice"', '{}'),
    ]) {
      expect(() => RecipeDraft.parse(bad), throwsFormatException);
    }
  });
  test('Only public photo addresses are eligible', () {
    for (final ip in [
      '127.0.0.1',
      '::1',
      '192.168.1.12',
      '10.1.1.1',
      '169.254.169.254',
      '::ffff:127.0.0.1',
    ]) {
      expect(publicPhotoAddress(InternetAddress(ip)), false);
    }
    expect(publicPhotoAddress(InternetAddress('1.1.1.1')), true);
  });
  testWidgets('Review GPT fields, skip web image, save and tap source', (
    t,
  ) async {
    await setup(t);
    String? opened;
    const channel = MethodChannel('orchard_atlas/recipes');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      opened = call.arguments['url'];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> tap(String label) async {
      final finder = find.text(label);
      await t.ensureVisible(finder);
      await t.pumpAndSettle();
      await t.tap(finder);
      await t.pumpAndSettle();
    }

    await tap('GPT recipe');
    await t.enterText(find.byType(TextField), reply);
    await t.pumpAndSettle();
    await tap('Review recipe');
    await tap('Skip');
    expect(find.text('Pears'), findsOneWidget);
    expect(find.text('Simmer'), findsOneWidget);
    await tap('Save');
    await t.scrollUntilVisible(
      find.text('https://example.org/pear'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tap('https://example.org/pear');
    expect(opened, 'https://example.org/pear');
  });
  testWidgets('Paper recipe keeps the selected image through review and saving', (
    t,
  ) async {
    await setup(t);
    const jpeg =
        '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AVN//2Q==';
    const channel = MethodChannel('orchard_atlas/photos');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {'image': base64Decode(jpeg)},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.tap(find.text('GPT recipe'));
    await t.pumpAndSettle();
    await t.tap(find.text('Choose photo'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byType(TextField),
      '{"title":"Bread","directions":["Mix"]}',
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Review recipe'));
    await t.pumpAndSettle();
    await t.tap(find.text('Review recipe'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    final payload = ProviderScope.containerOf(
      t.element(find.byType(Cookbook, skipOffstage: false)),
      listen: false,
    ).read(recordsProvider(RecordKind.cookbook)).requireValue.single['payload'];
    expect(Recipe.parse('copy', payload).photos, [jpeg]);
  });
}
