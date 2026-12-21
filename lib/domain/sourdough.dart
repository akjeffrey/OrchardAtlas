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

  Duration get leadTime => Duration(hours: 17 + peakHours + (fridge ? 12 : 0));
  DateTime forecast(DateTime start) => start.add(leadTime);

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

  List<(DateTime, String)> schedule(DateTime bake) {
    final mix = bake.subtract(const Duration(hours: 17));
    return [
      if (fridge) (bake.subtract(leadTime), 'Take out of fridge and feed'),
      (mix.subtract(Duration(hours: peakHours)), 'Feed for the bake'),
      (mix, 'Mix dough with ripe starter'),
      for (var i = 1; i <= 4; i++)
        (mix.add(Duration(minutes: 30 * i)), 'Stretch and fold $i of 4'),
      (
        mix.add(const Duration(hours: 4)),
        'Check bulk rise for bubbles and volume',
      ),
      (bake.subtract(const Duration(hours: 12)), 'Shape and cold proof'),
      (bake.subtract(const Duration(minutes: 45)), 'Preheat oven'),
      (bake, 'Bake'),
    ];
  }
}
