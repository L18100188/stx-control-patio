import 'dart:async';

import 'package:firebase_app_installations/firebase_app_installations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Notificaciones en el teléfono (Firebase Cloud Messaging).
///
/// Solo en Android y solo si la app se compiló con android/app/google-services.json.
/// Sin ese archivo, la app funciona igual pero sin notificaciones.
class Push {
  Push._();

  static bool _disponible = false;
  static bool _android = false;
  static String? _token;
  static String? _error;
  static StreamSubscription<String>? _renovacion;

  /// Pantalla a abrir cuando el usuario toca una notificación.
  static final abrir = ValueNotifier<Map<String, dynamic>?>(null);

  /// Para mostrar el aviso dentro de la app cuando llega con la app abierta
  /// (Android no lo muestra en la barra si la app está en pantalla).
  static final mensajes = GlobalKey<ScaffoldMessengerState>();

  static bool get disponible => _disponible;

  /// Es el APK de Android (aunque Firebase no haya arrancado).
  static bool get esAndroid => _android;
  static bool get tieneToken => _token != null;
  static String? get error => _error;

  static Future<void> iniciar() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _android = true;
    try {
      await Firebase.initializeApp();
      _disponible = true;
      FirebaseMessaging.onMessageOpenedApp.listen((m) => abrir.value = m.data);
      FirebaseMessaging.onMessage.listen(_enPantalla);
      final inicial = await FirebaseMessaging.instance.getInitialMessage();
      if (inicial != null) abrir.value = inicial.data;
    } catch (e) {
      _error = 'Firebase no arrancó: $e';
      debugPrint('Notificaciones desactivadas: $e');
    }
  }

  static void _enPantalla(RemoteMessage m) {
    final n = m.notification;
    if (n == null) return;
    mensajes.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        behavior: SnackBarBehavior.floating,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(n.title ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
            if ((n.body ?? '').isNotEmpty) Text(n.body!),
          ],
        ),
        action: m.data['pantalla'] == null || m.data['pantalla'] == 'inicio'
            ? null
            : SnackBarAction(label: 'Ver', onPressed: () => abrir.value = Map<String, dynamic>.from(m.data)),
      ));
  }

  /// Permiso de notificaciones del teléfono.
  static Future<String> permiso() async {
    if (!_disponible) return 'sin_firebase';
    try {
      final s = await FirebaseMessaging.instance.getNotificationSettings();
      return switch (s.authorizationStatus) {
        AuthorizationStatus.authorized || AuthorizationStatus.provisional => 'permitido',
        AuthorizationStatus.denied || AuthorizationStatus.deniedPermanently => 'denegado',
        AuthorizationStatus.notDetermined => 'sin_preguntar',
      };
    } catch (_) {
      return 'desconocido';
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
      if (_token == null) {
        _error = 'Firebase no entregó el identificador del teléfono';
      } else {
        await _guardar(_token!);
        _error = null;
      }
      // ignore: deprecated_member_use
      _renovacion ??= fm.onTokenRefresh.listen((t) {
        _token = t;
        _guardar(t);
      });
    } catch (e) {
      _error = 'No se pudo registrar el teléfono: $e\n${await _diagnostico()}';
      debugPrint(_error);
    }
  }

  /// Revisa el paso previo (Firebase Installations) para saber la causa real:
  /// el error de FCM solo dice "Registration failed".
  static Future<String> _diagnostico() async {
    final o = Firebase.app().options;
    final clave = o.apiKey.length > 10 ? '${o.apiKey.substring(0, 10)}…' : o.apiKey;
    final datos = 'Proyecto: ${o.projectId} · App: ${o.appId} · Llave: $clave';
    try {
      await FirebaseInstallations.instance.getId();
      await FirebaseInstallations.instance.getToken(true);
      return 'Paso 1 (Firebase Installations): correcto.\n$datos';
    } catch (e) {
      return 'Paso 1 (Firebase Installations) FALLÓ: $e\n$datos';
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
