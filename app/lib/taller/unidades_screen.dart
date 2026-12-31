import 'package:flutter/material.dart';

import 'asignacion.dart';
import 'comun.dart';
import 'entrada_taller_screen.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'preventivo_screen.dart';
import 'reportes_screen.dart';

/// Catálogo de unidades propias (tractos y cajas de STX) y su expediente.
class UnidadesTallerScreen extends StatefulWidget {
  final bool puedeEditar;
  final bool autoriza;
  /// Abierta desde operaciones (supervisor): altas, datos y documentos, sin cosas de taller.
  final bool operaciones;
  const UnidadesTallerScreen({super.key, required this.puedeEditar, this.autoriza = false, this.operaciones = false});

  @override
  State<UnidadesTallerScreen> createState() => _UnidadesTallerScreenState();
}

class _UnidadesTallerScreenState extends State<UnidadesTallerScreen> {
  late Future<List<Fila>> _lista = DatosTaller.unidades();
  String _tipo = 'todas';
  String _buscar = '';
  bool _verBajas = false;
  bool _soloDocs = false;

  static int _docsPendientes(Fila u) =>
      ((u['documentos_vencidos'] as num?)?.toInt() ?? 0) +
      ((u['documentos_por_vencer'] as num?)?.toInt() ?? 0) +
      ((u['documentos_faltantes'] as List?)?.length ?? 0);

  void _recargar() => setState(() { _lista = DatosTaller.unidades(); });

  Future<void> _abrir(Widget w) async {
    await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => w));
    if (mounted) _recargar();
  }

  /// Alta: al guardar pregunta si la unidad ya está en el patio.
  Future<void> _nueva() async {
    final id = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const UnidadFormScreen()));
    if (!mounted) return;
    _recargar();
    if (id != null && !widget.operaciones) await preguntarSiEstaEnPatio(context, id);
    if (mounted) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Unidades de STX'),
        actions: [
          if (widget.puedeEditar && !widget.operaciones)
            IconButton(
              tooltip: 'Registrar entrada al patio',
              icon: const Icon(Icons.login),
              onPressed: () => _abrir(const EntradaTallerScreen()),
            ),
          IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
        ],
      ),
      floatingActionButton: widget.puedeEditar
          ? FloatingActionButton.extended(
              onPressed: _nueva,
              icon: const Icon(Icons.add),
              label: const Text('Nueva unidad'),
            )
          : null,
      body: FutureBuilder<List<Fila>>(
        future: _lista,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todas = snap.data!;
          final q = _buscar.trim().toUpperCase();
          final lista = todas.where((u) {
            if (!_verBajas && u['activa'] != true) return false;
            if (_tipo != 'todas' && u['tipo'] != _tipo) return false;
            if (_soloDocs && _docsPendientes(u) == 0) return false;
            if (q.isEmpty) return true;
            return [u['numero'], u['placas'], u['marca'], u['modelo'], u['vin']]
                .any((x) => (x ?? '').toString().toUpperCase().contains(q));
          }).toList();
          final bajas = todas.where((u) => u['activa'] != true).length;
          final tractos = todas.where((u) => u['activa'] == true && u['tipo'] == 'tractocamion').length;
          final cajas = todas.where((u) => u['activa'] == true && u['tipo'] == 'caja').length;
          final activas = todas.where((u) => u['activa'] == true);
          int suma(String k) => activas.fold(0, (a, u) => a + ((u[k] as num?)?.toInt() ?? 0));
          final vencidos = suma('documentos_vencidos');
          final porVencer = suma('documentos_por_vencer');
          final faltan = activas.fold(0, (a, u) => a + ((u['documentos_faltantes'] as List?)?.length ?? 0));
          final conDocs = activas.where((u) => _docsPendientes(u) > 0).length;
          return Angosto(
            ancho: 900,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Buscar por número, placas, marca o VIN',
                  ),
                  onChanged: (v) => setState(() => _buscar = v),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'todas', label: Text('Todas (${tractos + cajas})')),
                    ButtonSegment(value: 'tractocamion', label: Text('Tractos ($tractos)')),
                    ButtonSegment(value: 'caja', label: Text('Cajas ($cajas)')),
                  ],
                  selected: {_tipo},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _tipo = s.first),
                ),
                const SizedBox(height: 8),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        const Icon(Icons.description_outlined, size: 20),
                        const SizedBox(width: 6),
                        Text('Documentos', style: Theme.of(context).textTheme.titleSmall),
                      ]),
                      const SizedBox(height: 8),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        Etiqueta('$vencidos vencidos', colorEstadoDocumento(vencidos > 0 ? 'vencido' : null),
                            icono: Icons.error_outline),
                        Etiqueta('$porVencer por vencer', colorEstadoDocumento(porVencer > 0 ? 'por_vencer' : null),
                            icono: Icons.schedule),
                        Etiqueta('$faltan faltan', faltan > 0 ? const Color(0xFFF9A825) : Colors.grey,
                            icono: Icons.upload_file),
                      ]),
                      const SizedBox(height: 4),
                      FilterChip(
                        label: Text('Solo unidades con pendientes ($conDocs)'),
                        selected: _soloDocs,
                        onSelected: (v) => setState(() => _soloDocs = v),
                      ),
                    ]),
                  ),
                ),
                if (bajas > 0)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Mostrar dadas de baja ($bajas)'),
                    value: _verBajas,
                    onChanged: (v) => setState(() => _verBajas = v),
                  ),
                const SizedBox(height: 8),
                if (lista.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      todas.isEmpty
                          ? (widget.puedeEditar
                              ? 'Aún no hay unidades. Toca "Nueva unidad" para dar de alta la primera.'
                              : 'Aún no hay unidades registradas.')
                          : 'Ninguna unidad coincide.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                for (final u in lista)
                  _TarjetaUnidad(
                    u: u,
                    onTap: () => _abrir(ExpedienteScreen(id: u['id'] as String, puedeEditar: widget.puedeEditar, autoriza: widget.autoriza, operaciones: widget.operaciones)),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

String textoUbicacion(String? u) => switch (u) {
      'patio' => 'En patio',
      'fuera' => 'Fuera',
      'taller' => 'En taller',
      _ => 'Sin movimientos en caseta',
    };

class _TarjetaUnidad extends StatelessWidget {
  final Fila u;
  final VoidCallback onTap;
  const _TarjetaUnidad({required this.u, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final esTracto = u['tipo'] == 'tractocamion';
    final activa = u['activa'] == true;
    final vencidos = (u['documentos_vencidos'] as num?)?.toInt() ?? 0;
    final porVencer = (u['documentos_por_vencer'] as num?)?.toInt() ?? 0;
    final faltan = (u['documentos_faltantes'] as List?)?.length ?? 0;
    final desc = [u['marca'], u['modelo'], u['anio']].where((x) => x != null && '$x'.isNotEmpty).join(' ');
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: activa ? (esTracto ? const Color(0xFF1565C0) : const Color(0xFF6D4C41)) : Colors.grey,
          foregroundColor: Colors.white,
          child: Icon(esTracto ? Icons.local_shipping : Icons.rv_hookup),
        ),
        title: Text('${esTracto ? 'Tracto' : 'Caja'} ${u['numero']}',
            style: TextStyle(fontWeight: FontWeight.w600, decoration: activa ? null : TextDecoration.lineThrough)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(spacing: 6, runSpacing: 4, children: [
            if (u['linea'] != null) Text('${u['linea']}'),
            if (u['servicio'] == 'b1_transfer') const Etiqueta('B1/Transfer', Color(0xFF5E35B1)),
            if (desc.isNotEmpty) Text(desc),
            if (u['placas'] != null) Text('· ${u['placas']}'),
            if (!activa) const Etiqueta('BAJA', Colors.grey),
            if (activa) Etiqueta(textoUbicacion(u['ubicacion'] as String?), const Color(0xFF455A64)),
            if (activa && u['operador_asignado'] != null)
              Etiqueta('${u['operador_asignado']}', const Color(0xFF00838F), icono: Icons.person_outline),
            if (activa && u['ot_abierta'] != null)
              Etiqueta('${u['ot_abierta']}', const Color(0xFFE65100), icono: Icons.build_outlined),
            if (vencidos > 0)
              Etiqueta('$vencidos doc. vencido${vencidos == 1 ? '' : 's'}', colorEstadoDocumento('vencido'),
                  icono: Icons.error_outline),
            if (porVencer > 0)
              Etiqueta('$porVencer por vencer', colorEstadoDocumento('por_vencer'), icono: Icons.schedule),
            if (activa && faltan > 0)
              Etiqueta('Faltan $faltan doc.', colorEstadoDocumento('sin_fecha'), icono: Icons.note_add_outlined),
          ]),
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Expediente
// ---------------------------------------------------------------------------
class ExpedienteScreen extends StatefulWidget {
  final String id;
  final bool puedeEditar;
  final bool autoriza; // admin y directora (para abrir las OT con sus permisos)
  final bool operaciones; // supervisor de operaciones: sin historial de taller, preventivo, entrada ni baja
  const ExpedienteScreen({super.key, required this.id, required this.puedeEditar, this.autoriza = false, this.operaciones = false});

  @override
  State<ExpedienteScreen> createState() => _ExpedienteScreenState();
}

class _ExpedienteScreenState extends State<ExpedienteScreen> {
  late Future<(Fila?, List<Fila>)> _datos = _cargar();

  Future<(Fila?, List<Fila>)> _cargar() async =>
      (await DatosTaller.unidad(widget.id), await DatosTaller.documentos(widget.id));

  void _recargar() => setState(() { _datos = _cargar(); });

  Future<void> _editar() async {
    Fila? completa;
    if (!await intentar(context, () async => completa = await DatosTaller.unidadCompleta(widget.id))) return;
    if (!mounted) return;
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => UnidadFormScreen(datos: completa)));
    if (ok == true) _recargar();
  }

  Future<void> _baja(Fila u) async {
    if (u['activa'] == true) {
      if (u['ot_abierta'] != null) {
        avisar(context, 'Tiene abierta la ${u['ot_abierta']}. Ciérrala o cancélala antes de darla de baja.');
        return;
      }
      final r = await showDialog<(String, DateTime, String)>(
        context: context,
        builder: (_) => _DialogoBaja(unidad: u),
      );
      if (r == null || !mounted) return;
      if (await intentar(context, () => DatosTaller.bajaUnidad(widget.id, r.$3, tipo: r.$1, fecha: r.$2),
          exito: 'Unidad dada de baja')) {
        _recargar();
      }
    } else {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('¿Reactivar ${u['numero']}?'),
          content: const Text('Vuelve a aparecer en unidades, diésel y en las listas de caseta. '
              'El operador no se asigna solo: asígnalo otra vez si hace falta.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Reactivar')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      if (await intentar(context, () => DatosTaller.reactivarUnidad(widget.id), exito: 'Unidad reactivada')) {
        _recargar();
      }
    }
  }

  /// Unidad que no interesa tener registrada (solo pasa por caseta): sale de las listas, su historial se queda.
  Future<void> _quitar(Fila u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('¿Quitar ${u['numero']} de la lista?'),
        content: const Text('Deja de aparecer en unidades, diésel y en las listas de caseta. '
            'Su historial de entradas, salidas y OT se conserva. Si después la necesitas, dala de alta otra vez.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Quitar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (await intentar(context, () => DatosTaller.quitarUnidadRegistrada(widget.id), exito: 'Unidad quitada de la lista')) {
      if (mounted) Navigator.pop(context, true);
    }
  }

  Future<void> _documento({Fila? doc, String? tipo}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _DialogoDocumento(unidadId: widget.id, doc: doc, tipo: tipo),
    );
    if (ok == true) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(Fila?, List<Fila>)>(
      future: _datos,
      builder: (context, snap) {
        final u = snap.data?.$1;
        return Scaffold(
          appBar: AppBar(
            title: Text(u == null ? 'Expediente' : '${u['tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${u['numero']}'),
            actions: [
              if (u != null && widget.puedeEditar && !widget.operaciones)
                IconButton(
                  tooltip: 'Historial de taller',
                  icon: const Icon(Icons.history),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => ExpedienteTallerScreen(
                          unidadId: widget.id,
                          permisos: PermisosOt(administra: widget.puedeEditar, autoriza: widget.autoriza)),
                    ),
                  ),
                ),
              if (u != null && widget.puedeEditar) ...[
                IconButton(tooltip: 'Editar datos', onPressed: _editar, icon: const Icon(Icons.edit_outlined)),
                if (!widget.operaciones)
                PopupMenuButton<String>(
                  onSelected: (v) => v == 'quitar' ? _quitar(u) : _baja(u),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'baja',
                      child: Text(u['activa'] == true ? 'Dar de baja' : 'Reactivar'),
                    ),
                    const PopupMenuItem(
                      value: 'quitar',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.playlist_remove),
                        title: Text('Quitar de la lista'),
                        subtitle: Text('No es nuestra: solo pasa por caseta'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          body: !snap.hasData
              ? EstadoCarga(snap: snap, reintentar: _recargar)
              : u == null
                  ? const Center(child: Text('La unidad ya no existe'))
                  : _cuerpo(context, u, snap.data!.$2),
        );
      },
    );
  }

  Widget _cuerpo(BuildContext context, Fila u, List<Fila> docs) {
    final t = Theme.of(context).textTheme;
    Widget dato(String etiqueta, Object? valor) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 150, child: Text(etiqueta, style: t.bodyMedium?.copyWith(color: Colors.grey.shade600))),
            Expanded(child: Text(valor == null || '$valor'.isEmpty ? '—' : '$valor')),
          ]),
        );
    return Angosto(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (u['activa'] != true)
            Card(
              color: const Color(0xFFC62828).withValues(alpha: 0.08),
              child: ListTile(
                leading: const Icon(Icons.block, color: Color(0xFFC62828)),
                title: Text('Dada de baja${tiposBaja[u['baja_tipo']] == null ? '' : ': ${tiposBaja[u['baja_tipo']]}'}'),
                subtitle: Text('${fechaCorta(u['baja_en'] as String?)} · ${u['baja_motivo'] ?? ''}\n'
                    'No aparece en caseta, diésel ni para abrir OT.'),
                isThreeLine: true,
                trailing: widget.puedeEditar && !widget.operaciones
                    ? TextButton(onPressed: () => _baja(u), child: const Text('Reactivar'))
                    : null,
              ),
            ),
          if (u['activa'] == true && widget.puedeEditar && !widget.operaciones)
            Card(
              child: ListTile(
                leading: const Icon(Icons.event_repeat, color: Color(0xFF00897B)),
                title: const Text('Preventivo'),
                subtitle: const Text('Servicios por km o por fecha de esta unidad'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PreventivoUnidadScreen(
                          unidadId: widget.id,
                          permisos: PermisosOt(administra: widget.puedeEditar, autoriza: widget.autoriza)),
                    ),
                  );
                  if (mounted) _recargar();
                },
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Situación', style: t.titleMedium),
                const SizedBox(height: 8),
                dato('Ubicación', textoUbicacion(u['ubicacion'] as String?)),
                if (u['ultimo_movimiento_fecha'] != null)
                  dato('Último movimiento', fechaCorta(u['ultimo_movimiento_fecha'] as String?)),
                if (u['tipo'] == 'tractocamion')
                  Row(children: [
                    Expanded(child: dato('Operador asignado', u['operador_asignado'] ?? 'Sin operador')),
                    if (widget.puedeEditar && u['activa'] == true)
                      TextButton.icon(
                        onPressed: () async {
                          if (await cambiarOperadorDeUnidad(context, u)) _recargar();
                        },
                        icon: const Icon(Icons.swap_horiz),
                        label: Text(u['operador_asignado'] == null ? 'Asignar' : 'Cambiar'),
                      ),
                    IconButton(
                      tooltip: 'Historial de operadores',
                      icon: const Icon(Icons.history, size: 20),
                      onPressed: () => verHistorialAsignaciones(context,
                          unidadId: widget.id, titulo: 'Operadores de la unidad ${u['numero']}'),
                    ),
                  ]),
                dato('Último operador en caseta', u['ultimo_operador']),
                if (u['ot_abierta'] != null) dato('OT abierta', u['ot_abierta']),
                dato('Kilometraje', u['km_actual'] == null ? null : '${miles(u['km_actual'] as num)} km'),
                if (widget.puedeEditar && !widget.operaciones && u['activa'] == true && (u['ubicacion'] == null || u['ubicacion'] == 'fuera')) ...[
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      await Navigator.push<bool>(context,
                          MaterialPageRoute(builder: (_) => EntradaTallerScreen(unidadId: widget.id)));
                      if (mounted) _recargar();
                    },
                    icon: const Icon(Icons.login),
                    label: const Text('Registrar entrada al patio'),
                  ),
                ],
              ]),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('Datos', style: t.titleMedium)),
                  if (widget.puedeEditar)
                    TextButton.icon(onPressed: _editar, icon: const Icon(Icons.edit_outlined), label: const Text('Editar')),
                ]),
                const SizedBox(height: 8),
                dato('Línea', u['linea']),
                dato('Servicio', serviciosUnidad[u['servicio']] ?? 'Nacional'),
                dato('Placas', u['placas']),
                dato('VIN / serie', u['vin']),
                dato('Marca', u['marca']),
                dato('Modelo', u['modelo']),
                dato('Año', u['anio']),
                if (u['tipo'] == 'tractocamion') ...[
                  dato('Motor', u['motor']),
                  dato('Transmisión', u['transmision']),
                  dato('Tanque', u['capacidad_tanque_l'] == null ? null : '${miles(u['capacidad_tanque_l'] as num)} L'),
                ],
                dato('Fecha de compra', u['fecha_compra'] == null ? null : fechaCorta(u['fecha_compra'] as String)),
                dato('Notas', u['notas']),
              ]),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('Documentos', style: t.titleMedium)),
                  if (widget.puedeEditar)
                    TextButton.icon(onPressed: () => _documento(), icon: const Icon(Icons.add), label: const Text('Agregar')),
                ]),
                for (final t in (u['documentos_faltantes'] as List? ?? const []))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: widget.puedeEditar ? () => _documento(tipo: '$t') : null,
                    leading: Icon(Icons.note_add_outlined, color: colorEstadoDocumento('vencido')),
                    title: Text(tiposDocumento[t] ?? '$t'),
                    subtitle: Text(u['servicio'] == 'b1_transfer' ? 'Falta (obligatorio en B1/Transfer)' : 'Falta (obligatorio)'),
                    trailing: widget.puedeEditar ? const Icon(Icons.add) : null,
                  ),
                if (docs.isEmpty && (u['documentos_faltantes'] as List? ?? const []).isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Sin documentos registrados.'),
                  ),
                for (final d in docs)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: widget.puedeEditar ? () => _documento(doc: d) : null,
                    leading: Icon(Icons.description_outlined, color: colorEstadoDocumento(d['estado'] as String?)),
                    title: Text(d['tipo'] == 'otro'
                        ? (d['descripcion'] as String? ?? 'Otro')
                        : tiposDocumento[d['tipo']] ?? '${d['tipo']}'),
                    subtitle: Text([
                      if (esSeguro(d['tipo'] as String?) && d['descripcion'] != null) '${d['descripcion']}',
                      if (d['folio'] != null)
                        '${esSeguro(d['tipo'] as String?) ? 'Póliza' : esTag(d['tipo'] as String?) ? 'TAG' : 'Folio'} ${d['folio']}',
                      'Vence: ${fechaCorta(d['vence'] as String?)}',
                    ].join(' · ')),
                    trailing: Etiqueta(
                      textoEstadoDocumento(d['estado'] as String?, (d['dias_restantes'] as num?)?.toInt()),
                      colorEstadoDocumento(d['estado'] as String?),
                    ),
                  ),
              ]),
            ),
          ),
          if (widget.puedeEditar && !widget.operaciones && u['activa'] == true) ...[
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFC62828)),
                onPressed: () => _baja(u),
                icon: const Icon(Icons.block),
                label: const Text('Dar de baja la unidad'),
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 4, left: 4),
              child: Text('Venta, siniestro, robo o chatarra. Su historial se conserva y se puede reactivar.',
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
            ),
          ],
        ],
      ),
    );
  }
}

const tiposBaja = {
  'venta': 'Venta',
  'siniestro': 'Siniestro',
  'robo': 'Robo',
  'chatarra': 'Chatarra / desecho',
  'devolucion': 'Devolución (arrendamiento)',
  'otro': 'Otro',
};

/// Baja formal: tipo, fecha y motivo.
class _DialogoBaja extends StatefulWidget {
  final Fila unidad;
  const _DialogoBaja({required this.unidad});

  @override
  State<_DialogoBaja> createState() => _DialogoBajaState();
}

class _DialogoBajaState extends State<_DialogoBaja> {
  String? _tipo;
  DateTime _fecha = DateUtils.dateOnly(DateTime.now());
  final _motivo = TextEditingController();

  @override
  void dispose() {
    _motivo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.unidad;
    final avisos = [
      if (u['operador_asignado'] != null) 'Se quita el operador asignado (${u['operador_asignado']}).',
      if (u['ubicacion'] == 'patio' || u['ubicacion'] == 'taller') 'La unidad sigue en el patio: caseta podrá darle salida.',
    ];
    final listo = _tipo != null && _motivo.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text('Dar de baja ${u['tipo'] == 'caja' ? 'la caja' : 'el tracto'} ${u['numero']}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          DropdownButtonFormField<String>(
            initialValue: _tipo,
            decoration: const InputDecoration(labelText: 'Tipo de baja *'),
            items: [for (final e in tiposBaja.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _tipo = v),
          ),
          const SizedBox(height: 12),
          CampoFecha(
            etiqueta: 'Fecha de baja',
            valor: fechaIso(_fecha),
            alCambiar: (v) {
              final d = v == null ? null : DateTime.tryParse(v);
              if (d != null && !d.isAfter(DateTime.now())) setState(() => _fecha = d);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _motivo,
            textCapitalization: TextCapitalization.sentences,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Detalle *', hintText: 'A quién se vendió, número de siniestro…'),
            onChanged: (_) => setState(() {}),
          ),
          for (final a in avisos)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.info_outline, size: 18, color: Color(0xFFEF6C00)),
                const SizedBox(width: 6),
                Expanded(child: Text(a, style: const TextStyle(fontSize: 13))),
              ]),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFC62828)),
          onPressed: listo ? () => Navigator.pop(context, (_tipo!, _fecha, _motivo.text.trim())) : null,
          child: const Text('Dar de baja'),
        ),
      ],
    );
  }
}

class _DialogoDocumento extends StatefulWidget {
  final String unidadId;
  final Fila? doc;
  final String? tipo;
  const _DialogoDocumento({required this.unidadId, this.doc, this.tipo});

  @override
  State<_DialogoDocumento> createState() => _DialogoDocumentoState();
}

class _DialogoDocumentoState extends State<_DialogoDocumento> {
  late String _tipo = widget.doc?['tipo'] as String? ?? widget.tipo ?? 'poliza_seguro';
  late final _descripcion = TextEditingController(text: widget.doc?['descripcion'] as String?);
  late final _folio = TextEditingController(text: widget.doc?['folio'] as String?);
  late final _notas = TextEditingController(text: widget.doc?['notas'] as String?);
  late String? _vence = widget.doc?['vence'] as String?;
  bool _enviando = false;

  @override
  void dispose() {
    _descripcion.dispose();
    _folio.dispose();
    _notas.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_tipo == 'otro' && _descripcion.text.trim().isEmpty) {
      avisar(context, 'Escribe qué documento es');
      return;
    }
    if (esSeguro(_tipo) && (_folio.text.trim().isEmpty || _descripcion.text.trim().isEmpty || _vence == null)) {
      avisar(context, 'La aseguranza lleva póliza, aseguradora y vigencia');
      return;
    }
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.guardarDocumento({
        if (widget.doc != null) 'id': widget.doc!['id'],
        'unidad_id': widget.unidadId,
        'tipo': _tipo,
        'descripcion': _descripcion.text,
        'folio': _folio.text,
        'vence': _vence,
        'notas': _notas.text,
      }),
      exito: 'Documento guardado',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _enviando = false);
    }
  }

  Future<void> _borrar() async {
    final seguro = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('¿Borrar el documento?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (seguro != true || !mounted) return;
    if (await intentar(context, () => DatosTaller.borrarDocumento(widget.doc!['id'] as String), exito: 'Documento borrado') &&
        mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.doc == null ? 'Agregar documento' : 'Documento'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              initialValue: _tipo,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Tipo'),
              items: [
                for (final e in tiposDocumento.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _tipo = v!),
            ),
            if (_tipo == 'otro' || esSeguro(_tipo)) ...[
              const SizedBox(height: 12),
              TextField(
                  controller: _descripcion,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: esSeguro(_tipo) ? 'Aseguradora (empresa) *' : '¿Qué documento es? *')),
            ],
            const SizedBox(height: 12),
            TextField(
                controller: _folio,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                    labelText: esSeguro(_tipo) ? 'Número de póliza *' : esTag(_tipo) ? 'Número de TAG' : 'Folio o número')),
            const SizedBox(height: 12),
            CampoFecha(
                etiqueta: esSeguro(_tipo) ? 'Vigencia *' : 'Vence', valor: _vence, alCambiar: (v) => setState(() => _vence = v)),
            const SizedBox(height: 12),
            TextField(controller: _notas, decoration: const InputDecoration(labelText: 'Notas')),
          ]),
        ),
      ),
      actions: [
        if (widget.doc != null) TextButton(onPressed: _enviando ? null : _borrar, child: const Text('Borrar')),
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Alta / edición
// ---------------------------------------------------------------------------
class UnidadFormScreen extends StatefulWidget {
  final Fila? datos;
  const UnidadFormScreen({super.key, this.datos});

  @override
  State<UnidadFormScreen> createState() => _UnidadFormScreenState();
}

class _UnidadFormScreenState extends State<UnidadFormScreen> {
  final _form = GlobalKey<FormState>();
  late String _tipo = widget.datos?['tipo'] as String? ?? 'tractocamion';
  late String? _fechaCompra = widget.datos?['fecha_compra'] as String?;
  late String _servicio = widget.datos?['servicio'] as String? ?? 'nacional';
  late String? _linea = widget.datos?['empresa_id'] as String?;
  late final Future<List<Fila>> _lineas = DatosTaller.lineasGrupo().catchError((_) => <Fila>[]);
  final _c = <String, TextEditingController>{};
  bool _enviando = false;

  TextEditingController _campo(String k) =>
      _c.putIfAbsent(k, () => TextEditingController(text: widget.datos?[k]?.toString() ?? ''));

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  num? _numero(String k) {
    final t = _campo(k).text.replaceAll(',', '').trim();
    return t.isEmpty ? null : num.tryParse(t);
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) {
      avisar(context, 'Revisa los campos marcados en rojo');
      return;
    }
    setState(() => _enviando = true);
    final p = <String, dynamic>{
      if (widget.datos != null) 'id': widget.datos!['id'],
      'tipo': _tipo,
      for (final k in ['numero', 'placas', 'vin', 'marca', 'modelo', 'motor', 'transmision', 'notas']) k: _campo(k).text,
      'anio': _numero('anio'),
      'capacidad_tanque_l': _numero('capacidad_tanque_l'),
      'km_actual': _numero('km_actual'),
      'fecha_compra': _fechaCompra,
      'servicio': _servicio,
      'empresa_id': _linea,
    };
    String? id;
    final ok = await intentar(context, () async => id = await DatosTaller.guardarUnidad(p), exito: 'Unidad guardada');
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, widget.datos == null ? id : true);
    } else {
      setState(() => _enviando = false);
    }
  }

  String? _validarNumero(String? v, {int? min, int? max, bool entero = false}) {
    final t = (v ?? '').replaceAll(',', '').trim();
    if (t.isEmpty) return null;
    final n = entero ? int.tryParse(t) : num.tryParse(t);
    if (n == null) return 'Solo números';
    if (min != null && n < min) return 'Mínimo $min';
    if (max != null && n > max) return 'Máximo $max';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final nueva = widget.datos == null;
    Widget campo(String k, String etiqueta,
            {bool mayusculas = false, TextInputType? teclado, String? Function(String?)? validar, int lineas = 1}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            controller: _campo(k),
            decoration: InputDecoration(labelText: etiqueta),
            textCapitalization: mayusculas ? TextCapitalization.characters : TextCapitalization.sentences,
            keyboardType: teclado,
            validator: validar,
            maxLines: lineas,
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(nueva ? 'Nueva unidad' : 'Editar ${widget.datos!['numero']}')),
      body: Form(
        key: _form,
        child: Angosto(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'tractocamion', label: Text('Tracto'), icon: Icon(Icons.local_shipping)),
                  ButtonSegment(value: 'caja', label: Text('Caja'), icon: Icon(Icons.rv_hookup)),
                ],
                selected: {_tipo},
                onSelectionChanged: (s) => setState(() => _tipo = s.first),
              ),
              const SizedBox(height: 16),
              campo('numero', 'Número económico *',
                  mayusculas: true, validar: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null),
              if (nueva)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('Si la unidad ya pasó por caseta con ese número, se usa el mismo registro.',
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              FutureBuilder<List<Fila>>(
                future: _lineas,
                builder: (context, snap) {
                  final lineas = snap.data ?? const <Fila>[];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DropdownButtonFormField<String?>(
                      key: ValueKey(lineas.length),
                      initialValue: lineas.any((l) => l['id'] == _linea) ? _linea : null,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Línea'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('La de STX (por omisión)')),
                        for (final l in lineas)
                          DropdownMenuItem<String?>(
                            value: l['id'] as String,
                            child: Text('${l['nombre']}${switch (l['grupo']) {
                              'excepcion' => '  · excepción',
                              'permisionario' => '  · permisionario',
                              _ => '',
                            }}'),
                          ),
                      ],
                      onChanged: (v) => setState(() => _linea = v),
                    ),
                  );
                },
              ),
              const Text('Servicio'),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: [for (final e in serviciosUnidad.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                selected: {_servicio},
                onSelectionChanged: (v) => setState(() => _servicio = v.first),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 12),
                child: Text(
                    _servicio == 'b1_transfer'
                        ? 'Pide aseguranza MX y USA, TAG Puente Colombia, Laredo Expo, Laredo Impo y ANAM.'
                        : 'Pide aseguranza MX (póliza, aseguradora y vigencia).',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
              campo('placas', 'Placas', mayusculas: true),
              campo('vin', 'VIN / número de serie', mayusculas: true),
              campo('marca', 'Marca'),
              campo('modelo', 'Modelo'),
              campo('anio', 'Año',
                  teclado: TextInputType.number, validar: (v) => _validarNumero(v, min: 1950, max: 2100, entero: true)),
              if (_tipo == 'tractocamion') ...[
                campo('motor', 'Motor'),
                campo('transmision', 'Transmisión'),
                campo('capacidad_tanque_l', 'Capacidad del tanque (litros)',
                    teclado: TextInputType.number, validar: (v) => _validarNumero(v, min: 1)),
                campo('km_actual', 'Kilometraje actual (km)',
                    teclado: TextInputType.number, validar: (v) => _validarNumero(v, min: 0)),
              ],
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: CampoFecha(
                    etiqueta: 'Fecha de compra', valor: _fechaCompra, alCambiar: (v) => setState(() => _fechaCompra = v)),
              ),
              campo('notas', 'Notas', lineas: 3),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _enviando ? null : _guardar,
                icon: _enviando
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.save_outlined),
                label: const Text('Guardar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
