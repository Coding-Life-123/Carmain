import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Canales de notificación (M-1): separar lo crítico (vencido) de lo
/// informativo (próximo) para que el usuario pueda silenciar uno u otro.
enum CanalNotificacion {
  vencido('mantenimiento_vencido', 'Mantenimiento vencido',
      Importance.max, true),
  proximo('mantenimiento_proximo', 'Mantenimiento próximo',
      Importance.defaultImportance, false),
  odometro('odometro', 'Kilometraje', Importance.defaultImportance, false);

  const CanalNotificacion(
      this.androidId, this.titulo, this.importance, this.critico);

  final String androidId;
  final String titulo;
  final Importance importance;
  final bool critico;
}

/// Servicio de notificaciones locales del dispositivo (M-1).
///
/// Nunca lanza: si el plugin falla en un dispositivo concreto (o en tests,
/// donde no hay canales de plataforma), registra y degrada en silencio —
/// las notificaciones son una mejora, no una dependencia crítica de la app.
class NotificacionesService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _inicializado = false;

  bool get inicializado => _inicializado;

  /// Inicializa el plugin, la zona horaria local y pide permisos
  /// (Android 13+ / iOS). Idempotente.
  Future<void> inicializar() async {
    if (kIsWeb || _inicializado) return;
    try {
      tzdata.initializeTimeZones();
      try {
        final info = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(info.identifier));
      } catch (e) {
        // Sin zona horaria local: las programaciones quedan en UTC —
        // desfase de horas aceptable para recordatorios de días.
        debugPrint('[notificaciones] zona horaria no disponible: $e');
      }

      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      await _plugin.initialize(
        settings: const InitializationSettings(android: androidInit, iOS: iosInit),
      );

      // Canales Android (en iOS el "canal" es solo el id del thread).
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        for (final canal in CanalNotificacion.values) {
          await androidImpl.createNotificationChannel(
            AndroidNotificationChannel(
              canal.androidId,
              canal.titulo,
              importance: canal.importance,
            ),
          );
        }
        // Android 13+: permiso de notificaciones en runtime.
        await androidImpl.requestNotificationsPermission();
      }

      _inicializado = true;
    } catch (e) {
      debugPrint('[notificaciones] error inicializando: $e');
    }
  }

  /// Muestra una notificación inmediata.
  Future<void> mostrar({
    required int id,
    required String titulo,
    required String cuerpo,
    CanalNotificacion canal = CanalNotificacion.proximo,
  }) async {
    if (!_inicializado) return;
    try {
      await _plugin.show(
        id: id,
        title: titulo,
        body: cuerpo,
        notificationDetails: _detalles(canal),
      );
    } catch (e) {
      debugPrint('[notificaciones] error mostrando $id: $e');
    }
  }

  /// Programa una notificación futura (dispara incluso con la app cerrada).
  /// Re-programar con el mismo [id] reemplaza la anterior.
  Future<void> programar({
    required int id,
    required String titulo,
    required String cuerpo,
    required DateTime cuando,
    CanalNotificacion canal = CanalNotificacion.proximo,
  }) async {
    if (!_inicializado) return;
    try {
      await _plugin.zonedSchedule(
        id: id,
        title: titulo,
        body: cuerpo,
        scheduledDate: tz.TZDateTime.from(cuando, tz.local),
        notificationDetails: _detalles(canal),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    } catch (e) {
      debugPrint('[notificaciones] error programando $id: $e');
    }
  }

  Future<void> cancelar(int id) async {
    if (!_inicializado) return;
    try {
      await _plugin.cancel(id: id);
    } catch (_) {}
  }

  Future<void> cancelarTodas() async {
    if (!_inicializado) return;
    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }

  NotificationDetails _detalles(CanalNotificacion canal) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        canal.androidId,
        canal.titulo,
        importance: canal.importance,
        priority: canal.critico ? Priority.max : Priority.defaultPriority,
      ),
      iOS: DarwinNotificationDetails(
        threadIdentifier: canal.androidId,
      ),
    );
  }
}
