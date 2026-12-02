import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

/// Resultado del procesamiento de una compra de tienda.
enum ResultadoCompra { verificada, pendiente, error }

/// Servicio de compras de tienda (Google Play Billing en Android, Apple
/// In-App Purchase en iOS) — la pasarela obligatoria de las tiendas para
/// productos digitales consumidos en la app.
///
/// Regla de arquitectura: la compra la confirma la TIENDA, pero el plan lo
/// activa NUESTRO SERVIDOR tras verificar la compra contra la API/firma
/// de la tienda. El cliente jamás otorga entitlements por su cuenta.
class ComprasTiendaService {
  ComprasTiendaService({
    required Future<bool> Function(PurchaseDetails compra) onVerificar,
  }) : _onVerificar = onVerificar {
    _sub = _iap.purchaseStream.listen(_procesarCompras);
  }

  final InAppPurchase _iap = InAppPurchase.instance;
  final Future<bool> Function(PurchaseDetails compra) _onVerificar;

  late final StreamSubscription<List<PurchaseDetails>> _sub;
  final _resultados = StreamController<ResultadoCompra>.broadcast();

  /// Resultados de compras procesadas (éxito verificado, pendiente, error).
  Stream<ResultadoCompra> get resultados => _resultados.stream;

  /// Indica si la tienda tiene facturación disponible en este dispositivo.
  Future<bool> disponible() => _iap.isAvailable();

  /// Consulta los detalles de producto (precio localizado por la tienda —
  /// nunca hardcodear montos en builds de tienda).
  Future<ProductDetails?> producto(String productoId) async {
    final respuesta = await _iap.queryProductDetails({productoId});
    if (respuesta.error != null) {
      debugPrint('[compras] error consultando $productoId: '
          '${respuesta.error!.message}');
      return null;
    }
    return respuesta.productDetails.firstOrNull;
  }

  /// Inicia la compra. [cuentaID] viaja como applicationUserName:
  /// en Android llega al servidor como obfuscatedExternalAccountId y en
  /// iOS (StoreKit 2) como appAccountToken — es el enlace compra↔cuenta.
  Future<bool> comprar(ProductDetails producto, String cuentaID) async {
    final param = PurchaseParam(
      productDetails: producto,
      applicationUserName: cuentaID,
    );
    return _iap.buyNonConsumable(purchaseParam: param);
  }

  /// Restaurar compras (obligatorio en iOS para aprobación en la tienda).
  Future<void> restaurar() => _iap.restorePurchases();

  /// Procesa el stream de compras de la tienda: verificar con el
  /// servidor ANTES de completar — una compra completada sin verificación
  /// no puede reprocesarse después.
  Future<void> _procesarCompras(List<PurchaseDetails> compras) async {
    for (final compra in compras) {
      switch (compra.status) {
        case PurchaseStatus.purchased:
          final ok = await _onVerificar(compra);
          if (ok) {
            await _completar(compra);
            _resultados.add(ResultadoCompra.verificada);
          } else {
            _resultados.add(ResultadoCompra.error);
          }
        case PurchaseStatus.pending:
          // PSE/efecty: el pago puede tardar — la tienda notificará solo.
          _resultados.add(ResultadoCompra.pendiente);
        case PurchaseStatus.error:
          debugPrint('[compras] error de tienda: ${compra.error?.message}');
          _resultados.add(ResultadoCompra.error);
        case PurchaseStatus.canceled:
          debugPrint('[compras] compra cancelada por el usuario');
        case PurchaseStatus.restored:
          // Restauración: verificar igual que una compra nueva.
          final ok = await _onVerificar(compra);
          if (ok) {
            await _completar(compra);
            _resultados.add(ResultadoCompra.verificada);
          }
      }
    }
  }

  Future<void> _completar(PurchaseDetails compra) async {
    try {
      if (compra.pendingCompletePurchase) {
        await _iap.completePurchase(compra);
      }
    } catch (e) {
      // No fatal: la tienda reintenta la entrega, y el servidor ya activó.
      debugPrint('[compras] error completando compra: $e');
    }
  }

  void dispose() {
    _sub.cancel();
    _resultados.close();
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
