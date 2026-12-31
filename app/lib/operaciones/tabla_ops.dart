import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../taller/datos_taller.dart' show Fila;
import '../util.dart';
import 'datos_ops.dart';
import 'tablero_comun.dart';

/// Cómo se ve un tablero: tarjetas (como siempre), tabla compacta o columnas por etapa (PC).
enum VistaTablero { tarjetas, tabla, columnas }

/// Recuerda la vista elegida por tablero en este dispositivo.
class PreferenciaVista {
  static Future<VistaTablero> leer(String tablero) async {
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getString('vista_tablero_$tablero');
      return VistaTablero.values.firstWhere((x) => x.name == v, orElse: () => VistaTablero.tarjetas);
    } catch (_) {
      return VistaTablero.tarjetas;
    }
  }

  static Future<void> guardar(String tablero, VistaTablero v) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('vista_tablero_$tablero', v.name);
    } catch (_) {}
  }
}

/// Botón del AppBar para cambiar de vista.
class BotonVista extends StatelessWidget {
  final VistaTablero vista;
  final bool columnas; // la pantalla es ancha: ofrece columnas por etapa
  final ValueChanged<VistaTablero> alCambiar;
  const BotonVista({super.key, required this.vista, required this.alCambiar, this.columnas = true});

  @override
  Widget build(BuildContext context) {
    const iconos = {
      VistaTablero.tarjetas: Icons.view_agenda_outlined,
      VistaTablero.tabla: Icons.table_rows_outlined,
      VistaTablero.columnas: Icons.view_week_outlined,
    };
    const textos = {
      VistaTablero.tarjetas: 'Tarjetas (detalle)',
      VistaTablero.tabla: 'Tabla (simplificada)',
      VistaTablero.columnas: 'Columnas por etapa',
    };
    return PopupMenuButton<VistaTablero>(
      tooltip: 'Cambiar vista',
      icon: Icon(iconos[vista]),
      initialValue: vista,
      onSelected: alCambiar,
      itemBuilder: (_) => [
        for (final v in VistaTablero.values)
          if (v != VistaTablero.columnas || columnas)
            PopupMenuItem(value: v, child: ListTile(leading: Icon(iconos[v]), title: Text(textos[v]!))),
      ],
    );
  }
}

/// Vista simplificada: un renglón por movimiento (folio, fecha, tipo, estatus, cliente,
/// origen, destino, caja, tracto, operador, referencia). En teléfono se ven menos columnas.
class TablaOps extends StatelessWidget {
  final List<Fila> movimientos;
  final ValueChanged<Fila> alTocar;
  final EdgeInsets padding;
  const TablaOps({super.key, required this.movimientos, required this.alTocar, this.padding = EdgeInsets.zero});

  static String _fecha(Fila m) {
    final d = DateTime.tryParse(texto(m['fecha']));
    final c = texto(m['hora_cita']);
    return [if (d != null) '${dosDigitos(d.day)}/${dosDigitos(d.month)}', if (c.length >= 5) c.substring(0, 5)].join(' ');
  }

  static String _estado(Fila m) {
    final docs = m['estado_docs'] as String?;
    return etapaDe(m) == Etapa.docs && docs != null ? '${estadosDocs[docs]}' : estadosOp[m['estado_op']] ?? texto(m['estado_op']);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) => _tabla(context, c.maxWidth - padding.horizontal));

  Widget _tabla(BuildContext context, double ancho) {
    final tema = Theme.of(context);
    final amplia = ancho >= 900;
    // (encabezado, ancho, valor, en teléfono)
    final columnas = <(String, double, String Function(Fila), bool)>[
      ('Folio', 92, (m) => texto(m['folio']), true),
      ('Fecha', 84, _fecha, amplia),
      ('Tipo', 128, (m) => '${tiposMovimiento[m['tipo']] ?? ''}${m['sentido'] != null ? ' ${texto(m['sentido']).toUpperCase()}' : ''}', true),
      ('Estatus', 130, _estado, true),
      ('Cliente', 170, (m) => texto(m['cliente']), amplia),
      ('Origen', 130, (m) => texto(m['origen']), amplia),
      ('Destino', 130, (m) => texto(m['destino']), amplia),
      ('Caja', 90, (m) => m['tipo'] == 'trompo' ? 'Trompo' : texto(m['caja']), true),
      ('Tracto', 80, (m) => texto(m['unidad']), true),
      ('Operador', 170, (m) => [m['operador'], m['operador2']].where((x) => texto(x).isNotEmpty).join(' / '), amplia),
      ('Línea', 110, (m) => texto(m['linea']), amplia),
      ('Referencia', 110, (m) => texto(m['guia']), amplia),
    ].where((c) => c.$4).toList();
    final total = columnas.fold<double>(12, (a, c) => a + c.$2);
    final estiloEnc = tema.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700);
    const estilo = TextStyle(fontSize: 12.5);

    Widget celda(String t, double w, {TextStyle? s, Color? c}) => SizedBox(
          width: w,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: (s ?? estilo).copyWith(color: c)),
          ),
        );

    final tabla = SizedBox(
      width: total < ancho ? ancho : total,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: tema.colorScheme.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [const SizedBox(width: 12), for (final c in columnas) celda(c.$1, c.$2, s: estiloEnc)]),
        ),
        Expanded(
          child: movimientos.isEmpty
              ? const Center(child: Text('Sin movimientos con estos filtros'))
              : ListView.builder(
                  itemCount: movimientos.length,
                  padding: const EdgeInsets.only(bottom: 96),
                  itemBuilder: (context, i) {
                    final m = movimientos[i];
                    final color = colorTarjeta(m);
                    return InkWell(
                      onTap: () => alTocar(m),
                      child: Container(
                        decoration: BoxDecoration(
                          color: i.isOdd ? tema.colorScheme.surfaceContainerLow : null,
                          border: Border(
                            left: BorderSide(color: color, width: 6),
                            bottom: BorderSide(color: tema.dividerColor.withValues(alpha: 0.3)),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(children: [
                          const SizedBox(width: 6),
                          for (final c in columnas)
                            celda(c.$3(m), c.$2,
                                c: c.$1 == 'Estatus'
                                    ? color
                                    : (c.$1 == 'Caja' && m['tipo'] != 'trompo' && texto(m['caja']).isEmpty) ||
                                            ((c.$1 == 'Tracto' || c.$1 == 'Operador') &&
                                                c.$3(m).isEmpty &&
                                                !esExterno(m['tipo']) &&
                                                m['estado_op'] != 'cancelado')
                                        ? const Color(0xFFC62828)
                                        : null,
                                s: c.$1 == 'Folio' || c.$1 == 'Caja' ? estilo.copyWith(fontWeight: FontWeight.w700) : null),
                        ]),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
    return Padding(
      padding: padding,
      child: total < ancho ? tabla : SingleChildScrollView(scrollDirection: Axis.horizontal, child: tabla),
    );
  }
}
