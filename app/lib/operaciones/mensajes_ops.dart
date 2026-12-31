import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../taller/datos_taller.dart' show Fila, fechaCorta;
import 'datos_ops.dart';

/// Mensajes listos para pegar en el grupo de WhatsApp o mandar por correo.
enum TipoMensaje {
  docsListos('Docs listos'),
  asignacion('Asignación'),
  estatus('Estatus al cliente');

  final String titulo;
  const TipoMensaje(this.titulo);
}

String _hora(Object? iso) {
  final d = DateTime.tryParse(texto(iso))?.toLocal();
  return d == null ? '' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _caja(Fila m) => m['carga'] == 'trompo' ? 'TROMPO' : 'CAJA ${texto(m['caja'])}${m['carga'] == 'vacia' ? ' (VACÍA)' : ''}';

/// "   Llevar: 2 bandas, 1 gatas" (con salto de línea) o vacío.
String _amarre(Fila m) => textoAmarre(m['amarre']).isEmpty ? '' : '   Llevar: ${textoAmarre(m['amarre'])}\n';

String _operadores(Fila m) => [m['operador'], m['operador2']].whereType<String>().join(' / ');

String _renglon(TipoMensaje t, Fila m) {
  final ref = m['guia'] == null ? '' : ' · REF ${m['guia']}';
  final sentido = m['sentido'] == null ? '' : ' ${texto(m['sentido']).toUpperCase()}';
  switch (t) {
    case TipoMensaje.docsListos:
      return '✅ ${_caja(m)}$ref\n'
          '   Tracto ${texto(m['unidad']).isEmpty ? 'por asignar' : m['unidad']} · ${_operadores(m).isEmpty ? 'sin operador' : _operadores(m)}\n'
          '${_amarre(m)}'
          '   Documentos listos, pasar a oficina por ellos';
    case TipoMensaje.asignacion:
      return '🚛 ${m['folio']} ${tiposMovimiento[m['tipo']] ?? ''}$sentido\n'
          '   ${_caja(m)}$ref${m['linea'] != null ? ' · ${m['linea']}' : ''}\n'
          '${rutaTexto(m).isEmpty ? '' : '   ${rutaTexto(m)}\n'}'
          '   Tracto ${texto(m['unidad']).isEmpty ? 'por asignar' : m['unidad']} · ${_operadores(m).isEmpty ? 'sin operador' : _operadores(m)}'
          '${m['hora_cita'] != null ? '\n   Cita ${texto(m['hora_cita']).substring(0, 5)}' : ''}'
          '${_amarre(m).isEmpty ? '' : '\n${_amarre(m).trimRight()}'}';
    case TipoMensaje.estatus:
      final op = m['estado_op'];
      final cuando = switch (op) {
        'en_camino' => _hora(m['hora_salida']),
        'cruzando' => _hora(m['hora_aduana_us'] ?? m['hora_aduana_mx']),
        'entregado' => _hora(m['hora_llegada']),
        _ => '',
      };
      return '📍 ${_caja(m)}$ref\n'
          '   ${estadosOp[op] ?? op}${cuando.isEmpty ? '' : ' $cuando'}'
          '${m['estado_docs'] != null && op != 'entregado' ? ' · Docs: ${estadosDocs[m['estado_docs']]}' : ''}'
          '${rutaTexto(m).isEmpty ? '' : '\n   ${rutaTexto(m)}'}'
          '${_ultimo(m)}';
  }
}

/// Última actualización del operador (seguimiento), si la hay y el viaje sigue abierto.
String _ultimo(Fila m) {
  final u = m['ultimo_seguimiento'];
  if (u is! Map || m['estado_op'] == 'entregado') return '';
  final t = tiposSeguimiento[u['tipo']]?.$1 ?? texto(u['tipo']);
  return '\n   Última actualización ${_hora(u['en'])}: $t${u['nota'] != null ? ' · ${u['nota']}' : ''}';
}

/// Texto completo del mensaje para uno o varios movimientos.
String armarMensaje(TipoMensaje t, List<Fila> movs) {
  final fecha = movs.isEmpty ? '' : fechaCorta(texto(movs.first['fecha']));
  final titulo = switch (t) {
    TipoMensaje.docsListos => '*STX · Documentos listos $fecha*',
    TipoMensaje.asignacion => '*STX · Asignaciones $fecha*',
    TipoMensaje.estatus => '*STX · Estatus $fecha*',
  };
  return [titulo, '', ...movs.map((m) => _renglon(t, m))].join('\n');
}

/// Hoja para elegir el mensaje, verlo, copiarlo o mandarlo por correo.
Future<void> mostrarMensajes(BuildContext context, List<Fila> movs, {TipoMensaje inicial = TipoMensaje.asignacion}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _HojaMensaje(movs: movs, inicial: inicial),
    );

class _HojaMensaje extends StatefulWidget {
  final List<Fila> movs;
  final TipoMensaje inicial;
  const _HojaMensaje({required this.movs, required this.inicial});

  @override
  State<_HojaMensaje> createState() => _HojaMensajeState();
}

class _HojaMensajeState extends State<_HojaMensaje> {
  late TipoMensaje _tipo = widget.inicial;

  @override
  Widget build(BuildContext context) {
    final texto = armarMensaje(_tipo, widget.movs);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Mensaje', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        SegmentedButton<TipoMensaje>(
          segments: [for (final t in TipoMensaje.values) ButtonSegment(value: t, label: Text(t.titulo))],
          selected: {_tipo},
          onSelectionChanged: (s) => setState(() => _tipo = s.first),
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.45),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SingleChildScrollView(child: SelectableText(texto)),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () async {
                final asunto = texto.split('\n').first.replaceAll('*', '');
                await launchUrl(Uri(scheme: 'mailto', queryParameters: {'subject': asunto, 'body': texto.replaceAll('*', '')}));
              },
              icon: const Icon(Icons.mail_outline),
              label: const Text('Correo'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: texto));
                if (context.mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Copiado: pégalo en el grupo de WhatsApp')));
                }
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copiar'),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// Texto suelto para copiar (p. ej. unidades disponibles para TSI en Teams).
Future<void> mostrarTextoCopiable(BuildContext context, String titulo, String texto, {String copiado = 'Copiado'}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(titulo, style: Theme.of(ctx).textTheme.titleMedium),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.5),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SingleChildScrollView(child: SelectableText(texto)),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: texto));
              if (ctx.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(copiado)));
              }
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copiar'),
          ),
        ]),
      ),
    );
