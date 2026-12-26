import 'cooking.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../application/extensions.dart';
import '../application/providers.dart';
import '../domain/extensions.dart';
import '../domain/cookbook.dart';
import 'orchard_theme.dart';
import 'common.dart';

import '../domain/recipe_clipboard.dart';
import '../data/recipe_photo.dart';

part 'recipe_import.dart';

const _kind = RecordKind.cookbook;
const _device = MethodChannel('orchard_atlas/recipes');
final _library = Provider.autoDispose(
  (ref) => ref
      .watch(recordsProvider(_kind))
      .whenData(
        (rows) =>
            [for (final row in rows) Recipe.parse(row['id'], row['payload'])]
              ..sort(
                (a, b) =>
                    a.title.toLowerCase().compareTo(b.title.toLowerCase()),
              ),
      ),
);

void _message(BuildContext c, String text) {
  if (c.mounted) {
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(text)));
  }
}

Future<bool> _write(
  BuildContext c,
  WidgetRef ref,
  Recipe recipe, {
  bool delete = false,
}) async {
  try {
    if (ref.read(viewOnlyOrchardProvider)) return false;
    final repo = ref.read(orchardRecordsProvider);
    final place = ref.read(placeProvider).requireValue.id;
    if (delete) {
      await repo.removeRecord(place, _kind, recipe.id);
    } else {
      await repo.putRecord(place, _kind, recipe.id, {
        'payload': recipe.encode(),
      });
    }
    return true;
  } catch (e) {
    if (!c.mounted) return false;
    _message(
      c,
      e is FormatException
          ? e.message
          : 'Could not save recipe. Check orchard access.',
    );
    return false;
  }
}

Future<void> _share(BuildContext c, Recipe recipe, [int? profile]) async {
  final choice = await showModalBottomSheet<String>(
    context: c,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (value, label, icon) in [
            ('text', 'Share as text', Icons.message_outlined),
            if (recipe.photos.isNotEmpty)
              ('photos', 'Share text and photos', Icons.photo_library_outlined),
            ('file', 'Send to OrchardAtlas', Icons.outbox_outlined),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              subtitle: value == 'file'
                  ? const Text(
                      'Includes notes, photos and linked settings. Open the file in Recipes → Import.',
                    )
                  : null,
              onTap: () => Navigator.pop(sheet, value),
            ),
        ],
      ),
    ),
  );
  if (choice == null) return;
  try {
    final selected = profile == null
        ? recipe
        : recipe.withCycles([recipe.cycles[profile]]);
    await _device.invokeMethod(
      'share',
      choice == 'file'
          ? {'file': selected.encode()}
          : {
              'text': recipe.summary(profile: profile),
              if (choice == 'photos') 'photos': recipe.photos,
            },
    );
  } catch (_) {
    if (c.mounted) _message(c, 'Unable to open sharing. Try text only.');
  }
}

Widget _image(String data, {double? width, double height = 160}) =>
    Image.memory(
      base64Decode(data),
      width: width,
      height: height,
      cacheWidth: 900,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
    );

Future<void> _open(
  BuildContext c,
  Recipe recipe, {
  int? profile,
  bool importing = false,
}) => Navigator.push<void>(
  c,
  MaterialPageRoute(builder: (_) => _Details(recipe, profile, importing)),
);

Future<void> _import(BuildContext c) async {
  try {
    final data = await _device.invokeMethod<String>('import');
    if (data == null || !c.mounted) return;
    final recipe = Recipe.parse(const Uuid().v4(), data);
    await _open(c, recipe, importing: true);
  } catch (_) {
    if (c.mounted) {
      _message(c, 'Choose an OrchardAtlas .recipe.json file under 940 KB.');
    }
  }
}

class Cookbook extends ConsumerStatefulWidget {
  const Cookbook({super.key, required this.freeze});
  final bool freeze;
  @override
  ConsumerState<Cookbook> createState() => _CookbookState();
}

class _CookbookState extends ConsumerState<Cookbook> {
  String query = '';
  Future<void> create() async {
    final saved = await _edit(context, ref, cycle: widget.freeze);
    if (saved == null || !mounted) return;
    await _open(
      context,
      saved,
      profile: widget.freeze ? saved.cycles.length - 1 : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final freeze = widget.freeze;
    final editable = !ref.watch(viewOnlyOrchardProvider);
    return ref
        .watch(_library)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ErrorPanel(
            e,
            retry: () => ref.invalidate(recordsProvider(_kind)),
          ),
          data: (recipes) {
            final rows = <(Recipe, int?)>[
              for (final r in recipes)
                if (freeze) ...[
                  for (final (i, p) in r.cycles.indexed)
                    if ('${r.title} ${p["title"]}'.toLowerCase().contains(
                      query,
                    ))
                      (r, i),
                ] else if (!r.profileOnly &&
                    '${r.title} ${r.fields["ingredients"]}'
                        .toLowerCase()
                        .contains(query))
                  (r, null),
            ];
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                FormIntro(
                  title: freeze ? 'Freeze Dry' : 'Recipes',
                  icon: freeze ? Icons.ac_unit : Icons.menu_book_outlined,
                  subtitle: freeze
                      ? 'Manage Blue Alpine settings. Link a recipe if you want to keep food instructions handy.'
                      : 'Keep ingredients, directions and photos together.',
                ),
                if (editable)
                  Wrap(
                    spacing: 10,
                    children: [
                      FilledButton.icon(
                        onPressed: () => create(),
                        icon: const Icon(Icons.add),
                        label: Text(freeze ? 'Add profile' : 'Add recipe'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _import(context),
                        icon: const Icon(Icons.file_download_outlined),
                        label: const Text('Import'),
                      ),
                      if (!freeze)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.content_paste),
                          label: const Text('GPT recipe'),
                          onPressed: () async {
                            final saved = await Navigator.push<Recipe>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const _RecipeImport(),
                              ),
                            );
                            if (saved != null && context.mounted) {
                              await _open(context, saved);
                            }
                          },
                        ),
                    ],
                  ),
                const SizedBox(height: 12),
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: freeze
                        ? 'Find a recipe or profile'
                        : 'Find a recipe or ingredient',
                  ),
                  onChanged: (v) =>
                      setState(() => query = v.trim().toLowerCase()),
                ),
                const SizedBox(height: 12),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      query != ''
                          ? 'No matches'
                          : freeze
                          ? 'Add a profile to save your first cycle.'
                          : 'No recipes yet. Import an OrchardAtlas file or add your first recipe.',
                    ),
                  ),
                for (final (r, index) in rows)
                  Card(
                    child: ListTile(
                      leading: freeze || r.photos.isEmpty
                          ? Icon(freeze ? Icons.ac_unit : Icons.restaurant)
                          : ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: _image(
                                r.photos.first,
                                width: 54,
                                height: 54,
                              ),
                            ),
                      title: Text(
                        index == null ? r.title : r.cycles[index]['title']!,
                      ),
                      subtitle: Text(
                        index == null
                            ? [
                                if ((r.fields['yield'] ?? '').isNotEmpty)
                                  r.fields['yield']!,
                                '${r.cycles.length} freeze-dry profiles',
                              ].join(' · ')
                            : [
                                _settings(r.cycles[index]),
                                if (!r.profileOnly) 'Recipe · ${r.title}',
                              ].join('\n'),
                      ),
                      trailing: IconButton(
                        tooltip: 'Share',
                        icon: const Icon(Icons.share_outlined),
                        onPressed: () => _share(context, r, index),
                      ),
                      onTap: () => _open(context, r, profile: index),
                    ),
                  ),
              ],
            );
          },
        );
  }
}

String _settings(Fields p) =>
    'Freeze ${p["freeze"]} h · Dry ${p["dry"]} h · Total ${durationLabel(p)}\n${p["temperature"]}${p["unit"]} · ${p["pressure"]} mTorr';

class _Details extends ConsumerStatefulWidget {
  const _Details(this.recipe, this.profile, this.importing);
  final Recipe recipe;
  final int? profile;
  final bool importing;
  @override
  ConsumerState<_Details> createState() => _DetailsState();
}

class _DetailsState extends ConsumerState<_Details> {
  late int? index = widget.profile;
  bool busy = false;
  Future<void> remove(Recipe r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          index == null
              ? 'Delete recipe? Freeze-dryer settings will be kept.'
              : 'Delete this profile?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final updated = index == null
        ? Recipe(
            r.id,
            {'title': r.cycles.firstOrNull?['title'] ?? r.title},
            [],
            r.cycles,
            profileOnly: true,
          )
        : r.withCycles([...r.cycles]..removeAt(index!));
    if (await _write(
          context,
          ref,
          updated,
          delete: updated.profileOnly && updated.cycles.isEmpty,
        ) &&
        mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = !ref.watch(viewOnlyOrchardProvider);
    final importing = widget.importing;
    final r = importing
        ? widget.recipe
        : ref
              .watch(_library)
              .valueOrNull
              ?.where((r) => r.id == widget.recipe.id)
              .firstOrNull;
    if (r == null || index != null && index! >= r.cycles.length) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Recipe unavailable')),
      );
    }
    final p = index == null ? null : r.cycles[index!];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          importing
              ? 'Review import'
              : p == null
              ? 'Recipe'
              : 'Blue Alpine',
        ),
        actions: [
          if (!importing) ...[
            IconButton(
              tooltip: 'Share',
              icon: const Icon(Icons.share_outlined),
              onPressed: () => _share(context, r, index),
            ),
            if (editable) ...[
              IconButton(
                tooltip: 'Edit',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () async {
                  final saved = await _edit(
                    context,
                    ref,
                    recipe: r,
                    cycle: p != null,
                    index: index,
                  );
                  if (context.mounted && saved != null && saved.id != r.id) {
                    Navigator.pop(context);
                  }
                },
              ),
              IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => remove(r),
              ),
            ],
          ],
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (p == null && !r.profileOnly)
              Text(r.title, style: Theme.of(context).textTheme.headlineSmall),
            if (p == null && r.photos.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final photo in r.photos)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 12, 10, 12),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            onTap: () => showDialog<void>(
                              context: context,
                              builder: (dialog) => Dialog.fullscreen(
                                child: Scaffold(
                                  appBar: AppBar(title: Text(r.title)),
                                  body: InteractiveViewer(
                                    maxScale: 6,
                                    child: Center(
                                      child: Image.memory(
                                        base64Decode(photo),
                                        fit: BoxFit.contain,
                                        errorBuilder: (_, _, _) => const Icon(
                                          Icons.broken_image_outlined,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            child: _image(photo, height: 200),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (p != null) ...[
              _profile(context, p),
              if (!r.profileOnly)
                TextButton.icon(
                  onPressed: () => _open(context, r),
                  icon: const Icon(Icons.menu_book),
                  label: Text('View recipe · ${r.title}'),
                ),
            ],
            if (p == null && !r.profileOnly) ...[
              if (!importing &&
                  [
                    'ingredients',
                    'directions',
                  ].any((k) => recipeLines(r.fields[k]).isNotEmpty))
                FilledButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => CookingMode(r)),
                  ),
                  icon: const Icon(Icons.restaurant_menu),
                  label: const Text('Cooking mode'),
                ),
              ..._sections(context, r.fields, recipeLabels),
            ],
            if (p == null) ...[
              const Divider(),
              Text('Freeze Dry', style: Theme.of(context).textTheme.titleLarge),
              for (final (i, cycle) in r.cycles.indexed)
                if (importing)
                  _profile(context, cycle)
                else
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.ac_unit),
                      title: Text(cycle['title']!),
                      subtitle: Text(_settings(cycle)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(context, r, profile: i),
                    ),
                  ),
              if (editable && !importing)
                OutlinedButton.icon(
                  onPressed: r.cycles.length >= 50
                      ? null
                      : () => _edit(context, ref, recipe: r, cycle: true),
                  icon: const Icon(Icons.add),
                  label: const Text('Add Blue Alpine profile'),
                ),
            ],
            if (importing && editable)
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        setState(() => busy = true);
                        final ok = await _write(context, ref, r);
                        if (!context.mounted) return;
                        if (ok) {
                          _message(
                            context,
                            r.profileOnly
                                ? 'Saved in Freeze Dry'
                                : 'Saved ${r.title} in Recipes with ${r.cycles.length} profiles',
                          );
                          Navigator.pop(context);
                        } else {
                          setState(() => busy = false);
                        }
                      },
                child: Text(
                  r.profileOnly ? 'Import settings' : 'Import as a new recipe',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Widget _profile(BuildContext context, Fields p) => Card(
  child: Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(p['title']!, style: Theme.of(context).textTheme.titleLarge),
        Text('Planned total · ${durationLabel(p)}'),
        ..._sections(context, p, cycleLabels),
      ],
    ),
  ),
);
List<Widget> _sections(BuildContext context, Fields data, Fields labels) => [
  for (final key in labels.keys)
    if (!['title', 'unit'].contains(key) && (data[key] ?? '').isNotEmpty) ...[
      const SizedBox(height: 14),
      Text(labels[key]!, style: Theme.of(context).textTheme.titleMedium),
      if (key == 'ingredients' || key == 'directions')
        for (final (i, line) in recipeLines(data[key]).indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: SelectableText(
              key == 'ingredients' ? '• $line' : '${i + 1}. $line',
            ),
          )
      else if (key == 'links')
        for (final url
            in data[key]!.split('\n').map((e) => e.trim()).where(webLink))
          _recipeLink(context, url)
      else if (key == 'notes')
        ..._linkedNotes(context, data[key]!)
      else
        SelectableText(
          '${data[key]}${key == "temperature" ? data["unit"] : ""}',
        ),
    ],
];

Future<Recipe?> _edit(
  BuildContext context,
  WidgetRef ref, {
  Recipe? recipe,
  bool cycle = false,
  int? index,
}) {
  if (cycle && index == null && (recipe?.cycles.length ?? 0) >= 50) {
    _message(context, 'Limit of 50 profiles per recipe.');
    return Future.value();
  }
  return Navigator.push<Recipe>(
    context,
    MaterialPageRoute(builder: (_) => _Editor(recipe, cycle, index)),
  );
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor(this.recipe, this.cycle, this.index);
  final Recipe? recipe;
  final bool cycle;
  final int? index;
  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  final form = GlobalKey<FormState>();
  late String? link = widget.recipe?.profileOnly == true
      ? null
      : widget.recipe?.id;
  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  late final Fields values = widget.cycle
      ? (widget.index == null
            ? {'unit': '°F'}
            : {...widget.recipe!.cycles[widget.index!]})
      : {...?widget.recipe?.fields};
  late final photos = <String>[...?widget.recipe?.photos];
  bool busy = false;
  Future<void> photo(bool camera) async {
    setState(() => busy = true);
    try {
      final result = await const MethodChannel('orchard_atlas/photos')
          .invokeMapMethod<String, dynamic>('capture', {
            'camera': camera,
            'recipe': true,
          });
      if (result != null) {
        photos.add(base64Encode(result['image'] as Uint8List));
      }
    } catch (_) {
      if (mounted) {
        _message(context, 'Unable to load that photo. Try a different image.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    form.currentState!.save();
    final old = widget.recipe;
    Recipe result;
    if (widget.cycle) {
      final library = ref.read(_library).valueOrNull;
      if (library == null) return;
      final destination = library.where((r) => r.id == link).firstOrNull;
      if (link != null &&
          (destination == null || search.text != destination.title)) {
        _message(context, 'Select a recipe from the list or clear the search.');
        return;
      }
      if (link == null && search.text.isNotEmpty) {
        _message(context, 'Select a recipe from the list or clear the search.');
        return;
      }
      final same =
          old != null && (old.id == link || old.profileOnly && link == null);
      final base = same ? old : destination;
      final cycles = [...?base?.cycles];
      if (widget.index == null || !same) {
        if (cycles.length >= 50) {
          _message(context, 'Limit of 50 profiles per recipe.');
          return;
        }
        cycles.add(values);
      } else {
        cycles[widget.index!] = values;
      }
      result = link == null
          ? Recipe(
              base?.id ?? const Uuid().v4(),
              {'title': values['title']!},
              [],
              cycles,
              profileOnly: true,
            )
          : destination!.withCycles(cycles);
    } else {
      result = Recipe(
        old?.id ?? const Uuid().v4(),
        values,
        photos,
        old?.cycles ?? [],
      );
    }
    setState(() => busy = true);
    final ok = await _write(context, ref, result);
    if (!mounted) return;
    if (ok) {
      if (widget.cycle &&
          old != null &&
          widget.index != null &&
          result.id != old.id) {
        final remaining = old.withCycles(
          [...old.cycles]..removeAt(widget.index!),
        );
        final removed = await _write(
          context,
          ref,
          remaining,
          delete: remaining.profileOnly && remaining.cycles.isEmpty,
        );
        if (!mounted) return;
        if (!removed) {
          _message(context, 'Saved new profile. The original may still exist.');
        }
      }
      Navigator.pop(context, result);
    } else {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cycle = widget.cycle;
    final labels = cycle ? cycleLabels : recipeLabels;
    return Scaffold(
      appBar: AppBar(
        title: Text(cycle ? 'Blue Alpine profile' : 'Recipe editor'),
        actions: [
          TextButton(onPressed: busy ? null : save, child: const Text('Save')),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (cycle)
                  const FormIntro(
                    title: 'Blue Alpine settings',
                    subtitle: 'Copy settings from your Blue Alpine. Use decimal hours (1.5 = 90 minutes). Confirm dryness before packaging.',
                    icon: Icons.ac_unit,
                  )
                else ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final image in photos)
                        Stack(
                          children: [
                            _image(image, width: 100, height: 100),
                            IconButton.filled(
                              tooltip: 'Remove photo',
                              onPressed: () =>
                                  setState(() => photos.remove(image)),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                    ],
                  ),
                  if (photos.length < 3)
                    Wrap(
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: const Text('Camera'),
                          onPressed: busy ? null : () => photo(true),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.photo_library_outlined),
                          label: Text('Photos (${photos.length}/3)'),
                          onPressed: busy ? null : () => photo(false),
                        ),
                      ],
                    ),
                ],
                for (final key in labels.keys)
                  if (key == 'ingredients' || key == 'directions')
                    LineEditor(key: ValueKey(key), values: values, field: key)
                  else
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: key == 'unit'
                          ? DropdownButtonFormField<String>(
                              initialValue: values['unit'],
                              decoration: InputDecoration(
                                labelText: labels[key],
                              ),
                              items: [
                                for (final u in ['°F', '°C'])
                                  DropdownMenuItem(value: u, child: Text(u)),
                              ],
                              onChanged: (u) => values[key] = u!,
                            )
                          : TextFormField(
                              initialValue: values[key],
                              decoration: InputDecoration(
                                labelText: labels[key],
                                alignLabelWithHint: true,
                                hintText: key == 'links'
                                    ? 'One https:// link per line'
                                    : key == 'ingredients'
                                    ? 'One ingredient per line'
                                    : null,
                              ),
                              minLines:
                                  ['ingredients', 'directions'].contains(key)
                                  ? 4
                                  : 1,
                              maxLines:
                                  [
                                    'ingredients',
                                    'directions',
                                    'links',
                                    'notes',
                                    'trays',
                                    'rehydrate',
                                  ].contains(key)
                                  ? 12
                                  : 1,
                              keyboardType:
                                  [
                                    'freeze',
                                    'dry',
                                    'extra',
                                    'temperature',
                                    'pressure',
                                  ].contains(key)
                                  ? TextInputType.numberWithOptions(
                                      decimal: true,
                                      signed: key == 'temperature',
                                    )
                                  : null,
                              maxLength: key == 'title' ? 100 : 12000,
                              validator: (v) => fieldError(key, v ?? '', cycle),
                              onSaved: (v) => values[key] = v!.trim(),
                            ),
                    ),
                if (cycle)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: DropdownMenu<String>(
                      controller: search,
                      initialSelection: link,
                      expandedInsets: EdgeInsets.zero,
                      enableFilter: true,
                      requestFocusOnTap: true,
                      menuHeight: 260,
                      label: const Text('Linked recipe (optional)'),
                      hintText: 'Search recipes',
                      leadingIcon: IconButton(
                        tooltip: 'Clear recipe link',
                        icon: const Icon(Icons.link_off),
                        onPressed: () {
                          search.clear();
                          setState(() => link = null);
                        },
                      ),
                      dropdownMenuEntries: [
                        for (final r
                            in ref.watch(_library).valueOrNull ?? <Recipe>[])
                          if (!r.profileOnly)
                            DropdownMenuEntry(value: r.id, label: r.title),
                      ],
                      onSelected: (id) => setState(() => link = id),
                    ),
                  ),
                FilledButton(
                  onPressed: busy ? null : save,
                  child: Text(cycle ? 'Save profile' : 'Save recipe'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
