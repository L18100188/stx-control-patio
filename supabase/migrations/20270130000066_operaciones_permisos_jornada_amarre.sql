-- 3.6.0: jornada por rango, operadores de operaciones, altas para supervisor,
-- equipo de amarre, quién crea servicios STX y LAYOUT PENDING bloqueado sin asignación.

-- Operadores que trabajan para STX en operaciones (los demás no salen en jornada ni para asignar)
alter table operadores add column if not exists opera_stx boolean not null default false;
update operadores o set opera_stx = true
 where not o.opera_stx and o.activo and (
       exists (select 1 from ops_movimientos m where m.operador_id = o.id or m.operador2_id = o.id)
    or exists (select 1 from ops_jornadas j where j.operador_id = o.id)
    or exists (select 1 from asignaciones_operador a where a.operador_id = o.id and a.hasta is null));

-- Equipo de amarre que debe llevar la unidad: {"bandas": 2, "gatas": 1, ...}
alter table ops_movimientos add column if not exists amarre jsonb;

-- Crean servicios STX: servicio a cliente, supervisor, manager y admin
create or replace function _ops_crea_stx() returns boolean
language sql stable security definer set search_path = public as $$
  select _ops_superviso() or _ops_servicio()
$$;

-- Servicio a cliente "puro" (no opera ningún área): no asigna ni captura trompos
create or replace function _ops_solo_servicio() returns boolean
language sql stable security definer set search_path = public as $$
  select _ops_servicio() and cardinality(coalesce(_ops_areas(), '{}')) = 0
$$;


create or replace function guardar_unidad(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id       uuid := (p ->> 'id')::uuid;
  v_tipo     tipo_unidad;
  v_numero   text := upper(_texto(p, 'numero'));
  v_emp      uuid := nullif(p ->> 'empresa_id', '')::uuid;
  v_propia   uuid := nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid;
  v_linea    uuid;
  v_servicio text := coalesce(_texto(p, 'servicio'), 'nacional');
begin
  perform _exigir(administro_taller() or _ops_superviso(), 'No tienes permiso para dar de alta unidades');
  perform _exigir(v_numero is not null, 'Escribe el número económico');
  begin
    v_tipo := (p ->> 'tipo')::tipo_unidad;
  exception when others then
    v_tipo := null;
  end;
  perform _exigir(v_tipo is not null, 'Indica si es tracto o caja');
  perform _exigir(v_servicio in ('nacional', 'b1_transfer'), 'Elige si es nacional o B1/transfer');
  perform _exigir(v_emp is null or v_emp = any(_lineas_caseta()), 'Elige una de las líneas de caseta');
  if v_id is not null then
    perform _exigir(exists (select 1 from unidades where id = v_id), 'La unidad no existe');
    v_linea := coalesce(v_emp, (select empresa_id from unidades where id = v_id), v_propia);
  else
    v_linea := coalesce(v_emp, v_propia);
    -- Ya pasó por caseta con ese número y línea (o sin línea): es la misma unidad
    select id into v_id from unidades
     where tipo = v_tipo and upper(trim(numero)) = v_numero and (empresa_id = v_linea or empresa_id is null)
     order by (empresa_id = v_linea) desc nulls last, propia desc limit 1;
  end if;
  perform _exigir(not exists (select 1 from unidades where tipo = v_tipo and upper(trim(numero)) = v_numero
                                and empresa_id is not distinct from v_linea and id is distinct from v_id),
                  'Ya existe la unidad ' || v_numero || ' en esa línea');

  if v_id is null then
    insert into unidades (tipo, numero, empresa_id, propia)
    values (v_tipo, v_numero, v_linea, true) returning id into v_id;
  end if;

  update unidades set
    tipo               = v_tipo,
    numero             = v_numero,
    propia             = true,
    empresa_id         = v_linea,
    servicio           = v_servicio,
    placas             = upper(_texto(p, 'placas')),
    vin                = upper(_texto(p, 'vin')),
    marca              = _texto(p, 'marca'),
    modelo             = _texto(p, 'modelo'),
    anio               = (p ->> 'anio')::int,
    motor              = _texto(p, 'motor'),
    transmision        = _texto(p, 'transmision'),
    capacidad_tanque_l = (p ->> 'capacidad_tanque_l')::numeric,
    fecha_compra       = (p ->> 'fecha_compra')::date,
    notas              = _texto(p, 'notas'),
    km_actual          = coalesce((p ->> 'km_actual')::numeric, km_actual),
    km_actualizado_en  = case when (p ->> 'km_actual') is not null
                                and (p ->> 'km_actual')::numeric is distinct from km_actual
                              then now() else km_actualizado_en end,
    actualizado_en     = now()
  where id = v_id;

  perform _auditar('guardar_unidad', 'unidades', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Ya existe la unidad ' || v_numero || ' en esa línea', errcode = 'P0001';
end $$;

create or replace function guardar_operador(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_nombre text := _texto(p, 'nombre');
  v_num    text := upper(_texto(p, 'numero_empleado'));
  v_emp    uuid := nullif(p ->> 'empresa_id', '')::uuid;
  v_tipo   text := coalesce(_texto(p, 'tipo_operador'), 'nacional');
  v_rfc    text := upper(replace(_texto(p, 'rfc'), ' ', ''));
  v_cruza  boolean;
begin
  perform _exigir(administro_taller() or _ops_superviso(), 'No tienes permiso para dar de alta operadores');
  perform _exigir(v_nombre is not null, 'Escribe el nombre del operador');
  perform _exigir(v_tipo in ('permisionario', 'nacional', 'b1', 'transfer'), 'Elige el tipo de operador');
  perform _exigir(v_num is not null or v_tipo = 'permisionario', 'Escribe el número de empleado');
  perform _exigir(v_num is null or not exists (select 1 from operadores where upper(trim(numero_empleado)) = v_num
                                                 and id is distinct from v_id),
                  'Ya existe un operador con el número de empleado ' || v_num);
  perform _exigir(v_rfc is null or v_rfc ~ '^[A-ZÑ&]{3,4}[0-9]{6}[A-Z0-9]{3}$', 'El RFC no es válido (12 o 13 caracteres)');
  perform _exigir(v_emp is null or v_emp = any(_lineas_caseta()), 'Elige una de las líneas de caseta');
  v_cruza := v_tipo in ('b1', 'transfer');
  if v_id is null then
    insert into operadores (nombre, empresa_id, propio, numero_empleado)
    values (v_nombre, coalesce(v_emp, nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid), true, v_num)
    returning id into v_id;
  end if;
  update operadores set
    nombre = v_nombre, numero_empleado = v_num, propio = true,
    empresa_id = coalesce(v_emp, empresa_id, nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid),
    tipo_operador = v_tipo, rfc = v_rfc,
    opera_stx = coalesce((p ->> 'opera_stx')::boolean, true), direccion = _texto(p, 'direccion'),
    telefono = _texto(p, 'telefono'), licencia = upper(_texto(p, 'licencia')),
    licencia_vence = (p ->> 'licencia_vence')::date,
    examen_medico_vence = (p ->> 'examen_medico_vence')::date,
    visa = case when v_cruza then upper(_texto(p, 'visa')) end,
    visa_vence = case when v_cruza then (p ->> 'visa_vence')::date end,
    fast = case when v_cruza then upper(_texto(p, 'fast')) end,
    fast_vence = case when v_cruza then (p ->> 'fast_vence')::date end,
    gafete_anam = case when v_cruza then upper(_texto(p, 'gafete_anam')) end,
    gafete_anam_vence = case when v_cruza then (p ->> 'gafete_anam_vence')::date end,
    actualizado_en = now()
  where id = v_id;
  perform _exigir(found, 'El operador no existe');
  perform _auditar('guardar_operador', 'operadores', v_id, p);
  return v_id;
end $$;


-- Operadores activos con su marca "Opera para STX" (pantalla del supervisor)
create or replace function ops_operadores_stx() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_superviso(), 'Solo supervisor o manager');
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'nombre', o.nombre, 'linea', e.nombre, 'tipo', o.tipo_operador,
                                                       'numero_empleado', o.numero_empleado, 'opera_stx', o.opera_stx)
                                    order by o.opera_stx desc, o.nombre)
                     from operadores o left join empresas e on e.id = o.empresa_id
                    where o.activo and o.baja_en is null), '[]'::jsonb);
end $$;

create or replace function ops_marcar_opera_stx(p_id uuid, p_valor boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(_ops_superviso(), 'Solo supervisor o manager');
  update operadores set opera_stx = p_valor, actualizado_en = now() where id = p_id;
  perform _exigir(found, 'El operador no existe');
  perform _auditar('ops_marcar_opera_stx', 'operadores', p_id, jsonb_build_object('opera_stx', p_valor));
end $$;

-- Jornada por rango de días (vacaciones, incapacidad…). Estado nulo o 'disponible' quita el rango.
create or replace function ops_guardar_jornada_rango(p_operador uuid, p_desde date, p_hasta date, p_estado text,
                                                     p_nota text default null) returns int
language plpgsql security definer set search_path = public as $$
declare d date; n int := 0;
begin
  perform _exigir(p_desde is not null and p_hasta is not null and p_hasta >= p_desde, 'Revisa las fechas: "hasta" va después de "desde"');
  perform _exigir(p_hasta - p_desde <= 92, 'Máximo 93 días por rango');
  for d in select generate_series(p_desde, p_hasta, interval '1 day')::date loop
    perform ops_guardar_jornada(p_operador, d, p_estado, p_nota);
    n := n + 1;
  end loop;
  return n;
end $$;

-- Equipo de amarre del movimiento
create or replace function ops_amarre(p_id uuid, p_amarre jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos; v jsonb;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_comercial() or _ops_opero(m.area), 'No tienes permiso');
  perform _exigir(p_amarre is null or jsonb_typeof(p_amarre) = 'object', 'Equipo de amarre no válido');
  select jsonb_object_agg(k, (x ->> k)::int) into v
    from (select p_amarre as x) s, jsonb_object_keys(coalesce(p_amarre, '{}'::jsonb)) k
   where (x ->> k) ~ '^[0-9]+$' and (x ->> k)::int between 1 and 20;
  if m.amarre is distinct from v then
    update ops_movimientos set amarre = v, actualizado_en = now() where id = p_id;
    perform _ops_hist(p_id, 'marca', null, 'amarre',
                      coalesce('Amarre: ' || (select string_agg(value || ' ' || key, ', ' order by key) from jsonb_each_text(v)), 'Sin equipo de amarre'));
  end if;
end $$;


create or replace function ops_recursos(p_fecha date, p_area text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return jsonb_build_object(
    'operadores', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'nombre', o.nombre, 'linea', e.nombre, 'linea_id', o.empresa_id, 'tipo', o.tipo_operador,
        'jornada', j.estado, 'jornada_nota', j.nota,
        'jornada_desde', case when j.estado is not null then
          (select coalesce(max(d)::date + 1, p_fecha - 92) from generate_series(p_fecha - 92, p_fecha - 1, interval '1 day') d
            where not exists (select 1 from ops_jornadas x where x.operador_id = o.id and x.fecha = d::date and x.estado = j.estado)) end,
        'jornada_hasta', case when j.estado is not null then
          (select coalesce(min(d)::date - 1, p_fecha + 92) from generate_series(p_fecha + 1, p_fecha + 92, interval '1 day') d
            where not exists (select 1 from ops_jornadas x where x.operador_id = o.id and x.fecha = d::date and x.estado = j.estado)) end,
        'movimientos', (select count(*) from ops_movimientos m where (m.operador_id = o.id or m.operador2_id = o.id)
                          and m.fecha = p_fecha and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_operador(o.id, p_fecha, null)) order by o.nombre)
        from operadores o left join empresas e on e.id = o.empresa_id
        left join ops_jornadas j on j.operador_id = o.id and j.fecha = p_fecha
       where o.activo and o.baja_en is null and o.opera_stx and (p_area is null or _ops_area_operador(o) = p_area)), '[]'::jsonb),
    'unidades', coalesce((select jsonb_agg(jsonb_build_object(
        'id', u.id, 'numero', u.numero, 'linea', e.nombre, 'linea_id', u.empresa_id, 'propia', u.propia,
        'ubicacion', ea.ubicacion,
        'operador_asignado', (select oa.nombre from asignaciones_operador a join operadores oa on oa.id = a.operador_id
                               where a.unidad_id = u.id and a.hasta is null),
        'operador_asignado_id', (select a.operador_id from asignaciones_operador a where a.unidad_id = u.id and a.hasta is null),
        'movimientos', (select count(*) from ops_movimientos m where m.unidad_id = u.id and m.fecha = p_fecha
                          and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_unidad(u.id, p_fecha, null, p_area = 'americano'),
        'permisionario', not u.propia and not _es_linea_grupo(u.empresa_id),
        -- Libre fuera de patio: entregó su último viaje en otra ciudad (para planear el regreso)
        'libre_en', (select coalesce(l.ciudad, l.nombre) from ops_movimientos m join ops_lugares l on l.id = m.destino_id
                      where m.unidad_id = u.id and m.estado_op <> 'cancelado'
                        and coalesce(ea.ubicacion::text, 'fuera') = 'fuera' and l.tipo <> 'patio_stx'
                        and m.estado_op = 'entregado'
                        and not exists (select 1 from ops_movimientos y where y.unidad_id = u.id
                                          and y.estado_op in ('asignado', 'en_camino', 'en_aduana', 'cruzando'))
                        and m.hora_llegada > coalesce((select max(mv.fecha_local) from movimientos mv
                                                        where mv.tractocamion_id = u.id and mv.tipo_movimiento = 'entrada'
                                                          and mv.estado = 'confirmado'), '-infinity')
                      order by m.hora_llegada desc limit 1)) order by u.numero)
        from unidades u left join empresas e on e.id = u.empresa_id left join estado_actual ea on ea.unidad_id = u.id
       where u.tipo = 'tractocamion' and u.baja_en is null
         and (p_area is null or _ops_area_unidad(u) = p_area)
         and (u.propia or _es_linea_grupo(u.empresa_id)
              or (coalesce(p_area, 'nacional') = 'nacional'
                  and exists (select 1 from asignaciones_operador a join operadores o on o.id = a.operador_id
                               where a.unidad_id = u.id and a.hasta is null and o.tipo_operador = 'permisionario')))), '[]'::jsonb),
    'lugares', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.nombre, 'tipo', l.tipo, 'lado', l.lado,
                                                             'estado', l.estado, 'ciudad', l.ciudad, 'direccion', l.direccion, 'notas', l.notas,
                                                             'activo', l.activo, 'horas_traslado', l.horas_traslado) order by l.nombre)
                          from ops_lugares l), '[]'::jsonb),
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.nombre)
                         from empresas e where e.id = any (_lineas_caseta())), '[]'::jsonb),
    'alias', coalesce((select jsonb_agg(jsonb_build_object('tipo', a.tipo, 'texto', a.texto, 'ref_id', a.ref_id))
                        from ops_alias a), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(distinct m.cliente) from ops_movimientos m where m.cliente is not null), '[]'::jsonb),
    'areas', to_jsonb(_ops_areas()),
    'superviso', _ops_superviso(),
    'servicio', _ops_servicio() and cardinality(coalesce(_ops_areas(), '{}')) = 0,
    'linea_stx', (select id from empresas where upper(trim(nombre)) = 'STX' limit 1));
end $$;

create or replace function _ops_servicio_puede(p jsonb, p_id uuid) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare m ops_movimientos;
begin
  if not _ops_servicio() then
    return false;
  end if;
  -- Recepción y entrega a un transfer externo: la línea es la del transfer (Millennial, etc.)
  perform _exigir(_ops_es_stx(nullif(p ->> 'linea_id', '')::uuid) or coalesce(p ->> 'tipo', '') in ('recepcion_externo', 'entrega_externo'),
                  'Servicio a cliente solo da de alta movimientos de STX');
  perform _exigir(coalesce(p ->> 'tipo', 'cruce_transfer') in ('cruce_transfer', 'colocacion', 'viaje_nacional',
                                                               'recepcion_externo', 'entrega_externo'),
                  'Servicio a cliente da de alta transfer, colocaciones y viajes nacionales de STX (los trompos los crea despacho)');
  -- Desde 3.6.0 servicio a cliente ya no asigna: tracto y operador los pone despacho.
  if p_id is not null then
    select * into m from ops_movimientos where id = p_id;
    perform _exigir(m.estado_op = 'pendiente' and (_ops_es_stx(m.linea_id) or m.tipo in ('recepcion_externo', 'entrega_externo')),
                    'Ya está asignado: los cambios los hace despacho');
  end if;
  return true;
end $$;


-- ¿El cruce tiene caja, tracto y operador (y team en B1)? Requisito para salir de LAYOUT PENDING.
create or replace function _ops_completo(m ops_movimientos) returns boolean
language sql stable as $$
  select m.caja_id is not null and m.unidad_id is not null and m.operador_id is not null
     and (m.tipo <> 'cruce_b1' or m.operador2_id is not null)
$$;


create or replace function ops_guardar_movimiento(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  m        ops_movimientos;
  v_tipo   text := coalesce(p ->> 'tipo', 'cruce_transfer');
  v_area   text;
  v_linea  uuid := nullif(p ->> 'linea_id', '')::uuid;
  v_caja   uuid := nullif(p ->> 'caja_id', '')::uuid;
  v_carga  text;
  v_disp   jsonb;
  v_forzar text := nullif(trim(coalesce(p ->> 'forzar_motivo', '')), '');
  v_asign  boolean;
  v_antes  text;
begin
  perform _exigir(v_tipo in ('cruce_transfer', 'cruce_b1', 'colocacion', 'trompo', 'viaje_nacional', 'recepcion_externo',
                             'entrega_externo'), 'Tipo de movimiento no válido');
  v_area := coalesce(nullif(p ->> 'area', ''), case when v_tipo in ('viaje_nacional', 'recepcion_externo', 'entrega_externo')
                                                    then 'nacional' else 'americano' end);
  perform _exigir(v_tipo not in ('recepcion_externo', 'entrega_externo') or (nullif(p ->> 'unidad_id', '') is null and nullif(p ->> 'operador_id', '') is null),
                  'La recepción o entrega a un transfer externo no lleva tracto ni operador de STX');
  perform _exigir(_ops_opero(v_area) or _ops_tramo_de_orden(p, v_id) or _ops_servicio_puede(p, v_id),
                  'No tienes permiso para operar esa área');
  if not _ops_opero(v_area) then
    -- Servicio a cliente: solo da de alta la solicitud; despacho asigna y mueve estatus
    -- Desde 3.6.0 tampoco asigna: se conserva lo que ya puso despacho
    p := (p - 'estado_docs' - 'forzar_motivo' - 'autorizo' - 'autorizo_medio' - 'unidad_id' - 'operador_id' - 'operador2_id')
         || coalesce((select jsonb_strip_nulls(jsonb_build_object('unidad_id', x.unidad_id, 'operador_id', x.operador_id,
                                                                  'operador2_id', x.operador2_id))
                        from ops_movimientos x where x.id = v_id), '{}'::jsonb);
  end if;
  -- Servicios STX nuevos: los crean servicio a cliente, supervisor y manager. Despacho crea trompos
  -- y cruces de Millennial y Jigsaw (vienen autorizados por correo); lo demás lo completa y despacha.
  if v_id is null and nullif(p ->> 'orden_id', '') is null then
    perform _exigir(_ops_crea_stx() or v_tipo = 'trompo'
                    or (_ops_es_cruce(v_tipo) and v_linea is not null and not _ops_es_stx(v_linea)),
                    'Los servicios de STX los crea servicio a cliente o el supervisor; despacho los completa y despacha');
  end if;
  v_carga := case when v_tipo = 'trompo' then 'trompo' else coalesce(nullif(p ->> 'carga', ''), 'cargada') end;
  perform _exigir(v_carga in ('cargada', 'vacia', 'trompo'), 'Carga no válida');
  -- La caja puede quedar pendiente: despacho la completa antes de avanzar de LAYOUT PENDING
  perform _exigir(coalesce(p ->> 'sentido', 'expo') in ('expo', 'impo'), 'Sentido no válido');
  if v_caja is null and nullif(trim(coalesce(p ->> 'caja', '')), '') is not null and v_carga <> 'trompo' then
    v_caja := _obtener_unidad('caja', p ->> 'caja', v_linea);
  end if;
  if v_carga = 'trompo' then v_caja := null; end if;
  -- Placas y VIN de la caja (vienen en la lista de Millennial): solo si no los tiene
  if v_caja is not null and (_texto(p, 'caja_placas') is not null or _texto(p, 'caja_vin') is not null) then
    update unidades set placas = coalesce(nullif(placas, ''), upper(_texto(p, 'caja_placas'))),
                        vin = coalesce(nullif(vin, ''), upper(_texto(p, 'caja_vin')))
     where id = v_caja and not propia;
  end if;
  p := p || jsonb_build_object('caja_id', v_caja, 'tipo', v_tipo, 'area', v_area,
                               'origen_id', coalesce(nullif(p ->> 'origen_id', '')::uuid, _ops_lugar(p ->> 'origen', true)),
                               'destino_id', coalesce(nullif(p ->> 'destino_id', '')::uuid, _ops_lugar(p ->> 'destino', true)));

  -- Disponibilidad: con bloqueos no se guarda, salvo supervisor con motivo
  v_disp := ops_disponibilidad(p);
  if not (v_disp ->> 'puede')::boolean then
    perform _exigir(v_forzar is not null and _ops_superviso(),
      'No se puede asignar: ' || (select string_agg(x, '; ') from jsonb_array_elements_text(v_disp -> 'bloqueos') x)
      || case when _ops_superviso() then '. Para asignar de todos modos escribe el motivo.' else '. Pide autorización al supervisor.' end);
  end if;

  v_asign := nullif(p ->> 'unidad_id', '') is not null and nullif(p ->> 'operador_id', '') is not null;

  if v_id is null then
    insert into ops_movimientos (area, tipo, sentido, carga, linea_id, cliente, caja_id, guia, origen_id, destino_id,
                                 unidad_id, operador_id, operador2_id, fecha, hora_cita, estado_docs, estado_op,
                                 avc_tipo, avc_fecha, avc_vence, autorizo, autorizo_medio, forzado_motivo, despachador_id,
                                 notas, creado_por, orden_id, orden_paso, corto, redondo, regreso_de, carta_porte_folio,
                                 carta_porte_lista, ref_externa)
    values (v_area, v_tipo, case when v_carga = 'trompo' and p ->> 'sentido' is null then null else coalesce(p ->> 'sentido', 'expo') end,
            v_carga, v_linea, _texto(p, 'cliente'), v_caja, _texto(p, 'guia'),
            (p ->> 'origen_id')::uuid, (p ->> 'destino_id')::uuid,
            nullif(p ->> 'unidad_id', '')::uuid, nullif(p ->> 'operador_id', '')::uuid, nullif(p ->> 'operador2_id', '')::uuid,
            coalesce(nullif(p ->> 'fecha', '')::date, (now() at time zone 'America/Matamoros')::date),
            nullif(p ->> 'hora_cita', '')::time,
            case when _ops_es_cruce(v_tipo) then coalesce(nullif(p ->> 'estado_docs', ''), 'layout_pending') end,
            case when v_asign then 'asignado' else 'pendiente' end,
            nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date,
            _ops_avc_vence(nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date),
            _texto(p, 'autorizo'), _texto(p, 'autorizo_medio'),
            case when not (v_disp ->> 'puede')::boolean then v_forzar end,
            case when v_asign then auth.uid() end, _texto(p, 'notas'), auth.uid(),
            nullif(p ->> 'orden_id', '')::uuid,
            case when nullif(p ->> 'orden_id', '') is not null then
              coalesce(nullif(p ->> 'orden_paso', '')::int,
                       (select coalesce(max(x.orden_paso), 0) + 1 from ops_movimientos x where x.orden_id = nullif(p ->> 'orden_id', '')::uuid))
            end,
            v_tipo = 'viaje_nacional' and coalesce((p ->> 'corto')::boolean, false),
            v_tipo = 'viaje_nacional' and coalesce((p ->> 'redondo')::boolean, false),
            nullif(p ->> 'regreso_de', '')::uuid,
            _texto(p, 'carta_porte_folio'), coalesce((p ->> 'carta_porte_lista')::boolean, false), _texto(p, 'ref_externa'))
    returning * into m;
    perform _exigir(m.orden_id is null or exists (select 1 from ops_ordenes o where o.id = m.orden_id and o.estado <> 'cancelada'),
                    'La orden no existe o está cancelada');
    perform _exigir(m.estado_docs is null or m.estado_docs = any (_ops_estados_docs()), 'Estatus de documentos no válido');
    perform _exigir(coalesce(m.estado_docs, 'layout_pending') = 'layout_pending' or _ops_completo(m),
                    'Para avanzar de LAYOUT PENDING primero completa caja, tracto y operador');
    perform _ops_hist(m.id, 'alta', null, m.estado_op, case when m.forzado_motivo is not null then 'Forzado: ' || m.forzado_motivo end);
  else
    select * into m from ops_movimientos where id = v_id for update;
    perform _exigir(m.id is not null, 'El movimiento no existe');
    perform _exigir(_ops_opero(m.area) or _ops_servicio_puede(p, v_id), 'No tienes permiso para operar esa área');
    perform _exigir(m.estado_op not in ('entregado', 'cancelado'), 'El movimiento ya está terminado');
    v_antes := concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                         (select nombre from operadores where id = m.operador_id),
                         (select nombre from operadores where id = m.operador2_id));
    update ops_movimientos set
           tipo = v_tipo, area = v_area,
           sentido = case when v_carga = 'trompo' and p ->> 'sentido' is null then null else coalesce(p ->> 'sentido', 'expo') end,
           carga = v_carga, linea_id = v_linea, cliente = _texto(p, 'cliente'), caja_id = v_caja, guia = _texto(p, 'guia'),
           origen_id = (p ->> 'origen_id')::uuid, destino_id = (p ->> 'destino_id')::uuid,
           unidad_id = nullif(p ->> 'unidad_id', '')::uuid, operador_id = nullif(p ->> 'operador_id', '')::uuid,
           operador2_id = nullif(p ->> 'operador2_id', '')::uuid,
           fecha = coalesce(nullif(p ->> 'fecha', '')::date, fecha), hora_cita = nullif(p ->> 'hora_cita', '')::time,
           estado_docs = case when _ops_es_cruce(v_tipo) then coalesce(estado_docs, 'layout_pending') end,
           estado_op = case when estado_op in ('pendiente', 'asignado') then case when v_asign then 'asignado' else 'pendiente' end
                            else estado_op end,
           avc_tipo = nullif(p ->> 'avc_tipo', ''), avc_fecha = nullif(p ->> 'avc_fecha', '')::date,
           avc_vence = _ops_avc_vence(nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date),
           autorizo = case when p ? 'autorizo' then _texto(p, 'autorizo') else autorizo end,
           autorizo_medio = case when p ? 'autorizo_medio' then _texto(p, 'autorizo_medio') else autorizo_medio end,
           forzado_motivo = case when not (v_disp ->> 'puede')::boolean then v_forzar else forzado_motivo end,
           despachador_id = case when v_asign then coalesce(despachador_id, auth.uid()) end,
           notas = _texto(p, 'notas'),
           corto = v_tipo = 'viaje_nacional' and coalesce((p ->> 'corto')::boolean, corto),
           carta_porte_folio = case when p ? 'carta_porte_folio' then _texto(p, 'carta_porte_folio') else carta_porte_folio end,
           carta_porte_lista = coalesce((p ->> 'carta_porte_lista')::boolean, carta_porte_lista),
           ref_externa = case when p ? 'ref_externa' then _texto(p, 'ref_externa') else ref_externa end,
           actualizado_en = now()
     where id = v_id
    returning * into m;
    if v_antes is distinct from concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                                          (select nombre from operadores where id = m.operador_id),
                                          (select nombre from operadores where id = m.operador2_id)) then
      perform _ops_hist(m.id, 'asignacion', nullif(v_antes, ''),
                        nullif(concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                                         (select nombre from operadores where id = m.operador_id),
                                         (select nombre from operadores where id = m.operador2_id)), ''),
                        case when m.forzado_motivo is not null and not (v_disp ->> 'puede')::boolean then 'Forzado: ' || m.forzado_motivo end);
    end if;
  end if;
  if p ? 'paradas' then
    perform _ops_guardar_paradas(m.id, p -> 'paradas');
  end if;
  -- Viaje redondo: el regreso queda como su propio tramo (vacío, por asignar)
  if v_id is null and m.redondo and m.regreso_de is null then
    perform ops_guardar_movimiento(jsonb_build_object(
      'tipo', 'viaje_nacional', 'area', m.area, 'carga', coalesce(nullif(p ->> 'carga_regreso', ''), 'vacia'),
      'linea_id', m.linea_id, 'cliente', m.cliente, 'caja_id', m.caja_id, 'origen_id', m.destino_id, 'destino_id', m.origen_id,
      'fecha', m.fecha, 'corto', m.corto, 'orden_id', m.orden_id, 'regreso_de', m.id, 'notas', 'Regreso de ' || _ops_folio(m.folio)));
  end if;
  if m.orden_id is not null then
    perform _ops_actualizar_orden(m.orden_id);
  end if;
  -- Asignado ese día = trabajando
  if m.operador_id is not null then
    insert into ops_jornadas (operador_id, fecha, estado, registrado_por) values (m.operador_id, m.fecha, 'trabajando', auth.uid())
    on conflict do nothing;
  end if;
  if m.operador2_id is not null then
    insert into ops_jornadas (operador_id, fecha, estado, registrado_por) values (m.operador2_id, m.fecha, 'trabajando', auth.uid())
    on conflict do nothing;
  end if;
  perform _auditar('ops_guardar_movimiento', 'ops_movimientos', m.id, p);
  return jsonb_build_object('id', m.id, 'folio', _ops_folio(m.folio), 'estado_op', m.estado_op, 'avisos', v_disp -> 'avisos');
end $$;

create or replace function ops_guardar_orden(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id   uuid := nullif(p ->> 'id', '')::uuid;
  o      ops_ordenes;
  v_caja uuid := nullif(p ->> 'caja_id', '')::uuid;
  x      jsonb;
  v_ids  uuid[] := '{}';
  v_r    jsonb;
  v_stx  uuid := (select id from empresas where upper(trim(nombre)) = 'STX' limit 1);
begin
  perform _exigir(_ops_crea_stx(), 'Los servicios de STX los crea servicio a cliente o el supervisor');
  perform _exigir(_texto(p, 'cliente') is not null or jsonb_array_length(coalesce(p -> 'tramos', '[]'::jsonb)) > 0,
                  'Falta el cliente');
  perform _exigir(coalesce(p ->> 'carga', 'cargada') in ('cargada', 'vacia'), 'Carga no válida');
  if v_caja is null and _texto(p, 'caja') is not null then
    -- La caja queda con la línea con la que llega a caseta
    v_caja := _obtener_unidad('caja', p ->> 'caja',
                              case p ->> 'caja_de' when 'stx' then v_stx
                                   when 'millennial' then (select id from empresas where upper(trim(nombre)) = 'MILLENNIAL' limit 1)
                                   else nullif(p ->> 'caja_linea_id', '')::uuid end);
  end if;
  if v_id is null then
    insert into ops_ordenes (cliente, ref_cliente, contacto, caja_id, caja_de, carga, sentido, origen_id, destino_id,
                             cita_carga, cita_entrega, ruta, instrucciones, estado, creado_por)
    values (coalesce(_texto(p, 'cliente'), 'Sin cliente'), _texto(p, 'ref_cliente'), _texto(p, 'contacto'), v_caja, nullif(p ->> 'caja_de', ''),
            coalesce(nullif(p ->> 'carga', ''), 'cargada'), nullif(p ->> 'sentido', ''),
            coalesce(nullif(p ->> 'origen_id', '')::uuid, _ops_lugar(p ->> 'origen', true)),
            coalesce(nullif(p ->> 'destino_id', '')::uuid, _ops_lugar(p ->> 'destino', true)),
            nullif(p ->> 'cita_carga', '')::timestamptz, nullif(p ->> 'cita_entrega', '')::timestamptz,
            _texto(p, 'ruta'), _texto(p, 'instrucciones'),
            case when coalesce((p ->> 'confirmada')::boolean, false) then 'confirmada' else 'solicitada' end, auth.uid())
    returning * into o;
    -- Cada tramo se guarda como movimiento (con su asignación si quien captura opera esa área).
    -- regreso_de_paso: el tramo es el regreso del tramo n (viaje redondo).
    for x in select * from jsonb_array_elements(coalesce(p -> 'tramos', '[]'::jsonb)) loop
      v_r := ops_guardar_movimiento(jsonb_strip_nulls(jsonb_build_object(
        'cliente', nullif(o.cliente, 'Sin cliente'), 'caja_id', o.caja_id, 'carga', o.carga, 'sentido', o.sentido,
        'guia', o.ref_cliente, 'linea_id', v_stx)) || (x - 'id' - 'regreso_de_paso' - 'redondo')
        || jsonb_build_object('orden_id', o.id,
                              'regreso_de', case when x ? 'regreso_de_paso' then v_ids[(x ->> 'regreso_de_paso')::int] end));
      v_ids := v_ids || (v_r ->> 'id')::uuid;
      if x ? 'regreso_de_paso' then
        update ops_movimientos set redondo = true where id = v_ids[(x ->> 'regreso_de_paso')::int];
      end if;
    end loop;
  else
    select * into o from ops_ordenes where id = v_id for update;
    perform _exigir(o.id is not null, 'La orden no existe');
    perform _exigir(o.estado not in ('terminada', 'cancelada'), 'La orden ya está cerrada');
    update ops_ordenes set cliente = _texto(p, 'cliente'), ref_cliente = _texto(p, 'ref_cliente'), contacto = _texto(p, 'contacto'),
           caja_id = coalesce(v_caja, caja_id), caja_de = nullif(p ->> 'caja_de', ''),
           carga = coalesce(nullif(p ->> 'carga', ''), carga), sentido = nullif(p ->> 'sentido', ''),
           origen_id = coalesce(nullif(p ->> 'origen_id', '')::uuid, _ops_lugar(p ->> 'origen', true)),
           destino_id = coalesce(nullif(p ->> 'destino_id', '')::uuid, _ops_lugar(p ->> 'destino', true)),
           cita_carga = nullif(p ->> 'cita_carga', '')::timestamptz, cita_entrega = nullif(p ->> 'cita_entrega', '')::timestamptz,
           ruta = _texto(p, 'ruta'), instrucciones = _texto(p, 'instrucciones'),
           estado = case when estado = 'solicitada' and coalesce((p ->> 'confirmada')::boolean, false) then 'confirmada' else estado end,
           actualizado_en = now()
     where id = v_id returning * into o;
  end if;
  perform _auditar('ops_guardar_orden', 'ops_ordenes', o.id, p);
  return _ops_orden_fila(o);
end $$;

create or replace function ops_cambiar_estado(p_id uuid, p_campo text, p_estado text, p_nota text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m     ops_movimientos;
  v_de  text;
  v_disp jsonb;
  v_ahora timestamptz := now();
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(m.estado_op <> 'cancelado', 'El movimiento está cancelado');
  if p_campo = 'docs' then
    perform _exigir(_ops_es_cruce(m.tipo), 'Solo los cruces llevan estatus de documentos');
    perform _exigir(p_estado = any (_ops_estados_docs()), 'Estatus de documentos no válido');
    perform _exigir(p_estado = 'layout_pending' or _ops_completo(m),
                    'Para avanzar de LAYOUT PENDING primero completa ' ||
                    concat_ws(', ', case when m.caja_id is null then 'la caja' end, case when m.unidad_id is null then 'el tracto' end,
                              case when m.operador_id is null then 'el operador' end,
                              case when m.tipo = 'cruce_b1' and m.operador2_id is null then 'el segundo operador (team)' end));
    v_de := m.estado_docs;
    if v_de is not distinct from p_estado then
      return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
    end if;
    update ops_movimientos set estado_docs = p_estado, actualizado_en = v_ahora,
           estado_op = case when p_estado = 'crossing' and estado_op in ('asignado', 'en_camino', 'en_aduana') then 'cruzando'
                            when p_estado = 'closed' and estado_op <> 'entregado' and operador_id is not null then 'entregado'
                            else estado_op end,
           hora_aduana_mx = case when p_estado = 'crossing' then coalesce(hora_aduana_mx, v_ahora) else hora_aduana_mx end,
           hora_llegada = case when p_estado = 'closed' then coalesce(hora_llegada, v_ahora) else hora_llegada end
     where id = p_id returning * into m;
    perform _ops_hist(m.id, 'docs', v_de, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
  elsif p_campo = 'op' then
    perform _exigir(p_estado in ('pendiente', 'asignado', 'en_camino', 'en_aduana', 'cruzando', 'entregado'), 'Estatus no válido');
    perform _exigir(p_estado in ('pendiente') or m.tipo in ('recepcion_externo', 'entrega_externo') or (m.unidad_id is not null and m.operador_id is not null),
                    'Primero asigna tracto y operador');
    perform _exigir(m.tipo not in ('recepcion_externo', 'entrega_externo') or p_estado in ('pendiente', 'entregado'),
                    'La recepción o entrega a un transfer externo solo se marca como hecha');
    perform _exigir(p_estado <> 'cruzando' or _ops_es_cruce(m.tipo) or m.tipo in ('trompo', 'colocacion'),
                    'Ese movimiento no cruza');
    if p_estado = 'en_camino' and m.estado_op in ('pendiente', 'asignado') then
      v_disp := ops_disponibilidad(to_jsonb(m));
      perform _exigir((v_disp ->> 'puede')::boolean or m.forzado_motivo is not null,
        'No puede salir: ' || (select string_agg(x, '; ') from jsonb_array_elements_text(v_disp -> 'bloqueos') x));
    end if;
    v_de := m.estado_op;
    if v_de = p_estado then
      return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
    end if;
    update ops_movimientos set estado_op = p_estado, actualizado_en = v_ahora,
           hora_salida = case when p_estado = 'en_camino' then coalesce(hora_salida, v_ahora) else hora_salida end,
           hora_aduana_mx = case when p_estado in ('en_aduana') then coalesce(hora_aduana_mx, v_ahora) else hora_aduana_mx end,
           hora_aduana_us = case when p_estado = 'cruzando' then coalesce(hora_aduana_us, v_ahora) else hora_aduana_us end,
           hora_llegada = case when p_estado = 'entregado' then coalesce(hora_llegada, v_ahora) else hora_llegada end,
           estado_docs = case when estado_docs is null then null
                              when p_estado = 'cruzando' and estado_docs in ('paper_ready', 'ready') then 'crossing'
                              when p_estado = 'entregado' then 'closed'
                              else estado_docs end
     where id = p_id returning * into m;
    perform _ops_hist(m.id, 'op', v_de, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
    if m.orden_id is not null then
      perform _ops_actualizar_orden(m.orden_id);
    end if;
  else
    perform _exigir(false, 'Campo no válido');
  end if;
  return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
end $$;

create or replace function _ops_fila(m ops_movimientos) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', m.id, 'folio', _ops_folio(m.folio), 'area', m.area, 'tipo', m.tipo, 'sentido', m.sentido, 'carga', m.carga,
    'linea_id', m.linea_id, 'linea', (select nombre from empresas where id = m.linea_id), 'cliente', m.cliente,
    'caja_id', m.caja_id, 'caja', c.numero, 'placas', c.placas, 'vin', c.vin, 'guia', m.guia,
    'origen_id', m.origen_id, 'origen', (select nombre from ops_lugares where id = m.origen_id),
    'destino_id', m.destino_id, 'destino', (select nombre from ops_lugares where id = m.destino_id),
    'unidad_id', m.unidad_id, 'unidad', t.numero,
    'operador_id', m.operador_id, 'operador', (select nombre from operadores where id = m.operador_id),
    'operador2_id', m.operador2_id, 'operador2', (select nombre from operadores where id = m.operador2_id),
    'fecha', m.fecha, 'hora_cita', m.hora_cita, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op,
    'avc_tipo', m.avc_tipo, 'avc_fecha', m.avc_fecha, 'avc_vence', m.avc_vence, 'avc_estado', _ops_avc_estado(m),
    'avc_rectificacion', m.avc_rectificacion, 'inspeccionada', m.inspeccionada,
    'autorizo', m.autorizo, 'autorizo_medio', m.autorizo_medio, 'forzado_motivo', m.forzado_motivo,
    'despachador', (select nombre from perfiles where id = m.despachador_id),
    'hora_salida', m.hora_salida, 'hora_aduana_mx', m.hora_aduana_mx, 'hora_aduana_us', m.hora_aduana_us,
    'hora_llegada', m.hora_llegada, 'notas', m.notas, 'cancelado_motivo', m.cancelado_motivo,
    'creado_en', m.creado_en, 'actualizado_en', coalesce(m.actualizado_en, m.creado_en),
    'docs_desde', (select max(h.en) from ops_historial h where h.mov_id = m.id and h.campo in ('docs', 'alta'))) || jsonb_build_object(
    'orden_id', m.orden_id, 'orden_paso', m.orden_paso,
    'orden', (select _ops_folio_orden(o.folio) from ops_ordenes o where o.id = m.orden_id),
    'orden_tramos', (select count(*) from ops_movimientos x where x.orden_id = m.orden_id and x.estado_op <> 'cancelado'),
    'espera_tramo', exists (select 1 from ops_movimientos y where y.orden_id = m.orden_id and y.orden_paso < m.orden_paso
                              and y.estado_op not in ('entregado', 'cancelado')),
    'corto', m.corto, 'redondo', m.redondo, 'regreso_de', m.regreso_de,
    'carta_porte_folio', m.carta_porte_folio, 'carta_porte_lista', m.carta_porte_lista, 'ref_externa', m.ref_externa,
    'cita_estado', _ops_cita_estado(m),
    'paradas', coalesce((select jsonb_agg(jsonb_build_object('id', pa.id, 'orden', pa.orden, 'lugar_id', pa.lugar_id,
                                 'lugar', (select nombre from ops_lugares where id = pa.lugar_id), 'cita', pa.cita,
                                 'llegada', pa.llegada, 'salida', pa.salida, 'nota', pa.nota) order by pa.orden)
                           from ops_paradas pa where pa.mov_id = m.id), '[]'::jsonb),
    'ultimo_seguimiento', (select jsonb_build_object('tipo', h.a, 'nota', h.nota, 'en', h.en) from ops_historial h
                            where h.mov_id = m.id and h.campo = 'seguimiento' order by h.en desc, h.id desc limit 1),
    'oferta', (select jsonb_build_object('id', ofe.id, 'operador', (select nombre from operadores where id = ofe.operador_id),
                                         'respuesta', ofe.respuesta, 'en', ofe.ofrecido_en)
                 from ops_ofertas ofe where ofe.mov_id = m.id order by ofe.ofrecido_en desc limit 1))
    || jsonb_build_object('amarre', m.amarre) || jsonb_build_object(
    'precio', m.precio, 'moneda', m.moneda, 'pod_recibido', m.pod_recibido,
    'listo_facturar', m.listo_facturar_en is not null, 'listo_facturar_en', m.listo_facturar_en,
    'facturado', m.facturado_en is not null, 'facturado_en', m.facturado_en, 'factura_folio', m.factura_folio,
    'documentos', (select count(*) from ops_documentos d where d.mov_id = m.id),
    'hora_llega_destino', m.hora_llega_destino)
    from (select 1) z
    left join unidades c on c.id = m.caja_id
    left join unidades t on t.id = m.unidad_id
$$;


-- Supervisor y manager de operaciones: documentos de unidades, asignación de operador y bajas de operadores

create or replace function guardar_documento(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_tipo   text := _texto(p, 'tipo');
begin
  perform _exigir(administro_taller() or _ops_superviso(), 'No tienes permiso para registrar documentos');
  perform _exigir(exists (select 1 from unidades where id = v_unidad and propia), 'La unidad no es propia');
  if v_id is null and v_tipo <> 'otro' then
    select id into v_id from unidad_documentos where unidad_id = v_unidad and tipo = v_tipo;
  end if;
  if v_id is null then
    insert into unidad_documentos (unidad_id, tipo, descripcion, folio, vence, notas, creado_por)
    values (v_unidad, v_tipo, _texto(p, 'descripcion'), _texto(p, 'folio'), (p ->> 'vence')::date,
            _texto(p, 'notas'), auth.uid())
    returning id into v_id;
  else
    update unidad_documentos set
      tipo = v_tipo, descripcion = _texto(p, 'descripcion'), folio = _texto(p, 'folio'),
      vence = (p ->> 'vence')::date, notas = _texto(p, 'notas'), actualizado_en = now()
    where id = v_id and unidad_id = v_unidad;
    perform _exigir(found, 'El documento no existe');
  end if;
  perform _auditar('guardar_documento', 'unidad_documentos', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Esa unidad ya tiene ese documento; edítalo para renovarlo', errcode = 'P0001';
end $$;

create or replace function borrar_documento(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_fila unidad_documentos;
begin
  perform _exigir(administro_taller() or _ops_superviso(), 'No tienes permiso para borrar documentos');
  delete from unidad_documentos where id = p_id returning * into v_fila;
  perform _exigir(v_fila.id is not null, 'El documento no existe');
  perform _auditar('borrar_documento', 'unidad_documentos', p_id, to_jsonb(v_fila));
end $$;

create or replace function asignar_operador(p_unidad uuid, p_operador uuid, p_nota text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_num        text;
  v_antes_op   uuid := _operador_de(p_unidad);
  v_antes_unid uuid;
begin
  perform _exigir(administro_taller() or _ops_superviso(), 'Solo taller asigna operadores');
  select numero into v_num from unidades where id = p_unidad and propia and tipo = 'tractocamion' and baja_en is null;
  perform _exigir(v_num is not null, 'Elige un tracto de STX activo');
  perform _exigir(p_operador is null or exists (select 1 from operadores where id = p_operador and activo and propio),
                  'Elige un operador de STX activo');
  if p_operador is not distinct from v_antes_op then
    return jsonb_build_object('sin_cambio', true);
  end if;
  select unidad_id into v_antes_unid from asignaciones_operador where operador_id = p_operador and hasta is null;
  update asignaciones_operador set hasta = now()
   where hasta is null and (unidad_id = p_unidad or operador_id = p_operador);
  if p_operador is not null then
    insert into asignaciones_operador (unidad_id, operador_id, nota)
    values (p_unidad, p_operador, nullif(trim(coalesce(p_nota, '')), ''));
  end if;
  perform _auditar('asignar_operador', 'unidades', p_unidad,
                   jsonb_build_object('operador', p_operador, 'antes', v_antes_op, 'dejo_unidad', v_antes_unid, 'nota', p_nota));
  return jsonb_build_object(
    'unidad', v_num,
    'operador', (select nombre from operadores where id = p_operador),
    'operador_anterior', (select nombre from operadores where id = v_antes_op),
    'dejo_unidad', (select numero from unidades where id = v_antes_unid));
end $$;

create or replace function baja_operador(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller() or _ops_superviso(), 'No tienes permiso para dar de baja operadores');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la baja');
  update operadores set activo = false, baja_en = now(), baja_motivo = trim(p_motivo),
                        actualizado_en = now()
   where id = p_id and propio;
  perform _exigir(found, 'El operador no es de STX');
  perform _auditar('baja_operador', 'operadores', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

create or replace function reactivar_operador(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller() or _ops_superviso(), 'No tienes permiso para reactivar operadores');
  update operadores set activo = true, baja_en = null, baja_motivo = null, actualizado_en = now()
   where id = p_id and propio;
  perform _exigir(found, 'El operador no es de STX');
  perform _auditar('reactivar_operador', 'operadores', p_id, null);
end $$;

drop policy if exists lectura_ops_supervisor on unidad_documentos;
create policy lectura_ops_supervisor on unidad_documentos for select to authenticated
  using (tengo_modulo('ops_supervisor') or tengo_modulo('ops_manager'));


revoke execute on function _ops_crea_stx(), _ops_solo_servicio(), _ops_completo(ops_movimientos) from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['ops_operadores_stx()', 'ops_marcar_opera_stx(uuid, boolean)',
                           'ops_guardar_jornada_rango(uuid, date, date, text, text)', 'ops_amarre(uuid, jsonb)'] loop
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;

