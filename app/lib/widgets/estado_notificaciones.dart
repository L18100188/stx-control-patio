import 'package:flutter/material.dart';

import '../data/push.dart';
import '../data/repositorio.dart';
import '../util.dart';

/// Revisión paso a paso de las notificaciones de este teléfono, con botón de prueba.
Future<void> mostrarEstadoNotificaciones(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _EstadoNotificaciones(),
    );

class _EstadoNotificaciones extends StatefulWidget {
  const _EstadoNotificaciones();

  @override
  State<_EstadoNotificaciones> createState() => _EstadoNotificacionesState();
}

class _EstadoNotificacionesState extends State<_EstadoNotificaciones> {
  late Future<(String, Map<String, dynamic>)> _datos = _cargar();
  bool _ocupado = false;
  String? _aviso;

  Future<(String, Map<String, dynamic>)> _cargar() async {
    final permiso = await Push.permiso();
    final servidor = await Repositorio().estadoPush();
    return (permiso, servidor);
  }

  void _recargar() {
    setState(() {
      _datos = _cargar();
    });
  }

  Future<void> _registrar() async {
    setState(() => _ocupado = true);
    await Push.registrar();
    if (!mounted) return;
    setState(() {
      _ocupado = false;
      _aviso = Push.error ?? 'Teléfono registrado.';
    });
    _recargar();
  }

  Future<void> _probar() async {
    setState(() => _ocupado = true);
    try {
      await Repositorio().probarPush();
      _aviso = 'Prueba enviada. Sal de la app (botón de inicio): debe llegar en unos segundos. '
          'Si la app está abierta aparece abajo en la pantalla.';
    } catch (e) {
      _aviso = mensajeDeError(e);
    }
    if (!mounted) return;
    setState(() => _ocupado = false);
    // Esperar a que el servidor procese para mostrar el resultado
    await Future<void>.delayed(const Duration(seconds: 6));
    if (mounted) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: FutureBuilder(
          future: _datos,
          builder: (context, snap) {
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.all(16),
                child: Text(mensajeDeError(snap.error!)),
              );
            }
            if (!snap.hasData) {
              return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
            }
            final (permiso, srv) = snap.data!;
            final telefonos = (srv['telefonos'] as num?)?.toInt() ?? 0;
            final activo = srv['activo'] != false;
            final servidorListo = srv['servidor_listo'] == true;
            final ultimos = ((srv['ultimos'] as List?) ?? const []).cast<Map>();
            final ultimo = ultimos.isEmpty ? null : ultimos.first;
            final errorUltimo = ultimo?['ultimo_error'] as String?;
            final enviadoUltimo = ultimo?['enviado_en'] != null;

            final pasos = <(bool?, String, String)>[
              (
                Push.disponible,
                'App con Firebase',
                Push.disponible
                    ? 'Correcto.'
                    : 'Este APK se compiló sin google-services.json (o Firebase falló). '
                        'Hay que ponerlo en app/android/app/ y volver a compilar.${Push.error != null ? '\n${Push.error}' : ''}',
              ),
              (
                permiso == 'permitido',
                'Permiso del teléfono',
                switch (permiso) {
                  'permitido' => 'Permitido.',
                  'denegado' => 'Bloqueado. Ajustes del teléfono → Apps → STX Patio → Notificaciones → activar.',
                  'sin_preguntar' => 'Aún no se ha pedido: toca "Registrar este teléfono".',
                  _ => 'No se pudo revisar.',
                },
              ),
              (
                telefonos > 0,
                'Teléfono registrado en el servidor',
                telefonos > 0
                    ? 'Correcto ($telefonos teléfono${telefonos == 1 ? '' : 's'} con tu usuario).'
                    : 'No está registrado. Toca "Registrar este teléfono".',
              ),
              (
                activo && servidorListo,
                'Servidor de avisos',
                !activo
                    ? 'Las notificaciones están apagadas en la configuración.'
                    : servidorListo
                        ? 'Correcto.'
                        : 'La tarea programada aún no corre (cron "stx-correos"). Revisa la migración 19.',
              ),
              (
                ultimo == null ? null : (enviadoUltimo && errorUltimo == null),
                'Último aviso',
                ultimo == null
                    ? 'Todavía no hay avisos. Usa "Enviar prueba".'
                    : '${ultimo['titulo']} · ${fechaHora(DateTime.parse(ultimo['creado_en'] as String))}\n'
                        '${errorUltimo != null ? 'Error: $errorUltimo' : enviadoUltimo ? 'Enviado a Firebase.' : 'En espera de envío (intentos: ${ultimo['intentos']}).'}',
              ),
            ];

            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Notificaciones', style: tema.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  for (final (ok, titulo, detalle) in pasos)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        ok == null ? Icons.radio_button_unchecked : ok ? Icons.check_circle : Icons.error,
                        color: ok == null ? tema.colorScheme.outline : ok ? Colors.green : tema.colorScheme.error,
                      ),
                      title: Text(titulo),
                      subtitle: Text(detalle),
                    ),
                  if (_aviso != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(_aviso!, style: TextStyle(color: tema.colorScheme.primary)),
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      IconButton(tooltip: 'Actualizar', onPressed: _ocupado ? null : _recargar, icon: const Icon(Icons.refresh)),
                      OutlinedButton.icon(
                        onPressed: _ocupado || !Push.disponible ? null : _registrar,
                        icon: const Icon(Icons.phone_android),
                        label: const Text('Registrar este teléfono'),
                      ),
                      FilledButton.icon(
                        onPressed: _ocupado || telefonos == 0 ? null : _probar,
                        icon: const Icon(Icons.send),
                        label: const Text('Enviar prueba'),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
