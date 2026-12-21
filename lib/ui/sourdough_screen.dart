import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../application/extensions.dart';
import '../application/providers.dart';
import '../domain/extensions.dart';
import '../domain/sourdough.dart';
import 'common.dart';
import 'orchard_theme.dart';

const _kind = RecordKind.sourdough;

Future<void> _save(
  BuildContext context,
  WidgetRef ref,
  Starter starter, {
  bool remove = false,
}) async {
  try {
    final place = ref.read(placeProvider).requireValue;
    final repo = ref.read(orchardRecordsProvider);
    if (remove) {
      await repo.removeRecord(place.id, _kind, starter.id);
    } else {
      await repo.putRecord(place.id, _kind, starter.id, starter.toMap());
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not save starter: $e')));
    }
  }
}

Future<void> addStarter(
  BuildContext context,
  WidgetRef ref, [
  Starter? current,
]) async {
  var name = current?.name ?? '';
  var fridge = current?.fridge ?? false;
  final result = await showDialog<Starter>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(current == null ? 'Add starter' : 'Edit starter'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: name,
              autofocus: true,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Starter name'),
              onChanged: (v) => update(() => name = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(fridge ? 'Fridge' : 'Countertop'),
              subtitle: Text(fridge ? 'Feed weekly' : 'Feed daily'),
              value: fridge,
              onChanged: (v) => update(() => fridge = v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: name.trim().isEmpty
                ? null
                : () => Navigator.pop(
                    dialog,
                    current?.copyWith(name: name.trim(), fridge: fridge) ??
                        Starter(
                          const Uuid().v4(),
                          name.trim(),
                          fridge,
                          null,
                          [],
                        ),
                  ),
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (result != null && context.mounted) await _save(context, ref, result);
}

class SourdoughPane extends ConsumerStatefulWidget {
  const SourdoughPane({super.key});
  @override
  ConsumerState<SourdoughPane> createState() => _SourdoughPaneState();
}

class _SourdoughPaneState extends ConsumerState<SourdoughPane> {
  late final Timer timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editable = !ref.watch(viewOnlyOrchardProvider);
    return ref
        .watch(recordsProvider(_kind))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ErrorPanel(
            e,
            retry: () => ref.invalidate(recordsProvider(_kind)),
          ),
          data: (records) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
            children: [
              const FormIntro(
                title: 'Sourdough',
                subtitle: 'Choose when the loaf goes into the oven. Allow 23 hours from the counter or 35 hours from the fridge. Adjust for starter activity and room temperature.',
                icon: Icons.bakery_dining,
              ),
              if (records.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text(
                      'Add a starter to track feeds and plan your first bake.',
                    ),
                  ),
                ),
              for (final row in records)
                _StarterCard(
                  Starter.read(row),
                  editable,
                  key: ValueKey(row['id']),
                ),
            ],
          ),
        );
  }
}

class _StarterCard extends ConsumerWidget {
  const _StarterCard(this.starter, this.editable, {super.key});
  final Starter starter;
  final bool editable;

  Future<void> plan(
    BuildContext context,
    WidgetRef ref, [
    DateTime? previous,
  ]) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: DateTime(now.year + 10, 12, 31),
      initialDate: previous != null && previous.isAfter(now)
          ? previous
          : now.add(const Duration(days: 2)),
      helpText: 'Bake date',
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: previous == null
          ? const TimeOfDay(hour: 9, minute: 0)
          : TimeOfDay.fromDateTime(previous),
      helpText: 'Into the oven',
    );
    if (time == null || !context.mounted) return;
    final target = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    final dates = [...starter.bakes]..remove(previous);
    if (!target.isAfter(DateTime.now()) ||
        dates.contains(target) ||
        target.hour != time.hour) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a new, valid future bake time.')),
      );
      return;
    }
    await _save(context, ref, starter.copyWith(bakes: [...dates, target]));
  }

  Future<void> remove(
    BuildContext context,
    WidgetRef ref, [
    DateTime? target,
  ]) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          target == null
              ? 'Delete ${starter.name} and all its bakes?'
              : 'Remove this bake?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await _save(
        context,
        ref,
        starter.copyWith(bakes: [...starter.bakes]..remove(target)),
        remove: target == null,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = MaterialLocalizations.of(context);
    String stamp(DateTime date) =>
        '${locale.formatMediumDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}';
    final next = starter.nextFeed;
    final now = DateTime.now();
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(
              starter.fridge ? Icons.kitchen : Icons.wb_sunny_outlined,
              color: OrchardBrand.leaf,
            ),
            title: Text(starter.name),
            subtitle: Text(
              starter.fridge
                  ? 'Fridge · Weekly feeds'
                  : 'Countertop · Daily feeds',
            ),
            trailing: editable
                ? PopupMenuButton<String>(
                    onSelected: (v) => v == 'edit'
                        ? addStarter(context, ref, starter)
                        : remove(context, ref),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit starter')),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete starter'),
                      ),
                    ],
                  )
                : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              next == null
                  ? 'No feeds logged'
                  : 'Last fed ${stamp(starter.fed!)}\n${next.isBefore(now) ? "Feed overdue" : "Next feed"} · ${stamp(next)}',
            ),
          ),
          if (editable)
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.water_drop_outlined),
                  label: const Text('Fed now'),
                  onPressed: () => _save(
                    context,
                    ref,
                    starter.copyWith(fed: DateTime.now()),
                  ),
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.event),
                  label: const Text('Plan bake'),
                  onPressed: starter.bakes.length >= 100
                      ? null
                      : () => plan(context, ref),
                ),
              ],
            ),
          for (final bake in starter.bakes)
            timeline(context, ref, bake, stamp, now),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget timeline(
    BuildContext context,
    WidgetRef ref,
    DateTime bake,
    String Function(DateTime) stamp,
    DateTime now,
  ) {
    final steps = starter.schedule(bake);
    final upcoming = steps.indexWhere((step) => step.$1.isAfter(now));
    return ExpansionTile(
      key: PageStorageKey((starter.id, bake)),
      initiallyExpanded:
          bake ==
          starter.bakes.firstWhere(
            (d) => d.isAfter(now),
            orElse: () => DateTime(1970),
          ),
      title: Text('Bake · ${stamp(bake)}'),
      subtitle: Text(
        upcoming < 0
            ? 'Past bake'
            : upcoming == 0
            ? 'Start ${stamp(steps.first.$1)}'
            : 'Prep has already started on this schedule. Choose a later bake if needed.',
      ),
      children: [
        for (final (index, step) in steps.indexed)
          ListTile(
            dense: true,
            leading: Icon(
              index == upcoming ? Icons.schedule : Icons.circle_outlined,
              size: 18,
            ),
            selected: index == upcoming,
            title: Text(step.$2),
            subtitle: Text(stamp(step.$1)),
          ),
        if (editable)
          Wrap(
            children: [
              TextButton(
                onPressed: () => plan(context, ref, bake),
                child: const Text('Reschedule'),
              ),
              TextButton(
                onPressed: () => remove(context, ref, bake),
                child: const Text('Remove bake'),
              ),
            ],
          ),
      ],
    );
  }
}
