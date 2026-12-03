import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/cola.dart';
import '../data/repositorio.dart';
import '../data/tiempo_real.dart';
import '../models/perfil.dart';
import '../util.dart';

enum TipoAcceso {
  empleado('Personal', 'empleado', Icons.badge_outlined),
  visitante('Visitantes y mecánicos', 'visitante', Icons.engineering_outlined),
  vehiculo('Vehículo particular', 'vehiculo_particular', Icons.directions_car_outlined);

  final String titulo;
  final String clave;
  final IconData icono;
  const TipoAcceso(this.titulo, this.clave, this.icono);
}

/// Entradas y salidas de empleados, visitantes y vehículos particulares.
class AccesosScreen extends StatefulWidget {
  final TipoAcceso tipo;
  final Perfil perfil;
  const AccesosScreen({super.key, required this.tipo, required this.perfil});

  @override
  State<AccesosScreen> createState() => _AccesosScreenState();
}

class _AccesosScreenState extends State<AccesosScreen> {
  final _repo = Repositorio();
  final _busqueda = TextEditingController();
  late Future<(List<PersonaDentro>, List<Empleado>)> _datos = _cargar();

  Future<(List<PersonaDentro>, List<Empleado>)> _cargar() async {
    final dentro = (await _repo.personasDentro()).where((p) => p.tipo == widget.tipo.clave).toList();
    final empleados = widget.tipo == TipoAcceso.empleado ? await _repo.empleados() : <Empleado>[];
    return (dentro, empleados);
  }

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  EscuchaCambios? _escucha;

  @override
  void initState() {
    super.initState();
    try {
      _escucha = EscuchaCambios('accesos', ['accesos'], () {
        if (mounted) _recargar();
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _escucha?.cerrar();
    _busqueda.dispose();
    super.dispose();
  }

  /// Pide la verificación de seguridad y registra el acceso.
  Future<void> _registrar({
    required String sentido,
    required String titulo,
    required String detalle,
    Map<String, dynamic> datos = const {},
  }) async {
    final observaciones = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _HojaVerificacion(titulo: titulo, detalle: detalle, sentido: sentido),
    );
    if (observaciones == null || !mounted) return;
    final id = const Uuid().v4();
    final payload = {
      'id': id,
      'tipo': widget.tipo.clave,
      'sentido': sentido,
      'verificado': true,
      if (observaciones.isNotEmpty) 'observaciones': observaciones,
      'fecha_local': DateTime.now().toUtc().toIso8601String(),
      ...datos,
    };
    await _enviar(payload, '${sentido == 'entrada' ? 'Entrada' : 'Salida'} registrada');
  }

  Future<void> _enviar(Map<String, dynamic> payload, String exito) async {
    // Reintenta con el mismo id si falla: el servidor no duplica.
    while (true) {
      try {
        await _repo.registrarAcceso(payload);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(exito)));
        _recargar();
        return;
      } catch (e) {
        if (!mounted) return;
        if (esErrorDeRed(e)) {
          await ColaEnvios.instancia.agregar(RegistroPendiente(
            id: payload['id'] as String,
            tipo: 'acceso',
            descripcion: '$exito (sin conexión): ${widget.tipo.titulo}',
            payload: payload,
          ));
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Sin conexión: quedó guardado en el teléfono y se enviará solo'),
          ));
          return;
        }
        final reintentar = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('No se pudo registrar'),
            content: Text(mensajeDeError(e)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Reintentar')),
            ],
          ),
        );
        if (reintentar != true) return;
      }
    }
  }

  Future<void> _nuevaEntrada() async {
    final datos = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => _FormularioEntrada(tipo: widget.tipo)),
    );
    if (datos == null) return;
    final etiqueta = widget.tipo == TipoAcceso.vehiculo ? 'Conductor' : 'Visitante';
    final acomp = (datos['acompanantes'] as List?)?.cast<String>() ?? const [];
    await _registrar(
      sentido: 'entrada',
      titulo: 'Entrada de ${datos['nombre']}',
      detalle: '$etiqueta: ${datos['nombre']}\nEmpresa: ${datos['empresa']}'
          '${acomp.isEmpty ? '' : '\nAcompañantes: ${acomp.join(', ')}'}',
      datos: datos,
    );
  }

  Future<void> _agregarEmpleado() async {
    final nombre = TextEditingController();
    final numero = TextEditingController();
    final depto = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Agregar empleado'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: nombre, textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nombre completo *')),
          const SizedBox(height: 12),
          TextField(controller: numero, decoration: const InputDecoration(labelText: 'No. de empleado')),
          const SizedBox(height: 12),
          TextField(controller: depto, textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Departamento')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Agregar')),
        ],
      ),
    );
    if (ok == true && nombre.text.trim().isNotEmpty) {
      try {
        await _repo.agregarEmpleado(nombre.text, numero: numero.text, departamento: depto.text);
        _recargar();
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
      }
    }
    // Se liberan después de que termine la animación de cierre del diálogo
    Future.delayed(const Duration(seconds: 1), () {
      for (final c in [nombre, numero, depto]) {
        c.dispose();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final esEmpleado = widget.tipo == TipoAcceso.empleado;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.tipo.titulo),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      floatingActionButton: esEmpleado
          ? (widget.perfil.rol == Rol.admin
              ? FloatingActionButton.extended(
                  onPressed: _agregarEmpleado, icon: const Icon(Icons.person_add), label: const Text('Empleado'))
              : null)
          : FloatingActionButton.extended(
              onPressed: _nuevaEntrada, icon: const Icon(Icons.login), label: const Text('Registrar entrada')),
      body: FutureBuilder<(List<PersonaDentro>, List<Empleado>)>(
        future: _datos,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(mensajeDeError(snap.error!))));
          }
          final (dentro, empleados) = snap.data!;
          return esEmpleado ? _listaEmpleados(dentro, empleados) : _listaDentro(dentro);
        },
      ),
    );
  }

  Widget _listaDentro(List<PersonaDentro> dentro) {
    final tema = Theme.of(context);
    if (dentro.isEmpty) {
      return Center(child: Text('No hay ${widget.tipo == TipoAcceso.vehiculo ? 'vehículos particulares' : 'visitantes'} dentro de STX'));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
      children: [
        Text('Dentro de STX ahora: ${dentro.length}', style: tema.textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final p in dentro)
          Card(
            child: ListTile(
              leading: Icon(widget.tipo.icono),
              title: Text(p.nombre),
              subtitle: Text([
                if (p.empresa != null) p.empresa!,
                if (p.acompanantes.isNotEmpty) 'Acompañantes: ${p.acompanantes.join(', ')}',
                'Entró ${hora(p.horaEntrada)} · hace ${duracionDesde(p.horaEntrada)}',
              ].join('\n')),
              isThreeLine: p.acompanantes.isNotEmpty || p.empresa != null,
              trailing: FilledButton.tonal(
                onPressed: () => _registrar(
                  sentido: 'salida',
                  titulo: 'Salida de ${p.nombre}',
                  detalle: [
                    if (p.empresa != null) 'Empresa: ${p.empresa}',
                    if (p.acompanantes.isNotEmpty) 'Acompañantes: ${p.acompanantes.join(', ')}',
                    'Entró a las ${hora(p.horaEntrada)}',
                  ].join('\n'),
                  datos: {'entrada_id': p.entradaId},
                ),
                child: const Text('Salida'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _listaEmpleados(List<PersonaDentro> dentro, List<Empleado> empleados) {
    final adentro = {for (final p in dentro) if (p.empleadoId != null) p.empleadoId!: p};
    final q = _busqueda.text.trim().toLowerCase();
    final lista = empleados
        .where((e) => e.nombre.toLowerCase().contains(q) || (e.numero ?? '').toLowerCase().contains(q))
        .toList()
      ..sort((a, b) {
        final da = adentro.containsKey(a.id), db = adentro.containsKey(b.id);
        return da == db ? a.nombre.compareTo(b.nombre) : (da ? -1 : 1);
      });

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _busqueda,
            decoration: const InputDecoration(labelText: 'Buscar empleado', prefixIcon: Icon(Icons.search)),
            onChanged: (_) => setState(() {}),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Dentro: ${adentro.length} de ${empleados.length}'),
          ),
        ),
        Expanded(
          child: empleados.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(widget.perfil.rol == Rol.admin
                        ? 'No hay empleados. Agrégalos con el botón "Empleado".'
                        : 'No hay empleados registrados. Pide al administrador que los agregue.',
                        textAlign: TextAlign.center),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                  children: [
                    for (final e in lista)
                      Card(
                        child: ListTile(
                          leading: Icon(Icons.circle, size: 14,
                              color: adentro.containsKey(e.id) ? Colors.green : Colors.grey),
                          title: Text(e.nombre),
                          subtitle: Text([
                            if (e.numero != null) 'No. ${e.numero}',
                            if (e.departamento != null) e.departamento!,
                            adentro.containsKey(e.id)
                                ? 'Dentro desde ${hora(adentro[e.id]!.horaEntrada)}'
                                : 'Fuera',
                          ].join(' · ')),
                          trailing: adentro.containsKey(e.id)
                              ? FilledButton.tonal(
                                  onPressed: () => _registrar(
                                    sentido: 'salida',
                                    titulo: 'Salida de ${e.nombre}',
                                    detalle: 'Entró a las ${hora(adentro[e.id]!.horaEntrada)}',
                                    datos: {'empleado_id': e.id},
                                  ),
                                  child: const Text('Salida'),
                                )
                              : FilledButton(
                                  onPressed: () => _registrar(
                                    sentido: 'entrada',
                                    titulo: 'Entrada de ${e.nombre}',
                                    detalle: [if (e.departamento != null) e.departamento!].join(),
                                    datos: {'empleado_id': e.id},
                                  ),
                                  child: const Text('Entrada'),
                                ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Confirmación con verificación de seguridad simple. Devuelve las observaciones.
class _HojaVerificacion extends StatefulWidget {
  final String titulo;
  final String detalle;
  final String sentido;
  const _HojaVerificacion({required this.titulo, required this.detalle, required this.sentido});

  @override
  State<_HojaVerificacion> createState() => _HojaVerificacionState();
}

class _HojaVerificacionState extends State<_HojaVerificacion> {
  bool _revisado = false;
  final _obs = TextEditingController();

  @override
  void dispose() {
    _obs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.titulo, style: tema.textTheme.titleLarge),
          if (widget.detalle.isNotEmpty) ...[const SizedBox(height: 8), Text(widget.detalle)],
          const SizedBox(height: 12),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _revisado,
            onChanged: (v) => setState(() => _revisado = v ?? false),
            title: const Text('Verificación de seguridad realizada'),
            subtitle: const Text('Se revisó a la persona / vehículo según el procedimiento de STX'),
          ),
          TextField(
            controller: _obs,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Observaciones (opcional)'),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _revisado ? () => Navigator.pop(context, _obs.text.trim()) : null,
            icon: const Icon(Icons.check),
            label: Text(widget.sentido == 'entrada' ? 'Registrar entrada' : 'Registrar salida'),
          ),
        ],
      ),
    );
  }
}

/// Datos de entrada de un visitante o vehículo particular.
class _FormularioEntrada extends StatefulWidget {
  final TipoAcceso tipo;
  const _FormularioEntrada({required this.tipo});

  @override
  State<_FormularioEntrada> createState() => _FormularioEntradaState();
}

class _FormularioEntradaState extends State<_FormularioEntrada> {
  final _form = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _empresa = TextEditingController();
  final List<TextEditingController> _acompanantes = [];

  bool get _esVehiculo => widget.tipo == TipoAcceso.vehiculo;

  @override
  void dispose() {
    for (final c in [_nombre, _empresa, ..._acompanantes]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_esVehiculo ? 'Entrada de vehículo particular' : 'Entrada de visitante')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _nombre,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: _esVehiculo ? 'Nombre del conductor *' : 'Nombre del visitante *'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _empresa,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: _esVehiculo ? 'Empresa *' : 'Línea o empresa que lo envía *'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
            ),
            if (_esVehiculo) ...[
              const SizedBox(height: 24),
              Text('Acompañantes', style: Theme.of(context).textTheme.titleMedium),
              for (final (i, c) in _acompanantes.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TextFormField(
                    controller: c,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'Acompañante ${i + 1}',
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _acompanantes.removeAt(i).dispose()),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => setState(() => _acompanantes.add(TextEditingController())),
                icon: const Icon(Icons.person_add_alt),
                label: const Text('Agregar acompañante'),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () {
                if (!_form.currentState!.validate()) return;
                Navigator.pop(context, {
                  'nombre': _nombre.text.trim(),
                  'empresa': _empresa.text.trim(),
                  if (_esVehiculo)
                    'acompanantes': [
                      for (final c in _acompanantes)
                        if (c.text.trim().isNotEmpty) c.text.trim(),
                    ],
                });
              },
              child: const Text('Continuar'),
            ),
          ],
        ),
      ),
    );
  }
}
