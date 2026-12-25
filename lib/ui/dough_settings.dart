import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../application/dough.dart';
import '../domain/sourdough.dart';

class DoughSettings extends ConsumerStatefulWidget {
  const DoughSettings({super.key});
  @override
  ConsumerState<DoughSettings> createState() => _DoughSettingsState();
}

class _DoughSettingsState extends ConsumerState<DoughSettings> {
  final form = GlobalKey<FormState>();
  late final inputs = {
    for (final key in DoughRecipe.fields.keys)
      key: TextEditingController(text: ref.read(doughProvider)[key].toString()),
  };
  bool saving = false;
  @override
  void dispose() {
    for (final c in inputs.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    final values = inputs.map((k, c) => MapEntry(k, int.parse(c.text.trim())));
    setState(() => saving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(doughKey, jsonEncode(values))) {
        throw StateError('Could not save');
      }
      if (!mounted) return;
      ref.read(doughProvider.notifier).state = DoughRecipe(values);
      Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() => saving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Could not save recipe')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Sourdough'),
      actions: [
        TextButton(onPressed: saving ? null : save, child: const Text('Save')),
      ],
    ),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Applies to all starters on this phone. Changes recalculate saved schedules and future alerts, keeping oven times fixed. Set time to peak on each starter.',
              ),
              for (final key in DoughRecipe.fields.keys) ...[
                if (key == 'starter' || key == 'revive')
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      key == 'starter'
                          ? 'Ingredients per loaf'
                          : 'Time between steps',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: TextFormField(
                    controller: inputs[key],
                    decoration: InputDecoration(
                      labelText: DoughRecipe.fields[key]!.$1,
                      suffixText: DoughRecipe.ingredients.contains(key)
                          ? 'g'
                          : 'min',
                    ),
                    keyboardType: TextInputType.number,
                    validator: (s) {
                      final n = int.tryParse(s!.trim());
                      final min =
                          key == 'salt' ||
                              !DoughRecipe.ingredients.contains(key)
                          ? 0
                          : 1;
                      if (n == null || n < min || n > 10080) {
                        return 'Use a whole number from $min to 10080';
                      }
                      return null;
                    },
                  ),
                ),
              ],
              FilledButton(
                onPressed: saving ? null : save,
                child: const Text('Save recipe and timing'),
              ),
              TextButton(
                onPressed: () {
                  for (final e in inputs.entries) {
                    e.value.text = DoughRecipe.fields[e.key]!.$2.toString();
                  }
                },
                child: const Text('Restore defaults'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
