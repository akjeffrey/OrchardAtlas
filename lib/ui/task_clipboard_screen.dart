import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/extensions.dart';
import '../application/providers.dart';
import '../application/task_projects.dart';
import '../domain/extensions.dart';
import '../domain/models.dart';
import '../domain/landscape.dart';
import '../domain/task_clipboard.dart';
import '../domain/task_edits.dart';
import '../domain/task_projects.dart';
import '../domain/work.dart';

Future<bool?> openTaskClipboard(
  BuildContext context, {
  bool projects = false,
  String? initial,
}) => Navigator.push<bool>(
  context,
  MaterialPageRoute(builder: (_) => _Planner(projects, initial)),
);

class PlannerButton extends StatelessWidget {
  const PlannerButton({super.key, this.projects = false});
  final bool projects;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    label: const Text('GPT & clipboard'),
    icon: const Icon(Icons.content_paste_go),
    onPressed: () => openTaskClipboard(context, projects: projects),
  );
}

class _Planner extends ConsumerStatefulWidget {
  const _Planner(this.projects, this.initial);
  final bool projects;
  final String? initial;
  @override
  ConsumerState<_Planner> createState() => _PlannerState();
}

typedef _Row = ({
  ClipboardEntry entry,
  List<OrchardTask> tasks,
  String targets,
});

class _PlannerState extends ConsumerState<_Planner> {
  late final input = TextEditingController(text: widget.initial);
  List<_Row> preview = [];
  final selected = <int>{};
  final saved = <int>{};
  bool busy = false;
  String? error, orchard, user;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void notify(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> copy(String value) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      notify('Copied to clipboard');
    } catch (_) {
      notify('Clipboard unavailable');
    }
  }

  void reset() {
    setState(() {
      preview = [];
      selected.clear();
      saved.clear();
      error = null;
    });
  }

  Future<void> paste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || busy) return;
      if (data?.text == null) {
        notify('No text on the clipboard');
        return;
      }
      input.text = data!.text!;
      review();
    } catch (_) {
      notify('Paste into the text field instead.');
    }
  }

  List<ClipboardEntry> entries() {
    final plans = ref.read(taskPlansProvider).requireValue;
    final tasks = ref.read(tasksProvider).requireValue.value;
    final looks = ref.read(taskAppearancesProvider).requireValue;
    final offsets = ref.read(recordsProvider(RecordKind.reminder)).requireValue;
    final byId = {for (final r in offsets) r['id']: reminderOffsets(r)};
    final lookup = TaskPlanLookup(plans);
    final all = {
      for (final p in plans)
        if (!p.deleted) p.id: p,
    };
    for (final t in tasks) {
      if (t.status == TaskStatus.deleted ||
          t.membershipExcluded ||
          lookup.forTask(t) != null) {
        continue;
      }
      all.putIfAbsent(t.groupId ?? t.id, () => planForLegacyTask(t, tasks));
    }
    return [
      for (final p in all.values)
        ClipboardEntry(p, looks[p.id]?.isProject ?? false, byId[p.id] ?? []),
    ];
  }

  Future<void> exportRows() async {
    final rows = entries();
    final ids = <String>{};
    var projects = widget.projects;
    var withPrompt = false;
    var query = '';
    final value = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, update) {
          final filtered = rows
              .where(
                (r) =>
                    r.project == projects &&
                    r.plan.title.toLowerCase().contains(query),
              )
              .toList();
          return FractionallySizedBox(
            heightFactor: 0.9,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                MediaQuery.viewInsetsOf(c).bottom + 12,
              ),
              child: Column(
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Tasks')),
                      ButtonSegment(value: true, label: Text('Projects')),
                    ],
                    selected: {projects},
                    onSelectionChanged: (v) =>
                        update(() => projects = v.single),
                  ),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Find by title',
                    ),
                    onChanged: (s) =>
                        update(() => query = s.trim().toLowerCase()),
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => update(
                          () => ids.addAll(filtered.map((e) => e.plan.id)),
                        ),
                        child: const Text('Select visible'),
                      ),
                      TextButton(
                        onPressed: () => update(ids.clear),
                        child: const Text('Clear'),
                      ),
                    ],
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('No matches'))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final p = filtered[i].plan;
                              return CheckboxListTile(
                                value: ids.contains(p.id),
                                onChanged: (v) => update(() {
                                  if (v!) {
                                    ids.add(p.id);
                                  } else {
                                    ids.remove(p.id);
                                  }
                                }),
                                title: Text(p.title),
                                subtitle: Text(
                                  '${p.dueDate ?? "Undated"} · ${cadence(p)} · ${p.target}',
                                ),
                              );
                            },
                          ),
                  ),
                  const Text(
                    'Includes notes, settings and target IDs. Excludes images and completion history.',
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text("Include GPT template"),
                    value: withPrompt,
                    onChanged: (v) => update(() => withPrompt = v!),
                  ),
                  FilledButton(
                    onPressed: ids.isEmpty
                        ? null
                        : () => Navigator.pop(
                            c,
                            clipboardJson(
                              rows.where((r) => ids.contains(r.plan.id)),
                            ),
                          ),
                    child: Text('Copy ${ids.length} selected'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (value != null) {
      await copy(
        withPrompt
            ? '${gptTemplate(DateTime.now(), projects)}\nUse these existing definitions as reference data:\n$value'
            : value,
      );
    }
  }

  List<_Row> expand(List<ClipboardEntry> rows) {
    final plants = ref.read(plantsProvider).requireValue.value;
    final crops = ref.read(cropsProvider).requireValue.value;
    final sections = ref.read(sectionsProvider).requireValue.value;
    final taxonomy = ref.read(taxonomyProvider);
    final labels = {
      for (final p in plants) 'p:${p.id}': p.name,
      for (final c in crops) 'c:${c.id}': c.label,
      for (final s in sections) 's:${s.id}': s.name,
      'property': 'Whole orchard',
    };
    final now = DateTime.now();
    var count = 0;
    return rows.map((entry) {
      final p = entry.plan;
      final refs = [
        if (p.itemId != null) 'p:${p.itemId}',
        if (p.sectionId != null) 's:${p.sectionId}',
        if (p.cropId != null) 'c:${p.cropId}',
        ...p.includedTargets,
        ...p.excludedTargets,
      ];
      if (refs.any((k) => !labels.containsKey(k)) ||
          p.taxonId != null && !taxonomy.taxa.any((t) => t.id == p.taxonId)) {
        throw FormatException('${p.title}: unknown target in this orchard.');
      }
      final keys = matchingTaskTargets(
        p,
        plants: plants,
        crops: crops,
        sections: sections,
        taxonomy: taxonomy,
      );
      if (keys.isEmpty) {
        throw FormatException(
          '${p.title}: no matching active targets. Check the target or use property.',
        );
      }
      if (p.eventType != null && !keys.any((k) => k.startsWith('p:'))) {
        throw FormatException(
          '${p.title}: completion activities require a plant target.',
        );
      }
      count += keys.length * taskOccurrences(p, now).length;
      if (count > 2000) {
        throw const FormatException(
          'Over 2,000 occurrences. Use a more recent start date, fewer targets or split the batch.',
        );
      }
      final tasks = expandPlans(
        plans: [p],
        existing: [],
        plants: plants,
        crops: crops,
        sections: sections,
        taxonomy: taxonomy,
        now: now,
      );
      return (
        entry: entry,
        tasks: tasks,
        targets:
            '${keys.take(3).map((k) => labels[k]).join(", ")}${keys.length > 3 ? " +${keys.length - 3}" : ""}',
      );
    }).toList();
  }

  void review() {
    reset();
    try {
      orchard = ref.read(placeProvider).requireValue.id;
      user = ref.read(userProvider).valueOrNull?.id;
      final rows = expand(
        parseClipboard(
          input.text,
          orchard!,
          DateTime.now(),
          projects: widget.projects,
        ),
      );
      final seen = entries().map(signature).toSet();
      setState(() {
        preview = rows;
        for (final (i, r) in rows.indexed) {
          if (seen.add(signature(r.entry))) selected.add(i);
        }
      });
    } catch (e) {
      setState(() => error = e is FormatException ? e.message : e.toString());
    }
  }

  String signature(ClipboardEntry e) => jsonEncode([
    e.project,
    e.plan.title.toLowerCase(),
    e.plan.dueDate,
    e.plan.target,
    e.plan.itemId,
    e.plan.cropId,
    e.plan.sectionId,
    e.plan.taxonId,
  ]);
  void checkAccess() {
    if (!mounted ||
        !ref.read(canEditOrchardProvider) ||
        ref.read(placeProvider).requireValue.id != orchard ||
        ref.read(userProvider).valueOrNull?.id != user) {
      throw StateError('Orchard access changed. Review again.');
    }
  }

  Future<void> create() async {
    if (busy || selected.isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      checkAccess();
      final indexes = selected.toList()..sort();
      final refreshed = expand([for (final i in indexes) preview[i].entry]);
      for (final (n, i) in indexes.indexed) {
        if (!listEquals(
          refreshed[n].tasks.map((t) => t.id).toList()..sort(),
          preview[i].tasks.map((t) => t.id).toList()..sort(),
        )) {
          throw StateError('Targets or dates changed. Review again.');
        }
      }
      if (indexes.any((i) => preview[i].entry.reminders.isNotEmpty) &&
          !await ref.read(reminderSchedulerProvider).requestPermission()) {
        throw StateError(
          'Allow notifications or remove reminders before saving.',
        );
      }
      for (final i in indexes) {
        checkAccess();
        final row = preview[i], e = row.entry, p = e.plan;
        final records = ref.read(orchardRecordsProvider);
        if (e.project) {
          await records.putRecord(
            p.propertyId,
            RecordKind.taskAppearance,
            p.id,
            TaskAppearance(isProject: true).toMap(),
          );
        }
        checkAccess();
        if (e.reminders.isNotEmpty) {
          await records.putRecord(p.propertyId, RecordKind.reminder, p.id, {
            'offsets': e.reminders,
          });
        }
        checkAccess();
        await ref
            .read(orchardRepositoryProvider)
            .saveTaskDefinition(p, row.tasks);
        saved.add(i);
        selected.remove(i);
      }
      if (mounted) {
        notify('Created ${saved.length} items');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) setState(() => error = '${saved.length} saved. $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = ref.watch(canEditOrchardProvider);
    final state = <AsyncValue<dynamic>>[
      ref.watch(placeProvider),
      ref.watch(taskPlansProvider),
      ref.watch(tasksProvider),
      ref.watch(taskAppearancesProvider),
      ref.watch(recordsProvider(RecordKind.reminder)),
      ref.watch(plantsProvider),
      ref.watch(cropsProvider),
      ref.watch(sectionsProvider),
    ];
    final ready = state.every((s) => s.hasValue);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('GPT & clipboard')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Plan with GPT',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Text(
                'Copy the template, add your request in GPT, then paste its JSON here. You can include selected existing work. Nothing is sent automatically.',
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => copy(
                            gptTemplate(DateTime.now(), widget.projects),
                          ),
                    icon: const Icon(Icons.copy),
                    label: const Text('Copy GPT template'),
                  ),
                  OutlinedButton.icon(
                    onPressed: ready && !busy ? exportRows : null,
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Export selected'),
                  ),
                ],
              ),
              if (ready)
                TextButton.icon(
                  icon: const Icon(Icons.park_outlined),
                  label: const Text('Copy orchard target list'),
                  onPressed: busy
                      ? null
                      : () async {
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                              title: const Text('Copy target names and IDs?'),
                              content: const Text(
                                'This includes plant, crop, section and classification names and IDs for GPT. Locations and notes are excluded.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(c),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(c, true),
                                  child: const Text('Copy'),
                                ),
                              ],
                            ),
                          );
                          if (confirmed == true && mounted) {
                            await copy(
                              jsonEncode({
                                'itemId': {
                                  for (final p
                                      in ref
                                          .read(plantsProvider)
                                          .requireValue
                                          .value)
                                    if (p.status == ItemStatus.active)
                                      p.id: p.name,
                                },
                                'sectionId': {
                                  for (final s
                                      in ref
                                          .read(sectionsProvider)
                                          .requireValue
                                          .value)
                                    s.id: s.name,
                                },
                                'cropId': {
                                  for (final c
                                      in ref
                                          .read(cropsProvider)
                                          .requireValue
                                          .value)
                                    if (c.status == CropStatus.growing)
                                      c.id: c.label,
                                },
                                'taxonId': {
                                  for (final t
                                      in ref.read(taxonomyProvider).taxa)
                                    t.id: t.name,
                                },
                              }),
                            );
                          }
                        },
                ),
              if (state.any((v) => v.hasError))
                const Text(
                  'Could not load orchard records. Reopen this screen to retry.',
                )
              else if (!ready)
                const LinearProgressIndicator(),
              if (editable) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: input,
                  enabled: !busy,
                  minLines: 3,
                  maxLines: 7,
                  onChanged: (_) => reset(),
                  decoration: const InputDecoration(
                    labelText: 'GPT response',
                    border: OutlineInputBorder(),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: !ready || busy ? null : paste,
                      icon: const Icon(Icons.content_paste),
                      label: const Text('Paste & review'),
                    ),
                    TextButton(
                      onPressed: !ready || busy ? null : review,
                      child: const Text('Review text'),
                    ),
                  ],
                ),
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (preview.isNotEmpty) ...[
                  Text(
                    '${preview.length} items · ${selected.fold<int>(0, (sum, i) => sum + preview[i].tasks.length)} scheduled entries selected',
                  ),
                  const Text(
                    'Creates new work only. Possible duplicates start unchecked. Tap the icon to switch task or project. Reminders use 9 AM local time.',
                  ),
                  for (final (i, r) in preview.indexed)
                    Card(
                      child: CheckboxListTile(
                        value: saved.contains(i) || selected.contains(i),
                        onChanged: busy || saved.contains(i)
                            ? null
                            : (v) => setState(() {
                                if (v!) {
                                  selected.add(i);
                                } else {
                                  selected.remove(i);
                                }
                              }),
                        title: Text(
                          '${saved.contains(i) ? "Saved · " : ""}${r.entry.project ? "Project" : "Task"} · ${r.entry.plan.title}',
                        ),
                        secondary: IconButton(
                          tooltip: r.entry.project
                              ? 'Switch to task'
                              : 'Switch to project',
                          icon: Icon(
                            r.entry.project
                                ? Icons.dashboard_outlined
                                : Icons.task_alt,
                          ),
                          onPressed: busy || saved.contains(i)
                              ? null
                              : () => setState(() {
                                  final e = r.entry;
                                  preview[i] = (
                                    entry: ClipboardEntry(
                                      e.plan,
                                      !e.project,
                                      e.reminders,
                                    ),
                                    tasks: r.tasks,
                                    targets: r.targets,
                                  );
                                }),
                        ),
                        subtitle: Text(describe(r)),
                      ),
                    ),
                ],
              ] else
                const Text('Only orchard editors can create work.'),
            ],
          ),
        ),
        bottomNavigationBar: editable && preview.isNotEmpty
            ? SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton(
                    onPressed: busy || selected.isEmpty ? null : create,
                    child: Text('Create ${selected.length} selected'),
                  ),
                ),
              )
            : null,
      ),
    );
  }

  String describe(_Row row) {
    final p = row.entry.plan;
    return [
      '${p.dueDate ?? "Undated"}${p.endDate == null ? "" : " – ${p.endDate}"} · ${cadence(p)}',
      '${p.target} · ${row.targets} · ${row.tasks.length} entries',
      if (row.entry.reminders.isNotEmpty)
        'Days before: ${row.entry.reminders.join(", ")}',
      if (p.eventType != null)
        'On completion: ${p.eventType!.name} ${p.eventHarvest == null ? "" : "${p.eventHarvest!.quantity} ${p.eventHarvest!.unit.name}"}',
      if (p.notes.isNotEmpty) p.notes,
    ].join('\n');
  }
}
