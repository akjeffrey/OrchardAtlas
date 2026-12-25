import 'task_clipboard_screen.dart';
import '../application/task_projects.dart';
import '../domain/task_projects.dart';
import 'task_project_widgets.dart';
import '../domain/assistant.dart';
import '../application/assistant.dart';
import '../domain/extensions.dart';
import 'task_schedule_fields.dart';
import 'orchard_theme.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../application/providers.dart';
import '../domain/models.dart';
import '../domain/landscape.dart';
import '../domain/filters.dart';
import '../domain/work.dart';
import 'common.dart';
import 'task_editor.dart';
import '../application/extensions.dart';
import 'classification_picker.dart';
import 'sections_screen.dart';

class TaskTarget {
  const TaskTarget({this.sectionId, this.cropId});
  final String? sectionId, cropId;
}

class TasksScreen extends StatelessWidget {
  const TasksScreen({super.key, this.itemId});
  final String? itemId;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Plant tasks')),
    body: TasksPane(itemId: itemId),
  );
}

class TaskMemberTile extends ConsumerWidget {
  const TaskMemberTile(this.task, {super.key, this.showTitle = true});
  final OrchardTask task;
  final bool showTitle;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plant = ref
        .watch(plantsProvider)
        .valueOrNull
        ?.value
        .where((p) => p.id == task.itemId)
        .firstOrNull;
    final section = ref
        .watch(sectionsProvider)
        .valueOrNull
        ?.value
        .where((s) => s.id == task.sectionId)
        .firstOrNull;
    final crop = ref
        .watch(cropsProvider)
        .valueOrNull
        ?.value
        .where((c) => c.id == task.cropId)
        .firstOrNull;
    final target =
        plant?.name ??
        section?.name ??
        crop?.label ??
        (task.itemId == null && task.sectionId == null && task.cropId == null
            ? 'Whole property'
            : 'Target unavailable');
    final canEdit = ref.watch(canEditOrchardProvider);
    final linkedPlan = planForTask(
      task,
      ref.watch(taskPlansProvider).valueOrNull ?? [],
    );
    void changeStatus(TaskStatus status) {
      try {
        if (!ref.read(canEditOrchardProvider) ||
            ref.read(placeProvider).asData?.value.id != task.propertyId) {
          throw StateError('Orchard access changed. Reopen this task.');
        }
        ref
            .read(commandsProvider)
            .changeTaskStatus(
              task,
              status,
              ref.read(userProvider).valueOrNull?.id ??
                  ref.read(placeProvider).value!.ownerId,
            );
      } catch (e) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }

    return ListTile(
      title: Row(
        children: [
          Expanded(child: Text(showTitle ? task.title : target)),
          if (showTitle &&
              linkedPlan == null &&
              task.groupId == null &&
              canEdit)
            IconButton(
              tooltip: 'Edit task & reminders',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () {
                final plan = ref
                    .read(taskPlansProvider)
                    .valueOrNull
                    ?.where((p) => p.id == task.planId)
                    .firstOrNull;
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => TaskEditor(task: task, plan: plan),
                  ),
                );
              },
            ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinkedTaskText(
            '${showTitle ? '$target · ' : ''}${task.dueDate ?? 'No start date'}${task.endDate == null ? '' : ' – ${task.endDate}'} · ${task.status.name}${task.completedOn == null ? '' : ' · completed ${task.completedOn}'}${task.notes.isEmpty ? '' : '\n${task.notes}'}',
          ),
          if (showTitle && linkedPlan == null && task.groupId == null)
            TaskProjectAction(task.id),
        ],
      ),
      onTap: plant != null
          ? () => context.push('/plants/${plant.id}')
          : section != null
          ? () => context.push('/sections/${section.id}')
          : crop != null
          ? () => context.push('/crops/${crop.id}')
          : null,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showTitle) TaskImage(linkedPlan?.id ?? task.groupId ?? task.id),
          Tooltip(
            message: task.status == TaskStatus.completed
                ? 'Mark task incomplete'
                : 'Mark task complete',
            child: Checkbox(
              value: task.status == TaskStatus.completed,
              onChanged: canEdit
                  ? (checked) => changeStatus(
                      checked! ? TaskStatus.completed : TaskStatus.open,
                    )
                  : null,
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: task.status == TaskStatus.skipped
                ? 'Reopen skipped task'
                : 'Skip task',
            icon: const Icon(Icons.redo_rounded),
            isSelected: task.status == TaskStatus.skipped,
            onPressed: canEdit
                ? () => changeStatus(
                    task.status == TaskStatus.skipped
                        ? TaskStatus.open
                        : TaskStatus.skipped,
                  )
                : null,
          ),
          IconButton(
            tooltip: 'Delete task',
            icon: const Icon(Icons.delete_outline),
            onPressed: !canEdit
                ? null
                : () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('Delete task?'),
                        content: Text(
                          '${showTitle ? task.title : target} will be removed from this checklist. '
                          '${task.planId == null && task.groupId == null ? '' : 'Only this entry is removed; future repeats and other targets remain. '}'
                          '${task.eventType == null ? '' : 'Its linked completion activity will also be removed.'}',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('Keep task'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true && context.mounted) {
                      changeStatus(TaskStatus.deleted);
                    }
                  },
          ),
        ],
      ),
    );
  }
}

String groupProgress(List<OrchardTask> members) {
  final done = members.where((t) => t.status == TaskStatus.completed).length,
      open = members.where((t) => t.status == TaskStatus.open).length;
  return '$done of ${members.length} completed · $open remaining · ${members.length - done - open} skipped/cancelled';
}

class TaskGroupScreen extends ConsumerStatefulWidget {
  const TaskGroupScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<TaskGroupScreen> createState() => _TaskGroupState();
}

class _TaskGroupState extends ConsumerState<TaskGroupScreen> {
  String? selected;
  String query = '';
  TaskStatus? status;
  @override
  Widget build(BuildContext context) {
    final plan = ref
        .watch(taskPlansProvider)
        .valueOrNull
        ?.where((p) => p.id == widget.id)
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Group task checklist')),
      body: ref
          .watch(tasksProvider)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ErrorPanel(e),
            data: (snapshot) {
              final all = snapshot.value
                  .where(
                    (t) =>
                        t.groupId == widget.id ||
                        t.planId == widget.id ||
                        (plan?.legacyIds.contains(t.id) ?? false),
                  )
                  .toList();
              if (plan?.deleted == true) {
                return const ErrorPanel(
                  'This task has been deleted. Completed plant activities are retained.',
                );
              }
              if (all.isEmpty && plan == null) {
                return const ErrorPanel('Task group unavailable');
              }
              final dates =
                  all
                      .map(
                        (t) => plan == null
                            ? t.occurrenceOn
                            : taskCycleKey(t, plan),
                      )
                      .whereType<String>()
                      .toSet()
                      .toList()
                    ..sort((a, b) => b.compareTo(a));
              final current = plan == null
                  ? dates.firstOrNull
                  : occurrenceDates(plan, DateTime.now()).last;
              if (current != null && !dates.contains(current)) {
                dates.insert(0, current);
              }
              final labels = <String, String>{};
              for (final t in all) {
                final key = plan == null
                    ? t.occurrenceOn
                    : taskCycleKey(t, plan);
                if (key != null && t.dueDate != null) {
                  labels.putIfAbsent(key, () => t.dueDate!);
                }
              }
              if (plan != null) {
                for (final o in taskOccurrences(plan, DateTime.now())) {
                  if (o.startsOn != null) {
                    labels[o.key] = o.startsOn!;
                  }
                }
              }
              String occurrenceLabel(String key) => labels[key] ?? 'Not dated';
              dates.sort(
                (a, b) => occurrenceLabel(b).compareTo(occurrenceLabel(a)),
              );
              final date = selected != null && dates.contains(selected)
                  ? selected
                  : current;
              final members = all
                  .where(
                    (t) =>
                        t.status != TaskStatus.deleted &&
                        !t.membershipExcluded &&
                        (date == null ||
                            (plan == null
                                    ? t.occurrenceOn
                                    : taskCycleKey(t, plan)) ==
                                date),
                  )
                  .toList();
              final plants =
                  ref.watch(plantsProvider).valueOrNull?.value ??
                  <ManagedPlant>[];
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          plan?.title ??
                              all
                                  .where((t) => t.status == TaskStatus.open)
                                  .firstOrNull
                                  ?.title ??
                              all.first.title,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                      if (ref.watch(canEditOrchardProvider))
                        IconButton(
                          tooltip: 'Edit task & reminders',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => plan != null
                                  ? TaskEditor(plan: plan)
                                  : TaskEditor(
                                      task:
                                          all
                                              .where(
                                                (t) =>
                                                    t.status == TaskStatus.open,
                                              )
                                              .firstOrNull ??
                                          all.first,
                                      legacyGroup: true,
                                    ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Row(
                    children: [
                      TaskImage(widget.id, size: 56),
                      TaskProjectAction(widget.id),
                    ],
                  ),
                  if ((plan?.notes ?? all.firstOrNull?.notes ?? '').isNotEmpty)
                    LinkedTaskText(plan?.notes ?? all.first.notes),
                  Text(groupProgress(members)),
                  Text(
                    plan == null
                        ? 'Legacy checklist: existing membership retained.'
                        : 'New matching plants join automatically. Each occurrence retains its own completion history.',
                  ),
                  if (dates.isNotEmpty)
                    DropdownButtonFormField<String>(
                      key: ValueKey('occurrence-$date'),
                      initialValue: date,
                      decoration: const InputDecoration(
                        labelText: 'Occurrence / history',
                      ),
                      items: [
                        for (final d in dates)
                          DropdownMenuItem(
                            value: d,
                            child: Text(occurrenceLabel(d)),
                          ),
                      ],
                      onChanged: (v) => setState(() => selected = v),
                    ),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Filter checklist',
                    ),
                    onChanged: (v) => setState(() => query = v),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: '',
                    decoration: const InputDecoration(
                      labelText: 'Completion filter',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All statuses'),
                      ),
                      for (final s in TaskStatus.values.where(
                        (s) => s != TaskStatus.deleted,
                      ))
                        DropdownMenuItem(value: s.name, child: Text(s.name)),
                    ],
                    onChanged: (v) => setState(
                      () => status = v == ''
                          ? null
                          : TaskStatus.values.byName(v!),
                    ),
                  ),
                  if (members.isEmpty)
                    Text(
                      all.any(
                            (t) =>
                                t.status == TaskStatus.deleted &&
                                (date == null || t.occurrenceOn == date),
                          )
                          ? 'No remaining tasks for this occurrence.'
                          : 'No matching targets yet. This task remains valid.',
                    ),
                  for (final t in members.where(
                    (t) =>
                        (status == null || t.status == status) &&
                        '${plants.where((p) => p.id == t.itemId).firstOrNull?.name ?? ''} ${t.title}'
                            .toLowerCase()
                            .contains(query.toLowerCase()),
                  ))
                    TaskMemberTile(t, showTitle: false),
                ],
              );
            },
          ),
    );
  }
}

class TasksPane extends ConsumerStatefulWidget {
  const TasksPane({super.key, this.itemId, this.taxonId});
  final String? taxonId;
  final String? itemId;
  @override
  ConsumerState<TasksPane> createState() => _TasksState();
}

class _TasksState extends ConsumerState<TasksPane> {
  TaskWindow window = TaskWindow.all;
  TaskSort sort = TaskSort.dueDate;
  String query = '', classification = '';
  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      try {
        final place = await ref.read(placeProvider.future);
        final saved = await ref
            .read(mapViewRepositoryProvider)
            .loadTaskSort(place.ownerId);
        if (mounted) {
          setState(() => sort = TaskSort.values.byName(saved ?? 'dueDate'));
        }
      } catch (_) {}
    });
  }

  TaskStatus? status = TaskStatus.open;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<TaskWindow>(
                initialValue: window,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Due window'),
                items: [
                  for (final w in TaskWindow.values)
                    DropdownMenuItem(
                      value: w,
                      child: Text(switch (w) {
                        TaskWindow.all => 'All dates',
                        TaskWindow.today => 'Today / overdue',
                        TaskWindow.thisWeek => 'This week',
                        TaskWindow.upcoming => 'Upcoming / undated',
                      }, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (w) => setState(() => window = w!),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: status?.name ?? 'all',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Task status'),
                items: [
                  const DropdownMenuItem(
                    value: 'all',
                    child: Text('All statuses'),
                  ),
                  for (final s in TaskStatus.values.where(
                    (s) => s != TaskStatus.deleted,
                  ))
                    DropdownMenuItem(value: s.name, child: Text(s.name)),
                ],
                onChanged: (s) => setState(
                  () =>
                      status = s == 'all' ? null : TaskStatus.values.byName(s!),
                ),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(labelText: 'Filter tasks'),
              onChanged: (q) => setState(() => query = q),
            ),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<TaskSort>(
                    key: ValueKey(sort),
                    initialValue: sort,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Sort tasks'),
                    items: [
                      for (final s in TaskSort.values)
                        DropdownMenuItem(
                          value: s,
                          child: Text(
                            s == TaskSort.dueDate
                                ? 'Undated, next due, overdue'
                                : s.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) async {
                      setState(() => sort = v!);
                      try {
                        final place = await ref.read(placeProvider.future);
                        await ref
                            .read(mapViewRepositoryProvider)
                            .saveTaskSort(place.ownerId, v!.name);
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text('$e')));
                        }
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: '',
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Classification',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All types'),
                      ),
                      for (final t in ref.watch(taxonomyProvider).taxa)
                        DropdownMenuItem(
                          value: t.id,
                          child: Text(t.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => setState(() => classification = v!),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      Wrap(
        alignment: WrapAlignment.center,
        children: [
          TextButton.icon(
            onPressed: ref.watch(viewOnlyOrchardProvider)
                ? null
                : () => context.push('/tasks/new', extra: widget.itemId),
            icon: const Icon(Icons.add_task),
            label: const Text('Add task'),
          ),
          const PlannerButton(),
        ],
      ),
      const Text(
        'Use Edit task & reminders to enable notifications for a task or group.',
      ),
      Expanded(
        child: ref
            .watch(tasksProvider)
            .when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  ErrorPanel(e, retry: () => ref.invalidate(tasksProvider)),
              data: (snapshot) {
                final planState = ref.watch(taskPlansProvider);
                final appearanceState = ref.watch(taskAppearancesProvider);
                if (planState.hasError || appearanceState.hasError) {
                  return ErrorPanel(
                    planState.error ?? appearanceState.error!,
                    retry: () {
                      ref.invalidate(taskPlansProvider);
                      ref.invalidate(
                        recordsProvider(RecordKind.taskAppearance),
                      );
                    },
                  );
                }
                final plans = planState.asData?.value;
                final appearances = appearanceState.asData?.value;
                if (plans == null || appearances == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                final taxonomy = ref.watch(taxonomyProvider);
                final lookup = TaskPlanLookup(plans);
                bool isProject(OrchardTask t) =>
                    appearances[lookup.forTask(t)?.id ?? t.groupId ?? t.id]
                        ?.isProject ??
                    false;
                final currentKeys = {
                  for (final p in plans.where((p) => !p.deleted))
                    p.id: occurrenceDates(p, DateTime.now()).last,
                };
                final selectedTaxon =
                    widget.taxonId ??
                    (classification.isEmpty ? null : classification);
                final taxa = selectedTaxon == null
                    ? null
                    : taxonomy.descendants(selectedTaxon);
                final plants =
                    ref.watch(plantsProvider).valueOrNull?.value ??
                    <ManagedPlant>[];
                final crops =
                    ref.watch(cropsProvider).valueOrNull?.value ??
                    <CropPlanting>[];
                bool inCurrentOccurrence(OrchardTask t) {
                  final p = lookup.forTask(t);
                  return !t.membershipExcluded &&
                      t.status != TaskStatus.deleted &&
                      (p == null ||
                          !p.deleted &&
                              taskCycleKey(t, p) == currentKeys[p.id]);
                }

                String? groupKey(OrchardTask t) =>
                    lookup.forTask(t)?.id ?? t.groupId;
                List<OrchardTask> groupMembers(OrchardTask t) {
                  final p = lookup.forTask(t);
                  return snapshot.value
                      .where(
                        (other) =>
                            !other.membershipExcluded &&
                            other.status != TaskStatus.deleted &&
                            !(lookup.forTask(other)?.deleted ?? false) &&
                            groupKey(other) == groupKey(t) &&
                            (p == null
                                ? other.occurrenceOn == t.occurrenceOn
                                : taskCycleKey(other, p) == taskCycleKey(t, p)),
                      )
                      .toList();
                }

                String scopeLabel(OrchardTask t) {
                  final p = lookup.forTask(t);
                  if (p == null) {
                    return t.groupScope;
                  }
                  if (p.taxonId != null &&
                      taxonomy.taxa.any((v) => v.id == p.taxonId)) {
                    return taxonomy
                        .ancestry(p.taxonId!)
                        .map((v) => v.name)
                        .join(' › ');
                  }
                  return switch (p.target) {
                    'property' => 'Whole orchard',
                    'manual' => 'Selected plants',
                    'plants' => 'Matching plants',
                    'crop' || 'crops' => 'Seasonal plantings',
                    'section' || 'sections' => 'Areas / Rows',
                    _ => 'Plant',
                  };
                }

                final filtered =
                    snapshot.value
                        .where(
                          (t) =>
                              !isProject(t) &&
                              inCurrentOccurrence(t) &&
                              (widget.itemId == null ||
                                  t.itemId == widget.itemId) &&
                              (status == null || t.status == status) &&
                              taskInWindow(t, window, DateTime.now()) &&
                              '${t.title} ${t.notes} ${plants.where((p) => p.id == t.itemId).firstOrNull?.name ?? ''}'
                                  .toLowerCase()
                                  .contains(query.toLowerCase()) &&
                              (taxa == null ||
                                  plants.any(
                                    (p) =>
                                        p.id == t.itemId &&
                                        taxa.contains(p.taxonId),
                                  ) ||
                                  crops.any(
                                    (c) =>
                                        c.id == t.cropId &&
                                        taxa.contains(c.taxonId),
                                  )) &&
                              true,
                        )
                        .toList()
                      ..sort(
                        (a, b) => compareTasks(a, b, sort, DateTime.now()),
                      );
                final emptyPlans = plans
                    .where(
                      (p) =>
                          !p.deleted &&
                          !(appearances[p.id]?.isProject ?? false) &&
                          !snapshot.value.any(
                            (t) =>
                                lookup.forTask(t)?.id == p.id &&
                                inCurrentOccurrence(t),
                          ) &&
                          widget.itemId == null &&
                          (taxa == null ||
                              p.taxonId == null ||
                              taxonomy
                                  .descendants(p.taxonId!)
                                  .contains(selectedTaxon) ||
                              taxa.contains(p.taxonId)) &&
                          p.title.toLowerCase().contains(query.toLowerCase()),
                    )
                    .toList();
                final seen = <String>{};
                final entries = filtered
                    .where(
                      (t) =>
                          widget.itemId != null ||
                          groupKey(t) == null ||
                          seen.add(groupKey(t)!),
                    )
                    .toList();
                return Column(
                  children: [
                    SyncStatus(snapshot),
                    Expanded(
                      child: entries.isEmpty && emptyPlans.isEmpty
                          ? const Center(
                              child: Text('No tasks match these filters.'),
                            )
                          : ListView(
                              padding: const EdgeInsets.only(bottom: 96),
                              children: [
                                for (final plan in emptyPlans)
                                  ListTile(
                                    leading: TaskImage(plan.id),
                                    trailing: TaskProjectAction(plan.id),
                                    title: Text(plan.title),
                                    subtitle: const Text(
                                      'No matching targets yet · task saved',
                                    ),
                                    onTap: () =>
                                        context.push('/task-groups/${plan.id}'),
                                  ),
                                for (final task in entries)
                                  if (groupKey(task) != null &&
                                      widget.itemId == null)
                                    ListTile(
                                      leading: TaskImage(groupKey(task)!),
                                      title: Text(
                                        lookup.forTask(task)?.title ??
                                            task.title,
                                      ),
                                      subtitle: LinkedTaskText(
                                        '${scopeLabel(task)}\n${groupProgress(groupMembers(task))}\n${lookup.forTask(task)?.notes ?? task.notes}',
                                      ),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          TaskProjectAction(groupKey(task)!),
                                          const Icon(Icons.chevron_right),
                                        ],
                                      ),
                                      onTap: () => context.push(
                                        '/task-groups/${groupKey(task)}',
                                      ),
                                    )
                                  else
                                    TaskMemberTile(task),
                              ],
                            ),
                    ),
                  ],
                );
              },
            ),
      ),
    ],
  );
}

class TaskFormScreen extends ConsumerStatefulWidget {
  const TaskFormScreen({
    super.key,
    this.itemId,
    this.sectionId,
    this.cropId,
    this.draft,
    this.initialProject = false,
  });
  final String? itemId, sectionId, cropId;
  final TaskDraft? draft;
  final bool initialProject;
  @override
  ConsumerState<TaskFormScreen> createState() => _TaskFormState();
}

class _TaskFormState extends ConsumerState<TaskFormScreen> {
  final title = TextEditingController(), notes = TextEditingController();
  String target = '', scopeTaxon = '', scopeSection = '';
  SectionKind scopeKind = SectionKind.row;
  DateTime? dueDate = DateTime.now();
  String? endDate;
  List<int> offsets = [];
  final taskId = const Uuid().v4();
  String? error;
  bool busy = false;
  late TaskAppearance appearance;
  RepeatSchedule repeat = RepeatSchedule.none;
  String repeatEvery = '1';
  ActivityType? eventType;
  HarvestUnit eventUnit = HarvestUnit.kg;
  final eventQuantity = TextEditingController();
  @override
  void initState() {
    super.initState();
    appearance = TaskAppearance(isProject: widget.initialProject);
    target =
        widget.itemId ??
        (widget.sectionId != null
            ? 'section:${widget.sectionId}'
            : widget.cropId != null
            ? 'crop:${widget.cropId}'
            : '');
    final draft = widget.draft;
    if (draft != null) {
      title.text = draft.title;
      notes.text = draft.notes;
      dueDate = draft.startDate == null
          ? null
          : parseCalendarDate(draft.startDate!);
      endDate = draft.endDate;
      repeat = draft.repeat;
      eventType = draft.eventType;
      scopeTaxon = draft.taxonId ?? '';
      if (scopeTaxon.isNotEmpty) target = '__group__';
    }
  }

  @override
  void dispose() {
    title.dispose();
    notes.dispose();
    eventQuantity.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy || !ref.read(canEditOrchardProvider)) {
      return;
    }
    setState(() => busy = true);
    try {
      validateTaskDates(
        dueDate == null ? null : calendarDate(dueDate!),
        endDate,
      );
      if (offsets.isNotEmpty &&
          !await ref.read(reminderSchedulerProvider).requestPermission()) {
        throw StateError(
          'Enable OrchardAtlas notifications in device settings',
        );
      }
      final place = await ref.read(placeProvider.future);
      final plants = await ref.read(plantsProvider.future);
      final sections = await ref.read(sectionsProvider.future);
      if (!mounted) {
        return;
      }
      final repo = ref.read(orchardRepositoryProvider);
      requiredText(title.text, 'Task title');
      if (appearance.isProject || appearance.image != null) {
        if ((await ref.read(placeProvider.future)).id != place.id ||
            !ref.read(canEditOrchardProvider)) {
          throw StateError('Orchard access changed. Try again.');
        }
        await ref
            .read(orchardRecordsProvider)
            .putRecord(
              place.id,
              RecordKind.taskAppearance,
              taskId,
              appearance.toMap(),
            );
      }
      if (widget.draft != null ||
          target.startsWith('__') ||
          repeat != RepeatSchedule.none ||
          eventType != null) {
        final crops = await ref.read(cropsProvider.future);
        final plan = TaskPlan(
          id: taskId,
          propertyId: place.id,
          title: title.text,
          createdAt: DateTime.now().toUtc(),
          target: target == '__group__'
              ? 'plants'
              : target == '__sections__'
              ? 'sections'
              : target == '__crops__'
              ? 'crops'
              : target.startsWith('section:')
              ? 'section'
              : target.startsWith('crop:')
              ? 'crop'
              : target.isEmpty
              ? 'property'
              : 'plant',
          itemId:
              target.isEmpty || target.startsWith('__') || target.contains(':')
              ? null
              : target,
          sectionId: target.startsWith('section:')
              ? target.substring(8)
              : scopeSection.isEmpty
              ? null
              : scopeSection,
          cropId: target.startsWith('crop:') ? target.substring(5) : null,
          taxonId: scopeTaxon.isEmpty ? null : scopeTaxon,
          sectionKind: scopeKind,
          dueDate: dueDate == null ? null : calendarDate(dueDate!),
          endDate: endDate,
          repeat: repeat,
          repeatEvery: repeat == RepeatSchedule.none
              ? 1
              : int.tryParse(repeatEvery) ?? 0,
          eventType: eventType,
          eventHarvest: eventType == ActivityType.harvest
              ? Harvest(double.parse(eventQuantity.text), eventUnit)
              : null,
          notes: notes.text,
        );
        final existing = await ref.read(tasksProvider.future);
        if ((await ref.read(placeProvider.future)).id != place.id ||
            !ref.read(canEditOrchardProvider)) {
          throw StateError('Orchard access changed. Try again.');
        }
        await repo.saveTaskDefinition(
          plan,
          expandPlans(
            plans: [plan],
            existing: existing.value,
            plants: plants.value,
            sections: sections.value,
            crops: crops.value,
            taxonomy: ref.read(taxonomyProvider),
            now: DateTime.now(),
          ),
        );
      } else {
        repo.saveTask(
          OrchardTask(
            id: taskId,
            propertyId: place.id,
            title: title.text,
            notes: notes.text,
            itemId: target.isEmpty || target.contains(':') ? null : target,
            sectionId: target.startsWith('section:')
                ? target.substring(8)
                : null,
            cropId: target.startsWith('crop:') ? target.substring(5) : null,
            dueDate: dueDate == null ? null : calendarDate(dueDate!),
            endDate: endDate,
            createdAt: DateTime.now().toUtc(),
          ),
        );
      }
      if (offsets.isNotEmpty) {
        await ref.read(orchardRecordsProvider).putRecord(
          place.id,
          RecordKind.reminder,
          taskId,
          {'offsets': offsets},
        );
      }
      if (widget.draft?.sourceId != null) {
        try {
          await ref
              .read(sharedInboxRepositoryProvider)
              .dismiss(widget.draft!.sourceId!);
          ref.invalidate(sharedInboxProvider);
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Task saved; the source link is still in your inbox.',
                ),
              ),
            );
          }
        }
      }
      if (!mounted) {
        return;
      }
      if (context.canPop()) {
        context.pop(true);
      } else {
        context.go('/');
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = '$e');
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = ref.watch(canEditOrchardProvider);
    final plants = ref.watch(plantsProvider);
    final sections =
        ref.watch(sectionsProvider).valueOrNull?.value ?? <OrchardSection>[];
    final crops =
        ref.watch(cropsProvider).valueOrNull?.value ?? <CropPlanting>[];
    final taxonomy = ref.watch(taxonomyProvider);
    final taxonIds = scopeTaxon.isEmpty
            ? null
            : taxonomy.descendants(scopeTaxon),
        sectionIds = scopeSection.isEmpty
            ? null
            : sectionDescendants(scopeSection, sections);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Add task'),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.content_paste_go),
            label: const Text('GPT template'),
            onPressed: () async {
              final created = await openTaskClipboard(
                context,
                projects: appearance.isProject,
              );
              if (created == true && context.mounted) {
                Navigator.pop(context, true);
              }
            },
          ),
        ],
      ),
      body: plants.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorPanel(e),
        data: (snapshot) {
          final count =
              crops
                  .where(
                    (c) =>
                        c.status == CropStatus.growing &&
                        (taxonIds == null || taxonIds.contains(c.taxonId)) &&
                        (sectionIds == null ||
                            sectionIds.contains(c.sectionId)),
                  )
                  .length +
              snapshot.value
                  .where(
                    (p) =>
                        p.status == ItemStatus.active &&
                        (taxonIds == null || taxonIds.contains(p.taxonId)) &&
                        (sectionIds == null ||
                            sectionIds.contains(p.sectionId)),
                  )
                  .length;
          final choices = <String, String>{
            '': 'Whole orchard',
            '__group__': 'Group: all matching plants',
            '__sections__': 'Group: areas / rows',
            '__crops__': 'Group: seasonal crops',
            for (final p in snapshot.value)
              p.id:
                  '${p.name}${p.status == ItemStatus.archived ? ' (archived)' : ''}',
            for (final s in sections)
              'section:${s.id}': 'Area / row: ${sectionPath(s, sections)}',
            for (final c in crops)
              'crop:${c.id}': 'Crop: ${c.label} · ${c.season}',
          };
          return OrchardForm(
            title: 'Task details',
            subtitle: 'Choose what needs doing and the plants it applies to.',
            icon: Icons.checklist,
            children: [
              TextField(
                controller: title,
                maxLength: 500,
                decoration: const InputDecoration(labelText: 'Task title'),
              ),
              DropdownButtonFormField<String>(
                key: ValueKey('task-target-$target-${choices.length}'),
                initialValue: choices.containsKey(target) ? target : '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Target'),
                items: [
                  for (final e in choices.entries)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                        target = value!;
                        scopeTaxon = '';
                        scopeSection = '';
                      }),
              ),
              if (target == '' ||
                  target == '__group__' ||
                  target == '__crops__')
                ClassificationPicker(
                  value: scopeTaxon.isEmpty ? null : scopeTaxon,
                  allowAny: true,
                  allowCreate: false,
                  onChanged: (id) => setState(() {
                    scopeTaxon = id ?? '';
                    if (target != '__crops__') {
                      target = id == null ? '' : '__group__';
                      if (id == null) scopeSection = '';
                    }
                  }),
                ),
              if (target.startsWith('__')) ...[
                if (target == '__sections__')
                  DropdownButtonFormField<SectionKind>(
                    initialValue: scopeKind,
                    decoration: const InputDecoration(
                      labelText: 'Each target is a',
                    ),
                    items: [
                      for (final k in SectionKind.values)
                        DropdownMenuItem(value: k, child: Text(k.name)),
                    ],
                    onChanged: (k) => setState(() => scopeKind = k!),
                  ),
                SectionPicker(
                  value: scopeSection.isEmpty ? null : scopeSection,
                  label: 'Within area / row (includes descendants)',
                  empty: 'Whole property',
                  onChanged: (id) => setState(() => scopeSection = id ?? ''),
                ),
                Text(
                  target == '__group__'
                      ? '$count active plants will be included. New matching plants will be included automatically. Zero matches is valid.'
                      : '${target == '__sections__' ? sections.where((s) => s.kind == scopeKind && (sectionIds == null || sectionIds.contains(s.id))).length : crops.where((c) => c.status == CropStatus.growing && (taxonIds == null || taxonIds.contains(c.taxonId)) && (sectionIds == null || sectionIds.contains(c.sectionId))).length} targets will be included. New matching targets will be included automatically. Zero matches is valid.',
                ),
              ],
              DropdownButtonFormField<RepeatSchedule>(
                initialValue: repeat,
                decoration: const InputDecoration(labelText: 'Repeat'),
                items: [
                  for (final r in RepeatSchedule.values)
                    DropdownMenuItem(value: r, child: Text(r.name)),
                ],
                onChanged: (r) => setState(() => repeat = r!),
              ),
              if (repeat != RepeatSchedule.none)
                TextFormField(
                  initialValue: repeatEvery,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Repeat every (1–365)',
                    suffixText: switch (repeat) {
                      RepeatSchedule.daily => 'days',
                      RepeatSchedule.weekly => 'weeks',
                      RepeatSchedule.monthly => 'months',
                      RepeatSchedule.yearly => 'years',
                      _ => '',
                    },
                  ),
                  onChanged: (v) => repeatEvery = v,
                ),
              DropdownButtonFormField<String>(
                initialValue: eventType?.name ?? '',
                decoration: const InputDecoration(
                  labelText: 'Create plant activity on completion (optional)',
                ),
                items: [
                  const DropdownMenuItem(value: '', child: Text('No activity')),
                  for (final t in ActivityType.values.where(
                    (t) => t != ActivityType.photo,
                  ))
                    DropdownMenuItem(
                      value: t.name,
                      child: Text(activityLabel(t.name)),
                    ),
                ],
                onChanged: (t) => setState(
                  () => eventType = t == ''
                      ? null
                      : ActivityType.values.byName(t!),
                ),
              ),
              if (eventType == ActivityType.harvest) ...[
                TextField(
                  controller: eventQuantity,
                  decoration: const InputDecoration(
                    labelText: 'Harvest quantity per completed plant',
                  ),
                ),
                DropdownButtonFormField<HarvestUnit>(
                  initialValue: eventUnit,
                  items: [
                    for (final u in HarvestUnit.values)
                      DropdownMenuItem(value: u, child: Text(u.name)),
                  ],
                  onChanged: (u) => eventUnit = u!,
                ),
              ],
              TaskScheduleFields(
                start: dueDate == null ? null : calendarDate(dueDate!),
                end: endDate,
                offsets: offsets,
                onDates: (s, e) => setState(() {
                  dueDate = s == null ? null : parseCalendarDate(s);
                  endDate = e;
                }),
                onReminders: (v) => setState(() => offsets = v),
              ),
              TextField(
                controller: notes,
                maxLines: 4,
                maxLength: 10000,
                decoration: const InputDecoration(labelText: 'Task notes'),
              ),
              TaskAppearanceFields(
                value: appearance,
                sourceText: () => notes.text,
                enabled: !busy && canEdit,
                onChanged: (v) => setState(() => appearance = v),
              ),
              if (error != null) Text(error!),
              FilledButton(
                onPressed: busy || !canEdit ? null : save,
                child: Text(
                  busy
                      ? 'Saving…'
                      : target.startsWith('__')
                      ? 'Create group checklist'
                      : 'Save task',
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
