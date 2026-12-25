import 'task_clipboard_screen.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../application/providers.dart';
import '../application/task_projects.dart';
import '../domain/task_projects.dart';
import 'task_project_widgets.dart';
import 'tasks_screen.dart';
import '../domain/models.dart';
import '../domain/work.dart';

class ProjectsPane extends ConsumerWidget {
  const ProjectsPane({super.key, this.showCompleted = false});
  final bool showCompleted;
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
    final allEntries = projectEntries(
      place.value!.id,
      plans.value!,
      tasks.value!.value,
      appearances.value!,
    );
    final now = ref.watch(minuteClockProvider);
    final completed = allEntries
        .where((e) => projectCompleted(e, tasks.value!.value, now))
        .map((e) => e.id)
        .toSet();
    final entries = allEntries
        .where((e) => completed.contains(e.id) == showCompleted)
        .toList();
    return Column(
      children: [
        const PlannerButton(projects: true),
        if (!showCompleted)
          ListTile(
            leading: const Icon(Icons.task_alt),
            title: const Text('Completed projects'),
            subtitle: Text('${completed.length} completed'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const CompletedProjectsScreen(),
              ),
            ),
          ),
        Expanded(
          child: entries.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      showCompleted
                          ? 'No completed projects yet. Complete every item in a project checklist to see it here.'
                          : 'No active projects. Mark a task as Project from the Tasks list or its add/edit page.',
                    ),
                  ),
                )
              : GridView.builder(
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
                          if (entry.plan != null ||
                              entry.task?.groupId != null) {
                            context.push('/task-groups/${entry.id}');
                          } else {
                            Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    StandaloneProjectScreen(entry.id),
                              ),
                            );
                          }
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: entry.appearance.image == null
                                  ? const Icon(
                                      Icons.dashboard_outlined,
                                      size: 64,
                                    )
                                  : Image.memory(
                                      entry.appearance.image!,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => const Icon(
                                        Icons.broken_image_outlined,
                                        size: 64,
                                      ),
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
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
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
                ),
        ),
      ],
    );
  }
}

class CompletedProjectsScreen extends StatelessWidget {
  const CompletedProjectsScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Completed projects')),
    body: const ProjectsPane(showCompleted: true),
  );
}

/// Standalone projects keep their completion controls after leaving Tasks.
class StandaloneProjectScreen extends ConsumerWidget {
  const StandaloneProjectScreen(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(tasksProvider);
    final plans = ref.watch(taskPlansProvider);
    Widget body;
    if (tasks.hasError || plans.hasError) {
      body = const Center(
        child: Text('Could not load this project. Reopen it to try again.'),
      );
    } else if (tasks.asData == null || plans.asData == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final task = tasks.asData!.value.value
          .where(
            (t) =>
                t.id == id &&
                t.status != TaskStatus.deleted &&
                visibleTask(t, plans.asData!.value),
          )
          .firstOrNull;
      final plan = task == null ? null : planForTask(task, plans.asData!.value);
      if (plan != null) {
        return TaskGroupScreen(plan.id);
      }
      body = task == null
          ? const Center(
              child: Text('This project is unavailable or has been deleted.'),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [TaskMemberTile(task)],
            );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Project')),
      body: body,
    );
  }
}
