import '../application/dough.dart';
import 'dough_settings.dart';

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
  var notes = current?.notes ?? '';
  var peak = current?.peakHours ?? 6;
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
            DropdownButtonFormField<int>(
              initialValue: peak,
              decoration: const InputDecoration(
                labelText: 'Time to peak after feeding',
              ),
              items: [
                for (int i = 2; i <= 16; i++)
                  DropdownMenuItem(value: i, child: Text('$i hours')),
              ],
              onChanged: (v) => update(() => peak = v!),
            ),
            TextFormField(
              initialValue: notes,
              maxLines: 3,
              maxLength: 1000,
              decoration: const InputDecoration(
                labelText: 'Starter notes',
                hintText: 'Flour, feeding ratio, room temperature…',
              ),
              onChanged: (v) => notes = v,
            ),
            if (current != null)
              const Text(
                'Changing storage or peak time recalculates prep for saved bakes.',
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
                    current?.copyWith(
                          name: name.trim(),
                          fridge: fridge,
                          notes: notes.trim(),
                          peakHours: peak,
                        ) ??
                        Starter(
                          const Uuid().v4(),
                          name.trim(),
                          fridge,
                          null,
                          [],
                          notes: notes.trim(),
                          peakHours: peak,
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
  const SourdoughPane({super.key, this.starterId});
  final String? starterId;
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
          data: (records) {
            final id = widget.starterId;
            if (id != null) {
              final row = records.where((r) => r['id'] == id).firstOrNull;
              if (row == null) {
                return const Center(child: Text('Starter no longer available'));
              }
              return ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  _StarterCard(Starter.read(row), editable, detail: true),
                ],
              );
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              children: [
                const FormIntro(
                  title: 'Sourdough',
                  subtitle: 'Tap a starter for its feeding history and bake plans. Forecasts estimate when the loaf goes into the oven.',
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
            );
          },
        );
  }
}

class _StarterCard extends ConsumerWidget {
  const _StarterCard(
    this.starter,
    this.editable, {
    super.key,
    this.detail = false,
  });
  final bool detail;
  final Starter starter;
  final bool editable;

  Future<void> logFeed(
    BuildContext context,
    WidgetRef ref, [
    DateTime? original,
  ]) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: original ?? now,
      firstDate: DateTime(1970),
      lastDate: now,
      helpText: 'Feeding date',
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(original ?? now),
      helpText: 'Feeding time',
    );
    if (time == null || !context.mounted) return;
    final feed = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (feed.isAfter(DateTime.now()) ||
        feed.hour != time.hour ||
        (original == null &&
            starter.feeds.length >= 100 &&
            feed.isBefore(starter.feeds.last))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Choose a valid past time within the latest 100 feeds.',
          ),
        ),
      );
      return;
    }
    await _save(
      context,
      ref,
      starter.changeFeed(original: original, time: feed),
    );
  }

  Future<void> deleteFeed(
    BuildContext context,
    WidgetRef ref,
    DateTime feed,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Remove this feeding?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await _save(context, ref, starter.changeFeed(original: feed));
    }
  }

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
        '${locale.formatFullDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}';
    final next = starter.nextFeed;
    final now = DateTime.now();
    final recipe = ref.watch(doughProvider);
    final forecast = starter.forecast(now, recipe);
    final upcoming = starter.bakes.where((b) => b.isAfter(now)).firstOrNull;
    void openDetails() => Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Starter details')),
          body: SafeArea(child: SourdoughPane(starterId: starter.id)),
        ),
      ),
    );
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(
              starter.fridge ? Icons.kitchen : Icons.wb_sunny_outlined,
              color: OrchardBrand.leaf,
            ),
            onTap: detail ? null : openDetails,
            title: Text(starter.name),

            subtitle: Text(
              starter.fridge
                  ? 'Fridge · Weekly feeds'
                  : 'Countertop · Daily feeds',
            ),
            trailing: !detail
                ? const Icon(Icons.chevron_right)
                : editable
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
          Card(
            margin: const EdgeInsets.all(12),
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: ListTile(
              leading: const Icon(Icons.bakery_dining_outlined),
              title: Text(
                'If you start now · ${doughTime(starter.leadFor(recipe))}',
              ),
              subtitle: Text('Bake ${stamp(forecast)}'),
              onTap: detail ? null : openDetails,
            ),
          ),
          if (!detail && upcoming != null)
            ListTile(
              title: const Text('Next planned bake'),
              subtitle: Text(stamp(upcoming)),
              onTap: openDetails,
            ),
          if (!detail)
            TextButton(
              onPressed: openDetails,
              child: const Text('View starter details'),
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
                    starter.changeFeed(time: DateTime.now()),
                  ),
                ),
                if (detail)
                  TextButton.icon(
                    icon: const Icon(Icons.history),
                    label: const Text('Log past feed'),
                    onPressed: () => logFeed(context, ref),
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
          if (detail) ...[
            if (editable)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: FilledButton.icon(
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Save bake starting now'),
                  onPressed: starter.bakes.length >= 100
                      ? null
                      : () async {
                          final target = starter.forecast(
                            DateTime.now(),
                            recipe,
                          );
                          if (starter.bakes.any(
                            (b) =>
                                b.millisecondsSinceEpoch ~/ 60000 ==
                                target.millisecondsSinceEpoch ~/ 60000,
                          )) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Already planned for this minute.',
                                ),
                              ),
                            );
                            return;
                          }
                          await _save(
                            context,
                            ref,
                            starter.copyWith(bakes: [...starter.bakes, target]),
                          );
                        },
                ),
              ),
            ListTile(
              title: Text(
                '${starter.peakHours} h to peak · ${doughTime(recipe.bulk)} bulk · ${doughTime(recipe.cold)} cold proof',
              ),
              subtitle: Text(
                '${starter.fridge ? "Includes ${doughTime(recipe.delay('revive'))} to revive from the fridge. " : ""}Check the rise before mixing and shaping. Saving a plan leaves your feed log unchanged.',
              ),
            ),
            ListTile(
              title: const Text('Recipe per loaf'),
              subtitle: Text(recipe.mixture),
              trailing: const Icon(Icons.tune),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const DoughSettings()),
              ),
            ),
            if (starter.notes.isNotEmpty || editable)
              ListTile(
                title: const Text('Starter notes'),
                subtitle: Text(
                  starter.notes.isEmpty
                      ? 'Add flour, ratio or temperature notes'
                      : starter.notes,
                ),
                trailing: editable ? const Icon(Icons.edit_outlined) : null,
                onTap: editable
                    ? () => addStarter(context, ref, starter)
                    : null,
              ),
            const Divider(),
            ListTile(
              title: const Text('Feeding history'),
              subtitle: const Text('Latest 100 feeds'),
              trailing: editable && starter.fed != null
                  ? TextButton(
                      onPressed: () => logFeed(context, ref, starter.fed),
                      child: const Text('Edit latest'),
                    )
                  : null,
            ),
            for (final feed in starter.feeds.take(3))
              feedRow(context, ref, feed, stamp),
            if (starter.feeds.length > 3)
              ExpansionTile(
                title: Text('Earlier feeds (${starter.feeds.length - 3})'),
                children: [
                  for (final feed in starter.feeds.skip(3))
                    feedRow(context, ref, feed, stamp),
                ],
              ),
            const Divider(),
            ListTile(title: Text('Bake plans (${starter.bakes.length})')),
            for (final bake in starter.bakes.reversed)
              timeline(context, ref, bake, stamp, now),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget feedRow(
    BuildContext context,
    WidgetRef ref,
    DateTime feed,
    String Function(DateTime) stamp,
  ) => ListTile(
    title: Text(stamp(feed)),
    onTap: editable ? () => logFeed(context, ref, feed) : null,
    trailing: editable
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Edit feeding',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => logFeed(context, ref, feed),
              ),
              IconButton(
                tooltip: 'Remove feeding',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => deleteFeed(context, ref, feed),
              ),
            ],
          )
        : null,
  );

  Widget timeline(
    BuildContext context,
    WidgetRef ref,
    DateTime bake,
    String Function(DateTime) stamp,
    DateTime now,
  ) {
    final steps = starter.schedule(bake, ref.watch(doughProvider));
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
            : 'Next: ${steps[upcoming].$2} · ${stamp(steps[upcoming].$1)}',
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
