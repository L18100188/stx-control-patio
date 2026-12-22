-- =====================================================================
-- Correcciones de la prueba de la 2.4
--
--  1. Diésel con rendimiento bajo: mientras la unidad esté retenida, la
--     carga no se marca como revisada ni se anula. RH revisa con el
--     operador y taller libera en "Unidades retenidas"; al liberar, la
--     carga queda revisada con la nota de la liberación.
--  2. OT para unidades de otras líneas (servicio que se cobra): solo
--     línea, tipo y número de la unidad (el mismo catálogo que usa
--     caseta). Lleva el monto a cobrar y si ya se cobró.
--  3. Editar cotizaciones y facturas después de agregarlas.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Diésel y retención
-- ---------------------------------------------------------------------
create or replace function revisar_carga_diesel(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'Solo taller revisa las cargas de diésel');
  perform _exigir(not exists (select 1 from retenciones_taller where carga_id = p_id and liberada_en is null),
                  'La unidad está retenida por esta carga: RH revisa con el operador y taller la libera en Unidades retenidas');
  perform _exigir(nullif(trim(coalesce(p_nota, '')), '') is not null, 'Escribe qué se revisó');
  update diesel_cargas set revisada_por = auth.uid(), revisada_en = now(), nota_revision = trim(p_nota)
   where id = p_id and anulada_en is null;
  perform _exigir(found, 'La carga no existe');
  perform _auditar('revisar_carga_diesel', 'diesel_cargas', p_id, jsonb_build_object('nota', p_nota));
end $$;

create or replace function anular_carga_diesel(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v_folio int;
begin
  perform _exigir(administro_taller(), 'Solo taller anula cargas de diésel');
  perform _exigir(not exists (select 1 from retenciones_taller where carga_id = p_id and liberada_en is null),
                  'La unidad está retenida por esta carga: no se anula. Taller la libera en Unidades retenidas cuando RH lo indique');
  perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo');
  perform pg_advisory_xact_lock(hashtext('diesel_cargas'));
  select folio into v_folio from diesel_cargas where id = p_id and anulada_en is null;
  perform _exigir(v_folio is not null, 'La carga no existe o ya está anulada');
  perform _exigir(not exists (select 1 from diesel_cargas where anulada_en is null and folio > v_folio),
                  'Solo se puede anular la última carga. Anula primero las que siguen.');
  update diesel_cargas set anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = trim(p_motivo) where id = p_id;
  perform _auditar('anular_carga_diesel', 'diesel_cargas', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

create or replace function liberar_retencion_taller(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_unidad uuid;
  v_carga  uuid;
  v_num    text;
begin
  perform _exigir(administro_taller(), 'Solo taller, la directora o el administrador liberan la unidad');
  perform _exigir(nullif(trim(coalesce(p_nota, '')), '') is not null, 'Escribe por qué se libera');
  update retenciones_taller
     set liberada_en = now(), liberada_por = auth.uid(), nota_liberacion = trim(p_nota)
   where id = p_id and liberada_en is null
  returning unidad_id, carga_id into v_unidad, v_carga;
  perform _exigir(v_unidad is not null, 'La retención no existe o ya se liberó');
  -- La carga que la retuvo queda revisada con la nota de la liberación
  update diesel_cargas set revisada_por = auth.uid(), revisada_en = now(),
                           nota_revision = 'Unidad liberada: ' || trim(p_nota)
   where id = v_carga and revisada_en is null;
  select numero into v_num from unidades where id = v_unidad;
  perform _push(null, array['caseta', 'taller'], '🔓 Unidad ' || v_num || ' liberada',
    'Taller liberó la unidad: ya puede salir.', jsonb_build_object('pantalla', 'retenciones', 'unidad_id', v_unidad));
  perform _auditar('liberar_retencion_taller', 'retenciones_taller', p_id, jsonb_build_object('nota', p_nota));
end $$;

create or replace function retenciones_taller_lista(p_activas boolean default true) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.creado_en desc), '[]'::jsonb) from (
    select r.id, r.unidad_id, u.numero as unidad_numero, r.motivo, r.creado_en, r.liberada_en, r.carga_id,
           r.nota_liberacion, pl.nombre as liberada_por, c.folio, c.rendimiento, c.km_recorridos, c.litros,
           o.nombre as operador
      from retenciones_taller r
      join unidades u on u.id = r.unidad_id
      left join v_diesel_cargas c on c.id = r.carga_id
      left join operadores o on o.id = c.operador_id
      left join perfiles pl on pl.id = r.liberada_por
     where mi_rol() is not null
       and (case when p_activas then r.liberada_en is null else r.liberada_en is not null end)
     order by r.creado_en desc
     limit 200) x
$$;

-- ---------------------------------------------------------------------
-- 2. OT para unidades de otras líneas
-- ---------------------------------------------------------------------
alter table ordenes_trabajo
  add column cliente_empresa_id uuid references empresas (id),  -- línea a la que se cobra
  add column cobro_monto  numeric check (cobro_monto is null or cobro_monto >= 0),
  add column cobrada_en   timestamptz,
  add column cobrada_por  uuid references perfiles (id),
  add column cobro_nota   text;

create or replace function crear_ot(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id      uuid;
  v_unidad  uuid := nullif(p ->> 'unidad_id', '')::uuid;
  v_linea   uuid := nullif(p ->> 'linea_externa_id', '')::uuid;
  v_abierta int;
  v_folio   int;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para crear órdenes de trabajo');
  if v_linea is not null then
    -- Unidad de otra línea: solo línea, tipo y número
    perform _exigir(exists (select 1 from empresas where id = v_linea), 'Elige la línea');
    perform _exigir(v_linea is distinct from nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid,
                    'Esa es la línea de STX: elige la unidad en la lista de unidades de STX');
    perform _exigir(p ->> 'tipo_unidad' in ('tractocamion', 'caja'), 'Elige si es tracto o caja');
    v_unidad := _obtener_unidad((p ->> 'tipo_unidad')::tipo_unidad, p ->> 'numero_unidad', v_linea);
  else
    perform _exigir(exists (select 1 from unidades where id = v_unidad and propia and baja_en is null),
                    'Elige una unidad de STX activa');
  end if;
  select folio into v_abierta from ordenes_trabajo where unidad_id = v_unidad and _ot_abierta(estado);
  perform _exigir(v_abierta is null, 'La unidad ya tiene abierta la ' || _folio_ot(v_abierta)
                                     || '. Agrega lo nuevo como tarea en esa OT.');
  perform _exigir(_texto(p, 'falla') is not null, 'Describe la falla o el trabajo a realizar');

  perform pg_advisory_xact_lock(hashtext('folio_ot'));
  select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
    into v_folio from ordenes_trabajo;

  insert into ordenes_trabajo (folio, unidad_id, km, origen, prioridad, tipo, sistema, falla, puede_rodar, estado,
                               cliente_empresa_id)
  values (v_folio, v_unidad, (p ->> 'km')::numeric, 'taller',
          coalesce(_texto(p, 'prioridad'), 'normal'), coalesce(_texto(p, 'tipo'), 'correctiva'),
          _texto(p, 'sistema'), _texto(p, 'falla'), (p ->> 'puede_rodar')::boolean, 'diagnostico', v_linea)
  returning id into v_id;
  insert into ot_historial (ot_id, estado, nota)
  values (v_id, 'diagnostico', case when v_linea is null then 'OT creada por taller'
                                    else 'OT creada por taller (servicio a ' || (select nombre from empresas where id = v_linea) || ')' end);

  -- El kilometraje de la OT actualiza el de la unidad de STX si es mayor
  if v_linea is null then
    update unidades set km_actual = (p ->> 'km')::numeric, km_actualizado_en = now()
     where id = v_unidad and (p ->> 'km') is not null
       and (km_actual is null or km_actual < (p ->> 'km')::numeric);
  end if;

  perform _auditar('crear_ot', 'ordenes_trabajo', v_id, p);
  return v_id;
end $$;

-- Monto a cobrar a la otra línea y si ya se cobró
create or replace function registrar_cobro_ot(p_id uuid, p_monto numeric, p_cobrada boolean, p_nota text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(o.cliente_empresa_id is not null, 'Esta OT no es de otra línea');
  perform _exigir(o.estado not in ('rechazada', 'cancelada'), 'La OT está ' || o.estado);
  perform _exigir(p_monto is not null and p_monto >= 0, 'Escribe el monto a cobrar');
  perform _exigir(not coalesce(p_cobrada, false) or o.estado in ('terminada', 'liberada'),
                  'Se marca como cobrada cuando la OT ya está terminada');
  update ordenes_trabajo set
    cobro_monto = p_monto,
    cobro_nota  = coalesce(nullif(trim(coalesce(p_nota, '')), ''), cobro_nota),
    cobrada_en  = case when coalesce(p_cobrada, false) then coalesce(cobrada_en, now()) end,
    cobrada_por = case when coalesce(p_cobrada, false) then coalesce(cobrada_por, auth.uid()) end,
    actualizado_en = now()
  where id = p_id;
  insert into ot_historial (ot_id, estado_anterior, estado, nota)
  values (p_id, o.estado, o.estado, case when coalesce(p_cobrada, false) and o.cobrada_en is null
                                         then 'Cobrada: $' else 'Monto a cobrar: $' end
                                    || to_char(p_monto, 'FM999,999,990.00'));
  perform _auditar('registrar_cobro_ot', 'ordenes_trabajo', p_id,
                   jsonb_build_object('monto', p_monto, 'cobrada', p_cobrada, 'nota', p_nota));
end $$;

-- Servicios a otras líneas (por cobrar y cobrados)
create or replace function servicios_externos(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'ot_id', o.id, 'ot', _folio_ot(o.folio), 'linea', e.nombre, 'unidad', u.numero, 'unidad_tipo', u.tipo,
      'falla', o.falla, 'estado', o.estado, 'creado_en', o.creado_en, 'terminada_en', o.terminada_en,
      'costo_final', o.costo_final, 'cobro_monto', o.cobro_monto, 'cobrada_en', o.cobrada_en, 'cobro_nota', o.cobro_nota,
      'facturado', (select coalesce(sum(total_mxn), 0) from ot_documentos d
                     where d.ot_id = o.id and d.tipo = 'factura' and d.anulado_en is null))
      order by (o.cobrada_en is not null), o.creado_en desc)
      from ordenes_trabajo o
      join empresas e on e.id = o.cliente_empresa_id
      join unidades u on u.id = o.unidad_id
     where o.estado not in ('rechazada', 'cancelada')
       and (o.cobrada_en is null or o.creado_en::date between p_desde and p_hasta)), '[]'::jsonb);
end $$;

create or replace view v_ordenes_trabajo as
select o.id, o.folio, _folio_ot(o.folio) as folio_texto, o.unidad_id, u.tipo as unidad_tipo, u.numero as unidad_numero,
       u.marca, u.modelo, o.km, o.origen, o.prioridad, o.tipo, o.sistema, o.falla, o.puede_rodar, o.diagnostico,
       o.trabajo_realizado, o.externo, o.proveedor_id, pr.nombre as proveedor,
       o.costo_estimado, o.costo_final, o.monto_autorizado, o.estado, o.motivo,
       _requiere_direccion(greatest(coalesce(o.costo_final, 0), coalesce(o.costo_estimado, 0)), o.externo)
         as requiere_direccion,
       o.autorizada_por, pa.nombre as autorizada_por_nombre, o.autorizada_en,
       o.terminada_en, o.liberada_en, o.cerrada_en, o.creado_por, pc.nombre as creado_por_nombre, o.creado_en,
       o.actualizado_en,
       extract(day from (coalesce(o.cerrada_en, now()) - o.creado_en))::int as dias_abierta,
       coalesce(tt.total, 0) as tareas_total,
       coalesce(tt.aprobadas, 0) as tareas_aprobadas,
       coalesce(tt.por_revisar, 0) as tareas_por_revisar,
       coalesce(tt.en_curso, 0) as tareas_en_curso,
       coalesce(tt.libres, 0) as tareas_libres,
       o.cliente_empresa_id, ce.nombre as cliente, o.cobro_monto, o.cobrada_en, o.cobro_nota
  from ordenes_trabajo o
  join unidades u on u.id = o.unidad_id
  left join proveedores pr on pr.id = o.proveedor_id
  left join perfiles pa on pa.id = o.autorizada_por
  left join perfiles pc on pc.id = o.creado_por
  left join empresas ce on ce.id = o.cliente_empresa_id
  left join lateral (
    select count(*) filter (where estado <> 'cancelada') as total,
           count(*) filter (where estado = 'aprobada') as aprobadas,
           count(*) filter (where estado = 'por_revisar') as por_revisar,
           count(*) filter (where estado = 'en_curso') as en_curso,
           count(*) filter (where estado = 'libre') as libres
      from ot_tareas where ot_id = o.id
  ) tt on true;
alter view v_ordenes_trabajo set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 3. Editar cotizaciones y facturas
--    p: id, proveedor_id | proveedor_nombre, concepto, total, folio, fecha, tarea_id, nota,
--       archivo, archivo_tipo. De una factura con XML solo cambian concepto, tarea, nota y archivo.
-- ---------------------------------------------------------------------
create or replace function editar_documento_ot(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  d      ot_documentos;
  v_prov uuid := nullif(p ->> 'proveedor_id', '')::uuid;
  v_nom  text := _texto(p, 'proveedor_nombre');
  v_tarea uuid := nullif(p ->> 'tarea_id', '')::uuid;
  v_arch text := _texto(p, 'archivo');
  v_total numeric;
  v_estado text;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  select * into d from ot_documentos where id = (p ->> 'id')::uuid and anulado_en is null for update;
  perform _exigir(found, 'El documento no existe o ya se quitó');
  perform _exigir(d.tipo in ('cotizacion', 'factura'), 'Solo se editan cotizaciones y facturas');
  select estado into v_estado from ordenes_trabajo where id = d.ot_id;
  perform _exigir(v_estado not in ('rechazada', 'cancelada'), 'La OT está ' || v_estado);
  perform _exigir(v_tarea is null or exists (select 1 from ot_tareas where id = v_tarea and ot_id = d.ot_id),
                  'La tarea no es de esta OT');
  perform _exigir(v_arch is null or v_arch like 'ot/' || d.ot_id || '/%', 'Ruta de archivo no válida');

  if d.xml is null then
    if v_prov is null and v_nom is not null then
      select id into v_prov from proveedores where upper(trim(nombre)) = upper(v_nom);
      if v_prov is null then
        insert into proveedores (nombre) values (v_nom) returning id into v_prov;
      end if;
    end if;
    if p ? 'total' then
      perform _exigir(jsonb_typeof(p -> 'total') = 'number' and (p ->> 'total')::numeric > 0, 'Captura el total');
      v_total := (p ->> 'total')::numeric;
    end if;
  end if;

  update ot_documentos set
    proveedor_id = case when d.xml is null then coalesce(v_prov, proveedor_id) else proveedor_id end,
    total        = case when d.xml is null then coalesce(v_total, total) else total end,
    folio        = case when d.xml is null and p ? 'folio' then _texto(p, 'folio') else folio end,
    fecha        = case when d.xml is null and nullif(p ->> 'fecha', '') is not null then (p ->> 'fecha')::date else fecha end,
    concepto     = case when p ? 'concepto' then _texto(p, 'concepto') else concepto end,
    nota         = case when p ? 'nota' then _texto(p, 'nota') else nota end,
    tarea_id     = case when p ? 'tarea_id' then v_tarea else tarea_id end,
    archivo      = coalesce(v_arch, archivo),
    archivo_tipo = case when v_arch is not null then _texto(p, 'archivo_tipo') else archivo_tipo end
  where id = d.id;

  if v_total is not null and v_total <> d.total then
    insert into ot_historial (ot_id, estado_anterior, estado, nota)
    values (d.ot_id, v_estado, v_estado,
            case d.tipo when 'cotizacion' then 'Cotización' else 'Factura' end || ' corregida: $'
            || to_char(d.total, 'FM999,999,990.00') || ' → $' || to_char(v_total, 'FM999,999,990.00'));
  end if;
  perform _auditar('editar_documento_ot', 'ot_documentos', d.id, p);
end $$;

revoke execute on function registrar_cobro_ot(uuid, numeric, boolean, text), servicios_externos(date, date),
  editar_documento_ot(jsonb) from public, anon;
grant execute on function registrar_cobro_ot(uuid, numeric, boolean, text), servicios_externos(date, date),
  editar_documento_ot(jsonb) to authenticated;
