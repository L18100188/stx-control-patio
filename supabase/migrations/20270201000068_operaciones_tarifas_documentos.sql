-- 3.7.0: tarifas con lugar (país, estado y ciudad), borrar clientes, cliente obligatorio,
-- documentos obligatorios (faltantes o vencidos bloquean)
-- y jornada automática (en viaje / unidad en taller).

-- ---------------------------------------------------------------------
-- 1. Tarifas ligadas a lugares del catálogo
-- ---------------------------------------------------------------------
alter table ops_tarifas add column if not exists origen_lugar_id uuid references ops_lugares (id);
alter table ops_tarifas add column if not exists destino_lugar_id uuid references ops_lugares (id);

-- 'México', 'MX', 'EE.UU.', 'USA'… → 'mx' / 'us'
create or replace function _ops_pais(p text) returns text
language sql immutable as $$
  select case
    when p is null or trim(p) = '' then null
    when upper(translate(trim(p), 'ÉéÁá. ', 'EeAa')) in ('MX', 'MEX', 'MEXICO') then 'mx'
    when upper(translate(trim(p), 'ÉéÁá. ', 'EeAa')) in ('US', 'USA', 'EU', 'EUA', 'EEUU', 'ESTADOSUNIDOS', 'UNITEDSTATES') then 'us'
    else 'x' end
$$;

-- Lugar de una tarifa: el del catálogo con ese nombre o uno nuevo. País, estado y ciudad obligatorios.
create or replace function _ops_lugar_tarifa(p_nombre text, p_pais text, p_estado text, p_ciudad text, p_cual text) returns uuid
language plpgsql security definer set search_path = public as $$
declare l ops_lugares; v_pais text := _ops_pais(p_pais);
begin
  perform _exigir(v_pais is distinct from 'x', 'País no válido en el ' || p_cual || ' (usa México o EE.UU.)');
  select * into l from ops_lugares where upper(trim(nombre)) = upper(trim(p_nombre));
  if l.id is null then
    perform _exigir(v_pais is not null and nullif(trim(coalesce(p_estado, '')), '') is not null
                    and nullif(trim(coalesce(p_ciudad, '')), '') is not null,
                    'Falta país, estado o ciudad del ' || p_cual || ' ' || upper(trim(p_nombre)));
    insert into ops_lugares (nombre, tipo, lado, estado, ciudad)
    values (upper(trim(p_nombre)), 'cliente', v_pais, upper(trim(p_estado)), trim(p_ciudad)) returning * into l;
  else
    update ops_lugares set lado = coalesce(v_pais, lado),
           estado = coalesce(nullif(upper(trim(coalesce(p_estado, ''))), ''), estado),
           ciudad = coalesce(nullif(trim(coalesce(p_ciudad, '')), ''), ciudad), actualizado_en = now()
     where id = l.id returning * into l;
    perform _exigir(l.estado is not null and l.ciudad is not null,
                    'Falta estado o ciudad del ' || p_cual || ' ' || l.nombre);
  end if;
  return l.id;
end $$;


create or replace function ops_guardar_tarifa(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid; v_o uuid; v_d uuid;
begin
  perform _exigir(_ops_comercial(), 'No tienes permiso para cambiar tarifas');
  perform _exigir(nullif(p ->> 'cliente_id', '') is not null, 'Falta el cliente');
  perform _exigir(_texto(p, 'origen') is not null and _texto(p, 'destino') is not null, 'Falta el origen o el destino');
  perform _exigir(coalesce(p ->> 'moneda', 'USD') in ('USD', 'MXN'), 'Moneda no válida');
  perform _exigir(coalesce(nullif(p ->> 'flete', '')::numeric, 0) >= 0 and coalesce(nullif(p ->> 'cruce', '')::numeric, 0) >= 0, 'Importe no válido');
  v_o := _ops_lugar_tarifa(p ->> 'origen', p ->> 'pais_origen', coalesce(_texto(p, 'estado_origen'), _texto(p, 'edo_origen')),
                           p ->> 'ciudad_origen', 'origen');
  v_d := _ops_lugar_tarifa(p ->> 'destino', p ->> 'pais_destino', coalesce(_texto(p, 'estado_destino'), _texto(p, 'edo_destino')),
                           p ->> 'ciudad_destino', 'destino');
  p := p || jsonb_build_object('edo_origen', (select estado from ops_lugares where id = v_o),
                               'edo_destino', (select estado from ops_lugares where id = v_d));
  if v_id is null then
    insert into ops_tarifas (cliente_id, origen, edo_origen, destino, edo_destino, flete, cruce, moneda, notas, por)
    values ((p ->> 'cliente_id')::uuid, upper(trim(p ->> 'origen')), upper(_texto(p, 'edo_origen')), upper(trim(p ->> 'destino')),
            upper(_texto(p, 'edo_destino')), nullif(p ->> 'flete', '')::numeric, nullif(p ->> 'cruce', '')::numeric,
            coalesce(p ->> 'moneda', 'USD'), _texto(p, 'notas'), auth.uid())
    on conflict (cliente_id, upper(trim(origen)), upper(trim(destino))) do update
      set edo_origen = excluded.edo_origen, edo_destino = excluded.edo_destino, flete = excluded.flete, cruce = excluded.cruce,
          moneda = excluded.moneda, notas = excluded.notas, activo = true, por = auth.uid(), actualizado_en = now()
    returning id into v_id;
    update ops_tarifas set origen_lugar_id = v_o, destino_lugar_id = v_d where id = v_id;
  else
    update ops_tarifas set origen = upper(trim(p ->> 'origen')), edo_origen = upper(_texto(p, 'edo_origen')),
           destino = upper(trim(p ->> 'destino')), edo_destino = upper(_texto(p, 'edo_destino')),
           flete = nullif(p ->> 'flete', '')::numeric, cruce = nullif(p ->> 'cruce', '')::numeric,
           moneda = coalesce(p ->> 'moneda', moneda), notas = _texto(p, 'notas'),
           activo = coalesce((p ->> 'activo')::boolean, activo), por = auth.uid(), actualizado_en = now(),
           origen_lugar_id = v_o, destino_lugar_id = v_d
     where id = v_id;
    perform _exigir(found, 'La tarifa no existe');
  end if;
  return v_id;
end $$;

create or replace function ops_importar_tarifas(p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  x jsonb;
  v_cli uuid;
  v_nuevas int := 0;
  v_cambiadas int := 0;
  v_clientes int := (select count(*) from ops_clientes);
  v_omitidas int := 0;
  v_existe boolean;
  v_sin_lugar int := 0;
  v_errores jsonb := '[]'::jsonb;
  v_n int := 0;
begin
  perform _exigir(_ops_comercial(), 'No tienes permiso para cambiar tarifas');
  perform _exigir(jsonb_typeof(p_filas) = 'array' and jsonb_array_length(p_filas) <= 5000, 'Lista no válida (máximo 5000 renglones)');
  for x in select * from jsonb_array_elements(p_filas) loop
    v_n := v_n + 1;
    if _texto(x, 'cliente') is null or _texto(x, 'origen') is null or _texto(x, 'destino') is null then
      v_omitidas := v_omitidas + 1;
      continue;
    end if;
    v_cli := _ops_cliente_por_nombre(x ->> 'cliente');
    v_existe := exists (select 1 from ops_tarifas where cliente_id = v_cli and upper(trim(origen)) = upper(trim(x ->> 'origen'))
                          and upper(trim(destino)) = upper(trim(x ->> 'destino')));
    begin
      perform ops_guardar_tarifa(x || jsonb_build_object('cliente_id', v_cli));
    exception when others then
      v_sin_lugar := v_sin_lugar + 1;
      if jsonb_array_length(v_errores) < 20 then
        v_errores := v_errores || to_jsonb('Renglón ' || (v_n + 1) || ': ' || sqlerrm);
      end if;
      continue;
    end;
    if v_existe then v_cambiadas := v_cambiadas + 1; else v_nuevas := v_nuevas + 1; end if;
  end loop;
  perform _auditar('ops_importar_tarifas', 'ops_tarifas', null, jsonb_build_object('renglones', jsonb_array_length(p_filas)));
  return jsonb_build_object('nuevas', v_nuevas, 'actualizadas', v_cambiadas, 'omitidas', v_omitidas, 'sin_lugar', v_sin_lugar, 'errores', v_errores,
                            'clientes_nuevos', (select count(*) from ops_clientes) - v_clientes);
end $$;


create or replace function _ops_tarifa_json(t ops_tarifas) returns jsonb
language sql stable security definer set search_path = public as $$
  select to_jsonb(t) || jsonb_build_object(
    'origen_lugar', (select nombre from ops_lugares where id = t.origen_lugar_id),
    'pais_origen', (select lado from ops_lugares where id = t.origen_lugar_id),
    'estado_origen', (select estado from ops_lugares where id = t.origen_lugar_id),
    'ciudad_origen', (select ciudad from ops_lugares where id = t.origen_lugar_id),
    'destino_lugar', (select nombre from ops_lugares where id = t.destino_lugar_id),
    'pais_destino', (select lado from ops_lugares where id = t.destino_lugar_id),
    'estado_destino', (select estado from ops_lugares where id = t.destino_lugar_id),
    'ciudad_destino', (select ciudad from ops_lugares where id = t.destino_lugar_id))
$$;


create or replace function ops_tarifas() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(_ops_tarifa_json(t) || jsonb_build_object('cliente', c.nombre) order by c.nombre, t.origen, t.destino)
                     from ops_tarifas t join ops_clientes c on c.id = t.cliente_id where t.activo and c.eliminado_en is null), '[]'::jsonb);
end $$;


-- ---------------------------------------------------------------------
-- 2. Borrar clientes: sale del catálogo; los viajes conservan su nombre
-- ---------------------------------------------------------------------
alter table ops_clientes add column if not exists eliminado_en timestamptz;
alter table ops_clientes add column if not exists eliminado_por uuid references perfiles (id);

create or replace function ops_borrar_cliente(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare c ops_clientes;
begin
  perform _exigir(_ops_comercial(), 'No tienes permiso para borrar clientes');
  select * into c from ops_clientes where id = p_id for update;
  perform _exigir(c.id is not null and c.eliminado_en is null, 'El cliente no existe');
  update ops_clientes set eliminado_en = now(), eliminado_por = auth.uid(), activo = false,
         nombre = nombre || ' (borrado ' || to_char(now(), 'YYYYMMDDHH24MISS') || ')'
   where id = p_id;
  update ops_tarifas set activo = false where cliente_id = p_id;
  perform _auditar('ops_borrar_cliente', 'ops_clientes', p_id, jsonb_build_object('nombre', c.nombre));
end $$;


create or replace function ops_clientes() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(_ops_cliente_json(c) order by c.nombre) from ops_clientes c where c.eliminado_en is null), '[]'::jsonb);
end $$;

create or replace function ops_cliente(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c ops_clientes;
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  select * into c from ops_clientes where id = p_id;
  perform _exigir(c.id is not null, 'El cliente no existe');
  return _ops_cliente_json(c) || jsonb_build_object(
    'lista_tarifas', coalesce((select jsonb_agg(_ops_tarifa_json(t) order by t.origen, t.destino) from ops_tarifas t
                                where t.cliente_id = c.id and t.activo), '[]'::jsonb),
    'lista_plantillas', coalesce((select jsonb_agg(to_jsonb(p) order by p.nombre) from ops_plantillas p
                                   where p.cliente_id = c.id), '[]'::jsonb),
    'ultimos', coalesce((select jsonb_agg(_ops_fila(m) order by m.fecha desc, m.folio desc)
                          from (select * from ops_movimientos x
                                 where upper(trim(x.cliente)) = upper(trim(c.nombre)) and x.estado_op <> 'cancelado'
                                 order by x.fecha desc, x.folio desc limit 15) m), '[]'::jsonb),
    'lista_llamadas', coalesce((select jsonb_agg(to_jsonb(l) || jsonb_build_object('por_nombre', (select nombre from perfiles where id = l.por))
                                                 order by l.en desc)
                                 from (select * from ops_llamadas where cliente_id = c.id order by en desc limit 30) l), '[]'::jsonb));
end $$;

create or replace function ops_guardar_movimiento(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos; v jsonb;
begin
  if nullif(p ->> 'id', '') is not null and not _ops_crea_stx() then
    select * into m from ops_movimientos where id = (p ->> 'id')::uuid;
    if m.id is not null and not _ops_desp_crea(m.tipo, m.linea_id) then
      p := (p - 'paradas' - 'origen' - 'destino') || jsonb_build_object(
             'tipo', m.tipo, 'area', m.area, 'sentido', m.sentido, 'carga', m.carga, 'linea_id', m.linea_id,
             'cliente', m.cliente, 'guia', m.guia, 'origen_id', m.origen_id, 'destino_id', m.destino_id,
             'fecha', m.fecha, 'hora_cita', m.hora_cita, 'corto', m.corto, 'ref_externa', m.ref_externa);
    end if;
  end if;
  perform _exigir(nullif(p ->> 'operador_id', '') is null or nullif(p ->> 'operador2_id', '') is null
                  or p ->> 'operador_id' <> p ->> 'operador2_id', 'El operador 2 no puede ser el mismo que el operador 1');
  v := _ops_guardar_mov(p);
  -- Las solicitudes de STX llevan cliente (se revisa después: los demás errores tienen prioridad)
  if nullif(p ->> 'id', '') is null and nullif(p ->> 'orden_id', '') is null and _ops_crea_stx()
     and coalesce(p ->> 'tipo', '') not in ('trompo', 'recepcion_externo', 'entrega_externo')
     and coalesce(p ->> 'carga', '') <> 'trompo' then
    perform _exigir(_texto(p, 'cliente') is not null, 'Escribe el cliente');
  end if;
  return v;
end $$;


-- ---------------------------------------------------------------------
-- 4. Documentos obligatorios para asignar
--   Tracto: placas y póliza de seguro; B1/transfer además tarjeta de circulación, seguro USA,
--   TAG Laredo expo, TAG Laredo impo y TAG ANAM. Operador: licencia y examen médico;
--   B1/transfer además visa y gafete ANAM. Falta o vencido = no se asigna.
-- ---------------------------------------------------------------------
create or replace function _documentos_requeridos(p_servicio text) returns text[]
language sql immutable as $$
  select case when p_servicio = 'b1_transfer'
              then array['poliza_seguro', 'tarjeta_circulacion', 'seguro_usa', 'tag_laredo_expo', 'tag_laredo_impo', 'tag_anam']
              else array['poliza_seguro'] end
$$;

create or replace function _nombre_documento(p_tipo text) returns text
language sql immutable as $$
  select case p_tipo
    when 'poliza_seguro' then 'aseguranza' when 'tarjeta_circulacion' then 'tarjeta de circulación'
    when 'seguro_usa' then 'aseguranza USA' when 'tag_laredo_expo' then 'TAG Laredo expo'
    when 'tag_laredo_impo' then 'TAG Laredo impo' when 'tag_anam' then 'TAG ANAM'
    else replace(p_tipo, '_', ' ') end
$$;


create or replace function _ops_revisar_operador(p_operador uuid, p_fecha date, p_mov uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  o   operadores;
  j   ops_jornadas;
  d   jsonb;
  b   jsonb := '[]'::jsonb;
  a   jsonb := '[]'::jsonb;
  n   int;
begin
  if p_operador is null then
    return jsonb_build_object('bloqueos', b, 'avisos', a);
  end if;
  select * into o from operadores where id = p_operador;
  if o.id is null then
    return jsonb_build_object('bloqueos', jsonb_build_array('El operador no existe'), 'avisos', a);
  end if;
  if not o.activo or o.baja_en is not null then
    b := b || to_jsonb(o.nombre || ' está dado de baja');
  end if;
  for d in select * from jsonb_array_elements(coalesce(_documentos_operador(o), '[]'::jsonb)) loop
    continue when d ->> 'documento' = 'FAST';  -- se registra pero no es obligatorio
    if o.tipo_operador is distinct from 'permisionario' and (d ->> 'vence') is null then
      b := b || to_jsonb(o.nombre || ': falta registrar ' || lower(d ->> 'documento'));
    elsif (d ->> 'vence') is not null and (d ->> 'vence')::date < p_fecha then
      b := b || to_jsonb(o.nombre || ': ' || (d ->> 'documento') || ' vencido el ' || to_char((d ->> 'vence')::date, 'DD/MM/YYYY'));
    elsif (d ->> 'vence') is not null and (d ->> 'vence')::date <= p_fecha + 7 then
      a := a || to_jsonb(o.nombre || ': ' || (d ->> 'documento') || ' vence el ' || to_char((d ->> 'vence')::date, 'DD/MM/YYYY'));
    end if;
  end loop;
  select * into j from ops_jornadas where operador_id = p_operador and fecha = p_fecha;
  if j.estado is not null and j.estado <> 'trabajando' then
    b := b || to_jsonb(o.nombre || ' está ' || _ops_estado_jornada_texto(j.estado) || ' ese día');
  end if;
  select count(*) into n from ops_movimientos m
   where (m.operador_id = p_operador or m.operador2_id = p_operador)
     and m.estado_op in ('en_camino', 'en_aduana', 'cruzando') and m.id is distinct from p_mov;
  if n > 0 then
    a := a || to_jsonb(o.nombre || ' tiene un movimiento en curso');
  end if;
  return jsonb_build_object('bloqueos', b, 'avisos', a);
end $$;

create or replace function _ops_revisar_unidad(p_unidad uuid, p_fecha date, p_mov uuid, p_cruza boolean) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  u   unidades;
  b   jsonb := '[]'::jsonb;
  a   jsonb := '[]'::jsonb;
  v   text;
  e   estado_actual;
  n   int;
  r   record;
begin
  if p_unidad is null then
    return jsonb_build_object('bloqueos', b, 'avisos', a);
  end if;
  select * into u from unidades where id = p_unidad;
  if u.baja_en is not null then
    b := b || to_jsonb('Tracto ' || u.numero || ' dado de baja');
  end if;
  v := _bloqueo_salida(p_unidad);
  if v is not null then
    b := b || to_jsonb('Tracto ' || u.numero || ': ' || v);
  end if;
  if nullif(trim(coalesce(u.placas, '')), '') is null then
    b := b || to_jsonb('Tracto ' || u.numero || ': faltan las placas');
  end if;
  for r in select q.tipo, (select max(d.vence) from unidad_documentos d where d.unidad_id = p_unidad and d.tipo = q.tipo) as vence,
                  exists (select 1 from unidad_documentos d where d.unidad_id = p_unidad and d.tipo = q.tipo) as hay
             from unnest(_documentos_requeridos(case when p_cruza then 'b1_transfer' else coalesce(u.servicio, 'nacional') end)) q(tipo) loop
    if not r.hay then
      b := b || to_jsonb('Tracto ' || u.numero || ': falta registrar ' || _nombre_documento(r.tipo));
    elsif r.vence is not null and r.vence < p_fecha then
      b := b || to_jsonb('Tracto ' || u.numero || ': ' || _nombre_documento(r.tipo) || ' vencido el '
                         || to_char(r.vence, 'DD/MM/YYYY'));
    end if;
  end loop;
  -- Diésel: el rendimiento bajo ya retiene la unidad en taller (lo revisa _bloqueo_salida)
  select * into e from estado_actual where unidad_id = p_unidad;
  if e.ubicacion = 'fuera' then
    a := a || to_jsonb('Tracto ' || u.numero || ' está fuera del patio');
  end if;
  select count(*) into n from ops_movimientos m
   where m.unidad_id = p_unidad and m.estado_op in ('en_camino', 'en_aduana', 'cruzando') and m.id is distinct from p_mov;
  if n > 0 then
    a := a || to_jsonb('Tracto ' || u.numero || ' tiene un movimiento en curso');
  end if;
  return jsonb_build_object('bloqueos', b, 'avisos', a);
end $$;

create or replace function ops_recursos(p_fecha date, p_area text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return jsonb_build_object(
    'operadores', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'nombre', o.nombre, 'linea', e.nombre, 'linea_id', o.empresa_id, 'tipo', o.tipo_operador,
        'jornada', j.estado, 'jornada_nota', j.nota,
        -- Automática: en viaje o su unidad en taller (el despachador puede marcar otro estatus)
        'jornada_auto', case
          when exists (select 1 from ops_movimientos m where (m.operador_id = o.id or m.operador2_id = o.id)
                         and m.estado_op in ('en_camino', 'en_aduana', 'cruzando')
                         and (m.fecha = p_fecha or p_fecha = (now() at time zone 'America/Matamoros')::date)) then 'en_viaje'
          when exists (select 1 from asignaciones_operador a where a.operador_id = o.id and a.hasta is null
                         and _bloqueo_salida(a.unidad_id) is not null) then 'unidad_taller' end,
        'unidad_asignada', (select un.numero from asignaciones_operador a join unidades un on un.id = a.unidad_id
                             where a.operador_id = o.id and a.hasta is null limit 1),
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
       where o.activo and o.baja_en is null and o.propio and o.opera_stx and (p_area is null or _ops_area_operador(o) = p_area)), '[]'::jsonb),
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
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre, 'grupo', _grupo_linea(e.id)) order by e.nombre)
                         from empresas e where e.id = any (_lineas_caseta())), '[]'::jsonb),
    'alias', coalesce((select jsonb_agg(jsonb_build_object('tipo', a.tipo, 'texto', a.texto, 'ref_id', a.ref_id))
                        from ops_alias a), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(distinct m.cliente) from ops_movimientos m where m.cliente is not null), '[]'::jsonb),
    'areas', to_jsonb(_ops_areas()),
    'superviso', _ops_superviso(),
    'servicio', _ops_servicio() and cardinality(coalesce(_ops_areas(), '{}')) = 0,
    'linea_stx', (select id from empresas where upper(trim(nombre)) = 'STX' limit 1));
end $$;


revoke execute on function _ops_lugar_tarifa(text, text, text, text, text), _ops_tarifa_json(ops_tarifas)
  from public, anon, authenticated;
revoke execute on function ops_borrar_cliente(uuid) from public, anon;
grant execute on function ops_borrar_cliente(uuid) to authenticated;

