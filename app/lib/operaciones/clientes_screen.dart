import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import '../util.dart';
import 'datos_ops.dart';
import 'tarifas_screen.dart';

/// Al crear un servicio con un cliente que no está en el catálogo: pregunta si se agrega.
/// Regresa false si el usuario cancela (no se guarda el servicio).
Future<bool> preguntarAltaCliente(BuildContext context, FuenteOps fuente, String nombre, List<Map> catalogo) async {
  final n = nombre.trim().toUpperCase();
  if (n.isEmpty || !FuenteOps.comercial) return true;
  if (catalogo.any((c) => '${c['nombre']}'.trim().toUpperCase() == n)) return true;
  final r = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Cliente nuevo'),
      content: Text('"$n" no está en el catálogo de clientes. ¿Lo agrego? Después puedes completar sus datos y tarifas.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
        TextButton(onPressed: () => Navigator.pop(c, 'no'), child: const Text('No, solo este servicio')),
        FilledButton(onPressed: () => Navigator.pop(c, 'si'), child: const Text('Agregar')),
      ],
    ),
  );
  if (r == null) return false;
  if (r == 'si' && context.mounted) {
    await intentar(context, () => fuente.guardarCliente({'nombre': n}), exito: 'Cliente agregado al catálogo');
  }
  return true;
}

/// Catálogo de clientes: servicio a cliente los da de alta uno a uno.
class ClientesScreen extends StatefulWidget {
  final FuenteOps fuente;
  const ClientesScreen({super.key, this.fuente = const FuenteOps()});

  @override
  State<ClientesScreen> createState() => _ClientesScreenState();
}

class _ClientesScreenState extends State<ClientesScreen> {
  late Future<List<Fila>> _datos = widget.fuente.clientes();
  String _q = '';
  bool _inactivos = false;
  String? _elegido; // PC: cliente abierto a la derecha

  void _recargar() {
    setState(() {
      _datos = widget.fuente.clientes();
    });
  }

  Future<void> _abrir(Widget w) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => w));
    if (mounted) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Clientes'),
        actions: [
          IconButton(
            tooltip: 'Tarifas',
            icon: const Icon(Icons.request_quote_outlined),
            onPressed: () => _abrir(TarifasScreen(fuente: widget.fuente)),
          ),
          IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar),
        ],
      ),
      floatingActionButton: FuenteOps.comercial
          ? FloatingActionButton.extended(
              onPressed: () => _abrir(EditarClienteScreen(fuente: widget.fuente)),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Cliente'),
            )
          : null,
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final q = _q.trim().toUpperCase();
          final todos = snap.data!;
          final lista = [
            for (final c in todos)
              if ((_inactivos || c['activo'] != false) &&
                  (q.isEmpty || '${c['nombre']} ${c['razon_social'] ?? ''} ${c['rfc'] ?? ''}'.toUpperCase().contains(q)))
                c
          ];
          return LayoutBuilder(builder: (context, caja) {
            final ancho = caja.maxWidth >= 1000;
            final panel = _lista(lista, todos, ancho);
            if (!ancho) return Angosto(child: panel);
            // PC: lista compacta a la izquierda y la ficha a la derecha
            return Row(children: [
              SizedBox(width: 380, child: panel),
              const VerticalDivider(width: 1),
              Expanded(
                child: _elegido == null
                    ? const Center(child: Text('Elige un cliente de la lista'))
                    : DetalleClienteScreen(
                        key: ValueKey(_elegido),
                        fuente: widget.fuente,
                        id: _elegido!,
                        alBorrar: () {
                          setState(() => _elegido = null);
                          _recargar();
                        },
                      ),
              ),
            ]);
          });
        },
      ),
    );
  }

  /// Buscador fijo arriba y la lista compacta con letra inicial (no hay que bajar tanto).
  Widget _lista(List<Fila> lista, List<Fila> todos, bool ancho) {
    final tema = Theme.of(context);
    String letra(Fila c) => texto(c['nombre']).isEmpty ? '#' : texto(c['nombre'])[0].toUpperCase();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Buscar cliente, razón social o RFC',
              suffixText: '${lista.length} de ${todos.length}'),
          onChanged: (v) => setState(() => _q = v),
        ),
      ),
      if (todos.any((c) => c['activo'] == false))
        SwitchListTile(
          dense: true,
          title: const Text('Mostrar inactivos'),
          value: _inactivos,
          onChanged: (v) => setState(() => _inactivos = v),
        ),
      Expanded(
        child: lista.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(32),
                child: Text('Sin clientes. Da de alta el primero con el botón "Cliente".', textAlign: TextAlign.center),
              )
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 96),
                itemCount: lista.length,
                itemBuilder: (_, i) {
                  final c = lista[i];
                  final nueva = i == 0 || letra(lista[i - 1]) != letra(c);
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (nueva)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                        child: Text(letra(c), style: tema.textTheme.labelLarge?.copyWith(color: tema.colorScheme.primary)),
                      ),
                    ListTile(
                      dense: true,
                      selected: ancho && _elegido == c['id'],
                      title: Text('${c['nombre']}', style: TextStyle(color: c['activo'] == false ? Colors.grey : null)),
                      subtitle: Text([
                        if (texto(c['razon_social']).isNotEmpty) texto(c['razon_social']),
                        '${c['servicios_30'] ?? 0} serv. (30 d)',
                        '${c['tarifas'] ?? 0} tarifas',
                      ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: ancho ? null : const Icon(Icons.chevron_right),
                      onTap: () => ancho
                          ? setState(() => _elegido = '${c['id']}')
                          : _abrir(DetalleClienteScreen(fuente: widget.fuente, id: '${c['id']}')),
                    ),
                  ]);
                },
              ),
      ),
    ]);
  }
}

/// Ficha del cliente: datos y contactos, tarifas y plantillas.
class DetalleClienteScreen extends StatefulWidget {
  final FuenteOps fuente;
  final String id;
  final VoidCallback? alBorrar; // PC (lista a la izquierda); en el teléfono cierra la ficha
  const DetalleClienteScreen({super.key, this.fuente = const FuenteOps(), required this.id, this.alBorrar});

  @override
  State<DetalleClienteScreen> createState() => _DetalleClienteScreenState();
}

class _DetalleClienteScreenState extends State<DetalleClienteScreen> {
  late Future<Fila> _datos = widget.fuente.cliente(widget.id);

  void _recargar() {
    setState(() {
      _datos = widget.fuente.cliente(widget.id);
    });
  }

  Future<void> _abrir(Widget w) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => w));
    if (mounted) _recargar();
  }

  Future<void> _borrar(Fila c) async {
    final ok = await confirmar(context,
        titulo: '¿Borrar ${c['nombre']}?',
        mensaje: 'Sale del catálogo junto con sus tarifas. Los viajes que ya tiene conservan el nombre del cliente.',
        boton: 'Borrar');
    if (!ok || !mounted) return;
    if (await intentar(context, () => widget.fuente.borrarCliente(widget.id), exito: 'Cliente borrado') && mounted) {
      if (widget.alBorrar != null) {
        widget.alBorrar!();
      } else {
        Navigator.pop(context);
      }
    }
  }

  List<Fila> _lista(Fila c, String k) => [for (final x in (c[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Fila>(
      future: _datos,
      builder: (context, snap) {
        final c = snap.data;
        return DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: Text(c == null ? 'Cliente' : '${c['nombre']}'),
              actions: [
                if (c != null && FuenteOps.comercial)
                  IconButton(
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _abrir(EditarClienteScreen(fuente: widget.fuente, inicial: c)),
                  ),
                if (c != null && FuenteOps.comercial)
                  IconButton(
                    tooltip: 'Borrar cliente',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _borrar(c),
                  ),
              ],
              bottom: const TabBar(isScrollable: true, tabs: [
                Tab(text: 'Datos'),
                Tab(text: 'Tarifas'),
                Tab(text: 'Plantillas'),
              ]),
            ),
            body: c == null
                ? EstadoCarga(snap: snap, reintentar: _recargar)
                : TabBarView(children: [_datosCliente(c), _tarifas(c), _plantillas(c)]),
          ),
        );
      },
    );
  }

  Widget _datosCliente(Fila c) {
    final tema = Theme.of(context);
    Widget dato(String t, Object? v) => v == null || '$v'.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 120, child: Text(t, style: tema.textTheme.bodySmall)),
              Expanded(child: SelectableText('$v')),
            ]),
          );
    final contactos = _lista(c, 'contactos');
    final lugares = [for (final l in (c['lugares_nombres'] as List? ?? const [])) '$l'];
    return Angosto(
      child: ListView(padding: const EdgeInsets.all(12), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              dato('Razón social', c['razon_social']),
              dato('RFC', c['rfc']),
              dato('WhatsApp', c['whatsapp']),
              dato('Correos estatus', c['correos']),
              dato('Dirección', c['direccion']),
              dato('Lugares', lugares.join(', ')),
              dato('Notas', c['notas']),
              if (c['activo'] == false) const Etiqueta('Inactivo', Colors.grey),
            ]),
          ),
        ),
        if (texto(c['instrucciones']).isNotEmpty)
          Card(
            color: const Color(0xFFFFF8E1),
            child: ListTile(
              leading: const Icon(Icons.info_outline, color: Color(0xFFEF6C00)),
              title: const Text('Instrucciones fijas'),
              subtitle: Text('${c['instrucciones']}'),
            ),
          ),
        const SizedBox(height: 8),
        Text('Contactos', style: tema.textTheme.titleSmall),
        if (contactos.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Sin contactos')),
        for (final k in contactos)
          Card(
            child: ListTile(
              leading: Icon(k['recibe_estatus'] == true ? Icons.mark_email_read_outlined : Icons.person_outline),
              title: Text([texto(k['nombre']), if (texto(k['puesto']).isNotEmpty) texto(k['puesto'])].join(' · ')),
              subtitle: Text([
                if (texto(k['telefono']).isNotEmpty) 'Tel. ${k['telefono']}',
                if (texto(k['whatsapp']).isNotEmpty) 'WhatsApp ${k['whatsapp']}',
                if (texto(k['correo']).isNotEmpty) texto(k['correo']),
                if (k['recibe_estatus'] == true) 'Recibe estatus',
              ].join(' · ')),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (texto(k['whatsapp']).isNotEmpty)
                  IconButton(
                    tooltip: 'WhatsApp',
                    icon: const Icon(Icons.chat_outlined),
                    onPressed: () => abrirWhatsApp(texto(k['whatsapp']), ''),
                  ),
                if (texto(k['telefono']).isNotEmpty)
                  IconButton(
                    tooltip: 'Llamar',
                    icon: const Icon(Icons.phone_outlined),
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: texto(k['telefono']))),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _tarifas(Fila c) {
    final t = _lista(c, 'lista_tarifas');
    return Scaffold(
      floatingActionButton: FuenteOps.comercial
          ? FloatingActionButton.small(
              tooltip: 'Agregar tarifa',
              onPressed: () async {
                if (await editarTarifa(context, widget.fuente, clienteId: widget.id) == true) _recargar();
              },
              child: const Icon(Icons.add),
            )
          : null,
      body: t.isEmpty
          ? const Center(child: Text('Sin tarifas. Agrégalas o importa el Excel de facturación en Tarifas.'))
          : ListView(padding: const EdgeInsets.all(12), children: [
              for (final x in t)
                Card(
                  child: ListTile(
                    title: Text(textoTarifa(x)),
                    subtitle: Text([
                      if (tarifaSinLugar(x)) 'Sin país, estado o ciudad: edítala',
                      if (x['flete'] != null) 'Carrier ${dinero(x['flete'], '${x['moneda']}')}',
                      if (x['cruce'] != null) 'Cruce ${dinero(x['cruce'], '${x['moneda']}')}',
                    ].join(' · ')),
                    onTap: !FuenteOps.comercial
                        ? null
                        : () async {
                            if (await editarTarifa(context, widget.fuente, clienteId: widget.id, inicial: x) == true) _recargar();
                          },
                  ),
                ),
            ]),
    );
  }

  Widget _plantillas(Fila c) {
    final p = _lista(c, 'lista_plantillas');
    if (p.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Sin plantillas. Se guardan desde el formulario de nuevo movimiento (menú ⋮ → Guardar como plantilla).',
              textAlign: TextAlign.center),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.all(12), children: [
      for (final x in p)
        Card(
          child: ListTile(
            leading: const Icon(Icons.bookmark_outline),
            title: Text('${x['nombre']}'),
            subtitle: Text(resumenPlantilla(Map<String, dynamic>.from(x['datos'] as Map? ?? const {}))),
            trailing: IconButton(
              tooltip: 'Borrar plantilla',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await intentar(context, () => widget.fuente.borrarPlantilla('${x['id']}'), exito: 'Plantilla borrada')) {
                  _recargar();
                }
              },
            ),
          ),
        ),
    ]);
  }

}

/// "Viaje nacional · BODEGA A → STX · Expo"
String resumenPlantilla(Fila d) => [
      tiposMovimiento[d['tipo']] ?? texto(d['tipo']),
      if (texto(d['origen']).isNotEmpty || texto(d['destino']).isNotEmpty) '${texto(d['origen'])} → ${texto(d['destino'])}',
      if (d['sentido'] != null) texto(d['sentido']).toUpperCase(),
      if (d['servicio_completo'] == true) 'Servicio completo',
      if (d['redondo'] == true) 'Redondo',
      if ((d['paradas'] as List? ?? const []).isNotEmpty) '${(d['paradas'] as List).length} stops',
    ].join(' · ');

/// Abre WhatsApp con el número (México si son 10 dígitos) y el texto.
Future<void> abrirWhatsApp(String numero, String mensaje) async {
  var n = numero.replaceAll(RegExp(r'[^0-9]'), '');
  if (n.length == 10) n = '52$n';
  await launchUrl(Uri.parse('https://wa.me/$n${mensaje.isEmpty ? '' : '?text=${Uri.encodeComponent(mensaje)}'}'),
      mode: LaunchMode.externalApplication);
}

/// Alta o edición de un cliente.
class EditarClienteScreen extends StatefulWidget {
  final FuenteOps fuente;
  final Fila? inicial;
  const EditarClienteScreen({super.key, this.fuente = const FuenteOps(), this.inicial});

  @override
  State<EditarClienteScreen> createState() => _EditarClienteScreenState();
}

class _Contacto {
  final nombre = TextEditingController();
  final puesto = TextEditingController();
  final telefono = TextEditingController();
  final whatsapp = TextEditingController();
  final correo = TextEditingController();
  bool estatus = false;

  _Contacto([Map? m]) {
    nombre.text = texto(m?['nombre']);
    puesto.text = texto(m?['puesto']);
    telefono.text = texto(m?['telefono']);
    whatsapp.text = texto(m?['whatsapp']);
    correo.text = texto(m?['correo']);
    estatus = m?['recibe_estatus'] == true;
  }

  Fila datos() => {
        'nombre': nombre.text.trim(),
        'puesto': puesto.text.trim(),
        'telefono': telefono.text.trim(),
        'whatsapp': whatsapp.text.trim(),
        'correo': correo.text.trim(),
        'recibe_estatus': estatus,
      };

  void dispose() {
    for (final c in [nombre, puesto, telefono, whatsapp, correo]) {
      c.dispose();
    }
  }
}

class _EditarClienteScreenState extends State<EditarClienteScreen> {
  late final _nombre = TextEditingController(text: texto(widget.inicial?['nombre']));
  late final _razon = TextEditingController(text: texto(widget.inicial?['razon_social']));
  late final _rfc = TextEditingController(text: texto(widget.inicial?['rfc']));
  late final _whatsapp = TextEditingController(text: texto(widget.inicial?['whatsapp']));
  late final _correos = TextEditingController(text: texto(widget.inicial?['correos']));
  late final _direccion = TextEditingController(text: texto(widget.inicial?['direccion']));
  late final _instrucciones = TextEditingController(text: texto(widget.inicial?['instrucciones']));
  late final _notas = TextEditingController(text: texto(widget.inicial?['notas']));
  late final List<_Contacto> _contactos = [
    for (final k in (widget.inicial?['contactos'] as List? ?? const [])) _Contacto(k as Map)
  ];
  late final Set<String> _lugares = {for (final l in (widget.inicial?['lugares'] as List? ?? const [])) '$l'};
  late bool _activo = widget.inicial?['activo'] as bool? ?? true;
  List<Fila> _catalogo = [];
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    widget.fuente.recursos(DateTime.now(), null).then((r) {
      if (mounted) {
        setState(() => _catalogo = [for (final l in (r['lugares'] as List? ?? const [])) Map<String, dynamic>.from(l as Map)]);
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [_nombre, _razon, _rfc, _whatsapp, _correos, _direccion, _instrucciones, _notas]) {
      c.dispose();
    }
    for (final k in _contactos) {
      k.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_nombre.text.trim().isEmpty) {
      avisar(context, 'Escribe el nombre del cliente');
      return;
    }
    setState(() => _guardando = true);
    final ok = await intentar(
      context,
      () => widget.fuente.guardarCliente({
        if (widget.inicial != null) 'id': widget.inicial!['id'],
        'nombre': _nombre.text,
        'razon_social': _razon.text,
        'rfc': _rfc.text,
        'whatsapp': _whatsapp.text,
        'correos': _correos.text,
        'direccion': _direccion.text,
        'instrucciones': _instrucciones.text,
        'notas': _notas.text,
        'contactos': [for (final k in _contactos) if (k.nombre.text.trim().isNotEmpty) k.datos()],
        'lugares': _lugares.toList(),
        'activo': _activo,
      }),
      exito: 'Cliente guardado',
    );
    if (!mounted) return;
    setState(() => _guardando = false);
    if (ok) Navigator.pop(context, true);
  }

  Future<void> _elegirLugar() async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ElegirLugar(lugares: [for (final l in _catalogo) if (!_lugares.contains(l['id'])) l]),
    );
    if (r != null) setState(() => _lugares.add(r));
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.inicial == null ? 'Nuevo cliente' : 'Editar ${widget.inicial!['nombre']}')),
      body: Angosto(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
          TextField(
            controller: _nombre,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Nombre del cliente *', helperText: 'Como se escribe en los servicios'),
          ),
          TextField(controller: _razon, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Razón social')),
          TextField(controller: _rfc, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'RFC / Tax ID')),
          TextField(
            controller: _whatsapp,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'WhatsApp del grupo o principal'),
          ),
          TextField(
            controller: _correos,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Correos para el estatus', helperText: 'Separados por coma'),
          ),
          TextField(controller: _direccion, decoration: const InputDecoration(labelText: 'Dirección fiscal u oficina')),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Text('Contactos', style: tema.textTheme.titleSmall)),
            TextButton.icon(
              onPressed: () => setState(() => _contactos.add(_Contacto())),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Agregar contacto'),
            ),
          ]),
          for (final k in _contactos)
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
                child: Column(children: [
                  Row(children: [
                    Expanded(
                      child: TextField(
                          controller: k.nombre,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(labelText: 'Nombre')),
                    ),
                    IconButton(
                      tooltip: 'Quitar contacto',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _contactos.remove(k)),
                    ),
                  ]),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Column(children: [
                      TextField(
                          controller: k.puesto,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(labelText: 'Puesto')),
                      Row(children: [
                        Expanded(
                            child: TextField(
                                controller: k.telefono,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(labelText: 'Teléfono'))),
                        const SizedBox(width: 8),
                        Expanded(
                            child: TextField(
                                controller: k.whatsapp,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(labelText: 'WhatsApp'))),
                      ]),
                      TextField(
                          controller: k.correo,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(labelText: 'Correo')),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Recibe el estatus'),
                        value: k.estatus,
                        onChanged: (v) => setState(() => k.estatus = v),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Text('Lugares habituales', style: tema.textTheme.titleSmall)),
            TextButton.icon(onPressed: _elegirLugar, icon: const Icon(Icons.add_location_alt_outlined), label: const Text('Agregar')),
          ]),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final id in _lugares)
              InputChip(
                label: Text('${_catalogo.where((l) => l['id'] == id).firstOrNull?['nombre'] ?? '…'}'),
                onDeleted: () => setState(() => _lugares.remove(id)),
              ),
          ]),
          const SizedBox(height: 16),
          TextField(
            controller: _instrucciones,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Instrucciones fijas',
              helperText: 'Se muestran al capturar cada servicio del cliente (citas, sellos, contactos en planta…)',
            ),
          ),
          TextField(
              controller: _notas,
              maxLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Notas')),
          if (widget.inicial != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Activo'),
              value: _activo,
              onChanged: (v) => setState(() => _activo = v),
            ),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _guardando ? null : _guardar,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Guardar'),
          ),
        ),
      ),
    );
  }
}

class _ElegirLugar extends StatefulWidget {
  final List<Fila> lugares;
  const _ElegirLugar({required this.lugares});

  @override
  State<_ElegirLugar> createState() => _ElegirLugarState();
}

class _ElegirLugarState extends State<_ElegirLugar> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toUpperCase();
    final lista = [
      for (final l in widget.lugares)
        if (q.isEmpty || '${l['nombre']} ${l['estado'] ?? ''} ${l['ciudad'] ?? ''}'.toUpperCase().contains(q)) l
    ];
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar lugar'),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: ListView(children: [
            for (final l in lista)
              ListTile(
                leading: const Icon(Icons.place_outlined),
                title: Text('${l['nombre']}'),
                subtitle: Text([texto(l['estado']), texto(l['ciudad'])].where((x) => x.isNotEmpty).join(' · ')),
                onTap: () => Navigator.pop(context, '${l['id']}'),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Fecha y hora corta de un ISO.
String fechaHoraIso(Object? iso) {
  final d = DateTime.tryParse(texto(iso));
  return d == null ? '' : fechaHora(d.toLocal());
}
