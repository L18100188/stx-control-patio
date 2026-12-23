-- =====================================================================
-- STX Control de Patio — Versión 2.11.0
--
-- 1. Taller administra las líneas de caseta en tres grupos:
--      propias (taller decide), excepciones y permisionarios.
--    Ya no se elige "la línea de STX" (se queda la actual por omisión).
-- 2. Una unidad es "registrada" (aparece en listas) solo si taller la dio de
--    alta. Se quitan las que se marcaron solas por su línea.
-- 3. Primero se autoriza la entrada/salida con anomalía; al autorizar se
--    decide si va a taller.
-- 4. En taller cuenta la línea TRANSPORTISTA del viaje: si es propia, taller
--    decide; si no, la reparación la autoriza esa línea.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Grupos de líneas
-- ---------------------------------------------------------------------
-- MILLENNIAL y JIGSAW: su línea autoriza (pasan de propias a excepciones)
do $$
declare
  v       jsonb := ajustes_taller();
  v_mover jsonb := coalesce((select jsonb_agg(id) from empresas
                              where upper(nombre) like '%MIL%NIAL%' or upper(nombre) like '%JIGSAW%'), '[]');
  v_prop  text  := v ->> 'empresa_propia_id';
  v_grupo jsonb;
  v_exc   jsonb;
begin
  select coalesce(jsonb_agg(x), '[]') into v_grupo
    from jsonb_array_elements(coalesce(v -> 'lineas_grupo', '[]')) x
   where not v_mover @> jsonb_build_array(x) or x #>> '{}' = v_prop;
  -- Excepciones: lo que ya estaba en la lista de caseta y no es propio
  select coalesce(jsonb_agg(distinct x), '[]') into v_exc
    from (select x from jsonb_array_elements(coalesce(v -> 'lineas_caseta', '[]')) x
          union all
          select x from jsonb_array_elements(coalesce(v -> 'lineas_grupo', '[]')) x where v_mover @> jsonb_build_array(x)) s
   where not v_grupo @> jsonb_build_array(x) and x #>> '{}' is distinct from v_prop;
  update configuracion
     set valor = valor || jsonb_build_object('lineas_grupo', v_grupo, 'lineas_excepciones', v_exc,
                                             'lineas_permisionarios', coalesce(valor -> 'lineas_permisionarios', '[]'))
   where clave = 'taller';
end $$;

create or replace function _ids_config(p_clave text) returns uuid[]
language sql stable security definer set search_path = public as $$
  select array(select x::uuid from jsonb_array_elements_text(
    case when jsonb_typeof(ajustes_taller() -> p_clave) = 'array' then ajustes_taller() -> p_clave else '[]' end) x)
$$;

-- Todas las líneas que ve caseta (y en las que taller registra unidades y operadores)
create or replace function _lineas_caseta() returns uuid[]
language sql stable security definer set search_path = public as $$
  select array(select distinct x from unnest(_lineas_grupo() || _ids_config('lineas_excepciones')
                                             || _ids_config('lineas_permisionarios')) x where x is not null)
$$;

create or replace function _grupo_linea(p_empresa uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when p_empresa is null then null
              when _es_linea_grupo(p_empresa) then 'propia'
              when p_empresa = any(_ids_config('lineas_permisionarios')) then 'permisionario'
              when p_empresa = any(_ids_config('lineas_excepciones')) then 'excepcion'
              else 'otra' end
$$;

-- Lista para formularios de taller (unidades, operadores): todas las de caseta
create or replace function lineas_grupo() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre, 'grupo', _grupo_linea(e.id))
                            order by array_position(array['propia', 'excepcion', 'permisionario'], _grupo_linea(e.id)), e.nombre),
                  '[]'::jsonb)
    from empresas e where e.id = any(_lineas_caseta()) and mi_rol() is not null
$$;

-- Pantalla de líneas de taller: todas las líneas con su grupo y cuánto se usan
create or replace function lineas_taller() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when administro_taller() then coalesce(jsonb_agg(jsonb_build_object(
           'id', e.id, 'nombre', e.nombre, 'grupo', _grupo_linea(e.id),
           'principal', e.id::text = ajustes_taller() ->> 'empresa_propia_id',
           'movimientos', (select count(*) from movimientos m where m.empresa_id = e.id),
           'unidades', (select count(*) from unidades u where u.empresa_id = e.id and u.propia and u.baja_en is null))
           order by e.nombre), '[]'::jsonb) end
    from empresas e where e.activo
$$;

create or replace function guardar_lineas_caseta(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_prop  text := ajustes_taller() ->> 'empresa_propia_id';
  v_antes jsonb := ajustes_taller();
  k       text;
  v_todos text[] := '{}';
  v_arr   text[];
begin
  perform _exigir(administro_taller(), 'Solo taller administra las líneas de caseta');
  foreach k in array array['propias', 'excepciones', 'permisionarios'] loop
    perform _exigir(jsonb_typeof(coalesce(p -> k, '[]')) = 'array', 'Lista de líneas no válida');
    v_arr := array(select jsonb_array_elements_text(coalesce(p -> k, '[]')));
    perform _exigir(not exists (select 1 from unnest(v_arr) x where not exists (select 1 from empresas where id::text = x)),
                    'Alguna línea seleccionada no existe');
    perform _exigir(not (v_arr && v_todos), 'Una línea solo puede estar en un grupo');
    v_todos := v_todos || v_arr;
  end loop;
  -- La línea principal (STX) siempre es propia
  update configuracion set valor = valor || jsonb_build_object(
      'lineas_grupo', (select coalesce(jsonb_agg(distinct x), '[]') from (
                         select jsonb_array_elements_text(coalesce(p -> 'propias', '[]')) x
                         union all select v_prop where v_prop is not null) s),
      'lineas_excepciones', (select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements_text(coalesce(p -> 'excepciones', '[]')) x
                              where x is distinct from v_prop),
      'lineas_permisionarios', (select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements_text(coalesce(p -> 'permisionarios', '[]')) x
                                 where x is distinct from v_prop))
   where clave = 'taller';
  perform _auditar('lineas_caseta', 'configuracion', null, jsonb_build_object('antes', v_antes, 'despues', ajustes_taller()));
end $$;

-- Alta (con su grupo) y cambio de nombre: taller
create or replace function agregar_linea_caseta(p_nombre text, p_grupo text default 'excepcion') returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id    uuid;
  v_clave text := case p_grupo when 'propia' then 'lineas_grupo' when 'permisionario' then 'lineas_permisionarios'
                               else 'lineas_excepciones' end;
begin
  perform _exigir(administro_taller(), 'Solo taller agrega líneas');
  perform _exigir(nullif(trim(coalesce(p_nombre, '')), '') is not null, 'Escribe el nombre de la línea');
  v_id := _empresa_por_nombre(p_nombre);
  update empresas set activo = true where id = v_id;
  if not v_id = any(_lineas_caseta()) then
    update configuracion
       set valor = jsonb_set(valor, array[v_clave], coalesce(valor -> v_clave, '[]') || to_jsonb(v_id::text))
     where clave = 'taller';
  end if;
  return v_id;
end $$;
drop function if exists agregar_linea_caseta(text);

create or replace function renombrar_linea(p_id uuid, p_nombre text) returns void
language plpgsql security definer set search_path = public as $$
declare v_nombre text := upper(regexp_replace(trim(coalesce(p_nombre, '')), '\s+', ' ', 'g'));
begin
  perform _exigir(administro_taller(), 'Solo taller cambia el nombre de las líneas');
  perform _exigir(v_nombre <> '', 'Escribe el nombre de la línea');
  perform _exigir(exists (select 1 from empresas where id = p_id), 'La línea no existe');
  perform _exigir(not exists (select 1 from empresas where upper(trim(nombre)) = v_nombre and id <> p_id),
                  'Ya existe otra línea llamada ' || v_nombre);
  update empresas set nombre = v_nombre where id = p_id;
  perform _auditar('renombrar_linea', 'empresas', p_id, jsonb_build_object('nombre', v_nombre));
end $$;

-- Caseta: líneas con su grupo, en el orden en que se muestran
create or replace function catalogo_caseta() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when mi_rol() is null then null else jsonb_build_object(
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre, 'grupo', _grupo_linea(e.id))
                                         order by array_position(array['propia', 'excepcion', 'permisionario'], _grupo_linea(e.id)), e.nombre)
                          from empresas e where e.id = any(_lineas_caseta())), '[]'::jsonb),
    'operadores', coalesce((select jsonb_agg(jsonb_build_object(
                              'id', o.id, 'nombre', o.nombre, 'empresa_id', o.empresa_id, 'empresa', e.nombre,
                              'tipo', o.tipo_operador, 'numero_empleado', o.numero_empleado) order by o.nombre)
                              from operadores o left join empresas e on e.id = o.empresa_id
                             where o.propio and o.activo), '[]'::jsonb),
    'unidades', coalesce((select jsonb_agg(jsonb_build_object(
                            'id', u.id, 'tipo', u.tipo, 'numero', u.numero, 'empresa_id', u.empresa_id, 'empresa', e.nombre,
                            'operador_id', _operador_de(u.id)) order by u.tipo, u.numero)
                            from unidades u left join empresas e on e.id = u.empresa_id
                           where u.propia and u.baja_en is null), '[]'::jsonb)) end
$$;

-- ---------------------------------------------------------------------
-- 2. Unidades registradas solo por taller
-- ---------------------------------------------------------------------
drop trigger if exists unidad_linea_grupo on unidades;
drop function if exists _unidad_linea_grupo();

create or replace function _linea_propia_unidades() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_linea uuid := nullif(new.valor ->> 'empresa_propia_id', '')::uuid;
begin
  if new.clave <> 'taller' then
    return null;
  end if;
  if v_linea is not null and v_linea is distinct from nullif(old.valor ->> 'empresa_propia_id', '')::uuid then
    update unidades u set empresa_id = v_linea
     where u.propia and u.empresa_id is null
       and not exists (select 1 from unidades o where o.tipo = u.tipo and upper(trim(o.numero)) = upper(trim(u.numero))
                         and o.empresa_id = v_linea);
  end if;
  return null;
end $$;

-- Las que se marcaron solas al pasar por caseta (sin alta de taller ni datos) dejan de estar registradas
update unidades u set propia = false
 where u.propia and u.baja_en is null
   and num_nonnulls(u.placas, u.vin, u.marca, u.modelo, u.anio, u.motor, u.capacidad_tanque_l, u.fecha_compra, u.notas) = 0
   and not exists (select 1 from auditoria a where a.accion = 'guardar_unidad' and a.registro_id = u.id)
   and not exists (select 1 from unidad_documentos d where d.unidad_id = u.id)
   and not exists (select 1 from asignaciones_operador s where s.unidad_id = u.id)
   and not exists (select 1 from diesel_cargas c where c.unidad_id = u.id);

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
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta unidades');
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

-- Quitar de la lista (no se borra: su historial se conserva)
create or replace function quitar_unidad_registrada(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'Solo taller quita unidades de la lista');
  perform _exigir(not exists (select 1 from ordenes_trabajo where unidad_id = p_id and _ot_abierta(estado)),
                  'La unidad tiene una OT abierta');
  update unidades set propia = false, actualizado_en = now() where id = p_id;
  update asignaciones_operador set hasta = now() where unidad_id = p_id and hasta is null;
  perform _auditar('quitar_unidad_registrada', 'unidades', p_id, null);
end $$;

-- Operadores: cualquier línea de caseta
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
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta operadores');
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
    tipo_operador = v_tipo, rfc = v_rfc, direccion = _texto(p, 'direccion'),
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

-- ---------------------------------------------------------------------
-- 4. Quién autoriza la reparación: la línea transportista del viaje
-- ---------------------------------------------------------------------
alter table ordenes_trabajo add column if not exists autoriza_empresa_id uuid references empresas (id);

-- Línea transportista con la que entró la unidad que está dentro
create or replace function _linea_viaje(p_unidad uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select m.empresa_id from movimientos m
    join estado_actual e on e.unidad_id = p_unidad and e.ubicacion <> 'fuera'
   where p_unidad in (m.caja_id, m.tractocamion_id) and m.tipo_movimiento = 'entrada'
     and m.estado = 'confirmado'
   order by m.fecha_local desc limit 1
$$;

-- Propia: taller decide (null). Otra: esa línea autoriza.
-- Sin línea de viaje: la dueña, si la unidad no es de casa.
create or replace function _autoriza_para(p_linea uuid, p_unidad uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select case when p_linea is null then _cliente_de(p_unidad)
              when _es_linea_grupo(p_linea) then null
              else p_linea end
$$;

create or replace function _ot_desde_caseta(p_mov uuid) returns int
language plpgsql security definer set search_path = public as $$
declare
  m        movimientos;
  v_unidad uuid;
  v_falla  text;
  v_ot     ordenes_trabajo;
  v_folio  int;
  v_id     uuid;
  v_num    text;
  v_cuando text;
  v_aut    uuid;
  n        int := 0;
begin
  select * into m from movimientos where id = p_mov;
  if m.tipo_movimiento not in ('entrada', 'salida') then
    return 0;
  end if;
  v_cuando := case m.tipo_movimiento when 'entrada' then 'al entrar' else 'al salir' end;
  foreach v_unidad in array array_remove(array[m.tractocamion_id, m.caja_id], null) loop
    continue when exists (select 1 from unidades where id = v_unidad and baja_en is not null);
    v_falla := _fallas_en_caseta(p_mov, v_unidad);
    continue when v_falla is null;
    v_num := _nombre_unidad(v_unidad);
    select * into v_ot from ordenes_trabajo where unidad_id = v_unidad and _ot_abierta(estado);
    if v_ot.id is not null then
      insert into ot_historial (ot_id, estado_anterior, estado, nota)
      values (v_ot.id, v_ot.estado, v_ot.estado, 'Caseta reportó ' || v_cuando || ': ' || left(v_falla, 400));
      perform _push(null, array['taller'], 'Caseta reportó fallas: unidad ' || v_num,
        _etiqueta_ot(v_ot.id) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_ot.id));
    else
      v_aut := _autoriza_para(m.empresa_id, v_unidad);
      perform pg_advisory_xact_lock(hashtext('folio_ot'));
      select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
        into v_folio from ordenes_trabajo;
      insert into ordenes_trabajo (folio, unidad_id, origen, falla, estado, movimiento_origen_id,
                                   cliente_empresa_id, autoriza_empresa_id)
      values (v_folio, v_unidad, 'caseta', 'Reportado en caseta ' || v_cuando || ': ' || left(v_falla, 1000), 'solicitud', p_mov,
              v_aut, v_aut)
      returning id into v_id;
      insert into ot_historial (ot_id, estado, nota) values (v_id, 'solicitud', 'Solicitud abierta desde caseta'
        || coalesce('. La reparación la autoriza ' || (select nombre from empresas where id = v_aut), ''));
      perform _push(null, array['taller'], '🔧 Solicitud de OT desde caseta: unidad ' || v_num,
        _folio_ot(v_folio) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function solicitar_ot(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_num    text;
  v_ot     ordenes_trabajo;
  v_folio  int;
  v_id     uuid;
  v_aut    uuid;
  v_falla  text := _texto(p, 'falla');
  v_quien  text := (select nombre from perfiles where id = auth.uid());
begin
  perform _exigir(puedo_supervisar() or puedo_operar() or administro_taller(), 'No tienes permiso para pedir una OT');
  perform _exigir(exists (select 1 from unidades where id = v_unidad and baja_en is null), 'La unidad no existe o está dada de baja');
  perform _exigir(v_falla is not null, 'Describe la falla o lo que necesita la unidad');
  v_num := _nombre_unidad(v_unidad);

  select * into v_ot from ordenes_trabajo where unidad_id = v_unidad and _ot_abierta(estado);
  if v_ot.id is not null then
    insert into ot_historial (ot_id, estado_anterior, estado, nota)
    values (v_ot.id, v_ot.estado, v_ot.estado, 'Falla reportada por ' || coalesce(v_quien, 'despacho') || ': ' || left(v_falla, 400));
    perform _push(null, array['taller'], 'Falla nueva en la unidad ' || v_num,
      _etiqueta_ot(v_ot.id) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_ot.id));
    return jsonb_build_object('ot_id', v_ot.id, 'folio_texto', _folio_ot(v_ot.folio), 'nueva', false);
  end if;

  v_aut := _autoriza_para(_linea_viaje(v_unidad), v_unidad);
  perform pg_advisory_xact_lock(hashtext('folio_ot'));
  select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
    into v_folio from ordenes_trabajo;
  insert into ordenes_trabajo (folio, unidad_id, origen, prioridad, sistema, falla, puede_rodar, estado,
                               cliente_empresa_id, autoriza_empresa_id)
  values (v_folio, v_unidad, case when puedo_operar() and not puedo_supervisar() then 'caseta' else 'despacho' end,
          coalesce(_texto(p, 'prioridad'), 'normal'), _texto(p, 'sistema'), v_falla,
          (p ->> 'puede_rodar')::boolean, 'solicitud', v_aut, v_aut)
  returning id into v_id;
  insert into ot_historial (ot_id, estado, nota)
  values (v_id, 'solicitud', 'Solicitud de ' || coalesce(v_quien, 'despacho')
          || coalesce('. La reparación la autoriza ' || (select nombre from empresas where id = v_aut), ''));
  perform _push(null, array['taller'], '🔧 Solicitud de OT: unidad ' || v_num,
    coalesce(v_quien, 'Despacho') || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
  perform _auditar('solicitar_ot', 'ordenes_trabajo', v_id, p);
  return jsonb_build_object('ot_id', v_id, 'folio_texto', _folio_ot(v_folio), 'nueva', true,
                            'autoriza', (select nombre from empresas where id = v_aut));
end $$;

-- Aceptar una solicitud de otra línea: se anota quién de la línea autorizó
create or replace function responder_solicitud_ot(p_id uuid, p_aceptar boolean, p_motivo text default null) returns text
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'Solo taller responde las solicitudes de OT');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(o.estado = 'solicitud', 'La OT ya no está en solicitud');
  if p_aceptar then
    perform _exigir(o.autoriza_empresa_id is null or nullif(trim(coalesce(p_motivo, '')), '') is not null,
                    'Escribe quién de ' || (select nombre from empresas where id = o.autoriza_empresa_id)
                    || ' autorizó la reparación');
    perform _cambiar_estado_ot(p_id, 'diagnostico',
      case when o.autoriza_empresa_id is not null
           then 'Solicitud aceptada. Autorizó por ' || (select nombre from empresas where id = o.autoriza_empresa_id) || ': '
                || trim(p_motivo)
           else 'Solicitud aceptada' || coalesce(': ' || nullif(trim(coalesce(p_motivo, '')), ''), '') end);
  else
    perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe por qué se rechaza');
    update ordenes_trabajo set motivo = trim(p_motivo) where id = p_id;
    perform _cambiar_estado_ot(p_id, 'rechazada', 'Solicitud rechazada: ' || trim(p_motivo));
  end if;
  if o.creado_por is not null and o.creado_por is distinct from auth.uid() then
    perform _push(o.creado_por, null,
      case when p_aceptar then '🟢 Taller aceptó la solicitud' else '🔴 Taller rechazó la solicitud' end,
      _etiqueta_ot(p_id) || case when p_aceptar then ': la unidad pasa a taller.' else ': ' || left(trim(p_motivo), 100) end,
      '{}'::jsonb);
  end if;
  perform _auditar('responder_solicitud_ot', 'ordenes_trabajo', p_id,
                   jsonb_build_object('aceptar', p_aceptar, 'motivo', p_motivo));
  return (select estado from ordenes_trabajo where id = p_id);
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
       o.cliente_empresa_id, ce.nombre as cliente, o.cobro_monto, o.cobrada_en, o.cobro_nota,
       o.permite_salida, u.propia as unidad_propia, o.movimiento_origen_id,
       oa.id as operador_id, oa.nombre as operador_asignado,
       o.autoriza_empresa_id, ae.nombre as autoriza_linea, _grupo_linea(o.autoriza_empresa_id) as autoriza_grupo
  from ordenes_trabajo o
  join unidades u on u.id = o.unidad_id
  left join proveedores pr on pr.id = o.proveedor_id
  left join perfiles pa on pa.id = o.autorizada_por
  left join perfiles pc on pc.id = o.creado_por
  left join empresas ce on ce.id = o.cliente_empresa_id
  left join empresas ae on ae.id = o.autoriza_empresa_id
  left join operadores oa on oa.id = _operador_de(o.unidad_id)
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
-- 3. Primero se autoriza; al autorizar se decide si va a taller
-- ---------------------------------------------------------------------
-- Fallas que caseta anotó en el movimiento (para preguntar al autorizar)
create or replace function fallas_de_movimiento(p_mov uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when puedo_autorizar() or puedo_supervisar() then
    nullif(concat_ws(E'\n',
      (select u.numero || ': ' || _fallas_en_caseta(m.id, m.tractocamion_id) from unidades u
        where u.id = m.tractocamion_id and _fallas_en_caseta(m.id, m.tractocamion_id) is not null),
      (select u.numero || ': ' || _fallas_en_caseta(m.id, m.caja_id) from unidades u
        where u.id = m.caja_id and _fallas_en_caseta(m.id, m.caja_id) is not null)), '') end
    from movimientos m where m.id = p_mov
$$;

drop function if exists autorizar_movimiento(uuid, text);
create or replace function autorizar_movimiento(p_movimiento uuid, p_motivo text, p_enviar_taller boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m movimientos;
begin
  perform _exigir(puedo_autorizar(), 'Tu usuario no tiene permiso para autorizar anomalías');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la autorización');

  select * into m from movimientos where id = p_movimiento for update;
  perform _exigir(m.id is not null, 'Movimiento no encontrado');
  perform _exigir(m.estado = 'pendiente_autorizacion', 'El movimiento no está pendiente de autorización');

  insert into autorizaciones (movimiento_id, autorizado_por, motivo)
  values (m.id, auth.uid(), trim(p_motivo));

  update movimientos set estado = 'confirmado', resuelto_por = auth.uid(), resuelto_en = now()
   where id = m.id;
  perform _aplicar_movimiento(m.id);
  if coalesce(p_enviar_taller, false) then
    begin
      perform _ot_desde_caseta(m.id);
    exception when others then
      raise warning 'No se pudo abrir la solicitud de OT: %', sqlerrm;
    end;
  end if;
  perform _auditar('autorizar_movimiento', 'movimientos', m.id,
                   jsonb_build_object('motivo', p_motivo, 'enviar_taller', p_enviar_taller));
  return jsonb_build_object('id', m.id, 'estado', 'confirmado');
end $$;

-- Al registrar: si queda pendiente de autorización, todavía no va a taller
create or replace function registrar_movimiento(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p->>'id')::uuid;
  v_nuevo  boolean := v_id is not null and not exists (select 1 from movimientos where id = v_id);
  v_unidad uuid;
  v_motivo text;
  v_taller boolean;
  r        jsonb;
begin
  if v_nuevo and nullif(p->>'linea_id', '') is null and _texto(p, 'linea_nombre') is not null then
    p := p || jsonb_build_object('linea_id', _empresa_por_nombre(p->>'linea_nombre'));
  end if;
  if v_nuevo and nullif(p->>'empresa_id', '') is null and _texto(p, 'empresa_nombre') is not null then
    p := p || jsonb_build_object('empresa_id', _empresa_por_nombre(p->>'empresa_nombre'));
  end if;

  r := _registrar_movimiento_v37(p);
  if not v_nuevo or coalesce((r->>'duplicado')::boolean, false) then
    return r;
  end if;

  if p->>'tipo_movimiento' = 'salida' then
    foreach v_unidad in array (select array_remove(array[m.tractocamion_id, m.caja_id], null)
                                 from movimientos m where m.id = v_id) loop
      v_motivo := _bloqueo_salida(v_unidad);
      if v_motivo is not null then
        raise exception 'La unidad % está %. No puede salir hasta que taller, la directora o el administrador la liberen.',
          (select numero from unidades where id = v_unidad), v_motivo using errcode = 'P0001';
      end if;
    end loop;
  end if;

  v_taller := coalesce((p->>'enviar_taller')::boolean, p->>'tipo_movimiento' = 'entrada');
  if v_taller and p->>'tipo_movimiento' in ('entrada', 'salida')
     and (select estado from movimientos where id = v_id) = 'confirmado' then
    begin
      perform _ot_desde_caseta(v_id);
    exception when others then
      raise warning 'No se pudo abrir la solicitud de OT desde caseta: %', sqlerrm;
    end;
  end if;
  return r;
end $$;

-- ---------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------
revoke execute on function _ids_config(text), _lineas_caseta(), _linea_viaje(uuid), _autoriza_para(uuid, uuid)
  from public, anon, authenticated;
-- La vista de OT la usa
revoke execute on function _grupo_linea(uuid) from public, anon;
grant execute on function _grupo_linea(uuid) to authenticated;
revoke execute on function lineas_taller(), guardar_lineas_caseta(jsonb), agregar_linea_caseta(text, text),
                           renombrar_linea(uuid, text), quitar_unidad_registrada(uuid), fallas_de_movimiento(uuid),
                           autorizar_movimiento(uuid, text, boolean)
  from public, anon;
grant execute on function lineas_taller(), guardar_lineas_caseta(jsonb), agregar_linea_caseta(text, text),
                          renombrar_linea(uuid, text), quitar_unidad_registrada(uuid), fallas_de_movimiento(uuid),
                          autorizar_movimiento(uuid, text, boolean)
  to authenticated;
