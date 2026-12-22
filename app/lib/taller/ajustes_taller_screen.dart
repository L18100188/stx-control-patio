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
    _Campo('diesel_tolerancia_galones', 'Diferencia aceptada', sufijo: 'gal',
        ayuda: 'Entre la pantalla y el totalizador'),
    _Campo('diesel_folio_inicial', 'Primer folio de diésel', ayuda: 'El papel llegó a D-6034'),
    _Campo('diesel_dias_imagenes', 'Guardar fotos y firma', sufijo: 'días', ayuda: 'Después se borran'),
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
  late Future<(Fila, List<Fila>, num?)> _datos = _cargar();
  final _form = GlobalKey<FormState>();
  final _c = <String, TextEditingController>{};
  String? _empresa;
  num? _totalizador;
  bool _cargado = false;
  bool _enviando = false;

  Future<(Fila, List<Fila>, num?)> _cargar() async {
    final ajustes = await DatosTaller.ajustes();
    final empresas = await DatosTaller.empresas();
    final diesel = await DatosTaller.datosCargaDiesel(null);
    return (ajustes, empresas, diesel['totalizador_inicial'] as num?);
  }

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
    };
    final ok = await intentar(context, () => DatosTaller.guardarAjustes(p), exito: 'Ajustes guardados');
    if (!mounted) return;
    setState(() => _enviando = false);
    if (ok) Navigator.pop(context);
  }

  Future<void> _cambiarTotalizador() async {
    final nuevo = await showDialog<num>(
      context: context,
      builder: (_) => _DialogoTotalizador(actual: _totalizador),
    );
    if (nuevo != null && mounted) setState(() => _totalizador = nuevo);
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
      body: FutureBuilder<(Fila, List<Fila>, num?)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) {
            return EstadoCarga(snap: snap, reintentar: () => setState(() { _datos = _cargar(); }));
          }
          final (ajustes, empresas, totalizador) = snap.data!;
          if (!_cargado) {
            _cargado = true;
            for (final g in _grupos) {
              for (final c in g.campos) {
                _c[c.clave] = TextEditingController(text: '${ajustes[c.clave] ?? ''}');
              }
            }
            _empresa = ajustes['empresa_propia_id'] as String?;
            _totalizador = totalizador;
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
                  // Bomba: el totalizador se cambia aparte, con confirmación
                  Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                      leading: CircleAvatar(
                        backgroundColor: const Color(0xFF1565C0).withValues(alpha: 0.15),
                        child: const Icon(Icons.local_gas_station_outlined, color: Color(0xFF1565C0)),
                      ),
                      title: const Text('Totalizador de la bomba'),
                      subtitle: Text(_totalizador == null
                          ? 'Sin capturar. Captúralo antes de la primera carga (el contador de abajo).'
                          : '${miles(_totalizador!.floor())}${_decimales(_totalizador!)} gal antes de la siguiente carga'),
                      trailing: FilledButton.tonal(
                        onPressed: _cambiarTotalizador,
                        child: Text(_totalizador == null ? 'Capturar' : 'Cambiar'),
                      ),
                    ),
                  ),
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

String _decimales(num n) {
  final d = (n - n.floor()).toStringAsFixed(1);
  return d == '0.0' ? '' : d.substring(1);
}

/// Pide la lectura nueva y confirma con 3 segundos de espera.
class _DialogoTotalizador extends StatefulWidget {
  final num? actual;
  const _DialogoTotalizador({required this.actual});

  @override
  State<_DialogoTotalizador> createState() => _DialogoTotalizadorState();
}

class _DialogoTotalizadorState extends State<_DialogoTotalizador> {
  final _valor = TextEditingController();
  final _motivo = TextEditingController();
  String? _error;
  bool _enviando = false;

  @override
  void dispose() {
    _valor.dispose();
    _motivo.dispose();
    super.dispose();
  }

  Future<void> _continuar() async {
    final n = num.tryParse(_valor.text.replaceAll(',', '').trim());
    if (n == null || n < 0) {
      setState(() => _error = 'Captura la lectura del contador de abajo');
      return;
    }
    if (widget.actual != null && _motivo.text.trim().isEmpty) {
      setState(() => _error = 'Escribe por qué se cambia');
      return;
    }
    final seguro = await confirmarConEspera(
      context,
      titulo: '¿Seguro que quieres cambiar el totalizador?',
      mensaje: widget.actual == null
          ? 'La primera carga se comparará contra $n galones.'
          : 'Pasa de ${widget.actual} a $n galones. La siguiente carga se comparará contra la lectura nueva, '
              'y el cambio queda registrado con tu nombre.',
      boton: 'Sí, cambiar',
    );
    if (!seguro || !mounted) return;
    setState(() => _enviando = true);
    final ok = await intentar(context, () => DatosTaller.cambiarTotalizador(n, _motivo.text.trim()),
        exito: 'Totalizador actualizado');
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, n);
    } else {
      setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.actual == null ? 'Capturar totalizador' : 'Cambiar totalizador'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(
          'El contador de abajo de la bomba Fill-Rite, el que nunca se reinicia. '
          'Cámbialo solo si se cambió o se reinició la bomba, o si se capturó mal.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _valor,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Lectura nueva',
            suffixText: 'gal',
            helperText: widget.actual == null ? null : 'Actual: ${widget.actual} gal',
          ),
        ),
        if (widget.actual != null)
          TextField(
            controller: _motivo,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Motivo *'),
          ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ]),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _continuar, child: const Text('Continuar')),
      ],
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
