-- =====================================================================
-- 2.16.0 · Facturas: OT y almacén sin contar doble
--
--  * Factura de una OT: cada concepto se puede mandar al almacén (lo que
--    sobró o se compró de más). Entra a existencias a su costo sin IVA y
--    se descuenta del costo de la OT con su parte de IVA. Se puede
--    regresar si fue un error.
--  * Entrada de compra con XML: lee los conceptos y cada uno se liga a
--    una refacción. La siguiente vez lo recuerda por proveedor y clave.
--  * Candado: un mismo folio fiscal no se registra en una OT y en una
--    entrada de compra.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas y columnas
-- ---------------------------------------------------------------------
create table if not exists inventario_facturas (
  id            uuid primary key default gen_random_uuid(),
  folio         bigint not null,                -- folio de la entrada (E-)
  uuid_cfdi     text,
  proveedor_id  uuid references proveedores (id),
  folio_factura text,
  fecha         date,
  subtotal      numeric,
  iva           numeric,
  total         numeric,
  moneda        text not null default 'MXN',
  tipo_cambio   numeric not null default 1,
  conceptos     jsonb,
  xml           text,
  creado_por    uuid references perfiles (id) default auth.uid(),
  creado_en     timestamptz not null default now()
);
create unique index if not exists inventario_facturas_uuid on inventario_facturas (upper(uuid_cfdi)) where uuid_cfdi is not null;
alter table inventario_facturas enable row level security;
drop policy if exists lectura_taller on inventario_facturas;
create policy lectura_taller on inventario_facturas for select to authenticated using (administro_taller());

create table if not exists refaccion_equivalencias (
  proveedor_id   uuid not null references proveedores (id) on delete cascade,
  clave          text not null,
  refaccion_id   uuid not null references refacciones (id) on delete cascade,
  factor         numeric not null default 1 check (factor > 0),   -- unidades del almacén por unidad de la factura
  actualizado_en timestamptz not null default now(),
  primary key (proveedor_id, clave)
);
alter table refaccion_equivalencias enable row level security;
drop policy if exists lectura_taller on refaccion_equivalencias;
create policy lectura_taller on refaccion_equivalencias for select to authenticated using (tengo_modulo('taller'));

alter table inventario_movimientos add column if not exists documento_id uuid references ot_documentos (id);
alter table inventario_movimientos add column if not exists concepto int;
alter table inventario_movimientos add column if not exists importe_ot numeric;  -- efecto en el costo de la OT (+ suma, − resta)
create index if not exists inv_mov_documento on inventario_movimientos (documento_id, concepto) where documento_id is not null;

-- ---------------------------------------------------------------------
-- 2. leer_cfdi: descuento por concepto y candado con las entradas de compra
-- ---------------------------------------------------------------------
do $$
declare v_def text; v_nuevo text;
begin
  select pg_get_functiondef('leer_cfdi(text)'::regprocedure) into v_def;
  if position('inventario_facturas' in v_def) = 0 then
    v_nuevo := replace(v_def,
      'importe numeric path ''@Importe'') d;',
      'importe numeric path ''@Importe'', descuento numeric path ''@Descuento'', valor_unitario numeric path ''@ValorUnitario'') d;');
    v_nuevo := replace(v_nuevo,
      '''unidad'', d.unidad, ''clave'', d.clave, ''importe'', d.importe)',
      '''unidad'', d.unidad, ''clave'', d.clave, ''importe'', d.importe, ''descuento'', d.descuento, ''valor_unitario'', d.valor_unitario)');
    v_nuevo := replace(v_nuevo,
      '''duplicada_en'', case when v_dup is not null then _folio_ot(v_dup::int) end);',
      '''duplicada_en'', case when v_dup is not null then _folio_ot(v_dup::int)
                         else (select ''la entrada de compra '' || _folio_inv(''entrada'', f.folio) from inventario_facturas f
                                where upper(f.uuid_cfdi) = upper(c.uuid) limit 1) end);');
    if v_nuevo = v_def or position('inventario_facturas' in v_nuevo) = 0 or position('valor_unitario' in v_nuevo) = 0 then
      raise exception 'No se pudo actualizar leer_cfdi';
    end if;
    execute v_nuevo;
  end if;
end $$;

-- documentos_ot: cuánto de cada factura se mandó al almacén
do $$
declare v_def text; v_nuevo text;
begin
  select pg_get_functiondef('documentos_ot(uuid)'::regprocedure) into v_def;
  if position('al_almacen' in v_def) = 0 then
    v_nuevo := replace(v_def, '''con_xml'', d.xml is not null,',
      '''con_xml'', d.xml is not null, ''con_conceptos'', jsonb_array_length(coalesce(d.conceptos, ''[]''::jsonb)) > 0,
        ''al_almacen'', (select -sum(m.importe_ot) from inventario_movimientos m where m.documento_id = d.id),');
    if v_nuevo = v_def then
      raise exception 'No se pudo actualizar documentos_ot';
    end if;
    execute v_nuevo;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 3. Ayudantes
-- ---------------------------------------------------------------------
create or replace function _clave_concepto(c jsonb) returns text
language sql immutable as $$
  select upper(trim(coalesce(nullif(trim(c ->> 'clave'), ''), c ->> 'descripcion', '')))
$$;

create or replace function _neto_concepto(c jsonb) returns numeric
language sql immutable as $$
  select greatest(coalesce((c ->> 'importe')::numeric, 0) - coalesce((c ->> 'descuento')::numeric, 0), 0)
$$;

create or replace function _guardar_equivalencia(p_prov uuid, p_clave text, p_ref uuid, p_factor numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_prov is null or coalesce(p_clave, '') = '' or p_ref is null or coalesce(p_factor, 0) <= 0 then
    return;
  end if;
  insert into refaccion_equivalencias (proveedor_id, clave, refaccion_id, factor)
  values (p_prov, p_clave, p_ref, round(p_factor, 6))
  on conflict (proveedor_id, clave) do update
    set refaccion_id = excluded.refaccion_id, factor = excluded.factor, actualizado_en = now();
end $$;

-- Proveedor de un CFDI leído (lo da de alta si no existe)
create or replace function _proveedor_de_cfdi(v_cfdi jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_prov uuid := nullif(v_cfdi ->> 'proveedor_id', '')::uuid;
begin
  if v_prov is not null then
    return v_prov;
  end if;
  select id into v_prov from proveedores where upper(trim(nombre)) = upper(v_cfdi ->> 'nombre_emisor');
  if v_prov is null then
    insert into proveedores (nombre, rfc)
    values (coalesce(nullif(v_cfdi ->> 'nombre_emisor', ''), v_cfdi ->> 'rfc_emisor'), v_cfdi ->> 'rfc_emisor')
    returning id into v_prov;
  else
    update proveedores set rfc = v_cfdi ->> 'rfc_emisor', actualizado_en = now() where id = v_prov and rfc is null;
  end if;
  return v_prov;
end $$;

-- Sugerencia de refacción para cada concepto (por lo aprendido o por la clave)
create or replace function sugerir_refacciones(p_proveedor uuid, p_conceptos jsonb, p_tipo_cambio numeric default 1)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'indice', c.i - 1, 'descripcion', c.v ->> 'descripcion', 'clave', c.v ->> 'clave',
             'cantidad', (c.v ->> 'cantidad')::numeric, 'unidad', c.v ->> 'unidad',
             'neto_mxn', round(_neto_concepto(c.v) * coalesce(p_tipo_cambio, 1), 2),
             'refaccion_id', r.id, 'codigo', r.codigo, 'refaccion', r.descripcion, 'unidad_medida', r.unidad_medida,
             'existencia', r.existencia, 'factor', coalesce(e.factor, 1),
             'cantidad_almacen', round(coalesce((c.v ->> 'cantidad')::numeric, 0) * coalesce(e.factor, 1), 4),
             'aprendida', e.refaccion_id is not null)
           order by c.i)
      from jsonb_array_elements(coalesce(p_conceptos, '[]'::jsonb)) with ordinality c(v, i)
      left join refaccion_equivalencias e on e.proveedor_id = p_proveedor and e.clave = _clave_concepto(c.v)
      left join lateral (select * from refacciones x
                          where x.activo and (x.id = e.refaccion_id
                             or (e.refaccion_id is null and upper(x.codigo) = upper(trim(c.v ->> 'clave'))))
                          limit 1) r on true), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- 4. Costo de refacciones de la OT (incluye lo que se mandó al almacén)
-- ---------------------------------------------------------------------
create or replace function _refacciones_costo_ot(p_ot uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(round(sum(coalesce(importe_ot, -cantidad * costo_unitario)), 2), 0)
    from inventario_movimientos
   where ot_id = p_ot and (tipo in ('salida', 'devolucion') or (tipo = 'entrada' and documento_id is not null))
$$;

create or replace function refacciones_de_ot(p_ot uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(tengo_modulo('taller'), 'No tienes permiso');
  return jsonb_build_object(
    'total', _refacciones_costo_ot(p_ot),
    'lineas', coalesce((select jsonb_agg(x order by x.origen, x.descripcion) from (
        select r.id as refaccion_id, r.codigo, r.descripcion, r.unidad_medida,
               case when m.documento_id is null then 'almacen' else 'factura' end as origen,
               case when m.documento_id is null then -sum(m.cantidad) else sum(m.cantidad) end as cantidad,
               round(sum(coalesce(m.importe_ot, -m.cantidad * m.costo_unitario)), 2) as importe,
               max(m.creado_en) as ultima
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
         where m.ot_id = p_ot and (m.tipo in ('salida', 'devolucion') or (m.tipo = 'entrada' and m.documento_id is not null))
         group by r.id, r.codigo, r.descripcion, r.unidad_medida, (m.documento_id is null)
        having sum(m.cantidad) <> 0) x), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- 5. Factura de OT: mandar conceptos al almacén y regresarlos
-- ---------------------------------------------------------------------
create or replace function _factor_ot_factura(d ot_documentos) returns numeric
language sql stable as $$
  -- reparte IVA, retenciones y descuentos de la factura en proporción a cada concepto
  select case when s.neto > 0 then d.total_mxn / s.neto else 1 end
    from (select sum(_neto_concepto(c)) * d.tipo_cambio as neto from jsonb_array_elements(coalesce(d.conceptos, '[]'::jsonb)) c) s
$$;

create or replace function almacen_de_factura(p_documento uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  d  ot_documentos;
  o  ordenes_trabajo;
  f  numeric;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  select * into d from ot_documentos where id = p_documento and tipo = 'factura' and anulado_en is null;
  perform _exigir(d.id is not null, 'La factura no existe o se quitó');
  select * into o from ordenes_trabajo where id = d.ot_id;
  f := _factor_ot_factura(d);
  return jsonb_build_object(
    'documento_id', d.id, 'ot_id', d.ot_id, 'ot', _folio_ot(o.folio), 'estado_ot', o.estado,
    'proveedor_id', d.proveedor_id, 'proveedor', (select nombre from proveedores where id = d.proveedor_id),
    'folio', d.folio, 'total_mxn', d.total_mxn, 'tipo_cambio', d.tipo_cambio, 'factor_ot', round(f, 6),
    'conceptos', coalesce((
      select jsonb_agg(s.v || jsonb_build_object(
               'importe_ot', round((s.v ->> 'neto_mxn')::numeric * f, 2),
               'enviado', (select jsonb_build_object('refaccion_id', r.id, 'codigo', r.codigo, 'descripcion', r.descripcion,
                                                     'unidad_medida', r.unidad_medida, 'cantidad', sum(m.cantidad),
                                                     'importe', -sum(m.importe_ot),
                                                     'folio', _folio_inv('entrada', max(m.folio)))
                             from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
                            where m.documento_id = d.id and m.concepto = (s.v ->> 'indice')::int
                            group by r.id, r.codigo, r.descripcion, r.unidad_medida
                           having sum(m.cantidad) > 0))
             order by (s.v ->> 'indice')::int)
        from jsonb_array_elements(sugerir_refacciones(d.proveedor_id, d.conceptos, d.tipo_cambio)) s(v)), '[]'::jsonb));
end $$;

create or replace function factura_al_almacen(p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare
  d       ot_documentos;
  o       ordenes_trabajo;
  r       refacciones;
  l       jsonb;
  c       jsonb;
  v_i     int;
  v_cant  numeric;
  v_fac   numeric;
  v_neto  numeric;
  v_costo numeric;
  v_ot    numeric;
  v_ex    numeric;
  v_total numeric := 0;
  v_folio bigint := nextval('inventario_folio');
  f       numeric;
  n       int := 0;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  select * into d from ot_documentos where id = (p ->> 'documento_id')::uuid and tipo = 'factura' and anulado_en is null for update;
  perform _exigir(d.id is not null, 'La factura no existe o se quitó');
  perform _exigir(jsonb_array_length(coalesce(d.conceptos, '[]'::jsonb)) > 0,
                  'La factura no trae conceptos (solo las que tienen XML se pueden mandar al almacén)');
  select * into o from ordenes_trabajo where id = d.ot_id;
  perform _exigir(o.estado not in ('rechazada', 'cancelada'), 'La OT está ' || o.estado);
  perform _exigir(jsonb_typeof(p -> 'lineas') = 'array' and jsonb_array_length(p -> 'lineas') > 0, 'Elige al menos un concepto');
  f := _factor_ot_factura(d);
  for l in select * from jsonb_array_elements(p -> 'lineas') loop
    v_i := (l ->> 'concepto')::int;
    c := d.conceptos -> v_i;
    perform _exigir(c is not null, 'Concepto no válido');
    perform _exigir(coalesce((select sum(cantidad) from inventario_movimientos where documento_id = d.id and concepto = v_i), 0) = 0,
                    'El concepto "' || left(c ->> 'descripcion', 40) || '" ya se mandó al almacén');
    select * into r from refacciones where id = (l ->> 'refaccion_id')::uuid for update;
    perform _exigir(r.id is not null and r.activo, 'Elige una refacción activa para "' || left(c ->> 'descripcion', 40) || '"');
    -- cuántas de las que trae la factura van al almacén (todas si no se dice) y en qué cantidad del almacén
    v_fac := coalesce(nullif(l ->> 'cantidad_factura', '')::numeric, (c ->> 'cantidad')::numeric);
    perform _exigir(coalesce(v_fac, 0) > 0 and v_fac <= coalesce((c ->> 'cantidad')::numeric, v_fac),
                    'De "' || left(c ->> 'descripcion', 40) || '" la factura trae '
                    || trim(to_char((c ->> 'cantidad')::numeric, 'FM999,990.####')));
    v_cant := coalesce(nullif(l ->> 'cantidad', '')::numeric, v_fac);
    perform _exigir(coalesce(v_cant, 0) > 0, 'La cantidad de "' || left(c ->> 'descripcion', 40) || '" debe ser mayor a cero');
    v_neto := round(_neto_concepto(c) * d.tipo_cambio * v_fac / coalesce(nullif((c ->> 'cantidad')::numeric, 0), v_fac), 2);
    v_costo := round(v_neto / v_cant, 4);
    v_ot := round(v_neto * f, 2);
    v_ex := r.existencia + v_cant;
    update refacciones set existencia = v_ex,
           costo_promedio = round((r.existencia * r.costo_promedio + v_cant * v_costo) / v_ex, 4),
           ultimo_costo = v_costo, proveedor_id = coalesce(d.proveedor_id, proveedor_id), actualizado_en = now()
     where id = r.id;
    insert into inventario_movimientos (refaccion_id, tipo, cantidad, costo_unitario, existencia_despues, ot_id, proveedor_id,
                                        factura, motivo, folio, documento_id, concepto, importe_ot)
    values (r.id, 'entrada', v_cant, v_costo, v_ex, d.ot_id, d.proveedor_id, d.folio,
            'De la factura de la ' || _folio_ot(o.folio), v_folio, d.id, v_i, -v_ot);
    perform _guardar_equivalencia(d.proveedor_id, _clave_concepto(c), r.id, v_cant / v_fac);
    perform _aviso_minimo(r.id);
    v_total := v_total + v_ot;
    n := n + 1;
  end loop;
  insert into ot_historial (ot_id, estado_anterior, estado, nota)
  values (d.ot_id, o.estado, o.estado, n || ' concepto' || case when n = 1 then '' else 's' end
          || ' de la factura ' || coalesce(d.folio, '') || ' al almacén (' || _folio_inv('entrada', v_folio)
          || '): se descuentan $' || to_char(v_total, 'FM999,999,990.00') || ' del costo de la OT');
  update ordenes_trabajo set actualizado_en = now() where id = d.ot_id;
  perform _ajustar_costo_ot_refaccion(d.ot_id, -v_total, 'conceptos de factura al almacén');
  perform _auditar('factura_al_almacen', 'ot_documentos', d.id, p);
  return _folio_inv('entrada', v_folio);
end $$;

create or replace function regresar_del_almacen(p_documento uuid, p_concepto int) returns void
language plpgsql security definer set search_path = public as $$
declare
  d      ot_documentos;
  o      ordenes_trabajo;
  r      refacciones;
  v_cant numeric;
  v_costo numeric;
  v_ot   numeric;
  v_ex   numeric;
  v_ref  uuid;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  select * into d from ot_documentos where id = p_documento;
  perform _exigir(d.id is not null, 'La factura no existe');
  select refaccion_id, sum(cantidad), sum(importe_ot) into v_ref, v_cant, v_ot
    from inventario_movimientos where documento_id = d.id and concepto = p_concepto group by refaccion_id
   having sum(cantidad) > 0 limit 1;
  perform _exigir(v_ref is not null, 'Ese concepto no está en el almacén');
  select * into r from refacciones where id = v_ref for update;
  perform _exigir(r.existencia >= v_cant,
                  'Ya se usaron piezas de este concepto: en el almacén quedan ' || trim(to_char(r.existencia, 'FM999,990.##'))
                  || ' y entraron ' || trim(to_char(v_cant, 'FM999,990.##')));
  select costo_unitario into v_costo from inventario_movimientos
   where documento_id = d.id and concepto = p_concepto and cantidad > 0 order by creado_en desc limit 1;
  select * into o from ordenes_trabajo where id = d.ot_id;
  v_ex := r.existencia - v_cant;
  update refacciones set existencia = v_ex,
         costo_promedio = case when v_ex > 0 then greatest(round((r.existencia * r.costo_promedio - v_cant * v_costo) / v_ex, 4), 0)
                               else r.costo_promedio end,
         actualizado_en = now()
   where id = r.id;
  insert into inventario_movimientos (refaccion_id, tipo, cantidad, costo_unitario, existencia_despues, ot_id, proveedor_id,
                                      factura, motivo, documento_id, concepto, importe_ot)
  values (r.id, 'entrada', -v_cant, v_costo, v_ex, d.ot_id, d.proveedor_id, d.folio,
          'Se regresó a la ' || _folio_ot(o.folio) || ' (no iba al almacén)', d.id, p_concepto, -v_ot);
  insert into ot_historial (ot_id, estado_anterior, estado, nota)
  values (d.ot_id, o.estado, o.estado, 'Se regresó del almacén ' || r.codigo || ' de la factura ' || coalesce(d.folio, '')
          || ': el costo de la OT vuelve a sumar $' || to_char(-v_ot, 'FM999,999,990.00'));
  update ordenes_trabajo set actualizado_en = now() where id = d.ot_id;
  perform _ajustar_costo_ot_refaccion(d.ot_id, -v_ot, 'concepto regresado del almacén');
  perform _aviso_minimo(r.id);
  perform _auditar('regresar_del_almacen', 'ot_documentos', d.id, jsonb_build_object('concepto', p_concepto));
end $$;

-- No se quita una factura de la OT si tiene conceptos en el almacén
create or replace function _factura_con_almacen() returns trigger
language plpgsql as $$
begin
  if new.anulado_en is not null and old.anulado_en is null
     and exists (select 1 from inventario_movimientos where documento_id = new.id
                  group by concepto having sum(cantidad) > 0) then
    raise exception using message = 'Esta factura tiene conceptos en el almacén. Primero regrésalos (en el detalle de la factura).',
                          errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists factura_con_almacen on ot_documentos;
create trigger factura_con_almacen before update of anulado_en on ot_documentos
  for each row execute function _factura_con_almacen();

-- ---------------------------------------------------------------------
-- 6. Entrada de compra con XML
-- ---------------------------------------------------------------------
create or replace function entrada_compra(p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_folio bigint := nextval('inventario_folio');
  l       jsonb;
  i       int := 0;
  v_cod   text;
  v_xml   text := nullif(trim(coalesce(p ->> 'xml', '')), '');
  v_cfdi  jsonb;
  v_prov  uuid := nullif(p ->> 'proveedor_id', '')::uuid;
  v_fact  text := _texto(p, 'factura');
  c       jsonb;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  perform _exigir(jsonb_typeof(p -> 'lineas') = 'array' and jsonb_array_length(p -> 'lineas') > 0, 'Agrega al menos una refacción');
  if v_xml is not null then
    v_cfdi := leer_cfdi(v_xml);
    perform _exigir(v_cfdi ->> 'duplicada_en' is null, 'Esta factura ya está registrada en ' || coalesce(v_cfdi ->> 'duplicada_en', ''));
    v_prov := _proveedor_de_cfdi(v_cfdi);
    v_fact := coalesce(v_cfdi ->> 'folio', v_fact);
    insert into inventario_facturas (folio, uuid_cfdi, proveedor_id, folio_factura, fecha, subtotal, iva, total, moneda,
                                     tipo_cambio, conceptos, xml)
    values (v_folio, v_cfdi ->> 'uuid', v_prov, v_fact, (v_cfdi ->> 'fecha')::date, (v_cfdi ->> 'subtotal')::numeric,
            (v_cfdi ->> 'iva')::numeric, (v_cfdi ->> 'total')::numeric, v_cfdi ->> 'moneda',
            (v_cfdi ->> 'tipo_cambio')::numeric, v_cfdi -> 'conceptos', v_xml);
  end if;
  perform set_config('stx.folio_inv', v_folio::text, true);
  for l in select * from jsonb_array_elements(p -> 'lineas') loop
    i := i + 1;
    select codigo into v_cod from refacciones where id = (l ->> 'refaccion_id')::uuid;
    begin
      perform entrada_refaccion(jsonb_build_object(
        'refaccion_id', l ->> 'refaccion_id', 'cantidad', l -> 'cantidad', 'costo_unitario', l -> 'costo_unitario',
        'proveedor_id', v_prov, 'factura', v_fact, 'nota', p ->> 'nota'));
    exception when others then
      raise exception using message = 'Renglón ' || i || coalesce(' (' || v_cod || ')', '') || ': ' || sqlerrm, errcode = 'P0001';
    end;
    if v_cfdi is not null and l ? 'concepto' then
      c := v_cfdi -> 'conceptos' -> ((l ->> 'concepto')::int);
      if c is not null then
        perform _guardar_equivalencia(v_prov, _clave_concepto(c), (l ->> 'refaccion_id')::uuid,
                                      (l ->> 'cantidad')::numeric / nullif((c ->> 'cantidad')::numeric, 0));
      end if;
    end if;
  end loop;
  perform set_config('stx.folio_inv', '', true);
  return _folio_inv('entrada', v_folio);
end $$;

-- XML de una entrada de compra (para descargarlo)
create or replace function xml_factura_compra(p_folio bigint) returns text
language sql stable security definer set search_path = public as $$
  select xml from inventario_facturas where folio = p_folio and administro_taller()
$$;

-- ---------------------------------------------------------------------
-- 7. Permisos
-- ---------------------------------------------------------------------
revoke execute on function _guardar_equivalencia(uuid, text, uuid, numeric), _proveedor_de_cfdi(jsonb),
  _factura_con_almacen(), _factor_ot_factura(ot_documentos) from public, anon, authenticated;
revoke execute on function sugerir_refacciones(uuid, jsonb, numeric), almacen_de_factura(uuid), factura_al_almacen(jsonb),
  regresar_del_almacen(uuid, int), xml_factura_compra(bigint) from public, anon;
grant execute on function sugerir_refacciones(uuid, jsonb, numeric), almacen_de_factura(uuid), factura_al_almacen(jsonb),
  regresar_del_almacen(uuid, int), xml_factura_compra(bigint) to authenticated;
