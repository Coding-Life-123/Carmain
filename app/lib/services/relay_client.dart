import 'dart:async';
import 'dart:convert';

/// Cliente legado del relay WebSocket (desactivado en servidor por defecto; la
/// app usa el buzón store-and-forward por HTTPS). Se conserva el contrato de
/// mensajes sin depender de `dart:io` para mantener compatibilidad con Web.
class RelayClient {
  bool _isConnected = false;

  final _incomingController = StreamController<RelayMessage>.broadcast();
  Stream<RelayMessage> get incoming => _incomingController.stream;

  bool get isConnected => _isConnected;

  Future<void> connect(String relayUrl, {Map<String, String>? headers}) async {
    throw UnsupportedError(
      'El relay WebSocket está deshabilitado; usa los endpoints HTTPS de sesión.',
    );
  }

  void send(RelayMessage message) {
    throw StateError('Relay no conectado');
  }

  Future<void> disconnect() async {
    _isConnected = false;
  }

  void dispose() {
    disconnect();
    _incomingController.close();
  }
}

/// Mensaje que se rutea por el relay.
class RelayMessage {
  final String tipo; // snapshot | registro | revocacion | ack
  final String de; // device ID remitente
  final String para; // device ID destinatario
  final String sesionId;
  // Payload en claro (sin E2EE): confidencialidad = TLS del transporte.
  final List<int> payload;
  final int timestamp;

  RelayMessage({
    required this.tipo,
    required this.de,
    required this.para,
    required this.sesionId,
    required this.payload,
    required this.timestamp,
  });

  factory RelayMessage.fromJson(Map<String, dynamic> json) {
    return RelayMessage(
      tipo: json['tipo'] as String,
      de: json['de'] as String,
      para: json['para'] as String,
      sesionId: json['sesionId'] as String,
      payload: json['payload'] is String
          ? base64Decode(json['payload'] as String)
          : (json['payload'] as List).cast<int>(),
      timestamp: json['timestamp'] as int,
    );
  }

  Map<String, dynamic> toJson() => {
        'tipo': tipo,
        'de': de,
        'para': para,
        'sesionId': sesionId,
        'payload': base64Encode(payload),
        'timestamp': timestamp,
      };
}
