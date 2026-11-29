import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orchard_atlas/data/local_trial_repository.dart';
import 'package:orchard_atlas/data/task_media.dart';
import 'package:orchard_atlas/data/trial_backup_store.dart';
import 'package:orchard_atlas/domain/backup.dart';
import 'package:orchard_atlas/domain/extensions.dart';
import 'package:orchard_atlas/domain/models.dart';
import 'package:orchard_atlas/domain/task_projects.dart';
import 'package:orchard_atlas/domain/work.dart';

import 'support/icon_fixture.dart';

void main() {
  test('task links preserve HTTPS queries, deduplicate and reject credential/javascript URLs', () {
    final links = taskLinks(
      'See https://pin.it/a?x=1&b=2. Also https://example.com/b and https://pin.it/a?x=1&b=2. javascript:alert(1) https://user:password@example.com/secret',
    );
    expect(links.map((u) => u.host), ['pin.it', 'example.com']);
    expect(links.first.queryParameters, {'x': '1', 'b': '2'});
    expect(taskLinks('https://example.com/' * 30), hasLength(1));
  });
  test('media extraction finds metadata pictures, posters and direct video sources without executing HTML', () {
    final page = Uri.parse('https://example.com/posts/one');
    final candidates = mediaCandidates(
      '''<meta content="/cover.jpg?a=1&amp;b=2" property="og:image"><video poster='/poster.png' src='/clip.mp4'></video><img src="https://images.example.com/pic.webp"><img src="data:image/png,abc"><meta property='og:image' content='http://insecure.example.com/p.jpg'>''',
      page,
    );
    expect(candidates.map((c) => c.url.path), [
      '/cover.jpg',
      '/poster.png',
      '/clip.mp4',
      '/pic.webp',
    ]);
    expect(candidates[2].kind, TaskMediaKind.video);
    expect(candidates.first.url.queryParameters, {'a': '1', 'b': '2'});
  });
  test('preview downloader rejects private, local and mapped IP addresses', () {
    for (final ip in [
      '127.0.0.1',
      '10.0.0.1',
      '192.168.2.1',
      '172.16.0.1',
      '169.254.169.254',
      '100.64.0.1',
      '::1',
      '::',
      'fc00::1',
      'fe80::1',
      '::ffff:127.0.0.1',
    ]) {
      expect(publicMediaAddress(InternetAddress(ip)), false, reason: ip);
    }
    expect(publicMediaAddress(InternetAddress('8.8.8.8')), true);
    expect(publicMediaAddress(InternetAddress('2606:4700:4700::1111')), true);
  });
  test('appearance maps are bounded, immutable, backward compatible and keep image on project removal', () {
    final bytes = iconPng();
    final a = TaskAppearance(isProject: true, image: bytes);
    bytes[0] = 0;
    expect(a.image!.first, 137);
    final restored = TaskAppearance.read(a.toMap());
    expect(restored.image, iconPng());
    expect(restored.isProject, true);
    expect(TaskAppearance.read({}).isProject, false);
    expect(
      () => TaskAppearance(image: Uint8List(32769)),
      throwsFormatException,
    );
    expect(() => TaskAppearance(image: Uint8List(20)), throwsFormatException);
    expect(TaskAppearance(image: restored.image).isProject, false);
  });
  test('project cards group repeating tasks once and omit deleted definitions and other orchards', () {
    final plan = TaskPlan(
      id: 'p',
      propertyId: 'orchard',
      title: 'Prune',
      createdAt: DateTime(2026),
      target: 'property',
    );
    final deleted = TaskPlan(
      id: 'deleted',
      propertyId: 'orchard',
      title: 'Old',
      createdAt: DateTime(2026),
      target: 'property',
      deleted: true,
    );
    OrchardTask task(
      String id, {
      String? planId,
      String property = 'orchard',
      TaskStatus status = TaskStatus.open,
    }) => OrchardTask(
      id: id,
      propertyId: property,
      title: id,
      createdAt: DateTime(2026),
      planId: planId,
      status: status,
    );
    final appearances = {
      for (final id in ['p', 'one', 'hidden', 'elsewhere', 'deleted'])
        id: TaskAppearance(isProject: true),
    };
    final result = projectEntries(
      'orchard',
      [plan, deleted],
      [
        task('cycle1', planId: 'p'),
        task('cycle2', planId: 'p'),
        task('one'),
        task('hidden', status: TaskStatus.deleted),
        task('elsewhere', property: 'other'),
      ],
      appearances,
    );
    expect(result.map((p) => p.id).toSet(), {'p', 'one'});
  });
  test('project state, source links and image persist after offline restart and Drive export/restore', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = LocalTrialRepository.open(prefs);
    repo.saveTask(
      OrchardTask(
        id: 'task',
        propertyId: repo.place.id,
        title: 'Build a trellis',
        createdAt: DateTime(2026),
        notes: 'Source: https://pin.it/example',
      ),
    );
    await repo.putRecord(
      repo.place.id,
      RecordKind.taskAppearance,
      'task',
      TaskAppearance(isProject: true, image: iconPng()).toMap(),
    );
    final archive = BackupArchive.decode(
      await TrialBackupStore(prefs, repo).export(),
    );
    final restored = LocalTrialRepository.open(
      prefs,
      snapshot: archive.records[LocalTrialRepository.storageKey],
    );
    final appearance = TaskAppearance.read(
      (await restored
              .watchRecords(repo.place.id, RecordKind.taskAppearance)
              .first)
          .single,
    );
    expect(appearance.isProject, true);
    expect(appearance.image, iconPng());
    expect(
      (await restored.watchTasks(repo.place.id).first).value.single.notes,
      contains('https://pin.it/example'),
    );
  });
}
