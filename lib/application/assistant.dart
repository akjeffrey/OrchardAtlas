import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/assistant_devices.dart';
import '../domain/assistant.dart';
import '../domain/models.dart';
import 'providers.dart';
import 'seed_trays.dart';

final assistantSettingsStoreProvider = Provider<AssistantSettingsStore>(
  (ref) => DeviceAssistantSettings(),
);
final orchardAssistantProvider = Provider<OrchardAssistant>(
  (ref) => OpenAiOrchardAssistant(),
);
final sharedInboxRepositoryProvider = Provider<SharedResourceInbox>(
  (ref) => DeviceSharedResourceInbox(),
);
final sharedInboxProvider = FutureProvider<List<SharedResource>>(
  (ref) => ref.watch(sharedInboxRepositoryProvider).read(),
);
final assistantSettingsProvider = FutureProvider<AiSettings>((ref) async {
  final user = ref.watch(userProvider).valueOrNull;
  if (user == null) return const AiSettings();
  return ref.watch(assistantSettingsStoreProvider).load(user.id);
});

/// No coordinates, photos, API keys, owner IDs or private notes are exported.
final assistantContextProvider =
    FutureProvider.autoDispose<Map<String, Object?>>((ref) async {
      final keep = ref.keepAlive();
      try {
        final place = await ref.watch(placeProvider.future);
        final plants = (await ref.watch(plantsProvider.future)).value;
        final tasks = (await ref.watch(tasksProvider.future)).value;
        final plans = await ref.watch(taskPlansProvider.future);
        final trays = await ref.watch(seedTraysProvider.future);
        final taxonomy = ref.watch(taxonomyProvider);
        final events = ref.watch(allEventsProvider).asData?.value;
        final trayRows = <Map<String, Object?>>[];
        for (final tray in trays.where((t) => !t.deleting).take(12)) {
          final cells = await ref.watch(trayCellsProvider(tray.id).future);
          trayRows.add({
            'name': tray.name,
            'capacity': tray.capacity,
            'occupied': cells.length,
            'cells': cells.entries
                .take(100)
                .map(
                  (e) => {
                    'position': e.key.key,
                    'plant': e.value.label,
                    'taxonId': e.value.taxonId,
                    'plantedOn': e.value.plantedOn,
                    'transplantExpected': e.value.expectedTransplantOn,
                    'transplantedOn': e.value.transplantedOn,
                  },
                )
                .toList(),
          });
        }
        final deletedPlans = plans
            .where((p) => p.deleted)
            .map((p) => p.id)
            .toSet();
        return {
          'date': calendarDate(DateTime.now()),
          'orchard': place.name,
          'scope': 'Selected orchard only. Bounded snapshot, no continuous monitoring. Activities may still be loading. Counts show original totals.',
          'totalPlants': plants.length,
          'totalTasks': tasks.length,
          'totalTrays': trays.length,
          'plants': plants
              .take(150)
              .map(
                (p) => {
                  'name': p.name,
                  'taxonId': p.taxonId,
                  'status': p.status.name,
                  'plantedOn': p.plantedOn,
                },
              )
              .toList(),
          'tasks': tasks
              .where(
                (t) =>
                    t.status != TaskStatus.deleted &&
                    !t.membershipExcluded &&
                    !deletedPlans.contains(t.planId),
              )
              .take(100)
              .map(
                (t) => {
                  'title': t.title,
                  'status': t.status.name,
                  'start': t.dueDate,
                  'end': t.endDate,
                },
              )
              .toList(),
          'trays': trayRows,
          'recentActivities': events
              ?.take(30)
              .map(
                (e) => {
                  'plant': plants
                      .where((p) => p.id == e.itemId)
                      .firstOrNull
                      ?.name,
                  'type': e.type.name,
                  'date': e.activityDate,
                },
              )
              .toList(),
          'taxonomy': taxonomy.taxa
              .take(250)
              .map((t) => {'id': t.id, 'name': t.name, 'parent': t.parentId})
              .toList(),
        };
      } finally {
        keep.close();
      }
    });
