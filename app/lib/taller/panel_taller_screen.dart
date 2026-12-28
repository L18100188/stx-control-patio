import 'package:flutter/material.dart';

import 'comun.dart';
import 'costo_unidades_screen.dart';
import 'inventario_screen.dart' show pesos;
import 'link_operadores_screen.dart';
import 'datos_taller.dart';
import 'diesel_screen.dart';
import 'flota_screen.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';
import 'inventario_screen.dart' hide pesos;
import 'preventivo_screen.dart';
import 'tareas_screen.dart';

/// Panel de taller: lo más importante de un vistazo (unidades en taller,
/// lo urgente, pendientes de tareas, diésel y documentos).
class PanelTallerScreen extends StatefulWidget {
  final PermisosOt permisos;

  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<Fila> Function()? cargar;
  const PanelTallerScreen({super.key, required this.permisos, this.cargar});

  @override
  State<PanelTallerScreen> createState() => _PanelTallerScreenState();
}

class _PanelTallerScreenState extends State<PanelTallerScreen> {
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() => (widget.cargar ?? DatosTaller.panelTaller)();

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  Future<void> _abrir(Widget w) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => w));
    if (mounted) _recargar();
  }

  void _ot(String id) => _abrir(OtDetalleScreen(id: id, permisos: widget.permisos));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Panel de taller'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final d = snap.data!;
          final c = Map<String, dynamic>.from(d['cifras'] as Map);
          final urgentes = [for (final m in d['urgentes'] as List) Map<String, dynamic>.from(m as Map)];
          final enTaller = [for (final m in d['en_taller'] as List) Map<String, dynamic>.from(m as Map)];
          final reportes = [for (final m in d['reportes_operador'] as List? ?? const []) Map<String, dynamic>.from(m as Map)];
          final costos = d['costos'] == null ? null : Map<String, dynamic>.from(d['costos'] as Map);
          int n(String k) => (c[k] as num?)?.toInt() ?? 0;
          final tractos = n('tractos');
          final disp = tractos == 0 ? null : ((tractos - n('tractos_en_taller')) / tractos * 100).round();
          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: Angosto(
              ancho: 1000,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    _Cifra('En taller', n('en_taller'), Icons.build_outlined, const Color(0xFFEF6C00),
                        detalle: n('ot_muchos_dias') > 0 ? '${n('ot_muchos_dias')} con ${n('dias_aviso')}+ días' : null,
                        alTocar: () => _abrir(OrdenesScreen(permisos: widget.permisos))),
                    _Cifra('Taller externo', n('externo'), Icons.storefront_outlined, const Color(0xFF6D4C41)),
                    _Cifra('Solicitudes', n('solicitudes'), Icons.inbox_outlined, const Color(0xFF607D8B),
                        alTocar: () => _abrir(OrdenesScreen(permisos: widget.permisos))),
                    _Cifra('Por autorizar', n('por_autorizar'), Icons.hourglass_top, const Color(0xFF8E24AA),
                        alTocar: () => _abrir(OrdenesScreen(permisos: widget.permisos, soloPorAutorizar: true))),
                    _Cifra('Espera refacción', n('refaccion'), Icons.inventory_2_outlined, const Color(0xFFF9A825)),
                    _Cifra('Por liberar', n('por_liberar'), Icons.task_alt, const Color(0xFF43A047),
                        alTocar: () => _abrir(OrdenesScreen(permisos: widget.permisos))),
                    _Cifra('Reportes de operadores (24 h)', n('reportes_operador_hoy'), Icons.phone_android,
                        const Color(0xFF00838F),
                        alTocar: widget.permisos.administra ? () => _abrir(const LinkOperadoresScreen()) : null),
                    _Cifra('Retenidas por diésel', n('retenidas'), Icons.lock_outline, const Color(0xFFC62828),
                        alTocar: widget.permisos.administra ? () => _abrir(const RetencionesScreen()) : null),
                    _Cifra('Servicios vencidos', n('prev_vencidos'), Icons.event_repeat, const Color(0xFFAD1457),
                        detalle: n('prev_por_vencer') > 0 ? '${n('prev_por_vencer')} por vencer' : null,
                        alTocar: () => _abrir(PreventivoScreen(permisos: widget.permisos, filtro: 'vencido'))),
                    _Cifra('Tractos disponibles', disp, Icons.local_shipping_outlined, const Color(0xFF1565C0),
                        sufijo: '%', detalle: '${tractos - n('tractos_en_taller')} de $tractos'),
                  ]),
                  const SizedBox(height: 16),
                  _Titulo('Lo más urgente', Icons.priority_high, urgentes.length),
                  if (urgentes.isEmpty) const _Vacio('Nada urgente por ahora.'),
                  for (final u in urgentes) _TarjetaUrgente(u: u, alTocar: () => _ot(u['id'] as String)),
                  if (reportes.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _Titulo('Últimos reportes de operadores', Icons.phone_android, reportes.length),
                    Card(
                      child: Column(children: [
                        for (final r in reportes)
                          ListTile(
                            dense: true,
                            leading: Icon(r['puede_rodar'] == false ? Icons.warning_amber : Icons.build_circle_outlined,
                                color: r['puede_rodar'] == false ? const Color(0xFFC62828) : null),
                            title: Text('${r['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${r['unidad']}'
                                '${r['ot'] != null ? ' · ${r['ot']}' : ''}'),
                            subtitle: Text('${r['nombre']}: ${'${r['falla']}'.replaceAll('\n', ' · ')}',
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                            trailing: Text(fechaCorta(r['creado_en'] as String?), style: Theme.of(context).textTheme.bodySmall),
                            onTap: r['ot_id'] == null ? null : () => _ot(r['ot_id'] as String),
                          ),
                      ]),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _Titulo('Unidades en taller', Icons.build_circle_outlined, enTaller.length),
                  if (enTaller.isEmpty) const _Vacio('No hay unidades en taller.'),
                  for (final u in enTaller) _TarjetaEnTaller(u: u, alTocar: () => _ot(u['id'] as String)),
                  const SizedBox(height: 16),
                  _Titulo('Pendientes', Icons.checklist, null),
                  Card(
                    child: Column(children: [
                      _Linea(Icons.engineering_outlined, 'Mecánicos trabajando',
                          '${n('mecanicos_ocupados')} de ${n('mecanicos')}',
                          alTocar: widget.permisos.administra
                              ? () => _abrir(TableroTallerScreen(permisos: widget.permisos))
                              : null),
                      _Linea(Icons.playlist_add, 'Fallas reportadas sin pasar a tarea', '${n('fallas_sin_tarea')}',
                          alerta: n('fallas_sin_tarea') > 0,
                          alTocar: () => _abrir(OrdenesScreen(permisos: widget.permisos))),
                      _Linea(Icons.fact_check_outlined, 'Tareas por revisar', '${n('tareas_por_revisar')}',
                          alerta: n('tareas_por_revisar') > 0),
                      _Linea(Icons.pan_tool_alt_outlined, 'Tareas sin asignar', '${n('tareas_libres')}',
                          alerta: n('tareas_libres') > 0),
                      _Linea(Icons.inventory_2_outlined, 'Refacciones por surtir', '${n('refacciones_minimo')}',
                          alerta: n('refacciones_minimo') > 0,
                          alTocar: () => _abrir(InventarioScreen(puedeEditar: widget.permisos.administra, filtro: 'minimo'))),
                      _Linea(Icons.tire_repair, 'Revisiones de llantas pendientes', '${n('llantas_vencidas')}',
                          alerta: n('llantas_vencidas') > 0,
                          alTocar: () => _abrir(PreventivoScreen(permisos: widget.permisos, filtro: 'vencido'))),
                      _Linea(Icons.event_repeat, 'Unidades sin preventivo capturado', '${n('prev_sin_dato')}',
                          alerta: n('prev_sin_dato') > 0,
                          alTocar: () => _abrir(PreventivoScreen(permisos: widget.permisos, filtro: 'sin_dato'))),
                      _Linea(Icons.person_off_outlined, 'Tractos sin operador', '${n('sin_operador')}',
                          alTocar: () => _abrir(FlotaScreen(permisos: widget.permisos, filtro: 'sin_operador'))),
                      _Linea(Icons.description_outlined, 'Documentos vencidos / por vencer',
                          '${n('docs_vencidos')} / ${n('docs_por_vencer')}', alerta: n('docs_vencidos') > 0),
                      _Linea(Icons.receipt_long_outlined, 'Rellenos de diésel por revisar', '${n('cargas_por_revisar')}',
                          alerta: n('cargas_por_revisar') > 0),
                      _Linea(Icons.handshake_outlined, 'OT de otras líneas abiertas', '${n('otros_clientes')}'),
                      _Linea(Icons.payments_outlined, 'Gasto de taller este mes', '\$${miles(c['gasto_mes'] as num?)}'),
                      _Tanque(nivel: c['tanque_nivel'] as num?, capacidad: c['tanque_capacidad'] as num?,
                          minimo: c['tanque_minimo'] as num?),
                    ]),
                  ),
                  if (costos != null) ...[
                    const SizedBox(height: 16),
                    _Titulo('Costo variable del mes', Icons.payments_outlined, null),
                    _CostosMes(c: costos, alAbrir: () => _abrir(const CostoUnidadesScreen())),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: () => _abrir(FlotaScreen(permisos: widget.permisos)),
                    icon: const Icon(Icons.format_list_bulleted),
                    label: Text('Ver las ${tractos + n('cajas')} unidades y su operador'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Cifra extends StatelessWidget {
  final String titulo;
  final int? valor;
  final IconData icono;
  final Color color;
  final String sufijo;
  final String? detalle;
  final VoidCallback? alTocar;
  const _Cifra(this.titulo, this.valor, this.icono, this.color, {this.sufijo = '', this.detalle, this.alTocar});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final activo = (valor ?? 0) > 0;
    return SizedBox(
      width: 150,
      child: Card(
        margin: EdgeInsets.zero,
        color: activo ? color.withValues(alpha: 0.08) : null,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: alTocar,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icono, color: activo ? color : tema.disabledColor),
              const SizedBox(height: 6),
              Text(valor == null ? '—' : '$valor$sufijo',
                  style: tema.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold, color: activo ? color : tema.disabledColor)),
              Text(titulo, style: tema.textTheme.bodySmall, maxLines: 2),
              if (detalle != null) Text(detalle!, style: tema.textTheme.labelSmall),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Titulo extends StatelessWidget {
  final String texto;
  final IconData icono;
  final int? cuenta;
  const _Titulo(this.texto, this.icono, this.cuenta);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6, left: 4),
        child: Row(children: [
          Icon(icono, size: 20),
          const SizedBox(width: 6),
          Flexible(
            child: Text(cuenta == null ? texto : '$texto ($cuenta)',
                style: Theme.of(context).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
          ),
        ]),
      );
}

class _Vacio extends StatelessWidget {
  final String texto;
  const _Vacio(this.texto);

  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(texto)));
}

class _TarjetaUrgente extends StatelessWidget {
  final Fila u;
  final VoidCallback alTocar;
  const _TarjetaUrgente({required this.u, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    final (nombre, color, icono) = estadoOt(u['estado'] as String?);
    final motivos = [for (final m in (u['motivos'] as List? ?? const [])) '$m'];
    return Card(
      child: ListTile(
        onTap: alTocar,
        leading: CircleAvatar(
          backgroundColor: colorUnidad(u['unidad_tipo'] as String?).withValues(alpha: 0.12),
          child: Icon(iconoUnidad(u['unidad_tipo'] as String?), color: colorUnidad(u['unidad_tipo'] as String?)),
        ),
        title: Text('${u['unidad']} · ${u['folio']}'),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${u['falla'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Wrap(spacing: 4, runSpacing: 4, children: [
            for (final m in motivos)
              Chip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: Text(m, style: const TextStyle(fontSize: 11)),
                backgroundColor: const Color(0xFFC62828).withValues(alpha: 0.08),
                side: BorderSide.none,
              ),
          ]),
        ]),
        trailing: Tooltip(message: nombre, child: Icon(icono, color: color)),
      ),
    );
  }
}

class _TarjetaEnTaller extends StatelessWidget {
  final Fila u;
  final VoidCallback alTocar;
  const _TarjetaEnTaller({required this.u, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    final (nombre, color, _) = estadoOt(u['estado'] as String?);
    final externo = u['externo'] == true;
    final tareas = (u['tareas'] as num?)?.toInt() ?? 0;
    final listas = (u['tareas_listas'] as num?)?.toInt() ?? 0;
    final partes = [
      if (externo) 'Externo: ${u['proveedor'] ?? 'sin proveedor'}',
      if (u['operador'] != null) 'Operador: ${u['operador']}',
      if (tareas > 0) 'Tareas $listas/$tareas',
      if (u['trabajando'] != null) 'Trabajando: ${u['trabajando']}',
      if (u['permite_salida'] == true) 'Puede salir',
      if (u['propia'] != true) 'Otra línea',
    ];
    return Card(
      child: ListTile(
        onTap: alTocar,
        leading: CircleAvatar(
          backgroundColor: (externo ? const Color(0xFF6D4C41) : const Color(0xFFEF6C00)).withValues(alpha: 0.12),
          child: Icon(externo ? Icons.storefront_outlined : Icons.build_outlined,
              color: externo ? const Color(0xFF6D4C41) : const Color(0xFFEF6C00)),
        ),
        title: Text('${u['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${u['unidad']} · ${u['folio']}'),
        subtitle: Text([
          '${u['falla'] ?? ''}',
          if (partes.isNotEmpty) partes.join(' · '),
        ].join('\n')),
        isThreeLine: partes.isNotEmpty,
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(nombre, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12)),
          Text('${u['dias']} d', style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

class _Linea extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String valor;
  final bool alerta;
  final VoidCallback? alTocar;
  const _Linea(this.icono, this.titulo, this.valor, {this.alerta = false, this.alTocar});

  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        onTap: alTocar,
        leading: Icon(icono, color: alerta ? const Color(0xFFC62828) : null),
        title: Text(titulo),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(valor,
              style: TextStyle(
                  fontWeight: FontWeight.bold, fontSize: 15, color: alerta ? const Color(0xFFC62828) : null)),
          if (alTocar != null) const Icon(Icons.chevron_right),
        ]),
      );
}

class _Tanque extends StatelessWidget {
  final num? nivel;
  final num? capacidad;
  final num? minimo;
  const _Tanque({this.nivel, this.capacidad, this.minimo});

  @override
  Widget build(BuildContext context) {
    if (nivel == null || capacidad == null || capacidad == 0) {
      return const ListTile(dense: true, leading: Icon(Icons.propane_tank_outlined), title: Text('Tanque de diésel'),
          trailing: Text('Sin medición'));
    }
    final bajo = minimo != null && nivel! < minimo!;
    final color = bajo ? const Color(0xFFC62828) : const Color(0xFF2E7D32);
    return ListTile(
      dense: true,
      leading: Icon(Icons.propane_tank_outlined, color: bajo ? color : null),
      title: Text(bajo ? 'Tanque de diésel: BAJO' : 'Tanque de diésel'),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: LinearProgressIndicator(
          value: (nivel! / capacidad!).clamp(0, 1).toDouble(),
          color: color,
          minHeight: 6,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      trailing: Text('${miles(nivel)} L', style: TextStyle(fontWeight: FontWeight.bold, color: color)),
    );
  }
}

/// Costo variable del mes (admin y directora): totales y las unidades que más cuestan.
class _CostosMes extends StatelessWidget {
  final Fila c;
  final VoidCallback alAbrir;
  const _CostosMes({required this.c, required this.alAbrir});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final t = Map<String, dynamic>.from(c['totales'] as Map);
    final top = [for (final u in c['top'] as List) Map<String, dynamic>.from(u as Map)];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(pesos(t['costo_total'] as num?), style: tema.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
          Text('Diésel ${pesos(t['costo_diesel'] as num?)} · Mantenimiento ${pesos(t['costo_mant'] as num?)}'
              '${t['costo_km'] != null ? ' · ${pesos(t['costo_km'] as num?)}/km' : ''}',
              style: tema.textTheme.bodySmall),
          if (top.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Las que más cuestan', style: tema.textTheme.labelLarge),
            for (final u in top)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  Icon(iconoUnidad(u['tipo'] as String?), size: 16, color: colorUnidad(u['tipo'] as String?)),
                  const SizedBox(width: 6),
                  Expanded(child: Text('${u['tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${u['numero']}', overflow: TextOverflow.ellipsis)),
                  Text(pesos(u['costo_total'] as num?)),
                ]),
              ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: alAbrir,
              icon: const Icon(Icons.bar_chart),
              label: const Text('Ver costo por unidad'),
            ),
          ),
        ]),
      ),
    );
  }
}
