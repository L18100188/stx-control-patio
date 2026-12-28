import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flutter_animate/flutter_animate.dart';

import '../config.dart';
import '../theme.dart';
import '../widgets/visual.dart';
import 'reporte_falla_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _correo = TextEditingController();
  final _contrasena = TextEditingController();
  bool _cargando = false;
  bool _ocultar = true;
  String? _error;

  @override
  void dispose() {
    _correo.dispose();
    _contrasena.dispose();
    super.dispose();
  }

  Future<void> _entrar() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.signInWithPassword(
        email: Config.correoDeUsuario(_correo.text),
        password: _contrasena.text,
      );
      // AuthGate detecta la sesión y cambia de pantalla.
    } on AuthException catch (e) {
      setState(() => _error = _traducir(e.message));
    } catch (_) {
      setState(
        () => _error = 'No hay conexión con el servidor. Revisa tu Internet.',
      );
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  String _traducir(String mensaje) {
    final m = mensaje.toLowerCase();
    if (m.contains('invalid login')) return 'Usuario o contraseña incorrectos.';
    if (m.contains('email not confirmed')) {
      return 'El correo no ha sido confirmado.';
    }
    if (m.contains('rate limit') || m.contains('too many')) {
      return 'Demasiados intentos. Espera un momento.';
    }
    return mensaje;
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: ColoresStx.degradado),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child:
                  ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Card(
                          elevation: 12,
                          shadowColor: Colors.black45,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
                            child: Form(
                              key: _form,
                              child: AutofillGroup(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    const Center(child: LogoStx(alto: 64))
                                        .animate()
                                        .fadeIn(duration: 500.ms)
                                        .scale(
                                          begin: const Offset(0.85, 0.85),
                                          curve: Curves.easeOutBack,
                                        ),
                                    const SizedBox(height: 14),
                                    Text(
                                      'Control de Patio',
                                      textAlign: TextAlign.center,
                                      style: tema.textTheme.titleLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ).animate().fadeIn(delay: 200.ms),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Inicia sesión para continuar',
                                      textAlign: TextAlign.center,
                                      style: tema.textTheme.bodySmall,
                                    ),
                                    const SizedBox(height: 28),
                                    TextFormField(
                                      controller: _correo,
                                      decoration: const InputDecoration(
                                        labelText: 'Usuario o correo',
                                        prefixIcon: Icon(Icons.person_outline),
                                      ),
                                      keyboardType: TextInputType.emailAddress,
                                      autocorrect: false,
                                      autofillHints: const [
                                        AutofillHints.username,
                                      ],
                                      textInputAction: TextInputAction.next,
                                      validator: (v) =>
                                          (v == null || v.trim().length < 3)
                                          ? 'Escribe tu usuario'
                                          : null,
                                    ),
                                    const SizedBox(height: 16),
                                    TextFormField(
                                      controller: _contrasena,
                                      obscureText: _ocultar,
                                      decoration: InputDecoration(
                                        labelText: 'Contraseña',
                                        prefixIcon: const Icon(
                                          Icons.lock_outline,
                                        ),
                                        suffixIcon: IconButton(
                                          icon: Icon(
                                            _ocultar
                                                ? Icons.visibility
                                                : Icons.visibility_off,
                                          ),
                                          onPressed: () => setState(
                                            () => _ocultar = !_ocultar,
                                          ),
                                        ),
                                      ),
                                      autofillHints: const [
                                        AutofillHints.password,
                                      ],
                                      textInputAction: TextInputAction.done,
                                      onFieldSubmitted: (_) => _entrar(),
                                      validator: (v) => (v == null || v.isEmpty)
                                          ? 'Escribe tu contraseña'
                                          : null,
                                    ),
                                    if (_error != null) ...[
                                      const SizedBox(height: 16),
                                      Text(
                                        _error!,
                                        style: TextStyle(
                                          color: tema.colorScheme.error,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 24),
                                    FilledButton(
                                      onPressed: _cargando ? null : _entrar,
                                      child: _cargando
                                          ? const SizedBox(
                                              width: 22,
                                              height: 22,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Text('Entrar'),
                                    ),
                                    const SizedBox(height: 20),
                                    const Divider(),
                                    const SizedBox(height: 8),
                                    OutlinedButton.icon(
                                      onPressed: () => Navigator.of(context).push(
                                        MaterialPageRoute<void>(builder: (_) => const ReporteFallaScreen()),
                                      ),
                                      icon: const Icon(Icons.build_circle_outlined),
                                      label: const Text('¿Eres operador? Reportar una falla'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                      .animate()
                      .fadeIn(duration: 400.ms)
                      .slideY(begin: 0.08, curve: Curves.easeOutCubic),
            ),
          ),
        ),
      ),
    );
  }
}
