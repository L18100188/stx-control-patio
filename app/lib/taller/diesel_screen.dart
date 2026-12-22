import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/descarga.dart';
import '../data/repositorio.dart' show mensajeDeError;
import '../widgets/firma.dart';
import '../widgets/fotos.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart' show fechaHora;

// Fase 2 — Diésel. La bomba Fill-Rite tiene dos contadores: la pantalla de
// arriba (galones de esta carga, se reinicia) y el totalizador de abajo (nunca
// se reinicia). Con los dos se detecta diésel que salió sin registrar.

const _galonALitro = 3.785;

num? _numero(String t) => num.tryParse(t.replaceAll(',', '').trim());

String _dec(num? n, [int d = 1]) {
  if (n == null) return '—';
  final s = n.toStringAsFixed(d);
  final partes = s.split('.');
  final entero = miles(num.parse(partes[0]).abs());
  return '${n < 0 ? '-' : ''}$entero${partes.length > 1 ? '.${partes[1]}' : ''}';
}

String _pesos(num? n) => n == null ? '—' : '\$${_dec(n, 2)}';

Color colorRendimiento(num? r, num minimo, num maximo) {
  if (r == null) return Colors.grey;
  if (r < minimo) return const Color(0xFFC62828);
  if (r > maximo) return const Color(0xFFEF6C00);
  return const Color(0xFF2E7D32);
}

/// Lista con búsqueda para elegir unidad u operador.
Future<Fila?> _elegir(BuildContext context, String titulo, List<Fila> filas, String Function(Fila) texto) {
  return showModalBottomSheet<Fila>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ListaElegir(titulo: titulo, filas: filas, texto: texto),
  );
}

class _ListaElegir extends StatefulWidget {
  final String titulo;
  final List<Fila> filas;
  final String Function(Fila) texto;
  const _ListaElegir({required this.titulo, required this.filas, required this.texto});

  @override
  State<_ListaElegir> createState() => _ListaElegirState();
}

class _ListaElegirState extends State<_ListaElegir> {
  String _buscar = '';

  @override
  Widget build(BuildContext context) {
    final lista = widget.filas.where((f) => widget.texto(f).toLowerCase().contains(_buscar.toLowerCase())).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              autofocus: true,
              decoration: InputDecoration(labelText: 'Buscar ${widget.titulo}', prefixIcon: const Icon(Icons.search)),
              onChanged: (v) => setState(() => _buscar = v),
            ),
          ),
          Expanded(
            child: lista.isEmpty
                ? const Center(child: Text('Sin resultados'))
                : ListView.builder(
                    itemCount: lista.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(widget.texto(lista[i])),
                      onTap: () => Navigator.pop(context, lista[i]),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}

// =============================================================================
// Captura de una carga
// =============================================================================
class CargaDieselScreen extends StatefulWidget {
  const CargaDieselScreen({super.key});

  @override
  State<CargaDieselScreen> createState() => _CargaDieselScreenState();
}

class _CargaDieselScreenState extends State<CargaDieselScreen> {
  late Future<(List<Fila>, List<Fila>, Fila)> _datos = _cargar();
  final _form = GlobalKey<FormState>();
  final _km = TextEditingController();
  final _kmInicial = TextEditingController();
  final _galones = TextEditingController();
  final _totalizador = TextEditingController();
  final _nota = TextEditingController();
  final _fotoBomba = FotosCtrl(maximo: 1);
  final _fotoOdometro = FotosCtrl(maximo: 1);
  final _firma = FirmaCtrl();
  Fila? _unidad;
  Fila? _operador;
  Fila _info = {};
  bool _enviando = false;
  bool _intento = false;

  Future<(List<Fila>, List<Fila>, Fila)> _cargar() async =>
      (await DatosTaller.tractos(), await DatosTaller.operadoresActivos(), await DatosTaller.datosCargaDiesel(null));

  @override
  void initState() {
    super.initState();
    for (final c in [_km, _kmInicial, _galones, _totalizador]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_km, _kmInicial, _galones, _totalizador, _nota]) {
      c.dispose();
    }
    _fotoBomba.dispose();
    _fotoOdometro.dispose();
    _firma.dispose();
    super.dispose();
  }

  Future<void> _elegirUnidad(List<Fila> tractos) async {
    final u = await _elegir(context, 'unidad', tractos, (f) => 'Unidad ${f['numero']}');
    if (u == null) return;
    setState(() {
      _unidad = u;
      _info = {};
    });
    try {
      final info = await DatosTaller.datosCargaDiesel(u['id'] as String);
      if (mounted && _unidad?['id'] == u['id']) setState(() => _info = info);
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  Future<void> _guardar() async {
    setState(() => _intento = true);
    final valido = _form.currentState!.validate();
    if (!valido || _unidad == null || _firma.vacia) {
      avisar(context, _unidad == null ? 'Elige la unidad' : (_firma.vacia ? 'Falta la firma del operador' : 'Revisa los datos'));
      return;
    }
    setState(() => _enviando = true);
    try {
      final id = const Uuid().v4();
      final firma = await _firma.aPng();
      final rutas = await DatosTaller.subirImagenesDiesel(id, [
        if (!_fotoBomba.vacia) ('bomba', _fotoBomba.fotos.first, tipoFoto(_fotoBomba.fotos.first)),
        if (!_fotoOdometro.vacia) ('odometro', _fotoOdometro.fotos.first, tipoFoto(_fotoOdometro.fotos.first)),
        ('firma_operador', firma, 'image/png'),
      ]);
      final r = await DatosTaller.registrarCargaDiesel({
        'unidad_id': _unidad!['id'],
        'operador_id': _operador?['id'],
        'km': _numero(_km.text),
        'galones': _numero(_galones.text),
        if (_numero(_kmInicial.text) != null) 'km_inicial': _numero(_kmInicial.text),
        if (_numero(_totalizador.text) != null) 'totalizador_final': _numero(_totalizador.text),
        'nota': _nota.text.trim(),
        'imagenes': rutas,
      });
      if (!mounted) return;
      await _mostrarResultado(r);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _enviando = false);
        avisar(context, mensajeDeError(e));
      }
    }
  }

  Future<void> _mostrarResultado(Fila r) {
    final alertas = [for (final a in (r['alertas'] as List? ?? const [])) '$a'];
    return showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        icon: Icon(alertas.isEmpty ? Icons.check_circle : Icons.warning_amber_rounded,
            color: alertas.isEmpty ? Colors.green : Colors.orange, size: 48),
        title: Text('Relleno D-${r['folio']} guardado'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${_dec(r['litros'] as num?)} litros'),
          if (r['rendimiento'] != null)
            Text('Rendimiento: ${_dec(r['rendimiento'] as num?, 2)} km/L (${_dec(r['km_recorridos'] as num?, 0)} km)',
                style: const TextStyle(fontWeight: FontWeight.w700))
          else
            const Text('Primer relleno de esta unidad: el rendimiento sale desde el siguiente.'),
          for (final a in alertas) ...[
            const SizedBox(height: 8),
            Text('⚠ $a', style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600)),
          ],
          if (alertas.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('Se avisó a taller y se mandó correo para revisarla.'),
          ],
          if (alertas.any((a) => a.startsWith('Rendimiento bajo'))) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.red),
              ),
              child: const Row(children: [
                Icon(Icons.lock, color: Colors.red),
                SizedBox(width: 8),
                Expanded(
                  child: Text('La unidad quedó RETENIDA: no puede salir hasta que taller, la directora o el admin la liberen.',
                      style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ],
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Aceptar'))],
      ),
    );
  }

  Widget _selector(String etiqueta, String? valor, VoidCallback onTap, {String? error, VoidCallback? limpiar}) => InkWell(
        onTap: onTap,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: etiqueta,
            errorText: error,
            suffixIcon: limpiar == null || valor == null
                ? const Icon(Icons.arrow_drop_down)
                : IconButton(icon: const Icon(Icons.clear), onPressed: limpiar),
          ),
          isEmpty: valor == null,
          child: valor == null ? null : Text(valor),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Relleno de diésel')),
      body: FutureBuilder<(List<Fila>, List<Fila>, Fila)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) {
            return EstadoCarga(snap: snap, reintentar: () => setState(() { _datos = _cargar(); }));
          }
          final (tractos, operadores, general) = snap.data!;
          final info = {...general, ..._info};
          final tIni = info['totalizador_inicial'] as num?;
          if (tIni == null) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Antes del primer relleno, el administrador captura la lectura actual del totalizador de la bomba '
                  '(el contador de abajo) en Admin › Ajustes de taller › Totalizador de la bomba.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final kmAnt = info['km_anterior'] as num?;
          final primerRelleno = _unidad != null && kmAnt == null;
          final kmIni = kmAnt ?? _numero(_kmInicial.text);
          final grande = tema.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700);
          return Form(
            key: _form,
            child: Angosto(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  Row(children: [
                    Expanded(child: Text('D-${info['folio']}', style: tema.textTheme.titleLarge)),
                    Text(fechaCorta(fechaIso(DateTime.now())), style: tema.textTheme.titleMedium),
                  ]),
                  const SizedBox(height: 12),
                  _selector('Unidad *', _unidad == null ? null : 'Unidad ${_unidad!['numero']}', () => _elegirUnidad(tractos),
                      error: _intento && _unidad == null ? 'Elige la unidad' : null),
                  const SizedBox(height: 12),
                  _selector(
                    'Operador',
                    _operador == null ? null : '${_operador!['nombre']}',
                    () async {
                      final o = await _elegir(context, 'operador', operadores, (f) => '${f['nombre']}');
                      if (o != null) setState(() => _operador = o);
                    },
                    limpiar: () => setState(() => _operador = null),
                  ),
                  const SizedBox(height: 16),
                  // Lo único que se teclea
                  Card(
                    margin: EdgeInsets.zero,
                    color: tema.colorScheme.primaryContainer.withValues(alpha: 0.35),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('Teclea solo estos dos datos', style: tema.textTheme.titleSmall),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _km,
                          keyboardType: TextInputType.number,
                          style: grande,
                          decoration: InputDecoration(
                            labelText: 'Km final *',
                            helperText: 'El kilometraje actual en el tablero de la unidad',
                            suffixText: 'km',
                            prefixIcon: const Icon(Icons.speed),
                          ),
                          validator: (v) {
                            final n = _numero(v ?? '');
                            if (n == null || n <= 0) return 'Captura el km del tablero';
                            if (kmIni != null && n <= kmIni) return 'Debe ser mayor al km inicial (${_dec(kmIni, 0)})';
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _galones,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: grande,
                          decoration: const InputDecoration(
                            labelText: 'Galones *',
                            helperText: 'Lo que marcó la pantalla de la bomba',
                            suffixText: 'gal',
                            prefixIcon: Icon(Icons.local_gas_station_outlined),
                          ),
                          validator: (v) => (_numero(v ?? '') ?? 0) <= 0 ? 'Captura los galones' : null,
                        ),
                        if (primerRelleno) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _kmInicial,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Km inicial (solo esta vez)',
                              helperText: 'Primer relleno de esta unidad en el sistema: el km final de la nota anterior. '
                                  'Si no lo tienes, déjalo vacío y el rendimiento sale desde el siguiente relleno.',
                              helperMaxLines: 3,
                              suffixText: 'km',
                            ),
                          ),
                        ],
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _NotaCalculada(
                    info: info,
                    kmInicial: kmIni,
                    km: _numero(_km.text),
                    galones: _numero(_galones.text),
                    totalizador: _numero(_totalizador.text),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    margin: EdgeInsets.zero,
                    child: ExpansionTile(
                      leading: const Icon(Icons.fact_check_outlined),
                      title: const Text('Verificar con el totalizador'),
                      subtitle: const Text('Opcional: detecta diésel que salió sin registrar'),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [
                        TextFormField(
                          controller: _totalizador,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Odómetro final de la bomba',
                            suffixText: 'gal',
                            helperText: 'El contador de abajo, después de cargar. Inicial: ${_dec(tIni)} gal',
                          ),
                          validator: (v) {
                            if ((v ?? '').trim().isEmpty) return null;
                            final n = _numero(v!);
                            if (n == null) return 'Número no válido';
                            if (n <= tIni) return 'Debe ser mayor a ${_dec(tIni)}';
                            return null;
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    margin: EdgeInsets.zero,
                    child: ExpansionTile(
                      leading: const Icon(Icons.photo_camera_outlined),
                      title: const Text('Fotos'),
                      subtitle: const Text('Opcional: bomba y tablero'),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [
                        CampoFotos(ctrl: _fotoBomba, titulo: 'Foto de la bomba'),
                        const SizedBox(height: 12),
                        CampoFotos(ctrl: _fotoOdometro, titulo: 'Foto del tablero (km)'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  CampoFirma(ctrl: _firma, titulo: 'Firma del operador *', mostrarError: _intento),
                  const SizedBox(height: 4),
                  Text('El encargado es quien registra (tu usuario).', style: tema.textTheme.bodySmall),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nota,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(labelText: 'Nota (opcional)'),
                  ),
                  const SizedBox(height: 24),
                  if (_enviando) const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: _enviando ? null : _guardar,
                    icon: const Icon(Icons.local_gas_station),
                    label: const Text('Guardar relleno'),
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

/// La nota de relleno, llenada por el sistema mientras se teclea.
class _NotaCalculada extends StatelessWidget {
  final Fila info;
  final num? kmInicial;
  final num? km;
  final num? galones;
  final num? totalizador;
  const _NotaCalculada({required this.info, this.kmInicial, this.km, this.galones, this.totalizador});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final tIni = info['totalizador_inicial'] as num;
    final tol = (info['tolerancia_galones'] as num?) ?? 0.5;
    final minimo = (info['rendimiento_minimo'] as num?) ?? 2.8;
    final maximo = (info['rendimiento_maximo'] as num?) ?? 4;
    final litros = galones == null ? null : galones! * _galonALitro;
    final tFin = totalizador ?? (galones == null ? null : tIni + galones!);
    final dif = galones == null || totalizador == null ? null : totalizador! - tIni - galones!;
    final recorridos = km == null || kmInicial == null ? null : km! - kmInicial!;
    final rend = recorridos == null || litros == null || litros == 0 || recorridos <= 0 ? null : recorridos / litros;
    final colorRend = colorRendimiento(rend, minimo, maximo);

    Widget fila(String e, String v, {Color? color, bool auto = true}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(e, style: tema.textTheme.bodyMedium)),
            if (auto) Icon(Icons.auto_awesome, size: 12, color: tema.colorScheme.outline),
            const SizedBox(width: 4),
            Text(v, style: TextStyle(fontWeight: FontWeight.w600, color: color)),
          ]),
        );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Lo calcula el sistema', style: tema.textTheme.titleSmall),
          const SizedBox(height: 6),
          fila('Km final', km == null ? '—' : '${_dec(km, 0)} km', auto: false),
          fila('Km inicial (relleno anterior)', kmInicial == null ? '—' : '${_dec(kmInicial, 0)} km'),
          fila('Km recorridos', recorridos == null ? '—' : '${_dec(recorridos, 0)} km'),
          const Divider(height: 14),
          fila('Galones', galones == null ? '—' : '${_dec(galones, 1)} gal', auto: false),
          fila('Litros (× 3.785)', litros == null ? '—' : '${_dec(litros, 1)} L'),
          fila('Odómetro inicial (bomba)', '${_dec(tIni, 1)} gal'),
          fila('Odómetro final (bomba)',
              tFin == null ? '—' : '${_dec(tFin, 1)} gal${totalizador == null ? ' (calculado)' : ''}'),
          if (dif != null)
            fila(
              'Totalizador contra pantalla',
              dif.abs() <= tol
                  ? 'Cuadra'
                  : (dif > 0 ? '${_dec(dif)} gal sin registrar' : 'Pantalla marca ${_dec(-dif)} gal de más'),
              color: dif.abs() <= tol ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
            ),
          const Divider(height: 14),
          Row(children: [
            Expanded(child: Text('Rendimiento', style: tema.textTheme.titleMedium)),
            Text(
              rend == null ? '—' : '${_dec(rend, 2)} km/L',
              style: tema.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: rend == null ? null : colorRend),
            ),
          ]),
          if (rend != null && rend < minimo)
            Text('Abajo del mínimo (${_dec(minimo, 1)} km/L): se avisará y se mandará correo.',
                style: const TextStyle(color: Color(0xFFC62828))),
          if (rend != null && rend > maximo)
            Text('Muy alto: revisa el km o que el tanque se haya llenado completo.',
                style: TextStyle(color: Colors.orange.shade800)),
        ]),
      ),
    );
  }
}

// =============================================================================
// Lista de cargas
// =============================================================================
class CargasDieselScreen extends StatefulWidget {
  final bool administra;
  const CargasDieselScreen({super.key, required this.administra});

  @override
  State<CargasDieselScreen> createState() => _CargasDieselScreenState();
}

class _CargasDieselScreenState extends State<CargasDieselScreen> {
  bool _porRevisar = false;
  late DateTimeRange _rango = _ultimosDias(30);
  late Future<(List<Fila>, Fila)> _datos = _cargar();

  static DateTimeRange _ultimosDias(int n) {
    final hoy = DateUtils.dateOnly(DateTime.now());
    return DateTimeRange(start: hoy.subtract(Duration(days: n - 1)), end: hoy);
  }

  Future<(List<Fila>, Fila)> _cargar() async => (
        await DatosTaller.cargasDiesel(
          desde: _porRevisar ? null : _rango.start,
          hasta: _porRevisar ? null : _rango.end.add(const Duration(days: 1)),
          soloPorRevisar: _porRevisar,
        ),
        await DatosTaller.datosCargaDiesel(null),
      );

  void _recargar() => setState(() { _datos = _cargar(); });

  Future<void> _elegirRango() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026),
      lastDate: DateTime.now(),
      initialDateRange: _rango,
    );
    if (r != null) {
      _rango = r;
      _recargar();
    }
  }

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Cargas de diesel';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    const columnas = [
      'Folio', 'Fecha', 'Unidad', 'Operador', 'Km', 'Km anterior', 'Km recorridos', 'Galones', 'Litros',
      'Totalizador inicial', 'Totalizador final', 'Diferencia (gal)', 'Rendimiento (km/L)', 'Precio litro', 'Costo',
      'Alertas', 'Revisión', 'Anulada', 'Registró',
    ];
    hoja.appendRow([for (final c in columnas) xls.TextCellValue(c)]);
    xls.CellValue v(Object? x) =>
        x is num ? xls.DoubleCellValue(x.toDouble()) : xls.TextCellValue(x == null ? '' : '$x');
    for (final f in filas) {
      hoja.appendRow([
        v(f['folio_texto']), v(fechaHora(f['creado_en'] as String?)), v(f['unidad_numero']), v(f['operador']),
        v(f['km']), v(f['km_anterior']), v(f['km_recorridos']), v(f['galones']), v(f['litros']),
        v(f['totalizador_inicial']), v(f['totalizador_final']), v(f['diferencia_galones']), v(f['rendimiento']),
        v(f['precio_litro']), v(f['costo']), v((f['alertas'] as List? ?? const []).join('. ')),
        v(f['nota_revision']), v(f['anulada_en'] == null ? '' : 'Sí: ${f['motivo_anulacion']}'), v(f['registrado_por']),
      ]);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Diesel_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cargas de diésel'),
        actions: [
          IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar),
        ],
      ),
      body: FutureBuilder<(List<Fila>, Fila)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final (filas, info) = snap.data!;
          final minimo = (info['rendimiento_minimo'] as num?) ?? 2.8;
          final maximo = (info['rendimiento_maximo'] as num?) ?? 4;
          final validas = filas.where((f) => f['anulada_en'] == null);
          final litros = validas.fold<num>(0, (s, f) => s + ((f['litros'] as num?) ?? 0));
          return Angosto(
            ancho: 900,
            child: RefreshIndicator(
              onRefresh: () async => _recargar(),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    ChoiceChip(
                      label: const Text('Por periodo'),
                      selected: !_porRevisar,
                      onSelected: (_) {
                        _porRevisar = false;
                        _recargar();
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Por revisar'),
                      avatar: const Icon(Icons.warning_amber_rounded, size: 18),
                      selected: _porRevisar,
                      onSelected: (_) {
                        _porRevisar = true;
                        _recargar();
                      },
                    ),
                    if (!_porRevisar)
                      OutlinedButton.icon(
                        onPressed: _elegirRango,
                        icon: const Icon(Icons.date_range),
                        label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                      ),
                    if (puedeDescargar && filas.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () => _excel(filas),
                        icon: const Icon(Icons.download),
                        label: const Text('Excel'),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  Text('${validas.length} cargas · ${_dec(litros, 0)} litros',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  if (filas.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(_porRevisar ? 'No hay cargas por revisar' : 'Sin cargas en el periodo',
                          textAlign: TextAlign.center),
                    ),
                  for (final f in filas)
                    _TarjetaCarga(
                      f: f,
                      minimo: minimo,
                      maximo: maximo,
                      onTap: () async {
                        final cambio = await showModalBottomSheet<bool>(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          builder: (_) => _DetalleCarga(f: f, administra: widget.administra),
                        );
                        if (cambio == true) _recargar();
                      },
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

class _TarjetaCarga extends StatelessWidget {
  final Fila f;
  final num minimo;
  final num maximo;
  final VoidCallback onTap;
  const _TarjetaCarga({required this.f, required this.minimo, required this.maximo, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final anulada = f['anulada_en'] != null;
    final rend = f['rendimiento'] as num?;
    final alertas = (f['alertas'] as List? ?? const []);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Opacity(
          opacity: anulada ? 0.5 : 1,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('${f['folio_texto']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                Expanded(child: Text('Unidad ${f['unidad_numero']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                if (rend != null)
                  Etiqueta('${_dec(rend, 2)} km/L', colorRendimiento(rend, minimo, maximo), icono: Icons.speed),
              ]),
              const SizedBox(height: 4),
              Text('${fechaHora(f['creado_en'] as String?)} · ${f['operador'] ?? 'Sin operador'}',
                  style: Theme.of(context).textTheme.bodySmall),
              Text('${_dec(f['galones'] as num?)} gal · ${_dec(f['litros'] as num?)} L'
                  '${f['km_recorridos'] == null ? '' : ' · ${_dec(f['km_recorridos'] as num, 0)} km'}'),
              if (anulada || alertas.isNotEmpty) const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                if (anulada) const Etiqueta('Anulada', Colors.grey, icono: Icons.block),
                if (!anulada && f['por_revisar'] == true)
                  const Etiqueta('Por revisar', Color(0xFFC62828), icono: Icons.warning_amber_rounded),
                if (!anulada && alertas.isNotEmpty && f['por_revisar'] != true)
                  const Etiqueta('Revisada', Color(0xFF2E7D32), icono: Icons.check),
                for (final a in alertas) Etiqueta('$a', const Color(0xFFEF6C00)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class _DetalleCarga extends StatelessWidget {
  final Fila f;
  final bool administra;
  const _DetalleCarga({required this.f, required this.administra});

  Future<void> _revisar(BuildContext context) async {
    final nota = await pedirMotivo(context, 'Marcar como revisada', ayuda: 'Qué se revisó o qué pasó');
    if (nota == null || !context.mounted) return;
    if (await intentar(context, () => DatosTaller.revisarCargaDiesel(f['id'] as String, nota), exito: 'Carga revisada') &&
        context.mounted) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _anular(BuildContext context) async {
    final motivo = await pedirMotivo(context, 'Anular ${f['folio_texto']}',
        ayuda: 'Motivo (solo se anula la última carga)');
    if (motivo == null || !context.mounted) return;
    if (await intentar(context, () => DatosTaller.anularCargaDiesel(f['id'] as String, motivo), exito: 'Carga anulada') &&
        context.mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final anulada = f['anulada_en'] != null;
    final imagenes = [for (final r in (f['imagenes'] as List? ?? const [])) '$r'];
    final datos = <(String, String)>[
      ('Fecha', fechaHora(f['creado_en'] as String?)),
      ('Unidad', '${f['unidad_numero']}'),
      ('Operador', '${f['operador'] ?? '—'}'),
      ('Km', '${_dec(f['km'] as num?, 0)} (anterior ${_dec(f['km_anterior'] as num?, 0)})'),
      ('Km recorridos', _dec(f['km_recorridos'] as num?, 0)),
      ('Galones (pantalla)', _dec(f['galones'] as num?)),
      ('Litros', _dec(f['litros'] as num?)),
      ('Totalizador', '${_dec(f['totalizador_inicial'] as num?)} → ${_dec(f['totalizador_final'] as num?)}'),
      ('Diferencia', '${_dec(f['diferencia_galones'] as num?)} gal'),
      ('Rendimiento', f['rendimiento'] == null ? '— (primer relleno)' : '${_dec(f['rendimiento'] as num, 2)} km/L'),
      ('Costo', f['costo'] == null ? '— (sin precio de pipa)' : _pesos(f['costo'] as num)),
      ('Registró', '${f['registrado_por'] ?? '—'}'),
      if (f['nota'] != null) ('Nota', '${f['nota']}'),
      if (f['revisada_en'] != null) ('Revisión', '${f['nota_revision']} (${f['revisada_por']}, ${fechaHora(f['revisada_en'] as String?)})'),
      if (anulada) ('Anulada', '${f['motivo_anulacion']} (${fechaHora(f['anulada_en'] as String?)})'),
    ];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Text('Carga ${f['folio_texto']}', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          for (final a in (f['alertas'] as List? ?? const []))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('⚠ $a', style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600)),
            ),
          for (final (e, v) in datos)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 140, child: Text(e, style: Theme.of(context).textTheme.bodySmall)),
                Expanded(child: Text(v)),
              ]),
            ),
          const SizedBox(height: 12),
          if (f['imagenes_borradas_en'] != null)
            const Text('Las fotos y la firma ya se borraron por antigüedad.')
          else if (imagenes.isNotEmpty)
            Wrap(spacing: 8, runSpacing: 8, children: [for (final r in imagenes) _Imagen(ruta: r)]),
          const SizedBox(height: 16),
          if (administra && !anulada)
            FutureBuilder<List<Fila>>(
              future: DatosTaller.retenciones(activas: true),
              builder: (context, snap) {
                if (!snap.hasData && !snap.hasError) return const LinearProgressIndicator();
                final retenida = (snap.data ?? const []).any((r) => r['carga_id'] == f['id']);
                if (retenida) return _AvisoRetenida(unidad: '${f['unidad_numero']}');
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _acciones(context));
              },
            ),
        ],
      ),
    );
  }

  List<Widget> _acciones(BuildContext context) => [
            if (f['por_revisar'] == true)
              FilledButton.icon(
                onPressed: () => _revisar(context),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Marcar como revisada'),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _anular(context),
              icon: const Icon(Icons.block),
              label: const Text('Anular carga'),
            ),
          ];
}

/// La carga retuvo la unidad: no se revisa ni se anula; RH revisa con el operador y taller la libera.
class _AvisoRetenida extends StatelessWidget {
  final String unidad;
  const _AvisoRetenida({required this.unidad});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.red.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.red),
        ),
        child: Row(children: [
          const Icon(Icons.lock, color: Colors.red),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'La unidad $unidad está RETENIDA por este rendimiento. RH revisa con el operador; '
              'cuando RH lo indique, libérala en Unidades retenidas. Al liberarla, esta carga queda revisada.',
              style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: const Color(0xFFC62828)),
        onPressed: () {
          final nav = Navigator.of(context);
          nav.pop();
          nav.push(MaterialPageRoute<void>(builder: (_) => const RetencionesScreen()));
        },
        icon: const Icon(Icons.lock_open),
        label: const Text('Ir a unidades retenidas'),
      ),
    ]);
  }
}

class _Imagen extends StatelessWidget {
  final String ruta;
  const _Imagen({required this.ruta});

  @override
  Widget build(BuildContext context) {
    final nombre = ruta.split('/').last.split('.').first;
    final titulo = switch (nombre) {
      'bomba' => 'Bomba',
      'odometro' => 'Odómetro',
      'firma_operador' => 'Firma',
      _ => nombre,
    };
    return FutureBuilder<String>(
      future: DatosTaller.urlImagen(ruta),
      builder: (context, snap) {
        final url = snap.data;
        return InkWell(
          onTap: url == null
              ? null
              : () => showDialog<void>(
                    context: context,
                    builder: (d) => Dialog(child: InteractiveViewer(child: Image.network(url))),
                  ),
          child: Column(children: [
            Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade400), borderRadius: BorderRadius.circular(8)),
              clipBehavior: Clip.antiAlias,
              child: url == null
                  ? Center(child: snap.hasError ? const Icon(Icons.broken_image) : const CircularProgressIndicator())
                  : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.broken_image)),
            ),
            Text(titulo, style: Theme.of(context).textTheme.bodySmall),
          ]),
        );
      },
    );
  }
}

// =============================================================================
// Rendimiento por unidad
// =============================================================================
class RendimientoDieselScreen extends StatefulWidget {
  const RendimientoDieselScreen({super.key});

  @override
  State<RendimientoDieselScreen> createState() => _RendimientoDieselScreenState();
}

class _RendimientoDieselScreenState extends State<RendimientoDieselScreen> {
  late DateTimeRange _rango = _CargasDieselScreenState._ultimosDias(30);
  late Future<(List<Fila>, Fila)> _datos = _cargar();

  Future<(List<Fila>, Fila)> _cargar() async =>
      (await DatosTaller.reporteDiesel(_rango.start, _rango.end), await DatosTaller.datosCargaDiesel(null));

  void _recargar() => setState(() { _datos = _cargar(); });

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Rendimiento';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    const columnas = ['Unidad', 'Cargas', 'Litros', 'Km', 'Rendimiento (km/L)', 'Costo', 'Cargas con alerta', 'Última carga'];
    hoja.appendRow([for (final c in columnas) xls.TextCellValue(c)]);
    xls.CellValue v(Object? x) =>
        x is num ? xls.DoubleCellValue(x.toDouble()) : xls.TextCellValue(x == null ? '' : '$x');
    for (final f in filas) {
      hoja.appendRow([
        v(f['unidad_numero']), v(f['cargas']), v(f['litros']), v(f['km']), v(f['rendimiento']), v(f['costo']),
        v(f['alertas']), v(fechaHora(f['ultima_carga'] as String?)),
      ]);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Rendimiento_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rendimiento por unidad')),
      body: FutureBuilder<(List<Fila>, Fila)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final (filas, info) = snap.data!;
          final minimo = (info['rendimiento_minimo'] as num?) ?? 2.8;
          final maximo = (info['rendimiento_maximo'] as num?) ?? 4;
          final litros = filas.fold<num>(0, (s, f) => s + ((f['litros'] as num?) ?? 0));
          final costo = filas.fold<num>(0, (s, f) => s + ((f['costo'] as num?) ?? 0));
          return Angosto(
            ancho: 900,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
              children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final r = await showDateRangePicker(
                          context: context, firstDate: DateTime(2026), lastDate: DateTime.now(), initialDateRange: _rango);
                      if (r != null) {
                        _rango = r;
                        _recargar();
                      }
                    },
                    icon: const Icon(Icons.date_range),
                    label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                  ),
                  if (puedeDescargar && filas.isNotEmpty)
                    OutlinedButton.icon(
                        onPressed: () => _excel(filas), icon: const Icon(Icons.download), label: const Text('Excel')),
                ]),
                const SizedBox(height: 8),
                Text('${filas.length} unidades · ${_dec(litros, 0)} L${costo > 0 ? ' · ${_pesos(costo)}' : ''}. '
                    'Las de peor rendimiento van primero. Rango aceptable: ${_dec(minimo)}–${_dec(maximo)} km/L.',
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                if (filas.isEmpty)
                  const Padding(padding: EdgeInsets.all(32), child: Text('Sin cargas en el periodo', textAlign: TextAlign.center)),
                for (final f in filas)
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: colorRendimiento(f['rendimiento'] as num?, minimo, maximo).withValues(alpha: 0.15),
                        child: Icon(Icons.local_shipping,
                            color: colorRendimiento(f['rendimiento'] as num?, minimo, maximo)),
                      ),
                      title: Text('Unidad ${f['unidad_numero']}'),
                      subtitle: Text('${f['cargas']} cargas · ${_dec(f['litros'] as num?, 0)} L'
                          '${f['km'] == null ? '' : ' · ${_dec(f['km'] as num, 0)} km'}'
                          '${(f['alertas'] as num? ?? 0) > 0 ? ' · ${f['alertas']} con alerta' : ''}'),
                      trailing: Text(
                        f['rendimiento'] == null ? '—' : '${_dec(f['rendimiento'] as num, 2)}\nkm/L',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colorRendimiento(f['rendimiento'] as num?, minimo, maximo),
                        ),
                      ),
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

// =============================================================================
// Tanque y pipas
// =============================================================================
class TanqueDieselScreen extends StatefulWidget {
  const TanqueDieselScreen({super.key});

  @override
  State<TanqueDieselScreen> createState() => _TanqueDieselScreenState();
}

class _TanqueDieselScreenState extends State<TanqueDieselScreen> {
  late Future<(Fila, List<Fila>)> _datos = _cargar();

  Future<(Fila, List<Fila>)> _cargar() async => (await DatosTaller.resumenTanque(), await DatosTaller.pipas());

  void _recargar() => setState(() { _datos = _cargar(); });

  Future<void> _nuevaPipa() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => const _DialogoPipa());
    if (ok == true) _recargar();
  }

  Future<void> _medir(Fila t) async {
    final r = await showDialog<Fila>(context: context, builder: (_) => _DialogoMedicion(capacidad: t['capacidad'] as num?));
    if (r == null || !mounted) return;
    final dif = r['diferencia'] as num?;
    if (dif != null && dif.abs() >= 1) {
      avisar(context, dif < 0
          ? 'Medición guardada: faltan ${_dec(-dif, 0)} L contra lo calculado'
          : 'Medición guardada: hay ${_dec(dif, 0)} L más de lo calculado');
    } else {
      avisar(context, 'Medición guardada');
    }
    _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tanque y pipas'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _nuevaPipa,
        icon: const Icon(Icons.add),
        label: const Text('Registrar pipa'),
      ),
      body: FutureBuilder<(Fila, List<Fila>)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final (t, pipas) = snap.data!;
          final mediciones = [for (final m in (t['mediciones'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
          return Angosto(
            ancho: 820,
            child: RefreshIndicator(
              onRefresh: () async => _recargar(),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                children: [
                  TarjetaTanque(t: t, onMedir: () => _medir(t)),
                  if ((t['por_revisar'] as num? ?? 0) > 0)
                    Card(
                      color: const Color(0xFFC62828).withValues(alpha: 0.1),
                      child: ListTile(
                        leading: const Icon(Icons.warning_amber_rounded, color: Color(0xFFC62828)),
                        title: Text('${t['por_revisar']} cargas por revisar'),
                        subtitle: const Text('Revísalas en Diésel › Cargas › Por revisar'),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text('Pipas', style: Theme.of(context).textTheme.titleMedium),
                  if (pipas.isEmpty)
                    const Padding(padding: EdgeInsets.all(24), child: Text('Sin pipas registradas', textAlign: TextAlign.center)),
                  for (final p in pipas) _filaPipa(p),
                  if (mediciones.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text('Mediciones', style: Theme.of(context).textTheme.titleMedium),
                    for (final m in mediciones)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.straighten),
                          title: Text('${_dec(m['litros'] as num?, 0)} L medidos · ${fechaHora(m['creado_en'] as String?)}'),
                          subtitle: Text([
                            if (m['estimado'] != null) 'Calculado ${_dec(m['estimado'] as num, 0)} L',
                            if (m['diferencia'] != null) 'Diferencia ${_dec(m['diferencia'] as num, 0)} L',
                            if (m['nota'] != null) '${m['nota']}',
                            '${m['registrado_por'] ?? ''}',
                          ].join(' · ')),
                          trailing: m['diferencia'] == null
                              ? null
                              : Icon(
                                  (m['diferencia'] as num) < -50 ? Icons.trending_down : Icons.check_circle_outline,
                                  color: (m['diferencia'] as num) < -50 ? const Color(0xFFC62828) : const Color(0xFF2E7D32),
                                ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _filaPipa(Fila p) => Opacity(
        opacity: p['anulada_en'] == null ? 1 : 0.5,
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.local_shipping_outlined),
            title: Text('${_dec(p['litros'] as num?, 0)} L · ${fechaCorta(p['fecha'] as String?)}'),
            subtitle: Text([
              if (p['proveedor'] != null) '${p['proveedor']}',
              if (p['precio_litro'] != null) '${_pesos(p['precio_litro'] as num)}/L',
              if (p['importe'] != null) 'Total ${_pesos(p['importe'] as num)}',
              if (p['factura'] != null) 'Factura ${p['factura']}',
              if (p['anulada_en'] != null) 'ANULADA',
            ].join(' · ')),
            trailing: p['anulada_en'] != null
                ? null
                : IconButton(
                    tooltip: 'Anular',
                    icon: const Icon(Icons.block),
                    onPressed: () async {
                      final si = await showDialog<bool>(
                        context: context,
                        builder: (d) => AlertDialog(
                          title: const Text('¿Anular esta pipa?'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(d), child: const Text('No')),
                            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Anular')),
                          ],
                        ),
                      );
                      if (si == true && mounted && await intentar(context, () => DatosTaller.anularPipa(p['id'] as String))) {
                        _recargar();
                      }
                    },
                  ),
          ),
        ),
      );
}

/// El tanque dibujado con su nivel y los datos a un lado (público para las pruebas).
class TarjetaTanque extends StatelessWidget {
  final Fila t;
  final VoidCallback onMedir;
  const TarjetaTanque({super.key, required this.t, required this.onMedir});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final cap = t['capacidad'] as num?;
    final minimo = t['minimo'] as num?;
    final nivel = t['nivel'] as num?;
    final fraccion = cap == null || nivel == null ? null : (nivel / cap).clamp(0.0, 1.0).toDouble();
    final bajo = nivel != null && minimo != null && nivel < minimo;
    final color = bajo ? const Color(0xFFC62828) : const Color(0xFFF9A825);

    final datos = <Widget>[
      Text(
        nivel == null ? 'Sin medición' : '≈ ${_dec(nivel, 0)} L',
        style: tema.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, color: bajo ? color : null),
      ),
      if (nivel != null) Text('${_dec(nivel / _galonALitro, 0)} galones', style: tema.textTheme.titleSmall),
      if (fraccion != null) Text('${(fraccion * 100).round()}% de ${_dec(cap, 0)} L', style: tema.textTheme.bodyMedium),
      if (bajo) ...[
        const SizedBox(height: 6),
        const Etiqueta('Abajo del mínimo: pedir pipa', Color(0xFFC62828), icono: Icons.warning_amber_rounded),
      ],
      const SizedBox(height: 12),
      if (t['medicion_en'] != null) ...[
        _dato(context, 'Última medición', '${_dec(t['medicion_litros'] as num?, 0)} L · ${fechaHora(t['medicion_en'] as String?)}'),
        _dato(context, 'Entró desde entonces', '+${_dec(t['entradas_desde'] as num?, 0)} L (pipas)'),
        _dato(context, 'Salió desde entonces', '−${_dec(t['salidas_desde'] as num?, 0)} L (${t['cargas_desde']} cargas)'),
      ] else
        Text('Mide el tanque una vez (con la regla o el medidor) para empezar a calcular el nivel.',
            style: tema.textTheme.bodySmall),
      if (minimo != null) _dato(context, 'Mínimo', '${_dec(minimo, 0)} L'),
      _dato(context, 'Totalizador de la bomba', '${_dec(t['ultimo_totalizador'] as num?)} gal'),
      _dato(context, 'Precio por litro', _pesos(t['precio_litro'] as num?)),
      if (cap == null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Falta la capacidad del tanque: Admin › Ajustes de taller › Tanque de diésel.',
              style: tema.textTheme.bodySmall?.copyWith(color: Colors.orange.shade800)),
        ),
      const SizedBox(height: 12),
      OutlinedButton.icon(onPressed: onMedir, icon: const Icon(Icons.straighten), label: const Text('Registrar medición')),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(builder: (context, c) {
          final tanque = SizedBox(
            width: 140,
            height: 220,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: fraccion ?? 0),
              duration: const Duration(milliseconds: 1200),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => CustomPaint(
                painter: _PintorTanque(
                  nivel: v,
                  minimo: cap == null || minimo == null ? null : (minimo / cap).clamp(0.0, 1.0).toDouble(),
                  liquido: color,
                  borde: tema.colorScheme.outline,
                  fondo: tema.colorScheme.surfaceContainerHighest,
                  desconocido: fraccion == null,
                ),
              ),
            ),
          );
          final info = Column(crossAxisAlignment: CrossAxisAlignment.start, children: datos);
          if (c.maxWidth < 420) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Center(child: tanque), const SizedBox(height: 16), info]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            tanque,
            const SizedBox(width: 24),
            Expanded(child: info),
          ]);
        }),
      ),
    );
  }

  Widget _dato(BuildContext context, String e, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 150, child: Text(e, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(child: Text(v)),
        ]),
      );
}

class _PintorTanque extends CustomPainter {
  final double nivel; // 0 a 1
  final double? minimo;
  final Color liquido;
  final Color borde;
  final Color fondo;
  final bool desconocido;
  _PintorTanque({
    required this.nivel,
    required this.minimo,
    required this.liquido,
    required this.borde,
    required this.fondo,
    required this.desconocido,
  });

  @override
  void paint(Canvas c, Size s) {
    final cuerpo = RRect.fromRectAndRadius(Rect.fromLTWH(8, 14, s.width - 16, s.height - 22), const Radius.circular(22));
    // Boca de llenado
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(s.width / 2 - 14, 2, 28, 16), const Radius.circular(4)),
        Paint()..color = borde);
    c.drawRRect(cuerpo, Paint()..color = fondo);
    if (!desconocido && nivel > 0) {
      c.save();
      c.clipRRect(cuerpo);
      final alto = cuerpo.height * nivel;
      final arriba = cuerpo.bottom - alto;
      final ola = Path()..moveTo(cuerpo.left, arriba);
      const ondas = 3;
      final paso = cuerpo.width / ondas;
      for (var i = 0; i < ondas; i++) {
        final x = cuerpo.left + paso * i;
        ola.quadraticBezierTo(x + paso / 4, arriba - 5, x + paso / 2, arriba);
        ola.quadraticBezierTo(x + paso * 3 / 4, arriba + 5, x + paso, arriba);
      }
      ola
        ..lineTo(cuerpo.right, cuerpo.bottom)
        ..lineTo(cuerpo.left, cuerpo.bottom)
        ..close();
      c.drawPath(
        ola,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [liquido.withValues(alpha: 0.75), liquido],
          ).createShader(cuerpo.outerRect),
      );
      // Brillo
      c.drawRect(Rect.fromLTWH(cuerpo.left + 12, arriba + 8, 8, alto - 16 < 0 ? 0 : alto - 16),
          Paint()..color = Colors.white.withValues(alpha: 0.18));
      c.restore();
    }
    // Marcas cada 25 %
    final marca = Paint()
      ..color = borde.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (final f in [0.25, 0.5, 0.75]) {
      final y = cuerpo.bottom - cuerpo.height * f;
      c.drawLine(Offset(cuerpo.right - 16, y), Offset(cuerpo.right - 4, y), marca);
    }
    // Línea del mínimo
    if (minimo != null) {
      final y = cuerpo.bottom - cuerpo.height * minimo!;
      final rojo = Paint()
        ..color = const Color(0xFFC62828)
        ..strokeWidth = 2;
      for (var x = cuerpo.left + 4; x < cuerpo.right - 4; x += 10) {
        c.drawLine(Offset(x, y), Offset(x + 5, y), rojo);
      }
    }
    if (desconocido) {
      final tp = TextPainter(
        text: TextSpan(text: '?', style: TextStyle(fontSize: 48, color: borde, fontWeight: FontWeight.w300)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(c, Offset(s.width / 2 - tp.width / 2, s.height / 2 - tp.height / 2));
    }
    c.drawRRect(cuerpo, Paint()
      ..color = borde
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(_PintorTanque o) =>
      o.nivel != nivel || o.minimo != minimo || o.liquido != liquido || o.desconocido != desconocido || o.borde != borde;
}

class _DialogoMedicion extends StatefulWidget {
  final num? capacidad;
  const _DialogoMedicion({required this.capacidad});

  @override
  State<_DialogoMedicion> createState() => _DialogoMedicionState();
}

class _DialogoMedicionState extends State<_DialogoMedicion> {
  final _litros = TextEditingController();
  final _nota = TextEditingController();
  bool _galones = false;
  bool _enviando = false;
  String? _error;

  @override
  void dispose() {
    _litros.dispose();
    _nota.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    final n = _numero(_litros.text);
    if (n == null || n < 0) {
      setState(() => _error = 'Captura lo que se midió');
      return;
    }
    final litros = _galones ? n * _galonALitro : n;
    setState(() => _enviando = true);
    try {
      final r = await DatosTaller.registrarMedicion(litros, _nota.text.trim());
      if (mounted) Navigator.pop(context, r);
    } catch (e) {
      if (mounted) {
        setState(() {
          _enviando = false;
          _error = mensajeDeError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Registrar medición'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(
          'Lo que hay en el tanque ahora, medido con la regla o el medidor del tanque. '
          'Corrige el cálculo y muestra si falta diésel.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Litros')),
            ButtonSegment(value: true, label: Text('Galones')),
          ],
          selected: {_galones},
          onSelectionChanged: (v) => setState(() => _galones = v.first),
        ),
        TextField(
          controller: _litros,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Cantidad medida',
            suffixText: _galones ? 'gal' : 'L',
            helperText: widget.capacidad == null ? null : 'Capacidad: ${_dec(widget.capacidad, 0)} L',
          ),
        ),
        TextField(controller: _nota, decoration: const InputDecoration(labelText: 'Nota')),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ]),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}

class _DialogoPipa extends StatefulWidget {
  const _DialogoPipa();

  @override
  State<_DialogoPipa> createState() => _DialogoPipaState();
}

class _DialogoPipaState extends State<_DialogoPipa> {
  final _form = GlobalKey<FormState>();
  final _litros = TextEditingController();
  final _precio = TextEditingController();
  final _factura = TextEditingController();
  final _nota = TextEditingController();
  String _fecha = fechaIso(DateTime.now());
  String? _proveedor;
  late final Future<List<Fila>> _proveedores = DatosTaller.proveedores();
  bool _enviando = false;

  @override
  void dispose() {
    for (final c in [_litros, _precio, _factura, _nota]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.registrarPipa({
        'fecha': _fecha,
        'litros': _numero(_litros.text),
        'precio_litro': _numero(_precio.text),
        'proveedor_id': _proveedor,
        'factura': _factura.text.trim(),
        'nota': _nota.text.trim(),
      }),
      exito: 'Pipa registrada',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Registrar pipa'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CampoFecha(etiqueta: 'Fecha', valor: _fecha, alCambiar: (v) => setState(() => _fecha = v ?? _fecha)),
            TextFormField(
              controller: _litros,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Litros que entraron *'),
              validator: (v) => (_numero(v ?? '') ?? 0) <= 0 ? 'Captura los litros' : null,
            ),
            TextFormField(
              controller: _precio,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Precio por litro', helperText: 'Para calcular el costo de cada carga'),
              validator: (v) => (v ?? '').trim().isEmpty || (_numero(v!) ?? 0) > 0 ? null : 'Número mayor a cero',
            ),
            FutureBuilder<List<Fila>>(
              future: _proveedores,
              builder: (context, snap) => DropdownButtonFormField<String?>(
                initialValue: _proveedor,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Proveedor'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Sin proveedor')),
                  for (final p in snap.data ?? const <Fila>[])
                    if (p['activo'] != false)
                      DropdownMenuItem<String?>(value: p['id'] as String, child: Text('${p['nombre']}')),
                ],
                onChanged: (v) => setState(() => _proveedor = v),
              ),
            ),
            TextFormField(controller: _factura, decoration: const InputDecoration(labelText: 'Factura')),
            TextFormField(controller: _nota, decoration: const InputDecoration(labelText: 'Nota')),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}

// =============================================================================
// Unidades retenidas por rendimiento bajo
// =============================================================================
class RetencionesScreen extends StatefulWidget {
  const RetencionesScreen({super.key});

  @override
  State<RetencionesScreen> createState() => _RetencionesScreenState();
}

class _RetencionesScreenState extends State<RetencionesScreen> {
  bool _activas = true;
  late Future<List<Fila>> _datos = DatosTaller.retenciones(activas: true);

  void _recargar() => setState(() { _datos = DatosTaller.retenciones(activas: _activas); });

  Future<void> _liberar(Fila r) async {
    final nota = await pedirMotivo(context, 'Liberar unidad ${r['unidad_numero']}',
        ayuda: 'Por qué se libera (qué dijo el operador, qué se revisó)');
    if (nota == null || !mounted) return;
    if (await intentar(context, () => DatosTaller.liberarRetencion(r['id'] as String, nota),
        exito: 'Unidad liberada: caseta ya puede registrar su salida')) {
      _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Unidades retenidas'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      body: Angosto(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Retenidas'), icon: Icon(Icons.lock_outline)),
                ButtonSegment(value: false, label: Text('Liberadas'), icon: Icon(Icons.lock_open)),
              ],
              selected: {_activas},
              onSelectionChanged: (v) {
                _activas = v.first;
                _recargar();
              },
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Fila>>(
              future: _datos,
              builder: (context, snap) {
                if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
                final lista = snap.data!;
                if (lista.isEmpty) {
                  return Center(
                    child: Text(_activas ? 'No hay unidades retenidas' : 'Sin liberaciones todavía',
                        style: tema.textTheme.titleMedium),
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async => _recargar(),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                    children: [
                      if (_activas)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'Caseta no puede registrar la salida de estas unidades hasta que se liberen. '
                            'El relleno ya quedó guardado.',
                            style: tema.textTheme.bodySmall,
                          ),
                        ),
                      for (final r in lista)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Icon(_activas ? Icons.lock : Icons.lock_open,
                                    color: _activas ? const Color(0xFFC62828) : const Color(0xFF2E7D32)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text('Unidad ${r['unidad_numero']}',
                                      style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                                ),
                                if (r['rendimiento'] != null)
                                  Etiqueta('${_dec(r['rendimiento'] as num, 2)} km/L', const Color(0xFFC62828),
                                      icono: Icons.speed),
                              ]),
                              const SizedBox(height: 6),
                              Text('${r['motivo']}'),
                              Text(
                                [
                                  'Desde ${fechaHora(r['creado_en'] as String?)}',
                                  if (r['operador'] != null) 'Operador: ${r['operador']}',
                                  if (r['km_recorridos'] != null) '${_dec(r['km_recorridos'] as num, 0)} km',
                                  if (r['litros'] != null) '${_dec(r['litros'] as num, 1)} L',
                                ].join(' · '),
                                style: tema.textTheme.bodySmall,
                              ),
                              if (!_activas) ...[
                                const SizedBox(height: 6),
                                Text('Liberada ${fechaHora(r['liberada_en'] as String?)} por ${r['liberada_por'] ?? '—'}: '
                                    '${r['nota_liberacion'] ?? ''}'),
                              ],
                              if (_activas) ...[
                                const SizedBox(height: 10),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FilledButton.icon(
                                    onPressed: () => _liberar(r),
                                    icon: const Icon(Icons.lock_open),
                                    label: const Text('Liberar unidad'),
                                  ),
                                ),
                              ],
                            ]),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
