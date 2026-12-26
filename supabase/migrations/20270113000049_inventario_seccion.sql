-- =====================================================================
-- 2.15.0 · Inventario como sección propia
-- Folios (E- entrada, S- vale de salida, A- ajuste/conteo), compras y vales
-- con varios renglones, quién recibe, conteo físico por lote, lista de
-- movimientos, panel del inventario y reportes más completos.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Folio por movimiento (un lote comparte folio) y quién recibe
-- ---------------------------------------------------------------------
create sequence if not exists inventario_folio;
alter table inventario_movimientos add column if not exists folio bigint;
alter table inventario_movimientos add column if not exists recibe text;
alter table refacciones add column if not exists ultimo_conteo timestamptz;
create index if not exists inv_mov_folio on inventario_movimientos (folio);
create index if not exists inv_mov_fecha on inventario_movimientos (creado_en desc);

update inventario_movimientos m set folio = x.n
  from (select id, nextval('inventario_folio') as n from inventario_movimientos where folio is null order by creado_en, id) x
 where x.id = m.id;

-- Dentro de un lote (compra, vale o conteo) todos los renglones llevan el
-- mismo folio; un movimiento suelto toma uno nuevo.
create or replace function _folio_movimiento() returns trigger
language plpgsql as $$
begin
  if new.folio is null then
    new.folio := coalesce(nullif(current_setting('stx.folio_inv', true), '')::bigint, nextval('inventario_folio'));
  end if;
  if new.recibe is null then
    new.recibe := nullif(current_setting('stx.recibe_inv', true), '');
  end if;
  return new;
end $$;
drop trigger if exists folio_movimiento on inventario_movimientos;
create trigger folio_movimiento before insert on inventario_movimientos
  for each row execute function _folio_movimiento();

create or replace function _folio_inv(p_tipo text, p_folio bigint) returns text
language sql immutable as $$
  select case p_tipo when 'entrada' then 'E-' when 'salida' then 'S-' when 'devolucion' then 'D-' else 'A-' end
         || lpad(p_folio::text, 6, '0')
$$;

-- ---------------------------------------------------------------------
-- 2. Compra con varios renglones (una factura)
-- ---------------------------------------------------------------------
create or replace function entrada_compra(p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_folio bigint := nextval('inventario_folio');
  l       jsonb;
  i       int := 0;
  v_cod   text;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  perform _exigir(jsonb_typeof(p -> 'lineas') = 'array' and jsonb_array_length(p -> 'lineas') > 0, 'Agrega al menos una refacción');
  perform set_config('stx.folio_inv', v_folio::text, true);
  for l in select * from jsonb_array_elements(p -> 'lineas') loop
    i := i + 1;
    select codigo into v_cod from refacciones where id = (l ->> 'refaccion_id')::uuid;
    begin
      perform entrada_refaccion(jsonb_build_object(
        'refaccion_id', l ->> 'refaccion_id', 'cantidad', l -> 'cantidad', 'costo_unitario', l -> 'costo_unitario',
        'proveedor_id', p ->> 'proveedor_id', 'factura', p ->> 'factura', 'nota', p ->> 'nota'));
    exception when others then
      raise exception using message = 'Renglón ' || i || coalesce(' (' || v_cod || ')', '') || ': ' || sqlerrm, errcode = 'P0001';
    end;
  end loop;
  perform set_config('stx.folio_inv', '', true);
  return _folio_inv('entrada', v_folio);
end $$;

-- ---------------------------------------------------------------------
-- 3. Vale de salida con varios renglones (a una OT o uso general)
-- ---------------------------------------------------------------------
create or replace function salida_vale(p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_folio bigint := nextval('inventario_folio');
  l       jsonb;
  i       int := 0;
  v_cod   text;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  perform _exigir(jsonb_typeof(p -> 'lineas') = 'array' and jsonb_array_length(p -> 'lineas') > 0, 'Agrega al menos una refacción');
  perform set_config('stx.folio_inv', v_folio::text, true);
  perform set_config('stx.recibe_inv', coalesce(_texto(p, 'recibe'), ''), true);
  for l in select * from jsonb_array_elements(p -> 'lineas') loop
    i := i + 1;
    select codigo into v_cod from refacciones where id = (l ->> 'refaccion_id')::uuid;
    begin
      perform salida_refaccion(jsonb_build_object(
        'refaccion_id', l ->> 'refaccion_id', 'cantidad', l -> 'cantidad',
        'ot_id', p ->> 'ot_id', 'motivo', p ->> 'motivo'));
    exception when others then
      raise exception using message = 'Renglón ' || i || coalesce(' (' || v_cod || ')', '') || ': ' || sqlerrm, errcode = 'P0001';
    end;
  end loop;
  perform set_config('stx.folio_inv', '', true);
  perform set_config('stx.recibe_inv', '', true);
  return _folio_inv('salida', v_folio);
end $$;

-- ---------------------------------------------------------------------
-- 4. Conteo físico de varias refacciones
-- ---------------------------------------------------------------------
create or replace function conteo_inventario(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_folio  bigint := nextval('inventario_folio');
  l        jsonb;
  r        refacciones;
  v_cont   numeric;
  v_aj     int := 0;
  v_igual  int := 0;
  v_valor  numeric := 0;
  v_motivo text := coalesce(_texto(p, 'motivo'), 'Conteo físico');
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  perform _exigir(jsonb_typeof(p -> 'lineas') = 'array' and jsonb_array_length(p -> 'lineas') > 0, 'No hay nada contado');
  perform set_config('stx.folio_inv', v_folio::text, true);
  for l in select * from jsonb_array_elements(p -> 'lineas') loop
    v_cont := nullif(l ->> 'contado', '')::numeric;
    continue when v_cont is null;
    select * into r from refacciones where id = (l ->> 'refaccion_id')::uuid;
    perform _exigir(r.id is not null, 'Una refacción del conteo ya no existe');
    perform _exigir(v_cont >= 0, r.codigo || ': lo contado no puede ser negativo');
    if v_cont <> r.existencia then
      v_valor := v_valor + (v_cont - r.existencia) * r.costo_promedio;
      perform ajustar_refaccion(r.id, v_cont, v_motivo);
      v_aj := v_aj + 1;
    else
      v_igual := v_igual + 1;
    end if;
    update refacciones set ultimo_conteo = now() where id = r.id;
  end loop;
  perform set_config('stx.folio_inv', '', true);
  return jsonb_build_object('folio', case when v_aj > 0 then _folio_inv('ajuste', v_folio) end,
                            'ajustadas', v_aj, 'sin_diferencia', v_igual, 'valor_diferencia', round(v_valor, 2));
end $$;

-- Un ajuste suelto también cuenta como conteo de esa refacción
create or replace function _conteo_al_ajustar() returns trigger
language plpgsql as $$
begin
  if new.tipo = 'ajuste' then
    update refacciones set ultimo_conteo = now() where id = new.refaccion_id;
  end if;
  return null;
end $$;
drop trigger if exists conteo_al_ajustar on inventario_movimientos;
create trigger conteo_al_ajustar after insert on inventario_movimientos
  for each row execute function _conteo_al_ajustar();

-- ---------------------------------------------------------------------
-- 5. Lista de movimientos
-- ---------------------------------------------------------------------
create or replace function movimientos_inventario(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  v_fin timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  perform _exigir(p_hasta - p_desde <= 370, 'Elige un periodo de un año o menos');
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', m.id, 'folio', _folio_inv(m.tipo, m.folio), 'tipo', m.tipo, 'refaccion_id', r.id, 'codigo', r.codigo,
      'descripcion', r.descripcion, 'categoria', r.categoria, 'unidad_medida', r.unidad_medida,
      'cantidad', m.cantidad, 'costo_unitario', m.costo_unitario, 'importe', round(m.cantidad * m.costo_unitario, 2),
      'existencia_despues', m.existencia_despues, 'ot', _folio_ot(o.folio), 'ot_id', m.ot_id, 'unidad', u.numero,
      'unidad_tipo', u.tipo, 'proveedor', pr.nombre, 'factura', m.factura, 'motivo', m.motivo, 'recibe', m.recibe,
      'registro', pf.nombre, 'fecha', m.creado_en) order by m.creado_en desc, r.descripcion)
    from inventario_movimientos m
    join refacciones r on r.id = m.refaccion_id
    left join ordenes_trabajo o on o.id = m.ot_id
    left join unidades u on u.id = o.unidad_id
    left join proveedores pr on pr.id = m.proveedor_id
    left join perfiles pf on pf.id = m.registrado_por
   where m.creado_en >= v_ini and m.creado_en < v_fin), '[]'::jsonb);
end $$;

-- El kárdex también lleva folio y quién recibió
create or replace function kardex_refaccion(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', m.id, 'folio', _folio_inv(m.tipo, m.folio), 'tipo', m.tipo, 'cantidad', m.cantidad,
      'costo_unitario', m.costo_unitario, 'importe', round(abs(m.cantidad) * m.costo_unitario, 2),
      'existencia_despues', m.existencia_despues, 'ot', _folio_ot(o.folio), 'ot_id', m.ot_id, 'unidad', u.numero,
      'proveedor', pr.nombre, 'factura', m.factura, 'motivo', m.motivo, 'recibe', m.recibe, 'registro', pf.nombre,
      'fecha', m.creado_en) order by m.creado_en desc)
    from inventario_movimientos m
    left join ordenes_trabajo o on o.id = m.ot_id
    left join unidades u on u.id = o.unidad_id
    left join proveedores pr on pr.id = m.proveedor_id
    left join perfiles pf on pf.id = m.registrado_por
   where m.refaccion_id = p_id), '[]'::jsonb);
end $$;

-- La lista del almacén agrega cuándo se contó por última vez
create or replace function inventario_lista() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return coalesce((select jsonb_agg(x order by x.orden_estado, x.descripcion) from (
    select r.id, r.codigo, r.descripcion, r.categoria, r.unidad_medida, r.aplica_a, r.marca, r.ubicacion,
           r.minimo, r.maximo, r.existencia, r.costo_promedio, r.ultimo_costo, r.proveedor_id, pr.nombre as proveedor,
           r.notas, r.activo, round(r.existencia * r.costo_promedio, 2) as valor, r.ultimo_conteo,
           (select -coalesce(sum(m.cantidad), 0) from inventario_movimientos m
             where m.refaccion_id = r.id and m.tipo in ('salida', 'devolucion') and m.creado_en > now() - interval '90 days')
             as consumo_90,
           (select max(m.creado_en) from inventario_movimientos m where m.refaccion_id = r.id) as ultimo_movimiento,
           case when not r.activo then 'baja'
                when r.existencia = 0 then 'agotada'
                when r.existencia <= r.minimo then 'minimo'
                when r.maximo is not null and r.existencia > r.maximo then 'exceso'
                else 'ok' end as estado,
           case when not r.activo then 9 when r.existencia = 0 then 1 when r.existencia <= r.minimo then 2
                when r.maximo is not null and r.existencia > r.maximo then 4 else 3 end as orden_estado,
           greatest(coalesce(r.maximo, r.minimo * 2) - r.existencia, 0) as sugerido_comprar
      from refacciones r left join proveedores pr on pr.id = r.proveedor_id) x), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- 6. Panel del inventario (pantalla principal de la sección)
-- ---------------------------------------------------------------------
create or replace function panel_inventario() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_mes timestamptz := date_trunc('month', now() at time zone 'America/Matamoros') at time zone 'America/Matamoros';
  v_hoy timestamptz := date_trunc('day', now() at time zone 'America/Matamoros') at time zone 'America/Matamoros';
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return jsonb_build_object(
    'cifras', jsonb_build_object(
      'valor', (select coalesce(round(sum(existencia * costo_promedio), 2), 0) from refacciones where activo),
      'refacciones', (select count(*) from refacciones where activo),
      'agotadas', (select count(*) from refacciones where activo and existencia = 0),
      'minimo', (select count(*) from refacciones where activo and minimo > 0 and existencia > 0 and existencia <= minimo),
      'exceso', (select count(*) from refacciones where activo and maximo is not null and existencia > maximo),
      'sin_conteo', (select count(*) from refacciones where activo
                       and coalesce(ultimo_conteo, creado_en) < now() - interval '30 days'),
      'compras_mes', (select coalesce(round(sum(cantidad * costo_unitario), 2), 0) from inventario_movimientos
                       where tipo = 'entrada' and creado_en >= v_mes),
      'consumo_mes', (select coalesce(round(sum(-cantidad * costo_unitario), 2), 0) from inventario_movimientos
                       where tipo in ('salida', 'devolucion') and creado_en >= v_mes),
      'ajustes_mes', (select coalesce(round(sum(cantidad * costo_unitario), 2), 0) from inventario_movimientos
                       where tipo = 'ajuste' and motivo <> 'Existencia inicial' and creado_en >= v_mes),
      'vales_hoy', (select count(distinct folio) from inventario_movimientos where tipo = 'salida' and creado_en >= v_hoy),
      'entradas_hoy', (select count(distinct folio) from inventario_movimientos where tipo = 'entrada' and creado_en >= v_hoy)),
    'por_surtir', coalesce((select jsonb_agg(x order by x.existencia = 0 desc, x.descripcion) from (
        select r.id, r.codigo, r.descripcion, r.unidad_medida, r.existencia, r.minimo, r.maximo,
               greatest(coalesce(r.maximo, r.minimo * 2) - r.existencia, 0) as sugerido, pr.nombre as proveedor
          from refacciones r left join proveedores pr on pr.id = r.proveedor_id
         where r.activo and r.minimo > 0 and r.existencia <= r.minimo
         order by r.existencia = 0 desc, r.descripcion limit 10) x), '[]'::jsonb),
    'ultimos', coalesce((select jsonb_agg(x order by x.fecha desc) from (
        select _folio_inv(m.tipo, m.folio) as folio, m.tipo, max(m.creado_en) as fecha, count(*) as renglones,
               round(sum(abs(m.cantidad) * m.costo_unitario), 2) as importe,
               max(_folio_ot(o.folio)) as ot, max(u.numero) as unidad, max(pr.nombre) as proveedor,
               max(m.factura) as factura, max(m.recibe) as recibe, max(m.motivo) as motivo,
               (array_agg(r.descripcion order by r.descripcion))[1] as primera
          from inventario_movimientos m
          join refacciones r on r.id = m.refaccion_id
          left join ordenes_trabajo o on o.id = m.ot_id
          left join unidades u on u.id = o.unidad_id
          left join proveedores pr on pr.id = m.proveedor_id
         group by m.tipo, m.folio
         order by max(m.creado_en) desc limit 8) x), '[]'::jsonb),
    'top_unidades', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select u.numero as unidad, u.tipo as unidad_tipo, round(sum(-m.cantidad * m.costo_unitario), 2) as importe
          from inventario_movimientos m join ordenes_trabajo o on o.id = m.ot_id join unidades u on u.id = o.unidad_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_mes
         group by u.numero, u.tipo having sum(m.cantidad) <> 0
         order by 3 desc limit 5) x), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- 7. Reporte del periodo (más desglose)
-- ---------------------------------------------------------------------
create or replace function reporte_inventario(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  v_fin timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  return jsonb_build_object(
    'valor_almacen', (select coalesce(round(sum(existencia * costo_promedio), 2), 0) from refacciones where activo),
    'refacciones', (select count(*) from refacciones where activo),
    'agotadas', (select count(*) from refacciones where activo and existencia = 0),
    'en_minimo', (select count(*) from refacciones where activo and existencia > 0 and existencia <= minimo),
    'entradas', (select coalesce(round(sum(cantidad * costo_unitario), 2), 0) from inventario_movimientos
                  where tipo = 'entrada' and creado_en >= v_ini and creado_en < v_fin),
    'salidas', (select coalesce(round(sum(-cantidad * costo_unitario), 2), 0) from inventario_movimientos
                 where tipo in ('salida', 'devolucion') and creado_en >= v_ini and creado_en < v_fin),
    'salidas_ot', (select coalesce(round(sum(-cantidad * costo_unitario), 2), 0) from inventario_movimientos
                 where tipo in ('salida', 'devolucion') and ot_id is not null and creado_en >= v_ini and creado_en < v_fin),
    'ajustes', (select coalesce(round(sum(cantidad * costo_unitario), 2), 0) from inventario_movimientos
                 where tipo = 'ajuste' and motivo <> 'Existencia inicial' and creado_en >= v_ini and creado_en < v_fin),
    'vales', (select count(distinct folio) from inventario_movimientos
               where tipo = 'salida' and creado_en >= v_ini and creado_en < v_fin),
    'compras', (select count(distinct folio) from inventario_movimientos
               where tipo = 'entrada' and creado_en >= v_ini and creado_en < v_fin),
    'por_dia', case when p_hasta - p_desde <= 92 then coalesce((select jsonb_agg(x order by x.dia) from (
        select d::date as dia,
               coalesce((select round(sum(m.cantidad * m.costo_unitario), 2) from inventario_movimientos m
                          where m.tipo = 'entrada' and (m.creado_en at time zone 'America/Matamoros')::date = d::date), 0) as entradas,
               coalesce((select round(sum(-m.cantidad * m.costo_unitario), 2) from inventario_movimientos m
                          where m.tipo in ('salida', 'devolucion') and (m.creado_en at time zone 'America/Matamoros')::date = d::date), 0) as salidas
          from generate_series(p_desde, p_hasta, interval '1 day') d) x), '[]'::jsonb) end,
    'por_unidad', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select u.id as unidad_id, u.numero as unidad, u.tipo as unidad_tipo, count(distinct m.ot_id) as ots,
               round(sum(-m.cantidad * m.costo_unitario), 2) as importe
          from inventario_movimientos m join ordenes_trabajo o on o.id = m.ot_id join unidades u on u.id = o.unidad_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by u.id, u.numero, u.tipo having sum(m.cantidad) <> 0) x), '[]'::jsonb),
    'por_categoria', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select coalesce(r.categoria, 'Sin categoría') as categoria, round(sum(-m.cantidad * m.costo_unitario), 2) as importe,
               count(distinct r.id) as refacciones
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by 1 having sum(m.cantidad) <> 0) x), '[]'::jsonb),
    'por_proveedor', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select coalesce(pr.nombre, 'Sin proveedor') as proveedor, count(distinct m.folio) as compras,
               round(sum(m.cantidad * m.costo_unitario), 2) as importe
          from inventario_movimientos m left join proveedores pr on pr.id = m.proveedor_id
         where m.tipo = 'entrada' and m.creado_en >= v_ini and m.creado_en < v_fin
         group by 1) x), '[]'::jsonb),
    'mas_usadas', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select r.codigo, r.descripcion, r.unidad_medida, -sum(m.cantidad) as cantidad,
               round(sum(-m.cantidad * m.costo_unitario), 2) as importe
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by r.codigo, r.descripcion, r.unidad_medida having sum(m.cantidad) <> 0
         order by 5 desc limit 20) x), '[]'::jsonb),
    'ajustes_lista', coalesce((select jsonb_agg(x order by x.fecha desc) from (
        select _folio_inv(m.tipo, m.folio) as folio, r.codigo, r.descripcion, m.cantidad,
               round(m.cantidad * m.costo_unitario, 2) as importe, m.motivo, pf.nombre as registro, m.creado_en as fecha
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
          left join perfiles pf on pf.id = m.registrado_por
         where m.tipo = 'ajuste' and m.motivo <> 'Existencia inicial' and m.creado_en >= v_ini and m.creado_en < v_fin) x), '[]'::jsonb),
    'sin_movimiento', coalesce((select jsonb_agg(x order by x.valor desc) from (
        select r.codigo, r.descripcion, r.existencia, round(r.existencia * r.costo_promedio, 2) as valor,
               (select max(m.creado_en) from inventario_movimientos m where m.refaccion_id = r.id
                  and m.tipo in ('salida', 'devolucion')) as ultima_salida
          from refacciones r
         where r.activo and r.existencia > 0
           and not exists (select 1 from inventario_movimientos m where m.refaccion_id = r.id
                             and m.tipo in ('salida', 'devolucion') and m.creado_en > now() - interval '90 days')) x), '[]'::jsonb),
    'por_comprar', coalesce((select jsonb_agg(x order by x.proveedor nulls last, x.descripcion) from (
        select r.codigo, r.descripcion, r.unidad_medida, r.existencia, r.minimo, r.maximo, pr.nombre as proveedor,
               r.ultimo_costo, greatest(coalesce(r.maximo, r.minimo * 2) - r.existencia, 0) as sugerido,
               round(greatest(coalesce(r.maximo, r.minimo * 2) - r.existencia, 0) * coalesce(r.ultimo_costo, r.costo_promedio), 2)
                 as costo_estimado
          from refacciones r left join proveedores pr on pr.id = r.proveedor_id
         where r.activo and r.existencia <= r.minimo and r.minimo > 0) x), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- 8. Permisos
-- ---------------------------------------------------------------------
revoke execute on function _folio_movimiento(), _conteo_al_ajustar() from public, anon, authenticated;
revoke execute on function entrada_compra(jsonb), salida_vale(jsonb), conteo_inventario(jsonb),
  movimientos_inventario(date, date), panel_inventario() from public, anon;
grant execute on function entrada_compra(jsonb), salida_vale(jsonb), conteo_inventario(jsonb),
  movimientos_inventario(date, date), panel_inventario() to authenticated;
