/// Lectura de la lista de asignaciones copiada del correo o de Excel.
/// Sin dependencias de Flutter para poder probarla sola.
library;

/// Campos que se reconocen en la lista.
enum CampoLista {
  ignorar('—'),
  unidad('Tracto'),
  team('Operador(es)'),
  caja('Caja'),
  placas('Placas'),
  vin('VIN'),
  guia('Guía / ref.'),
  viaje('No. de viaje (TSI)'),
  linea('Línea'),
  origen('Origen'),
  destino('Destino'),
  cliente('Cliente'),
  fecha('Fecha'),
  hora('Hora');

  final String titulo;
  const CampoLista(this.titulo);
}

String sinAcentos(String s) {
  const de = 'ÁÉÍÓÚÜÑáéíóúüñ';
  const a = 'AEIOUUNaeiouun';
  final b = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    final i = de.indexOf(c);
    b.write(i < 0 ? c : a[i]);
  }
  return b.toString();
}

String normal(String s) => sinAcentos(s).toUpperCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// Reconoce el encabezado de una columna.
CampoLista campoDeEncabezado(String h) {
  final t = normal(h);
  bool tiene(List<String> ps) => ps.any((p) => RegExp('(^|[^A-Z])$p([^A-Z]|\$)').hasMatch(t));
  if (tiene(['VIN', 'SERIE'])) return CampoLista.vin;
  if (tiene(['PLACAS?', 'PLATES?', 'PLACA'])) return CampoLista.placas;
  if (tiene(['TEAM', 'OPERADOR(ES)?', 'DRIVERS?', 'CHOFER(ES)?'])) return CampoLista.team;
  if (tiene(['CAJA', 'TRAILER', 'REMOLQUE', 'CONTENEDOR'])) return CampoLista.caja;
  if (tiene(['UNIDAD', 'UNIT', 'TRUCK', 'TRACTO', 'TRACTOR', 'CAMION', 'ECO'])) return CampoLista.unidad;
  if (tiene(['VIAJE', 'TRIP', 'NO\\.? ?VIAJE'])) return CampoLista.viaje;
  if (tiene(['GUIA', 'BOL', 'REF', 'REFERENCIA', 'SHIPMENT', 'PRO', 'LOAD'])) return CampoLista.guia;
  if (tiene(['LINEA', 'CARRIER', 'TRANSPORTISTA'])) return CampoLista.linea;
  if (tiene(['ORIGEN', 'ORIGIN', 'PICK ?UP', 'SHIPPER', 'PATIO', 'YARD'])) return CampoLista.origen;
  if (tiene(['DESTINO', 'DEST', 'DESTINATION', 'CONSIGNEE', 'DELIVERY'])) return CampoLista.destino;
  if (tiene(['CLIENTE', 'CUSTOMER', 'CLIENT'])) return CampoLista.cliente;
  if (tiene(['FECHA', 'DATE', 'DIA'])) return CampoLista.fecha;
  if (tiene(['HORA', 'TIME', 'CITA', 'APPT', 'APPOINTMENT'])) return CampoLista.hora;
  return CampoLista.ignorar;
}

/// Orden de columnas de la lista de B1 cuando no trae encabezado:
/// tracto, team, caja, placas, VIN, referencia, patio donde se engancha
/// la caja (origen), destino, cliente.
const ordenSinEncabezado = [
  CampoLista.unidad,
  CampoLista.team,
  CampoLista.caja,
  CampoLista.placas,
  CampoLista.vin,
  CampoLista.guia,
  CampoLista.origen,
  CampoLista.destino,
  CampoLista.cliente,
  CampoLista.fecha,
];

class ListaPegada {
  final List<List<String>> filas;
  final List<CampoLista> columnas;
  final bool conEncabezado;
  const ListaPegada(this.filas, this.columnas, this.conEncabezado);

  int get numColumnas => columnas.length;
}

List<String> _partir(String linea) {
  if (linea.contains('\t')) return linea.split('\t').map((x) => x.trim()).toList();
  if (linea.contains('|')) return linea.split('|').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
  if (linea.contains(';')) return linea.split(';').map((x) => x.trim()).toList();
  return linea.split(RegExp(r'\s{2,}')).map((x) => x.trim()).toList();
}

/// Separa el texto en renglones y columnas y reconoce el encabezado.
ListaPegada leerLista(String textoPegado) {
  final lineas = textoPegado.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
  if (lineas.isEmpty) return const ListaPegada([], [], false);
  var filas = lineas.map(_partir).toList();
  final n = filas.map((f) => f.length).reduce((a, b) => a > b ? a : b);
  filas = [for (final f in filas) [...f, for (var i = f.length; i < n; i++) '']];
  final enc = [for (final h in filas.first) campoDeEncabezado(h)];
  final reconocidos = enc.where((c) => c != CampoLista.ignorar).length;
  // Un renglón con varios números (tracto, caja, VIN, referencia) es de datos, no encabezado
  final conNumeros = filas.first.where((c) => RegExp(r'\d').hasMatch(c)).length;
  if (reconocidos >= 2 && conNumeros < 2) {
    return ListaPegada(filas.skip(1).toList(), enc, true);
  }
  return ListaPegada(filas, [for (var i = 0; i < n; i++) i < ordenSinEncabezado.length ? ordenSinEncabezado[i] : CampoLista.ignorar], false);
}

/// Nombres del team: "JUAN PEREZ / PEDRO LOPEZ", "Juan & Pedro", "Juan, Pedro", "Juan y Pedro".
List<String> partirTeam(String t) => t
    .split(RegExp(r'\s*(?:/|&|,|\+|\s+Y\s+|\s+AND\s+)\s*', caseSensitive: false))
    .map((x) => x.trim())
    .where((x) => x.isNotEmpty)
    .toList();

/// Busca un nombre en la lista de operadores: exacto, luego que contenga
/// todas las palabras escritas. Regresa null si no hay uno solo.
T? buscarPorNombre<T>(String nombre, List<T> opciones, String Function(T) nombreDe) {
  final c = candidatosPorNombre(nombre, opciones, nombreDe);
  return c.length == 1 ? c.first : null;
}

/// Operadores que pueden ser el nombre de la lista. Las listas suelen traer
/// solo nombre y primer apellido ("JORGE PEREZ") y el alta tiene el nombre
/// completo ("JORGE ALBERTO PEREZ AMADOR"): sin acentos, en cualquier orden.
/// 1) exacto; 2) todas las palabras escritas están en el nombre;
/// 3) si no, las que coinciden en al menos dos palabras (la primera incluida).
List<T> candidatosPorNombre<T>(String nombre, List<T> opciones, String Function(T) nombreDe) {
  final q = normal(nombre).replaceAll('.', '');
  if (q.isEmpty) return const [];
  final exactos = opciones.where((o) => normal(nombreDe(o)) == q).toList();
  if (exactos.isNotEmpty) return exactos;
  final palabras = q.split(' ').where((p) => p.isNotEmpty).toList();
  bool esta(String p, List<String> ws) => ws.any((w) => w == p || (p.length >= 3 && w.startsWith(p)));
  final todas = opciones.where((o) {
    final ws = normal(nombreDe(o)).split(' ');
    return palabras.every((p) => esta(p, ws));
  }).toList();
  if (todas.isNotEmpty || palabras.length < 2) return todas;
  final puntos = <T, int>{};
  for (final o in opciones) {
    final ws = normal(nombreDe(o)).split(' ');
    if (!esta(palabras.first, ws)) continue;
    final n = palabras.where((p) => esta(p, ws)).length;
    if (n >= 2) puntos[o] = n;
  }
  final lista = puntos.keys.toList()..sort((a, b) => puntos[b]!.compareTo(puntos[a]!));
  return lista;
}

/// "PEND", "PENDIENTE", "-", "N/A", "TBD": todavía sin tracto.
bool esPendiente(String s) => RegExp(r'^(PEND(IENTE)?|POR ASIGNAR|SIN ASIGNAR|TBD|N/?A|-+|\?+)$').hasMatch(normal(s));

String _num(String s) => normal(s).replaceAll(RegExp(r'[\s\-_.#]'), '');

/// Tractos que pueden ser el número de la lista. "401" puede ser 401M,
/// 401STX o 401S: mismo número con distinta letra al final. Si la lista
/// trae letra ("401S"), también entran los que empiezan con esa letra
/// ("401STX"). Si hay más de uno, se pregunta cuál.
List<T> candidatosUnidad<T>(String numero, List<T> opciones, String Function(T) numeroDe) {
  final q = _num(numero);
  if (q.isEmpty) return const [];
  final mq = RegExp(r'^(\d+)([A-Z]*)$').firstMatch(q);
  final exactos = <T>[], parecidos = <T>[];
  for (final o in opciones) {
    final n = _num(numeroDe(o));
    if (n == q) {
      exactos.add(o);
      continue;
    }
    if (mq == null) continue;
    final mn = RegExp(r'^(\d+)([A-Z]*)$').firstMatch(n);
    if (mn == null || mn.group(1) != mq.group(1)) continue;
    final sq = mq.group(2)!, sn = mn.group(2)!;
    if (sq.isEmpty || (sn.isNotEmpty && (sn.startsWith(sq) || sq.startsWith(sn)))) parecidos.add(o);
  }
  // Exacto y sin letra en la lista: si hay otros con el mismo número y letra, se pregunta
  if (exactos.isNotEmpty && (mq == null || mq.group(2)!.isNotEmpty)) return exactos;
  return [...exactos, ...parecidos];
}

/// Fecha escrita como 30/12/2026, 12/30/2026, 2026-12-30, 30/12 o 30-dic.
DateTime? leerFecha(String s, DateTime hoy) {
  final t = normal(s);
  if (t.isEmpty) return null;
  final iso = DateTime.tryParse(t);
  if (iso != null) return DateTime(iso.year, iso.month, iso.day);
  final m = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})(?:[/\-.](\d{2,4}))?$').firstMatch(t);
  if (m != null) {
    var a = int.parse(m.group(1)!), b = int.parse(m.group(2)!);
    var y = m.group(3) == null ? hoy.year : int.parse(m.group(3)!);
    if (y < 100) y += 2000;
    // Día primero (México); si no cuadra, mes primero (EE.UU.)
    if (b > 12 && a <= 12) (a, b) = (b, a);
    if (b < 1 || b > 12 || a < 1 || a > 31) return null;
    return DateTime(y, b, a);
  }
  const meses = ['ENE', 'FEB', 'MAR', 'ABR', 'MAY', 'JUN', 'JUL', 'AGO', 'SEP', 'OCT', 'NOV', 'DIC'];
  const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
  final w = RegExp(r'^(\d{1,2})[\s\-/]*([A-Z]{3})[A-Z]*(?:[\s\-/]*(\d{2,4}))?$').firstMatch(t);
  if (w != null) {
    var mes = meses.indexOf(w.group(2)!);
    if (mes < 0) mes = months.indexOf(w.group(2)!);
    if (mes < 0) return null;
    var y = w.group(3) == null ? hoy.year : int.parse(w.group(3)!);
    if (y < 100) y += 2000;
    return DateTime(y, mes + 1, int.parse(w.group(1)!));
  }
  return null;
}

/// Hora "7:30", "07:30 AM", "1930".
String? leerHora(String s) {
  final t = normal(s).replaceAll('.', '');
  final m = RegExp(r'^(\d{1,2}):?(\d{2})\s*(AM|PM)?$').firstMatch(t);
  if (m == null) return null;
  var h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  if (m.group(3) == 'PM' && h < 12) h += 12;
  if (m.group(3) == 'AM' && h == 12) h = 0;
  if (h > 23 || min > 59) return null;
  return '${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}';
}
