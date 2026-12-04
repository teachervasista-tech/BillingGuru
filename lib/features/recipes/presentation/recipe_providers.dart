import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../data/food_cost_service.dart';
import '../data/recipe_service.dart';

final recipeServiceProvider = Provider<RecipeService>(
  (ref) => RecipeService(database: ref.watch(appDatabaseProvider)),
);

final foodCostServiceProvider = Provider<FoodCostService>(
  (ref) => FoodCostService(database: ref.watch(appDatabaseProvider)),
);

/// Products that have a recipe (their stock is not tracked themselves).
final productsWithRecipesProvider = FutureProvider.autoDispose<Set<String>>(
  (ref) => ref.watch(recipeServiceProvider).productsWithRecipes(),
);

final foodCostReportProvider = FutureProvider.autoDispose
    .family<FoodCostReport, ({DateTime from, DateTime to})>(
      (ref, range) => ref
          .watch(foodCostServiceProvider)
          .report(from: range.from, to: range.to),
    );
