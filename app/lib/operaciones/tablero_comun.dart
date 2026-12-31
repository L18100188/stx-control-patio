import 'package:flutter/material.dart';

import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import '../util.dart';
import 'datos_ops.dart';

/// Piezas compartidas por el tablero de cruces, el nacional y "Mi tablero de servicio":
/// etapas, contadores grandes, tarjeta del movimiento y vista en columnas (PC).

/// Etapa del movimiento en el flujo: Por asignar → Docs → Listos → En ruta → Entregado.
enum Etapa {
  porAsignar('Por asignar', Color(0xFFEF6C00), Icons.assignment_late_outlined),
  docs('Docs pendientes', Color(0xFF6A1B9A), Icons.description_outlined),
  listos('Listos para salir', Color(0xFF00897B), Icons.check_circle_outline),
  enRuta('En ruta', Color(0xFF1565C0), Icons.local_shipping_outlined),
  entregado('Entregado', Color(0xFF2E7D32), Icons.flag_outlined),
  cancelado('Cancelado', Color(0xFF757575), Icons.block);

  final String titulo;
  final Color color;
  final IconData icono;
  const Etapa(this.titulo, this.color, this.icono);
}

const docsListos = {'paper_ready', 'ready', 'crossing', 'closed'};

Etapa etapaDe(Fila m) {
  final op = m['estado_op'];
  if (op == 'cancelado') return Etapa.cancelado;
  if (op == 'entregado') return Etapa.entregado;
  if (const {'en_camino', 'en_aduana', 'cruzando'}.contains(op)) return Etapa.enRuta;
  if (op == 'pendiente') return Etapa.porAsignar;
  final docs = m['estado_docs'];
  if (docs != null && !docsListos.contains(docs)) return Etapa.docs;
  return Etapa.listos;
}

/// Rojo en aduana, imprevisto o cita vencida / en riesgo (y sigue abierto).
bool pideAtencion(Fila m) =>
    m['estado_op'] != 'entregado' && m['estado_op'] != 'cancelado' && motivoAtencion(m).isNotEmpty;

/// Color de la tarjeta: rojo si pide atención, si no el de su etapa.
Color colorTarjeta(Fila m) => pideAtencion(m) ? const Color(0xFFC62828) : etapaDe(m).color;

/// Un contador grande y tocable del resumen.
class Contador {
  final String titulo;
  final int valor;
  final Color color;
  final IconData icono;
  final bool elegido;
  final VoidCallback? alTocar;
  const Contador(this.titulo, this.valor, this.color, this.icono, {this.elegido = false, this.alTocar});
}

class ResumenTablero extends StatelessWidget {
  final List<Contador> contadores;
  const ResumenTablero({super.key, required this.contadores});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      // En teléfono caben 2 o 3 por renglón; en PC todos en uno.
      final porRenglon = c.maxWidth >= 900 ? contadores.length : (c.maxWidth >= 520 ? 3 : 2);
      final ancho = (c.maxWidth - 8 * (porRenglon - 1)) / porRenglon;
      return Wrap(spacing: 8, runSpacing: 8, children: [
        for (final k in contadores)
          SizedBox(
            width: ancho,
            child: Material(
              color: k.elegido ? k.color.withValues(alpha: 0.16) : k.color.withValues(alpha: 0.06),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: k.color.withValues(alpha: k.elegido ? 0.9 : 0.3), width: k.elegido ? 2 : 1),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: k.alTocar,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Row(children: [
                    Icon(k.icono, color: k.color, size: 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${k.valor}', style: TextStyle(fontSize: 26, height: 1.1, fontWeight: FontWeight.w800, color: k.color)),
                        Text(k.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

/// Tarjeta del movimiento: barra de color por etapa, caja grande, ruta con íconos,
/// tracto y operador, y lo que falta en rojo.
/// Etiquetas de 3.8.0: caja que se espera ("avisarme cuando llegue") y revisión de documentos de salida.
List<Widget> etiquetasLlegada(Fila m) {
  final abierto = m['estado_op'] == 'pendiente' || m['estado_op'] == 'asignado';
  if (!abierto) return const [];
  final llego = DateTime.tryParse(texto(m['caja_llego_en']))?.toLocal();
  final rev = m['revision_salida'] as String?;
  return [
    if (m['avisar_caja'] == true)
      llego != null
          ? Etiqueta('Caja llegó ${dosDigitos(llego.hour)}:${dosDigitos(llego.minute)}', const Color(0xFF2E7D32),
              icono: Icons.inventory_2_outlined)
          : const Etiqueta('Caja aún no llega', Color(0xFFEF6C00), icono: Icons.hourglass_top),
    if (m['revision_requerida'] == true && m['estado_op'] == 'asignado')
      switch (rev) {
        'ok' => const Etiqueta('Docs revisados', Color(0xFF2E7D32), icono: Icons.fact_check_outlined),
        'autorizada' => const Etiqueta('Salida autorizada', Color(0xFF2E7D32), icono: Icons.verified_user_outlined),
        'detenida' => const Etiqueta('Salida detenida', Color(0xFFC62828), icono: Icons.block),
        _ => (m['docs_salida'] as num? ?? 0) == 0
            ? const Etiqueta('Sube fotos de documentos', Color(0xFFC62828), icono: Icons.no_photography_outlined)
            : const Etiqueta('Caseta revisa docs', Color(0xFFEF6C00), icono: Icons.fact_check_outlined),
      },
  ];
}

class TarjetaOps extends StatelessWidget {
  final Fila m;
  final VoidCallback alTocar;
  final VoidCallback? alAvanzar; // ⏭ siguiente estatus de documentos
  final Widget? etiqueta; // arriba a la derecha (p. ej. semáforo de servicio)
  final List<Widget> extra; // etiquetas adicionales
  final bool compacta; // en la vista de columnas
  const TarjetaOps(
      {super.key, required this.m, required this.alTocar, this.alAvanzar, this.etiqueta, this.extra = const [], this.compacta = false});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final tipo = m['tipo'] as String?;
    final docs = m['estado_docs'] as String?;
    final etapa = etapaDe(m);
    final color = colorTarjeta(m);
    final abierto = docs != null && docs != 'closed' && m['estado_op'] != 'cancelado';
    final desde = DateTime.tryParse(texto(m['docs_desde']));
    final falta = m['estado_op'] == 'cancelado' || m['estado_op'] == 'entregado' ? const <String>[] : faltantesDe(m);
    final caja = texto(m['caja']);
    final titulo = tipo == 'trompo' ? 'Trompo' : (caja.isEmpty ? 'Sin caja' : caja);
    final seg = m['ultimo_seguimiento'] is Map ? m['ultimo_seguimiento'] as Map : null;
    final motivo = pideAtencion(m) ? motivoAtencion(m) : '';
    final amarre = textoAmarre(m['amarre']);
    const rojo = Color(0xFFC62828);
    final gris = tema.colorScheme.outline;
    final estado = etapa == Etapa.docs && docs != null
        ? Etiqueta('${estadosDocs[docs]}${desde != null && abierto ? ' · ${duracionDesde(desde)}' : ''}', colorDocs(docs),
            icono: Icons.description_outlined)
        : Etiqueta(estadosOp[m['estado_op']] ?? texto(m['estado_op']), etapa.color);

    Widget dato(IconData i, String t, {Color? c, bool negrita = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(i, size: 15, color: c ?? gris),
          const SizedBox(width: 4),
          Flexible(
            child: Text(t,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: c, fontWeight: negrita ? FontWeight.w600 : null)),
          ),
        ]);

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: alTocar,
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: color, width: 6))),
          padding: EdgeInsets.fromLTRB(12, compacta ? 8 : 10, 4, compacta ? 8 : 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  Icon(iconoTipo(tipo), size: 20, color: color),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(
                            text: titulo,
                            style: TextStyle(
                                fontSize: compacta ? 17 : 19,
                                fontWeight: FontWeight.w800,
                                color: tipo != 'trompo' && caja.isEmpty ? rojo : null)),
                        TextSpan(text: '  ${m['folio'] ?? ''}', style: TextStyle(fontSize: 12, color: gris)),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ]),
                const SizedBox(height: 4),
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  etiqueta ?? estado,
                  if (m['hora_cita'] != null) dato(Icons.schedule, 'Cita ${texto(m['hora_cita']).substring(0, 5)}'),
                ]),
                const SizedBox(height: 2),
                Text(
                  [
                    '${tiposMovimiento[tipo] ?? ''}${m['sentido'] != null ? ' ${texto(m['sentido']).toUpperCase()}' : ''}'
                        '${m['carga'] == 'vacia' ? ' · vacía' : ''}',
                    if (m['linea'] != null) texto(m['linea']),
                    if (m['cliente'] != null) texto(m['cliente']),
                    if (m['guia'] != null) 'Ref ${m['guia']}',
                    if (m['ref_externa'] != null) 'Viaje ${m['ref_externa']}',
                  ].join(' · '),
                  maxLines: compacta ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: tema.textTheme.bodySmall,
                ),
                if (texto(m['origen']).isNotEmpty || texto(m['destino']).isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(children: [
                    Flexible(child: dato(Icons.trip_origin, texto(m['origen']).isEmpty ? '?' : texto(m['origen']))),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Icon(Icons.arrow_forward, size: 14, color: gris)),
                    Flexible(child: dato(Icons.place_outlined, texto(m['destino']).isEmpty ? '?' : texto(m['destino']))),
                  ]),
                ],
                if (!esExterno(tipo)) ...[
                  const SizedBox(height: 4),
                  Wrap(spacing: 12, runSpacing: 2, children: [
                    if (texto(m['unidad']).isNotEmpty) dato(Icons.local_shipping_outlined, texto(m['unidad']), negrita: true),
                    if (texto(m['operador']).isNotEmpty)
                      dato(Icons.person_outline,
                          [m['operador'], m['operador2']].where((x) => texto(x).isNotEmpty).join(' / ')),
                  ]),
                ],
                if (falta.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final f in falta) Etiqueta('Sin $f', rojo, icono: Icons.error_outline),
                  ]),
                ],
                if (motivo.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: dato(Icons.warning_amber_rounded, motivo, c: rojo, negrita: true),
                  ),
                if (amarre.isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 4), child: dato(Icons.link, 'Amarre: $amarre')),
                if ((m['solicitudes'] as List? ?? const []).isNotEmpty || m['aduana_mx'] is Map || m['aduana_us'] is Map) ...[
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    if ((m['solicitudes'] as List? ?? const []).isNotEmpty)
                      const Etiqueta('Stop por autorizar', Color(0xFFEF6C00), icono: Icons.add_location_alt_outlined),
                    for (final l in const ['mx', 'us'])
                      if (m['aduana_$l'] is Map)
                        Etiqueta('${l.toUpperCase()}: ${resultadosAduana[(m['aduana_$l'] as Map)['resultado']] ?? '—'}',
                            (m['aduana_$l'] as Map)['resultado'] == 'verde' ? const Color(0xFF2E7D32) : rojo,
                            icono: Icons.account_balance_outlined),
                  ]),
                ],
                if (etiquetasLlegada(m).isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: etiquetasLlegada(m)),
                ],
                if (extra.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 4, children: extra),
                ],
                if (!compacta && seg != null && m['estado_op'] != 'entregado' && m['estado_op'] != 'cancelado')
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${horaCorta(seg['en'])} ${tiposSeguimiento[seg['tipo']]?.$1 ?? seg['tipo']}${seg['nota'] != null ? ': ${seg['nota']}' : ''}',
                      style: TextStyle(fontSize: 12, color: colorSeguimiento(seg['tipo'] as String?)),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ]),
            ),
            if (abierto && alAvanzar != null)
              IconButton(
                tooltip: 'Siguiente estatus de documentos',
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: alAvanzar,
              )
            else
              const SizedBox(width: 8),
          ]),
        ),
      ),
    );
  }
}

/// Vista en columnas por etapa (para PC): Por asignar → Docs → Listos → En ruta → Entregado.
class ColumnasTablero extends StatelessWidget {
  final List<Fila> movimientos;
  final List<Etapa> etapas;
  final Widget Function(Fila m) tarjeta;
  const ColumnasTablero({super.key, required this.movimientos, required this.etapas, required this.tarjeta});

  @override
  Widget build(BuildContext context) {
    final por = {for (final e in etapas) e: <Fila>[]};
    for (final m in movimientos) {
      por[etapaDe(m)]?.add(m);
    }
    for (final l in por.values) {
      // Lo que pide atención primero
      l.sort((a, b) => (pideAtencion(b) ? 1 : 0).compareTo(pideAtencion(a) ? 1 : 0));
    }
    return LayoutBuilder(builder: (context, c) {
      final ancho = ((c.maxWidth - 24) / etapas.length).clamp(260.0, 420.0);
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final e in etapas)
            Container(
              width: ancho,
              height: c.maxHeight,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: e.color.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: e.color, width: 3))),
                  child: Row(children: [
                    Icon(e.icono, color: e.color, size: 20),
                    const SizedBox(width: 6),
                    Expanded(child: Text(e.titulo, style: TextStyle(fontWeight: FontWeight.w700, color: e.color))),
                    Text('${por[e]!.length}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: e.color)),
                  ]),
                ),
                Expanded(
                  child: por[e]!.isEmpty
                      ? const Center(child: Text('—', style: TextStyle(color: Colors.grey)))
                      : ListView(padding: const EdgeInsets.fromLTRB(6, 4, 6, 24), children: [for (final m in por[e]!) tarjeta(m)]),
                ),
              ]),
            ),
        ]),
      );
    });
  }
}

/// A partir de este ancho se ofrece la vista en columnas.
const anchoColumnas = 1100.0;
