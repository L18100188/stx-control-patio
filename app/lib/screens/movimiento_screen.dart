import 'revision_salida_screen.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/cola.dart';
import '../data/repositorio.dart';
import '../widgets/checklist_inspeccion.dart';
import '../widgets/fallas_entrada.dart';
import '../widgets/firma.dart';
import '../widgets/fotos.dart';
import '../widgets/formatos.dart';
import '../widgets/selector_caseta.dart';
import '../widgets/selector_catalogo.dart';
import '../widgets/visual.dart';
import 'incidencias_screen.dart';
import 'pase_screen.dart';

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

const _tiposOperador = {'permisionario': 'Permisionario', 'nacional': 'Nacional', 'b1': 'B1', 'transfer': 'Transfer'};

const _textoCondicionSello = {'integro': 'Íntegro', 'danado': 'Dañado', 'violado': 'Violado', 'sin_sello': 'Sin sello'};

class _MovimientoScreenState extends State<MovimientoScreen> {
  final _repo = Repositorio();
  // El id se genera una sola vez: si se reintenta el envío, no se duplica.
  final _id = const Uuid().v4();

  String _operacion = 'caja'; // caja | trompo
  bool _conTracto = true;
  final _caja = TextEditingController();
  final _tracto = TextEditingController();
  String? _revision; // estado de la revisión de documentos de operaciones (null = no se pide)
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
  final _fotos = FotosCtrl();
  final _posicion = TextEditingController(); // fila/cajón en patio (entrada)
  Timer? _esperaCaja;
  // Salida: datos de la unidad en patio (para avisar con qué fallas entró)
  UnidadDentro? _cajaEnPatio;
  UnidadDentro? _tractoEnPatio;
  // Entrada: línea (dueña) de la caja; una caja es número + línea
  ItemCatalogo? _linea;
  // Lo que hay en patio, para avisar repetidos antes de enviar
  List<UnidadDentro> _dentro = [];
  // Listas de caseta: líneas elegidas por el administrador y lo que registró taller
  CatalogoCaseta _cat = CatalogoCaseta.vacio;
  // El guardia decide si las anomalías van a taller
  bool _enviarTaller = false;

  List<OpcionCaseta> get _lineas => [
        for (final l in _cat.lineas)
          OpcionCaseta(l['id'] as String, '${l['nombre']}',
              seccion: l['grupo'] == 'permisionario' ? 'Permisionarios' : 'Propias y excepciones'),
      ];

  List<OpcionCaseta> get _operadores => [
        for (final o in _cat.operadores)
          OpcionCaseta(o['id'] as String, '${o['nombre']}',
              empresaId: o['empresa_id'] as String?,
              detalle: [
                _tiposOperador[o['tipo']] ?? 'Nacional',
                if (o['empresa'] != null) '${o['empresa']}',
                if (o['numero_empleado'] != null) 'No. ${o['numero_empleado']}',
              ].join(' · ')),
      ];

  // Unidad registrada por taller que el guardia ELIGIÓ (solo así se toma como nuestra)
  Map<String, dynamic>? _cajaReg;
  Map<String, dynamic>? _tractoReg;

  /// Registradas que se parecen a lo tecleado (puede haber varias con el mismo número en distintas líneas)
  List<Map<String, dynamic>> _parecidas(String tipo, String texto) {
    final q = _norm(texto);
    if (q.isEmpty) return const [];
    final l = _cat.unidades.where((u) => u['tipo'] == tipo && '${u['numero']}'.toUpperCase().contains(q)).toList()
      ..sort((a, b) => ('${a['numero']}'.toUpperCase() == q ? 0 : 1).compareTo('${b['numero']}'.toUpperCase() == q ? 0 : 1));
    return l.take(6).toList();
  }

  String _norm(String t) => t.trim().toUpperCase();
  List<UnidadDentro> _mismoNumero(String tipo, String numero) => _dentro
      .where((u) => u.tipo == tipo && u.numero.toUpperCase() == _norm(numero) && _norm(numero).isNotEmpty)
      .toList();

  /// Entrada: la misma caja (número + línea) ya está en patio
  UnidadDentro? get _cajaRepetida =>
      _linea == null ? null : _mismoNumero('caja', _caja.text).where((u) => u.empresa == _linea!.nombre).firstOrNull;

  /// Entrada: hay cajas con el mismo número pero de otra línea
  List<UnidadDentro> get _cajaOtraLinea =>
      _mismoNumero('caja', _caja.text).where((u) => _linea == null || u.empresa != _linea!.nombre).toList();

  /// Entrada: el mismo tracto (número + empresa) ya está en patio
  UnidadDentro? get _tractoRepetido =>
      _mismoNumero('tractocamion', _tracto.text).where((u) => u.empresa == _empresa?.nombre).firstOrNull;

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
    _repo.catalogoCaseta().then((c) {
      if (mounted) setState(() => _cat = c);
    }).catchError((_) {});
    _repo
        .unidadesDentro()
        .then((d) {
          if (mounted) setState(() => _dentro = d);
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [_caja, _tracto, _observaciones, _nombreOperador, _posicion, ..._sellos.map((s) => s.numero)]) {
      c.dispose();
    }
    for (final c in [_ctpat, _intercambio, _firmaGuardia, _firmaOperador, _fotos]) {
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

  /// Caja cargada que entra con algún sello que no está íntegro: va a autorización.
  bool get _selloMal => _esEntrada && _cargada && _sellos.any((s) => s.condicion != 'integro');

  /// Hay anomalía o daño: se pide al menos una foto de evidencia.
  /// Anomalías que dejan el registro pendiente de autorización (el servidor decide lo mismo)
  bool get _requiereAutorizacion =>
      _selloMal ||
      (_inspCaja?.tieneAnomalia ?? false) ||
      (_inspTracto?.tieneAnomalia ?? false) ||
      _sellos.any((s) => s.condicion == 'danado' || s.condicion == 'violado');

  bool get _hayFalla =>
      _selloMal ||
      (_inspCaja?.tieneAnomalia ?? false) ||
      (_inspTracto?.tieneAnomalia ?? false) ||
      _sellos.any((s) => s.condicion == 'danado' || s.condicion == 'violado') ||
      (_llevaCaja && (_intercambio.danos.isNotEmpty || _intercambio.llantas.isNotEmpty));

  // ---------------------------------------------------------------------------
  // Validación
  // ---------------------------------------------------------------------------
  List<String> _errores() {
    final e = <String>[];
    if (_esEntrada) {
      if (_llevaCaja && _caja.text.trim().isEmpty) e.add('Número de caja');
      if (_llevaCaja && _linea == null) e.add('Línea (dueña) de la caja');
      if (_llevaCaja && _cajaRepetida != null) {
        e.add(
          'La caja ${_cajaRepetida!.numero} de ${_linea!.nombre} YA ESTÁ en patio: no se puede registrar otra entrada',
        );
      }
      if (_llevaTracto && _tractoRepetido != null) {
        e.add('El tracto ${_tractoRepetido!.numero} YA ESTÁ en patio: no se puede registrar otra entrada');
      }
    } else {
      if (_llevaCaja && _cajaEnPatio == null) e.add('Elige la caja de la lista de unidades en patio');
      if (_llevaTracto && _tractoEnPatio == null) e.add('Elige el tracto de la lista de unidades en patio');
    }
    if (_llevaCaja && _condicion == null) e.add('Indicar si la caja va cargada o vacía');
    if (_esEntrada && _llevaTracto && _tracto.text.trim().isEmpty) e.add('Número económico del tractocamión');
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
    if (_hayFalla && _fotos.vacia) e.add('Foto de la anomalía o daño (al menos una)');
    if (_firmaGuardia.vacia) e.add('Firma del guardia');
    if (_nombreOperador.text.trim().isEmpty) e.add('Nombre del operador');
    if (_firmaOperador.vacia) e.add('Firma del operador');
    return e;
  }

  Map<String, dynamic> _payload({
    required String rutaGuardia,
    required String rutaOperador,
    List<Map<String, String>> fotos = const [],
  }) => {
    'id': _id,
    'tipo_movimiento': widget.tipo.name,
    'tipo_operacion': _operacion,
    if (_llevaCaja) 'caja_numero': _caja.text.trim().toUpperCase(),
    if (_llevaCaja && _esEntrada && !esEscritoAMano(_linea)) 'linea_id': _linea?.id,
    if (_llevaCaja && _esEntrada && esEscritoAMano(_linea)) 'linea_nombre': _linea!.nombre,
    if (_llevaCaja && !_esEntrada) 'caja_id': _cajaEnPatio?.id,
    if (_llevaTracto && !_esEntrada) 'tractocamion_id': _tractoEnPatio?.id,
    if (_llevaCaja) 'condicion_caja': _condicion,
    if (_llevaTracto) 'tractocamion_numero': _tracto.text.trim().toUpperCase(),
    'empresa_id': esEscritoAMano(_empresa) ? null : _empresa?.id,
    if (esEscritoAMano(_empresa)) 'empresa_nombre': _empresa!.nombre,
    'operador_id': esEscritoAMano(_operador) ? null : _operador?.id,
    'enviar_taller': _hayFalla && _enviarTaller,
    if (_llevaCaja) 'cliente_id': _cliente?.id,
    'observaciones': _observaciones.text.trim().isEmpty ? null : _observaciones.text.trim(),
    if (_esEntrada && _posicion.text.trim().isNotEmpty) 'posicion_patio': _posicion.text.trim().toUpperCase(),
    'fotos': fotos,
    'fecha_local': DateTime.now().toUtc().toIso8601String(),
    'sellos': _llevaCaja
        ? [
            for (final s in _sellos)
              {
                'condicion': s.condicion,
                if (s.condicion != 'sin_sello') 'tipo': s.tipo,
                if (s.condicion != 'sin_sello') 'numero': s.numero.text.trim().toUpperCase(),
              },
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
    if (!_esEntrada && _revision != null && !revisionLibre(_revision)) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Falta la revisión de documentos'),
          content: Text(_revision == 'detenida'
              ? 'La salida está detenida. Operaciones debe corregir o autorizar.'
              : 'Antes de la salida revisa que cliente, línea, caja y placas coincidan con las fotos de los documentos.'),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
        ),
      );
      return;
    }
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

    // Mismo número, otra línea: se permite, pero el guardia debe confirmar que es otra caja
    if (_esEntrada && _llevaCaja && _cajaOtraLinea.isNotEmpty) {
      final otras = _cajaOtraLinea.map((u) => '${u.numero} (${u.empresa ?? 'sin línea'})').join(', ');
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 48),
          title: const Text('Hay otra caja con ese número'),
          content: Text(
            'En patio ya está: $otras.\n\n¿Confirmas que esta caja ${_norm(_caja.text)} es de '
            '${_linea?.nombre} y es una caja distinta?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Revisar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sí, es otra caja')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    // Hay anomalías: si van a autorización, el que autoriza decide si va a taller.
    // Si no (solo daños o llantas del intercambio), lo decide el guardia (hay líneas externas que reparan ellas).
    _enviarTaller = false;
    if (_hayFalla && !_requiereAutorizacion) {
      final r = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.build_circle_outlined, color: Colors.deepOrange, size: 48),
          title: const Text('¿Enviar reporte a taller?'),
          content: const Text('Se encontraron anomalías.\n\n'
              'Sí: taller recibe una solicitud de OT para revisarla.\n'
              'No: solo se manda el correo, como siempre (por ejemplo, si la línea es externa y ella la repara).'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Regresar')),
            OutlinedButton(onPressed: () => Navigator.pop(c, false), child: const Text('No, solo correo')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sí, a taller')),
          ],
        ),
      );
      if (r == null || !mounted) return;
      _enviarTaller = r;
    }

    setState(() => _enviando = true);
    final pngGuardia = await _firmaGuardia.aPng();
    final pngOperador = await _firmaOperador.aPng();
    try {
      final r = await () async {
        final rutaGuardia = await _repo.subirFirma(_id, 'guardia', pngGuardia);
        final rutaOperador = await _repo.subirFirma(_id, 'operador', pngOperador);
        final fotos = await subirFotos(_id, _fotos.fotos, const Uuid().v4);
        return _repo.registrarMovimiento(_payload(rutaGuardia: rutaGuardia, rutaOperador: rutaOperador, fotos: fotos));
      }().timeout(Duration(seconds: 30 + 10 * _fotos.fotos.length));
      if (!mounted) return;
      if (r.duplicado) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Este registro ya se había enviado antes')));
      }
      // Pase en pantalla completa: verde (puede salir/entrar) o rojo (no liberar)
      Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => PaseScreen(movimientoId: _id)));
    } catch (e) {
      if (!mounted) return;
      if (esErrorDeRed(e)) {
        // Sin señal: se guarda en el teléfono y se envía solo al volver la conexión
        final unidad = _llevaCaja
            ? 'caja ${_caja.text.trim().toUpperCase()}'
            : 'trompo ${_tracto.text.trim().toUpperCase()}';
        await ColaEnvios.instancia.agregar(
          RegistroPendiente(
            id: _id,
            tipo: 'movimiento',
            descripcion: '${_esEntrada ? 'Entrada' : 'Salida'} de $unidad',
            payload: _payload(rutaGuardia: 'firmas/$_id/guardia.png', rutaOperador: 'firmas/$_id/operador.png'),
            firmas: {'guardia': base64Encode(pngGuardia), 'operador': base64Encode(pngOperador)},
            fotos: [for (final f in _fotos.fotos) base64Encode(f)],
          ),
        );
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
            icon: const IconoResultado(icono: Icons.cloud_upload_outlined, color: Colors.blueGrey),
            title: const Text('Guardado en el teléfono'),
            content: const Text(
              'No hay conexión. El registro quedó guardado y se enviará solo en cuanto '
              'regrese la señal. Puedes ver los pendientes en el menú principal.\n\n'
              'Si hay anomalías, la unidad sigue RETENIDA hasta que se envíe y se autorice.',
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
          ),
        );
        if (mounted) Navigator.pop(context, true);
        return;
      }
      // Regla del servidor (repetida, no está en patio, caseta en espera…): bloqueo en rojo
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: Colors.red.shade700,
          icon: const Icon(Icons.block, color: Colors.white, size: 56),
          title: const Text(
            'REGISTRO BLOQUEADO',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
          ),
          content: Text(mensajeDeError(e), style: const TextStyle(color: Colors.white, fontSize: 16)),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.red.shade700),
              onPressed: () => Navigator.pop(c),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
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
        _cargarIntercambio(elegida.id);
        if (elegida.condicion == 'cargada' || elegida.condicion == 'vacia') {
          _condicion = elegida.condicion;
        }
      } else {
        _tracto.text = elegida.numero;
        _tractoEnPatio = elegida;
      }
    });
  }

  /// Entrada: elegir de las unidades que registró taller (llena número, línea y operador asignado).
  Future<void> _elegirRegistrada(String tipo) async {
    final opciones = [
      for (final u in _cat.unidades)
        if (u['tipo'] == tipo) OpcionCaseta(u['id'] as String, '${u['numero']}', detalle: u['empresa'] as String? ?? 'Sin línea')
    ];
    final elegida = await showModalBottomSheet<ItemCatalogo>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(c).height * 0.7,
          child: Column(children: [
            ListTile(
              title: Text(tipo == 'caja' ? 'Cajas registradas por taller' : 'Tractos registrados por taller'),
              subtitle: const Text('Si no está, escribe el número a mano'),
            ),
            const Divider(height: 1),
            Expanded(
              child: opciones.isEmpty
                  ? const Center(child: Text('Taller no ha registrado ninguna'))
                  : ListView(children: [
                      for (final o in opciones)
                        ListTile(
                          title: Text(o.nombre, style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: o.detalle == null ? null : Text(o.detalle!),
                          onTap: () => Navigator.pop(c, o.item),
                        ),
                    ]),
            ),
          ]),
        ),
      ),
    );
    if (elegida == null) return;
    final u = _cat.unidades.where((u) => u['id'] == elegida.id).firstOrNull;
    if (u != null) setState(() => _tomarRegistrada(tipo, u));
  }

  /// El guardia eligió una unidad registrada: su número y su línea quedan fijos; en el tracto, también su operador.
  void _tomarRegistrada(String tipo, Map<String, dynamic> u) {
    final linea = u['empresa_id'] == null ? null : ItemCatalogo(u['empresa_id'] as String, '${u['empresa']}');
    if (tipo == 'caja') {
      _caja.text = '${u['numero']}';
      _cajaReg = u;
      _linea = linea;
    } else {
      _tracto.text = '${u['numero']}';
      _tractoReg = u;
      if (linea != null) _empresa = linea;
      final op = _operadores.where((o) => o.id == u['operador_id']).firstOrNull;
      if (op != null && _operador == null) {
        _operador = op.item;
        _nombreOperador.text = op.nombre;
      }
    }
  }

  /// Al teclear otro número se suelta la registrada (y su línea, que vuelve a elegirse)
  void _soltarRegistrada(String tipo) {
    if (tipo == 'caja' && _cajaReg != null && _norm(_caja.text) != '${_cajaReg!['numero']}'.toUpperCase()) {
      _cajaReg = null;
      _linea = null;
    }
    if (tipo == 'tractocamion' && _tractoReg != null && _norm(_tracto.text) != '${_tractoReg!['numero']}'.toUpperCase()) {
      _tractoReg = null;
      _empresa = null;
    }
  }

  /// En la salida, trae el intercambio abierto de la caja elegida para completarlo.
  Future<void> _cargarIntercambio(String cajaId) async {
    try {
      final abierto = await _repo.intercambioAbiertoUnidad(cajaId);
      if (!mounted || _cajaEnPatio?.id != cajaId) return;
      if (abierto == null) {
        _intercambio.cambiar(() => _intercambio.folioAbierto = null);
      } else {
        _intercambio.prellenar(abierto.folio, abierto.entrada);
      }
    } catch (_) {}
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

    // Entrada: el número se escribe
    Widget campoNumero(TextEditingController c, String etiqueta, {String? tipo}) {
      final reg = tipo == null ? null : (tipo == 'caja' ? _cajaReg : _tractoReg);
      final parecidas = tipo == null || reg != null ? const <Map<String, dynamic>>[] : _parecidas(tipo, c.text);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: c,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: '$etiqueta *',
            errorText: err && c.text.trim().isEmpty ? 'Obligatorio' : null,
            helperText: tipo == null || c.text.trim().isEmpty
                ? null
                : reg != null
                    ? '✓ Registrada por taller · ${reg['empresa'] ?? 'sin línea'} (línea fija)'
                    : parecidas.isEmpty
                        ? 'No está registrada por taller: es de paso, elige su línea'
                        : 'Si es una de estas, tócala. Si no, es de paso aunque tenga el mismo número',
            suffixIcon: tipo == null
                ? null
                : IconButton(
                    tooltip: 'Elegir de las registradas por taller',
                    icon: const Icon(Icons.list_alt),
                    onPressed: () => _elegirRegistrada(tipo),
                  ),
          ),
          onChanged: (_) => setState(() {
            if (tipo != null) _soltarRegistrada(tipo);
          }),
        ),
        if (parecidas.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 6),
            child: Column(children: [
              for (final u in parecidas)
                ListTile(
                  dense: true,
                  leading: Icon(tipo == 'caja' ? Icons.rv_hookup : Icons.local_shipping_outlined),
                  title: Text('${u['numero']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('${u['empresa'] ?? 'Sin línea'} · registrada por taller'),
                  trailing: const Icon(Icons.touch_app_outlined),
                  onTap: () => setState(() => _tomarRegistrada(tipo!, u)),
                ),
            ]),
          ),
      ]);
    }

    // Salida: la unidad SOLO se elige de la lista de lo que está en patio
    Widget elegirUnidad(String tipo, UnidadDentro? elegida, String etiqueta) => InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _elegirDelPatio(tipo),
      child: InputDecorator(
        isEmpty: elegida == null,
        decoration: InputDecoration(
          labelText: '$etiqueta *',
          hintText: 'Toca para elegir de las que están en patio',
          errorText: err && elegida == null ? 'Elige de la lista' : null,
          suffixIcon: const Icon(Icons.list_alt),
        ),
        child: elegida == null
            ? null
            : Text(
                '${elegida.numero}${elegida.empresa != null ? '  ·  ${elegida.empresa}' : ''}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
      ),
    );

    Widget aviso(Color color, IconData icono, String texto) => Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color),
      ),
      child: Row(
        children: [
          Icon(icono, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              texto,
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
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
                    subtitle: Text(
                      _esEntrada ? 'La caja llega jalada por un tracto' : 'La caja sale jalada por un tracto',
                    ),
                    value: _conTracto,
                    onChanged: (v) => setState(() {
                      _conTracto = v;
                      _sincronizarInspecciones();
                    }),
                  ),

                seccion('Unidades'),
                if (_esEntrada) ...[
                  if (_llevaCaja) ...[
                    campoNumero(_caja, 'Número de caja', tipo: 'caja'),
                    const SizedBox(height: 12),
                    SelectorCaseta(
                      etiqueta: 'Línea (dueña) de la caja',
                      opciones: _lineas,
                      textoOtro: 'OTRA línea (escribir el nombre)',
                      obligatorio: true,
                      valor: _linea,
                      bloqueadoPor: _cajaReg != null ? 'Fija: es la caja registrada por taller' : null,
                      errorTexto: err && _linea == null
                          ? 'Obligatorio: una caja se identifica por número y línea'
                          : null,
                      onCambio: (v) => setState(() => _linea = v),
                    ),
                    if (_cajaRepetida != null)
                      aviso(
                        Colors.red,
                        Icons.block,
                        'La caja ${_cajaRepetida!.numero} de ${_linea!.nombre} YA ESTÁ en patio. No se puede registrar otra entrada.',
                      )
                    else if (_cajaOtraLinea.isNotEmpty)
                      aviso(
                        Colors.orange,
                        Icons.warning_amber_rounded,
                        'En patio hay ${_cajaOtraLinea.map((u) => '${u.numero} de ${u.empresa ?? 'sin línea'}').join(', ')}. '
                        'Si esta es de otra línea, sí se puede registrar.',
                      ),
                    espacio,
                  ],
                  if (_llevaTracto) campoNumero(_tracto, 'Número económico del tractocamión', tipo: 'tractocamion'),
                  espacio,
                  TextField(
                    controller: _posicion,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 20,
                    decoration: const InputDecoration(
                      labelText: 'Ubicación en patio (fila / cajón)',
                      hintText: 'Ej. A-12 · opcional, se puede poner después en Patio',
                      prefixIcon: Icon(Icons.place_outlined),
                      counterText: '',
                    ),
                  ),
                  if (_llevaTracto && _tractoRepetido != null)
                    aviso(
                      Colors.red,
                      Icons.block,
                      'El tracto ${_tractoRepetido!.numero} YA ESTÁ en patio. No se puede registrar otra entrada.',
                    ),
                ] else ...[
                  if (_llevaCaja) ...[
                    elegirUnidad('caja', _cajaEnPatio, 'Caja'),
                    if (_cajaEnPatio != null) ...[
                      _AvisoRetencion(u: _cajaEnPatio!),
                      const SizedBox(height: 8),
                      FallasEntrada(u: _cajaEnPatio!, titulo: 'Esta caja entró con fallas: revisa si sale igual'),
                    ],
                    espacio,
                  ],
                  if (_llevaTracto) ...[
                    elegirUnidad('tractocamion', _tractoEnPatio, 'Tractocamión'),
                    if (_tractoEnPatio != null) ...[
                      _AvisoRetencion(u: _tractoEnPatio!),
                      const SizedBox(height: 8),
                      FallasEntrada(u: _tractoEnPatio!, titulo: 'Este tracto entró con fallas: revisa si sale igual'),
                      // Revisión de documentos de operaciones (viajes y cruces asignados)
                      TarjetaRevisionSalida(
                        tracto: _tractoEnPatio!.id,
                        caja: _cajaEnPatio?.id,
                        alCambiar: (e) => _revision = e,
                      ),
                    ],
                  ],
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () => reportarIncidencia(context, tipo: 'unidad_sin_registro', origen: 'salida'),
                    icon: const Icon(Icons.campaign_outlined, color: Colors.red),
                    label: const Text('¿Está saliendo y no aparece en la lista? Reportar al despachador'),
                  ),
                ],

                seccion('Transportista'),
                SelectorCaseta(
                  etiqueta: 'Empresa transportista',
                  opciones: _lineas,
                  textoOtro: 'OTRA empresa (escribir el nombre)',
                  valor: _empresa,
                  bloqueadoPor: _esEntrada && _llevaTracto && _tractoReg != null && _tractoReg!['empresa_id'] != null
                      ? 'Fija: es la línea del tracto registrado por taller'
                      : null,
                  onCambio: (v) => setState(() {
                    _empresa = v;
                    if (_esEntrada && _llevaCaja && _linea == null) _linea = v;
                  }),
                ),
                espacio,
                SelectorCaseta(
                  etiqueta: 'Operador',
                  opciones: _operadores,
                  textoOtro: 'No está registrado (escribir el nombre)',
                  ayudaOtro: 'Va de paso: su nombre queda solo en este registro y en el correo',
                  primeroEmpresaId: esEscritoAMano(_empresa) ? null : _empresa?.id,
                  valor: _operador,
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
                      child: Text(
                        'Indica si la caja va cargada o vacía',
                        style: TextStyle(color: tema.colorScheme.error, fontSize: 12),
                      ),
                    ),
                  espacio,
                  SelectorCatalogo(
                    catalogo: Catalogo.clientes,
                    valor: _cliente,
                    obligatorio: _cargada && _esEntrada,
                    errorTexto: err && _cargada && _esEntrada && _cliente == null
                        ? 'Obligatorio en caja cargada'
                        : null,
                    onCambio: (v) => setState(() => _cliente = v),
                  ),

                  seccion(_cargada ? 'Sellos *' : 'Sellos (opcional)'),
                  for (final (i, s) in _sellos.indexed) _tarjetaSello(i, s),
                  if (err && _cargada && _sellos.isEmpty)
                    Text(
                      'Una caja cargada requiere al menos un sello (o "Sin sello")',
                      style: TextStyle(color: tema.colorScheme.error),
                    ),
                  if (_selloMal)
                    Card(
                      color: tema.colorScheme.errorContainer,
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(Icons.gpp_bad, color: tema.colorScheme.onErrorContainer),
                        title: Text('Sello no íntegro = ANOMALÍA',
                            style: TextStyle(color: tema.colorScheme.onErrorContainer, fontWeight: FontWeight.bold)),
                        subtitle: Text(
                          'Una caja cargada solo entra directo con todos sus sellos ÍNTEGROS. '
                          'Esta entrada quedará en espera de autorización del despachador. Toma foto del sello.',
                          style: TextStyle(color: tema.colorScheme.onErrorContainer),
                        ),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _sellos.add(_SelloForm())),
                    icon: const Icon(Icons.add),
                    label: const Text('Agregar sello'),
                  ),
                ],

                seccion('Inspección CTPAT'),
                if (_inspTracto != null) ...[ChecklistInspeccion(ctrl: _inspTracto!, mostrarErrores: err), espacio],
                if (_inspCaja != null) ChecklistInspeccion(ctrl: _inspCaja!, mostrarErrores: err),

                seccion('Formato CTPAT'),
                SeccionCtpat(ctrl: _ctpat, conRemolque: _llevaCaja, mostrarErrores: err),

                if (_llevaCaja) ...[
                  seccion('Intercambio'),
                  SeccionIntercambio(ctrl: _intercambio, mostrarErrores: err),
                ],

                seccion('Fotos de evidencia'),
                ListenableBuilder(
                  listenable: Listenable.merge([
                    _intercambio,
                    ?_inspCaja,
                    ?_inspTracto,
                  ]),
                  builder: (context, _) => CampoFotos(
                    ctrl: _fotos,
                    obligatoria: _hayFalla,
                    mostrarError: err,
                    ayuda: _hayFalla
                        ? 'Hay anomalías o daños: toma al menos una foto. Se manda en el correo al despachador.'
                        : 'Opcional. Se envían en el correo y después se borran del sistema.',
                  ),
                ),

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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Escribe el número del sello antes de confirmarlo')));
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
              Text(
                s.numero.text.trim().toUpperCase(),
                textAlign: TextAlign.center,
                style: tema.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold, letterSpacing: 2),
              ),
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
          title: Text(
            s.sinSello ? 'Sello ${i + 1}: SIN SELLO' : 'Sello ${i + 1}: ${s.numero.text.trim().toUpperCase()}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            [
              if (!s.sinSello) s.tipo == 'botella' ? 'Botella' : 'Plástico',
              _textoCondicionSello[s.condicion]!,
              'Confirmado',
            ].join(' · '),
          ),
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
                for (final e in _textoCondicionSello.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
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
      child: Row(
        children: [
          const Icon(Icons.lock_clock, color: Colors.red),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${u.numero} está $estado. Puedes registrar la salida, pero quedará PENDIENTE y la unidad '
              'no podrá salir hasta que la autoricen.',
              style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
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
  // Si no hay señal ni copia local, se sigue sin este dato (el servidor igual bloquea la salida)
  late final Future<Map<String, String>> _retenidas =
      Repositorio().retencionesTaller().catchError((_) => <String, String>{});

  Future<void> _avisarRetenida(UnidadDentro u, String motivo) => showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          icon: const Icon(Icons.lock, color: Colors.red, size: 44),
          title: Text('${u.numero} no puede salir'),
          content: Text('$motivo.\n\nNo puede salir hasta que taller la libere (jefe de taller, Alexis, la '
              'directora o el administrador).'),
          actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Entendido'))],
        ),
      );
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
              child: FutureBuilder<(List<UnidadDentro>, Map<String, String>)>(
                future: _unidades.then((u) async => (u, await _retenidas)),
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.hasError) return Center(child: Text(mensajeDeError(snap.error!)));
                  final q = _busqueda.text.trim().toLowerCase();
                  final (todas, retenidas) = snap.data!;
                  final lista = todas
                      .where((u) => u.tipo == widget.tipo && u.numero.toLowerCase().contains(q))
                      .toList();
                  if (lista.isEmpty) {
                    return const Center(child: Text('No hay unidades de este tipo dentro de STX'));
                  }
                  return ListView(
                    children: [
                      for (final u in lista)
                        ListTile(
                          leading: retenidas.containsKey(u.id) ? const Icon(Icons.lock, color: Colors.red) : null,
                          title: Text('${u.numero}${u.empresa != null ? '  ·  ${u.empresa}' : ''}',
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text(
                            [
                              if (retenidas.containsKey(u.id)) retenidas[u.id]!.toUpperCase(),
                              if (u.situacion == 'retenida') 'RETENIDA',
                              if (u.ubicacion == 'taller') 'En taller',
                              if (u.condicion != null) _textoCondicion(u.condicion!),
                              if (u.cliente != null) u.cliente!,
                            ].join(' · '),
                          ),
                          onTap: () => retenidas.containsKey(u.id)
                              ? _avisarRetenida(u, retenidas[u.id]!)
                              : Navigator.pop(context, u),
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
