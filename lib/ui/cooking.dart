import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/cookbook.dart';

List<String> recipeLines(String? text) => (text ?? '')
    .split('\n')
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty)
    .toList();

class LineEditor extends StatefulWidget {
  const LineEditor({super.key, required this.values, required this.field});
  final Fields values;
  final String field;
  @override
  State<LineEditor> createState() => _LineEditorState();
}

class _LineEditorState extends State<LineEditor> {
  late final lines = [
    for (final text in recipeLines(widget.values[widget.field]))
      TextEditingController(text: text),
  ];
  @override
  void initState() {
    super.initState();
    if (lines.isEmpty) lines.add(TextEditingController());
  }

  @override
  void dispose() {
    for (final line in lines) {
      line.dispose();
    }
    super.dispose();
  }

  String get joined =>
      lines.map((c) => c.text.trim()).where((s) => s.isNotEmpty).join('\n');
  @override
  Widget build(BuildContext context) {
    final label = widget.field == 'ingredients' ? 'Ingredient' : 'Step';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          recipeLabels[widget.field]!,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final (i, line) in lines.indexed)
          Padding(
            key: ObjectKey(line),
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: line,
                    maxLines: null,
                    decoration: InputDecoration(labelText: '$label ${i + 1}'),
                    validator: (_) => i == 0 && joined.length > 12000
                        ? 'Shorten this list to 12,000 characters'
                        : null,
                    onSaved: (_) => widget.values[widget.field] = joined,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove $label ${i + 1}',
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => setState(() {
                    if (lines.length == 1) {
                      line.clear();
                    } else {
                      lines.removeAt(i).dispose();
                    }
                  }),
                ),
              ],
            ),
          ),
        TextButton.icon(
          onPressed: () => setState(() => lines.add(TextEditingController())),
          icon: const Icon(Icons.add),
          label: Text('Add ${label.toLowerCase()}'),
        ),
      ],
    );
  }
}

// Keep progress local to the phone session, never in a shared recipe.
final _checks = StateProvider.family<Set<String>, (String, String, String)>(
  (ref, key) => {},
);

class CookingMode extends ConsumerWidget {
  const CookingMode(this.recipe, {super.key});
  final Recipe recipe;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = {
      for (final name in ['ingredients', 'directions'])
        name: recipeLines(recipe.fields[name]),
    };
    final progress = _checks((
      recipe.id,
      recipe.fields['ingredients'] ?? '',
      recipe.fields['directions'] ?? '',
    ));
    final checked = ref.watch(progress);
    final total = groups.values.fold<int>(0, (n, lines) => n + lines.length);
    return Scaffold(
      appBar: AppBar(
        title: Text(recipe.title),
        actions: [
          TextButton(
            onPressed: checked.isEmpty
                ? null
                : () => ref.read(progress.notifier).state = {},
            child: const Text('Reset'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            ListTile(
              title: Text(
                total == checked.length ? 'All done!' : 'Cooking mode',
              ),
              trailing: Text('${checked.length} / $total'),
              subtitle: LinearProgressIndicator(
                value: total == 0 ? 0 : checked.length / total,
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  for (final key in groups.keys)
                    if (groups[key]!.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          recipeLabels[key]!,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      for (final (i, text) in groups[key]!.indexed)
                        CheckboxListTile(
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            key == 'directions' ? '${i + 1}. $text' : text,
                            style: TextStyle(
                              decoration: checked.contains('$key-$i')
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          value: checked.contains('$key-$i'),
                          onChanged: (v) {
                            final next = {...checked};
                            if (v!) {
                              next.add('$key-$i');
                            } else {
                              next.remove('$key-$i');
                            }
                            ref.read(progress.notifier).state = next;
                          },
                        ),
                    ],
                  if ((recipe.fields['notes'] ?? '').isNotEmpty)
                    ListTile(
                      title: const Text('Notes'),
                      subtitle: Text(recipe.fields['notes']!),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
