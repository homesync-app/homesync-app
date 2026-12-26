import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:homesync_client/features/expenses/presentation/providers/expense_provider.dart';
import 'package:homesync_client/features/expenses/presentation/utils/movement_memory.dart';

/// Lo que el hogar ya cargó, para sugerir al escribir un movimiento nuevo.
/// Vacío mientras el feed no está: el formulario funciona igual sin esto.
final movementMemoryProvider = Provider.autoDispose<List<LearnedMovement>>(
  (ref) => buildMovementMemory(
    ref.watch(combinedFeedControllerProvider).value ?? const [],
  ),
);
