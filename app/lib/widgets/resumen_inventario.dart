import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Panel del inventario en la pantalla principal de la sección Inventario:
/// valor del almacén, lo que hay que surtir y los últimos movimientos.
class ResumenInventario extends StatefulWidget {
  /// Abre una pantalla: 'existencias', 'por_comprar', 'movimientos', 'conteo', 'reportes'.
  final ValueChanged<String>? onAbrir;

  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<Map<String, dynamic>> Function()? cargar;
  const ResumenInventario({super.key, this.onAbrir, this.cargar});

  @override
  State<ResumenInventario> createState() => _ResumenInventarioState();
}

String _pesos(num? n) {
  if (n == null) return '—';
  final s = n.round().abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '${n < 0 ? '−' : ''}\$$b';
}

String _cant(num? n) {
  if (n == null) return '—';
  return n == n.roundToDouble() ? '${n.round()}' : n.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
}

class _ResumenInventarioState extends State<ResumenInventario> {
  late final Future<Map<String, dynamic>> _datos = (widget.cargar ?? _cargar)();

  static Future<Map<String, dynamic>> _cargar() async =>
      Map<String, dynamic>.from(await Supabase.instance.client.rpc('panel_inventario') as Map);

  void _abrir(String a) => widget.onAbrir?.call(a);

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      elevation: 6,
      shadowColor: Colors.black26,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: FutureBuilder<Map<String, dynamic>>(
          future: _datos,
          builder: (context, snap) {
            final encabezado = Row(children: [
              const Icon(Icons.inventory_2_outlined, color: Color(0xFF6D4C41)),
              const SizedBox(width: 8),
              Expanded(child: Text('Panel del almacén', style: tema.textTheme.titleMedium)),
              TextButton(onPressed: () => _abrir('reportes'), child: const Text('Reportes')),
            ]);
            if (snap.hasError) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                encabezado,
                const SizedBox(height: 8),
                const Text('No se pudo cargar el panel del almacén.'),
              ]);
            }
            final d = snap.data;
            final c = d == null ? const <String, dynamic>{} : Map<String, dynamic>.from(d['cifras'] as Map);
            num? n(String k) => d == null ? null : (c[k] as num?) ?? 0;
            List<Map<String, dynamic>> l(String k) =>
                d == null ? const [] : [for (final m in d[k] as List) Map<String, dynamic>.from(m as Map)];
            final porSurtir = l('por_surtir');
            final ultimos = l('ultimos');
            final top = l('top_unidades');
            final cifras = <(String, String, Color, String)>[
              ('Valor del almacén', d == null ? '…' : _pesos(n('valor')), const Color(0xFF6D4C41), 'existencias'),
              ('Agotadas', d == null ? '…' : '${n('agotadas')}', const Color(0xFFC62828), 'por_comprar'),
              ('En mínimo', d == null ? '…' : '${n('minimo')}', const Color(0xFFEF6C00), 'por_comprar'),
              ('Consumo del mes', d == null ? '…' : _pesos(n('consumo_mes')), const Color(0xFF1565C0), 'reportes'),
              ('Compras del mes', d == null ? '…' : _pesos(n('compras_mes')), const Color(0xFF2E7D32), 'reportes'),
              ('Sin contar 30 días', d == null ? '…' : '${n('sin_conteo')}', const Color(0xFF6A1B9A), 'conteo'),
            ];
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              encabezado,
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (i, (t, v, col, a)) in cifras.indexed)
                  _Cifra(etiqueta: t, valor: v, color: col, alTocar: () => _abrir(a))
                      .animate()
                      .fadeIn(delay: (50 * i).ms, duration: 300.ms),
              ]),
              if (d != null && ((n('ajustes_mes') ?? 0) < 0)) ...[
                const SizedBox(height: 8),
                Text('Faltante por conteo este mes: ${_pesos(-(n('ajustes_mes') ?? 0))}',
                    style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600)),
              ],
              if (d != null) ...[
                const SizedBox(height: 12),
                _Titulo(
                  icono: Icons.shopping_cart_outlined,
                  texto: porSurtir.isEmpty ? 'Nada por surtir' : 'Por surtir (${n('agotadas')! + n('minimo')!})',
                  accion: porSurtir.isEmpty ? null : () => _abrir('por_comprar'),
                ),
                for (final r in porSurtir.take(4))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Icon(Icons.circle,
                          size: 10, color: (r['existencia'] as num? ?? 0) == 0 ? const Color(0xFFC62828) : const Color(0xFFEF6C00)),
                      const SizedBox(width: 8),
                      Expanded(child: Text('${r['descripcion']}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text('hay ${_cant(r['existencia'] as num?)} · pedir ${_cant(r['sugerido'] as num?)}',
                          style: tema.textTheme.bodySmall),
                    ]),
                  ),
                const SizedBox(height: 10),
                _Titulo(
                  icono: Icons.swap_vert,
                  texto: ultimos.isEmpty ? 'Sin movimientos todavía' : 'Últimos movimientos',
                  accion: ultimos.isEmpty ? null : () => _abrir('movimientos'),
                ),
                for (final m in ultimos.take(5))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Icon(
                        switch (m['tipo']) {
                          'entrada' => Icons.add_box_outlined,
                          'salida' => Icons.outbox_outlined,
                          'devolucion' => Icons.undo,
                          _ => Icons.fact_check_outlined,
                        },
                        size: 18,
                        color: switch (m['tipo']) {
                          'entrada' => const Color(0xFF2E7D32),
                          'salida' => const Color(0xFFC62828),
                          'devolucion' => const Color(0xFF1565C0),
                          _ => const Color(0xFF6A1B9A),
                        },
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          [
                            '${m['folio']}',
                            if (m['ot'] != null) '${m['ot']}${m['unidad'] != null ? ' (${m['unidad']})' : ''}',
                            if (m['proveedor'] != null) '${m['proveedor']}',
                            if (m['ot'] == null && m['proveedor'] == null && m['motivo'] != null) '${m['motivo']}',
                            '${m['renglones']} ${m['renglones'] == 1 ? 'renglón' : 'renglones'}',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(_pesos(m['importe'] as num?), style: tema.textTheme.bodySmall),
                    ]),
                  ),
                if (top.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const _Titulo(icono: Icons.local_shipping_outlined, texto: 'Unidades que más consumen este mes'),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final u in top)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('${u['unidad']} · ${_pesos(u['importe'] as num?)}'),
                      ),
                  ]),
                ],
              ],
            ]);
          },
        ),
      ),
    );
  }
}

class _Titulo extends StatelessWidget {
  final IconData icono;
  final String texto;
  final VoidCallback? accion;
  const _Titulo({required this.icono, required this.texto, this.accion});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return InkWell(
      onTap: accion,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Icon(icono, size: 18, color: tema.colorScheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(child: Text(texto, style: tema.textTheme.titleSmall)),
          if (accion != null) Icon(Icons.chevron_right, size: 18, color: tema.colorScheme.primary),
        ]),
      ),
    );
  }
}

class _Cifra extends StatelessWidget {
  final String etiqueta;
  final String valor;
  final Color color;
  final VoidCallback? alTocar;
  const _Cifra({required this.etiqueta, required this.valor, required this.color, this.alTocar});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return SizedBox(
      width: 140,
      child: Material(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: alTocar,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(valor, style: tema.textTheme.titleLarge?.copyWith(color: color, fontWeight: FontWeight.bold)),
              ),
              Text(etiqueta, style: tema.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ),
      ),
    );
  }
}
