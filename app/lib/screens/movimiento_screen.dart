import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/cola.dart';
import '../data/repositorio.dart';
import '../widgets/checklist_inspeccion.dart';
import '../widgets/fallas_entrada.dart';
import '../widgets/firma.dart';
import '../widgets/formatos.dart';
import '../widgets/selector_catalogo.dart';
import '../widgets/visual.dart';

enum TipoMovimiento { entrada, salida }

/// Registro de entrada o salida de caja / trompo con sellos e inspecciones.
class MovimientoScreen extends StatefulWidget {
  final TipoMovimiento tipo;

  const MovimientoScreen({super.key, required this.tipo});

  @override
  State<MovimientoScreen> createState() => _MovimientoScreenState();
}

class _SelloForm {
  String tipo = 'botella';
  String condicion = 'integro';
  bool confirmado = false; // el guardia confirmó que los datos son correctos
  final numero = TextEditingController();

  bool get sinSello => condicion == 'sin_sello';
}

const _textoCondicionSello = {
  'integro': 'Íntegro',
  'danado': 'Dañado',
  'violado': 'Violado',
  'sin_sello': 'Sin sello',
};

class _MovimientoScreenState extends State<MovimientoScreen> {
  final _repo = Repositorio();
  // El id se genera una sola vez: si se reintenta el envío, no se duplica.
  final _id = const Uuid().v4();

  String _operacion = 'caja'; // caja | trompo
  bool _conTracto = true;
  final _caja = TextEditingController();
  final _tracto = TextEditingController();
  final _observaciones = TextEditingController();
  ItemCatalogo? _empresa;
  ItemCatalogo? _operador;
  ItemCatalogo? _cliente;
  String? _condicion; // cargada | vacia (el guardia debe elegir)
  final List<_SelloForm> _sellos = [];

  InspeccionCtrl? _inspCaja;
  InspeccionCtrl? _inspTracto;

  final _ctpat = CtpatCtrl();
  late final _intercambio = IntercambioCtrl(esEntrada: _esEntrada);
  final _firmaGuardia = FirmaCtrl();
  final _firmaOperador = FirmaCtrl();
  final _nombreOperador = TextEditingController();
  Timer? _esperaCaja;
  // Salida: datos de la unidad en patio (para avisar con qué fallas entró)
  UnidadDentro? _cajaEnPatio;
  UnidadDentro? _tractoEnPatio;

  bool _mostrarErrores = false;
  bool _enviando = false;

  bool get _esEntrada => widget.tipo == TipoMovimiento.entrada;
  bool get _llevaCaja => _operacion == 'caja';
  bool get _llevaTracto => _operacion == 'trompo' || _conTracto;
  bool get _cargada => _llevaCaja && _condicion == 'cargada';

  @override
  void initState() {
    super.initState();
    _sincronizarInspecciones();
  }

  @override
  void dispose() {
    for (final c in [_caja, _tracto, _observaciones, _nombreOperador, ..._sellos.map((s) => s.numero)]) {
      c.dispose();
    }
    for (final c in [_ctpat, _intercambio, _firmaGuardia, _firmaOperador]) {
      c.dispose();
    }
    _esperaCaja?.cancel();
    _inspCaja?.dispose();
    _inspTracto?.dispose();
    super.dispose();
  }

  /// Crea o quita los checklists según lo que entra o sale.
  void _sincronizarInspecciones() {
    if (_llevaCaja) {
      _inspCaja ??= InspeccionCtrl(elemento: 'caja', plantilla: 'caja_10');
    } else {
      _inspCaja?.dispose();
      _inspCaja = null;
    }
    if (_llevaTracto) {
      _inspTracto ??= InspeccionCtrl(elemento: 'tractocamion', plantilla: 'tractocamion_7');
    } else {
      _inspTracto?.dispose();
      _inspTracto = null;
    }
  }

  // ---------------------------------------------------------------------------
  // Validación
  // ---------------------------------------------------------------------------
  List<String> _errores() {
    final e = <String>[];
    if (_llevaCaja && _caja.text.trim().isEmpty) e.add('Número de caja');
    if (_llevaCaja && _condicion == null) e.add('Indicar si la caja va cargada o vacía');
    if (_llevaTracto && _tracto.text.trim().isEmpty) e.add('Número económico del tractocamión');
    if (_cargada && _esEntrada && _cliente == null) e.add('Cliente (caja cargada)');
    if (_cargada && _sellos.isEmpty) e.add('Sello (caja cargada; si no trae, agrega uno "Sin sello")');
    for (final (i, s) in _sellos.indexed) {
      if (!s.sinSello && s.numero.text.trim().isEmpty) e.add('Número del sello ${i + 1}');
      if (!s.confirmado) e.add('Confirmar el sello ${i + 1}');
    }
    for (final i in [_inspCaja, _inspTracto].whereType<InspeccionCtrl>()) {
      if (!i.completa) e.add('${i.titulo} incompleta');
      if (!i.anomaliasDescritas) e.add('Describir anomalías en ${i.titulo.toLowerCase()}');
    }
    if (!_ctpat.plagasRevisadas) e.add('Revisar "libre de plagas" del formato CTPAT');
    if (_llevaCaja) e.addAll(_intercambio.errores());
    if (_firmaGuardia.vacia) e.add('Firma del guardia');
    if (_nombreOperador.text.trim().isEmpty) e.add('Nombre del operador');
    if (_firmaOperador.vacia) e.add('Firma del operador');
    return e;
  }

  Map<String, dynamic> _payload({required String rutaGuardia, required String rutaOperador}) => {
        'id': _id,
        'tipo_movimiento': widget.tipo.name,
        'tipo_operacion': _operacion,
        if (_llevaCaja) 'caja_numero': _caja.text.trim().toUpperCase(),
        if (_llevaCaja) 'condicion_caja': _condicion,
        if (_llevaTracto) 'tractocamion_numero': _tracto.text.trim().toUpperCase(),
        'empresa_id': _empresa?.id,
        'operador_id': _operador?.id,
        if (_llevaCaja) 'cliente_id': _cliente?.id,
        'observaciones': _observaciones.text.trim().isEmpty ? null : _observaciones.text.trim(),
        'fecha_local': DateTime.now().toUtc().toIso8601String(),
        'sellos': _llevaCaja
            ? [
                for (final s in _sellos)
                  {
                    'condicion': s.condicion,
                    if (s.condicion != 'sin_sello') 'tipo': s.tipo,
                    if (s.condicion != 'sin_sello') 'numero': s.numero.text.trim().toUpperCase(),
                  }
              ]
            : [],
        'inspecciones': [
          for (final i in [_inspCaja, _inspTracto].whereType<InspeccionCtrl>()) i.aJson(),
        ],
        'ctpat': _ctpat.aJson(
          conRemolque: _llevaCaja,
          chasis: _intercambio.chasis.text.trim().isEmpty ? null : _intercambio.chasis.text.trim().toUpperCase(),
        ),
        if (_llevaCaja) 'intercambio': _intercambio.aJson(),
        'firmas': {
          'guardia': {'ruta': rutaGuardia},
          'operador': {'nombre': _nombreOperador.text.trim(), 'ruta': rutaOperador},
        },
      };

  Future<void> _confirmar() async {
    FocusScope.of(context).unfocus();
    final errores = _errores();
    if (errores.isNotEmpty) {
      setState(() => _mostrarErrores = true);
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Falta información'),
          content: Text(errores.map((x) => '• $x').join('\n')),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
        ),
      );
      return;
    }

    setState(() => _enviando = true);
    final pngGuardia = await _firmaGuardia.aPng();
    final pngOperador = await _firmaOperador.aPng();
    try {
      final r = await () async {
        final rutaGuardia = await _repo.subirFirma(_id, 'guardia', pngGuardia);
        final rutaOperador = await _repo.subirFirma(_id, 'operador', pngOperador);
        return _repo.registrarMovimiento(_payload(rutaGuardia: rutaGuardia, rutaOperador: rutaOperador));
      }()
          .timeout(const Duration(seconds: 30));
      if (!mounted) return;
      await _mostrarResultado(r);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      if (esErrorDeRed(e)) {
        // Sin señal: se guarda en el teléfono y se envía solo al volver la conexión
        final unidad = _llevaCaja ? 'caja ${_caja.text.trim().toUpperCase()}' : 'trompo ${_tracto.text.trim().toUpperCase()}';
        await ColaEnvios.instancia.agregar(RegistroPendiente(
          id: _id,
          tipo: 'movimiento',
          descripcion: '${_esEntrada ? 'Entrada' : 'Salida'} de $unidad',
          payload: _payload(rutaGuardia: 'firmas/$_id/guardia.png', rutaOperador: 'firmas/$_id/operador.png'),
          firmas: {'guardia': base64Encode(pngGuardia), 'operador': base64Encode(pngOperador)},
        ));
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
            icon: const IconoResultado(icono: Icons.cloud_upload_outlined, color: Colors.blueGrey),
            title: const Text('Guardado en el teléfono'),
            content: const Text('No hay conexión. El registro quedó guardado y se enviará solo en cuanto '
                'regrese la señal. Puedes ver los pendientes en el menú principal.\n\n'
                'Si hay anomalías, la unidad sigue RETENIDA hasta que se envíe y se autorice.'),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
          ),
        );
        if (mounted) Navigator.pop(context, true);
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.cloud_off),
          title: const Text('No se pudo registrar'),
          content: Text('${mensajeDeError(e)}\n\nTus datos siguen en pantalla. '
              'Puedes reintentar sin riesgo de duplicar el registro.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
        ),
      );
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  Future<void> _mostrarResultado(ResultadoRegistro r) {
    final accion = _esEntrada ? 'Entrada' : 'Salida';
    final (icono, color, titulo, texto) = switch (r.estado) {
      'pendiente_autorizacion' when r.motivoRetencion != null => (
          Icons.lock_clock,
          Colors.red,
          'Salida PENDIENTE de autorización',
          'La unidad está ${r.motivoRetencion!.split(': ').last}. NO puede salir hasta que un despachador '
              'autorizado o el administrador lo autorice en Pendientes.\n\n${r.motivoRetencion}',
        ),
      'pendiente_autorizacion' => (
          Icons.warning_amber,
          Colors.orange,
          '$accion registrada con anomalía',
          'La unidad queda RETENIDA hasta que un despachador autorizado o el '
              'administrador la autorice. No la liberes todavía.',
        ),
      'conflicto' => (
          Icons.report_problem_outlined,
          Colors.red,
          '$accion guardada con conflicto',
          '${r.motivoConflicto ?? ''}\n\nEl registro se guardó y el despachador lo revisará.',
        ),
      _ => (Icons.check_circle, Colors.green, '$accion registrada', 'El movimiento quedó confirmado.'),
    };
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        icon: IconoResultado(icono: icono, color: color),
        title: Text(titulo),
        content: Text([
          if (r.duplicado) 'Este registro ya se había enviado antes.',
          texto,
          if (r.folioIntercambio != null) 'Intercambio folio ${r.folioIntercambio}.',
        ].join('\n\n')),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Aceptar'))],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Salida: elegir la unidad de las que están en patio
  // ---------------------------------------------------------------------------
  Future<void> _elegirDelPatio(String tipo) async {
    final elegida = await showModalBottomSheet<UnidadDentro>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _UnidadesDentro(tipo: tipo),
    );
    if (elegida == null) return;
    setState(() {
      if (tipo == 'caja') {
        _caja.text = elegida.numero;
        _cajaEnPatio = elegida;
        _buscarIntercambio();
        if (elegida.condicion == 'cargada' || elegida.condicion == 'vacia') {
          _condicion = elegida.condicion;
        }
      } else {
        _tracto.text = elegida.numero;
        _tractoEnPatio = elegida;
      }
    });
  }

  /// En la salida, trae el intercambio abierto de la caja para completarlo.
  void _buscarIntercambio() {
    if (_esEntrada) return;
    _esperaCaja?.cancel();
    _esperaCaja = Timer(const Duration(milliseconds: 700), () async {
      final numero = _caja.text.trim();
      if (numero.isEmpty) return;
      try {
        // Fallas con las que entró, si la caja está en patio
        final dentro = await _repo.unidadesDentro();
        if (!mounted || _caja.text.trim() != numero) return;
        setState(() => _cajaEnPatio = dentro
            .where((u) => u.tipo == 'caja' && u.numero.toUpperCase() == numero.toUpperCase())
            .firstOrNull);
        final abierto = await _repo.intercambioAbierto(numero);
        if (!mounted || _caja.text.trim() != numero) return;
        if (abierto == null) {
          _intercambio.cambiar(() => _intercambio.folioAbierto = null);
        } else {
          _intercambio.prellenar(abierto.folio, abierto.entrada);
        }
      } catch (_) {
        // Sin conexión: se intentará de nuevo al cambiar el número
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Interfaz
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final err = _mostrarErrores;
    const espacio = SizedBox(height: 16);

    Widget seccion(String titulo) => Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 8),
          child: Text(titulo, style: tema.textTheme.titleMedium?.copyWith(color: tema.colorScheme.primary)),
        );

    Widget campoNumero(TextEditingController c, String etiqueta, String tipo) => TextField(
          controller: c,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: '$etiqueta *',
            errorText: err && c.text.trim().isEmpty ? 'Obligatorio' : null,
            suffixIcon: _esEntrada
                ? null
                : IconButton(
                    tooltip: 'Elegir de las que están en patio',
                    icon: const Icon(Icons.list_alt),
                    onPressed: () => _elegirDelPatio(tipo),
                  ),
          ),
          onChanged: (t) {
            setState(() {
              // Si cambió el número, el aviso de fallas anterior ya no aplica
              if (tipo == 'caja' && _cajaEnPatio?.numero != t.trim().toUpperCase()) _cajaEnPatio = null;
            });
            if (tipo == 'caja') _buscarIntercambio();
          },
        );

    return Scaffold(
      appBar: AppBar(title: Text(_esEntrada ? 'Entrada de unidad' : 'Salida de unidad')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                seccion('Operación'),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'caja', label: Text('Caja'), icon: Icon(Icons.inventory_2_outlined)),
                    ButtonSegment(value: 'trompo', label: Text('Trompo'), icon: Icon(Icons.local_shipping_outlined)),
                  ],
                  selected: {_operacion},
                  onSelectionChanged: (s) => setState(() {
                    _operacion = s.first;
                    _sincronizarInspecciones();
                  }),
                ),
                if (_llevaCaja)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Con tractocamión'),
                    subtitle: Text(_esEntrada ? 'La caja llega jalada por un tracto' : 'La caja sale jalada por un tracto'),
                    value: _conTracto,
                    onChanged: (v) => setState(() {
                      _conTracto = v;
                      _sincronizarInspecciones();
                    }),
                  ),

                seccion('Unidades'),
                if (_llevaCaja) ...[
                  campoNumero(_caja, 'Número de caja', 'caja'),
                  if (!_esEntrada && _cajaEnPatio != null && _caja.text.trim().isNotEmpty) ...[
                    _AvisoRetencion(u: _cajaEnPatio!),
                    const SizedBox(height: 8),
                    FallasEntrada(u: _cajaEnPatio!, titulo: 'Esta caja entró con fallas: revisa si sale igual'),
                  ],
                  espacio,
                ],
                if (_llevaTracto) campoNumero(_tracto, 'Número económico del tractocamión', 'tractocamion'),
                if (_llevaTracto && !_esEntrada && _tractoEnPatio != null && _tracto.text.trim() == _tractoEnPatio!.numero) ...[
                  _AvisoRetencion(u: _tractoEnPatio!),
                  const SizedBox(height: 8),
                  FallasEntrada(u: _tractoEnPatio!, titulo: 'Este tracto entró con fallas: revisa si sale igual'),
                ],

                seccion('Transportista'),
                SelectorCatalogo(
                  catalogo: Catalogo.empresas,
                  valor: _empresa,
                  onCambio: (v) => setState(() => _empresa = v),
                ),
                espacio,
                SelectorCatalogo(
                  catalogo: Catalogo.operadores,
                  valor: _operador,
                  empresaId: _empresa?.id,
                  onCambio: (v) => setState(() {
                    _operador = v;
                    if (v != null) _nombreOperador.text = v.nombre;
                  }),
                ),

                if (_llevaCaja) ...[
                  seccion('Carga'),
                  SegmentedButton<String>(
                    emptySelectionAllowed: true,
                    segments: const [
                      ButtonSegment(value: 'cargada', label: Text('Cargada')),
                      ButtonSegment(value: 'vacia', label: Text('Vacía')),
                    ],
                    selected: {?_condicion},
                    onSelectionChanged: (s) {
                      if (s.isNotEmpty) setState(() => _condicion = s.first);
                    },
                  ),
                  if (err && _condicion == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('Indica si la caja va cargada o vacía',
                          style: TextStyle(color: tema.colorScheme.error, fontSize: 12)),
                    ),
                  espacio,
                  SelectorCatalogo(
                    catalogo: Catalogo.clientes,
                    valor: _cliente,
                    obligatorio: _cargada && _esEntrada,
                    errorTexto: err && _cargada && _esEntrada && _cliente == null ? 'Obligatorio en caja cargada' : null,
                    onCambio: (v) => setState(() => _cliente = v),
                  ),

                  seccion(_cargada ? 'Sellos *' : 'Sellos (opcional)'),
                  for (final (i, s) in _sellos.indexed) _tarjetaSello(i, s),
                  if (err && _cargada && _sellos.isEmpty)
                    Text('Una caja cargada requiere al menos un sello (o "Sin sello")',
                        style: TextStyle(color: tema.colorScheme.error)),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _sellos.add(_SelloForm())),
                    icon: const Icon(Icons.add),
                    label: const Text('Agregar sello'),
                  ),
                ],

                seccion('Inspección CTPAT'),
                if (_inspTracto != null) ...[
                  ChecklistInspeccion(ctrl: _inspTracto!, mostrarErrores: err),
                  espacio,
                ],
                if (_inspCaja != null) ChecklistInspeccion(ctrl: _inspCaja!, mostrarErrores: err),

                seccion('Formato CTPAT'),
                SeccionCtpat(ctrl: _ctpat, conRemolque: _llevaCaja, mostrarErrores: err),

                if (_llevaCaja) ...[
                  seccion('Intercambio'),
                  SeccionIntercambio(ctrl: _intercambio, mostrarErrores: err),
                ],

                seccion('Observaciones'),
                TextField(
                  controller: _observaciones,
                  maxLines: 3,
                  decoration: const InputDecoration(hintText: 'Opcional'),
                ),

                seccion('Firmas'),
                CampoFirma(ctrl: _firmaGuardia, titulo: 'Firma del guardia', mostrarError: err),
                espacio,
                TextField(
                  controller: _nombreOperador,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: 'Nombre del operador *',
                    errorText: err && _nombreOperador.text.trim().isEmpty ? 'Obligatorio' : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                espacio,
                CampoFirma(ctrl: _firmaOperador, titulo: 'Firma del operador', mostrarError: err),
                const SizedBox(height: 8),
                Text(
                  'Al firmar, el guardia certifica la inspección de seguridad y el operador declara haber '
                  'estado presente y que las condiciones señaladas son correctas.',
                  style: tema.textTheme.bodySmall,
                ),

                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _enviando ? null : _confirmar,
                  icon: _enviando
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.check),
                  label: Text(_esEntrada ? 'Confirmar entrada' : 'Confirmar salida'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Pide al guardia revisar el sello antes de darlo por bueno.
  Future<void> _confirmarSello(int i, _SelloForm s) async {
    FocusScope.of(context).unfocus();
    if (!s.sinSello && s.numero.text.trim().isEmpty) {
      setState(() => _mostrarErrores = true);
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Escribe el número del sello antes de confirmarlo')));
      return;
    }
    final tema = Theme.of(context);
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: Text('¿Los datos del sello ${i + 1} son correctos?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!s.sinSello) ...[
              const Text('Número del sello'),
              const SizedBox(height: 4),
              Text(s.numero.text.trim().toUpperCase(),
                  textAlign: TextAlign.center,
                  style: tema.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold, letterSpacing: 2)),
              const SizedBox(height: 12),
              Text('Tipo: ${s.tipo == 'botella' ? 'Botella' : 'Plástico'}'),
            ],
            Text('Condición: ${_textoCondicionSello[s.condicion]}', style: tema.textTheme.titleMedium),
            const SizedBox(height: 12),
            const Text('Compáralo con el sello físico de la caja.', textAlign: TextAlign.center),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Corregir')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sí, es correcto')),
        ],
      ),
    );
    if (ok == true) setState(() => s.confirmado = true);
  }

  Widget _tarjetaSello(int i, _SelloForm s) {
    final tema = Theme.of(context);

    if (s.confirmado) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Colors.green, width: 2),
        ),
        child: ListTile(
          leading: const Icon(Icons.verified, color: Colors.green, size: 32),
          title: Text(s.sinSello ? 'Sello ${i + 1}: SIN SELLO' : 'Sello ${i + 1}: ${s.numero.text.trim().toUpperCase()}',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text([
            if (!s.sinSello) s.tipo == 'botella' ? 'Botella' : 'Plástico',
            _textoCondicionSello[s.condicion]!,
            'Confirmado',
          ].join(' · ')),
          trailing: IconButton(
            tooltip: 'Corregir',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => setState(() => s.confirmado = false),
          ),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: _mostrarErrores ? tema.colorScheme.error : Colors.orange, width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('Sello ${i + 1}', style: tema.textTheme.titleSmall),
                const SizedBox(width: 8),
                const Text('· sin confirmar', style: TextStyle(color: Colors.orange)),
                const Spacer(),
                IconButton(
                  tooltip: 'Quitar sello',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => setState(() {
                    _sellos.removeAt(i).numero.dispose();
                  }),
                ),
              ],
            ),
            DropdownButtonFormField<String>(
              initialValue: s.condicion,
              decoration: const InputDecoration(labelText: 'Condición'),
              items: [
                for (final e in _textoCondicionSello.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => s.condicion = v!),
            ),
            if (!s.sinSello) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: s.tipo,
                      decoration: const InputDecoration(labelText: 'Tipo'),
                      items: const [
                        DropdownMenuItem(value: 'botella', child: Text('Botella')),
                        DropdownMenuItem(value: 'plastico', child: Text('Plástico')),
                      ],
                      onChanged: (v) => setState(() => s.tipo = v!),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: s.numero,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        labelText: 'Número *',
                        errorText: _mostrarErrores && s.numero.text.trim().isEmpty ? 'Obligatorio' : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _confirmarSello(i, s),
              icon: const Icon(Icons.check),
              label: const Text('Confirmar sello'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Aviso cuando la unidad que se quiere sacar está retenida o en taller.
class _AvisoRetencion extends StatelessWidget {
  final UnidadDentro u;
  const _AvisoRetencion({required this.u});

  @override
  Widget build(BuildContext context) {
    final retenida = u.situacion == 'retenida';
    final taller = u.ubicacion == 'taller';
    if (!retenida && !taller) return const SizedBox.shrink();
    final estado = [if (retenida) 'RETENIDA', if (taller) 'EN TALLER'].join(' y ');
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.red),
      ),
      child: Row(children: [
        const Icon(Icons.lock_clock, color: Colors.red),
        const SizedBox(width: 10),
        Expanded(
          child: Text('${u.numero} está $estado. Puedes registrar la salida, pero quedará PENDIENTE y la unidad '
              'no podrá salir hasta que la autoricen.',
              style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

/// Lista de unidades dentro de STX para elegir en una salida.
class _UnidadesDentro extends StatefulWidget {
  final String tipo;
  const _UnidadesDentro({required this.tipo});

  @override
  State<_UnidadesDentro> createState() => _UnidadesDentroState();
}

class _UnidadesDentroState extends State<_UnidadesDentro> {
  late final Future<List<UnidadDentro>> _unidades = Repositorio().unidadesDentro();
  final _busqueda = TextEditingController();

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _busqueda,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: widget.tipo == 'caja' ? 'Buscar caja en patio' : 'Buscar tracto en patio',
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<UnidadDentro>>(
                future: _unidades,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.hasError) return Center(child: Text(mensajeDeError(snap.error!)));
                  final q = _busqueda.text.trim().toLowerCase();
                  final lista = snap.data!
                      .where((u) => u.tipo == widget.tipo && u.numero.toLowerCase().contains(q))
                      .toList();
                  if (lista.isEmpty) {
                    return const Center(child: Text('No hay unidades de este tipo dentro de STX'));
                  }
                  return ListView(
                    children: [
                      for (final u in lista)
                        ListTile(
                          title: Text(u.numero),
                          subtitle: Text([
                            if (u.ubicacion == 'taller') 'En taller',
                            if (u.condicion != null) _textoCondicion(u.condicion!),
                            if (u.cliente != null) u.cliente!,
                          ].join(' · ')),
                          onTap: () => Navigator.pop(context, u),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _textoCondicion(String c) => switch (c) {
        'cargada' => 'Cargada',
        'vacia' => 'Vacía',
        _ => 'Condición no especificada',
      };
}
