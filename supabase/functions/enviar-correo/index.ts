// =============================================================================
// STX Control de Patio — Función "enviar-correo"
//
// Revisa la cola `correos_pendientes` y, por cada entrada/salida de caja:
//   1. Junta los datos del movimiento (unidad, sellos, cliente, operador,
//      inspecciones, formato CTPAT, intercambio y firmas).
//   2. Genera los PDF "Check List CTPAT 17 puntos" e "Intercambio".
//   3. Envía el correo por Gmail a los destinatarios activos.
//
// Secretos que se configuran en Supabase (Edge Functions → Secrets):
//   GMAIL_USER          cuenta de Gmail que envía
//   GMAIL_APP_PASSWORD  contraseña de aplicación de esa cuenta
// SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY los pone Supabase solo.
// =============================================================================

import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.49.1';
import { PDFDocument, type PDFFont, type PDFImage, type PDFPage, rgb, StandardFonts } from 'npm:pdf-lib@1.17.1';
import nodemailer from 'npm:nodemailer@6.9.16';
import * as XLSX from 'npm:xlsx@0.18.5';
import { Buffer } from 'node:buffer';
import { importPKCS8, SignJWT } from 'npm:jose@5.9.6';

const ZONA_HORARIA = 'America/Matamoros'; // Nuevo Laredo, Tamps.
const MAX_INTENTOS = 5;
const POR_CORRIDA = 10;

// -----------------------------------------------------------------------------
// Tipos de datos
// -----------------------------------------------------------------------------
type Json = Record<string, unknown>;

interface Punto {
  orden: number;
  descripcion: string;
  resultado: 'correcto' | 'anomalia' | 'no_aplica';
  observaciones: string | null;
}

interface Inspeccion {
  elemento: 'tractocamion' | 'caja';
  tiene_anomalia: boolean;
  puntos: Punto[];
}

interface Sello {
  tipo: string | null;
  numero: string | null;
  condicion: string;
}

interface Firma {
  firmante: 'guardia' | 'operador';
  nombre: string;
  png: Uint8Array | null;
}

export interface DatosMovimiento {
  id: string;
  tipo: 'entrada' | 'salida';
  operacion: 'caja' | 'trompo';
  estado: string;
  motivoConflicto: string | null;
  motivoRetencion?: string | null; // salida de unidad retenida o en taller
  fecha: Date;
  caja: string | null;
  tracto: string | null;
  condicion: string | null;
  cliente: string | null;
  empresa: string | null;
  operador: string | null;
  registro: string | null;
  observaciones: string | null;
  sellos: Sello[];
  inspecciones: Inspeccion[];
  ctpat: Json | null;
  firmas: Firma[];
}

export interface DatosIntercambio {
  folio: number;
  entrada: { mov: DatosMovimiento; datos: Json } | null;
  salida: { mov: DatosMovimiento; datos: Json } | null;
}

// -----------------------------------------------------------------------------
// Utilidades de texto y fechas
// -----------------------------------------------------------------------------
const fmtFecha = (d: Date) =>
  new Intl.DateTimeFormat('es-MX', { timeZone: ZONA_HORARIA, day: '2-digit', month: '2-digit', year: 'numeric' }).format(d);
const fmtHora = (d: Date) =>
  new Intl.DateTimeFormat('es-MX', { timeZone: ZONA_HORARIA, hour: '2-digit', minute: '2-digit', hour12: false }).format(d);

/** Las fuentes estándar de PDF solo aceptan WinAnsi: se reemplaza lo demás. */
function limpio(t: unknown): string {
  return String(t ?? '')
    .replace(/[‘’]/g, "'")
    .replace(/[“”]/g, '"')
    .replace(/[^\x20-\x7E -ÿ–—•…]/g, '');
}

const condicionSello: Record<string, string> = {
  integro: 'Íntegro', danado: 'Dañado', violado: 'Violado', sin_sello: 'Sin sello',
};
const textoCondicion = (c: string | null) => (c === 'cargada' ? 'Cargada' : c === 'vacia' ? 'Vacía' : '—');
const textoSello = (s: Sello) =>
  s.condicion === 'sin_sello' ? 'Sin sello' : `${s.numero} (${s.tipo === 'botella' ? 'botella' : 'plástico'}, ${condicionSello[s.condicion]})`;

/** Caja cargada que entra con un sello que no está íntegro. */
function anomaliasSello(m: DatosMovimiento): string[] {
  if (m.tipo !== 'entrada' || m.condicion !== 'cargada') return [];
  return m.sellos.filter((s) => s.condicion !== 'integro')
    .map((s) => (s.condicion === 'sin_sello' ? 'Sello — Sin sello (faltante)' : `Sello — ${s.numero} ${condicionSello[s.condicion]?.toLowerCase() ?? s.condicion}`));
}

function anomalias(m: DatosMovimiento): string[] {
  return [...anomaliasSello(m), ...m.inspecciones.flatMap((i) =>
    i.puntos
      .filter((p) => p.resultado === 'anomalia')
      .map((p) => `${i.elemento === 'caja' ? 'Caja' : 'Tractocamión'} — ${p.descripcion}${p.observaciones ? `: ${p.observaciones}` : ''}`)
  )];
}

// -----------------------------------------------------------------------------
// Dibujo de PDF (coordenadas desde arriba)
// -----------------------------------------------------------------------------
const NEGRO = rgb(0, 0, 0);
const GRIS = rgb(0.45, 0.45, 0.45);
const AZUL = rgb(0.1, 0.21, 0.31);
const ROJO = rgb(0.75, 0.1, 0.1);
const NARANJA = rgb(0.95, 0.6, 0.2);

class Hoja {
  constructor(public page: PDFPage, public f: PDFFont, public b: PDFFont) {}
  get alto() { return this.page.getHeight(); }

  texto(t: unknown, x: number, y: number, size = 8, opts: { bold?: boolean; color?: ReturnType<typeof rgb>; max?: number } = {}) {
    let s = limpio(t);
    const font = opts.bold ? this.b : this.f;
    if (opts.max) {
      while (s.length > 1 && font.widthOfTextAtSize(s, size) > opts.max) s = s.slice(0, -2) + '…';
    }
    this.page.drawText(s, { x, y: this.alto - y - size, size, font, color: opts.color ?? NEGRO });
  }

  /** Texto con salto de línea; devuelve la altura usada. */
  parrafo(t: unknown, x: number, y: number, ancho: number, size = 7, color = NEGRO): number {
    const palabras = limpio(t).split(/\s+/);
    let linea = '';
    let yy = y;
    for (const p of palabras) {
      const prueba = linea ? `${linea} ${p}` : p;
      if (this.f.widthOfTextAtSize(prueba, size) > ancho && linea) {
        this.texto(linea, x, yy, size, { color });
        yy += size + 2;
        linea = p;
      } else {
        linea = prueba;
      }
    }
    if (linea) { this.texto(linea, x, yy, size, { color }); yy += size + 2; }
    return yy - y;
  }

  linea(x1: number, y1: number, x2: number, y2: number, grosor = 0.6, color = NEGRO) {
    this.page.drawLine({ start: { x: x1, y: this.alto - y1 }, end: { x: x2, y: this.alto - y2 }, thickness: grosor, color });
  }

  caja(x: number, y: number, w: number, h: number, opts: { relleno?: ReturnType<typeof rgb>; borde?: number } = {}) {
    this.page.drawRectangle({
      x, y: this.alto - y - h, width: w, height: h,
      borderColor: NEGRO, borderWidth: opts.borde ?? 0.6, color: opts.relleno,
    });
  }

  /** Campo "Etiqueta: valor______" */
  campo(etiqueta: string, valor: unknown, x: number, y: number, ancho: number, size = 8) {
    const et = limpio(etiqueta) + ' ';
    const w = this.f.widthOfTextAtSize(et, size);
    this.texto(et, x, y, size);
    this.texto(valor ?? '', x + w + 2, y - 0.5, size, { bold: true, max: ancho - w - 4, color: AZUL });
    this.linea(x + w, y + size + 1.5, x + ancho, y + size + 1.5, 0.4, GRIS);
  }

  /** Círculo marcado: true = relleno, false = vacío */
  circulo(x: number, y: number, marcado: boolean, r = 4) {
    this.page.drawCircle({ x: x + r, y: this.alto - y - r, size: r, borderColor: NEGRO, borderWidth: 0.6, color: marcado ? NEGRO : undefined });
  }

  imagen(img: PDFImage, x: number, y: number, w: number, h: number) {
    const esc = Math.min(w / img.width, h / img.height);
    const ww = img.width * esc;
    const hh = img.height * esc;
    this.page.drawImage(img, { x: x + (w - ww) / 2, y: this.alto - y - h + (h - hh) / 2, width: ww, height: hh });
  }
}

async function nuevoPdf() {
  const doc = await PDFDocument.create();
  const f = await doc.embedFont(StandardFonts.Helvetica);
  const b = await doc.embedFont(StandardFonts.HelveticaBold);
  const logo = await doc.embedJpg(Uint8Array.from(atob(LOGO_JPG_BASE64), (c) => c.charCodeAt(0)));
  const page = doc.addPage([612, 792]); // carta
  return { doc, hoja: new Hoja(page, f, b), logo };
}

async function firmaImg(doc: PDFDocument, firmas: Firma[], quien: 'guardia' | 'operador') {
  const fi = firmas.find((x) => x.firmante === quien);
  if (!fi?.png) return { nombre: fi?.nombre ?? '', img: null };
  try {
    return { nombre: fi.nombre, img: await doc.embedPng(fi.png) };
  } catch {
    return { nombre: fi.nombre, img: null };
  }
}

// -----------------------------------------------------------------------------
// PDF 1: Check List de Inspección de Compartimentos Ocultos (CTPAT 17 puntos)
// -----------------------------------------------------------------------------
export async function pdfCtpat(m: DatosMovimiento): Promise<Uint8Array> {
  const { doc, hoja: h, logo } = await nuevoPdf();
  const c = (m.ctpat ?? {}) as Json;
  const M = 30;
  const W = 612 - 2 * M;

  h.imagen(logo, M, 24, 150, 64);
  h.texto('Check List de', 250, 34, 13);
  h.texto('Inspección de Compartimentos Ocultos', 210, 52, 13);
  h.texto('CTPAT', 500, 36, 20, { bold: true, color: AZUL });

  // Encabezado
  let y = 100;
  h.caja(M, y, W, 66);
  h.linea(M, y + 22, M + W, y + 22);
  h.linea(M, y + 44, M + W, y + 44);
  h.texto('INSPECCIÓN:', M + 4, y + 7, 9, { bold: true });
  h.texto('Entrada', M + 76, y + 8); h.circulo(M + 108, y + 7, m.tipo === 'entrada');
  h.texto('Salida', M + 126, y + 8); h.circulo(M + 152, y + 7, m.tipo === 'salida');
  h.texto('Estatus:', M + 180, y + 7, 9, { bold: true });
  h.texto('Vacío', M + 222, y + 8); h.circulo(M + 246, y + 7, m.condicion === 'vacia');
  h.texto('Cargado', M + 262, y + 8); h.circulo(M + 296, y + 7, m.condicion === 'cargada');
  h.campo('FECHA:', fmtFecha(m.fecha), M + 340, y + 7, 120, 9);
  h.campo('HORA:', fmtHora(m.fecha), M + 468, y + 7, 80, 9);

  h.campo('Carro:', m.tracto ?? '', M + 4, y + 29, 120);
  h.campo('Placas:', c.placas ?? '', M + 130, y + 29, 120);
  h.campo('Empresa:', m.empresa ?? '', M + 256, y + 29, 160);
  h.campo('Localización:', c.localizacion ?? '', M + 420, y + 29, 128);

  h.campo('Línea (remolque):', m.operacion === 'caja' ? m.empresa ?? '' : 'N/A', M + 4, y + 51, 140);
  h.campo('No. remolque:', m.caja ?? 'N/A', M + 148, y + 51, 110);
  h.campo('No. de sello:', m.sellos.map((s) => (s.condicion === 'sin_sello' ? 'Sin sello' : s.numero)).join(', ') || 'N/A', M + 262, y + 51, 120);
  h.campo('Chasis:', c.numero_chasis ?? '', M + 386, y + 51, 90);
  h.campo('Largo:', c.largo_pies ? `${c.largo_pies} pies` : '', M + 480, y + 51, 68);

  y += 74;
  h.texto('Tipo de remolque:', M + 4, y, 8, { bold: true });
  const tipos: [string, string][] = [['caja', 'Caja'], ['plataforma', 'Plataforma'], ['semi_low_boy', 'Semi low boy'],
    ['low_boy', 'Low boy'], ['contenedor', 'Contenedor'], ['popis', 'Popis']];
  let x = M + 84;
  for (const [k, t] of tipos) {
    h.texto(t, x, y + 1); x += h.f.widthOfTextAtSize(t, 8) + 4;
    h.circulo(x, y, c.tipo_remolque === k); x += 20;
  }

  // Puntos de inspección
  y += 22;
  h.texto('PUNTOS DE INSPECCIÓN', 230, y, 11, { bold: true });
  h.texto('Marca:  círculo = correcto    X = anomalía    N/A = no aplica', 205, y + 15, 7, { color: GRIS });
  y += 30;

  const columna = (titulo: string, insp: Inspeccion | undefined, desde: number, x0: number, ancho: number, y0: number) => {
    h.texto(titulo, x0, y0, 10, { bold: true });
    let yy = y0 + 16;
    if (!insp) {
      h.texto('No aplica (sin esta unidad en el movimiento)', x0, yy, 8, { color: GRIS });
      return yy + 14;
    }
    for (const p of [...insp.puntos].sort((a, b) => a.orden - b.orden)) {
      h.caja(x0, yy - 1, 22, 11);
      if (p.resultado === 'correcto') h.circulo(x0 + 7, yy + 0.5, true, 3.5);
      else h.texto(p.resultado === 'anomalia' ? 'X' : 'N/A', x0 + (p.resultado === 'anomalia' ? 8 : 3), yy + 1, 7, { bold: true, color: p.resultado === 'anomalia' ? ROJO : NEGRO });
      h.texto(`${p.orden + desde}.- ${p.descripcion}`, x0 + 28, yy, 8, { max: ancho - 30 });
      yy += 12;
      if (p.observaciones) {
        yy += h.parrafo(`Obs.: ${p.observaciones}`, x0 + 36, yy, ancho - 40, 7, ROJO);
      }
      yy += 3;
    }
    return yy;
  };
  const tr = m.inspecciones.find((i) => i.elemento === 'tractocamion');
  const ca = m.inspecciones.find((i) => i.elemento === 'caja');
  const fin1 = columna('TRACTOCAMIÓN', tr, 0, M, W / 2 - 10, y);
  const fin2 = columna('REMOLQUE', ca, 7, M + W / 2 + 6, W / 2 - 6, y);
  y = Math.max(fin1, fin2) + 10;

  // Libre de plagas y acción requerida
  h.texto('El contenedor/unidad se encuentra libre de:', M, y, 9, { bold: true });
  const plagas: [string, string][] = [['libre_larvas', 'Larvas, gusanos, hormigas, abejas, etc.'], ['libre_maleza', 'Maleza, escombro'],
    ['libre_aranas', 'Arañas y telarañas'], ['libre_tarimas', 'Tarimas sin fumigar']];
  let yy = y + 14;
  for (const [k, t] of plagas) {
    h.circulo(M, yy, c[k] === true);
    h.texto(`${t}${c[k] === false ? '  — SE ENCONTRÓ' : ''}`, M + 14, yy + 1, 8, { color: c[k] === false ? ROJO : NEGRO });
    yy += 13;
  }
  h.texto('Acción requerida:', M + W / 2 + 6, y, 9, { bold: true });
  const acciones = (c.accion_requerida as string[] | undefined) ?? [];
  x = M + W / 2 + 6;
  for (const [k, t] of [['limpieza', 'Limpieza'], ['lavado', 'Lavado'], ['fumigacion', 'Fumigación']]) {
    h.texto(`( ${acciones.includes(k) ? 'X' : '  '} ) ${t}`, x, y + 15, 9);
    x += 80;
  }
  h.texto('Observaciones:', M + W / 2 + 6, y + 34, 9, { bold: true });
  const obs = [m.observaciones, m.estado === 'conflicto' ? `Conflicto: ${m.motivoConflicto}` : null].filter(Boolean).join(' · ');
  h.parrafo(obs || 'Sin observaciones', M + W / 2 + 6, y + 47, W / 2 - 6, 8);
  y = yy + 10;

  // Certificación y firmas
  y += h.parrafo('Certifico haber llevado a cabo la inspección de seguridad del tractocamión y remolque y en lo que a mi concierne ' +
    'considero que el mismo se encuentra libre de mercancías no documentadas, ya que no fueron encontradas evidencias de ' +
    'modificaciones en sus estructuras, ni señales de reparaciones dudosas, ni se detectaron señales de apertura del ' +
    'remolque y sus sellos se encuentran cerrados en buen estado y corresponden a los indicados en la documentación correspondiente.',
  M, y, W, 6.5) + 8;

  const g = await firmaImg(doc, m.firmas, 'guardia');
  const o = await firmaImg(doc, m.firmas, 'operador');
  for (const [et, fi] of [['Nombre del guardia de seguridad:', g], ['Nombre del operador:', o]] as const) {
    h.campo(et, fi.nombre, M, y + 18, 330, 9);
    h.texto('Firma:', M + 345, y + 18, 9);
    if (fi.img) h.imagen(fi.img, M + 375, y - 2, 170, 32);
    h.linea(M + 375, y + 30, M + W, y + 30, 0.4, GRIS);
    y += 40;
  }

  // Sección de gerencia (en blanco, para revisión aleatoria)
  y += 6;
  h.texto('*** Para uso exclusivo de la Gerencia para las inspecciones aleatorias ***', 150, y, 8, { bold: true });
  y += 12;
  h.texto('Certifico que he llevado a cabo una revisión aleatoria y he verificado que todos los puntos fueron revisados por el operador y/o guardia de seguridad.', M, y, 6.5);
  y += 12;
  h.texto('Observaciones:', M, y, 8);
  for (let i = 0; i < 2 && y < 740; i++) { y += 14; h.linea(M, y, M + W, y, 0.4, GRIS); }
  y += 16;
  h.campo('Nombre de quien elabora la revisión aleatoria:', '', M, y, 380);
  h.campo('Firma', '', M + 390, y, 158);

  h.texto(`Generado por STX Control de Patio · Movimiento ${m.id}`, M, 776, 6, { color: GRIS });
  return await doc.save();
}

// -----------------------------------------------------------------------------
// PDF 2: Intercambio (izquierda = entrada, derecha = salida)
// -----------------------------------------------------------------------------
const ACCESORIOS: [string, string][] = [
  ['luces_laterales', 'Luces laterales ámbar / direccionales'], ['luces_frente', 'Luces del frente (cuartos ámbar)'],
  ['luces_traseras', 'Luces traseras (cuartos rojos)'], ['luces_reflejantes', 'Luces reflejantes'],
  ['luces_alto', 'Luces de alto traseras y señales'], ['luz_placas', 'Luz de placas'], ['gomas', 'Gomas (2)'],
  ['manitas', 'Manitas (2)'], ['coples', 'Coples / niples (2)'], ['bolsa_aire', 'Bolsa de aire'],
  ['loderas', 'Loderas / soqueteras (2)'], ['manivela', 'Manivela'], ['placa', 'Placa'],
];
const ZONAS: [string, string][] = [['lado_izquierdo', 'Lado izquierdo'], ['lado_derecho', 'Lado derecho'], ['frente', 'Frente'],
  ['techo', 'Techo'], ['piso', 'Piso'], ['atras', 'Atrás / puertas']];

export async function pdfIntercambio(it: DatosIntercambio): Promise<Uint8Array> {
  const { doc, hoja: h, logo } = await nuevoPdf();
  const M = 22;
  const COL = (612 - 2 * M - 12) / 2;

  h.imagen(logo, M, 16, 150, 60);
  h.texto('Capulín 220,101, Col. Enrique Cárdenas González,', 200, 18, 8.5);
  h.texto('C.P. 88295, Nuevo Laredo, Tamps., Tel. 867-230-8412', 200, 29, 8.5);
  h.texto('"STX: Cargando confianza, entregando resultados".', 215, 46, 11, { bold: true });
  h.texto('INTERCAMBIO', 200, 62, 9, { bold: true, color: GRIS });
  h.texto(`No. ${String(it.folio).padStart(6, '0')}`, 470, 22, 15, { color: ROJO });
  h.linea(M, 82, 612 - M, 82, 2);
  h.linea(306, 86, 306, 780, 1.2);

  const lado = async (x0: number, lado: 'entrada' | 'salida') => {
    const info = lado === 'entrada' ? it.entrada : it.salida;
    let y = 90;
    if (!info) {
      h.texto(lado === 'entrada' ? 'ENTRADA' : 'SALIDA', x0, y, 10, { bold: true });
      h.parrafo(lado === 'salida'
        ? 'Pendiente: la caja sigue dentro de STX. Este lado se llena cuando salga.'
        : 'Sin registro de entrada (la caja entró antes de usar el sistema).', x0, y + 20, COL, 9, GRIS);
      return;
    }
    const { mov: m, datos: d } = info;
    const ctpat = (m.ctpat ?? {}) as Json;
    h.texto(lado === 'entrada' ? 'ENTRADA' : 'SALIDA', x0 + COL - 50, y - 2, 9, { bold: true, color: AZUL });
    const L = 13;
    if (lado === 'entrada') {
      h.campo('No. de Semiremolque:', m.caja, x0, y, COL); y += L;
      h.campo('No. de Serie:', d.serie, x0, y, COL); y += L;
      h.campo('Marca:', d.marca, x0, y, COL * 0.36); h.campo('Modelo:', d.modelo, x0 + COL * 0.37, y, COL * 0.3);
      h.campo('Placa:', d.placa, x0 + COL * 0.68, y, COL * 0.32); y += L;
      h.campo('No. de Chasis:', d.chasis, x0, y, COL); y += L;
      h.campo('Operador:', m.operador ?? m.firmas.find((f) => f.firmante === 'operador')?.nombre, x0, y, COL); y += L;
      h.campo('Cía. de Cruce:', d.cia_cruce, x0, y, COL * 0.6); h.campo('No. de Tractor:', m.tracto, x0 + COL * 0.61, y, COL * 0.39); y += L;
      h.campo('Fecha:', fmtFecha(m.fecha), x0, y, COL * 0.6); h.campo('Hora:', fmtHora(m.fecha), x0 + COL * 0.61, y, COL * 0.39); y += L;
      h.campo('Agente Aduanal Americano:', d.agente_aduanal, x0, y, COL); y += L;
    } else {
      h.campo('Cía:', m.empresa, x0, y, COL); y += L;
      h.campo('Placa:', ctpat.placas, x0, y, COL * 0.5); h.campo('No. de Tractor:', m.tracto, x0 + COL * 0.51, y, COL * 0.49); y += L;
      h.campo('Operador:', m.operador ?? m.firmas.find((f) => f.firmante === 'operador')?.nombre, x0, y, COL); y += L;
      h.campo('Daños a:', d.danos_a, x0, y, COL); y += L;
      h.campo('Fecha:', fmtFecha(m.fecha), x0, y, COL * 0.6); h.campo('Hora:', fmtHora(m.fecha), x0 + COL * 0.61, y, COL * 0.39); y += L;
      h.campo('Agente Aduanal Americano:', d.agente_aduanal, x0, y, COL); y += L;
      h.campo('Proveedor (Cliente):', m.cliente, x0, y, COL); y += L;
      h.campo('Dirección:', d.direccion, x0, y, COL * 0.65); h.campo('Tel.', d.telefono, x0 + COL * 0.66, y, COL * 0.34); y += L;
    }

    // Llantas
    y += 4;
    const cols = [['Posición', 34], ['Marca', 66], ['Desgaste', 46], ['PSI', 30], ['O / R', 32], ['Nota', COL - 208]] as const;
    let cx = x0;
    h.caja(x0, y, COL, 12, { relleno: rgb(0.9, 0.9, 0.9) });
    for (const [t, w] of cols) { h.texto(t, cx + 2, y + 2.5, 7, { bold: true }); cx += w; }
    y += 12;
    const llantas = (d.llantas as Json[] | undefined) ?? [];
    for (const pos of [1, 2, 5, 6, 3, 4, 7, 8]) {
      const l = llantas.find((x) => Number(x.posicion) === pos);
      h.caja(x0, y, COL, 11, { relleno: l ? rgb(1, 0.93, 0.85) : undefined });
      const vals = l ? [pos, l.marca, l.desgaste, l.psi, l.tipo, l.nota] : [pos, 'OK', '', '', '', ''];
      cx = x0;
      vals.forEach((v, i) => { h.texto(v, cx + 2, y + 2, 7, { max: cols[i][1] - 3, color: l && i > 0 ? ROJO : NEGRO }); cx += cols[i][1]; });
      y += 11;
    }
    h.texto('1, 2, 5, 6 izquierdo · 3, 4, 7, 8 derecho', x0, y + 2, 6, { color: GRIS });
    y += 14;

    // Daños por zona (esquema)
    const danos = (d.danos as Json[] | undefined) ?? [];
    h.texto('Daños (zonas marcadas en naranja):', x0, y, 8, { bold: true });
    y += 12;
    const bw = (COL - 10) / 3;
    ZONAS.forEach(([k, t], i) => {
      const dx = x0 + (i % 3) * (bw + 5);
      const dy = y + Math.floor(i / 3) * 20;
      const marcado = danos.some((z) => z.zona === k);
      h.caja(dx, dy, bw, 16, { relleno: marcado ? NARANJA : undefined });
      h.texto(t, dx + 4, dy + 4.5, 7.5, { bold: marcado });
    });
    y += 44;
    for (const z of danos) {
      const nombre = ZONAS.find(([k]) => k === z.zona)?.[1] ?? z.zona;
      y += h.parrafo(`• ${nombre}: ${z.descripcion}`, x0, y, COL, 7, ROJO);
    }
    if (danos.length === 0) { h.texto('Sin daños', x0, y, 7, { color: GRIS }); y += 10; }

    // Sellos
    y += 4;
    const sellos = m.sellos;
    h.campo('No. de Sellos:', sellos.length || '0', x0, y, COL * 0.35);
    h.campo('No.', sellos.map((s) => (s.condicion === 'sin_sello' ? 'Sin sello' : `${s.numero} (${condicionSello[s.condicion]})`)).join(', '), x0 + COL * 0.36, y, COL * 0.64);
    y += 16;

    // Accesorios
    const acc = (d.accesorios as Record<string, string> | undefined) ?? {};
    ACCESORIOS.forEach(([k, t], i) => {
      const est = acc[k] ?? 'ok';
      const dx = x0 + (i % 2) * (COL / 2);
      const dy = y + Math.floor(i / 2) * 11;
      h.texto(t, dx, dy, 7, { max: COL / 2 - 40 });
      h.texto(est === 'ok' ? 'OK' : est === 'falta' ? 'FALTA' : 'DAÑADO', dx + COL / 2 - 38, dy, 7, { bold: true, color: est === 'ok' ? NEGRO : ROJO });
    });
    y += Math.ceil(ACCESORIOS.length / 2) * 11 + 4;

    h.texto('Observaciones:', x0, y, 8);
    y += 10;
    y += h.parrafo(d.observaciones || '—', x0, y, COL, 7.5) + 4;

    // Inspector y operador
    const g = await firmaImg(doc, m.firmas, 'guardia');
    const o = await firmaImg(doc, m.firmas, 'operador');
    h.texto('Inspector', x0, y, 8, { bold: true }); y += 11;
    h.campo('Revisó:', g.nombre, x0, y, COL * 0.62); h.campo('Fecha:', fmtFecha(m.fecha), x0 + COL * 0.63, y, COL * 0.37); y += 12;
    h.campo('Operador:', o.nombre, x0, y, COL * 0.62); h.campo('Fecha:', fmtFecha(m.fecha), x0 + COL * 0.63, y, COL * 0.37); y += 13;
    y += h.parrafo('NOTA 1: Por este medio certifico que con esta fecha inspeccioné cuidadosamente al equipo arriba señalado y que este es un reporte fiel y correcto de dicha inspección.', x0, y, COL, 6);
    y += h.parrafo('NOTA 2: Por este medio declaro haber estado presente durante la inspección del equipo aquí mencionado y avalo que las condiciones del mismo señaladas en este reporte son correctas y verdaderas.', x0, y, COL, 6);
    const yf = Math.min(y + 2, 740);
    if (o.img) h.imagen(o.img, x0 + 20, yf, COL - 40, 26);
    h.linea(x0, yf + 28, x0 + COL, yf + 28);
    h.texto('Firma del Operador', x0, yf + 31, 7.5);
  };

  await lado(M, 'entrada');
  await lado(M + COL + 12, 'salida');
  h.texto('Generado por STX Control de Patio', M, 782, 6, { color: GRIS });
  return await doc.save();
}

// -----------------------------------------------------------------------------
// PDF 3: Rondín de instalaciones (STX-FO-014), se hace junto con el conteo
// -----------------------------------------------------------------------------
export interface RondinArea {
  orden: number;
  area: string;
  buen_estado: boolean;
  iluminacion: boolean;
  camara: boolean;
  limpia: boolean;
  comentario: string | null;
  marcado_en: string;
}

export interface DatosRondin {
  realizado_por: string;
  inicio: Date;
  fin: Date;
  areas: RondinArea[];
  notas: string | null;
}

export async function pdfRondin(r: DatosRondin): Promise<Uint8Array> {
  const { doc, hoja: h, logo } = await nuevoPdf();
  const M = 30;
  const W = 612 - 2 * M;

  // Encabezado igual al formato impreso
  const y0 = 28;
  h.caja(M, y0, W, 76);
  h.linea(M + 170, y0, M + 170, y0 + 76);
  h.linea(M + 430, y0, M + 430, y0 + 76);
  h.linea(M + 170, y0 + 38, M + W, y0 + 38);
  h.imagen(logo, M + 6, y0 + 4, 158, 68);
  h.texto('STX FREIGHT INTERNATIONAL SA DE CV', M + 184, y0 + 14, 10, { bold: true });
  h.texto('Rondín instalaciones', M + 248, y0 + 52, 11);
  h.texto('Código:', M + 470, y0 + 8, 8);
  h.texto('STX-FO-014', M + 460, y0 + 20, 9, { bold: true });
  h.texto('CRITERIO: 2 - OEA', M + 446, y0 + 46, 8);
  h.texto('9 - CTPAT', M + 462, y0 + 58, 8);

  let y = y0 + 92;
  h.campo('Rondín realizado por:', r.realizado_por, M, y, W, 10);
  y += 22;
  h.campo('Fecha:', fmtFecha(r.fin), M, y, 200, 10);
  h.campo('Horario:', `${fmtHora(r.inicio)} a ${fmtHora(r.fin)}`, M + 300, y, 200, 10);

  y += 26;
  h.texto('Instrucciones: se marca con una P si las condiciones están en buen estado y con una O si están en mal estado.', M, y, 8);

  // Tabla
  y += 14;
  const cols = [22, 150, 54, 56, 56, 54, W - 22 - 150 - 54 - 56 - 56 - 54];
  const xs = cols.reduce<number[]>((a, w) => [...a, a[a.length - 1] + w], [M]);
  const altoEnc = 30;
  h.caja(M, y, W, altoEnc, { relleno: rgb(0.93, 0.93, 0.93) });
  for (const x of xs.slice(1, -1)) h.linea(x, y, x, y + altoEnc);
  const enc: [string, string][] = [['', ''], ['Área', ''], ['Buen', 'estado'], ['Buena', 'iluminación'],
    ['Cámara en', 'buen estado'], ['Área', 'limpia'], ['Comentarios', '']];
  enc.forEach(([a, b], i) => {
    const w = cols[i];
    const centra = (t: string) => xs[i] + (w - h.b.widthOfTextAtSize(limpio(t), 8)) / 2;
    if (b) { h.texto(a, centra(a), y + 6, 8, { bold: true }); h.texto(b, centra(b), y + 16, 8, { bold: true }); }
    else h.texto(a, centra(a), y + 11, 8, { bold: true });
  });
  y += altoEnc;

  const fila = 24;
  for (const a of r.areas) {
    h.caja(M, y, W, fila);
    for (const x of xs.slice(1, -1)) h.linea(x, y, x, y + fila);
    h.texto(`${a.orden}.-`, M + 3, y + 8, 8);
    h.texto(a.area, xs[1] + 4, y + 8, 8, { max: cols[1] - 8 });
    [a.buen_estado, a.iluminacion, a.camara, a.limpia].forEach((bien, i) => {
      const x = xs[2 + i] + cols[2 + i] / 2 - 4;
      h.texto(bien ? 'P' : 'O', x, y + 6, 12, { bold: true, color: bien ? AZUL : ROJO });
    });
    if (a.comentario) {
      const hoja = h;
      const t = limpio(a.comentario);
      // Hasta dos renglones
      const palabras = t.split(/\s+/);
      const renglones: string[] = [''];
      for (const p of palabras) {
        const prueba = renglones[renglones.length - 1] ? `${renglones[renglones.length - 1]} ${p}` : p;
        if (hoja.f.widthOfTextAtSize(prueba, 7) > cols[6] - 8 && renglones[renglones.length - 1]) {
          if (renglones.length === 2) { renglones[1] += '…'; break; }
          renglones.push(p);
        } else renglones[renglones.length - 1] = prueba;
      }
      renglones.forEach((l, i) => h.texto(l, xs[6] + 4, y + (renglones.length === 1 ? 8 : 4 + i * 9), 7, { color: ROJO, max: cols[6] - 6 }));
    }
    y += fila;
  }

  const malas = r.areas.filter((a) => !(a.buen_estado && a.iluminacion && a.camara && a.limpia)).length;
  y += 14;
  h.texto(malas ? `${malas} área(s) con observaciones.` : 'Todas las áreas en buen estado.', M, y, 9,
    { bold: true, color: malas ? ROJO : AZUL });
  if (r.notas) {
    y += 16;
    h.texto('Notas del guardia:', M, y, 8, { bold: true });
    h.parrafo(r.notas, M + 82, y, W - 82, 8);
  }
  h.texto(`Registrado en STX Control de Patio por ${r.realizado_por} · ${fmtFecha(r.fin)} ${fmtHora(r.fin)}`, M, 760, 7, { color: GRIS });
  return await doc.save();
}

// -----------------------------------------------------------------------------
// Correo
// -----------------------------------------------------------------------------
export function asunto(m: DatosMovimiento): string {
  const a = anomalias(m);
  const que = m.tipo === 'entrada' ? 'ENTRADA' : 'SALIDA';
  const unidad = m.operacion === 'caja' ? `caja ${m.caja} · ${textoCondicion(m.condicion)}` : `trompo ${m.tracto}`;
  const pendiente = m.motivoRetencion ? ' · PENDIENTE (unidad retenida o en taller)' : '';
  return `[STX Patio] ${que} ${unidad} · ${a.length ? `CON ${a.length} ANOMALÍA(S)` : 'Sin anomalías'}${pendiente}`;
}

const esc = (t: unknown) => String(t ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]!));

export function cuerpoHtml(m: DatosMovimiento, folio: number | null): string {
  const a = anomalias(m);
  const estado = m.estado === 'pendiente_autorizacion' && m.motivoRetencion
    ? `<b style="color:#b00020">SALIDA PENDIENTE de autorización — ${esc(m.motivoRetencion)}</b>`
    : m.estado === 'pendiente_autorizacion'
    ? '<b style="color:#c25e00">RETENIDA — pendiente de autorización</b>'
    : m.estado === 'conflicto'
      ? `<b style="color:#b00020">En conflicto:</b> ${esc(m.motivoConflicto)}`
      : 'Confirmado';
  const fila = (k: string, v: string) =>
    `<tr><td style="padding:6px 10px;color:#555;border-bottom:1px solid #eee;white-space:nowrap">${k}</td>` +
    `<td style="padding:6px 10px;border-bottom:1px solid #eee"><b>${v}</b></td></tr>`;
  return `<div style="font-family:Arial,sans-serif;max-width:620px">
  <h2 style="color:#1b3550;margin:0 0 4px">${m.tipo === 'entrada' ? 'Entrada' : 'Salida'} de ${m.operacion === 'caja' ? `caja ${esc(m.caja)}` : `trompo ${esc(m.tracto)}`}</h2>
  <div style="color:#555;margin-bottom:14px">${fmtFecha(m.fecha)} ${fmtHora(m.fecha)} · STX Control de Patio</div>
  <table style="border-collapse:collapse;width:100%;font-size:14px">
    ${m.operacion === 'caja' ? fila('Caja', esc(m.caja)) : fila('Operación', 'Trompo (tractocamión sin caja)')}
    ${fila('Tractocamión', esc(m.tracto ?? '—'))}
    ${m.operacion === 'caja' ? fila('Condición', textoCondicion(m.condicion)) : ''}
    ${fila('Cliente', esc(m.cliente ?? '—'))}
    ${fila('Empresa transportista', esc(m.empresa ?? '—'))}
    ${fila('Operador', esc(m.operador ?? m.firmas.find((f) => f.firmante === 'operador')?.nombre ?? '—'))}
    ${m.operacion === 'caja' ? fila('Sello(s)', m.sellos.length ? m.sellos.map((s) => esc(textoSello(s))).join('<br>') : 'Sin sello registrado') : ''}
    ${fila('Inspección y sellos', a.length ? `<span style="color:#b00020">${a.map(esc).join('<br>')}</span>` : '<span style="color:#1a7f37">Sin anomalías</span>')}
    ${fila('Estado', estado)}
    ${folio ? fila('Intercambio', `Folio ${folio}`) : ''}
    ${fila('Registró', esc(m.registro ?? '—'))}
    ${m.observaciones ? fila('Observaciones', esc(m.observaciones)) : ''}
  </table>
  <p style="color:#777;font-size:12px;margin-top:16px">${folio ? 'Se adjuntan el Check List CTPAT y el Intercambio en PDF.' : 'Se adjunta el Check List CTPAT en PDF.'}</p>
</div>`;
}

// Correo de decisión (anomalía autorizada o rechazada)
export interface Decision {
  decision: 'autorizado' | 'rechazado';
  quien: string;
  motivo: string;
  fecha: Date;
}

export function asuntoDecision(m: DatosMovimiento, d: Decision): string {
  const que = d.decision === 'autorizado' ? 'AUTORIZADA' : 'RECHAZADA';
  const mov = m.tipo === 'entrada' ? 'entrada' : 'salida';
  const unidad = m.operacion === 'caja' ? `caja ${m.caja}` : `trompo ${m.tracto}`;
  return `[STX Patio] ${que} ${mov} de ${unidad} con anomalía`;
}

export function cuerpoDecision(m: DatosMovimiento, d: Decision): string {
  const ok = d.decision === 'autorizado';
  const color = ok ? '#1a7f37' : '#b00020';
  const efecto = ok
    ? (m.tipo === 'entrada' ? 'La unidad quedó registrada dentro de STX.' : 'La unidad quedó liberada para salir.')
    : (m.tipo === 'entrada' ? 'La unidad NO entra a STX.' : 'La unidad NO sale y permanece en patio.');
  const fila = (k: string, v: string) =>
    `<tr><td style="padding:6px 10px;color:#555;border-bottom:1px solid #eee;white-space:nowrap">${k}</td>` +
    `<td style="padding:6px 10px;border-bottom:1px solid #eee"><b>${v}</b></td></tr>`;
  return `<div style="font-family:Arial,sans-serif;max-width:620px">
  <h2 style="color:${color};margin:0 0 4px">${ok ? 'Anomalía autorizada' : 'Movimiento rechazado'}</h2>
  <div style="color:#555;margin-bottom:14px">${fmtFecha(d.fecha)} ${fmtHora(d.fecha)} · STX Control de Patio</div>
  <p style="font-size:15px"><b>${esc(efecto)}</b></p>
  <table style="border-collapse:collapse;width:100%;font-size:14px">
    ${fila('Movimiento', `${m.tipo === 'entrada' ? 'Entrada' : 'Salida'} del ${fmtFecha(m.fecha)} ${fmtHora(m.fecha)}`)}
    ${m.operacion === 'caja' ? fila('Caja', esc(m.caja)) : fila('Operación', 'Trompo')}
    ${fila('Tractocamión', esc(m.tracto ?? '—'))}
    ${fila('Empresa transportista', esc(m.empresa ?? '—'))}
    ${fila('Anomalías', `<span style="color:#b00020">${anomalias(m).map(esc).join('<br>') || '—'}</span>`)}
    ${fila('Decisión', `<span style="color:${color}">${ok ? 'AUTORIZADA' : 'RECHAZADA'}</span>`)}
    ${fila('Decidió', esc(d.quien))}
    ${fila('Motivo', esc(d.motivo))}
    ${fila('Registró el guardia', esc(m.registro ?? '—'))}
  </table>
</div>`;
}

// -----------------------------------------------------------------------------
// Correo de inventario del patio (programado por el admin)
// -----------------------------------------------------------------------------
export interface UnidadInventario {
  tipo: 'caja' | 'tractocamion';
  numero: string;
  ubicacion: string;
  condicion: string | null;
  situacion: string;
  cliente: string | null;
  empresa: string | null;
  fecha_ingreso: string | null;
  anomalias_entrada?: number;
  detalle_anomalias_entrada?: string | null;
  danos_entrada?: string | null;
  posicion?: string | null;
}

/** Fallas con las que entró la unidad (inspección e intercambio). */
const fallas = (u: UnidadInventario) =>
  [u.anomalias_entrada ? `Inspección: ${u.detalle_anomalias_entrada ?? u.anomalias_entrada}` : '',
   u.danos_entrada ? `Intercambio: ${u.danos_entrada}` : ''].filter(Boolean).join(' · ');

export interface Inventario {
  fecha: Date;
  unidades: UnidadInventario[];
  personas: { tipo: string; nombre: string; empresa: string | null; hora_entrada: string }[];
  diasAlerta: number;
}

const dias = (u: UnidadInventario, ahora: Date) =>
  u.fecha_ingreso ? Math.floor((ahora.getTime() - new Date(u.fecha_ingreso).getTime()) / 86400000) : null;
const textoSituacion = (s: string) => (s === 'retenida' ? 'Retenida' : s === 'en_operacion' ? 'En operación' : 'Disponible');

function ordenarPorDias(lista: UnidadInventario[], ahora: Date) {
  return [...lista].sort((a, b) => (dias(b, ahora) ?? -1) - (dias(a, ahora) ?? -1));
}

export function asuntoInventario(inv: Inventario): string {
  const cajas = inv.unidades.filter((u) => u.tipo === 'caja').length;
  const tractos = inv.unidades.length - cajas;
  const pl = (n: number, uno: string, varios: string) => `${n} ${n === 1 ? uno : varios}`;
  return `[STX Patio] Inventario ${fmtFecha(inv.fecha)} ${fmtHora(inv.fecha)} · ${pl(cajas, 'caja', 'cajas')} · ${pl(tractos, 'tracto', 'tractos')}`;
}

export function cuerpoInventario(inv: Inventario): string {
  const ahora = inv.fecha;
  const cajas = ordenarPorDias(inv.unidades.filter((u) => u.tipo === 'caja'), ahora);
  const tractos = ordenarPorDias(inv.unidades.filter((u) => u.tipo === 'tractocamion'), ahora);
  const n = (f: (u: UnidadInventario) => boolean) => inv.unidades.filter(f).length;
  const resumen: [string, number, string][] = [
    ['Cajas cargadas', n((u) => u.tipo === 'caja' && u.condicion === 'cargada'), '#0277bd'],
    ['Cajas vacías', n((u) => u.tipo === 'caja' && u.condicion === 'vacia'), '#607d8b'],
    ['Tractos', tractos.length, '#00897b'],
    ['En taller', n((u) => u.ubicacion === 'taller'), '#8e24aa'],
    ['Retenidas', n((u) => u.situacion === 'retenida'), '#d0312d'],
    ['Entraron con fallas', n((u) => !!fallas(u)), '#ef6c00'],
    [`Más de ${inv.diasAlerta} días`, n((u) => (dias(u, ahora) ?? 0) >= inv.diasAlerta), '#c62828'],
  ];
  const celda = 'padding:5px 8px;border-bottom:1px solid #eee;font-size:13px';
  const tabla = (lista: UnidadInventario[], conCarga: boolean) => lista.length === 0
    ? '<p style="color:#777">Ninguna</p>'
    : `<table style="border-collapse:collapse;width:100%">
        <tr style="background:#1b3550;color:#fff;text-align:left">
          <th style="${celda}">Número</th>${conCarga ? `<th style="${celda}">Condición</th><th style="${celda}">Cliente</th>` : ''}
          <th style="${celda}">Empresa</th><th style="${celda}">Ubicación</th><th style="${celda}">Situación</th>
          <th style="${celda}">Entró</th><th style="${celda}">Días</th><th style="${celda}">Fallas al entrar</th></tr>
        ${lista.map((u) => {
          const d = dias(u, ahora);
          const alerta = (d ?? 0) >= inv.diasAlerta || u.situacion === 'retenida' || !!fallas(u);
          return `<tr style="${alerta ? 'background:#fff3e0' : ''}">
            <td style="${celda}"><b>${esc(u.numero)}</b></td>
            ${conCarga ? `<td style="${celda}">${textoCondicion(u.condicion)}</td><td style="${celda}">${esc(u.cliente ?? '—')}</td>` : ''}
            <td style="${celda}">${esc(u.empresa ?? '—')}</td>
            <td style="${celda}">${u.ubicacion === 'taller' ? 'Taller' : `Patio${u.posicion ? ` · <b>${esc(u.posicion)}</b>` : ''}`}</td>
            <td style="${celda}${u.situacion === 'retenida' ? ';color:#b00020;font-weight:bold' : ''}">${textoSituacion(u.situacion)}</td>
            <td style="${celda}">${u.fecha_ingreso ? `${fmtFecha(new Date(u.fecha_ingreso))} ${fmtHora(new Date(u.fecha_ingreso))}` : '—'}</td>
            <td style="${celda}${(d ?? 0) >= inv.diasAlerta ? ';color:#c62828;font-weight:bold' : ''}">${d ?? '—'}</td>
            <td style="${celda};color:#c25e00;font-size:12px">${fallas(u) ? `⚠ ${esc(fallas(u))}` : ''}</td>
          </tr>`;
        }).join('')}
      </table>`;
  const personas = { empleado: 0, visitante: 0, vehiculo_particular: 0 } as Record<string, number>;
  for (const p of inv.personas) personas[p.tipo] = (personas[p.tipo] ?? 0) + 1;

  return `<div style="font-family:Arial,sans-serif;max-width:900px">
  <h2 style="color:#1b3550;margin:0 0 4px">Inventario del patio</h2>
  <div style="color:#555;margin-bottom:14px">${fmtFecha(ahora)} ${fmtHora(ahora)} · STX Control de Patio</div>
  <table style="border-collapse:separate;border-spacing:6px"><tr>
    ${resumen.map(([t, v, c]) => `<td style="border:1px solid ${c}55;border-radius:8px;padding:8px 12px;min-width:90px">
      <div style="font-size:22px;font-weight:bold;color:${c}">${v}</div><div style="font-size:12px;color:#555">${t}</div></td>`).join('')}
  </tr></table>
  <h3 style="color:#1b3550;margin:18px 0 6px">Cajas (${cajas.length})</h3>${tabla(cajas, true)}
  <h3 style="color:#1b3550;margin:18px 0 6px">Tractocamiones (${tractos.length})</h3>${tabla(tractos, false)}
  <p style="margin-top:16px;font-size:13px">Personas dentro: <b>${personas.empleado}</b> empleados ·
     <b>${personas.visitante}</b> visitantes · <b>${personas.vehiculo_particular}</b> vehículos particulares.</p>
  <p style="color:#777;font-size:12px">Resaltadas: retenidas, con fallas al entrar o con ${inv.diasAlerta} días o más en patio. Se adjunta el inventario en Excel.</p>
</div>`;
}

export function excelInventario(inv: Inventario): Uint8Array {
  const ahora = inv.fecha;
  const fila = (u: UnidadInventario) => [
    u.numero, u.tipo === 'caja' ? 'Caja' : 'Tractocamión', u.tipo === 'caja' ? textoCondicion(u.condicion) : '',
    u.cliente ?? '', u.empresa ?? '', u.ubicacion === 'taller' ? 'Taller' : 'Patio', u.posicion ?? '', textoSituacion(u.situacion),
    u.fecha_ingreso ? `${fmtFecha(new Date(u.fecha_ingreso))} ${fmtHora(new Date(u.fecha_ingreso))}` : '',
    dias(u, ahora) ?? '',
    fallas(u),
  ];
  const libro = XLSX.utils.book_new();
  const unidades = XLSX.utils.aoa_to_sheet([
    ['Número', 'Tipo', 'Condición', 'Cliente', 'Empresa', 'Ubicación', 'Fila/cajón', 'Situación', 'Entró', 'Días en patio', 'Fallas al entrar'],
    ...ordenarPorDias(inv.unidades, ahora).map(fila),
  ]);
  unidades['!cols'] = [16, 13, 11, 28, 26, 10, 11, 12, 17, 12, 60].map((w) => ({ wch: w }));
  XLSX.utils.book_append_sheet(libro, unidades, 'Patio');
  const tipos: Record<string, string> = { empleado: 'Empleado', visitante: 'Visitante', vehiculo_particular: 'Vehículo particular' };
  const personas = XLSX.utils.aoa_to_sheet([
    ['Tipo', 'Nombre', 'Empresa / depto.', 'Entró'],
    ...inv.personas.map((p) => [tipos[p.tipo] ?? p.tipo, p.nombre, p.empresa ?? '',
      `${fmtFecha(new Date(p.hora_entrada))} ${fmtHora(new Date(p.hora_entrada))}`]),
  ]);
  personas['!cols'] = [20, 30, 26, 17].map((w) => ({ wch: w }));
  XLSX.utils.book_append_sheet(libro, personas, 'Personas dentro');
  return new Uint8Array(XLSX.write(libro, { type: 'array', bookType: 'xlsx' }) as ArrayBuffer);
}

async function cargarInventario(db: SupabaseClient): Promise<Inventario> {
  const [u, p, c] = await Promise.all([
    db.from('v_unidades').select('tipo, numero, ubicacion, condicion, situacion, cliente, empresa, fecha_ingreso, anomalias_entrada, detalle_anomalias_entrada, danos_entrada, posicion')
      .neq('ubicacion', 'fuera'),
    db.from('v_personas_dentro').select('tipo, nombre, empresa, hora_entrada'),
    db.from('configuracion').select('valor').eq('clave', 'dias_alerta_patio').maybeSingle(),
  ]);
  for (const r of [u, p, c]) if (r.error) throw new Error(r.error.message);
  return {
    fecha: new Date(),
    unidades: (u.data ?? []) as UnidadInventario[],
    personas: p.data ?? [],
    diasAlerta: Number(c.data?.valor ?? 7),
  };
}

// -----------------------------------------------------------------------------
// Avisos: recordatorio de pendientes y resultado del conteo físico
// -----------------------------------------------------------------------------
export interface PendienteAviso {
  caja: string | null;
  tractocamion: string | null;
  tipo_movimiento: string;
  estado: string;
  motivo_conflicto: string | null;
  motivo_retencion: string | null;
  tiene_anomalia: boolean;
  anomalia_sello?: string | null;
  fecha_local: string;
  registrado_por: string | null;
}

const minutosDesde = (iso: string) => Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 60000));
const espera = (min: number) => (min < 60 ? `${min} min` : `${Math.floor(min / 60)} h ${min % 60} min`);

export function correoRecordatorio(lista: PendienteAviso[]): { asunto: string; html: string } {
  const celda = 'padding:6px 8px;border-bottom:1px solid #eee;font-size:13px';
  const motivo = (p: PendienteAviso) =>
    p.estado === 'conflicto' ? `Conflicto: ${p.motivo_conflicto ?? ''}`
      : [p.motivo_retencion ? `Salida de unidad ${p.motivo_retencion}` : '', p.anomalia_sello ? `Sello: ${p.anomalia_sello}` : '', p.tiene_anomalia ? 'Anomalía en inspección' : '']
          .filter(Boolean).join(' · ');
  return {
    asunto: `[STX Patio] ⏰ ${lista.length} pendiente(s) sin autorizar`,
    html: `<div style="font-family:Arial,sans-serif;max-width:760px">
  <h2 style="color:#c25e00;margin:0 0 4px">Pendientes sin decisión</h2>
  <p>Estas unidades están <b>esperando</b> que un despachador autorizado o el administrador las autorice o rechace
     en la sección <b>Pendientes</b> de la app. Mientras tanto, <b>no se deben liberar</b>.</p>
  <table style="border-collapse:collapse;width:100%">
    <tr style="background:#1b3550;color:#fff;text-align:left">
      <th style="${celda}">Unidad</th><th style="${celda}">Movimiento</th><th style="${celda}">Motivo</th>
      <th style="${celda}">Esperando</th><th style="${celda}">Registró</th></tr>
    ${lista.map((p) => `<tr>
      <td style="${celda}"><b>${esc([p.caja, p.tractocamion].filter(Boolean).join(' / '))}</b></td>
      <td style="${celda}">${p.tipo_movimiento === 'entrada' ? 'Entrada' : 'Salida'}</td>
      <td style="${celda};color:#b00020">${esc(motivo(p))}</td>
      <td style="${celda}"><b>${espera(minutosDesde(p.fecha_local))}</b></td>
      <td style="${celda}">${esc(p.registrado_por ?? '—')}</td></tr>`).join('')}
  </table>
</div>`,
  };
}

export interface ResultadoConteo {
  iniciado_por: string | null;
  cerrado_por: string | null;
  iniciado_en: string;
  cerrado_en: string;
  notas: string | null;
  en_sistema: number;
  encontradas: number;
  no_encontradas: string[];
  sin_registro: string[];
  rondin?: RondinArea[];
}

const fallasRondin = (r?: RondinArea[]) =>
  (r ?? []).filter((a) => !(a.buen_estado && a.iluminacion && a.camara && a.limpia)).length;

export function correoConteo(c: ResultadoConteo): { asunto: string; html: string } {
  const dif = c.no_encontradas.length + c.sin_registro.length;
  const lista = (titulo: string, color: string, nums: string[], explica: string) => nums.length === 0 ? '' : `
    <h3 style="color:${color};margin:16px 0 4px">${titulo} (${nums.length})</h3>
    <p style="margin:0 0 6px;color:#555;font-size:13px">${explica}</p>
    <p style="font-size:15px"><b>${nums.map(esc).join(' · ')}</b></p>`;
  return {
    asunto: (dif === 0
      ? `[STX Patio] Conteo de patio sin diferencias ✓ (${c.encontradas} unidades)`
      : `[STX Patio] ⚠ Conteo de patio: ${dif} diferencia(s)`)
      + (fallasRondin(c.rondin) ? ` · Rondín: ${fallasRondin(c.rondin)} área(s) con observaciones` : ''),
    html: `<div style="font-family:Arial,sans-serif;max-width:700px">
  <h2 style="color:${dif ? '#b00020' : '#1a7f37'};margin:0 0 4px">Conteo físico del patio ${dif ? 'con diferencias' : 'sin diferencias'}</h2>
  <div style="color:#555;margin-bottom:12px">${fmtFecha(new Date(c.cerrado_en))} ${fmtHora(new Date(c.cerrado_en))} ·
    hecho por ${esc(c.cerrado_por ?? c.iniciado_por ?? '—')} (inició ${fmtHora(new Date(c.iniciado_en))})</div>
  <p>En el sistema había <b>${c.en_sistema}</b> unidades; se encontraron <b>${c.encontradas}</b>.</p>
  ${lista('En el sistema pero NO se encontraron', '#b00020', c.no_encontradas,
          'Posible salida sin registrar o unidad mal ubicada. Revisar con cámaras y registros.')}
  ${lista('Encontradas SIN registro de entrada', '#c25e00', c.sin_registro,
          'Posible entrada sin registrar. Registrar su entrada o aclarar.')}
  ${htmlRondin(c.rondin ?? [])}
  ${c.notas ? `<p><b>Notas del guardia:</b> ${esc(c.notas)}</p>` : ''}
</div>`,
  };
}

function htmlRondin(areas: RondinArea[]): string {
  if (!areas.length) return '';
  const malas = areas.filter((a) => !(a.buen_estado && a.iluminacion && a.camara && a.limpia));
  const celda = 'padding:4px 6px;border:1px solid #ddd;font-size:12px;text-align:center';
  const pm = (b: boolean) => (b ? '<span style="color:#1a7f37">P</span>' : '<b style="color:#b00020">O</b>');
  return `
  <h3 style="color:${malas.length ? '#b00020' : '#1a7f37'};margin:20px 0 4px">Rondín de instalaciones: ${
    malas.length ? `${malas.length} área(s) con observaciones` : 'todo en buen estado'}</h3>
  <p style="margin:0 0 6px;color:#555;font-size:13px">P = buen estado · O = mal estado. Se adjunta el formato STX-FO-014 en PDF.</p>
  <table style="border-collapse:collapse">
    <tr style="background:#f2f2f2"><th style="${celda};text-align:left">Área</th><th style="${celda}">Buen estado</th>
      <th style="${celda}">Iluminación</th><th style="${celda}">Cámara</th><th style="${celda}">Limpia</th>
      <th style="${celda};text-align:left">Comentarios</th></tr>
    ${areas.map((a) => `<tr><td style="${celda};text-align:left">${a.orden}. ${esc(a.area)}</td>
      <td style="${celda}">${pm(a.buen_estado)}</td><td style="${celda}">${pm(a.iluminacion)}</td>
      <td style="${celda}">${pm(a.camara)}</td><td style="${celda}">${pm(a.limpia)}</td>
      <td style="${celda};text-align:left;color:#b00020">${esc(a.comentario ?? '')}</td></tr>`).join('')}
  </table>`;
}

export interface IncidenciaAviso {
  tipo: string;
  numero: string | null;
  linea: string | null;
  tipo_unidad: string | null;
  descripcion: string;
  origen: string | null;
  fecha: string;
  reportado_por: string | null;
  fotos?: number;
}

const tiposIncidencia: Record<string, string> = {
  unidad_sin_registro: 'Unidad sin registro en el sistema',
  falla_mecanica: 'Falla mecánica',
  dano: 'Daño',
  otro: 'Otro',
};

export function correoIncidencia(i: IncidenciaAviso): { asunto: string; html: string } {
  const unidad = i.numero ? `${i.tipo_unidad === 'tractocamion' ? 'Tracto' : 'Caja'} ${i.numero}${i.linea ? ` (${i.linea})` : ''}` : '';
  return {
    asunto: `[STX Patio] 🚨 Incidencia: ${tiposIncidencia[i.tipo] ?? i.tipo}${unidad ? ` · ${unidad}` : ''}`,
    html: `<div style="font-family:Arial,sans-serif;max-width:620px">
  <h2 style="color:#b00020;margin:0 0 4px">Incidencia reportada por la caseta</h2>
  <div style="color:#555;margin-bottom:12px">${fmtFecha(new Date(i.fecha))} ${fmtHora(new Date(i.fecha))} · ${esc(i.reportado_por ?? '')}</div>
  <p><b>Tipo:</b> ${esc(tiposIncidencia[i.tipo] ?? i.tipo)}</p>
  ${unidad ? `<p><b>Unidad:</b> ${esc(unidad)}</p>` : ''}
  <p style="font-size:15px;padding:10px;background:#fff3e0;border-radius:8px">${esc(i.descripcion)}</p>
  ${i.fotos ? `<p>📷 Se adjuntan <b>${i.fotos}</b> foto(s) de evidencia.</p>` : ''}
  <p style="color:#555;font-size:13px">Atiéndela en la app: <b>Pendientes → Incidencias</b>, escribiendo qué se hizo.</p>
</div>`,
  };
}

export function correoConteoFaltante(horaLimite: string): { asunto: string; html: string } {
  return {
    asunto: `[STX Patio] ⏰ No se ha hecho el conteo de patio de hoy (límite ${horaLimite})`,
    html: `<div style="font-family:Arial,sans-serif;max-width:620px">
  <h2 style="color:#c25e00;margin:0 0 4px">Falta el conteo físico de hoy</h2>
  <p>Ya pasó la hora límite (<b>${esc(horaLimite)}</b>) y la caseta no ha terminado el conteo de patio del día.</p>
  <p>Pide al guardia en turno que lo haga en <b>Conteo de patio</b>.</p>
</div>`,
  };
}

export interface CargaDiesel {
  folio_texto: string; unidad_numero: string; operador: string | null; creado_en: string;
  km: number; km_anterior: number | null; km_recorridos: number | null; galones: number; litros: number;
  rendimiento: number | null; rendimiento_minimo: number; diferencia_galones: number | null;
  totalizador_inicial: number; totalizador_final: number; totalizador_capturado: boolean;
  alertas: string[]; registrado_por: string | null; costo: number | null;
}

const numMx = (n: number | null | undefined, d = 0) =>
  n == null ? '—' : Number(n).toLocaleString('es-MX', { minimumFractionDigits: d, maximumFractionDigits: d });

export function correoDiesel(c: CargaDiesel): { asunto: string; html: string } {
  const bajo = c.rendimiento != null && c.rendimiento < c.rendimiento_minimo;
  const fecha = new Date(c.creado_en);
  const fila = (e: string, v: string, color?: string) =>
    `<tr><td style="padding:4px 12px 4px 0;color:#555">${esc(e)}</td><td style="padding:4px 0;${color ? `color:${color};font-weight:bold` : ''}">${v}</td></tr>`;
  return {
    asunto: `[STX Diésel] ⛽ ${bajo ? `Rendimiento bajo ${numMx(c.rendimiento, 2)} km/L` : 'Revisar carga'} — unidad ${c.unidad_numero} (${c.folio_texto})`,
    html: `<div style="font-family:Arial,sans-serif;max-width:620px">
  <h2 style="color:#c62828;margin:0 0 4px">Carga de diésel por revisar</h2>
  <p style="margin:0 0 12px">${esc(c.folio_texto)} · ${fmtFecha(fecha)} ${fmtHora(fecha)}</p>
  <ul style="color:#c62828;font-weight:bold">${c.alertas.map((a) => `<li>${esc(a)}</li>`).join('')}</ul>
  <table style="border-collapse:collapse;font-size:14px">
    ${fila('Unidad', esc(c.unidad_numero))}
    ${fila('Operador', esc(c.operador ?? '—'))}
    ${fila('Km inicial (relleno anterior)', numMx(c.km_anterior))}
    ${fila('Km final (actual)', numMx(c.km))}
    ${fila('Km recorridos', numMx(c.km_recorridos))}
    ${fila('Galones', numMx(c.galones, 1))}
    ${fila('Litros', numMx(c.litros, 1))}
    ${fila('Rendimiento', c.rendimiento == null ? '—' : `${numMx(c.rendimiento, 2)} km/L (mínimo ${numMx(c.rendimiento_minimo, 1)})`, bajo ? '#c62828' : undefined)}
    ${fila('Totalizador de la bomba', `${numMx(c.totalizador_inicial, 1)} → ${numMx(c.totalizador_final, 1)}${c.totalizador_capturado ? '' : ' (calculado)'}`)}
    ${c.diferencia_galones != null && c.totalizador_capturado ? fila('Diferencia contra la pantalla', `${numMx(c.diferencia_galones, 1)} gal`) : ''}
    ${c.costo != null ? fila('Costo aproximado', `$${numMx(c.costo, 2)}`) : ''}
    ${fila('Registró', esc(c.registrado_por ?? '—'))}
  </table>
  ${bajo ? '<p style="background:#fdecea;border:1px solid #c62828;padding:10px;color:#c62828;font-weight:bold">🔒 La unidad quedó RETENIDA: caseta no puede registrar su salida hasta que taller, la directora o el administrador la liberen (Diésel › Unidades retenidas).</p>' : ''}
  <p style="color:#555;font-size:13px">Revísala en la app: Diésel › Cargas › Por revisar.</p>
</div>`,
  };
}

export interface EntregaTurno {
  creado_en: string;
  entrega: string;
  recibe: string;
  notas: string | null;
  resumen: {
    desde: string; hasta: string; entradas: number; salidas: number;
    cajas_cargadas: number; cajas_vacias: number; tractos: number; en_taller: number; retenidas: number;
    personas_dentro: number; conteo_hoy: boolean; pendientes: string[]; incidencias: string[];
  };
}

export function correoEntregaTurno(t: EntregaTurno, conFirmas: boolean): { asunto: string; html: string } {
  const r = t.resumen;
  const f = new Date(t.creado_en);
  const lista = (xs: string[], vacio: string) => xs.length
    ? `<ul style="margin:4px 0">${xs.map((x) => `<li>${esc(x)}</li>`).join('')}</ul>`
    : `<p style="color:#2e7d32;margin:4px 0">${vacio}</p>`;
  const dato = (t: string, v: unknown, c = '#1b3550') =>
    `<td style="border:1px solid ${c}55;border-radius:8px;padding:8px 12px;min-width:80px">
      <div style="font-size:20px;font-weight:bold;color:${c}">${esc(v)}</div><div style="font-size:12px;color:#555">${t}</div></td>`;
  return {
    asunto: `[STX Patio] Entrega de turno ${fmtFecha(f)} ${fmtHora(f)} · ${t.entrega} → ${t.recibe}`,
    html: `<div style="font-family:Arial,sans-serif;max-width:680px">
  <h2 style="color:#1b3550;margin:0 0 4px">Entrega de turno</h2>
  <div style="color:#555;margin-bottom:12px">${fmtFecha(f)} ${fmtHora(f)} · Turno desde ${fmtFecha(new Date(r.desde))} ${fmtHora(new Date(r.desde))}</div>
  <p><b>Entrega:</b> ${esc(t.entrega)} &nbsp; · &nbsp; <b>Recibe:</b> ${esc(t.recibe)}</p>
  <table style="border-collapse:separate;border-spacing:6px"><tr>
    ${dato('Entradas del turno', r.entradas)}${dato('Salidas del turno', r.salidas)}
    ${dato('Cajas cargadas', r.cajas_cargadas, '#0277bd')}${dato('Cajas vacías', r.cajas_vacias, '#607d8b')}
  </tr><tr>
    ${dato('Tractos', r.tractos, '#00897b')}${dato('En taller', r.en_taller, '#8e24aa')}
    ${dato('Retenidas', r.retenidas, '#d0312d')}${dato('Personas dentro', r.personas_dentro)}
  </tr></table>
  <p style="margin:12px 0 4px"><b>Conteo de patio de hoy:</b> ${r.conteo_hoy ? '<span style="color:#2e7d32">hecho</span>' : '<span style="color:#c25e00">pendiente</span>'}</p>
  <h3 style="color:#1b3550;margin:14px 0 4px">Unidades esperando autorización (${r.pendientes.length})</h3>
  ${lista(r.pendientes, 'Ninguna')}
  <h3 style="color:#1b3550;margin:14px 0 4px">Incidencias sin atender (${r.incidencias.length})</h3>
  ${lista(r.incidencias, 'Ninguna')}
  <h3 style="color:#1b3550;margin:14px 0 4px">Novedades del turno</h3>
  <p style="padding:10px;background:#f5f5f5;border-radius:8px;white-space:pre-wrap">${esc(t.notas ?? 'Sin novedades')}</p>
  ${conFirmas ? `<table style="margin-top:14px"><tr>
    <td style="padding-right:24px;text-align:center"><img src="cid:firma-entrega" style="height:70px"><br><span style="font-size:12px">Entrega: ${esc(t.entrega)}</span></td>
    <td style="text-align:center"><img src="cid:firma-recibe" style="height:70px"><br><span style="font-size:12px">Recibe: ${esc(t.recibe)}</span></td>
  </tr></table>` : ''}
</div>`,
  };
}

export interface Adjunto { filename: string; content: Buffer; cid?: string }

/** Descarga las fotos de un movimiento o incidencia para adjuntarlas al correo. */
async function fotosAdjuntas(db: SupabaseClient, campo: 'movimiento_id' | 'incidencia_id', id: string, prefijo: string): Promise<Adjunto[]> {
  const { data, error } = await db.from('evidencias').select('ruta_storage').eq(campo, id)
    .not('ruta_storage', 'is', null).order('creado_en');
  if (error) throw new Error(error.message);
  const fotos: Adjunto[] = [];
  for (const [i, f] of (data ?? []).entries()) {
    const { data: archivo } = await db.storage.from('evidencias').download(f.ruta_storage as string);
    const ext = String(f.ruta_storage).split('.').pop() ?? 'jpg';
    if (archivo) fotos.push({ filename: `${prefijo}_foto_${i + 1}.${ext}`, content: Buffer.from(await archivo.arrayBuffer()) });
  }
  return fotos;
}

async function procesarAvisos(db: SupabaseClient, enviar: (asunto: string, html: string, adjuntos?: Adjunto[]) => Promise<void>, errores: string[]) {
  const { data: avisos } = await db.from('correos_avisos').select('id, tipo, referencia, intentos')
    .neq('tipo', 'diesel').is('enviado_en', null).lt('intentos', MAX_INTENTOS).order('creado_en').limit(10);
  let enviados = 0;
  for (const a of avisos ?? []) {
    try {
      let correo: { asunto: string; html: string } | null = null;
      let adjuntos: Adjunto[] = [];
      if (a.tipo === 'recordatorio') {
        const ids = (a.referencia?.movimientos ?? []) as string[];
        const { data, error } = await db.from('v_pendientes')
          .select('caja, tractocamion, tipo_movimiento, estado, motivo_conflicto, motivo_retencion, tiene_anomalia, anomalia_sello, fecha_local, registrado_por')
          .in('id', ids).order('fecha_local');
        if (error) throw new Error(error.message);
        if (data?.length) correo = correoRecordatorio(data as PendienteAviso[]); // si ya se resolvieron, no se envía
      } else if (a.tipo === 'incidencia') {
        const { data, error } = await db.from('v_incidencias').select('*').eq('id', a.referencia?.incidencia_id).single();
        if (error) throw new Error(error.message);
        adjuntos = await fotosAdjuntas(db, 'incidencia_id', a.referencia?.incidencia_id, 'Incidencia');
        correo = correoIncidencia({ ...(data as IncidenciaAviso), fotos: adjuntos.length });
      } else if (a.tipo === 'entrega_turno') {
        const id = a.referencia?.entrega_id as string;
        const [v, t] = await Promise.all([
          db.from('v_entregas_turno').select('*').eq('id', id).single(),
          db.from('entregas_turno').select('firma_entrega, firma_recibe').eq('id', id).single(),
        ]);
        if (v.error) throw new Error(v.error.message);
        if (t.error) throw new Error(t.error.message);
        for (const [cid, ruta] of [['firma-entrega', t.data.firma_entrega], ['firma-recibe', t.data.firma_recibe]]) {
          if (!ruta) continue;
          const { data: png } = await db.storage.from('evidencias').download(ruta);
          if (png) adjuntos.push({ filename: `${cid}.png`, content: Buffer.from(await png.arrayBuffer()), cid });
        }
        correo = correoEntregaTurno(v.data as EntregaTurno, adjuntos.length === 2);
      } else if (a.tipo === 'conteo_faltante') {
        correo = correoConteoFaltante(String(a.referencia?.hora_limite ?? ''));
      } else if (a.tipo === 'conteo') {
        const id = a.referencia?.conteo_id as string;
        const [r, it, ro] = await Promise.all([
          db.from('v_conteos').select('*').eq('id', id).single(),
          db.from('conteo_items').select('numero, linea, en_sistema, encontrada').eq('conteo_id', id).order('numero'),
          db.from('conteo_rondin').select('area, buen_estado, iluminacion, camara, limpia, comentario, marcado_en, rondin_areas(orden)')
            .eq('conteo_id', id),
        ]);
        if (r.error) throw new Error(r.error.message);
        if (it.error) throw new Error(it.error.message);
        if (ro.error) throw new Error(ro.error.message);
        const items = it.data ?? [];
        const rondin: RondinArea[] = (ro.data ?? []).map((x: Json) => ({
          ...(x as unknown as RondinArea),
          orden: ((x.rondin_areas as Json | null)?.orden as number) ?? 0,
        })).sort((a, b) => a.orden - b.orden);
        if (rondin.length) {
          const tiempos = rondin.map((x) => new Date(x.marcado_en).getTime());
          const fin = new Date(Math.max(...tiempos));
          adjuntos.push({
            filename: `Rondin_instalaciones_STX-FO-014_${fmtFecha(fin).replaceAll('/', '-')}.pdf`,
            content: Buffer.from(await pdfRondin({
              realizado_por: r.data.cerrado_por ?? r.data.iniciado_por ?? '—',
              inicio: new Date(Math.min(...tiempos)), fin, areas: rondin, notas: r.data.notas,
            })),
          });
        }
        correo = correoConteo({
          ...r.data,
          rondin,
          en_sistema: Number(r.data.en_sistema),
          encontradas: Number(r.data.encontradas),
          no_encontradas: items.filter((x) => x.en_sistema && x.encontrada === false)
            .map((x) => (x.linea ? `${x.numero} (${x.linea})` : x.numero)),
          sin_registro: items.filter((x) => !x.en_sistema).map((x) => (x.linea ? `${x.numero} (${x.linea})` : x.numero)),
        });
      }
      if (correo) await enviar(correo.asunto, correo.html, adjuntos);
      await db.from('correos_avisos').update({ enviado_en: new Date().toISOString(), intentos: a.intentos + 1,
        ultimo_error: correo ? null : 'Ya no había pendientes' }).eq('id', a.id);
      if (correo) enviados++;
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      errores.push(`Aviso ${a.tipo}: ${msg}`);
      await db.from('correos_avisos').update({ intentos: a.intentos + 1, ultimo_error: msg.slice(0, 1000) }).eq('id', a.id);
    }
  }
  return enviados;
}

// -----------------------------------------------------------------------------
// Lectura de datos
// -----------------------------------------------------------------------------
async function cargarMovimiento(db: SupabaseClient, id: string): Promise<DatosMovimiento> {
  const { data: m, error } = await db.from('movimientos').select(`
      id, tipo_movimiento, tipo_operacion, estado, motivo_conflicto, motivo_retencion, fecha_local, condicion_caja, observaciones,
      caja:unidades!movimientos_caja_id_fkey(numero, linea:empresas(nombre)),
      tracto:unidades!movimientos_tractocamion_id_fkey(numero),
      empresa:empresas(nombre), operador:operadores(nombre), cliente:clientes(nombre),
      registro:perfiles!movimientos_registrado_por_fkey(nombre)`).eq('id', id).single();
  if (error) throw new Error(`movimiento ${id}: ${error.message}`);

  const [sellos, insp, ctpat, firmas] = await Promise.all([
    db.from('sellos').select('tipo, numero, condicion').eq('movimiento_id', id),
    db.from('inspecciones').select('elemento, tiene_anomalia, inspeccion_puntos(resultado, observaciones, plantilla_puntos(orden, descripcion))').eq('movimiento_id', id),
    db.from('ctpat_datos').select('*').eq('movimiento_id', id).maybeSingle(),
    db.from('firmas').select('firmante, nombre, ruta_storage').eq('movimiento_id', id),
  ]);
  for (const r of [sellos, insp, ctpat, firmas]) if (r.error) throw new Error(r.error.message);

  const nombre = (x: unknown) => (x as { nombre?: string; numero?: string } | null)?.nombre ?? null;
  const numero = (x: unknown) => (x as { numero?: string } | null)?.numero ?? null;

  // "1001 (PURE)": número de la caja con su línea
  const conLinea = (x: unknown) => {
    const c = x as { numero?: string; linea?: { nombre?: string } | null } | null;
    if (!c?.numero) return null;
    return c.linea?.nombre ? `${c.numero} (${c.linea.nombre})` : c.numero;
  };

  const firmasPng: Firma[] = await Promise.all((firmas.data ?? []).map(async (f) => {
    if (!f.ruta_storage) return { firmante: f.firmante, nombre: f.nombre, png: null }; // imagen ya borrada
    const { data } = await db.storage.from('evidencias').download(f.ruta_storage);
    return { firmante: f.firmante, nombre: f.nombre, png: data ? new Uint8Array(await data.arrayBuffer()) : null };
  }));

  return {
    id: m.id,
    tipo: m.tipo_movimiento,
    operacion: m.tipo_operacion,
    estado: m.estado,
    motivoConflicto: m.motivo_conflicto,
    motivoRetencion: m.motivo_retencion,
    fecha: new Date(m.fecha_local),
    caja: conLinea(m.caja as unknown),
    tracto: numero(m.tracto),
    condicion: m.condicion_caja,
    cliente: nombre(m.cliente),
    empresa: nombre(m.empresa),
    operador: nombre(m.operador),
    registro: nombre(m.registro),
    observaciones: m.observaciones,
    sellos: sellos.data ?? [],
    inspecciones: (insp.data ?? []).map((i: Json) => ({
      elemento: i.elemento as Inspeccion['elemento'],
      tiene_anomalia: i.tiene_anomalia as boolean,
      puntos: ((i.inspeccion_puntos as Json[]) ?? []).map((p) => ({
        orden: (p.plantilla_puntos as Json).orden as number,
        descripcion: (p.plantilla_puntos as Json).descripcion as string,
        resultado: p.resultado as Punto['resultado'],
        observaciones: p.observaciones as string | null,
      })),
    })),
    ctpat: ctpat.data,
    firmas: firmasPng,
  };
}

async function cargarIntercambio(db: SupabaseClient, movId: string): Promise<DatosIntercambio | null> {
  const { data: it, error } = await db.from('intercambios').select('*')
    .or(`entrada_movimiento_id.eq.${movId},salida_movimiento_id.eq.${movId}`).maybeSingle();
  if (error) throw new Error(error.message);
  if (!it) return null;
  return {
    folio: it.folio,
    entrada: it.entrada_movimiento_id ? { mov: await cargarMovimiento(db, it.entrada_movimiento_id), datos: it.datos_entrada ?? {} } : null,
    salida: it.salida_movimiento_id ? { mov: await cargarMovimiento(db, it.salida_movimiento_id), datos: it.datos_salida ?? {} } : null,
  };
}

// -----------------------------------------------------------------------------
// Proceso de la cola
// -----------------------------------------------------------------------------
async function procesar(): Promise<Json> {
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
    auth: { persistSession: false },
  });
  // Notificaciones primero: no dependen del correo
  const push = await procesarPush(db).catch((e) => ({ enviados: 0, error: e instanceof Error ? e.message : String(e) }));
  const correo = await procesarCorreos(db).catch((e) => ({ enviados: 0, errores: [e instanceof Error ? e.message : String(e)] }));
  const errores = (correo.errores as string[] | undefined) ?? [];
  const diesel = await procesarDiesel(db).catch((e) => {
    errores.push(`Diésel: ${e instanceof Error ? e.message : e}`);
    return 0;
  });
  const limpieza = await limpiarImagenes(db).catch((e) => {
    errores.push(`Limpieza de imágenes: ${e instanceof Error ? e.message : e}`);
    return {};
  });
  return { ...correo, diesel_enviados: diesel, ...limpieza, push, errores };
}

/** Correos de diésel (rendimiento fuera de rango o diésel sin registrar) a los destinatarios de diésel. */
async function procesarDiesel(db: SupabaseClient): Promise<number> {
  const { data: avisos, error } = await db.from('correos_avisos').select('id, referencia, intentos')
    .eq('tipo', 'diesel').is('enviado_en', null).lt('intentos', MAX_INTENTOS).order('creado_en').limit(10);
  if (error) throw new Error(error.message);
  if (!avisos?.length) return 0;
  const { data: destinos, error: e1 } = await db.from('correo_destinatarios').select('email')
    .eq('activo', true).eq('diesel', true);
  if (e1) throw new Error(e1.message);
  if (!destinos?.length) {
    // Sin destinatarios de diésel: se dan por atendidos (el aviso al teléfono sí llegó)
    await db.from('correos_avisos').update({ enviado_en: new Date().toISOString(), ultimo_error: 'Sin destinatarios de diésel' })
      .in('id', avisos.map((a) => a.id));
    return 0;
  }
  const usuario = Deno.env.get('GMAIL_USER');
  const clave = Deno.env.get('GMAIL_APP_PASSWORD');
  if (!usuario || !clave) throw new Error('Faltan los secretos GMAIL_USER y GMAIL_APP_PASSWORD');
  const transporte = nodemailer.createTransport({
    host: 'smtp.gmail.com', port: 465, secure: true, auth: { user: usuario, pass: clave.replace(/\s+/g, '') },
  });
  let enviados = 0;
  for (const a of avisos) {
    try {
      const { data: c, error: e2 } = await db.rpc('carga_diesel_correo', { p_id: a.referencia?.carga_id });
      if (e2) throw new Error(e2.message);
      if (!c) throw new Error('La carga no existe');
      const adjuntos: Adjunto[] = [];
      if (!c.imagenes_borradas_en) {
        for (const ruta of (c.imagenes ?? []) as string[]) {
          const { data: img } = await db.storage.from('evidencias').download(ruta);
          if (img) adjuntos.push({ filename: `${c.folio_texto}_${ruta.split('/').pop()}`, content: Buffer.from(await img.arrayBuffer()) });
        }
      }
      const correo = correoDiesel(c as CargaDiesel);
      await transporte.sendMail({
        from: `STX Control de Patio <${usuario}>`,
        to: destinos.map((d) => d.email).join(', '),
        subject: correo.asunto,
        html: correo.html,
        attachments: adjuntos,
      });
      await db.from('correos_avisos').update({ enviado_en: new Date().toISOString(), intentos: a.intentos + 1, ultimo_error: null }).eq('id', a.id);
      enviados++;
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      await db.from('correos_avisos').update({ intentos: a.intentos + 1, ultimo_error: msg.slice(0, 1000) }).eq('id', a.id);
      throw e;
    }
  }
  return enviados;
}

async function procesarCorreos(db: SupabaseClient): Promise<Json> {
  const usuario = Deno.env.get('GMAIL_USER');
  const clave = Deno.env.get('GMAIL_APP_PASSWORD');
  if (!usuario || !clave) throw new Error('Faltan los secretos GMAIL_USER y GMAIL_APP_PASSWORD');

  const { data: destinos, error: e1 } = await db.from('correo_destinatarios').select('email').eq('activo', true).eq('caseta', true);
  if (e1) throw new Error(e1.message);
  if (!destinos?.length) return { enviados: 0, aviso: 'No hay destinatarios activos en correo_destinatarios' };

  const { data: cola, error: e2 } = await db.from('correos_pendientes').select('id, movimiento_id, intentos, tipo')
    .is('enviado_en', null).lt('intentos', MAX_INTENTOS).order('creado_en').limit(POR_CORRIDA);
  if (e2) throw new Error(e2.message);

  const transporte = nodemailer.createTransport({
    host: 'smtp.gmail.com', port: 465, secure: true, auth: { user: usuario, pass: clave.replace(/\s+/g, '') },
  });

  let enviados = 0;
  const errores: string[] = [];
  for (const item of cola ?? []) {
    try {
      const m = await cargarMovimiento(db, item.movimiento_id);

      if (item.tipo === 'decision') {
        const { data: au, error: e3 } = await db.from('autorizaciones')
          .select('decision, motivo, fecha, quien:perfiles!autorizaciones_autorizado_por_fkey(nombre)')
          .eq('movimiento_id', item.movimiento_id).single();
        if (e3) throw new Error(e3.message);
        const d: Decision = {
          decision: au.decision, motivo: au.motivo, fecha: new Date(au.fecha),
          quien: (au.quien as unknown as { nombre?: string } | null)?.nombre ?? '—',
        };
        await transporte.sendMail({
          from: `STX Control de Patio <${usuario}>`,
          to: destinos.map((x) => x.email).join(', '),
          subject: asuntoDecision(m, d),
          html: cuerpoDecision(m, d),
        });
        await db.from('correos_pendientes').update({ enviado_en: new Date().toISOString(), intentos: item.intentos + 1, ultimo_error: null }).eq('id', item.id);
        enviados++;
        continue;
      }

      const it = await cargarIntercambio(db, item.movimiento_id);
      const fecha = fmtFecha(m.fecha).replaceAll('/', '-');
      const adjuntos = [
        { filename: `CTPAT_${m.caja ?? m.tracto}_${m.tipo}_${fecha}.pdf`, content: Buffer.from(await pdfCtpat(m)) },
      ];
      if (it) adjuntos.push({ filename: `Intercambio_folio_${it.folio}.pdf`, content: Buffer.from(await pdfIntercambio(it)) });
      const fotos = await fotosAdjuntas(db, 'movimiento_id', item.movimiento_id, `${m.caja ?? m.tracto}_${m.tipo}`.replace(/[^\w-]+/g, '_'));
      adjuntos.push(...fotos);

      await transporte.sendMail({
        from: `STX Control de Patio <${usuario}>`,
        to: destinos.map((d) => d.email).join(', '),
        subject: asunto(m),
        html: cuerpoHtml(m, it?.folio ?? null) + (fotos.length
          ? `<p style="font-family:Arial,sans-serif">📷 Se adjuntan <b>${fotos.length}</b> foto(s) de evidencia.</p>` : ''),
        attachments: adjuntos,
      });
      await db.from('correos_pendientes').update({ enviado_en: new Date().toISOString(), intentos: item.intentos + 1, ultimo_error: null }).eq('id', item.id);
      enviados++;
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      errores.push(`${item.movimiento_id}: ${msg}`);
      await db.from('correos_pendientes').update({ intentos: item.intentos + 1, ultimo_error: msg.slice(0, 1000) }).eq('id', item.id);
    }
  }
  // Inventario programado (o pedido con "Enviar ahora")
  const { data: inventarios } = await db.from('correos_inventario').select('id, intentos')
    .is('enviado_en', null).lt('intentos', MAX_INTENTOS).order('creado_en').limit(3);
  if (inventarios?.length) {
    let inv: Inventario | null = null;
    for (const item of inventarios) {
      try {
        inv ??= await cargarInventario(db);
        const nombre = `Inventario_STX_${fmtFecha(inv.fecha).replaceAll('/', '-')}_${fmtHora(inv.fecha).replace(':', 'h')}.xlsx`;
        await transporte.sendMail({
          from: `STX Control de Patio <${usuario}>`,
          to: destinos.map((d) => d.email).join(', '),
          subject: asuntoInventario(inv),
          html: cuerpoInventario(inv),
          attachments: [{ filename: nombre, content: Buffer.from(excelInventario(inv)) }],
        });
        await db.from('correos_inventario').update({ enviado_en: new Date().toISOString(), intentos: item.intentos + 1, ultimo_error: null }).eq('id', item.id);
        enviados++;
        // Si se juntaron varios atrasados, basta con un solo correo con el inventario actual
        const resto = inventarios.filter((x) => x.id !== item.id).map((x) => x.id);
        if (resto.length) {
          await db.from('correos_inventario').update({ enviado_en: new Date().toISOString(), ultimo_error: 'Incluido en el envío anterior' }).in('id', resto);
        }
        break;
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e);
        errores.push(`Inventario: ${msg}`);
        await db.from('correos_inventario').update({ intentos: item.intentos + 1, ultimo_error: msg.slice(0, 1000) }).eq('id', item.id);
      }
    }
  }

  enviados += await procesarAvisos(db, (asunto, html, adjuntos) => transporte.sendMail({
    from: `STX Control de Patio <${usuario}>`,
    to: destinos.map((d) => d.email).join(', '),
    subject: asunto,
    html,
    attachments: adjuntos ?? [],
  }).then(() => {}), errores);

  return { enviados, pendientes_revisados: cola?.length ?? 0, errores };
}

/** Borra de Storage firmas y fotos que ya salieron por correo y ya no se necesitan. */
async function limpiarImagenes(db: SupabaseClient): Promise<Json> {
  const firmas_borradas = await borrarFirmasUsadas(db);

  const { data: fotos, error } = await db.rpc('evidencias_por_borrar', { p_limite: 200 });
  if (error) throw new Error(error.message);
  const lista = (fotos ?? []) as { id: string; ruta_storage: string }[];
  if (lista.length) {
    const { error: e2 } = await db.storage.from('evidencias').remove(lista.map((f) => f.ruta_storage));
    if (e2) throw new Error(e2.message);
    const { error: e3 } = await db.rpc('marcar_evidencias_borradas', { p_ids: lista.map((f) => f.id) });
    if (e3) throw new Error(e3.message);
  }

  const { data: turnos, error: e4 } = await db.rpc('firmas_turno_por_borrar');
  if (e4) throw new Error(e4.message);
  const lt = (turnos ?? []) as { id: string; rutas: string[] }[];
  if (lt.length) {
    const { error: e5 } = await db.storage.from('evidencias').remove(lt.flatMap((t) => t.rutas));
    if (e5) throw new Error(e5.message);
    const { error: e6 } = await db.rpc('marcar_firmas_turno_borradas', { p_ids: lt.map((t) => t.id) });
    if (e6) throw new Error(e6.message);
  }
  // Diésel: fotos del medidor y odómetro, y firma del operador, después de N días
  const { data: diesel, error: e7 } = await db.rpc('diesel_imagenes_por_borrar');
  if (e7) throw new Error(e7.message);
  const ld = (diesel ?? []) as { id: string; rutas: string[] }[];
  if (ld.length) {
    const { error: e8 } = await db.storage.from('evidencias').remove(ld.flatMap((d) => d.rutas));
    if (e8) throw new Error(e8.message);
    const { error: e9 } = await db.rpc('marcar_diesel_imagenes_borradas', { p_ids: ld.map((d) => d.id) });
    if (e9) throw new Error(e9.message);
  }
  // Taller: fotos de las OT N días después de cerrarlas (los PDF de facturas se conservan)
  const { data: ft, error: e10 } = await db.rpc('taller_fotos_por_borrar', { p_limite: 200 });
  if (e10) throw new Error(e10.message);
  const lf = (ft ?? []) as { id: string; ruta: string }[];
  if (lf.length) {
    const { error: e11 } = await db.storage.from('taller').remove(lf.map((d) => d.ruta));
    if (e11) throw new Error(e11.message);
    const { error: e12 } = await db.rpc('marcar_taller_fotos_borradas', { p_ids: lf.map((d) => d.id) });
    if (e12) throw new Error(e12.message);
  }
  return {
    firmas_borradas, fotos_borradas: lista.length, firmas_turno_borradas: lt.length,
    diesel_imagenes_borradas: ld.length, taller_fotos_borradas: lf.length,
  };
}

// -----------------------------------------------------------------------------
// Notificaciones en el teléfono (Firebase Cloud Messaging)
// Secreto FCM_SERVICE_ACCOUNT = el archivo JSON de la cuenta de servicio de Firebase.
// -----------------------------------------------------------------------------
interface CuentaServicio { project_id: string; client_email: string; private_key: string }

async function tokenGoogle(sa: CuentaServicio): Promise<string> {
  const llave = await importPKCS8(sa.private_key, 'RS256');
  const jwt = await new SignJWT({ scope: 'https://www.googleapis.com/auth/firebase.messaging' })
    .setProtectedHeader({ alg: 'RS256', typ: 'JWT' })
    .setIssuer(sa.client_email)
    .setAudience('https://oauth2.googleapis.com/token')
    .setIssuedAt()
    .setExpirationTime('1h')
    .sign(llave);
  const r = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: jwt }),
  });
  const j = await r.json();
  if (!r.ok || !j.access_token) throw new Error(`Google OAuth: ${j.error_description ?? j.error ?? r.status}`);
  return j.access_token as string;
}

interface PushPendiente { id: number; titulo: string; cuerpo: string; datos: Record<string, unknown>; tokens: string[] }

async function procesarPush(db: SupabaseClient): Promise<Json> {
  const { data, error } = await db.rpc('tomar_push', { p_limite: 50 });
  if (error) throw new Error(error.message);
  const lote = (data ?? []) as PushPendiente[];
  if (!lote.length) return { enviados: 0 };

  const crudo = Deno.env.get('FCM_SERVICE_ACCOUNT');
  if (!crudo) {
    for (const p of lote) await db.rpc('marcar_push', { p_id: p.id, p_error: 'Notificaciones no configuradas (falta FCM_SERVICE_ACCOUNT)' });
    await db.from('push_cola').update({ enviado_en: new Date().toISOString() }).in('id', lote.map((p) => p.id));
    return { enviados: 0, aviso: 'Falta el secreto FCM_SERVICE_ACCOUNT' };
  }
  const sa = JSON.parse(crudo) as CuentaServicio;
  const acceso = await tokenGoogle(sa);
  const url = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;

  let enviados = 0;
  const invalidos: string[] = [];
  for (const p of lote) {
    if (!p.tokens.length) {
      await db.rpc('marcar_push', { p_id: p.id, p_error: null });
      continue;
    }
    const datos = Object.fromEntries(Object.entries(p.datos ?? {}).map(([k, v]) => [k, String(v)]));
    let fallo: string | null = null;
    let entregados = 0;
    let quitados = 0;
    for (const token of p.tokens) {
      const r = await fetch(url, {
        method: 'POST',
        headers: { Authorization: `Bearer ${acceso}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          message: {
            token,
            notification: { title: p.titulo, body: p.cuerpo },
            data: datos,
            android: { priority: 'high', notification: { channel_id: 'stx_avisos', sound: 'default' } },
          },
        }),
      });
      if (r.ok) { enviados++; entregados++; continue; }
      const txt = await r.text();
      // Teléfono que ya no existe o desinstaló la app
      if (r.status === 404 || txt.includes('UNREGISTERED') || txt.includes('INVALID_ARGUMENT')) { invalidos.push(token); quitados++; }
      else fallo = `FCM ${r.status}: ${txt.slice(0, 300)}`;
    }
    if (!fallo && entregados === 0 && quitados > 0) {
      // No reintentar, pero que el diagnóstico diga la verdad
      await db.from('push_cola').update({
        enviado_en: new Date().toISOString(),
        ultimo_error: 'Firebase rechazó el registro del teléfono (se quitó). Vuelve a registrar el teléfono.',
      }).eq('id', p.id);
      continue;
    }
    await db.rpc('marcar_push', { p_id: p.id, p_error: fallo });
  }
  if (invalidos.length) await db.rpc('quitar_tokens_invalidos', { p_tokens: invalidos });
  return { enviados, tokens_quitados: invalidos.length };
}

/** Borra de Storage las imágenes de firmas que ya no se usarán en ningún PDF. */
async function borrarFirmasUsadas(db: SupabaseClient): Promise<number> {
  const { data, error } = await db.rpc('firmas_por_borrar', { p_limite: 200 });
  if (error) throw new Error(error.message);
  const firmas = (data ?? []) as { id: string; ruta_storage: string }[];
  if (!firmas.length) return 0;
  const { error: e2 } = await db.storage.from('evidencias').remove(firmas.map((f) => f.ruta_storage));
  if (e2) throw new Error(e2.message);
  const { error: e3 } = await db.rpc('marcar_firmas_borradas', { p_ids: firmas.map((f) => f.id) });
  if (e3) throw new Error(e3.message);
  return firmas.length;
}

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;

if (!Deno.env.get('STX_PRUEBA')) {
  Deno.serve(async (req) => {
    const tarea = procesar().catch((e) => {
      console.error('enviar-correo:', e);
      return { error: e instanceof Error ? e.message : String(e) };
    });
    // Llamado por el webhook: responder de inmediato y seguir en segundo plano.
    // Llamado a mano con ?esperar=1: esperar y mostrar el resultado.
    if (!new URL(req.url).searchParams.has('esperar') && typeof EdgeRuntime !== 'undefined') {
      EdgeRuntime.waitUntil(tarea);
      return Response.json({ recibido: true });
    }
    return Response.json(await tarea);
  });
}

// Logo de STX Freight International (JPG en base64)
const LOGO_JPG_BASE64 = '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAA0JCgsKCA0LCwsPDg0QFCEVFBISFCgdHhghMCoyMS8qLi00O0tANDhHOS0uQllCR05QVFVUMz9dY1xSYktTVFH/2wBDAQ4PDxQRFCcVFSdRNi42UVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVH/wAARCADtAi0DASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD06iiqerahFpWmT30wysS7toOCx9BQBLfXtvp9o91dSiOFBksa4TV/iUkc3l6XaiVVJBklzhh2wOv51xeveItQ1ycvcykRZykKn5V/xrJpAbd94s1y+heGe/fy2OdqgL+o5rN/tC+/5/Lj/v43+NVqKBne+DPG8ltKlhq0peBjiOY9UPofavTlYMoZSCpGQR0NfOld14H8ZGxZNN1Jy1sTiOUnPl+x9qBHqLKGUqehGDXlnjXw/qOjyte2V1cvYueR5jExH0PPSvU1YMoZSCCMgjvSSxRzRNFKgdGGGVhkEUwPn7+0L7/n8uP+/jf40f2hff8AP5cf9/G/xrtPF3gP7HA9/pO541JLwdSo9R61wVICz/aF9/z+XH/fxv8AGj+0L7/n8uP+/jf41WooGWf7Qvv+fy4/7+N/jR/aF9/z+XH/AH8b/Gq1FAFn+0L7/n8uP+/jf40f2hff8/lx/wB/G/xqtRQBZ/tC+/5/Lj/v43+NH9oX3/P5cf8Afxv8arUUAWf7Qvv+fy4/7+N/jR/aF9/z+XH/AH8b/Gq1FAFn+0L7/n8uP+/jf416Z8Lp5p9IvGmleQicAF2Jx8o9a8qr1L4Uf8ge9/67j/0EUCJfihNLBotq0Mrxkz4JRiP4T6V5j/aF9/z+XH/fxv8AGvS/ir/yA7T/AK7/APspryugCz/aF9/z+XH/AH8b/Gj+0L7/AJ/Lj/v43+NVqKBln+0L7/n8uP8Av43+NH9oX3/P5cf9/G/xqtRQBZ/tC+/5/Lj/AL+N/jR/aF9/z+XH/fxv8arUUAWf7Qvv+fy4/wC/jf40f2hff8/lx/38b/Gq1FAFn+0L7/n8uP8Av43+NH9oX3/P5cf9/G/xqtRQBZ/tC+/5/Lj/AL+N/jR/aF9/z+XH/fxv8arUUAWf7Qvv+fy4/wC/jf40f2hff8/lx/38b/Gq1FAFn+0L7/n8uP8Av43+NH9oX3/P5cf9/G/xqtRQBZ/tC+/5/Lj/AL+N/jR/aF9/z+XH/fxv8arUUAWf7Qvv+fy4/wC/jf40f2hff8/lx/38b/Gq1FAHo3wruJ57jUBNNJJhExvYnHJ9a9GrzX4Tf8fOo/7ifzNelUxHGDxh9g8YXml6i/8AoxkAikx/qyQOD7V2SkMoZSCCMgjvXifjr/kb7/8A3x/6CK3fA/jM2bJpmpyE25OIpW58v2PtSA9QopFIZQykEHkEd6WmAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAVx/izxra6ZBJa2EizXx+XI5WP39zVDxz4zFuJNL0uTMp+WWZf4fYe9eZkktknJPUmkB9B6e7y6dbSSNud4lZj6kgVYqrpf/ACCrP/rin/oIq1TAKKKKAA8DJrx7x/rsmp6zJaRyt9ktztCZ4LDqeOteieMtXOj+H5p0z5sn7uMgZAY+v4A14geTSAKKKKBhRRRQAUUUUAd14H8ZGwZNM1JybY8Ryk/6v2PtXqKsGUMpBBGQR3r50ruvA/jI2DJpupPm1PEcpP8Aq/Y+38qBHqVeb+OfBm3zNV0uPj700Cjp/tL/AIV6OrBlDKQQeQR3paYHznRXqnizwJb3cMt5pUfl3eS7RA/K/sB2NeWyRvFI0cilXU4II5BpANooooGFFFFABRRRQAUUUUAFepfCj/kD3v8A13H/AKCK8tr1L4Uf8ge9/wCu4/8AQRQId8Vf+QHaf9d//ZTXldeqfFX/AJAdp/13/wDZTXldABRRRQMKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooA9C+E3/HzqP+4n8zXpVea/Cb/j51H/AHE/ma9KpiPEvHX/ACN9/wD74/8AQRWBW/46/wCRvv8A/fH/AKCKwKQzvPA/jM2bJpmpyE254ilY/wCr9j7V6eCGAIIIPII7186V3ngfxmbMppmpyE254ilY/wCr9j7UCPUKKAQwBBBB5BFFMAooooAKKKKACiiigAoopGZUUs7BVAySTwKABmVFLMwVQMkk4Arzzxh47jMDWOjSlmcYe4HGB6L/AI1neN/GTaiz6bpz4swcPIOsv/1v51xFIAJJJJOSe9FFFAz6C0v/AJBVn/1xT/0EVaqrpf8AyCrP/rin/oIq1TEFFFFAHl/xS1LzNRg0+N5AIV3SL/CSeh/LNcHXRePbyG98V3bQ7sRnyWyMfMvB/UVztIAooooGFFFOjjeWRY41LOxCqB1JNADaK9J0L4cQm3WbV5XLuufJjONh9z34rW/4V1oHpc/9/f8A61AjyCivX/8AhXWgelz/AN/f/rUf8K60D0uf+/v/ANagDmvA/jI2LJpupSZtTxHKf+Wfsfb+VeoqwZQykEHkEd65P/hXWgelz/39/wDrV0OladFpVktpBJK8SH5fNfcQPQe1MC5XG+NvB6atG9/YIFvlGWUcCUf412VFAHzrJG8UjRyKVdTgg9QabXuOr+E9H1iTzbm22yk5aSI7WbjHJrN/4V1oHpc/9/f/AK1IDyCivX/+FdaB6XP/AH9/+tR/wrrQPS5/7+//AFqAPIKK9f8A+FdaB6XP/f3/AOtR/wAK60D0uf8Av7/9agDyCivX/wDhXWgelz/39/8ArUf8K60D0uf+/v8A9agDyCvUvhR/yB73/ruP/QRV3/hXWgelz/39/wDrVtaHoVloNvJBYiTZI29t7Z5xigDmvir/AMgO0/67/wDspryuvetc0Oy122jgvRJsjbeNjY5xisT/AIV1oHpc/wDf3/61AHkFFev/APCutA9Ln/v7/wDWo/4V1oHpc/8Af3/61AHkFFev/wDCutA9Ln/v7/8AWo/4V1oHpc/9/f8A61AHkFFev/8ACutA9Ln/AL+//Wo/4V1oHpc/9/f/AK1AHkFFes3fw+0GGznlQXO5I2YZk7gfSvJj1oAKKKKBhRRRQAUV3ngjwnpeuaPJdXom8xZSg2PgYwP8a6P/AIV1oHpc/wDf3/61AjyCivX/APhXWgelz/39/wDrUf8ACutA9Ln/AL+//WoA8gor1/8A4V1oHpc/9/f/AK1H/CutA9Ln/v7/APWoA8gor1//AIV1oHpc/wDf3/61H/CutA9Ln/v7/wDWoAwvhN/x86j/ALifzNelVj6F4a07QXmexEuZQA2989P/ANdbFMDxLx1/yN9//vj/ANBFYFb/AI6/5G+//wB8f+gisCkMKKKKAO88D+MzZlNM1OTNueIpWP8Aq/Y+1enghgCCCD0Ir50rvPA/jM2ZTTNTkzbHiKVj/q/Y+38qBHqFFICGAIIIPQilpgFFFFABRRUN3dQWVrJc3MgjijGWY9qAC7uoLK1kubmRY4oxlmPavLPGHjZtXj+xadvisyP3jMMM/t9KoeLvFU+v3Xlxlo7GM/JH/e9zXN0gCiiigYUUUUAfQWl/8gqz/wCuKf8AoIq1VXS/+QVZ/wDXFP8A0EVapiCiiigDwTxH/wAjLqv/AF9y/wDoZrOrR8R/8jLqv/X3L/6GazqQwooooAK6HwHbw3Piy0jnjWRRuYA+oBIP51z1bPhLUY9L8R2t1KuU3bDzjG7jP4ZoEe50UisrqGUgqRkEdxS0wCiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKAIL/AP5B9z/1yb+Rr57fh2+tfRTqroyMMqwwR6ivI/GvhCTSJmvrNWexc5I7xE9j7UgOQooooGFFFFAHrPwt/wCRcm/6+D/IV2dcZ8Lf+Rcm/wCvg/yFdnTEFFFFABRRRQAUUUUAFFFFAHiXjr/kb7//AHx/6CKwK9D+IPhSdriXWrPdKrczR9SvbI9q88pAFFFFAwooooA7zwP4zNmU0zU5M254ilb/AJZ+x9q9PUhlDKQQeQR3r50rtPCHjeXSwllqJaW06K/Vo/8AEUCPWKKjt54rmBJ4JFkicZVlOQRVTWdXtNFsHu7t8KOFXu59BTANZ1e00Wwe7u3CqOFXu59BXkfirxXdeIZVTaYLVOVhDZyfU+tU/EOu3evX7XFw2EHEcY6IKyqQBRRRQMKKKKACiiuu8F+EJNZlW9vFZLFDwOhlPoPagD1TS/8AkFWf/XFP/QRVqmxosUaxooVEAVQOwFOpiCiiigDxj4g20Nt4suVhQIHAkbHdm5J/M1zVei/FaykLWd6kQ8pQUdxjO49AfwBrzqkAUUUUDCiiigDrPDXjm80aJLS4T7TaqTgE/Oo9AfrXR/8ACz7L/oGz/wDfa15hRQI9P/4WfZf9A2f/AL7Wj/hZ9l/0DZ/++1rzCigD0/8A4WfZf9A2f/vtaP8AhZ9l/wBA2f8A77WvMKKAPT/+Fn2X/QNn/wC+1o/4WfZf9A2f/vta8wooA9P/AOFn2X/QNn/77Wj/AIWfZf8AQNn/AO+1rzCigD0//hZ9l/0DZ/8AvtaP+Fn2X/QNn/77WvMKKAPU7f4madJOiS2U8KMcFywO33wK6LS/E+j6tIY7S8UyAgbXG0nPpnrXhVKjtG4dGKsDkEHBFAH0XRXlfhbx5PY+TZal+9tgceccl1Hb6gV6jDLHPEssTh43GVZTkEUwH0UUUAFFFFABRRRQAUUUUAFFFFABTJYo5omilQOjjDKRkEU8kAEkgAckmkBDAEEEHkEd6API/GnhCTR5WvbJWexc8jqYj6H2rkK+iZYo5omilQOjDDKwyCK8l8aeEJNHla9slL2LnkdTEfQ+3vSA5CiiigZ6z8Lf+Rcm/wCvg/yFdnXGfC3/AJFyb/r4P8hXZ0xBRRRQAUUUUAFFFFABRRRQAEAggjIPUGvMvHPgw2xk1TS4yYT80sK/we49q9NoIBBBAIPBBoA+c6K7/wAceDDbGTVNLjJhJ3Swr/B7j2rgKQwooooAKKKKAOk8L+LrvQBJEQZ7ZgSI2P3W7EVna9rt7rt59ou3AAGEjX7qj2rMooAKKKKACiiigAoor0TwN4M3+XquqR/L96GBh1/2m/woEZng/wAGT6ncC61GJ4bNDnawwZD6fSvWIYo4IliiQJGgwqgcAU8DAwKKYBRRRQAUUUUAY/irSE1rQ5rYgeYo3xEk4DD6fjXhjo0blHUqwOCCMEV9F15R8Q/Ds1nqUmqQRE2s5y7A52v3z6ZpAcVRRRQMKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigArrvBfi+TRpls7xmewc/UxH1Ht7VyNFAH0UjrJGrocqwBB9RTq4D4c+JZrsnSb2UMyLmBm+8w7j8BXf0xBRRRQAUUUUAFFFFABRRRQBBf/APIPuf8Ark38jXCfD/xSh/4lF/NhgT5Duev+zmu61D/kHXP/AFyb+Rr583EPuUkEHIIoA+i6ZLFHNE0UqK8bjDKwyCK4bwP4zF2qaZqcmLgDEUrfx+x967ygDyLxp4Qk0eVr2yUvYueR1MR9D7e9chX0TLFHNE0UqK8bjDKwyCK8q8W+B7jT5pLvTI2mszlig5aP/EUgOl+Fv/IuTf8AXwf5CuzrjPhd/wAi5N/18H+Qrs6YBRRRQAUUUUAFFFFABRRRQAUUUUABAIIIyD1BrzLxz4MNsZNU0uPMJOZYV/g9x7V6bQQCCCMg9RQB850V3/jnwYbYvqmlx/uTzLCo+57j2rgKQwooooAKKKKACiiigAop0aPLIscalnY4AAyTXqng/wAEQWMC3mqQrLdsMiJuVjHuO5oEZvgbwZv8vVdUj+X70MDDr/tN/hXpHSiimAUUUUAFFFFABRRRQAVHcQR3NvJBKivG6lWVhkEVJRQB4x4p8IXmhE3Cnz7RmwJFHK/Udq5qvomeGK4heGaNZI3GGVhkEVxmu/DyxvC82nP9llOTs6oT2A9KQHlNFdLfeBdfs1RhbC43HGIDuI+tU/8AhFPEH/QJuf8AvmgZjUVs/wDCKeIP+gTc/wDfNH/CKeIP+gTc/wDfNAGNRWz/AMIp4g/6BNz/AN80f8Ip4g/6BNz/AN80AY1FbP8AwiniD/oE3P8A3zR/winiD/oE3P8A3zQBjUVs/wDCKeIP+gTc/wDfNH/CKeIP+gTc/wDfNAGNRWz/AMIp4g/6BNz/AN80f8Ip4g/6BNz/AN80AY1Falz4d1q0t3nuNNnjiQZZmXgVl0AFFFFABRRRQBZ029l07UIbuFiHiYNwcZHcfjXvtnOLmzhnGB5iBsA5xkV8817P8PriGbwpbRxyh3i3K4B5U5JwfwoEdLRRRTAKKKKACiiigAooooAral/yDLr/AK4v/I18+V9B6n/yC7v/AK4v/wCgmvnykAoJUgg4I5BFen+B/GYvAmmanJi4AxFKx+/7H3ry+lBKkEEgjoRQB9F0VwfgfxmLwJpmpyYuBxFKx+/7H3rvKYFWw06104TC1j8tZpDIyjpuPp6dKtUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUVSvtVstPlhiuZgjythR/U+1Ddhxi5OyRdIBBBGQa8y8c+DDbGTVNLj/cnmWFR9z3HtXpoORkUEAjBGQaBHznRXf8AjnwYbYyappceYfvSwqPue49q4CkMKKKKACiiigDb8JatbaNrcd1dW4ljxtzjJj/2h717ZbXEN3bpcW8iyROMqyngivniuw8A+JTpd+LK8uCtjL03chH7H2HrQI9copAQwBBBB6EUtMAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKAEdFkRkdQysMEHoRXlvxE8N2+m+Tf2ECQwP8kiqcAN2wPwNep1xnxS/5FyL/AK+B/I0AeTUUUUhhRRRQAV6l8KP+QPe/9dx/6CK8tr1L4Uf8ge9/67j/ANBFAjuqKKKYBRRRQAUUUUAFFFFAFbU/+QXd/wDXF/8A0E18+V9B6n/yC7v/AK4v/wCgmvnykAUUUUDFBKkEEgjoRXp/gfxmLwJpmpyYuBxFKx+/7H3ry+lBKkEEgjoRQI+i6K5jwBql1qnh/wAy7fe8UhjDdyAB19+a6emAUUUUAFFFFABRRRQAUUUUAFFFVNT1G30y0a4uHwBwq92PoKG7DjFydkV9e1iLR7HzmG6RjtjX1PvXl99e3F/dPcXEheRj19PYVY1nVrjV7szTHCjhEHRRWfXJUnzPyPocLhlRjd/EzsPCvifyAtjfv+66Ryk/d9j7V3KOsiB0YMpGQQeteLV0XhnxHJpcoguGL2jHkdSh9RVU6ttGc+KwXNedPfsekkAjBGQa8y8c+DPsxk1TS4yYfvSwqPue49q9KhljniWWJw6MMqw6EU8gEEEZBrpPF2PnOiu/8c+DDbGTVNLjJhPzSwqPue49q4CkMKKKKACiiigDv/APi2WKeHR70mSJyEhfuh9D7V6bXzorFWDKSCOhFeo+B/GQvlTTNSkxcjiOVj/rPY+/86BHdUUUUwCiiigAooooAKK8M8Q3t2niPU1W6mVRdygASEADeazvt97/AM/c/wD38P8AjSA+hKK+e/t97/z9z/8Afw/40fb73/n7n/7+H/GgD6Eor57+33v/AD9z/wDfw/40fb73/n7n/wC/h/xoA+hKK+e/t97/AM/c/wD38P8AjR9vvf8An7n/AO/h/wAaAPoSivnv7fe/8/c//fw/40fb73/n7n/7+H/GgD6Eor57+33v/P3P/wB/D/jR9vvf+fuf/v4f8aAPoSivnv7fe/8AP3P/AN/D/jR9vvf+fuf/AL+H/GgD6Eor57+33v8Az9z/APfw/wCNH2+9/wCfuf8A7+H/ABoA+gZpooImlmkWONeWZjgCvKPiD4ki1W6SyspWa1gJ3kfddvUfTmuTkvLqRCklzK6nqGckGoaACiiigYUUUUAFepfCj/kD3v8A13H/AKCK8tr2H4cWMdr4ZSdGYtcsXYHoCOOPyoEdXRRRTAKKKKACiiigAooooAran/yC7v8A64v/AOgmvnyvoPU/+QXd/wDXF/8A0E18+UgCiiigYUUUUAes/C3/AJFyb/r4P8hXZ1xnwt/5Fyb/AK+D/IV2dMQUUUUAFFFFABRRRQAUUVFc3EVrA887hI0GSTQNK+iI9RvotOspLqbOxB0HUnsK8u1nV7jVrszTNhBwiDooq34j8QS6vcFEJS1Q/Knr7msOuWpPm0Wx72DwvslzS+L8gooorI7gooooA6Hwz4jk0uUQXBL2jHkdSnuK9HhljniWWJw6MMhh0NeYeHtCm1i55yluh+eTH6D3r0+CJIIUhjUKiDAArpo3trseJmCpqfu79R5AIIIyD1BrzLxz4MNuZNU0uMmE/NLCv8HuPavTaCAQQQCDwQa2PNPnOivQ/GPgZxK+oaPHlWy0kA6g+q/4V56ysjFWBDA4IPUUhiUUUUAFKpKsGUkEcgikooA9k8G+KoNbtVtpcR3sS4ZOzgdxXUV88W1zNaXCXFvI0cqHKsp5Br2vwnr0euaRHK0iG6QYmQcYPrTEblFFFABRRRQB4J4j/wCRl1X/AK+5f/QzWdWj4j/5GXVf+vuX/wBDNZ1IYUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUASW8L3FxHBGMvIwRR7k4Fe+aPYx6bpVvaRJsEaDIznnv+ua87+G3h/7Vc/2vPjyoWKojLnc2OvPpn869QpiCiiigAooooAKKKKACiiigCtqf/ILu/8Ari//AKCa+fK+g9T/AOQXd/8AXF//AEE18+UgCiiigYUUUUAes/C3/kXJv+vg/wAhXZ1xnwt/5Fyb/r4P8hXZ0xBRRRQAUUUUAFFFIzBVLMQAOST2oAGYKpZiAAMkntXmXiXXptVuTEuUtozhUB6+5q74q8Sm9ZrKzbFuOGcfx/8A1q5WuapUvoj28FheT95Na9PIKKKKxPSCiiigArY8PaDNrFzyCluv35MfoPejw9oM+sXPQpbr9+T+g969NtLWGytkt7dAkaDAArWnT5tXscGLxapLkh8X5BaWsNlbJb26BI0GABU1FFdR4TbbuwooooEFcR438GrqKvqOnIFulGZIwMCQev1rt6KAPnRlZGKspVgcEEYIpK9V8ceDV1FX1LTkC3YGZIwOJff615WysjFWUqwOCCMEUgEooooGFXdI1S70e+S7tJCrqeR2YehqlRQB7z4e1mHXNKjvIhtJ4dM/datOvDPDPiK68P3wliO+BziWI9GH+Nez6Xqdrq1il3aSB42HTup9DTEXKKKKAPBPEf8AyMuq/wDX3L/6Gazq0fEf/Iy6r/19y/8AoZrOpDCiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKVEZ22opY+gGaAErb8L+H7nW9TijEJ+zKQ0rnIG3PIz6mtnw74Bv72eObU0Ntag/MhOHYf0B9a9TtraG0t0gt41jiQYVVGAKBBbW8NrbpbwRrHFGMKqjgCpaKKYBRRRQAUUUUAFFFFABRRRQBW1P/AJBd3/1xf/0E18+V9B6n/wAgu7/64v8A+gmvnykAUUUUDCiiigD1n4W/8i5N/wBfB/kK7OuM+Fv/ACLk3/Xwf5CuzpiCiiigAooooAK4Lxh4gkmnk022bbChxIwPLn0+lXfFficQh7CwfMnSSQH7vsPeuFJJOT1rnq1Pso9fBYS37ya9P8xKKKKwPWCiiigArZ8PaDPrFz0KW6H55P6D3o8PaFPrFz0KW6H53/oPevTLS1gsrZLe3QJGgwAK1p0+bV7HBi8WqS5IfF+QWlrBZWyW9ugSNBgAVNRRXUeE227sKKKKBBRRRQAUUUUAFcR438GrqKvqWnJi7AzJGOkvv9f5129FAHzoysjFWUqwOCCORSV6r438GrqKvqWnJi8AzJGOkvv9f515W6sjFWBVgcEHtSASiiigYV0/grxQdAu2hmXdZzsPMx1U+ormKKAPoi3niuYEngkWSJxuVlOQRUleTfD/AMS/2ZefYL24K2cv3M9Ef+g616yCCAQcg96YjmLvwHod5eT3Uq3HmTSNI+JMDJOT296h/wCFd+H/AO7c/wDf3/61dbRQByX/AArvw/8A3bn/AL+//Wo/4V34f/u3P/f3/wCtXW0UAcl/wrvw/wD3bn/v7/8AWo/4V34f/u3P/f3/AOtXW0UAcl/wrvw//duf+/v/ANaj/hXfh/8Au3P/AH9/+tXW0UAcl/wrvw//AHbn/v7/APWo/wCFd+H/AO7c/wDf3/61dbRQByX/AArvw/8A3bn/AL+//Wo/4V34f/u3P/f3/wCtXW0UAcl/wrvw/wD3bn/v7/8AWo/4V34f/u3P/f3/AOtXW0UAcl/wrvw//duf+/v/ANaj/hXfh/8Au3P/AH9/+tXW0UAcl/wrvw//AHbn/v7/APWo/wCFd+H/AO7c/wDf3/61dbRQByX/AArvw/8A3bn/AL+//Wrb07QNK0wo1pZRJIq7fM2/MR7mtKigAooooAKKKKACiiigAooooAKKKKACiiigBk0SzwSQvnbIpU49CMVyv/Cu/D/925/7+/8A1q62igDkv+Fd+H/7tz/39/8ArUf8K78P/wB25/7+/wD1q62igDkv+Fd+H/7tz/39/wDrUf8ACu/D/wDduf8Av7/9autooAztF0az0O0a2sg4jZ953tk5/wAitGiigAooooAKjuIRcQPCzugcYLIcEfQ1JRQCdtTnj4M0gnJE/wD38/8ArUn/AAhej/3Zv+/n/wBauioqOSPY3+s1v5mc7/whej/3Zv8Av5/9aj/hC9H/ALs3/fz/AOtXRUUckewfWa38zOd/4QvR/wC7N/38/wDrUf8ACGaP/dm/7+f/AFq6Kijkj2D6zW/mZDaWsFlbJb26BI0GABU1FFWYttu7CiiigQUUUUAFFFFABRRRQAUUUUAFc9qngzRdVvWu54ZFlf73lvtDH1PvXQ0UAcl/wrvw/wD3bn/v7/8AWo/4V34f/u3P/f3/AOtXW0UAcl/wrvw//duf+/v/ANaj/hXfh/8Au3P/AH9/+tXW0UAcl/wrvw//AHbn/v7/APWro9NsItNsktIZJXjT7plbcQPTPpVqigAorg/iNrep6TdWK2F28CyIxYKByQR61xn/AAmXiL/oKS/kv+FAHt9FeReHfFWu3fiCxt59RkeKSZVZSByM/StXx/4g1bS9eW3sr14YjCrbVA65PqKAPSKK8Q/4TLxF/wBBSX8l/wAK2NH+Iuo2pSPUIxdxDO5ujn09qAPV6KzI9Uj1Dw7JqVmxCtA7oSOQQD/IivJP+Ey8Rf8AQUl/Jf8ACgD26ivEP+Ey8Rf9BSX8l/wr0rwZqN5qHhT7XdztLPukG8gZ46UAdLRXig8YeIfPC/2nLjdjov8AhXtMRJiQk8lQTQA6iuI8SfECDT55LTToluJkIBlY/ID3HvXEt4z8RM5YalIuTnAC4H6UAe20V47pnj3WrO43XM32uM4BWQDgZ5xjvXpXhzxHZeILZpLfMcqffhY/Mvv7igDYorlPiFqd7pWjwTWNw0EjTbSygcjB9a5Pwn4n1u+8SWdtc6hJJC74ZSBzx9KAPV6KK8j8R+KdctPEN9bwajIkUczKqgDgflQB65RXm/iDxBq1r4V0O7gvXSe4RjK4Ay3T2rmP+Ey8Rf8AQUl/Jf8ACgD2+ivEP+Ey8Rf9BSX8l/wr0H4darfarpl1Lf3DTukwVSwHAwPSgDrqKK8w8b+I9Y07xLNbWd88UKqpCADjI+lAHp9FcX8OdX1DVre+a/uWnMbKF3AcZB9K5bxB4r1208QX0EGoSJFHMyqmBgAHp0oA9dorD8Ja8Nf0kXDhUnQ7ZEB7+uOwNReOr+603w3Jc2cxhmEiAMOuCaAOhorzDwP4j1jUfEsNteXzywsjkoQOcA+1Y194v8QR31xGmpyhVkYAYXgZ+lAHtFFeIf8ACZeIv+gpL+S/4VseE/E+t33iWytrnUJJIZHIZCBzwfagD1eivMfHPiPWNN8SzW1nfPDCqIQqgdx9K57/AITLxF/0FJfyX/CgD2+ivNPAXiHV9T8RC2vb15ovKZtrAdRj2qh4m8U65Z+I762t9QkjhjlKqoA4H5UAetUV4h/wmXiL/oKS/kv+Fbui/Ea9hlgh1JEmgHDygfP9fTigD1KiqU94k2iz3lpKGUwM8brz/CcV5DD4019J0aTUZXQMCy4XkZ5HSgD2uiqWj6nb6xpsV9bbvLk7MOQR1H51yPxG1vUtJubFbC7eBZEYsFA5wR60Ad3RXE/DjWNR1ZL43900/llNu4DjOfSu2oAKK8+8f+KrqwvorHTLlopIxuldCDnPQexGP1qb4eeJL7VJ7m01G5WVlAeNmwGPqPfpQB3dFVdUkeHS7uWNtrpC7KfQgHFeN/8ACZeIv+gpL+S/4UAe3UV4h/wmXiL/AKCkv5L/AIV0vgfxDq+o6jdx3l68qJbO6hgOCMYPSgD0qivEf+Ex8RZ/5Ckv5L/hXrnh24mu/D9hcXDl5ZIVZ2Pc0AaVFcj4v8aRaI4tLIJPeZy4PKoPf3rgH8Z+ImdmGpSKCc4AGB+lAHttFeL2fjnX7a4WWS8NwozmOQDafyr0/wANeIbXxBYiWI7J0GJYj1U+v0oA2aK5L4iapfaVpdtLYXDQO821ioHIwfWuS8N+N9Si1iFdTvTLaOdrl1Hy+4xQB61RTY3SRFeNgyMMhgcgivI/EHirXbXXr63g1GRIo5mVVAHAz9KAPXqKzPDdxNd+HbC4uHMkskIZ2Pc1p0AFFeO6x401l9WuWtL2WCDeQkeFO0Dj0r0TwZq51jQIppJTLcR5SYkY+br/ACxQBvUUV41qni3X4dUu4o9SkVEmdVAA4AJx2oA9lorn/A99daj4ahubyYzTM7gueuAeK6CgDzP4s/8AH5p3/XN/5iqPgHTtEv47w6uISUK+X5kmz1z3FXviz/x+ad/1zf8AmK5DStD1LWFkawtjMI8BsEDGenWkB6xp+geFkvY5bGO3a4jO9Nk24gjvjNcP8UP+RmT/AK4L/M1peBfDWr6X4hW5vbQxQiJl3FgeTj0NZvxQ/wCRmT/rgv8AM0AafgDw9pOraLLPfWgllWYqGLEcYHpWF490W00XWY47IMsU0fmbCchecYH5Vn6V4l1bSLZrexufLiZtxG0Hn8aTy9Z8T6gZdkt1O/G7HyjA6egoA7P4fOzeENYDMSF3gAnp8navNu9ezaLof9heELmBwv2h4XeYqcgnaf5DivGaAPQLCTwCNPtxdIPtHlr5nD/exz0967PQzpTaA50YYtPnx169+vNeUweD9fuII5orBmjkUMp3LyD0716V4P0670vwmbW9iMUwMhKkg8H6UAeOL/x8j/f/AK17N4x1KfSvCjz22BIwWPcf4cjqPevGV/4+R/v/ANa9T+JMLP4WhmEzKqOoMY6Nn1+lAHm+jaXca1qsdnBjfIcsSeg7mvYdF8K6VpEAWO2SWUrh5JBuLfgeBXnHw4dU8WwbmC5jcDJxk46V13xMa+WxsfsJuA3mNu8ndnGB1xQA3xD8PbW+kSXS3S0fJ8xWyVb3HpVbQ/Auq6NqsN9FqFs2w/MhDYYdxXCyXGtxIXkmv0UdWZnAqFdT1JmAF9dEngASt/jQB6V8VP8AkA23/XwP/QTXn/hW8t9P8RWd3dPshjbLNjOOK7Tx5vPgjSfM3b8pu3dc7D1rzyys7i/u47W1jMk0hwqg9aAPYf8AhOvDv/P8f+/bf4V5T4iuob3X766t23xSyllbGMir/wDwhPiL/oHN/wB9r/jWJd201ndSW1wmyWNtrL6GgD13Q9G0/WPCOkLf24mEcOVySMZ69PpXCeP9LstJ1qKCxgEMZhDFQSecn1r0vwd/yKem/wDXEVwHxS/5GKH/AK9x/M0ARfDvSLDV768jv7cTLHGGUEkYOfavUNL0mx0iJ4rCAQo7bmAJOT+Nee/Cf/kJX/8A1xX+den0wCvG/iN/yN9x/uJ/6CK9krxv4jf8jfcf7if+gigDo/hN/wAeuo/76fyNcV4q/wCRo1L/AK7t/Ou1+E3/AB66j/vp/I1xXir/AJGjUv8Aru386QEnhLWTomuQ3LH9y3yS5zjae/1Fei/ESWOfwY8sTq8byRlWU5BGa4/XfD+7wnpmtwYGLdEljVev+1x+tU18QNceDJ9HuXXdE8Zt+OSM8j8P60AS/Dn/AJG+3/3H/wDQTXe6t4R0FbC9uRYKJRG7ht7fewTnrXBfDn/kb7f/AHH/APQTXrGsf8ga9/64P/6CaAPBrCNJdQt43GUeVVYeoJFe2WXhXRLC7juraxWOaM5VtxOP1rxbTP8AkKWn/XZP/QhX0FQB458SP+Rvn/65p/6DVnwy/g9dIUayoN5vbPD9O3Sq3xI/5G+f/rmn/oNZuneGdY1S0F1Z2bSwkkBgwHI+poA9N8LQeFpbqS50OIedEu1m+YYB+v0rzXxj/wAjZqX/AF2Nd78O9E1HR/t32+2MPmbNuWBzjOelcF4x/wCRs1L/AK7GgDvfC/hTQ77w5Y3VzYq80keWYs3JyfeuI8a6Tb6Rr0kNq0fkuA6xocmPtg+/f8aZZeL9csLOK1trvZDENqrsU4H5VBb2mq+J9XMgRpZp3+eXbhRx1J6dKAO38CXU0/grU4pH3JArrGMfdBTP8zXmVe4Wukx6L4SnsoyGKW8m58YLHBrxjTgDqVqCAQZUyD35FAHUfDvXXsNXWwmkb7NcfKAWAVG9ef8APNaHxZ/4+9O/3H/mKzvH/h5tK1L7faxLHZztwFP3Xxkj+ZrJ13XTrNjpsUiMJrWMxuxOQ/TB+vHNAHXfCb/Val9U/rXfXlzFZ2kt1O22KJSzHGcAVwPwm/1WpfVP61e+J2qJb6PHYKzCadt3yt0UdQfrmgDz2d5PEPiVmykT3k2AedozxRo95JoviCKYS7BDLsdgM5XOG/TNa/w6ijPiIXExiEMKHJkYDBPTGareObSO28STyQywyRXH7xRCQQvbBx34oA9lYRXloVYb4Zk5HqpFcV4v8LaLp/hu6urWyEcyBdrBiccj3q78OdUkv9A8iYqXtm2A7ssy9cn88Vb8e/8AIoXv0X/0IUwPLfCdnb3/AIks7W6j8yGRiGXOM8GvWoPDuk6THcXFjaCKUwspYMTxj3NeWeBv+Rv0/wD3z/6Ca9nvP+POf/rm38qQHz0eteuHUv7K+GtvcrKYpTbKkTAZ+cjivIz1r0jxAjP8LNP2qWwIicDOBg80AcFYWs+r6rDbCQmW4kCl2yeT3Ney6L4W0rSLcJHbJLKVAeSQbi34HpXmHgO8js/FVq0kZfzMxLjsW4Br2qgDjvF3gyxvbKe8sohBdoDIdg4kwOmPw7V5npGo3Oj6pFcwu8bRth1HBI7ivep5UggkmlbbHGpZj6Acmvn2+kWXULiRDlXlZgfUEmgD0f4mTi58N6dcKColkDgHtlCa8zSN3DFEZgoyxAzgepr0Xx//AMibo3/AP/RdY3w6s4dQ1C/srgExTWxVgDj+IUAdV8OvECX2nLpczsbq3X5cjgoOBj6cCvPPFH/Iz6l/13b+dT3cF94T8RkRtLEYnzG5/jTP5Him+LLyx1DW2vbDIjnRXcEchz1FAHrXhH/kVNM/64LVXx1qbab4bnaJlEsv7sAtg4PBI9xVrwj/AMippn/XBa89+Jepm71xbOObfDbLgrjG1z1/pTA5a3sbq7guLiGJpEgAaUjkgE9a6r4Z6pHZ61JazMQtyu1SWwoI5/XpWt4CsLJfDl2bqeKCa9DR7zKM7MY6Z45zXAK4sNUEkeJBBNlc9G2tx/KkB9BV4BrP/Iavv+u7/wDoRr3TSb+LU9NgvIWDLIuTjoD3H514XrP/ACGr7/ru/wD6EaAPV/hx/wAihb/9dH/9CrqK5f4cf8ihb/8AXR//AEKuopgeZ/Fn/j807/rm/wDMVZ+E3+p1L/eT+tdF4n8KweIpbeSW5aEwqQAq5zn8ak8MeGYfDq3CxXDTecQTuXGMfj70AbteSfFD/kZk/wCuC/zNet1zHiPwZb6/qIvJbt4mCBNoTPT8fegDz/T/AA6uo+Dp9Rto3a8gmIKrzuTAzx7c1D4U8Q3Wg6kgD/6LIwWaN+gHTP1FereG9Ci8P2D2kUzShnL7mXHb/wCtWJqnw9sdQ1Ga7Fy0AlOfLSMYH60gOlvpo59EuZoXDxvbuVZTwRtNeAd69u0Xw42k2FxYjUJJraVCqoyfcJGCRz+lYH/CsbP/AKCEn/fv/wCvQBj2XxHu7OxgtV06FhCgQEuecDFdz4e1iTXfDrX0sKxM29dqnI4rnv8AhWNl/wBBCX/v3/8AXrqdC0WPRtH/ALOjmMi5Y7iMHmmB4Wv/AB8j/f8A617zqGnxaroz2U2AsseA2M7TjqPeuTHwzsxJv/tCTOc/6v8A+vXdIu1FX0GKQHg+s6Te6BqZgmDKyndHKvAYdiDXWaR8SZ4Vhh1G1EqKuGlQ/O3px0rvtY0ex1q1FvfQ70BypBwQfY1yV18MbKS4d7fUJIYifljMe7b+OeaAOb8R+ObvW7F7FbdIIGbLYOSwB4HtTfAvh2bVdUju5Yv9CgbczEkbiOgH44rsNM+HOlWjb7uWS7YMGXI2AY7EA8111vbw20Kw28SRRr0VBgCgDjfip/yAbb/r4H/oJrh/BH/I3af/AL/9DXq3iXQYvEFlHbSzNEEfflVz2xWPo/gK10rVIL5L2SRojkKUxn9aAOwrwrxb/wAjVqX/AF3avda4zU/h9a6jqVxevfSI07lyoTOM/jTA2vB3/Ip6b/1xFcB8Uv8AkYof+vcfzNem6VYrpmmW9ijl1hTaGIxmsTxJ4Ot/EF+l3LdPEVQJtVc9/r70Act8J/8AkJX/AP1xX+den1zvhnwnB4duJ5orl5jKoUhlxjBz610VABXjfxG/5G+4/wBxP/QRXslcpr3ge21vVZL+S8eNnAG0JnoMetAGT8Jv+PXUf99P5GuK8Vf8jRqX/Xdv51614Y8Nw+HY7hIrhphMQTuXGMfj71kal8PbXUNRuLx76RGmcuVCZxn8aQGx4UjSXwfp8cih0a3AKsMgivKfFmhvoWrvb7/Micb42xjg9vrXs2l2K6bplvYo5dYUCBiMZqr4i0O31/T/ALLM2whgyyBclfp9aYHmHw5/5G+3/wBx/wD0E16xrH/IGvf+uD/+gmuf0HwPbaJqsd/HePIyAjaUxnIx61091ALm0mt2OBKhQn0yMUAeBaZ/yFLT/rsn/oQr6Crhrf4bWkFxFML+QmNw2PL64OfWu5oA8c+JH/I3z/8AXNP/AEGneHvG9zoWlrYxWUUqqxbczEHmu21/wRba5qr38t48bMoXaEz0GPWs3/hWNl/0EJf+/f8A9ekBY8KeNrjXtYFjLZRRL5bPuViTxiuC8Y/8jZqX/XY16T4e8FW+g6n9uiu3lbYU2lMdfxqtqvw/tdT1O4vnvpEaZ95UJnH60Ac5qHho3vgrTNTsLZTcRxHzgn3nXJ5x3I5rP8E+JBoOoNHc7zazYV+fuH+9ivWdIsF0vS7exRy6wrtDEYzXK3nw3sLi8lnju5Yldt2zbux685oA6jUJY59DupYnDxvbuVZTwRtNeFad/wAhO1/67J/MV7Rovh5dJ0i400Xkk0coYAsPuAjGAM1g2/w2tILiKYahITGwbHl9cHPrTA6zVtNt9V0+W0uYldWHGex7HPavDNW0y50jUJLK6ULInocgjsRX0BXP+JPCdh4gZJZCYbhePNUZJHoR3oA5v4TkLDqRPQFD/OuU8aarHq/iKeeLaYkAjRl/iAzz+tem6D4WXQbW8itbxi9wBh2j+5jPbPPWsU/DOzLbjqEhOcn93/8AXpAcPaeFtcvLaO5t9PkkhkGVYEcj86Zf+G9Y061a5vLF4oVIBckYGenevc7aCO2t44IUVI0XaqqMAVFqVjDqVhNaTqCkikcjOD2P4UAeRfD/AFP+zvEcaPMI4bgeW+RnJ/hH54r0Tx7/AMihe/Rf/QhWKnwztUZXTU5VdTkMI+QfXrXVappC6nobaZLOwDIqmTGScY5/SmB5J4G/5G/T/wDfP/oJr2e8/wCPOf8A65t/KuW0bwFa6TqsF/HevI0JJClMZ4x611sqCWJ4ycBlK5+tAHzsete1aRZDUvAdrZM5QT2gQsByMisP/hWNn/0EJP8Av3/9euz0yyXTtNt7JHLrCgQMRjOKQHh+r6VfaBqZgn3JIh3RyLwGHqDXR2HxI1S2txHc28V0wP32O049OK9L1LS7LVIDDe26SrggEjlc+h7Vx1z8MbOS4d4NQkhiJ+WMx7tv455oA5zXvHeoaxYm0SJLWNj85jYksPSovBnhe41q9S5kHl2cLgs5Gd5H8I9a7HS/hzptncebdzveAEFVK7ACD355rsIIIbaFYYIlijXoqDAFAHE/FRVTQ7JVAVRNgAdANprD+Ff/ACH7j/r3P8xXe+JvD8XiG0it5Z2hEb7wVXOeMVS8N+D4PD9+91DdvKXTYVZMcZ+tMBPHPh5NZ0szxq7XlspMQX+L1H+fSvG2VkYqylWHBBGCK+i64/V/h/Y6lqU14LqSEyncyhd3zHqetAFrTL46b8Pba8AVmitAyqxwGOOleQ4udS1DChpbid8AE5LE17Hf+FlvNAtNG+2slvAACfLyXx078Vn6V8PrDTtRhvGupJjEdyrt2/MOh60gOC/4Q3xF/wBAuX81/wAaztS0nUNKkVL+1eBnGV3d/wARXv8AWL4m8OxeIreCGWdoRE5YFVznjFAHO/C/WGuLObS5SSYBvjOBgKT0/M155rP/ACGr7/ru/wD6Ea9T0LwRDompx3sN/K20EFNuA2R35qpd/Di0urua4a/kUyuXIEfTJz60ActoHjm50PSo7COyilVGJ3MxBOTmu68GeJ5vEiXbTWyQeQUA2MTnOfX6Vkf8Kxsv+ghL/wB+/wD69dB4Y8Mw+HFuRDcNN55UncuMYz7+9MD/2Q==';
