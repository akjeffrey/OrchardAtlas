import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/assistant.dart';
import '../application/providers.dart';
import '../domain/assistant.dart';

class AssistantSettingsScreen extends ConsumerStatefulWidget {
  const AssistantSettingsScreen({super.key});
  @override
  ConsumerState<AssistantSettingsScreen> createState() =>
      _AssistantSettingsState();
}

class _AssistantSettingsState extends ConsumerState<AssistantSettingsScreen> {
  final keyInput = TextEditingController(), model = TextEditingController();
  bool loaded = false, busy = false, reveal = false;
  String? message;
  @override
  void dispose() {
    keyInput.dispose();
    model.dispose();
    super.dispose();
  }

  Future<void> save({bool remove = false}) async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final user = ref.read(userProvider).valueOrNull;
      if (user == null) {
        throw StateError('Sign in first');
      }
      final store = ref.read(assistantSettingsStoreProvider);
      if (remove) {
        await store.clear(user.id);
      } else {
        if (!RegExp(r'^[A-Za-z0-9_-]{10,1000}$')
                .hasMatch(keyInput.text.trim()) ||
            !RegExp(r'^[A-Za-z0-9_.:-]{1,100}$').hasMatch(model.text.trim())) {
          throw const FormatException('Enter an API key and valid model name');
        }
        await store.save(
          user.id,
          AiSettings(apiKey: keyInput.text.trim(), model: model.text.trim()),
        );
      }
      if (!mounted) {
        return;
      }
      if (remove) keyInput.clear();
      ref.invalidate(assistantSettingsProvider);
      setState(
        () => message = remove
            ? 'OpenAI disconnected'
            : 'Settings saved securely on this phone',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Could not save. Check the fields and device secure storage.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(assistantSettingsProvider);
    if (!loaded && settings.hasValue) {
      loaded = true;
      keyInput.text = settings.value!.apiKey;
      model.text = settings.value!.model;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('AI integration')),
      body: settings.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: TextButton(
            onPressed: () => ref.invalidate(assistantSettingsProvider),
            child: const Text('Retry secure settings'),
          ),
        ),
        data: (_) => ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.auto_awesome),
              title: Text('OpenAI / GPT'),
              subtitle: Text('Other providers are not available yet.'),
            ),
            const Text(
              'A ChatGPT subscription does not include API usage. Use an OpenAI API key with separate API billing and spending limits. The assistant works online; orchard records remain available offline.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: keyInput,
              obscureText: !reveal,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: InputDecoration(
                labelText: 'OpenAI API key',
                suffixIcon: IconButton(
                  tooltip: 'Show or hide key',
                  icon: Icon(reveal ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => reveal = !reveal),
                ),
              ),
            ),
            TextField(
              controller: model,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Model',
                helperText:
                    'Default: gpt-4.1-mini; must support structured responses',
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'The key is kept in Android Keystore / iOS Keychain storage, outside orchard backups. It is sent only to OpenAI. You choose whether to include orchard context for each question. Re-enter the key after a restore on another phone.',
            ),
            if (message != null)
              Padding(padding: const EdgeInsets.all(12), child: Text(message!)),
            FilledButton(
              onPressed: busy ? null : () => save(),
              child: const Text('Save integration'),
            ),
            TextButton(
              onPressed: busy ? null : () => save(remove: true),
              child: const Text('Disconnect and remove key'),
            ),
          ],
        ),
      ),
    );
  }
}
