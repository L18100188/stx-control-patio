import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';

import '../data/repositorio.dart';
import '../util.dart';

/// Línea de tiempo de todo lo que le ha pasado a una caja o tractocamión.
class HistorialScreen extends StatefulWidget {
  final String numero;
  const HistorialScreen({super.key, required this.numero});

  @override
  State<HistorialScreen> createState() => _HistorialScreenState();
}

class _HistorialScreenState extends State<HistorialScreen> {
  late final Future<List<Map<String, dynamic>>> _datos = Repositorio().historial(widget.numero);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Historial · ${widget.numero}')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _datos,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(mensajeDeError(snap.error!))));
          }
          final eventos = snap.data!;
          if (eventos.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('No hay registros de "${widget.numero}".\nRevisa que el número esté bien escrito.',
                    textAlign: TextAlign.center),
              ),
            );
          }
          final entradas = eventos.where((e) => e['tipo_movimiento'] == 'entrada' && e['estado'] == 'confirmado').length;
          final anomalias = eventos.fold<int>(0, (a, e) => a + ((e['anomalias'] as num?)?.toInt() ?? 0));
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _Dato('Registros', '${eventos.length}'),
                          _Dato('Entradas', '$entradas'),
                          _Dato('Anomalías', '$anomalias'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final (i, e) in eventos.indexed)
                    _Evento(e: e, ultimo: i == eventos.length - 1)
                        .animate()
                        .fadeIn(delay: (40 * i.clamp(0, 15)).ms, duration: 300.ms)
                        .slideX(begin: 0.05),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Dato extends StatelessWidget {
  final String etiqueta;
  final String valor;
  const _Dato(this.etiqueta, this.valor);

  @override
  Widget build(BuildContext context) => Column(children: [
        Text(valor, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        Text(etiqueta, style: Theme.of(context).textTheme.bodySmall),
      ]);
}

class _Evento extends StatelessWidget {
  final Map<String, dynamic> e;
  final bool ultimo;
  const _Evento({required this.e, required this.ultimo});

  (String, IconData, Color) get _tipo {
    final estado = e['estado'] as String?;
    if (estado == 'rechazado') return ('Rechazado', Icons.do_not_disturb_on_outlined, Colors.red);
    if (estado == 'descartado') return ('Descartado', Icons.block, Colors.grey);
    return switch (e['tipo_movimiento']) {
      'entrada' => ('Entrada', Icons.login_rounded, const Color(0xFF2E7D32)),
      'salida' => ('Salida', Icons.logout_rounded, const Color(0xFFEF6C00)),
      'cambio_ubicacion' => (
          e['ubicacion_destino'] == 'taller' ? 'Enviada a taller' : 'Regresó al patio',
          Icons.build_outlined,
          Colors.purple
        ),
      _ => (
          switch (e['situacion_nueva']) {
            'retenida' => 'Retenida',
            'disponible' => 'Liberada',
            _ => 'Actualización de datos',
          },
          Icons.edit_note,
          Colors.blueGrey
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final (titulo, icono, color) = _tipo;
    final fecha = DateTime.parse(e['fecha'] as String);
    final anom = (e['anomalias'] as num?)?.toInt() ?? 0;
    final detalles = <(String, String)>[
      if (e['condicion'] != null) ('Condición', e['condicion'] == 'cargada' ? 'Cargada' : 'Vacía'),
      if (e['cliente'] != null) ('Cliente', e['cliente'] as String),
      if (e['empresa'] != null) ('Empresa', e['empresa'] as String),
      if (e['operador'] != null) ('Operador', e['operador'] as String),
      if (e['sellos'] != null) ('Sellos', e['sellos'] as String),
      if (e['folio_intercambio'] != null) ('Intercambio', 'Folio ${e['folio_intercambio']}'),
      if (e['registro'] != null) ('Registró', e['registro'] as String),
      if (e['observaciones'] != null) ('Observaciones', e['observaciones'] as String),
      if (e['motivo_conflicto'] != null) ('Conflicto', e['motivo_conflicto'] as String),
    ];

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Línea de tiempo
          SizedBox(
            width: 40,
            child: Column(children: [
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: Icon(icono, size: 16, color: Colors.white),
              ),
              if (!ultimo)
                Expanded(child: Container(width: 2, color: tema.colorScheme.outlineVariant)),
            ]),
          ),
          Expanded(
            child: Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Text(
                          '$titulo${e['tipo_operacion'] == 'trompo' ? ' · trompo' : ''}',
                          style: tema.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold, color: color),
                        ),
                      ),
                      Text(fechaHora(fecha), style: tema.textTheme.bodySmall),
                    ]),
                    if (e['estado'] == 'pendiente_autorizacion')
                      const Text('Pendiente de autorización', style: TextStyle(color: Colors.orange, fontWeight: FontWeight.w600)),
                    if (e['estado'] == 'conflicto')
                      const Text('En conflicto', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    for (final (k, v) in detalles)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          SizedBox(width: 100, child: Text(k, style: tema.textTheme.bodySmall)),
                          Expanded(child: Text(v, style: tema.textTheme.bodyMedium)),
                        ]),
                      ),
                    if (anom > 0)
                      Container(
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.orange.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('⚠ $anom anomalía(s): ${e['detalle_anomalias'] ?? ''}'),
                          if (e['decision'] != null)
                            Text(
                              '${e['decision'] == 'autorizado' ? 'Autorizó' : 'Rechazó'} ${e['decidio'] ?? ''}: ${e['motivo'] ?? ''}',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: e['decision'] == 'autorizado' ? Colors.green.shade700 : Colors.red),
                            ),
                        ]),
                      )
                    else if (e['tipo_movimiento'] == 'entrada' || e['tipo_movimiento'] == 'salida')
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('Sin anomalías', style: TextStyle(color: Colors.green.shade700)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
