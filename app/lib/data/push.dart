import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Notificaciones en el teléfono (Firebase Cloud Messaging).
///
/// Solo en Android y solo si la app se compiló con android/app/google-services.json.
/// Sin ese archivo, la app funciona igual pero sin notificaciones.
class Push {
  Push._();

  static bool _disponible = false;
  static String? _token;
  static StreamSubscription<String>? _renovacion;

  /// Pantalla a abrir cuando el usuario toca una notificación.
  static final abrir = ValueNotifier<Map<String, dynamic>?>(null);

  static bool get disponible => _disponible;

  static Future<void> iniciar() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Firebase.initializeApp();
      _disponible = true;
      FirebaseMessaging.onMessageOpenedApp.listen((m) => abrir.value = m.data);
      final inicial = await FirebaseMessaging.instance.getInitialMessage();
      if (inicial != null) abrir.value = inicial.data;
    } catch (e) {
      debugPrint('Notificaciones desactivadas: $e');
    }
  }

  /// Pide permiso y registra este teléfono para el usuario que inició sesión.
  static Future<void> registrar() async {
    if (!_disponible) return;
    try {
      final fm = FirebaseMessaging.instance;
      await fm.requestPermission();
      // Token clásico de FCM: es el que acepta la API HTTP v1 en el campo "token".
      // ignore: deprecated_member_use
      _token = await fm.getToken();
      if (_token != null) await _guardar(_token!);
      // ignore: deprecated_member_use
      _renovacion ??= fm.onTokenRefresh.listen((t) {
        _token = t;
        _guardar(t);
      });
    } catch (e) {
      debugPrint('No se pudo registrar el teléfono: $e');
    }
  }

  static Future<void> _guardar(String token) =>
      Supabase.instance.client.rpc('registrar_push', params: {'p_token': token, 'p_plataforma': 'android'});

  /// Al cerrar sesión: este teléfono deja de recibir avisos de ese usuario.
  static Future<void> quitar() async {
    final t = _token;
    if (!_disponible || t == null) return;
    try {
      await Supabase.instance.client.rpc('quitar_push', params: {'p_token': t});
    } catch (_) {}
  }
}
