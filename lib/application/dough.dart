import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/sourdough.dart';

const doughKey = 'sourdough.recipe.1';
DoughRecipe loadDough(SharedPreferences prefs) {
  final raw = prefs.getString(doughKey);
  if (raw == null) return const DoughRecipe();
  final data = jsonDecode(raw) as Map<String, dynamic>;
  return DoughRecipe({
    for (final k in DoughRecipe.fields.keys)
      if (data[k] is int) k: data[k] as int,
  });
}

final initialDoughProvider = Provider((ref) => const DoughRecipe());
final doughProvider = StateProvider<DoughRecipe>(
  (ref) => ref.watch(initialDoughProvider),
);
