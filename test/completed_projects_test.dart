import 'package:flutter_test/flutter_test.dart';
import 'package:orchard_atlas/domain/models.dart';
import 'package:orchard_atlas/domain/task_projects.dart';
import 'package:orchard_atlas/domain/work.dart';

void main() {
  final now = DateTime(2026, 11, 29);
  TaskPlan plan({RepeatSchedule repeat = RepeatSchedule.none}) => TaskPlan(
    id: 'project',
    propertyId: 'orchard',
    title: 'Prune trees',
    createdAt: now,
    target: 'property',
    dueDate: '2026-11-29',
    repeat: repeat,
  );
  OrchardTask task(
    String id,
    TaskStatus status, {
    String? planId,
    String? groupId,
    String? occurrence,
    bool excluded = false,
  }) => OrchardTask(
    id: id,
    propertyId: 'orchard',
    title: id,
    createdAt: now,
    planId: planId,
    groupId: groupId,
    itemId: groupId == null ? null : id,
    occurrenceOn: occurrence,
    status: status,
    membershipExcluded: excluded,
  );
  ProjectEntry entry({TaskPlan? plan, OrchardTask? task}) => ProjectEntry(
    id: plan?.id ?? task?.groupId ?? task?.id ?? 'missing',
    title: 'Project',
    notes: '',
    appearance: TaskAppearance(isProject: true),
    plan: plan,
    task: task,
  );
  test('standalone project is completed only while its task is completed', () {
    for (final status in TaskStatus.values) {
      final t = task('one', status);
      expect(
        projectCompleted(entry(task: t), [t], now),
        status == TaskStatus.completed,
      );
    }
  });
  test('group project needs all current visible members completed, not skipped or cancelled', () {
    final p = plan();
    final done = task(
      'done',
      TaskStatus.completed,
      planId: p.id,
      occurrence: '2026-11-29',
    );
    for (final status in [
      TaskStatus.open,
      TaskStatus.skipped,
      TaskStatus.cancelled,
    ]) {
      expect(
        projectCompleted(entry(plan: p), [
          done,
          task('remaining', status, planId: p.id, occurrence: '2026-11-29'),
        ], now),
        false,
      );
    }
    expect(
      projectCompleted(entry(plan: p), [
        done,
        task(
          'excluded',
          TaskStatus.open,
          planId: p.id,
          occurrence: '2026-11-29',
          excluded: true,
        ),
        task(
          'deleted',
          TaskStatus.deleted,
          planId: p.id,
          occurrence: '2026-11-29',
        ),
      ], now),
      true,
    );
    expect(projectCompleted(entry(plan: p), [], now), false);
  });
  test('repeating project becomes active at its next occurrence before new members are saved', () {
    final p = plan(repeat: RepeatSchedule.weekly);
    final done = task(
      'done',
      TaskStatus.completed,
      planId: p.id,
      occurrence: '2026-11-29',
    );
    expect(projectCompleted(entry(plan: p), [done], now), true);
    expect(
      projectCompleted(entry(plan: p), [done], DateTime(2026, 12, 6)),
      false,
    );
    expect(
      projectCompleted(entry(plan: p), [done.withStatus(TaskStatus.open)], now),
      false,
    );
  });
  test(
    'legacy group completion keeps other orchard members out of the result',
    () {
      final done = task('done', TaskStatus.completed, groupId: 'legacy');
      final foreign = OrchardTask(
        id: 'other',
        propertyId: 'other-orchard',
        title: 'Other',
        createdAt: now,
        groupId: 'legacy',
        itemId: 'plant',
        status: TaskStatus.open,
      );
      expect(projectCompleted(entry(task: done), [done, foreign], now), true);
    },
  );
}
