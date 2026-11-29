import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehiculo.dart';
import '../providers/providers.dart';
import 'ios_components.dart';

/// Confirmación + eliminación de un vehículo adaptable al sistema operativo.
/// Retorna `true` si se eliminó.
Future<bool> confirmarYEliminarVehiculo(
    BuildContext context, WidgetRef ref, Vehiculo vehiculo) async {
  final confirmado = await mostrarConfirmacionAdaptativa(
    context: context,
    titulo: '¿Eliminar vehículo?',
    mensaje:
        '${vehiculo.nombreCompleto} se eliminará junto con su plan y su '
        'historial de mantenimiento.\n\nEsta acción no se puede deshacer.',
    textoConfirmar: 'Eliminar',
    esDestructivo: true,
  );
  if (!confirmado) return false;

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
