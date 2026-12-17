import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/cola.dart';
import '../data/push.dart';
import '../data/sesion.dart';
import '../models/perfil.dart';
import 'home_screen.dart';
import 'login_screen.dart';
import '../widgets/visual.dart';

/// Decide qué mostrar según la sesión y el perfil del usuario.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  final _auth = Supabase.instance.client.auth;
  String? _usuarioCargado;
  Future<Perfil?>? _perfil;

  Future<Perfil?> _cargarPerfil(String id) async {
    try {
      final fila = await Supabase.instance.client.from('perfiles').select().eq('id', id).maybeSingle();
      if (fila != null) await CacheLocal.guardar('perfil_$id', fila);
      return fila == null ? null : Perfil.desdeMapa(fila);
    } catch (e) {
      // Sin señal: se usa el último perfil conocido de este usuario
      if (!esErrorDeRed(e)) rethrow;
      final local = await CacheLocal.leer('perfil_$id');
      if (local == null) rethrow;
      return Perfil.desdeMapa(Map<String, dynamic>.from(local as Map));
    }
  }

  void _recargar() => setState(() => _usuarioCargado = null);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: _auth.onAuthStateChange,
      builder: (context, _) {
        final usuario = _auth.currentUser;
        if (usuario == null) {
          _usuarioCargado = null;
          return const LoginScreen();
        }
        if (_usuarioCargado != usuario.id) {
          _usuarioCargado = usuario.id;
          _perfil = _cargarPerfil(usuario.id);
        }
        return FutureBuilder<Perfil?>(
          future: _perfil,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const PantallaCarga();
            }
            if (snap.error is RolDesconocido) {
              return _Aviso(
                titulo: 'Actualiza la app',
                detalle: '${snap.error}\n\nInstala la versión más reciente (APK nuevo) o recarga la página '
                    'con Ctrl + F5 si estás en la computadora.',
                onReintentar: _recargar,
              );
            }
            if (snap.hasError) {
              return _Aviso(
                titulo: 'No se pudo cargar tu perfil',
                detalle: 'Revisa tu conexión a Internet.\n\n${snap.error}',
                onReintentar: _recargar,
              );
            }
            final perfil = snap.data;
            // Un usuario desactivado no puede leer ni su propio perfil (RLS).
            if (perfil == null || !perfil.activo) {
              return const _Aviso(
                titulo: 'Usuario no activado',
                detalle: 'Tu cuenta existe pero el administrador aún no la ha activado '
                    'ni asignado un rol. Pídele que lo haga e intenta de nuevo.',
              );
            }
            if (Sesion.perfil?.id != perfil.id) Push.registrar();
            Sesion.perfil = perfil;
            return HomeScreen(perfil: perfil);
          },
        );
      },
    );
  }
}

class _Aviso extends StatelessWidget {
  final String titulo;
  final String detalle;
  final VoidCallback? onReintentar;

  const _Aviso({required this.titulo, required this.detalle, this.onReintentar});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_person_outlined, size: 56),
                const SizedBox(height: 16),
                Text(titulo, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(detalle, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                if (onReintentar != null) ...[
                  FilledButton(onPressed: onReintentar, child: const Text('Reintentar')),
                  const SizedBox(height: 8),
                ],
                OutlinedButton(
                  onPressed: () async {
                    await Push.quitar();
                    await Supabase.instance.client.auth.signOut();
                  },
                  child: const Text('Cerrar sesión'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
