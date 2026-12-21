class Starter {
  const Starter(this.id, this.name, this.fridge, this.fed, this.bakes);
  final String id, name;
  final bool fridge;
  final DateTime? fed;
  final List<DateTime> bakes;

  DateTime? get nextFeed => fed?.add(Duration(days: fridge ? 7 : 1));

  Starter copyWith({
    String? name,
    bool? fridge,
    DateTime? fed,
    List<DateTime>? bakes,
  }) => Starter(
    id,
    name ?? this.name,
    fridge ?? this.fridge,
    fed ?? this.fed,
    bakes ?? this.bakes,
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
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'name': name,
    'fridge': fridge,
    'fed': fed?.millisecondsSinceEpoch,
    'bakes': [for (final bake in bakes) bake.millisecondsSinceEpoch],
  };

  List<(DateTime, String)> schedule(DateTime bake) {
    final mix = bake.subtract(const Duration(hours: 17));
    return [
      if (fridge)
        (
          mix.subtract(const Duration(hours: 18)),
          'Take out of fridge and feed',
        ),
      (mix.subtract(const Duration(hours: 6)), 'Feed for the bake'),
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
