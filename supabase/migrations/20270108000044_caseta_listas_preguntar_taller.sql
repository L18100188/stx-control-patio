-- =====================================================================
-- STX Control de Patio — Versión 2.10.0
--
-- 1. Patio: la OT de la unidad (en solicitud, en taller o rechazada) se ve
--    en la lista y en la ficha mientras la unidad siga dentro.
-- 2. Una OT en solicitud no se cancela: taller la acepta o la rechaza.
-- 3. Caseta: las listas muestran solo lo que registró taller (operadores y
--    unidades) y las líneas que el administrador elige; cualquier otra línea
--    se escribe a mano ("OTRA").
-- 4. El guardia decide si una anomalía se manda a taller (algunas cajas son
--    de líneas externas que reparan ellas mismas).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. OT de las unidades que están dentro
-- ---------------------------------------------------------------------
-- Última OT de la unidad desde que entró (abierta, rechazada o cancelada)
create or replace function _ot_de_estancia(p_unidad uuid) returns ordenes_trabajo
language sql stable security definer set search_path = public as $$
  select o.* from ordenes_trabajo o
    left join estado_actual e on e.unidad_id = o.unidad_id
   where o.unidad_id = p_unidad
     and (_ot_abierta(o.estado)
          or (o.estado in ('rechazada', 'cancelada')
              and o.creado_en >= coalesce(e.fecha_ingreso, '-infinity'::timestamptz) - interval '1 hour'
              and coalesce(e.ubicacion::text, 'fuera') <> 'fuera'))
   order by _ot_abierta(o.estado) desc, o.creado_en desc
   limit 1
$$;

create or replace function taller_en_patio() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'unidad_id', e.unidad_id, 'ot', _folio_ot(o.folio), 'estado', o.estado,
           'falla', o.falla, 'motivo', o.motivo, 'permite_salida', o.permite_salida)), '[]'::jsonb)
    from estado_actual e
    cross join lateral _ot_de_estancia(e.unidad_id) o
   where mi_rol() is not null and e.ubicacion in ('patio', 'taller') and o.id is not null
$$;

create or replace function taller_de_unidad(p_unidad uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'propia', u.propia,
    'ot_id', o.id, 'ot', _folio_ot(o.folio), 'ot_estado', o.estado, 'ot_falla', o.falla,
    'permite_salida', o.permite_salida,
    'operador', (select nombre from operadores where id = _operador_de(u.id)),
    -- La última rechazada o cancelada sigue visible mientras la unidad esté dentro
    'ultima_id', c.id, 'ultima', _folio_ot(c.folio), 'ultima_estado', c.estado,
    'ultima_falla', c.falla, 'ultima_motivo', c.motivo)
    from unidades u
    left join ordenes_trabajo o on o.unidad_id = u.id and _ot_abierta(o.estado)
    left join lateral (select x.* from _ot_de_estancia(u.id) x where not _ot_abierta(x.estado)) c on o.id is null
   where u.id = p_unidad and mi_rol() is not null
$$;

-- ---------------------------------------------------------------------
-- 2. La solicitud no se cancela
-- ---------------------------------------------------------------------
create or replace function cancelar_ot(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para cancelar la OT');
  perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo de la cancelación');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(_ot_abierta(o.estado), 'La OT ya está cerrada');
  perform _exigir(o.estado <> 'solicitud', 'La solicitud no se cancela: acéptala o recházala');
  update ot_tramos set fin = now(), motivo = 'OT cancelada'
   where fin is null and tarea_id in (select id from ot_tareas where ot_id = p_id);
  update ot_tareas set estado = 'cancelada', actualizado_en = now()
   where ot_id = p_id and estado not in ('aprobada', 'cancelada');
  update ordenes_trabajo set motivo = trim(p_motivo) where id = p_id;
  perform _cambiar_estado_ot(p_id, 'cancelada', trim(p_motivo));
  perform _auditar('cancelar_ot', 'ordenes_trabajo', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

-- ---------------------------------------------------------------------
-- 3. Listas de caseta
-- ---------------------------------------------------------------------
-- Líneas que ve el guardia (las elige el administrador). Al principio, las del grupo.
update configuracion
   set valor = jsonb_set(valor, '{lineas_caseta}', to_jsonb(_lineas_grupo()))
 where clave = 'taller' and not (valor ? 'lineas_caseta');

create or replace function _lineas_caseta() returns uuid[]
language sql stable security definer set search_path = public as $$
  select case when jsonb_typeof(ajustes_taller() -> 'lineas_caseta') = 'array'
              then array(select x::uuid from jsonb_array_elements_text(ajustes_taller() -> 'lineas_caseta') x)
              else _lineas_grupo() end
$$;

-- Todo lo que caseta necesita para sus listas, en una sola consulta
create or replace function catalogo_caseta() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when mi_rol() is null then null else jsonb_build_object(
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.nombre)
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

-- Línea escrita a mano ("OTRA"): se usa la que tenga ese nombre o se crea
create or replace function _empresa_por_nombre(p_nombre text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_nombre text := upper(regexp_replace(trim(coalesce(p_nombre, '')), '\s+', ' ', 'g'));
  v_id uuid;
begin
  if v_nombre = '' then
    return null;
  end if;
  select id into v_id from empresas where upper(trim(nombre)) = v_nombre;
  if v_id is null then
    insert into empresas (nombre) values (v_nombre) on conflict do nothing returning id into v_id;
    if v_id is null then
      select id into v_id from empresas where upper(trim(nombre)) = v_nombre;
    end if;
  end if;
  return v_id;
end $$;

-- Ajustes: + líneas de caseta
create or replace function guardar_ajustes_taller(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_actual jsonb := ajustes_taller();
  v_nuevo  jsonb := v_actual;
  k text;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador cambia los ajustes de taller');
  foreach k in array array['monto_autorizacion', 'dias_aviso_gerencia', 'dias_aviso_documentos',
                           'rendimiento_minimo', 'folio_ot_inicial', 'rendimiento_maximo',
                           'diesel_folio_inicial', 'diesel_dias_imagenes', 'dias_fotos_ot'] loop
    if p ? k then
      perform _exigir(jsonb_typeof(p -> k) = 'number' and (p ->> k)::numeric > 0,
                      'El valor de ' || replace(k, '_', ' ') || ' debe ser un número mayor a cero');
      v_nuevo := jsonb_set(v_nuevo, array[k], p -> k);
    end if;
  end loop;
  foreach k in array array['tanque_capacidad_l', 'tanque_minimo_l'] loop
    if p ? k then
      perform _exigir(p -> k = 'null'::jsonb or (jsonb_typeof(p -> k) = 'number' and (p ->> k)::numeric > 0),
                      'El valor de ' || replace(k, '_', ' ') || ' debe ser un número mayor a cero');
      v_nuevo := jsonb_set(v_nuevo, array[k], p -> k);
    end if;
  end loop;
  perform _exigir(coalesce((v_nuevo ->> 'rendimiento_maximo')::numeric, 99) > coalesce((v_nuevo ->> 'rendimiento_minimo')::numeric, 0),
                  'El rendimiento máximo debe ser mayor al mínimo');
  perform _exigir((v_nuevo ->> 'tanque_minimo_l') is null or (v_nuevo ->> 'tanque_capacidad_l') is null
                  or (v_nuevo ->> 'tanque_minimo_l')::numeric < (v_nuevo ->> 'tanque_capacidad_l')::numeric,
                  'El mínimo del tanque debe ser menor a su capacidad');
  if p ? 'empresa_propia_id' then
    perform _exigir(p -> 'empresa_propia_id' = 'null'::jsonb
                    or exists (select 1 from empresas where id = (p ->> 'empresa_propia_id')::uuid),
                    'La línea seleccionada no existe');
    v_nuevo := jsonb_set(v_nuevo, '{empresa_propia_id}', p -> 'empresa_propia_id');
  end if;
  foreach k in array array['lineas_grupo', 'lineas_caseta'] loop
    if p ? k then
      perform _exigir(jsonb_typeof(p -> k) = 'array'
                      and not exists (select 1 from jsonb_array_elements_text(p -> k) x
                                       where not exists (select 1 from empresas where id::text = x)),
                      'Alguna línea seleccionada no existe');
      v_nuevo := jsonb_set(v_nuevo, array[k], p -> k);
    end if;
  end loop;
  update configuracion set valor = v_nuevo where clave = 'taller';
  perform _auditar('ajustes_taller', 'configuracion', null, jsonb_build_object('antes', v_actual, 'despues', v_nuevo));
  return v_nuevo;
end $$;

-- Alta de una línea desde ajustes (queda en la lista de caseta)
create or replace function agregar_linea_caseta(p_nombre text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador agrega líneas');
  perform _exigir(nullif(trim(coalesce(p_nombre, '')), '') is not null, 'Escribe el nombre de la línea');
  v_id := _empresa_por_nombre(p_nombre);
  update empresas set activo = true where id = v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 4. Registro de movimientos: línea a mano y el guardia decide si va a taller
-- ---------------------------------------------------------------------
-- Fallas anotadas en una entrada o una salida
create or replace function _fallas_en_caseta(p_mov uuid, p_unidad uuid) returns text
language sql stable security definer set search_path = public as $$
  select nullif(concat_ws(' · ',
    (select string_agg(pp.descripcion || coalesce(' (' || nullif(ip.observaciones, '') || ')', ''), ' · '
                       order by pp.orden)
       from inspecciones i
       join inspeccion_puntos ip on ip.inspeccion_id = i.id and ip.resultado = 'anomalia'
       join plantilla_puntos pp on pp.id = ip.plantilla_punto_id
      where i.movimiento_id = p_mov and i.unidad_id = p_unidad),
    (select nullif(concat_ws(' · ',
              (select string_agg(z.zona || ': ' || z.descripcion, ' · ')
                 from jsonb_to_recordset(coalesce(d -> 'danos', '[]')) as z(zona text, descripcion text)),
              (select string_agg('Llanta ' || l.posicion || coalesce(': ' || nullif(l.nota, ''), ''), ' · ')
                 from jsonb_to_recordset(coalesce(d -> 'llantas', '[]')) as l(posicion int, nota text)),
              (select string_agg(replace(a.key, '_', ' ') || ' ' || case a.value when 'falta' then 'FALTA' else 'DAÑADO' end, ' · ')
                 from jsonb_each_text(coalesce(d -> 'accesorios', '{}')) a where a.value <> 'ok')), '')
       from (select case when it.entrada_movimiento_id = p_mov then it.datos_entrada else it.datos_salida end as d
               from intercambios it
              where p_mov in (it.entrada_movimiento_id, it.salida_movimiento_id) and it.caja_id = p_unidad
              limit 1) x)), '')
$$;

-- Solicitud de OT por lo que caseta anotó (entrada o salida)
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
      perform pg_advisory_xact_lock(hashtext('folio_ot'));
      select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
        into v_folio from ordenes_trabajo;
      insert into ordenes_trabajo (folio, unidad_id, origen, falla, estado, movimiento_origen_id, cliente_empresa_id)
      values (v_folio, v_unidad, 'caseta', 'Reportado en caseta ' || v_cuando || ': ' || left(v_falla, 1000), 'solicitud', p_mov,
              _cliente_de(v_unidad))
      returning id into v_id;
      insert into ot_historial (ot_id, estado, nota) values (v_id, 'solicitud', 'Solicitud abierta desde caseta');
      perform _push(null, array['taller'], '🔧 Solicitud de OT desde caseta: unidad ' || v_num,
        _folio_ot(v_folio) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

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
  -- Línea o transportista escritos a mano ("OTRA")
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

  -- El guardia decide si las anomalías van a taller. Si la app no lo dice
  -- (versiones anteriores): en la entrada sí, en la salida no.
  v_taller := coalesce((p->>'enviar_taller')::boolean, p->>'tipo_movimiento' = 'entrada');
  if v_taller and p->>'tipo_movimiento' in ('entrada', 'salida') then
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
revoke execute on function _ot_de_estancia(uuid), _empresa_por_nombre(text), _lineas_caseta()
  from public, anon, authenticated;
revoke execute on function taller_en_patio(), catalogo_caseta(), agregar_linea_caseta(text) from public, anon;
grant execute on function taller_en_patio(), catalogo_caseta(), agregar_linea_caseta(text) to authenticated;
