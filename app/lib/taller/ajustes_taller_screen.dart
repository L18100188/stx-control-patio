import 'dart:async';

import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';

/// Un campo numérico de ajustes.
class _Campo {
  final String clave;
  final String etiqueta;
  final String? ayuda;
  final String? sufijo;
  final bool opcional;
  const _Campo(this.clave, this.etiqueta, {this.ayuda, this.sufijo, this.opcional = false});
}

/// Un grupo de ajustes, en su propia tarjeta.
class _Grupo {
  final String titulo;
  final IconData icono;
  final Color color;
  final List<_Campo> campos;
  const _Grupo(this.titulo, this.icono, this.color, this.campos);
}

const _grupos = [
  _Grupo('Órdenes de trabajo', Icons.assignment_outlined, Color(0xFFEF6C00), [
    _Campo('monto_autorizacion', 'Autoriza la directora arriba de', sufijo: 'MXN',
        ayuda: 'Costo estimado de la OT'),
    _Campo('folio_ot_inicial', 'Primer folio de OT', ayuda: '1 = OT-000001'),
  ]),
  _Grupo('Avisos', Icons.notifications_active_outlined, Color(0xFF8E24AA), [
    _Campo('dias_aviso_gerencia', 'OT abierta más de', sufijo: 'días'),
    _Campo('dias_aviso_documentos', 'Documentos por vencer', sufijo: 'días antes'),
  ]),
  _Grupo('Rendimiento de diésel', Icons.speed, Color(0xFF2E7D32), [
    _Campo('rendimiento_minimo', 'Mínimo aceptable', sufijo: 'km/L', ayuda: 'Abajo se marca para revisar'),
    _Campo('rendimiento_maximo', 'Máximo creíble', sufijo: 'km/L', ayuda: 'Arriba, el km o el llenado están mal'),
    _Campo('diesel_folio_inicial', 'Primer folio de diésel', ayuda: 'El papel llegó a D-6034'),
  ]),
  _Grupo('Fotos y espacio', Icons.photo_library_outlined, Color(0xFF00897B), [
    _Campo('dias_fotos_ot', 'Fotos de las OT', sufijo: 'días', ayuda: 'Después de cerrar la OT se borran (las facturas no)'),
    _Campo('diesel_dias_imagenes', 'Fotos y firma de diésel', sufijo: 'días', ayuda: 'Después se borran'),
  ]),
  _Grupo('Tanque de diésel', Icons.propane_tank_outlined, Color(0xFF6D4C41), [
    _Campo('tanque_capacidad_l', 'Capacidad del tanque', sufijo: 'L', opcional: true,
        ayuda: 'Para dibujar el nivel'),
    _Campo('tanque_minimo_l', 'Avisar para pedir pipa abajo de', sufijo: 'L', opcional: true),
  ]),
];

/// Ajustes de taller (solo administrador y directora).
class AjustesTallerScreen extends StatefulWidget {
  const AjustesTallerScreen({super.key});

  @override
  State<AjustesTallerScreen> createState() => _AjustesTallerScreenState();
}

class _AjustesTallerScreenState extends State<AjustesTallerScreen> {
  late Future<(Fila, List<Fila>)> _datos = _cargar();
  final _form = GlobalKey<FormState>();
  final _c = <String, TextEditingController>{};
  String? _empresa;
  final _grupo = <String>{};
  final _caseta = <String>{};
  bool _cargado = false;
  bool _enviando = false;

  Future<(Fila, List<Fila>)> _cargar() async => (await DatosTaller.ajustes(), await DatosTaller.empresas());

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
    final p = <String, dynamic>{
      for (final g in _grupos)
        for (final c in g.campos) c.clave: num.tryParse(_c[c.clave]!.text.replaceAll(',', '').trim()),
      'empresa_propia_id': _empresa,
      'lineas_grupo': {..._grupo, ?_empresa}.toList(),
      'lineas_caseta': _caseta.toList(),
    };
    final ok = await intentar(context, () => DatosTaller.guardarAjustes(p), exito: 'Ajustes guardados');
    if (!mounted) return;
    setState(() => _enviando = false);
    if (ok) Navigator.pop(context);
  }

  Future<void> _agregarLinea() async {
    final nombre = await pedirMotivo(context, 'Agregar línea a la lista de caseta', ayuda: 'Nombre de la línea');
    if (nombre == null || !mounted) return;
    String? id;
    if (await intentar(context, () async => id = await DatosTaller.agregarLineaCaseta(nombre), exito: 'Línea agregada')) {
      setState(() {
        _caseta.add(id!);
        _datos = _cargar();
      });
    }
  }

  Widget _campo(_Campo c) => TextFormField(
        controller: _c[c.clave],
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: c.etiqueta,
          helperText: c.ayuda,
          suffixText: c.sufijo,
          isDense: true,
          hintText: c.opcional ? 'Opcional' : null,
        ),
        validator: (v) {
          final t = (v ?? '').replaceAll(',', '').trim();
          if (c.opcional && t.isEmpty) return null;
          final n = num.tryParse(t);
          return n == null || n <= 0 ? 'Número mayor a cero' : null;
        },
      );

  Widget _tarjeta(String titulo, IconData icono, Color color, List<Widget> hijos) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: color.withValues(alpha: 0.15),
                child: Icon(icono, size: 18, color: color),
              ),
              const SizedBox(width: 10),
              Text(titulo, style: Theme.of(context).textTheme.titleMedium),
            ]),
            const SizedBox(height: 14),
            LayoutBuilder(builder: (context, c) {
              final dos = c.maxWidth > 520;
              final ancho = dos ? (c.maxWidth - 16) / 2 : c.maxWidth;
              return Wrap(
                spacing: 16,
                runSpacing: 14,
                children: [for (final h in hijos) SizedBox(width: ancho, child: h)],
              );
            }),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes de taller')),
      body: FutureBuilder<(Fila, List<Fila>)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) {
            return EstadoCarga(snap: snap, reintentar: () => setState(() { _datos = _cargar(); }));
          }
          final (ajustes, empresas) = snap.data!;
          if (!_cargado) {
            _cargado = true;
            for (final g in _grupos) {
              for (final c in g.campos) {
                _c[c.clave] = TextEditingController(text: '${ajustes[c.clave] ?? ''}');
              }
            }
            _empresa = ajustes['empresa_propia_id'] as String?;
            _grupo.addAll([for (final x in (ajustes['lineas_grupo'] as List? ?? const [])) '$x']);
            _caseta.addAll([for (final x in (ajustes['lineas_caseta'] as List? ?? ajustes['lineas_grupo'] as List? ?? const [])) '$x']);
          }
          final tema = Theme.of(context);
          return Form(
            key: _form,
            child: Angosto(
              ancho: 820,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                children: [
                  for (final g in _grupos)
                    _tarjeta(g.titulo, g.icono, g.color, [for (final c in g.campos) _campo(c)]),
                  const _EspacioUsado(),
                  _tarjeta('Caseta', Icons.security_outlined, const Color(0xFF1E88E5), [
                    DropdownButtonFormField<String?>(
                      initialValue: empresas.any((e) => e['id'] == _empresa) ? _empresa : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Línea de STX',
                        helperText: 'Las unidades y operadores nuevos quedan en esta línea',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('Sin seleccionar')),
                        for (final e in empresas)
                          DropdownMenuItem<String?>(value: e['id'] as String, child: Text('${e['nombre']}')),
                      ],
                      onChanged: (v) => setState(() => _empresa = v),
                    ),
                    const SizedBox(height: 16),
                    Text('Líneas del grupo', style: tema.textTheme.titleSmall),
                    Text('Sus unidades son de casa: expediente, diésel y OT sin cobro. '
                        'Las de otras líneas que pasen por taller quedan como servicio a esa línea.',
                        style: tema.textTheme.bodySmall),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      for (final e in empresas)
                        FilterChip(
                          label: Text('${e['nombre']}'),
                          selected: _grupo.contains(e['id']) || e['id'] == _empresa,
                          onSelected: e['id'] == _empresa
                              ? null
                              : (v) => setState(() => v ? _grupo.add(e['id'] as String) : _grupo.remove(e['id'])),
                        ),
                    ]),
                    const SizedBox(height: 20),
                    Text('Líneas en la lista de caseta', style: tema.textTheme.titleSmall),
                    Text('Solo estas aparecen al guardia en entradas y salidas. Cualquier otra se escribe a mano con «OTRA».',
                        style: tema.textTheme.bodySmall),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      for (final e in empresas)
                        FilterChip(
                          label: Text('${e['nombre']}'),
                          selected: _caseta.contains(e['id']),
                          onSelected: (v) => setState(() => v ? _caseta.add(e['id'] as String) : _caseta.remove(e['id'])),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 18),
                        label: const Text('Agregar línea'),
                        onPressed: _agregarLinea,
                      ),
                    ]),
                  ]),
                  Text('Los cambios aplican a partir de ahora; no recalculan lo ya registrado.',
                      style: tema.textTheme.bodySmall, textAlign: TextAlign.center),
                ],
              ),
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _enviando ? null : _guardar,
        icon: _enviando
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.save_outlined),
        label: const Text('Guardar'),
      ),
    );
  }
}

/// Confirmación cuyo botón se habilita después de [segundos] segundos.
Future<bool> confirmarConEspera(BuildContext context,
    {required String titulo, required String mensaje, required String boton, int segundos = 3}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (_) => _ConfirmarConEspera(titulo: titulo, mensaje: mensaje, boton: boton, segundos: segundos),
  );
  return r == true;
}

class _ConfirmarConEspera extends StatefulWidget {
  final String titulo;
  final String mensaje;
  final String boton;
  final int segundos;
  const _ConfirmarConEspera({required this.titulo, required this.mensaje, required this.boton, required this.segundos});

  @override
  State<_ConfirmarConEspera> createState() => _ConfirmarConEsperaState();
}

class _ConfirmarConEsperaState extends State<_ConfirmarConEspera> {
  late int _faltan = widget.segundos;
  Timer? _reloj;

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _faltan--);
      if (_faltan <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 40),
      title: Text(widget.titulo),
      content: Text(widget.mensaje),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.orange.shade800),
          onPressed: _faltan > 0 ? null : () => Navigator.pop(context, true),
          child: Text(_faltan > 0 ? '${widget.boton} ($_faltan)' : widget.boton),
        ),
      ],
    );
  }
}

/// Cuánto se ha usado del plan gratis de Supabase.
class _EspacioUsado extends StatefulWidget {
  const _EspacioUsado();

  @override
  State<_EspacioUsado> createState() => _EspacioUsadoState();
}

class _EspacioUsadoState extends State<_EspacioUsado> {
  late final Future<Fila> _uso = DatosTaller.usoAlmacenamiento();

  static String _mb(num b) {
    final mb = b / (1024 * 1024);
    return mb >= 1000 ? '${(mb / 1024).toStringAsFixed(2)} GB' : '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  }

  static const _nombres = {
    'evidencias': 'Caseta y diésel (fotos y firmas)',
    'taller': 'Taller (facturas, cotizaciones y fotos)',
    'respaldos': 'Respaldos',
  };

  Widget _barra(BuildContext context, String titulo, num usado, num limite) {
    final tema = Theme.of(context);
    final p = limite <= 0 ? 0.0 : (usado / limite).clamp(0, 1).toDouble();
    final (color, icono) = p >= 0.85
        ? (const Color(0xFFDC3C3D), Icons.error_outline)
        : p >= 0.6
            ? (const Color(0xFFFBB315), Icons.warning_amber_rounded)
            : (const Color(0xFF0AAC23), Icons.check_circle_outline);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(titulo, style: tema.textTheme.titleSmall)),
          Icon(icono, size: 16, color: color),
          const SizedBox(width: 4),
          Text('${_mb(usado)} de ${_mb(limite)} (${(p * 100).round()} %)', style: tema.textTheme.bodySmall),
        ]),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: p,
            minHeight: 10,
            color: color,
            backgroundColor: tema.colorScheme.surfaceContainerHighest,
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: FutureBuilder<Fila>(
          future: _uso,
          builder: (context, snap) {
            final u = snap.data;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(Icons.storage_outlined, color: Color(0xFF00897B)),
                const SizedBox(width: 8),
                Expanded(child: Text('Espacio usado (plan gratis)', style: tema.textTheme.titleMedium)),
              ]),
              const SizedBox(height: 12),
              if (snap.hasError)
                Text('No se pudo leer el espacio usado.', style: tema.textTheme.bodySmall)
              else if (u == null)
                const LinearProgressIndicator()
              else ...[
                _barra(context, 'Base de datos', u['base_bytes'] as num, u['base_limite'] as num),
                _barra(context, 'Archivos (fotos, PDF, XML)', u['archivos_bytes'] as num, u['archivos_limite'] as num),
                for (final b in (u['buckets'] as List? ?? const []))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(children: [
                      Expanded(child: Text(_nombres[b['bucket']] ?? '${b['bucket']}', style: tema.textTheme.bodySmall)),
                      Text('${b['archivos']} archivos · ${_mb(b['bytes'] as num)}', style: tema.textTheme.bodySmall),
                    ]),
                  ),
                const SizedBox(height: 8),
                Text(
                  'Para no pasar el límite: las fotos se reducen antes de subirse, las listas muestran miniaturas '
                  'y las fotos viejas se borran solas (días arriba). Las facturas y los XML se conservan.',
                  style: tema.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
              ],
            ]);
          },
        ),
      ),
    );
  }
}
