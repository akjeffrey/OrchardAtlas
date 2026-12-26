part of 'cookbook.dart';

Widget _recipeLink(BuildContext context, String url) => TextButton.icon(
  icon: const Icon(Icons.open_in_new, size: 16),
  label: Text(url),
  onPressed: () async {
    try {
      await _device.invokeMethod('link', {'url': url});
    } catch (_) {
      if (context.mounted) _message(context, 'Could not open link');
    }
  },
);

Iterable<Widget> _linkedNotes(BuildContext context, String notes) sync* {
  var offset = 0;
  for (final url in noteUrls(notes)) {
    final start = notes.indexOf(url, offset);
    final before = notes.substring(offset, start).trim();
    if (before.isNotEmpty) yield SelectableText(before);
    yield _recipeLink(context, url);
    offset = start + url.length;
  }
  final tail = notes.substring(offset).trim();
  if (tail.isNotEmpty) yield SelectableText(tail);
}

class _RecipeImport extends ConsumerStatefulWidget {
  const _RecipeImport();
  @override
  ConsumerState<_RecipeImport> createState() => _RecipeImportState();
}

class _RecipeImportState extends ConsumerState<_RecipeImport> {
  final input = TextEditingController();
  bool website = false, busy = false;
  String? paper, error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        _message(
          context,
          'Could not complete that action. Try again or paste the text manually.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> select(bool camera) => run(() async {
    final photo = await const MethodChannel('orchard_atlas/photos')
        .invokeMapMethod<String, dynamic>('capture', {
          'camera': camera,
          'recipe': true,
        });
    if (photo != null && mounted) {
      paper = base64Encode(photo['image'] as Uint8List);
      website = false;
    }
  });

  Future<void> review() => run(() async {
    final draft = RecipeDraft.parse(input.text);
    final photos = [?paper];
    final url = draft.photoUrl;
    if (paper == null && webLink(url) && url.startsWith('https://')) {
      final download = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Add website photo?'),
          content: SingleChildScrollView(
            child: Text('Download and save a copy from this address?\n\n$url'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Skip'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      if (download == null || !mounted) return;
      if (download) {
        try {
          photos.add(await downloadRecipePhoto(url));
        } catch (_) {
          if (mounted) {
            _message(
              context,
              'Photo unavailable. You can add one in the editor.',
            );
          }
        }
      }
    } else if (paper == null && (website || url.isNotEmpty)) {
      _message(
        context,
        'No direct HTTPS photo found. You can add one in the editor.',
      );
    }
    if (!mounted) return;
    final saved = await _edit(
      context,
      ref,
      recipe: Recipe(const Uuid().v4(), draft.fields, photos, []),
    );
    if (mounted && saved != null) Navigator.pop(context, saved);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('GPT recipe')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '1. Send the recipe to GPT',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text(
              'Copy the template and paste it into GPT with a website address, recipe text or photo.',
            ),
            if (paper == null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ask GPT for the website photo'),
                value: website,
                onChanged: busy ? null : (v) => setState(() => website = v),
              ),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy),
              label: const Text('Copy GPT template'),
              onPressed: busy
                  ? null
                  : () => run(() async {
                      await Clipboard.setData(
                        ClipboardData(text: recipeTemplate(website)),
                      );
                      if (context.mounted) _message(context, 'Template copied');
                    }),
            ),
            const SizedBox(height: 12),
            const Text(
              'Paper recipe (optional)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const Text(
              'Select the original here to keep it with the recipe. GPT replies contain text only.',
            ),
            if (paper == null)
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Camera'),
                    onPressed: busy ? null : () => select(true),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Choose photo'),
                    onPressed: busy ? null : () => select(false),
                  ),
                ],
              )
            else ...[
              _image(paper!, height: 120),
              Wrap(
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.share),
                    label: const Text('Share photo and template'),
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            await _device.invokeMethod('share', {
                              'text': recipeTemplate(false),
                              'photos': [paper!],
                            });
                          }),
                  ),
                  IconButton(
                    tooltip: 'Remove paper photo',
                    onPressed: busy ? null : () => setState(() => paper = null),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ],
            const Divider(height: 28),
            Text(
              '2. Bring back the reply',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.content_paste),
                label: const Text('Paste from clipboard'),
                onPressed: busy
                    ? null
                    : () => run(() async {
                        final clip = await Clipboard.getData(
                          Clipboard.kTextPlain,
                        );
                        if (!mounted) return;
                        if (clip?.text?.trim().isNotEmpty != true) {
                          throw const FormatException(
                            'Copy the recipe JSON first.',
                          );
                        }
                        input.text = clip!.text!;
                      }),
              ),
            ),
            TextField(
              controller: input,
              minLines: 3,
              maxLines: 7,
              enabled: !busy,
              decoration: InputDecoration(
                labelText: 'Recipe JSON',
                border: const OutlineInputBorder(),
                errorText: error,
                errorMaxLines: 4,
              ),
            ),
            const SizedBox(height: 12),
            if (busy) const Text("Working…"),
            FilledButton(
              onPressed: busy ? null : review,
              child: const Text('Review recipe'),
            ),
          ],
        ),
      ),
    ),
  );
}
