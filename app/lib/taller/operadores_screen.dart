import 'package:flutter/material.dart';

import 'asignacion.dart';
import 'comun.dart';
import 'datos_taller.dart';

/// Operadores de STX: alta, edición, baja y reactivación.
class OperadoresScreen extends StatefulWidget {
  final bool puedeEditar;
  const OperadoresScreen({super.key, required this.puedeEditar});

  @override
  State<OperadoresScreen> createState() => _OperadoresScreenState();
}

class _OperadoresScreenState extends State<OperadoresScreen> {
  late Future<List<Fila>> _lista = DatosTaller.operadores();
  String _buscar = '';
  bool _verBajas = false;

  void _recargar() => setState(() { _lista = DatosTaller.operadores(); });

  Future<void> _formulario([Fila? o]) async {
    Fila? datos;
    List<Fila> lineas;
    try {
      if (o != null) datos = await DatosTaller.operadorCompleto(o['id'] as String);
      lineas = await DatosTaller.lineasGrupo();
    } catch (e) {
      if (mounted) await intentar(context, () => Future.error(e));
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogoOperador(datos: datos, lineas: lineas));
    if (ok == true) _recargar();
  }

  Future<void> _opciones(Fila o) async {
    if (!widget.puedeEditar) return;
    final activo = o['activo'] == true;
    final accion = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (s) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text('${o['nombre']}', style: Theme.of(context).textTheme.titleMedium)),
        if (activo)
          ListTile(
            leading: const Icon(Icons.local_shipping_outlined),
            title: Text(o['unidad_asignada'] == null ? 'Asignar unidad' : 'Cambiar unidad (tiene la ${o['unidad_asignada']})'),
            onTap: () => Navigator.pop(s, 'unidad'),
          ),
        ListTile(
            leading: const Icon(Icons.history),
            title: const Text('Historial de unidades'),
            onTap: () => Navigator.pop(s, 'historial')),
        ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Editar datos'),
            onTap: () => Navigator.pop(s, 'editar')),
        ListTile(
          leading: Icon(activo ? Icons.person_off_outlined : Icons.person_add_alt, color: activo ? Colors.red : Colors.green),
          title: Text(activo ? 'Dar de baja' : 'Reactivar'),
          subtitle: activo ? const Text('Deja de aparecer en caseta; su historial se conserva') : null,
          onTap: () => Navigator.pop(s, 'baja'),
        ),
        const SizedBox(height: 8),
      ]),
    );
    if (!mounted || accion == null) return;
    if (accion == 'editar') return _formulario(o);
    if (accion == 'unidad') {
      if (await cambiarUnidadDeOperador(context, o)) _recargar();
      return;
    }
    if (accion == 'historial') {
      return verHistorialAsignaciones(context, operadorId: o['id'] as String, titulo: 'Unidades de ${o['nombre']}');
    }
    final id = o['id'] as String;
    if (activo) {
      final motivo = await pedirMotivo(context, 'Dar de baja a ${o['nombre']}', ayuda: 'Motivo (renuncia, despido…)');
      if (motivo == null || !mounted) return;
      if (await intentar(context, () => DatosTaller.bajaOperador(id, motivo), exito: 'Operador dado de baja')) _recargar();
    } else {
      if (await intentar(context, () => DatosTaller.reactivarOperador(id), exito: 'Operador reactivado')) _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Operadores de STX'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      floatingActionButton: widget.puedeEditar
          ? FloatingActionButton.extended(
              onPressed: () => _formulario(), icon: const Icon(Icons.person_add), label: const Text('Nuevo operador'))
          : null,
      body: FutureBuilder<List<Fila>>(
        future: _lista,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todos = snap.data!;
          final q = _buscar.trim().toUpperCase();
          final lista = todos
              .where((o) =>
                  (_verBajas || o['activo'] == true) &&
                  (q.isEmpty ||
                      [o['nombre'], o['numero_empleado'], o['telefono'], o['empresa'], tiposOperador[o['tipo_operador']]]
                          .any((x) => (x ?? '').toString().toUpperCase().contains(q))))
              .toList();
          final bajas = todos.where((o) => o['activo'] != true).length;
          return Angosto(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                TextField(
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar por nombre, número o línea'),
                  onChanged: (v) => setState(() => _buscar = v),
                ),
                if (bajas > 0)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Mostrar dados de baja ($bajas)'),
                    value: _verBajas,
                    onChanged: (v) => setState(() => _verBajas = v),
                  ),
                const SizedBox(height: 8),
                if (lista.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(todos.isEmpty ? 'Aún no hay operadores registrados.' : 'Ningún operador coincide.',
                        textAlign: TextAlign.center),
                  ),
                for (final o in lista)
                  Card(
                    child: ListTile(
                      onTap: () => _opciones(o),
                      leading: CircleAvatar(
                        backgroundColor: o['activo'] == true ? const Color(0xFF00838F) : Colors.grey,
                        foregroundColor: Colors.white,
                        child: const Icon(Icons.person),
                      ),
                      title: Text('${o['nombre']}',
                          style: TextStyle(decoration: o['activo'] == true ? null : TextDecoration.lineThrough)),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(spacing: 6, runSpacing: 4, children: [
                          if (o['unidad_asignada'] != null)
                            Etiqueta('Unidad ${o['unidad_asignada']}', const Color(0xFF1565C0), icono: Icons.local_shipping)
                          else if (o['activo'] == true)
                            const Etiqueta('Sin unidad', Colors.grey, icono: Icons.link_off),
                          Etiqueta(tiposOperador[o['tipo_operador']] ?? 'Nacional', const Color(0xFF5E35B1)),
                          if (o['empresa'] != null) Text('${o['empresa']}'),
                          if (o['numero_empleado'] != null) Text('· No. ${o['numero_empleado']}'),
                          if (o['telefono'] != null) Text('· ${o['telefono']}'),
                          if (o['activo'] != true) Etiqueta('BAJA: ${o['baja_motivo'] ?? ''}', Colors.grey),
                          if (o['activo'] == true) ..._etiquetasDocumentos(o),
                          if (o['ultima_unidad'] != null && o['unidad_asignada'] == null)
                            Text('· Última unidad ${o['ultima_unidad']} (${fechaCorta(o['ultimo_movimiento_fecha'] as String?)})'),
                        ]),
                      ),
                      trailing: widget.puedeEditar ? const Icon(Icons.more_vert) : null,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Vencidos, por vencer y sin fecha (licencia, examen médico y, en B1/transfer, visa, FAST y gafete).
List<Widget> _etiquetasDocumentos(Fila o) {
  final docs = [for (final d in (o['documentos'] as List? ?? const [])) Map<String, dynamic>.from(d as Map)];
  List<String> de(String estado) => [for (final d in docs) if (d['estado'] == estado) '${d['documento']}'];
  final vencidos = de('vencido'), porVencer = de('por_vencer'), sinFecha = de('sin_fecha');
  return [
    if (vencidos.isNotEmpty)
      Etiqueta('Vencido: ${vencidos.join(', ')}', colorEstadoDocumento('vencido'), icono: Icons.error_outline),
    if (porVencer.isNotEmpty)
      Etiqueta('Por vencer: ${porVencer.join(', ')}', colorEstadoDocumento('por_vencer'), icono: Icons.schedule),
    if (sinFecha.isNotEmpty)
      Etiqueta('Sin fecha: ${sinFecha.join(', ')}', colorEstadoDocumento('sin_fecha'), icono: Icons.badge_outlined),
  ];
}

class _DialogoOperador extends StatefulWidget {
  final Fila? datos;
  final List<Fila> lineas;
  const _DialogoOperador({this.datos, required this.lineas});

  @override
  State<_DialogoOperador> createState() => _DialogoOperadorState();
}

class _DialogoOperadorState extends State<_DialogoOperador> {
  final _form = GlobalKey<FormState>();
  final _c = <String, TextEditingController>{};
  late String _tipo = widget.datos?['tipo_operador'] as String? ?? 'nacional';
  late String? _linea = widget.datos?['empresa_id'] as String?;
  late final _fechas = <String, String?>{
    for (final k in ['licencia_vence', 'examen_medico_vence', 'visa_vence', 'fast_vence', 'gafete_anam_vence'])
      k: widget.datos?[k] as String?,
  };
  bool _enviando = false;

  bool get _cruza => _tipo == 'b1' || _tipo == 'transfer';

  TextEditingController _campo(String k) =>
      _c.putIfAbsent(k, () => TextEditingController(text: widget.datos?[k] as String?));

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.guardarOperador({
        if (widget.datos != null) 'id': widget.datos!['id'],
        'tipo_operador': _tipo,
        'empresa_id': _linea,
        for (final k in ['nombre', 'numero_empleado', 'telefono', 'rfc', 'direccion', 'licencia', 'visa', 'fast', 'gafete_anam'])
          k: _campo(k).text,
        ..._fechas,
      }),
      exito: 'Operador guardado',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _enviando = false);
    }
  }

  Widget _texto(String k, String etiqueta,
          {bool mayusculas = false, TextInputType? teclado, String? Function(String?)? validar, String? ayuda}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          controller: _campo(k),
          keyboardType: teclado,
          textCapitalization: mayusculas ? TextCapitalization.characters : TextCapitalization.words,
          decoration: InputDecoration(labelText: etiqueta, helperText: ayuda),
          validator: validar,
        ),
      );

  /// Número del documento y su vigencia, en una tarjeta.
  Widget _documento(String titulo, IconData icono, {String? numero, required String vence}) => Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(icono, size: 20, color: colorEstadoDocumento(_estado(_fechas[vence]))),
              const SizedBox(width: 8),
              Expanded(child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600))),
            ]),
            const SizedBox(height: 8),
            if (numero != null) _texto(numero, 'Número', mayusculas: true),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CampoFecha(etiqueta: 'Vigencia', valor: _fechas[vence], alCambiar: (v) => setState(() => _fechas[vence] = v)),
            ),
          ]),
        ),
      );

  static String _estado(String? vence) {
    final d = vence == null ? null : DateTime.tryParse(vence);
    if (d == null) return 'sin_fecha';
    final hoy = DateTime.now();
    if (d.isBefore(DateTime(hoy.year, hoy.month, hoy.day))) return 'vencido';
    if (d.difference(hoy).inDays <= 30) return 'por_vencer';
    return 'vigente';
  }

  @override
  Widget build(BuildContext context) {
    String? obligatorio(String? v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null;
    final tema = Theme.of(context);
    return AlertDialog(
      title: Text(widget.datos == null ? 'Nuevo operador' : 'Editar operador'),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: [for (final e in tiposOperador.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                  selected: {_tipo},
                  onSelectionChanged: (v) => setState(() => _tipo = v.first),
                ),
              ),
              const SizedBox(height: 16),
              _texto('nombre', 'Nombre completo *', validar: obligatorio),
              _texto('numero_empleado', _tipo == 'permisionario' ? 'Número de empleado' : 'Número de empleado *',
                  mayusculas: true,
                  ayuda: 'Con esto entrará a la app de operadores',
                  validar: _tipo == 'permisionario' ? null : obligatorio),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<String?>(
                  initialValue: widget.lineas.any((l) => l['id'] == _linea) ? _linea : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Línea'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('La de STX (por omisión)')),
                    for (final l in widget.lineas) DropdownMenuItem<String?>(value: l['id'] as String, child: Text('${l['nombre']}')),
                  ],
                  onChanged: (v) => setState(() => _linea = v),
                ),
              ),
              _texto('telefono', 'Teléfono', teclado: TextInputType.phone),
              _texto('rfc', 'RFC', mayusculas: true, validar: (v) {
                final t = (v ?? '').replaceAll(' ', '').toUpperCase();
                return t.isEmpty || RegExp(r'^[A-ZÑ&]{3,4}[0-9]{6}[A-Z0-9]{3}$').hasMatch(t) ? null : 'RFC no válido';
              }),
              _texto('direccion', 'Dirección'),
              const SizedBox(height: 4),
              Text('Documentos', style: tema.textTheme.titleSmall),
              const SizedBox(height: 8),
              _documento('Licencia federal', Icons.badge_outlined, numero: 'licencia', vence: 'licencia_vence'),
              _documento('Examen médico', Icons.medical_services_outlined, vence: 'examen_medico_vence'),
              if (_cruza) ...[
                _documento('Visa', Icons.flight_outlined, numero: 'visa', vence: 'visa_vence'),
                _documento('FAST', Icons.credit_card, numero: 'fast', vence: 'fast_vence'),
                _documento('Gafete ANAM', Icons.contact_mail_outlined, numero: 'gafete_anam', vence: 'gafete_anam_vence'),
              ],
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}
