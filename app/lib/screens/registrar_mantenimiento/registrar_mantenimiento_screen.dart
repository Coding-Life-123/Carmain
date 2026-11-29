import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/vehiculo_repository.dart';
import '../../models/plan_mantenimiento.dart';
import '../../models/registro_mantenimiento.dart';
import '../../models/vehiculo.dart';
import '../../providers/providers.dart';
import '../../utils/formato.dart';
import '../../widgets/estado_plan.dart';

/// Pantalla para registrar un mantenimiento realizado sobre un vehículo.
///
/// Recibe el [vehiculoId] y permite marcar qué ítems del plan se realizaron,
/// junto con fecha, kilometraje, costo, taller y notas opcionales.
class RegistrarMantenimientoScreen extends ConsumerStatefulWidget {
  final String vehiculoId;
  final Set<String>? initialSelectedItemIds;

  const RegistrarMantenimientoScreen({
    super.key,
    required this.vehiculoId,
    this.initialSelectedItemIds,
  });

  @override
  ConsumerState<RegistrarMantenimientoScreen> createState() =>
      _RegistrarMantenimientoScreenState();
}

class _RegistrarMantenimientoScreenState
    extends ConsumerState<RegistrarMantenimientoScreen> {
  final _formKey = GlobalKey<FormState>();
  final _kilometrajeController = TextEditingController();
  final _costoController = TextEditingController();
  final _tallerController = TextEditingController();
  final _notasController = TextEditingController();

  DateTime _fecha = DateTime.now();
  late final Set<String> _selectedItemIds = {
    ...?widget.initialSelectedItemIds,
  };

  /// Rutas de fotos de evidencia (factura/orden) adjuntas al registro (M-3).
  final List<String> _evidencias = [];
  bool _saving = false;
  bool _kmInitialized = false;

  @override
  void dispose() {
    _kilometrajeController.dispose();
    _costoController.dispose();
    _tallerController.dispose();
    _notasController.dispose();
    super.dispose();
  }

  // ─────────────────────────── Acciones ───────────────────────────

  Future<void> _selectFecha() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _fecha,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked != null && picked != _fecha) {
      setState(() => _fecha = picked);
    }
  }

  /// Adjunta fotos de factura/orden como evidencia del registro (M-3).
  /// Con evidencia, el registro sube a "Nivel 2 · Documentado" en el
  /// Pasaporte Digital (nivelVerificacion deriva de evidencia.isNotEmpty).
  Future<void> _agregarEvidencia() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickMultiImage(
        maxWidth: 1280,
        maxHeight: 960,
        imageQuality: 85,
      );
      if (picked.isEmpty) return;

      final appDir = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(appDir.path, 'evidencias'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      for (final foto in picked) {
        final ext =
            p.extension(foto.path).isEmpty ? '.jpg' : p.extension(foto.path);
        final fileName =
            'ev_${DateTime.now().millisecondsSinceEpoch}_${_evidencias.length}$ext';
        final saved = await File(foto.path).copy(p.join(dir.path, fileName));
        _evidencias.add(saved.path);
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo adjuntar la foto: $e')),
        );
      }
    }
  }

  Future<void> _quitarEvidencia(int index) async {
    final ruta = _evidencias[index];
    try {
      final f = File(ruta);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    setState(() => _evidencias.removeAt(index));
  }

  /// Sanity check del odómetro (M-16): si el km ingresado implica un ritmo
  /// imposible (> 800 km/día) desde la última lectura, pedir confirmación —
  /// es casi siempre un dedo equivocado (400200 en vez de 40200).
  Future<bool> _confirmarKmImplausible(int kilometraje) async {
    try {
      final lecturas = await ref
          .read(repositoryProvider)
          .getLecturasKilometraje(widget.vehiculoId);
      if (lecturas.isEmpty) return true;
      final ultima = lecturas.last;
      final dias = _fecha.difference(ultima.fecha).inDays;
      if (dias <= 0) return true;
      final deltaKm = kilometraje - ultima.kilometraje;
      if (deltaKm <= 0) return true; // registro histórico — plausible
      final ritmo = deltaKm / dias;
      if (ritmo <= 800) return true;

      if (!mounted) return false;
      final confirmo = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Kilometraje correcto?'),
          content: Text(
            'Ingresaste ${formatearKm(kilometraje)} km, pero eso implica un '
            'ritmo de ${ritmo.toStringAsFixed(0)} km/día desde tu última '
            'lectura (${formatearKm(ultima.kilometraje)} km). El tope de '
            'sanidad es 800 km/día.\n\n¿Es correcto?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Corregir'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Es correcto'),
            ),
          ],
        ),
      );
      return confirmo == true;
    } catch (_) {
      // Sin lecturas disponibles no hay forma de evaluar: dejar pasar.
      return true;
    }
  }

  Future<void> _guardar() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedItemIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona al menos un ítem realizado.'),
        ),
      );
      return;
    }

    final plan = ref.read(planProvider(widget.vehiculoId)).value;
    if (plan == null) return;

    final kilometraje =
        int.tryParse(_kilometrajeController.text.trim()) ?? 0;

    // M-16: confirmar antes de guardar si el km implica ritmo imposible.
    if (!await _confirmarKmImplausible(kilometraje)) return;
    if (!mounted) return;

    setState(() => _saving = true);

    final costo = parsearCop(_costoController.text);
    final taller = _tallerController.text.trim();
    final notas = _notasController.text.trim();

    final itemsRealizados = plan.items
        .where((i) => _selectedItemIds.contains(i.id))
        .map((i) => ItemRealizado(
              itemId: i.id,
              categoria: i.categoria,
              descripcion: i.descripcion,
              componenteAplica: i.componenteAplica,
            ))
        .toList();

    final registro = RegistroMantenimiento(
      id: VehiculoRepository.newId(),
      vehiculoId: widget.vehiculoId,
      fecha: _fecha,
      kilometraje: kilometraje,
      itemsRealizados: itemsRealizados,
      costo: costo,
      taller: taller.isEmpty ? null : taller,
      notas: notas.isEmpty ? null : notas,
      // M-3: evidencia adjunta → el registro sube a Nivel 2 del Pasaporte.
      evidencia: List.unmodifiable(_evidencias),
      updatedAt: DateTime.now(),
    );

    try {
      await ref.read(repositoryProvider).saveRegistro(registro);
    } catch (e) {
      // Sin esto el botón quedaba bloqueado en "guardando" para siempre.
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar: $e')),
      );
      return;
    }

    // Invalidar providers para refrescar los datos afectados.
    ref.invalidate(vehiculoProvider(widget.vehiculoId));
    ref.invalidate(allPlanesMapProvider);
    ref.invalidate(planProvider(widget.vehiculoId));
    ref.invalidate(registrosProvider(widget.vehiculoId));
    ref.invalidate(kmPorDiaProvider(widget.vehiculoId));
    ref.invalidate(analiticaVehiculoProvider(widget.vehiculoId));
    ref.invalidate(vehiculosProvider);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _evidencias.isNotEmpty
              ? 'Mantenimiento registrado · Nivel 2 (documentado)'
              : 'Mantenimiento registrado',
        ),
      ),
    );
    Navigator.of(context).pop();
  }

  // ─────────────────────────── Build ───────────────────────────

  /// Ítems vencidos primero, luego próximos y al final los al día, para que
  /// lo más probable de registrar quede arriba.
  List<ItemMantenimiento> _ordenarPorUrgencia(
    List<ItemMantenimiento> items,
    Vehiculo? vehiculo,
  ) {
    if (vehiculo == null) return items;
    final km = vehiculo.kilometrajeActual;
    return [...items]..sort((a, b) => a
        .estado(km, vehiculo.tipoUso)
        .index
        .compareTo(b.estado(km, vehiculo.tipoUso).index));
  }

  @override
  Widget build(BuildContext context) {
    final planAsync = ref.watch(planProvider(widget.vehiculoId));
    final vehiculoAsync = ref.watch(vehiculoProvider(widget.vehiculoId));

    // Inicializar el kilometraje por defecto con el km actual del vehículo.
    final vehiculo = vehiculoAsync.value;
    if (vehiculo != null && !_kmInitialized) {
      _kilometrajeController.text = vehiculo.kilometrajeActual.toString();
      _kmInitialized = true;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Registrar Mantenimiento')),
      body: planAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Error al cargar el plan: $error')),
        data: (plan) {
          if (plan == null) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No hay plan de mantenimiento. '
                  'Crea el vehículo primero para generar el plan.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
              ),
            );
          }
          if (plan.items.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'El plan no tiene ítems de mantenimiento.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
              ),
            );
          }
          return _buildForm(context, plan, vehiculo);
        },
      ),
    );
  }

  Widget _buildForm(
    BuildContext context,
    PlanMantenimiento plan,
    Vehiculo? vehiculo,
  ) {
    final kmActual = vehiculo?.kilometrajeActual ?? 0;

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ── Fecha ──
          InkWell(
            onTap: _selectFecha,
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Fecha',
                border: OutlineInputBorder(),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    formatearFecha(_fecha),
                    style: const TextStyle(fontSize: 16),
                  ),
                  const Icon(Icons.calendar_today),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ─── Kilometraje ───
          TextFormField(
            controller: _kilometrajeController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Kilometraje *',
              border: const OutlineInputBorder(),
              suffixText: 'km',
              helperText: (_kilometrajeController.text.isNotEmpty &&
                      (int.tryParse(_kilometrajeController.text) ?? 0) <
                          kmActual)
                  ? 'Servicio histórico anterior al odómetro actual ($kmActual km)'
                  : null,
            ),
            onChanged: (_) => setState(() {}),
            validator: (value) {
              final v = value?.trim() ?? '';
              if (v.isEmpty) return 'El kilometraje es obligatorio.';
              final km = int.tryParse(v);
              if (km == null) return 'Ingresa un número válido.';
              if (km < 0) return 'El kilometraje no puede ser negativo.';
              return null;
            },
          ),
          const SizedBox(height: 24),

          // ── Ítems del plan (más urgentes primero) ──
          Text(
            'Ítems realizados',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            _selectedItemIds.isEmpty
                ? 'Marca lo que se hizo en este servicio.'
                : '${_selectedItemIds.length} seleccionado(s)',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 8),
          ..._ordenarPorUrgencia(plan.items, vehiculo).map((item) {
            final selected = _selectedItemIds.contains(item.id);
            final estado = vehiculo == null
                ? null
                : item.estado(kmActual, vehiculo.tipoUso);
            return CheckboxListTile(
              value: selected,
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) {
                setState(() {
                  if (v == true) {
                    _selectedItemIds.add(item.id);
                  } else {
                    _selectedItemIds.remove(item.id);
                  }
                });
              },
              title: Text(item.descripcion),
              subtitle: Text(item.categoria.label),
              secondary: estado == null || estado == EstadoItem.ok
                  ? null
                  : EstadoPill(estado: estado, dense: true),
            );
          }),

          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 16),

          // ─── Costo (opcional) ───
          TextFormField(
            controller: _costoController,
            keyboardType: TextInputType.number,
            inputFormatters: [CopInputFormatter()],
            decoration: const InputDecoration(
              labelText: 'Costo COP (opcional)',
              hintText: 'ej. 85.000',
              border: OutlineInputBorder(),
              prefixText: r'$ ',
            ),
            validator: (v) {
              if (v != null && v.trim().isNotEmpty && parsearCop(v) == null) {
                return 'Ingresa un valor válido en COP';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),

          // ── Taller (opcional) ──
          TextFormField(
            controller: _tallerController,
            decoration: const InputDecoration(
              labelText: 'Taller (opcional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),

          // ── Notas (opcional) ──
          TextFormField(
            controller: _notasController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Notas (opcional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),

          // ── Evidencia (M-3): fotos de factura/orden ──
          Text(
            'Evidencia (opcional)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Fotos de la factura o orden: suben el registro a '
            '"Nivel 2 · Documentado" en el Pasaporte Digital.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 8),
          if (_evidencias.isNotEmpty) ...[
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _evidencias.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  return Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(
                          File(_evidencias[index]),
                          width: 96,
                          height: 96,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        child: GestureDetector(
                          onTap: () => _quitarEvidencia(index),
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.6),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            onPressed: _agregarEvidencia,
            icon: const Icon(Icons.photo_camera_outlined),
            label: const Text('Adjuntar fotos'),
          ),
          const SizedBox(height: 24),

          // ── Botón Guardar ──
          FilledButton(
            onPressed: _saving ? null : _guardar,
            child: _saving
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Guardar'),
          ),
        ],
      ),
    );
  }
}
