-- =====================================================================
-- Taller Fase 1B — Cotizaciones, facturas y fotos de las OT
--
--  * Cotización: proveedor, concepto, total y el PDF o la foto. Taller
--    marca las elegidas; su suma se puede usar como costo estimado. La
--    directora las ve al autorizar.
--  * Factura: con el XML del CFDI, el servidor lee proveedor (RFC),
--    folio, fecha, subtotal, IVA, total, moneda, UUID y conceptos. Si el
--    proveedor no existe, lo da de alta. El UUID no se repite. Sin XML
--    (ticket de refaccionaria) se captura proveedor, folio y total.
--  * Foto: antes, durante o después de la reparación. Las fotos se borran
--    del almacenamiento 180 días después de cerrar la OT (plan gratis).
--    Los PDF y los XML se conservan.
--  * Todo puede ir ligado a una tarea (la refacción de esa tarea).
--  * El personal de taller con usuario de consulta solo ve las fotos.
-- =====================================================================

create table ot_documentos (
  id               uuid primary key default gen_random_uuid(),
  ot_id            uuid not null references ordenes_trabajo (id) on delete cascade,
  tarea_id         uuid references ot_tareas (id) on delete set null,
  tipo             text not null check (tipo in ('cotizacion', 'factura', 'foto')),
  momento          text check (momento in ('antes', 'durante', 'despues')),   -- fotos
  proveedor_id     uuid references proveedores (id),
  concepto         text,
  folio            text,
  fecha            date,
  subtotal         numeric check (subtotal is null or subtotal >= 0),
  iva              numeric check (iva is null or iva >= 0),
  total            numeric check (total is null or total >= 0),
  moneda           text not null default 'MXN',
  tipo_cambio      numeric not null default 1 check (tipo_cambio > 0),
  total_mxn        numeric generated always as (round(total * tipo_cambio, 2)) stored,
  uuid_cfdi        text,
  rfc_emisor       text,
  rfc_receptor     text,
  nombre_receptor  text,
  conceptos        jsonb,
  xml              text,
  archivo          text,                 -- ruta en el bucket 'taller' (PDF o imagen)
  archivo_tipo     text,
  archivo_borrado_en timestamptz,
  elegida          boolean not null default false,  -- cotizaciones
  nota             text,
  creado_por       uuid references perfiles (id) default auth.uid(),
  creado_en        timestamptz not null default now(),
  anulado_en       timestamptz,
  anulado_por      uuid references perfiles (id),
  motivo_anulacion text,
  check (tipo = 'foto' or total is not null),
  check (tipo <> 'foto' or archivo is not null)
);
create index ot_documentos_ot_idx on ot_documentos (ot_id, tipo);
create unique index ot_documentos_uuid_uq on ot_documentos (upper(uuid_cfdi))
  where uuid_cfdi is not null and anulado_en is null;

alter table ot_documentos enable row level security;
create policy lectura_taller on ot_documentos for select to authenticated using (administro_taller());
revoke insert, update, delete on ot_documentos from authenticated, anon;

-- ---------------------------------------------------------------------
-- Almacenamiento: bucket privado 'taller' (PDF e imágenes, hasta 5 MB)
--   ot/{ot_id}/{id}.pdf         cotizaciones y facturas
--   ot/{ot_id}/fotos/{id}.jpg   fotos (las ve también el personal de consulta)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('taller', 'taller', false, 5242880, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
    on conflict (id) do nothing;
    execute $p$create policy taller_subir on storage.objects for insert to authenticated
               with check (bucket_id = 'taller' and name like 'ot/%' and public.administro_taller())$p$;
    execute $p$create policy taller_ver on storage.objects for select to authenticated
               using (bucket_id = 'taller' and (public.administro_taller()
                      or (public.tengo_modulo('taller') and name like 'ot/%/fotos/%')))$p$;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Leer el XML del CFDI (3.3 o 4.0)
-- ---------------------------------------------------------------------
create or replace function _xml_cfdi(p_xml text) returns xml
language plpgsql immutable as $$
begin
  return xmlparse(document regexp_replace(coalesce(p_xml, ''), '^\uFEFF?\s*<\?xml[^>]*\?>', ''));
exception when others then
  raise exception 'El archivo no es un XML válido de factura' using errcode = 'P0001';
end $$;

create or replace function leer_cfdi(p_xml text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  x   xml;
  c   record;
  v_conceptos jsonb;
  v_prov proveedores;
  v_dup  text;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para registrar facturas');
  perform _exigir(length(coalesce(p_xml, '')) between 1 and 2000000, 'El XML está vacío o es muy grande');
  x := _xml_cfdi(p_xml);
  select * into c from xmltable('/*[local-name()="Comprobante"]' passing x columns
    version      text    path '@Version',
    tipo         text    path '@TipoDeComprobante',
    serie        text    path '@Serie',
    folio        text    path '@Folio',
    fecha        text    path '@Fecha',
    subtotal     numeric path '@SubTotal',
    descuento    numeric path '@Descuento',
    total        numeric path '@Total',
    moneda       text    path '@Moneda',
    tipo_cambio  numeric path '@TipoCambio',
    rfc_emisor   text    path '*[local-name()="Emisor"]/@Rfc',
    nombre_emisor text   path '*[local-name()="Emisor"]/@Nombre',
    rfc_receptor text    path '*[local-name()="Receptor"]/@Rfc',
    nombre_receptor text path '*[local-name()="Receptor"]/@Nombre',
    iva          numeric path '*[local-name()="Impuestos"]/@TotalImpuestosTrasladados',
    uuid         text    path '*[local-name()="Complemento"]/*[local-name()="TimbreFiscalDigital"]/@UUID');
  perform _exigir(c.total is not null, 'El XML no es una factura (CFDI): no trae el total');
  perform _exigir(c.uuid is not null, 'La factura no está timbrada (no trae el folio fiscal UUID)');
  perform _exigir(coalesce(c.tipo, 'I') = 'I',
                  'Solo se registran facturas de ingreso (tipo I). Esta es tipo ' || c.tipo || '.');

  select coalesce(jsonb_agg(jsonb_build_object('descripcion', d.descripcion, 'cantidad', d.cantidad,
                                               'unidad', d.unidad, 'clave', d.clave, 'importe', d.importe)), '[]')
    into v_conceptos
    from xmltable('/*[local-name()="Comprobante"]/*[local-name()="Conceptos"]/*[local-name()="Concepto"]'
                  passing x columns
                  descripcion text path '@Descripcion', cantidad numeric path '@Cantidad',
                  unidad text path '@Unidad', clave text path '@NoIdentificacion', importe numeric path '@Importe') d;

  select * into v_prov from proveedores where upper(trim(rfc)) = upper(trim(c.rfc_emisor));
  select o.folio::text into v_dup from ot_documentos d join ordenes_trabajo o on o.id = d.ot_id
   where upper(d.uuid_cfdi) = upper(c.uuid) and d.anulado_en is null;

  return jsonb_build_object(
    'version', c.version, 'serie', c.serie,
    'folio', nullif(concat_ws('-', nullif(c.serie, ''), nullif(c.folio, '')), ''),
    'fecha', left(c.fecha, 10), 'subtotal', c.subtotal, 'descuento', c.descuento, 'iva', c.iva,
    'total', c.total, 'moneda', coalesce(nullif(c.moneda, ''), 'MXN'),
    'tipo_cambio', case when coalesce(c.moneda, 'MXN') in ('MXN', 'XXX') then 1 else coalesce(c.tipo_cambio, 1) end,
    'rfc_emisor', upper(trim(c.rfc_emisor)), 'nombre_emisor', trim(c.nombre_emisor),
    'rfc_receptor', upper(trim(c.rfc_receptor)), 'nombre_receptor', trim(c.nombre_receptor),
    'uuid', upper(c.uuid), 'conceptos', v_conceptos,
    'proveedor_id', v_prov.id, 'proveedor', v_prov.nombre,
    'duplicada_en', case when v_dup is not null then _folio_ot(v_dup::int) end);
end $$;

-- ---------------------------------------------------------------------
-- Agregar una cotización, factura o foto
-- p: ot_id, tipo, tarea_id, momento, proveedor_id | proveedor_nombre, concepto, folio,
--    fecha, subtotal, iva, total, xml, archivo, archivo_tipo, nota
-- ---------------------------------------------------------------------
create or replace function agregar_documento_ot(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ot    uuid := (p ->> 'ot_id')::uuid;
  v_tipo  text := p ->> 'tipo';
  v_tarea uuid := nullif(p ->> 'tarea_id', '')::uuid;
  v_arch  text := _texto(p, 'archivo');
  v_xml   text := nullif(trim(coalesce(p ->> 'xml', '')), '');
  v_prov  uuid := nullif(p ->> 'proveedor_id', '')::uuid;
  v_nom   text := _texto(p, 'proveedor_nombre');
  v_cfdi  jsonb;
  v_id    uuid := coalesce(nullif(p ->> 'id', '')::uuid, gen_random_uuid());
  o       ordenes_trabajo;
  v_nuevo boolean := false;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para agregar documentos a la OT');
  perform _exigir(v_tipo in ('cotizacion', 'factura', 'foto'), 'Tipo de documento no válido');
  select * into o from ordenes_trabajo where id = v_ot;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(o.estado not in ('rechazada', 'cancelada'), 'La OT está ' || o.estado);
  perform _exigir(v_tipo <> 'foto' or o.estado <> 'liberada' or o.cerrada_en > now() - interval '30 days',
                  'La OT se cerró hace más de 30 días');
  perform _exigir(v_tarea is null or exists (select 1 from ot_tareas where id = v_tarea and ot_id = v_ot),
                  'La tarea no es de esta OT');
  perform _exigir(v_arch is null or v_arch like 'ot/' || v_ot || '/%', 'Ruta de archivo no válida');
  perform _exigir(v_tipo <> 'foto' or v_arch like 'ot/' || v_ot || '/fotos/%', 'Falta la foto');
  perform _exigir(p ->> 'momento' is null or p ->> 'momento' in ('antes', 'durante', 'despues'), 'Momento no válido');

  if v_tipo = 'foto' then
    insert into ot_documentos (id, ot_id, tarea_id, tipo, momento, archivo, archivo_tipo, nota)
    values (v_id, v_ot, v_tarea, 'foto', p ->> 'momento', v_arch, coalesce(_texto(p, 'archivo_tipo'), 'image/jpeg'),
            _texto(p, 'nota'));
    return jsonb_build_object('id', v_id);
  end if;

  if v_tipo = 'factura' and v_xml is not null then
    v_cfdi := leer_cfdi(v_xml);
    perform _exigir(v_cfdi ->> 'duplicada_en' is null,
                    'Esta factura ya está registrada en ' || coalesce(v_cfdi ->> 'duplicada_en', ''));
    v_prov := (v_cfdi ->> 'proveedor_id')::uuid;
    if v_prov is null then
      -- Proveedor nuevo: se da de alta con el nombre y RFC de la factura
      select id into v_prov from proveedores where upper(trim(nombre)) = upper(v_cfdi ->> 'nombre_emisor');
      if v_prov is null then
        insert into proveedores (nombre, rfc)
        values (coalesce(nullif(v_cfdi ->> 'nombre_emisor', ''), v_cfdi ->> 'rfc_emisor'), v_cfdi ->> 'rfc_emisor')
        returning id into v_prov;
        v_nuevo := true;
      else
        update proveedores set rfc = v_cfdi ->> 'rfc_emisor', actualizado_en = now()
         where id = v_prov and rfc is null;
      end if;
    end if;
  else
    perform _exigir(jsonb_typeof(p -> 'total') = 'number' and (p ->> 'total')::numeric > 0,
                    'Captura el total');
    if v_prov is null and v_nom is not null then
      select id into v_prov from proveedores where upper(trim(nombre)) = upper(v_nom);
      if v_prov is null then
        insert into proveedores (nombre) values (v_nom) returning id into v_prov;
        v_nuevo := true;
      end if;
    end if;
    perform _exigir(v_prov is not null, 'Elige o escribe el proveedor');
    perform _exigir(v_tipo <> 'factura' or v_arch is not null or _texto(p, 'folio') is not null,
                    'Sin XML, captura el folio o adjunta la factura (PDF o foto)');
  end if;
  perform _exigir(exists (select 1 from proveedores where id = v_prov), 'El proveedor no existe');

  insert into ot_documentos (id, ot_id, tarea_id, tipo, proveedor_id, concepto, folio, fecha, subtotal, iva, total,
                             moneda, tipo_cambio, uuid_cfdi, rfc_emisor, rfc_receptor, nombre_receptor, conceptos, xml,
                             archivo, archivo_tipo, nota)
  values (v_id, v_ot, v_tarea, v_tipo, v_prov, _texto(p, 'concepto'),
          coalesce(v_cfdi ->> 'folio', _texto(p, 'folio')),
          coalesce((v_cfdi ->> 'fecha')::date, nullif(p ->> 'fecha', '')::date, current_date),
          coalesce((v_cfdi ->> 'subtotal')::numeric, (p ->> 'subtotal')::numeric),
          coalesce((v_cfdi ->> 'iva')::numeric, (p ->> 'iva')::numeric),
          coalesce((v_cfdi ->> 'total')::numeric, (p ->> 'total')::numeric),
          coalesce(v_cfdi ->> 'moneda', 'MXN'), coalesce((v_cfdi ->> 'tipo_cambio')::numeric, 1),
          v_cfdi ->> 'uuid', v_cfdi ->> 'rfc_emisor', v_cfdi ->> 'rfc_receptor', v_cfdi ->> 'nombre_receptor',
          v_cfdi -> 'conceptos', case when v_cfdi is not null then v_xml end,
          v_arch, _texto(p, 'archivo_tipo'), _texto(p, 'nota'));

  insert into ot_historial (ot_id, estado_anterior, estado, nota)
  values (v_ot, o.estado, o.estado, case v_tipo when 'cotizacion' then 'Cotización' else 'Factura' end || ' de '
          || (select nombre from proveedores where id = v_prov) || ': $'
          || to_char((select total_mxn from ot_documentos where id = v_id), 'FM999,999,990.00'));
  perform _auditar('agregar_documento_ot', 'ot_documentos', v_id, p - 'xml');
  return jsonb_build_object('id', v_id, 'proveedor_id', v_prov, 'proveedor_nuevo', v_nuevo,
                            'total_mxn', (select total_mxn from ot_documentos where id = v_id));
end $$;

-- Marcar o desmarcar una cotización como elegida
create or replace function elegir_cotizacion(p_id uuid, p_elegida boolean) returns numeric
language plpgsql security definer set search_path = public as $$
declare v_ot uuid;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  update ot_documentos set elegida = coalesce(p_elegida, false)
   where id = p_id and tipo = 'cotizacion' and anulado_en is null
  returning ot_id into v_ot;
  perform _exigir(v_ot is not null, 'La cotización no existe');
  return (select coalesce(sum(total_mxn), 0) from ot_documentos
           where ot_id = v_ot and tipo = 'cotizacion' and elegida and anulado_en is null);
end $$;

-- Quitar un documento (queda en el historial; la foto se borra del almacenamiento)
create or replace function anular_documento_ot(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare d ot_documentos;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  select * into d from ot_documentos where id = p_id and anulado_en is null;
  perform _exigir(found, 'El documento no existe o ya se quitó');
  perform _exigir(d.tipo = 'foto' or nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo');
  update ot_documentos set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = trim(p_motivo),
                           elegida = false
   where id = p_id;
  if d.tipo <> 'foto' then
    insert into ot_historial (ot_id, estado_anterior, estado, nota)
    select d.ot_id, o.estado, o.estado,
            case d.tipo when 'cotizacion' then 'Se quitó la cotización' else 'Se quitó la factura' end
            || ' de $' || to_char(d.total_mxn, 'FM999,999,990.00') || ': ' || trim(p_motivo)
      from ordenes_trabajo o where o.id = d.ot_id;
  end if;
  perform _auditar('anular_documento_ot', 'ot_documentos', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

-- Documentos de una OT con totales. El personal de consulta solo recibe las fotos.
create or replace function documentos_ot(p_ot uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_adm boolean := administro_taller();
begin
  perform _exigir(v_adm or tengo_modulo('taller'), 'No tienes permiso');
  return jsonb_build_object(
    'documentos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', d.id, 'tipo', d.tipo, 'tarea_id', d.tarea_id, 'tarea', t.descripcion, 'momento', d.momento,
        'proveedor_id', d.proveedor_id, 'proveedor', pr.nombre, 'concepto', d.concepto, 'folio', d.folio,
        'fecha', d.fecha, 'subtotal', d.subtotal, 'iva', d.iva, 'total', d.total, 'moneda', d.moneda,
        'tipo_cambio', d.tipo_cambio, 'total_mxn', d.total_mxn, 'uuid_cfdi', d.uuid_cfdi,
        'rfc_emisor', d.rfc_emisor, 'nombre_receptor', d.nombre_receptor, 'conceptos', d.conceptos,
        'con_xml', d.xml is not null, 'archivo', case when d.archivo_borrado_en is null then d.archivo end,
        'archivo_tipo', d.archivo_tipo, 'elegida', d.elegida, 'nota', d.nota,
        'creado_en', d.creado_en, 'creado_por', pc.nombre) order by d.creado_en)
        from ot_documentos d
        left join ot_tareas t on t.id = d.tarea_id
        left join proveedores pr on pr.id = d.proveedor_id
        left join perfiles pc on pc.id = d.creado_por
       where d.ot_id = p_ot and d.anulado_en is null and (v_adm or d.tipo = 'foto')), '[]'::jsonb),
    'cotizado', case when v_adm then (select coalesce(sum(total_mxn), 0) from ot_documentos
                                        where ot_id = p_ot and tipo = 'cotizacion' and elegida and anulado_en is null) end,
    'facturado', case when v_adm then (select coalesce(sum(total_mxn), 0) from ot_documentos
                                         where ot_id = p_ot and tipo = 'factura' and anulado_en is null) end);
end $$;

-- XML guardado (para descargarlo)
create or replace function xml_factura_ot(p_id uuid) returns text
language sql stable security definer set search_path = public as $$
  select xml from ot_documentos where id = p_id and administro_taller()
$$;

-- Facturas y cotizaciones de todas las OT (reporte de gastos)
create or replace function gastos_taller(p_desde date, p_hasta date, p_tipo text default 'factura') returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', d.id, 'ot_id', d.ot_id, 'ot', _folio_ot(o.folio), 'unidad', u.numero, 'tipo', d.tipo,
      'proveedor', pr.nombre, 'rfc', coalesce(d.rfc_emisor, pr.rfc), 'concepto', d.concepto, 'folio', d.folio,
      'fecha', d.fecha, 'subtotal', d.subtotal, 'iva', d.iva, 'total', d.total, 'moneda', d.moneda,
      'total_mxn', d.total_mxn, 'uuid_cfdi', d.uuid_cfdi, 'tarea', t.descripcion, 'elegida', d.elegida,
      'archivo', d.archivo, 'archivo_tipo', d.archivo_tipo, 'con_xml', d.xml is not null)
      order by d.fecha desc, d.creado_en desc)
      from ot_documentos d
      join ordenes_trabajo o on o.id = d.ot_id
      join unidades u on u.id = o.unidad_id
      left join proveedores pr on pr.id = d.proveedor_id
      left join ot_tareas t on t.id = d.tarea_id
     where d.anulado_en is null and d.tipo = coalesce(p_tipo, 'factura')
       and d.fecha between p_desde and p_hasta), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- Limpieza de fotos (la hace la función del servidor)
-- ---------------------------------------------------------------------
create or replace function taller_fotos_por_borrar(p_limite int default 200) returns table (id uuid, ruta text)
language sql stable security definer set search_path = public as $$
  select d.id, d.archivo from ot_documentos d
    join ordenes_trabajo o on o.id = d.ot_id
   where d.tipo = 'foto' and d.archivo is not null and d.archivo_borrado_en is null
     and (d.anulado_en is not null
          or (o.cerrada_en is not null
              and o.cerrada_en < now() - make_interval(days => coalesce((ajustes_taller() ->> 'dias_fotos_ot')::int, 180))))
   limit p_limite
$$;

create or replace function marcar_taller_fotos_borradas(p_ids uuid[]) returns void
language sql security definer set search_path = public as $$
  update ot_documentos set archivo_borrado_en = now() where id = any (p_ids)
$$;

revoke execute on function _xml_cfdi(text), taller_fotos_por_borrar(int), marcar_taller_fotos_borradas(uuid[])
  from public, anon, authenticated;
grant execute on function taller_fotos_por_borrar(int), marcar_taller_fotos_borradas(uuid[]) to service_role;
revoke execute on function leer_cfdi(text), agregar_documento_ot(jsonb), elegir_cotizacion(uuid, boolean),
  anular_documento_ot(uuid, text), documentos_ot(uuid), xml_factura_ot(uuid), gastos_taller(date, date, text)
  from public, anon;
grant execute on function leer_cfdi(text), agregar_documento_ot(jsonb), elegir_cotizacion(uuid, boolean),
  anular_documento_ot(uuid, text), documentos_ot(uuid), xml_factura_ot(uuid), gastos_taller(date, date, text)
  to authenticated;
