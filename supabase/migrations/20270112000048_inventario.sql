-- =====================================================================
-- 2.14.0 · Fase 4: Inventario de refacciones
-- Catálogo, entradas (compras), salidas a OT con su costo, devoluciones,
-- ajustes por conteo, costo promedio, aviso de mínimo y reportes.
-- Lo manejan taller y admin (jefe de taller y Alexis).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------
create table if not exists refacciones (
  id             uuid primary key default gen_random_uuid(),
  codigo         text not null,                 -- número de parte o clave interna
  descripcion    text not null,
  categoria      text,
  unidad_medida  text not null default 'pieza'
                 check (unidad_medida in ('pieza', 'litro', 'galon', 'metro', 'juego', 'kit', 'cubeta', 'tambo')),
  aplica_a       text not null default 'ambos' check (aplica_a in ('tractocamion', 'caja', 'ambos')),
  marca          text,
  ubicacion      text,
  minimo         numeric not null default 0 check (minimo >= 0),
  maximo         numeric check (maximo is null or maximo >= 0),
  existencia     numeric not null default 0 check (existencia >= 0),
  costo_promedio numeric not null default 0 check (costo_promedio >= 0),
  ultimo_costo   numeric,
  proveedor_id   uuid references proveedores (id),
  notas          text,
  activo         boolean not null default true,
  avisado_minimo_en timestamptz,
  creado_en      timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  check (maximo is null or maximo >= minimo)
);
create unique index if not exists refaccion_codigo on refacciones (upper(trim(codigo)));

create table if not exists inventario_movimientos (
  id               uuid primary key default gen_random_uuid(),
  refaccion_id     uuid not null references refacciones (id),
  tipo             text not null check (tipo in ('entrada', 'salida', 'devolucion', 'ajuste')),
  cantidad         numeric not null,            -- + entra al almacén, − sale
  costo_unitario   numeric not null default 0,
  existencia_despues numeric not null,
  ot_id            uuid references ordenes_trabajo (id),
  proveedor_id     uuid references proveedores (id),
  factura          text,
  motivo           text,
  registrado_por   uuid references perfiles (id) default auth.uid(),
  creado_en        timestamptz not null default now(),
  check (cantidad <> 0)
);
create index if not exists inv_mov_refaccion on inventario_movimientos (refaccion_id, creado_en desc);
create index if not exists inv_mov_ot on inventario_movimientos (ot_id) where ot_id is not null;

alter table refacciones enable row level security;
alter table inventario_movimientos enable row level security;
drop policy if exists lectura_taller on refacciones;
drop policy if exists lectura_taller on inventario_movimientos;
create policy lectura_taller on refacciones for select to authenticated using (tengo_modulo('taller'));
create policy lectura_taller on inventario_movimientos for select to authenticated using (tengo_modulo('taller'));

-- ---------------------------------------------------------------------
-- 2. Catálogo
-- ---------------------------------------------------------------------
create or replace function guardar_refaccion(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id  uuid := nullif(p ->> 'id', '')::uuid;
  v_min numeric := coalesce(nullif(p ->> 'minimo', '')::numeric, 0);
  v_max numeric := nullif(p ->> 'maximo', '')::numeric;
  v_ini numeric := coalesce(nullif(p ->> 'existencia_inicial', '')::numeric, 0);
  v_cos numeric := nullif(p ->> 'costo_inicial', '')::numeric;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  perform _exigir(_texto(p, 'codigo') is not null, 'Escribe el número de parte o clave');
  perform _exigir(_texto(p, 'descripcion') is not null, 'Escribe la descripción');
  perform _exigir(v_min >= 0 and (v_max is null or v_max >= v_min), 'El máximo debe ser mayor o igual al mínimo');
  perform _exigir(coalesce(p ->> 'unidad_medida', 'pieza') in ('pieza', 'litro', 'galon', 'metro', 'juego', 'kit', 'cubeta', 'tambo'),
                  'Unidad de medida no válida');
  perform _exigir(coalesce(p ->> 'aplica_a', 'ambos') in ('tractocamion', 'caja', 'ambos'), 'Elige a qué aplica');
  if v_id is null then
    perform _exigir(v_ini >= 0, 'La existencia inicial no puede ser negativa');
    perform _exigir(v_ini = 0 or coalesce(v_cos, -1) >= 0, 'Pon el costo unitario de la existencia inicial');
    insert into refacciones (codigo, descripcion, categoria, unidad_medida, aplica_a, marca, ubicacion, minimo, maximo,
                             proveedor_id, notas)
    values (upper(trim(p ->> 'codigo')), _texto(p, 'descripcion'), _texto(p, 'categoria'),
            coalesce(p ->> 'unidad_medida', 'pieza'), coalesce(p ->> 'aplica_a', 'ambos'), _texto(p, 'marca'),
            _texto(p, 'ubicacion'), v_min, v_max, nullif(p ->> 'proveedor_id', '')::uuid, _texto(p, 'notas'))
    returning id into v_id;
    if v_ini > 0 then
      update refacciones set existencia = v_ini, costo_promedio = v_cos, ultimo_costo = v_cos where id = v_id;
      insert into inventario_movimientos (refaccion_id, tipo, cantidad, costo_unitario, existencia_despues, motivo)
      values (v_id, 'ajuste', v_ini, v_cos, v_ini, 'Existencia inicial');
    end if;
  else
    update refacciones set codigo = upper(trim(p ->> 'codigo')), descripcion = _texto(p, 'descripcion'),
           categoria = _texto(p, 'categoria'), unidad_medida = coalesce(p ->> 'unidad_medida', unidad_medida),
           aplica_a = coalesce(p ->> 'aplica_a', aplica_a), marca = _texto(p, 'marca'), ubicacion = _texto(p, 'ubicacion'),
           minimo = v_min, maximo = v_max, proveedor_id = nullif(p ->> 'proveedor_id', '')::uuid, notas = _texto(p, 'notas'),
           activo = coalesce((p ->> 'activo')::boolean, activo),
           avisado_minimo_en = case when existencia > v_min then null else avisado_minimo_en end,
           actualizado_en = now()
     where id = v_id;
    perform _exigir(found, 'La refacción no existe');
  end if;
  perform _auditar('guardar_refaccion', 'refacciones', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Ya existe una refacción con la clave ' || upper(trim(p ->> 'codigo')), errcode = 'P0001';
end $$;

-- ---------------------------------------------------------------------
-- 3. Movimientos
-- ---------------------------------------------------------------------
-- Aviso cuando una refacción baja del mínimo (una vez hasta que se surta)
create or replace function _aviso_minimo(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r refacciones;
begin
  select * into r from refacciones where id = p_id;
  if r.minimo > 0 and r.existencia <= r.minimo and r.avisado_minimo_en is null and r.activo then
    update refacciones set avisado_minimo_en = now() where id = p_id;
    perform _push(null, array['taller'], '📦 Refacción en el mínimo',
      r.codigo || ' · ' || left(r.descripcion, 60) || ': quedan ' || trim(to_char(r.existencia, 'FM999,990.##'))
        || ' (mínimo ' || trim(to_char(r.minimo, 'FM999,990.##')) || ')',
      jsonb_build_object('pantalla', 'inventario', 'refaccion_id', p_id));
  elsif r.existencia > r.minimo and r.avisado_minimo_en is not null then
    update refacciones set avisado_minimo_en = null where id = p_id;
  end if;
end $$;

-- Si la OT ya está terminada, el costo final se ajusta por la diferencia
create or replace function _ajustar_costo_ot_refaccion(p_ot uuid, p_delta numeric, p_texto text) returns void
language plpgsql security definer set search_path = public as $$
declare
  o       ordenes_trabajo;
  v_nuevo numeric;
begin
  select * into o from ordenes_trabajo where id = p_ot for update;
  if o.estado not in ('terminada', 'liberada') or coalesce(p_delta, 0) = 0 then
    return;
  end if;
  v_nuevo := greatest(coalesce(o.costo_final, 0) + p_delta, 0);
  update ordenes_trabajo set costo_final = v_nuevo, actualizado_en = now() where id = o.id;
  insert into ot_historial (ot_id, estado_anterior, estado, nota)
  values (o.id, o.estado, o.estado, 'Costo final actualizado por ' || p_texto || ': $'
          || to_char(coalesce(o.costo_final, 0), 'FM999,999,990.00') || ' → $' || to_char(v_nuevo, 'FM999,999,990.00'));
  if o.monto_autorizado is not null and v_nuevo > o.monto_autorizado and coalesce(o.costo_final, 0) <= o.monto_autorizado then
    perform _push(null, array['direccion'], 'Gasto de OT arriba de lo autorizado',
      _etiqueta_ot(o.id) || ': por refacciones agregadas después, el costo final es $'
        || to_char(v_nuevo, 'FM999,999,990') || ' (autorizado $' || to_char(o.monto_autorizado, 'FM999,999,990') || ').',
      jsonb_build_object('pantalla', 'ot', 'ot_id', o.id));
  end if;
end $$;

-- Entrada (compra): sube existencia y recalcula costo promedio
create or replace function entrada_refaccion(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  r      refacciones;
  v_cant numeric := nullif(p ->> 'cantidad', '')::numeric;
  v_cos  numeric := nullif(p ->> 'costo_unitario', '')::numeric;
  v_ex   numeric;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  select * into r from refacciones where id = (p ->> 'refaccion_id')::uuid for update;
  perform _exigir(r.id is not null, 'La refacción no existe');
  perform _exigir(r.activo, 'La refacción está dada de baja');
  perform _exigir(coalesce(v_cant, 0) > 0, 'La cantidad debe ser mayor a cero');
  perform _exigir(coalesce(v_cos, -1) >= 0, 'Pon el costo unitario (sin IVA)');
  v_ex := r.existencia + v_cant;
  update refacciones set existencia = v_ex,
         costo_promedio = round((r.existencia * r.costo_promedio + v_cant * v_cos) / v_ex, 4),
         ultimo_costo = v_cos,
         proveedor_id = coalesce(nullif(p ->> 'proveedor_id', '')::uuid, proveedor_id),
         actualizado_en = now()
   where id = r.id;
  insert into inventario_movimientos (refaccion_id, tipo, cantidad, costo_unitario, existencia_despues, proveedor_id, factura, motivo)
  values (r.id, 'entrada', v_cant, v_cos, v_ex, nullif(p ->> 'proveedor_id', '')::uuid, _texto(p, 'factura'), _texto(p, 'nota'));
  perform _aviso_minimo(r.id);
  perform _auditar('entrada_refaccion', 'refacciones', r.id, p);
end $$;

-- Salida a una OT (o uso general con motivo), al costo promedio
create or replace function salida_refaccion(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  r      refacciones;
  v_cant numeric := nullif(p ->> 'cantidad', '')::numeric;
  v_ot   uuid := nullif(p ->> 'ot_id', '')::uuid;
  v_est  text;
  v_ex   numeric;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  select * into r from refacciones where id = (p ->> 'refaccion_id')::uuid for update;
  perform _exigir(r.id is not null, 'La refacción no existe');
  perform _exigir(coalesce(v_cant, 0) > 0, 'La cantidad debe ser mayor a cero');
  perform _exigir(v_cant <= r.existencia, 'Solo hay ' || trim(to_char(r.existencia, 'FM999,990.##')) || ' en el almacén');
  if v_ot is not null then
    select estado into v_est from ordenes_trabajo where id = v_ot;
    perform _exigir(v_est is not null, 'La OT no existe');
    perform _exigir(v_est not in ('solicitud', 'rechazada', 'cancelada'), 'Esa OT no admite refacciones');
  else
    perform _exigir(_texto(p, 'motivo') is not null, 'Elige la OT o escribe para qué se usa');
  end if;
  v_ex := r.existencia - v_cant;
  update refacciones set existencia = v_ex, actualizado_en = now() where id = r.id;
  insert into inventario_movimientos (refaccion_id, tipo, cantidad, costo_unitario, existencia_despues, ot_id, motivo)
  values (r.id, 'salida', -v_cant, r.costo_promedio, v_ex, v_ot, _texto(p, 'motivo'));
  if v_ot is not null then
    perform _ajustar_costo_ot_refaccion(v_ot, round(v_cant * r.costo_promedio, 2), 'refacción ' || r.codigo);
  end if;
  perform _aviso_minimo(r.id);
  perform _auditar('salida_refaccion', 'refacciones', r.id, p);
end $$;

-- Devolución de una OT al almacén (no más de lo que se sacó para esa OT)
create or replace function devolver_refaccion(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  r       refacciones;
  v_cant  numeric := nullif(p ->> 'cantidad', '')::numeric;
  v_ot    uuid := (p ->> 'ot_id')::uuid;
  v_neto  numeric;
  v_costo numeric;
  v_ex    numeric;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  select * into r from refacciones where id = (p ->> 'refaccion_id')::uuid for update;
  perform _exigir(r.id is not null, 'La refacción no existe');
  perform _exigir(coalesce(v_cant, 0) > 0, 'La cantidad debe ser mayor a cero');
  select -sum(cantidad), sum(-cantidad * costo_unitario) / nullif(sum(-cantidad), 0)
    into v_neto, v_costo
    from inventario_movimientos where refaccion_id = r.id and ot_id = v_ot and tipo in ('salida', 'devolucion');
  perform _exigir(coalesce(v_neto, 0) >= v_cant,
                  'A esa OT solo se le han dado ' || trim(to_char(coalesce(v_neto, 0), 'FM999,990.##')));
  v_costo := coalesce(v_costo, r.costo_promedio);
  v_ex := r.existencia + v_cant;
  update refacciones set existencia = v_ex,
         costo_promedio = round((r.existencia * r.costo_promedio + v_cant * v_costo) / v_ex, 4),
         actualizado_en = now()
   where id = r.id;
  insert into inventario_movimientos (refaccion_id, tipo, cantidad, costo_unitario, existencia_despues, ot_id, motivo)
  values (r.id, 'devolucion', v_cant, v_costo, v_ex, v_ot, coalesce(_texto(p, 'motivo'), 'No se usó'));
  perform _ajustar_costo_ot_refaccion(v_ot, -round(v_cant * v_costo, 2), 'devolución de ' || r.codigo);
  perform _aviso_minimo(r.id);
  perform _auditar('devolver_refaccion', 'refacciones', r.id, p);
end $$;

-- Ajuste por conteo físico: la existencia queda como se contó
create or replace function ajustar_refaccion(p_id uuid, p_contado numeric, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  r refacciones;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  select * into r from refacciones where id = p_id for update;
  perform _exigir(r.id is not null, 'La refacción no existe');
  perform _exigir(p_contado is not null and p_contado >= 0, 'Escribe cuánto se contó');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo del ajuste');
  perform _exigir(p_contado <> r.existencia, 'Lo contado es igual a lo que dice el sistema: no hay nada que ajustar');
  update refacciones set existencia = p_contado, actualizado_en = now() where id = r.id;
  insert into inventario_movimientos (refaccion_id, tipo, cantidad, costo_unitario, existencia_despues, motivo)
  values (r.id, 'ajuste', p_contado - r.existencia, r.costo_promedio, p_contado, trim(p_motivo));
  perform _aviso_minimo(r.id);
  perform _auditar('ajustar_refaccion', 'refacciones', r.id,
                   jsonb_build_object('antes', r.existencia, 'contado', p_contado, 'motivo', p_motivo));
end $$;

-- ---------------------------------------------------------------------
-- 4. Consultas
-- ---------------------------------------------------------------------
create or replace function inventario_lista() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return coalesce((select jsonb_agg(x order by x.orden_estado, x.descripcion) from (
    select r.id, r.codigo, r.descripcion, r.categoria, r.unidad_medida, r.aplica_a, r.marca, r.ubicacion,
           r.minimo, r.maximo, r.existencia, r.costo_promedio, r.ultimo_costo, r.proveedor_id, pr.nombre as proveedor,
           r.notas, r.activo, round(r.existencia * r.costo_promedio, 2) as valor,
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

create or replace function kardex_refaccion(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', m.id, 'tipo', m.tipo, 'cantidad', m.cantidad, 'costo_unitario', m.costo_unitario,
      'importe', round(abs(m.cantidad) * m.costo_unitario, 2), 'existencia_despues', m.existencia_despues,
      'ot', _folio_ot(o.folio), 'ot_id', m.ot_id, 'unidad', u.numero, 'proveedor', pr.nombre, 'factura', m.factura,
      'motivo', m.motivo, 'registro', pf.nombre, 'fecha', m.creado_en) order by m.creado_en desc)
    from inventario_movimientos m
    left join ordenes_trabajo o on o.id = m.ot_id
    left join unidades u on u.id = o.unidad_id
    left join proveedores pr on pr.id = m.proveedor_id
    left join perfiles pf on pf.id = m.registrado_por
   where m.refaccion_id = p_id), '[]'::jsonb);
end $$;

create or replace function _refacciones_costo_ot(p_ot uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(round(sum(-cantidad * costo_unitario), 2), 0)
    from inventario_movimientos where ot_id = p_ot and tipo in ('salida', 'devolucion')
$$;

create or replace function refacciones_de_ot(p_ot uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(tengo_modulo('taller'), 'No tienes permiso');
  return jsonb_build_object(
    'total', _refacciones_costo_ot(p_ot),
    'lineas', coalesce((select jsonb_agg(x order by x.descripcion) from (
        select r.id as refaccion_id, r.codigo, r.descripcion, r.unidad_medida,
               -sum(m.cantidad) as cantidad, round(sum(-m.cantidad * m.costo_unitario), 2) as importe,
               max(m.creado_en) as ultima
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
         where m.ot_id = p_ot and m.tipo in ('salida', 'devolucion')
         group by r.id, r.codigo, r.descripcion, r.unidad_medida
        having sum(m.cantidad) <> 0) x), '[]'::jsonb));
end $$;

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
    'ajustes', (select coalesce(round(sum(cantidad * costo_unitario), 2), 0) from inventario_movimientos
                 where tipo = 'ajuste' and motivo <> 'Existencia inicial' and creado_en >= v_ini and creado_en < v_fin),
    'por_unidad', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select u.id as unidad_id, u.numero as unidad, u.tipo as unidad_tipo, count(distinct m.ot_id) as ots,
               round(sum(-m.cantidad * m.costo_unitario), 2) as importe
          from inventario_movimientos m join ordenes_trabajo o on o.id = m.ot_id join unidades u on u.id = o.unidad_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by u.id, u.numero, u.tipo having sum(m.cantidad) <> 0) x), '[]'::jsonb),
    'mas_usadas', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select r.codigo, r.descripcion, r.unidad_medida, -sum(m.cantidad) as cantidad,
               round(sum(-m.cantidad * m.costo_unitario), 2) as importe
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by r.codigo, r.descripcion, r.unidad_medida having sum(m.cantidad) <> 0
         order by 5 desc limit 20) x), '[]'::jsonb),
    'sin_movimiento', coalesce((select jsonb_agg(x order by x.valor desc) from (
        select r.codigo, r.descripcion, r.existencia, round(r.existencia * r.costo_promedio, 2) as valor,
               (select max(m.creado_en) from inventario_movimientos m where m.refaccion_id = r.id
                  and m.tipo in ('salida', 'devolucion')) as ultima_salida
          from refacciones r
         where r.activo and r.existencia > 0
           and not exists (select 1 from inventario_movimientos m where m.refaccion_id = r.id
                             and m.tipo in ('salida', 'devolucion') and m.creado_en > now() - interval '90 days')) x), '[]'::jsonb),
    'por_comprar', coalesce((select jsonb_agg(x order by x.descripcion) from (
        select r.codigo, r.descripcion, r.unidad_medida, r.existencia, r.minimo, r.maximo, pr.nombre as proveedor,
               r.ultimo_costo, greatest(coalesce(r.maximo, r.minimo * 2) - r.existencia, 0) as sugerido
          from refacciones r left join proveedores pr on pr.id = r.proveedor_id
         where r.activo and r.existencia <= r.minimo and r.minimo > 0) x), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- 5. Panel de taller: refacciones agotadas o en el mínimo
-- ---------------------------------------------------------------------
do $$
declare v_def text;
begin
  select pg_get_functiondef('panel_taller()'::regprocedure) into v_def;
  if position('refacciones_minimo' in v_def) = 0 then
    v_def := replace(v_def, '''tanque_nivel'', round(_nivel_tanque_diesel(), 0),',
      '''refacciones_minimo'', (select count(*) from refacciones where activo and minimo > 0 and existencia <= minimo),
      ''tanque_nivel'', round(_nivel_tanque_diesel(), 0),');
    execute v_def;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 6. Permisos
-- ---------------------------------------------------------------------
revoke execute on function _aviso_minimo(uuid), _ajustar_costo_ot_refaccion(uuid, numeric, text), _refacciones_costo_ot(uuid)
  from public, anon, authenticated;
revoke execute on function guardar_refaccion(jsonb), entrada_refaccion(jsonb), salida_refaccion(jsonb),
  devolver_refaccion(jsonb), ajustar_refaccion(uuid, numeric, text), inventario_lista(), kardex_refaccion(uuid),
  refacciones_de_ot(uuid), reporte_inventario(date, date) from public, anon;
grant execute on function guardar_refaccion(jsonb), entrada_refaccion(jsonb), salida_refaccion(jsonb),
  devolver_refaccion(jsonb), ajustar_refaccion(uuid, numeric, text), inventario_lista(), kardex_refaccion(uuid),
  refacciones_de_ot(uuid), reporte_inventario(date, date) to authenticated;
