import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../application/providers.dart';
import '../application/task_projects.dart';
import '../domain/task_projects.dart';
import 'task_project_widgets.dart';
import 'task_editor.dart';

class ProjectsPane extends ConsumerWidget {
  const ProjectsPane({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final place = ref.watch(placeProvider);
    final plans = ref.watch(taskPlansProvider);
    final tasks = ref.watch(tasksProvider);
    final appearances = ref.watch(taskAppearancesProvider);
    if ([place, plans, tasks, appearances].any((v) => v.hasError)) {
      return Center(
        child: TextButton(
          onPressed: () {
            ref.invalidate(taskPlansProvider);
            ref.invalidate(tasksProvider);
            ref.invalidate(taskAppearancesProvider);
          },
          child: const Text('Retry projects'),
        ),
      );
    }
    if (!place.hasValue ||
        !plans.hasValue ||
        !tasks.hasValue ||
        !appearances.hasValue) {
      return const Center(child: CircularProgressIndicator());
    }
    final entries = projectEntries(
      place.value!.id,
      plans.value!,
      tasks.value!.value,
      appearances.value!,
    );
    if (entries.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No projects yet. Mark a task as Project from the Tasks list or its add/edit page.',
          ),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 320,
        mainAxisExtent: 300,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: entries.length,
      itemBuilder: (_, i) {
        final entry = entries[i];
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              if (entry.plan != null || entry.task?.groupId != null) {
                context.push('/task-groups/${entry.id}');
              } else {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => TaskEditor(task: entry.task),
                  ),
                );
              }
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: entry.appearance.image == null
                      ? const Icon(Icons.dashboard_outlined, size: 64)
                      : Image.memory(
                          entry.appearance.image!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.broken_image_outlined, size: 64),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    entry.plan?.dueDate ??
                        entry.task?.dueDate ??
                        'No start date',
                  ),
                ),
                Row(
                  children: [
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Open project')),
                    TaskProjectAction(entry.id),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
