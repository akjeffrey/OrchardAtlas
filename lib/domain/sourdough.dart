class DoughRecipe {
  static const fields = <String, (String, int)>{
    'starter': ('Ripe starter', 100),
    'water': ('Water', 350),
    'flour': ('Flour', 500),
    'salt': ('Salt', 10),
    'revive': ('Fridge revival to bake feed', 720),
    'fold1': ('Mix to fold 1', 30),
    'fold2': ('Fold 1 to fold 2', 30),
    'fold3': ('Fold 2 to fold 3', 30),
    'fold4': ('Fold 3 to fold 4', 30),
    'rise': ('Last fold to bulk rise check', 120),
    'shape': ('Rise check to shaping', 60),
    'proof': ('Shaping to preheat', 675),
    'preheat': ('Preheat to bake', 45),
  };
  static const ingredients = ['starter', 'water', 'flour', 'salt'];
  static const folds = ['fold1', 'fold2', 'fold3', 'fold4'];
  const DoughRecipe([this.values = const {}]);
  final Map<String, int> values;
  int operator [](String key) => values[key] ?? fields[key]!.$2;
  Duration delay(String key) => Duration(minutes: this[key]);
  Duration get bulk =>
      [...folds, 'rise', 'shape'].fold(Duration.zero, (d, k) => d + delay(k));
  Duration get cold => delay('proof') + delay('preheat');
  String get mixture => ingredients
      .map((k) => '${this[k]} g ${fields[k]!.$1.toLowerCase()}')
      .join(' · ');
}

String doughTime(Duration d) => [
  if (d.inHours > 0) '${d.inHours} h',
  if (d.inMinutes % 60 != 0 || d.inHours == 0) '${d.inMinutes % 60} min',
].join(' ');

class Starter {
  const Starter(
    this.id,
    this.name,
    this.fridge,
    this.fed,
    this.bakes, {
    this.previous = const [],
    this.notes = '',
    this.peakHours = 6,
  });
  final List<DateTime> previous;
  final String notes;
  final int peakHours;
  List<DateTime> get feeds => [?fed, ...previous];

  Starter changeFeed({DateTime? original, DateTime? time}) {
    final entries = feeds..remove(original);
    if (time != null) entries.add(time);
    entries.sort((a, b) => b.compareTo(a));
    return Starter(
      id,
      name,
      fridge,
      entries.firstOrNull,
      bakes,
      previous: entries.skip(1).take(99).toList(),
      notes: notes,
      peakHours: peakHours,
    );
  }

  Duration leadFor(DoughRecipe recipe) =>
      recipe.bulk +
      recipe.cold +
      Duration(hours: peakHours) +
      (fridge ? recipe.delay('revive') : Duration.zero);
  Duration get leadTime => leadFor(const DoughRecipe());
  DateTime forecast(
    DateTime start, [
    DoughRecipe recipe = const DoughRecipe(),
  ]) => start.add(leadFor(recipe));

  final String id, name;
  final bool fridge;
  final DateTime? fed;
  final List<DateTime> bakes;

  DateTime? get nextFeed => fed?.add(Duration(days: fridge ? 7 : 1));

  Starter copyWith({
    String? name,
    bool? fridge,
    String? notes,
    int? peakHours,
    List<DateTime>? bakes,
  }) => Starter(
    id,
    name ?? this.name,
    fridge ?? this.fridge,
    fed,
    bakes ?? this.bakes,
    previous: previous,
    notes: notes ?? this.notes,
    peakHours: peakHours ?? this.peakHours,
  );

  factory Starter.read(Map<String, dynamic> data) => Starter(
    data['id'],
    data['name'],
    data['fridge'],
    data['fed'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(data['fed']),
    [
      for (final value in data['bakes'] as List)
        if (value is int && value >= 0 && value < 253402300800000)
          DateTime.fromMillisecondsSinceEpoch(value),
    ]..sort(),
    previous: [
      for (final value in (data['previous'] as List? ?? []))
        if (value is int && value >= 0 && value < 253402300800000)
          DateTime.fromMillisecondsSinceEpoch(value),
    ]..sort((a, b) => b.compareTo(a)),
    notes: data['notes'] ?? '',
    peakHours: data['peakHours'] ?? 6,
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'notes': notes,
    'peakHours': peakHours,
    'previous': [for (final feed in previous) feed.millisecondsSinceEpoch],
    'name': name,
    'fridge': fridge,
    'fed': fed?.millisecondsSinceEpoch,
    'bakes': [for (final bake in bakes) bake.millisecondsSinceEpoch],
  };

  List<(DateTime, String)> schedule(
    DateTime bake, [
    DoughRecipe recipe = const DoughRecipe(),
  ]) {
    final shape = bake.subtract(recipe.cold);
    final mix = shape.subtract(recipe.bulk);
    final steps = [
      if (fridge)
        (bake.subtract(leadFor(recipe)), 'Take out of fridge and feed'),
      (mix.subtract(Duration(hours: peakHours)), 'Feed for the bake'),
      (mix, 'Mix dough with ripe starter'),
    ];
    var time = mix;
    for (final (i, key) in DoughRecipe.folds.indexed) {
      time = time.add(recipe.delay(key));
      steps.add((time, 'Stretch and fold ${i + 1} of 4'));
    }
    return [
      ...steps,
      (
        time.add(recipe.delay('rise')),
        'Check bulk rise for bubbles and volume',
      ),
      (shape, 'Shape and cold proof'),
      (bake.subtract(recipe.delay('preheat')), 'Preheat oven'),
      (bake, 'Bake'),
    ];
  }
}
