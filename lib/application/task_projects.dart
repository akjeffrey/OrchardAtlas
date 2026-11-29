import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/task_media.dart';
import '../domain/extensions.dart';
import '../domain/task_projects.dart';
import 'extensions.dart';

final taskMediaProvider = Provider<TaskMediaRepository>(
  (ref) => DeviceTaskMedia(),
);
final taskAppearancesProvider =
    Provider<AsyncValue<Map<String, TaskAppearance>>>(
      (ref) => ref
          .watch(recordsProvider(RecordKind.taskAppearance))
          .whenData(
            (records) => {
              for (final r in records)
                r['id'] as String: TaskAppearance.read(r),
            },
          ),
    );
