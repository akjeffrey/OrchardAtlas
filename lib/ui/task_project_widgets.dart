import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/extensions.dart';
import '../application/providers.dart';
import '../application/task_projects.dart';
import '../domain/extensions.dart';
import '../domain/task_projects.dart';

class LinkedTaskText extends ConsumerStatefulWidget {
  const LinkedTaskText(this.text, {super.key});
  final String text;
  @override
  ConsumerState<LinkedTaskText> createState() => _LinkedTaskTextState();
}

class _LinkedTaskTextState extends ConsumerState<LinkedTaskText> {
  final recognizers = <TapGestureRecognizer>[];
  @override
  void dispose() {
    for (final r in recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> open(Uri link) async {
    try {
      await ref.read(taskMediaProvider).open(link);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open link. Check your browser.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    for (final r in recognizers) {
      r.dispose();
    }
    recognizers.clear();
    final links = taskLinks(widget.text);
    if (links.isEmpty) {
      return Text(widget.text);
    }
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final match in RegExp(
      r'''https?://[^\s<>"']+''',
      caseSensitive: false,
    ).allMatches(widget.text)) {
      final link = taskLinks(match.group(0)!).firstOrNull;
      if (link == null) {
        continue;
      }
      spans.add(TextSpan(text: widget.text.substring(offset, match.start)));
      final recognizer = TapGestureRecognizer()..onTap = () => open(link);
      recognizers.add(recognizer);
      final label = match.group(0)!.replaceFirst(RegExp(r'[).,;!]+$'), '');
      spans.add(
        TextSpan(
          text: label,
          recognizer: recognizer,
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            decoration: TextDecoration.underline,
          ),
        ),
      );
      spans.add(TextSpan(text: match.group(0)!.substring(label.length)));
      offset = match.end;
    }
    spans.add(TextSpan(text: widget.text.substring(offset)));
    return Text.rich(TextSpan(children: spans));
  }
}

class TaskImage extends ConsumerWidget {
  const TaskImage(this.id, {super.key, this.size = 40});
  final String id;
  final double size;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(taskAppearancesProvider).asData?.value[id];
    return SizedBox(
      width: size,
      height: size,
      child: appearance?.image == null
          ? Icon(
              appearance?.isProject == true
                  ? Icons.dashboard_outlined
                  : Icons.checklist,
            )
          : ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(
                appearance!.image!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.broken_image_outlined),
              ),
            ),
    );
  }
}

Future<bool> confirmProjectRemoval(BuildContext context) async {
  return await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Remove project?'),
          content: const Text(
            'Remove this task from Projects? The task, image, dates, reminders and completion history will be kept in Tasks. To delete the entire project, use its edit page.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep project'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Remove project'),
            ),
          ],
        ),
      ) ??
      false;
}

class TaskProjectAction extends ConsumerWidget {
  const TaskProjectAction(this.id, {super.key});
  final String id;
  Future<void> toggle(BuildContext context, WidgetRef ref) async {
    try {
      if (!ref.read(canEditOrchardProvider)) {
        return;
      }
      final orchard = await ref.read(placeProvider.future);
      final records = await ref.read(
        recordsProvider(RecordKind.taskAppearance).future,
      );
      final previous = records.where((r) => r['id'] == id).firstOrNull;
      final value = previous == null
          ? TaskAppearance()
          : TaskAppearance.read(previous);
      if (value.isProject) {
        if (!context.mounted) {
          return;
        }
        final confirmed = await confirmProjectRemoval(context);
        if (confirmed != true || !context.mounted) {
          return;
        }
      }
      if ((await ref.read(placeProvider.future)).id != orchard.id ||
          !ref.read(canEditOrchardProvider)) {
        throw StateError('Orchard changed');
      }
      await ref
          .read(orchardRecordsProvider)
          .putRecord(
            orchard.id,
            RecordKind.taskAppearance,
            id,
            TaskAppearance(
              isProject: !value.isProject,
              image: value.image,
            ).toMap(),
          );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not change Project action. Try again.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(taskAppearancesProvider).asData?.value[id];
    return IconButton(
      tooltip: value?.isProject == true
          ? 'Remove Project action'
          : 'Mark as Project',
      icon: Icon(
        value?.isProject == true ? Icons.dashboard : Icons.dashboard_outlined,
      ),
      onPressed: !ref.watch(canEditOrchardProvider)
          ? null
          : () => toggle(context, ref),
    );
  }
}

class TaskAppearanceFields extends ConsumerStatefulWidget {
  const TaskAppearanceFields({
    super.key,
    required this.value,
    required this.onChanged,
    required this.sourceText,
    this.enabled = true,
  });
  final TaskAppearance value;
  final void Function(TaskAppearance) onChanged;
  final String Function() sourceText;
  final bool enabled;
  @override
  ConsumerState<TaskAppearanceFields> createState() => _AppearanceFieldsState();
}

class _AppearanceFieldsState extends ConsumerState<TaskAppearanceFields> {
  bool busy = false;
  String? message;
  Future<void> choose({required bool web}) async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final orchard = await ref.read(placeProvider.future);
      Uint8List? bytes;
      if (!web) {
        bytes = (await ref.read(cameraProvider).capture(camera: false))
            ?.thumbnail;
      } else {
        final links = taskLinks(widget.sourceText());
        if (links.isEmpty) {
          throw StateError('Add a link to Task notes first.');
        }
        Uri? link = links.first;
        if (links.length > 1) {
          if (!mounted) {
            return;
          }
          link = await showDialog<Uri>(
            context: context,
            builder: (c) => SimpleDialog(
              title: const Text('Choose source link'),
              children: [
                for (final l in links)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(c, l),
                    child: Text(l.toString()),
                  ),
              ],
            ),
          );
        }
        if (link == null) {
          return;
        }
        final candidates = await ref.read(taskMediaProvider).discover(link);
        if (candidates.isEmpty) {
          throw StateError(
            'This site did not provide images. Choose one from your gallery.',
          );
        }
        if (!mounted) {
          return;
        }
        bytes = await showDialog<Uint8List>(
          context: context,
          builder: (_) => _MediaChoices(candidates.take(6).toList()),
        );
      }
      if (!mounted || bytes == null) {
        return;
      }
      if ((await ref.read(placeProvider.future)).id != orchard.id ||
          !widget.enabled ||
          !ref.read(canEditOrchardProvider)) {
        throw StateError('Orchard changed. Choose again.');
      }
      widget.onChanged(
        TaskAppearance(isProject: widget.value.isProject, image: bytes),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => message = 'Preview unavailable. Private reels and blocked pages may need a screenshot or saved picture from your gallery.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Project'),
        subtitle: const Text(
          'Show this task in the Projects tab. Dates, reminders and completion activity are kept.',
        ),
        value: widget.value.isProject,
        onChanged: !widget.enabled || busy
            ? null
            : (v) => widget.onChanged(
                TaskAppearance(isProject: v!, image: widget.value.image),
              ),
      ),
      const Text('Task image'),
      if (widget.value.image != null)
        Image.memory(
          widget.value.image!,
          height: 96,
          width: 128,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        ),
      Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            onPressed: busy || !widget.enabled ? null : () => choose(web: true),
            icon: const Icon(Icons.link),
            label: const Text('Choose picture / first frame from link'),
          ),
          TextButton(
            onPressed: busy || !widget.enabled
                ? null
                : () => choose(web: false),
            child: const Text('Choose task image from gallery'),
          ),
          if (widget.value.image != null)
            TextButton(
              onPressed: busy || !widget.enabled
                  ? null
                  : () => widget.onChanged(
                      TaskAppearance(isProject: widget.value.isProject),
                    ),
              child: const Text('Remove task image'),
            ),
        ],
      ),
      if (busy) const LinearProgressIndicator(),
      if (message != null) Text(message!),
    ],
  );
}

class _MediaChoices extends StatelessWidget {
  const _MediaChoices(this.candidates);
  final List<TaskMediaCandidate> candidates;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Choose task image'),
    content: SizedBox(
      width: 400,
      height: 340,
      child: GridView.count(
        crossAxisCount: 2,
        children: [for (final c in candidates) _MediaTile(c)],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  );
}

class _MediaTile extends ConsumerStatefulWidget {
  const _MediaTile(this.candidate);
  final TaskMediaCandidate candidate;
  @override
  ConsumerState<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends ConsumerState<_MediaTile> {
  late final image = ref.read(taskMediaProvider).thumbnail(widget.candidate);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: image,
    builder: (_, s) => Card(
      child: s.hasData
          ? InkWell(
              onTap: () => Navigator.pop(context, s.data),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(
                    s.data!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                  if (widget.candidate.kind == TaskMediaKind.video)
                    const Align(
                      alignment: Alignment.bottomCenter,
                      child: ColoredBox(
                        color: Colors.white,
                        child: Text('First video frame'),
                      ),
                    ),
                ],
              ),
            )
          : Center(
              child: s.hasError
                  ? const Text(
                      'Unavailable\nTry gallery instead',
                      textAlign: TextAlign.center,
                    )
                  : const CircularProgressIndicator(),
            ),
    ),
  );
}
