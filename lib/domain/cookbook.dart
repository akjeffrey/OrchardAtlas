import 'dart:convert';

typedef Fields = Map<String, String>;
const recipeLabels = {
  'title': 'Recipe name',
  'yield': 'Servings or yield',
  'prep': 'Prep time',
  'cook': 'Cook time',
  'ingredients': 'Ingredients',
  'directions': 'Directions',
  'links': 'Links',
  'notes': 'Notes',
};
const cycleLabels = {
  'title': 'Profile name',
  'freeze': 'Freeze time (h)',
  'pressure': 'Pressure (mTorr)',
  'temperature': 'Dry temperature',
  'unit': 'Temperature unit',
  'dry': 'Dry time (h)',
  'extra': 'Extra dry time (h)',
  'trays': 'Tray preparation and load',
  'rehydrate': 'Rehydration',
  'notes': 'Batch notes',
};

bool webLink(String s) {
  final uri = Uri.tryParse(s);
  return uri != null &&
      ['https', 'http'].contains(uri.scheme) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !s.contains(RegExp(r'\s'));
}

String? fieldError(String key, String value, bool cycle) {
  if (value.trim().isEmpty) {
    if (key == 'title' ||
        (cycle &&
            [
              'freeze',
              'pressure',
              'temperature',
              'dry',
              'unit',
            ].contains(key))) {
      return 'Required';
    }
    return null;
  }
  if (key == 'links' &&
      value.split('\n').any((l) => l.trim().isNotEmpty && !webLink(l.trim()))) {
    return 'Use one http or https URL per line';
  }
  if (key == 'unit' && !['°F', '°C'].contains(value)) return 'Select °F or °C';
  if (['freeze', 'pressure', 'temperature', 'dry', 'extra'].contains(key)) {
    final n = double.tryParse(value);
    if (n == null || !n.isFinite || n.abs() > 1000000) {
      return 'Enter a finite number up to 1,000,000';
    }
    if (key != 'temperature' && n < 0) return 'Use zero or more';
    if (['pressure', 'dry'].contains(key) && n == 0) {
      return 'Enter a positive value';
    }
  }
  return null;
}

String durationLabel(Fields cycle) {
  final minutes =
      ['freeze', 'dry', 'extra'].fold<double>(
        0,
        (sum, key) => sum + (double.tryParse(cycle[key] ?? '') ?? 0),
      ) *
      60;
  return '${minutes.round() ~/ 60} h ${minutes.round() % 60} min';
}

class Recipe {
  const Recipe(
    this.id,
    this.fields,
    this.photos,
    this.cycles, {
    this.profileOnly = false,
  });
  final bool profileOnly;
  final String id;
  final Fields fields;
  final List<String> photos;
  final List<Fields> cycles;
  String get title => fields['title']!;
  Recipe withCycles(List<Fields> values) =>
      Recipe(id, fields, photos, values, profileOnly: profileOnly);
  String encode() {
    final data = jsonEncode({
      'format': 'OrchardAtlas.recipe.1',
      'recipe': fields,
      'photos': photos,
      'profiles': cycles,
      if (profileOnly) 'profileOnly': true,
    });
    if (utf8.encode(data).length > 940000) {
      throw const FormatException(
        'Recipe too large. Remove a picture or shorten notes.',
      );
    }
    return data;
  }

  static Recipe parse(String id, String data) {
    const invalid = FormatException('Choose a valid OrchardAtlas recipe file.');
    if (data.length > 940000 || utf8.encode(data).length > 940000) {
      throw invalid;
    }
    final obj = jsonDecode(data);
    if (obj is! Map || obj['format'] != 'OrchardAtlas.recipe.1') throw invalid;
    Fields read(dynamic source, bool cycle) {
      if (source is! Map) throw invalid;
      final result = <String, String>{};
      for (final key in (cycle ? cycleLabels : recipeLabels).keys) {
        final value = source[key] ?? '';
        if (value is! String ||
            value.length > (key == 'title' ? 100 : 12000) ||
            fieldError(key, value, cycle) != null) {
          throw invalid;
        }
        result[key] = value.trim();
      }
      return result;
    }

    final images = obj['photos'], profiles = obj['profiles'];
    if (images is! List ||
        images.length > 3 ||
        profiles is! List ||
        profiles.length > 50) {
      throw invalid;
    }
    final photos = <String>[];
    for (final image in images) {
      if (image is! String ||
          image.length > 263000 ||
          !image.startsWith('/9j/')) {
        throw invalid;
      }
      photos.add(base64Encode(base64Decode(image)));
    }
    if (obj["profileOnly"] == true && profiles.isEmpty) throw invalid;
    return Recipe(id, read(obj['recipe'], false), photos, [
      for (final p in profiles) read(p, true),
    ], profileOnly: obj["profileOnly"] == true);
  }

  String summary({int? profile}) {
    final lines = [title];
    void append(Fields values, Fields labels) {
      for (final key in labels.keys) {
        final v = values[key] ?? '';
        if (v.isNotEmpty && key != 'unit' && key != 'title') {
          lines.add(
            '${labels[key]}\n$v${key == "temperature" ? values["unit"] : ""}',
          );
        }
      }
    }

    append(fields, recipeLabels);
    if (profile != null) {
      final c = cycles[profile];
      lines.add('Blue Alpine · ${c["title"]} · ${durationLabel(c)}');
      append(c, cycleLabels);
    }
    return lines.join('\n\n');
  }
}
