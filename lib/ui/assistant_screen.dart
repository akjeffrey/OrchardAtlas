import 'dart:convert';

import 'task_clipboard_screen.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../application/assistant.dart';
import '../application/extensions.dart';
import '../application/providers.dart';
import '../domain/assistant.dart';
import 'assistant_settings_screen.dart';

class AssistantScreen extends StatelessWidget {
  const AssistantScreen({super.key, this.initialPrompt = '', this.source});
  final String initialPrompt;
  final SharedResource? source;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('AI Assistant')),
    body: AssistantPane(initialPrompt: initialPrompt, source: source),
  );
}

class AssistantPane extends ConsumerStatefulWidget {
  const AssistantPane({super.key, this.initialPrompt = '', this.source});
  final String initialPrompt;
  final SharedResource? source;
  @override
  ConsumerState<AssistantPane> createState() => _AssistantPaneState();
}

class _AssistantPaneState extends ConsumerState<AssistantPane> {
  late final question = TextEditingController(text: widget.initialPrompt);
  bool includeContext = false, busy = false;
  AssistantReply? reply;
  String? error, replyOrchard, replyUser;
  final reviewed = <int>{};
  @override
  void dispose() {
    question.dispose();
    super.dispose();
  }

  Future<void> ask() async {
    setState(() {
      busy = true;
      error = null;
      reply = null;
      reviewed.clear();
    });
    try {
      final orchard = await ref.read(placeProvider.future);
      final user = ref.read(userProvider).valueOrNull?.id;
      final settings = await ref.read(assistantSettingsProvider.future);
      if (includeContext) ref.invalidate(assistantContextProvider);
      final contextData = includeContext
          ? await ref.read(assistantContextProvider.future)
          : <String, Object?>{
              'date': DateTime.now().toIso8601String().substring(0, 10),
            };
      if (!mounted ||
          (await ref.read(placeProvider.future)).id != orchard.id ||
          ref.read(userProvider).valueOrNull?.id != user) {
        throw StateError('Orchard changed. Ask again.');
      }
      final result = await ref
          .read(orchardAssistantProvider)
          .ask(settings, question.text, contextData);
      if (!mounted) {
        return;
      }
      if ((await ref.read(placeProvider.future)).id != orchard.id ||
          ref.read(userProvider).valueOrNull?.id != user) {
        throw StateError('Orchard changed. Ask again.');
      }
      setState(() {
        reply = result;
        replyOrchard = orchard.id;
        replyUser = user;
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is FormatException
              ? 'Could not validate the suggestion. Try a simpler question.'
              : '$e',
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> review(int index) async {
    if (!ref.read(canEditOrchardProvider)) {
      return;
    }
    final orchard = await ref.read(placeProvider.future);
    if (!mounted) {
      return;
    }
    if (orchard.id != replyOrchard ||
        ref.read(userProvider).valueOrNull?.id != replyUser) {
      setState(
        () => error = 'Orchard changed. Ask again before creating a task.',
      );
      return;
    }
    final suggested = reply!.tasks[index];
    final source = widget.source;
    final draft = TaskDraft(
      title: suggested.title,
      notes: source == null
          ? suggested.notes
          : '${suggested.notes.length > 7000 ? suggested.notes.substring(0, 7000) : suggested.notes}\n\nSource: ${source.url}',
      startDate: suggested.startDate,
      endDate: suggested.endDate,
      repeat: suggested.repeat,
      taxonId: suggested.taxonId,
      eventType: suggested.eventType,
      sourceId: source?.id,
    );
    final saved = await context.push<bool>('/tasks/new', extra: draft);
    if (saved == true && mounted) {
      setState(() => reviewed.add(index));
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(assistantSettingsProvider);
    final orchard = ref.watch(placeProvider).valueOrNull;
    final currentReply =
        orchard?.id == replyOrchard &&
            ref.watch(userProvider).valueOrNull?.id == replyUser
        ? reply
        : null;
    final inbox = ref.watch(sharedInboxProvider).asData?.value;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'AI Assistant',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              tooltip: 'AI settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const AssistantSettingsScreen(),
                ),
              ),
            ),
          ],
        ),
        Text(
          'Suggestions for ${orchard?.name ?? 'your orchard'}. Review observations and proposed tasks before saving. Monitoring runs only when you ask.',
        ),
        TextButton.icon(
          onPressed: () => context.push('/shared-inbox'),
          icon: const Icon(Icons.video_library_outlined),
          label: Text(
            'Shared links inbox${inbox == null ? '' : ' (${inbox.length})'}',
          ),
        ),
        if (settings.hasError)
          TextButton(
            onPressed: () => ref.invalidate(assistantSettingsProvider),
            child: const Text('Retry AI settings'),
          ),
        if (settings.asData?.value.configured != true)
          const Text(
            'Set up your OpenAI API key using the settings button. API usage is billed separately from ChatGPT.',
          ),
        TextField(
          controller: question,
          minLines: 3,
          maxLines: 8,
          maxLength: 10000,
          decoration: const InputDecoration(
            labelText: 'Ask about your orchard or paste notes from a reel',
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Include selected orchard context'),
          subtitle: const Text(
            'Send bounded plant, activity, task and seed tray summaries to OpenAI. No coordinates, photos or private notes.',
          ),
          value: includeContext,
          onChanged: busy ? null : (v) => setState(() => includeContext = v),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final prompt in [
              'Review orchard care priorities',
              'Review seed trays and transplant timing',
            ])
              ActionChip(
                label: Text(prompt),
                onPressed: busy
                    ? null
                    : () => setState(() {
                        question.text = prompt;
                        includeContext = true;
                      }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: busy || settings.asData?.value.configured != true
              ? null
              : ask,
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome),
          label: Text(busy ? 'Asking OpenAI…' : 'Ask assistant'),
        ),
        if (error != null)
          Padding(padding: const EdgeInsets.all(12), child: Text(error!)),
        if (currentReply != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: SelectableText(currentReply.message),
          ),
          if (currentReply.tasks.length > 1 &&
              ref.watch(canEditOrchardProvider))
            OutlinedButton.icon(
              icon: const Icon(Icons.checklist),
              label: const Text('Review as a batch'),
              onPressed: () {
                final items = [
                  for (final (index, t) in currentReply.tasks.indexed)
                    if (!reviewed.contains(index))
                      {
                        'title': t.title,
                        'notes': widget.source == null
                            ? t.notes
                            : '${t.notes}\nSource: ${widget.source!.url}',
                        'startDate': t.startDate,
                        'endDate': t.endDate,
                        'repeat': t.repeat.name,
                        'taxonId': t.taxonId,
                        'target': t.taxonId == null ? 'property' : 'plants',
                        'eventType': t.eventType?.name,
                      },
                ];
                openTaskClipboard(
                  context,
                  initial: const JsonEncoder.withIndent('  ')
                      .convert({'items': items}),
                );
              },
            ),
          for (var i = 0; i < currentReply.tasks.length; i++)
            Card(
              child: ListTile(
                title: Text(currentReply.tasks[i].title),
                subtitle: Text(
                  '${currentReply.tasks[i].startDate ?? 'No start date'} · ${currentReply.tasks[i].repeat.name}\n${currentReply.tasks[i].notes}',
                ),
                trailing: TextButton(
                  onPressed:
                      !ref.watch(canEditOrchardProvider) || reviewed.contains(i)
                      ? null
                      : () => review(i),
                  child: Text(reviewed.contains(i) ? 'Created' : 'Review task'),
                ),
              ),
            ),
        ],
      ],
    );
  }
}
