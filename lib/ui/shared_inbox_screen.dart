import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../application/assistant.dart';
import '../application/extensions.dart';
import '../application/providers.dart';
import 'assistant_screen.dart';
import 'app.dart';

/// Handles cold launches and resumed Android share intents. Each queued item
/// prompts once per session; cancelled reviews remain available in the inbox.
class SharedInboxGate extends ConsumerStatefulWidget {
  const SharedInboxGate({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<SharedInboxGate> createState() => _SharedInboxGateState();
}

class _SharedInboxGateState extends ConsumerState<SharedInboxGate>
    with WidgetsBindingObserver {
  final prompted = <String>{};
  bool checking = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      check();
    }
  }

  Future<void> check() async {
    if (checking || ref.read(userProvider).valueOrNull == null) {
      return;
    }
    checking = true;
    try {
      ref.invalidate(sharedInboxProvider);
      final links = await ref.read(sharedInboxProvider.future);
      if (!mounted ||
          ref.read(userProvider).valueOrNull == null ||
          !links.any((l) => !prompted.contains(l.id))) {
        return;
      }
      prompted.addAll(links.map((l) => l.id));
      await ref.read(routerProvider).push('/shared-inbox');
    } catch (_) {
      // Unsupported platforms still offer manual paste from the AI tab.
    } finally {
      checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(userProvider, (old, next) {
      if (next.valueOrNull != null && old?.valueOrNull == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            check();
          }
        });
      }
    });
    return widget.child;
  }
}

class SharedInboxScreen extends ConsumerStatefulWidget {
  const SharedInboxScreen({super.key});
  @override
  ConsumerState<SharedInboxScreen> createState() => _SharedInboxState();
}

class _SharedInboxState extends ConsumerState<SharedInboxScreen> {
  final input = TextEditingController();
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> add() async {
    try {
      await ref.read(sharedInboxRepositoryProvider).add(input.text);
      input.clear();
      ref.invalidate(sharedInboxProvider);
      if (mounted) {
        setState(() => error = null);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Could not add link. Paste an http/https link, or check whether the inbox is full.',
        );
      }
    }
  }

  Future<void> dismiss(String id) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Dismiss shared link?'),
        content: const Text(
          'Remove it from this phone’s inbox. Created tasks are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Dismiss'),
          ),
        ],
      ),
    );
    if (yes != true) {
      return;
    }
    try {
      await ref.read(sharedInboxRepositoryProvider).dismiss(id);
      ref.invalidate(sharedInboxProvider);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not dismiss link. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final links = ref.watch(sharedInboxProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Shared reels & links')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'What would you like to do with these links? New tasks will belong to ${ref.watch(placeProvider).valueOrNull?.name ?? 'the selected orchard'}.',
          ),
          const Text(
            'On Android, share a reel or post to OrchardAtlas. You can also paste a link here. Videos are not downloaded; add a caption or notes for AI to use.',
          ),
          TextField(
            controller: input,
            maxLength: 10000,
            decoration: const InputDecoration(
              labelText: 'Paste link and optional caption',
            ),
          ),
          TextButton.icon(
            onPressed: add,
            icon: const Icon(Icons.add_link),
            label: const Text('Keep link in inbox'),
          ),
          if (error != null) Text(error!),
          ...links.when(
            loading: () => [const Center(child: CircularProgressIndicator())],
            error: (_, _) => [
              TextButton(
                onPressed: () => ref.invalidate(sharedInboxProvider),
                child: const Text('Retry inbox'),
              ),
            ],
            data: (items) => [
              if (items.isEmpty) const Text('No shared links waiting.'),
              for (final link in items)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(link.text),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            FilledButton(
                              onPressed: !ref.watch(canEditOrchardProvider)
                                  ? null
                                  : () => context.push(
                                      '/tasks/new',
                                      extra: link.taskDraft,
                                    ),
                              child: const Text('Create task'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => AssistantScreen(
                                    source: link,
                                    initialPrompt:
                                        'Suggest tasks from this shared idea, using only this caption and any notes I add. Do not claim to view the video.\n${link.text}',
                                  ),
                                ),
                              ),
                              child: const Text('Ask AI'),
                            ),
                            IconButton(
                              tooltip: 'Dismiss link',
                              onPressed: () => dismiss(link.id),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
