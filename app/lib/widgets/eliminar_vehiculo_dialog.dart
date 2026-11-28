import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehiculo.dart';
import '../providers/providers.dart';

/// Confirmación + eliminación de un vehículo con estilo CupertinoAlertDialog.
/// Retorna `true` si se eliminó.
Future<bool> confirmarYEliminarVehiculo(
    BuildContext context, WidgetRef ref, Vehiculo vehiculo) async {
  final confirmado = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('¿Eliminar vehículo?'),
      content: Text(
        '${vehiculo.nombreCompleto} se eliminará junto con su plan y su '
        'historial de mantenimiento.\n\nEsta acción no se puede deshacer.',
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (confirmado != true) return false;

  try {
    ref.invalidate(eliminarVehiculoProvider(vehiculo.id));
    await ref.read(eliminarVehiculoProvider(vehiculo.id).future);
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al eliminar el vehículo: $e')),
      );
    }
    return false;
  }
}
