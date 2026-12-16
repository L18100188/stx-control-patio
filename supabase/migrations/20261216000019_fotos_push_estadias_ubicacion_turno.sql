-- =====================================================================
-- 1. Fotos de evidencia (movimientos e incidencias). Van en el correo y
--    después se borran de Storage; queda solo el registro.
-- 2. Notificaciones en el teléfono (push) al despachador, admin y guardia.
-- 3. Reporte de estadías por línea y por caja.
-- 4. Ubicación en patio (fila/cajón) de cada unidad.
-- 5. Entrega de turno entre guardias, con firmas y correo.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Ajustes internos del servidor (sin acceso desde la app)
-- ---------------------------------------------------------------------
create table ajustes_servidor (
  clave text primary key,
  valor text not null
);
alter table ajustes_servidor enable row level security;
revoke all on ajustes_servidor from anon, authenticated;

-- Llama a la función de correos/notificaciones en cuanto hay algo nuevo.
-- La dirección la guarda la tarea programada (_tick_correos) cada 5 minutos.
create or replace function _despertar_funcion()
returns void language plpgsql security definer set search_path = public as $$
declare v_url text := (select valor from ajustes_servidor where clave = 'url_funcion');
begin
  if v_url is not null and to_regproc('net.http_post') is not null then
    perform net.http_post(url := v_url, body := '{}'::jsonb, headers := '{"Content-Type": "application/json"}'::jsonb);
  end if;
exception when others then
  null;  -- nunca detener un registro por no poder avisar
end $$;

-- ---------------------------------------------------------------------
-- 1. Fotos de evidencia
-- ---------------------------------------------------------------------
alter table evidencias add column incidencia_id uuid references incidencias (id);
alter table evidencias add column imagen_borrada_en timestamptz;
alter table evidencias alter column ruta_storage drop not null;
alter table evidencias drop constraint evidencia_con_destino;
alter table evidencias add constraint evidencia_con_destino
  check (num_nonnulls(movimiento_id, inspeccion_punto_id, sello_id, incidencia_id) >= 1);
alter table evidencias add constraint evidencias_ruta_check
  check (ruta_storage is null or ruta_storage like 'fotos/%');
create index evidencias_movimiento_idx on evidencias (movimiento_id) where movimiento_id is not null;
create index evidencias_incidencia_idx on evidencias (incidencia_id) where incidencia_id is not null;

-- Lectura: cualquier usuario activo (el despachador las ve al decidir)
do $$
begin
  if not exists (select 1 from pg_policies where tablename = 'evidencias' and policyname = 'lectura_usuarios_activos') then
    create policy lectura_usuarios_activos on evidencias for select to authenticated using (mi_rol() is not null);
  end if;
end $$;
revoke all on evidencias from anon;

-- Guarda las fotos de un payload: "fotos": [{"id": "...", "ruta": "fotos/<id>/1.jpg"}, ...]
create or replace function _guardar_fotos(p_fotos jsonb, p_movimiento uuid, p_incidencia uuid)
returns int language plpgsql security definer set search_path = public as $$
declare f jsonb; n int := 0;
begin
  if p_fotos is null or jsonb_typeof(p_fotos) <> 'array' then return 0; end if;
  perform _exigir(jsonb_array_length(p_fotos) <= 6, 'Máximo 6 fotos');
  for f in select * from jsonb_array_elements(p_fotos) loop
    perform _exigir(coalesce(f->>'ruta', '') like 'fotos/%', 'Ruta de foto no válida');
    insert into evidencias (id, movimiento_id, incidencia_id, ruta_storage, subido_por)
    values (coalesce((f->>'id')::uuid, gen_random_uuid()), p_movimiento, p_incidencia, f->>'ruta', auth.uid())
    on conflict (id) do nothing;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Fotos que ya se pueden borrar de Storage (solo para la función del servidor):
--   * de un movimiento: su correo ya salió y ya no espera decisión;
--   * de una incidencia: su correo ya salió y ya se atendió.
create or replace function evidencias_por_borrar(p_limite int default 200)
returns table (id uuid, ruta_storage text)
language sql stable security definer set search_path = public as $$
  select v.id, v.ruta_storage
    from evidencias v
    left join movimientos m on m.id = v.movimiento_id
    left join incidencias i on i.id = v.incidencia_id
   where v.ruta_storage is not null
     and (
       (v.movimiento_id is not null
        and m.estado not in ('pendiente_autorizacion', 'conflicto')
        and exists (select 1 from correos_pendientes c where c.movimiento_id = v.movimiento_id and c.enviado_en is not null))
       or
       (v.incidencia_id is not null and i.atendida_en is not null
        and exists (select 1 from correos_avisos a where a.tipo = 'incidencia'
                     and a.referencia->>'incidencia_id' = v.incidencia_id::text and a.enviado_en is not null))
     )
   order by v.creado_en
   limit p_limite
$$;

create or replace function marcar_evidencias_borradas(p_ids uuid[])
returns void language sql security definer set search_path = public as $$
  update evidencias set ruta_storage = null, imagen_borrada_en = now() where id = any (p_ids)
$$;

-- Fotos de un movimiento o incidencia (para la app)
create or replace function fotos_de(p_movimiento uuid default null, p_incidencia uuid default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'ruta', v.ruta_storage, 'borrada', v.ruta_storage is null)
                            order by v.creado_en), '[]')
    from evidencias v
   where mi_rol() is not null
     and ((p_movimiento is not null and v.movimiento_id = p_movimiento)
       or (p_incidencia is not null and v.incidencia_id = p_incidencia))
$$;

-- Incidencias con fotos
create or replace function reportar_incidencia(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid := (p->>'id')::uuid;
begin
  perform _exigir(mi_rol() is not null, 'Tu usuario no está activo');
  perform _exigir(v_id is not null, 'La incidencia no tiene id');
  if exists (select 1 from incidencias where id = v_id) then
    return jsonb_build_object('id', v_id, 'duplicado', true);
  end if;
  insert into incidencias (id, tipo, unidad_id, numero, linea, descripcion, origen, reportado_por)
  values (v_id, coalesce(p->>'tipo', 'otro'), (p->>'unidad_id')::uuid,
          nullif(upper(trim(p->>'numero')), ''), nullif(trim(p->>'linea'), ''),
          trim(p->>'descripcion'), p->>'origen', auth.uid());
  perform _guardar_fotos(p->'fotos', null, v_id);
  insert into correos_avisos (tipo, referencia) values ('incidencia', jsonb_build_object('incidencia_id', v_id));
  perform _auditar('reportar_incidencia', 'incidencias', v_id, p - 'id' - 'fotos');
  return jsonb_build_object('id', v_id, 'duplicado', false);
end $$;

-- Cuántas fotos tiene cada incidencia (columna nueva al final)
create or replace view v_incidencias as
select i.id, i.tipo, i.descripcion, i.origen, i.fecha, i.atendida_en, i.resolucion,
       coalesce(u.numero, i.numero) as numero,
       coalesce(e.nombre, i.linea)  as linea,
       u.tipo as tipo_unidad,
       pr.nombre as reportado_por, pa.nombre as atendida_por,
       (select count(*)::int from evidencias v where v.incidencia_id = i.id) as fotos
  from incidencias i
  left join unidades u  on u.id = i.unidad_id
  left join empresas e  on e.id = u.empresa_id
  left join perfiles pr on pr.id = i.reportado_por
  left join perfiles pa on pa.id = i.atendida_por;
alter view v_incidencias set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 4. Ubicación en patio (fila/cajón)
-- ---------------------------------------------------------------------
alter table estado_actual add column posicion text;
alter table estado_actual add column posicion_en timestamptz;
alter table estado_actual add column posicion_por uuid references perfiles (id);
alter table movimientos add column posicion_patio text;  -- la que se anotó al registrar la entrada

create table posiciones_historial (
  id         bigint generated always as identity primary key,
  unidad_id  uuid not null references unidades (id),
  posicion   text,
  anterior   text,
  usuario_id uuid references perfiles (id),
  fecha      timestamptz not null default now()
);
create index posiciones_historial_unidad_idx on posiciones_historial (unidad_id, fecha desc);
alter table posiciones_historial enable row level security;
create policy lectura_usuarios_activos on posiciones_historial for select to authenticated using (mi_rol() is not null);
revoke all on posiciones_historial from anon;

create or replace function _normalizar_posicion(p text) returns text
language sql immutable as $$
  select nullif(upper(regexp_replace(trim(coalesce(p, '')), '\s+', ' ', 'g')), '')
$$;

-- Al salir del patio (fuera o taller) la ubicación se borra; al volver a
-- entrar toma la que se anotó en la entrada.
create or replace function _estado_actual_posicion()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.ubicacion <> 'patio' then
    new.posicion := null; new.posicion_en := null; new.posicion_por := null;
  elsif tg_op = 'INSERT' or old.ubicacion <> 'patio' then
    select _normalizar_posicion(m.posicion_patio), case when m.posicion_patio is not null then now() end,
           case when m.posicion_patio is not null then m.registrado_por end
      into new.posicion, new.posicion_en, new.posicion_por
      from movimientos m where m.id = new.ultimo_movimiento_id;
  end if;
  return new;
end $$;
create trigger estado_actual_posicion before insert or update on estado_actual
  for each row execute function _estado_actual_posicion();

create or replace function asignar_posicion(p_unidad uuid, p_posicion text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_ant text; v_ubic ubicacion_unidad; v_nueva text := _normalizar_posicion(p_posicion);
begin
  perform _exigir(puedo_operar() or puedo_supervisar(), 'Tu usuario no puede cambiar ubicaciones');
  perform _exigir(v_nueva is null or length(v_nueva) <= 20, 'La ubicación es muy larga (máximo 20 caracteres)');
  select posicion, ubicacion into v_ant, v_ubic from estado_actual where unidad_id = p_unidad for update;
  perform _exigir(v_ubic = 'patio', 'La unidad no está en patio');
  update estado_actual set posicion = v_nueva, posicion_en = now(), posicion_por = auth.uid()
   where unidad_id = p_unidad;
  insert into posiciones_historial (unidad_id, posicion, anterior, usuario_id) values (p_unidad, v_nueva, v_ant, auth.uid());
  perform _auditar('asignar_posicion', 'unidades', p_unidad, jsonb_build_object('posicion', v_nueva, 'anterior', v_ant));
  return jsonb_build_object('unidad_id', p_unidad, 'posicion', v_nueva);
end $$;

-- v_unidades: columnas nuevas al final
create or replace view v_unidades as
select u.id, u.tipo, u.numero,
       e.ubicacion, e.condicion, e.situacion,
       c.nombre  as cliente,
       em.nombre as empresa,
       e.fecha_ingreso,
       case when e.ubicacion <> 'fuera' then now() - e.fecha_ingreso end as tiempo_en_patio,
       e.ultima_fecha as ultimo_movimiento_fecha,
       m.tipo_movimiento as ultimo_movimiento,
       p.nombre as registrado_por,
       coalesce(fa.cantidad, 0) as anomalias_entrada,
       fa.detalle               as detalle_anomalias_entrada,
       pa.nombre                as autorizo_entrada,
       au.motivo                as motivo_autorizacion,
       di.detalle               as danos_entrada,
       ent.id                   as entrada_id,
       e.posicion,
       e.posicion_en
  from unidades u
  join estado_actual e on e.unidad_id = u.id
  left join clientes c   on c.id = e.cliente_id
  left join empresas em  on em.id = u.empresa_id
  left join movimientos m on m.id = e.ultimo_movimiento_id
  left join perfiles p    on p.id = e.actualizado_por
  left join lateral (
    select m2.id from movimientos m2
     where u.id in (m2.caja_id, m2.tractocamion_id)
       and m2.tipo_movimiento = 'entrada' and m2.estado = 'confirmado'
     order by m2.fecha_local desc
     limit 1
  ) ent on e.ubicacion <> 'fuera'
  left join lateral (
    select count(*)::int as cantidad,
           string_agg((case i.elemento when 'caja' then pp.orden + 7 else pp.orden end) || '. ' || pp.descripcion
                      || coalesce(' (' || ip.observaciones || ')', ''), ' · '
                      order by i.elemento, pp.orden) as detalle
      from inspecciones i
      join inspeccion_puntos ip on ip.inspeccion_id = i.id and ip.resultado = 'anomalia'
      join plantilla_puntos pp  on pp.id = ip.plantilla_punto_id
     where i.movimiento_id = ent.id and i.unidad_id = u.id
  ) fa on true
  left join autorizaciones au on au.movimiento_id = ent.id and au.decision = 'autorizado'
  left join perfiles pa on pa.id = au.autorizado_por
  left join lateral (
    select nullif(concat_ws(' · ',
             (select string_agg(
                       case z.zona when 'lado_izquierdo' then 'Lado izquierdo' when 'lado_derecho' then 'Lado derecho'
                                   when 'frente' then 'Frente' when 'techo' then 'Techo' when 'piso' then 'Piso'
                                   when 'atras' then 'Atrás/puertas' else z.zona end || ': ' || z.descripcion, ' · ')
                from jsonb_to_recordset(coalesce(it.datos_entrada->'danos', '[]')) as z(zona text, descripcion text)),
             (select string_agg('Llanta ' || l.posicion || coalesce(': ' || nullif(l.nota, ''), ''), ' · ')
                from jsonb_to_recordset(coalesce(it.datos_entrada->'llantas', '[]')) as l(posicion int, nota text)),
             (select string_agg(replace(a.key, '_', ' ') || ' ' || case a.value when 'falta' then 'FALTA' else 'DAÑADO' end, ' · ')
                from jsonb_each_text(coalesce(it.datos_entrada->'accesorios', '{}')) a
               where a.value <> 'ok')
           ), '') as detalle
      from intercambios it
     where it.entrada_movimiento_id = ent.id and it.caja_id = u.id
  ) di on true;
alter view v_unidades set (security_invoker = true);

-- ---------------------------------------------------------------------
-- registrar_movimiento: además guarda fotos y ubicación en patio.
-- (La versión anterior queda como función interna.)
-- ---------------------------------------------------------------------
alter function registrar_movimiento(jsonb) rename to _registrar_movimiento_v17;
revoke execute on function _registrar_movimiento_v17(jsonb) from public, anon, authenticated;

create or replace function registrar_movimiento(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r     jsonb;
  v_id  uuid := (p->>'id')::uuid;
  v_pos text := _normalizar_posicion(p->>'posicion_patio');
  m     movimientos;
begin
  perform _exigir(v_pos is null or length(v_pos) <= 20, 'La ubicación es muy larga (máximo 20 caracteres)');
  r := _registrar_movimiento_v17(p);
  if coalesce((r->>'duplicado')::boolean, false) then
    return r;
  end if;
  perform _guardar_fotos(p->'fotos', v_id, null);
  select * into m from movimientos where id = v_id;
  if m.tipo_movimiento = 'entrada' and v_pos is not null then
    update movimientos set posicion_patio = v_pos where id = v_id;
    update estado_actual set posicion = v_pos, posicion_en = now(), posicion_por = auth.uid()
     where ultimo_movimiento_id = v_id and ubicacion = 'patio';
  end if;
  return r;
end $$;

-- ---------------------------------------------------------------------
-- 2. Notificaciones en el teléfono (push)
-- ---------------------------------------------------------------------
create table push_tokens (
  token          text primary key,
  usuario_id     uuid not null references perfiles (id),
  plataforma     text not null default 'android',
  actualizado_en timestamptz not null default now()
);
create index push_tokens_usuario_idx on push_tokens (usuario_id);
alter table push_tokens enable row level security;
revoke all on push_tokens from anon, authenticated;

create table push_cola (
  id           bigint generated always as identity primary key,
  usuario_id   uuid references perfiles (id),   -- un usuario...
  roles        text[],                          -- ...o todos los de estos roles
  titulo       text not null,
  cuerpo       text not null,
  datos        jsonb not null default '{}',
  creado_en    timestamptz not null default now(),
  tomado_en    timestamptz,
  enviado_en   timestamptz,
  intentos     int not null default 0,
  ultimo_error text,
  constraint push_con_destino check (usuario_id is not null or roles is not null)
);
create index push_cola_pend_idx on push_cola (creado_en) where enviado_en is null;
alter table push_cola enable row level security;
create policy lectura_admin on push_cola for select to authenticated using (mi_rol() = 'admin');
revoke all on push_cola from anon;

insert into configuracion (clave, valor) values ('push', '{"activo": true}') on conflict (clave) do nothing;

create or replace function registrar_push(p_token text, p_plataforma text default 'android')
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(mi_rol() is not null, 'Tu usuario no está activo');
  perform _exigir(length(coalesce(p_token, '')) between 20 and 4096, 'Token no válido');
  insert into push_tokens (token, usuario_id, plataforma, actualizado_en)
  values (p_token, auth.uid(), coalesce(p_plataforma, 'android'), now())
  on conflict (token) do update set usuario_id = excluded.usuario_id, plataforma = excluded.plataforma,
                                    actualizado_en = now();
end $$;

create or replace function quitar_push(p_token text)
returns void language sql security definer set search_path = public as $$
  delete from push_tokens where token = p_token and usuario_id = auth.uid()
$$;

-- ¿Este usuario tiene algún teléfono registrado? (para la pantalla de ajustes)
create or replace function mi_push()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('telefonos', (select count(*) from push_tokens where usuario_id = auth.uid()),
                            'activo', coalesce((select (valor->>'activo')::boolean from configuracion where clave = 'push'), true))
$$;

create or replace function _push(p_usuario uuid, p_roles text[], p_titulo text, p_cuerpo text, p_datos jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not coalesce((select (valor->>'activo')::boolean from configuracion where clave = 'push'), true) then
    return;
  end if;
  insert into push_cola (usuario_id, roles, titulo, cuerpo, datos)
  values (p_usuario, p_roles, p_titulo, p_cuerpo, coalesce(p_datos, '{}'));
  perform _despertar_funcion();
end $$;

-- Prueba desde la app (Correos y avisos)
create or replace function probar_push()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int;
begin
  perform _exigir(mi_rol() is not null, 'Tu usuario no está activo');
  select count(*) into n from push_tokens where usuario_id = auth.uid();
  perform _exigir(n > 0, 'Este usuario no tiene teléfonos registrados. Abre la app en el teléfono y acepta las notificaciones.');
  insert into push_cola (usuario_id, titulo, cuerpo, datos)
  values (auth.uid(), 'Prueba de notificación', 'Si ves este mensaje, las notificaciones funcionan.', '{"pantalla": "inicio"}');
  perform _despertar_funcion();
  return jsonb_build_object('telefonos', n);
end $$;

-- Para la función del servidor: toma un lote sin repetir y lo resuelve a tokens
create or replace function tomar_push(p_limite int default 50)
returns table (id bigint, titulo text, cuerpo text, datos jsonb, tokens text[])
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
begin
  return query
  with lote as (
    select c.id from push_cola c
     where c.enviado_en is null and c.intentos < 5
       and (c.tomado_en is null or c.tomado_en < now() - interval '2 minutes')
     order by c.creado_en
     limit p_limite
     for update skip locked
  ), marcado as (
    update push_cola c set tomado_en = now(), intentos = c.intentos + 1
      from lote where c.id = lote.id
    returning c.*
  )
  select k.id, k.titulo, k.cuerpo, k.datos,
         coalesce((select array_agg(distinct t.token)
                     from push_tokens t
                     join perfiles pf on pf.id = t.usuario_id and pf.activo
                    where t.usuario_id = k.usuario_id
                       or (k.roles is not null and pf.rol::text = any (k.roles))), '{}')
    from marcado k;
end $$;

create or replace function marcar_push(p_id bigint, p_error text default null)
returns void language sql security definer set search_path = public as $$
  update push_cola set enviado_en = case when p_error is null then now() else enviado_en end,
                       ultimo_error = p_error,
                       tomado_en = case when p_error is null then tomado_en end
   where id = p_id
$$;

create or replace function quitar_tokens_invalidos(p_tokens text[])
returns void language sql security definer set search_path = public as $$
  delete from push_tokens where token = any (p_tokens)
$$;

-- Avisos automáticos
create or replace function _push_movimiento()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_unidad text := _etiqueta_unidad(coalesce(new.caja_id, new.tractocamion_id));
  v_mov    text := case new.tipo_movimiento when 'entrada' then 'Entrada' else 'Salida' end;
begin
  if new.tipo_movimiento not in ('entrada', 'salida') then return new; end if;

  -- Nueva espera de autorización → despachadores y admin
  if new.estado in ('pendiente_autorizacion', 'conflicto')
     and (tg_op = 'INSERT' or old.estado is distinct from new.estado) then
    perform _push(null, array['admin', 'despachador'],
      'Unidad esperando autorización',
      v_mov || ' de ' || coalesce(v_unidad, 'unidad') || '. La caseta espera tu decisión.',
      jsonb_build_object('pantalla', 'pendientes', 'movimiento_id', new.id));
  end if;

  -- Ya hay decisión → el guardia que la registró
  if tg_op = 'UPDATE' and old.estado in ('pendiente_autorizacion', 'conflicto')
     and new.estado not in ('pendiente_autorizacion', 'conflicto') then
    perform _push(new.registrado_por, null,
      case when new.estado = 'confirmado' then '🟢 ' || v_mov || ' autorizada' else '🔴 ' || v_mov || ' rechazada' end,
      coalesce(v_unidad, 'Unidad') || case when new.estado = 'confirmado'
        then case when new.tipo_movimiento = 'salida' then ': puede salir.' else ': puede entrar.' end
        else ': no liberar.' end,
      jsonb_build_object('pantalla', 'pase', 'movimiento_id', new.id));
  end if;
  return new;
end $$;
create trigger movimientos_push after insert or update of estado on movimientos
  for each row execute function _push_movimiento();

create or replace function _push_incidencia()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform _push(null, array['admin', 'despachador'],
    'Incidencia reportada por caseta',
    coalesce(_etiqueta_unidad(new.unidad_id), nullif(new.numero, ''), 'Sin unidad') || ': ' || left(new.descripcion, 120),
    jsonb_build_object('pantalla', 'incidencias', 'incidencia_id', new.id));
  return new;
end $$;
create trigger incidencias_push after insert on incidencias
  for each row execute function _push_incidencia();

-- La tarea programada guarda la dirección de la función para poder
-- despertarla al instante; también cuenta los push pendientes.
create or replace function _tick_correos(p_url text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  nuevos int := _inventarios_programados();
  recordatorios int := _recordatorios_pendientes();
  conteo int := _aviso_conteo_diario();
  pendientes int;
begin
  if p_url is not null then
    insert into ajustes_servidor (clave, valor) values ('url_funcion', p_url)
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  select (select count(*) from correos_inventario where enviado_en is null and intentos < 5)
       + (select count(*) from correos_pendientes where enviado_en is null and intentos < 5)
       + (select count(*) from correos_avisos where enviado_en is null and intentos < 5)
       + (select count(*) from push_cola where enviado_en is null and intentos < 5)
       + (select count(*) from evidencias_por_borrar(1))
    into pendientes;
  if pendientes > 0 and p_url is not null and to_regproc('net.http_post') is not null then
    perform net.http_post(url := p_url, body := '{}'::jsonb, headers := '{"Content-Type": "application/json"}'::jsonb);
  end if;
  return jsonb_build_object('inventarios_nuevos', nuevos, 'recordatorios', recordatorios,
                            'aviso_conteo', conteo, 'pendientes', pendientes);
end $$;

-- ---------------------------------------------------------------------
-- 3. Estadías por línea y por caja
--    Una estadía = de la entrada confirmada a la salida confirmada.
--    Las cajas que siguen dentro cuentan hasta ahora.
-- ---------------------------------------------------------------------
create or replace function reporte_estadias(p_desde date, p_hasta date)
returns table (caja text, linea text, cliente text, entrada timestamptz, salida timestamptz,
               dentro boolean, dias numeric, dias_periodo numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare
  v_ini timestamptz := (p_desde::timestamp) at time zone 'America/Matamoros';
  v_fin timestamptz := ((p_hasta + 1)::timestamp) at time zone 'America/Matamoros';
begin
  perform _exigir(mi_rol() in ('admin', 'despachador', 'consulta'), 'No tienes acceso a reportes');
  perform _exigir(p_desde <= p_hasta, 'La fecha inicial debe ser antes de la final');
  return query
  with ev as (
    select m.caja_id, m.tipo_movimiento, m.fecha_local, m.cliente_id,
           lead(m.tipo_movimiento) over w as sig_tipo,
           lead(m.fecha_local)     over w as sig_fecha
      from movimientos m
     where m.tipo_operacion = 'caja' and m.caja_id is not null and m.estado = 'confirmado'
       and m.tipo_movimiento in ('entrada', 'salida')
    window w as (partition by m.caja_id order by m.fecha_local)
  ), estancias as (
    -- Estadías terminadas
    select ev.caja_id, ev.cliente_id, ev.fecha_local as ini, ev.sig_fecha as fin, false as sigue
      from ev where ev.tipo_movimiento = 'entrada' and ev.sig_tipo = 'salida'
    union all
    -- Cajas que siguen dentro (patio o taller)
    select ea.unidad_id, ea.cliente_id, ea.fecha_ingreso, null, true
      from estado_actual ea join unidades u on u.id = ea.unidad_id
     where u.tipo = 'caja' and ea.ubicacion <> 'fuera' and ea.fecha_ingreso is not null
  )
  select u.numero, coalesce(em.nombre, 'Sin línea'), cl.nombre, s.ini, s.fin, s.sigue,
         round((extract(epoch from (coalesce(s.fin, now()) - s.ini)) / 86400)::numeric, 1),
         round(greatest(0, extract(epoch from (least(coalesce(s.fin, now()), v_fin) - greatest(s.ini, v_ini))) / 86400)::numeric, 1)
    from estancias s
    join unidades u on u.id = s.caja_id
    left join empresas em on em.id = u.empresa_id
    left join clientes cl on cl.id = s.cliente_id
   where s.ini < v_fin and coalesce(s.fin, now()) >= v_ini
   order by coalesce(em.nombre, 'Sin línea'), u.numero, s.ini;
end $$;

-- ---------------------------------------------------------------------
-- 5. Entrega de turno
-- ---------------------------------------------------------------------
create table entregas_turno (
  id                 uuid primary key,             -- generado en el teléfono
  entrega_por        uuid not null references perfiles (id),
  recibe_por         uuid not null references perfiles (id),
  notas              text,
  resumen            jsonb not null,
  firma_entrega      text check (firma_entrega is null or firma_entrega like 'turnos/%'),
  firma_recibe       text check (firma_recibe is null or firma_recibe like 'turnos/%'),
  firmas_borradas_en timestamptz,
  creado_en          timestamptz not null default now(),
  constraint entrega_distintos check (entrega_por <> recibe_por)
);
create index entregas_turno_fecha_idx on entregas_turno (creado_en desc);
alter table entregas_turno enable row level security;
create policy lectura_usuarios_activos on entregas_turno for select to authenticated using (mi_rol() is not null);
revoke all on entregas_turno from anon;

alter table correos_avisos drop constraint correos_avisos_tipo_check;
alter table correos_avisos add constraint correos_avisos_tipo_check
  check (tipo in ('recordatorio', 'conteo', 'incidencia', 'conteo_faltante', 'entrega_turno'));

-- Qué se entrega: lo que hay en patio, lo pendiente y lo que pasó en el turno
create or replace function resumen_turno()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_desde timestamptz := greatest(
    coalesce((select max(creado_en) from entregas_turno), now() - interval '12 hours'),
    now() - interval '24 hours');
  hoy date := (now() at time zone 'America/Matamoros')::date;
begin
  perform _exigir(mi_rol() is not null, 'Tu usuario no está activo');
  return jsonb_build_object(
    'desde', v_desde,
    'hasta', now(),
    'entradas', (select count(*) from movimientos where tipo_movimiento = 'entrada' and recibido_en >= v_desde
                   and estado not in ('descartado')),
    'salidas',  (select count(*) from movimientos where tipo_movimiento = 'salida' and recibido_en >= v_desde
                   and estado not in ('descartado')),
    'cajas_cargadas', (select count(*) from v_unidades where tipo = 'caja' and ubicacion = 'patio' and condicion = 'cargada'),
    'cajas_vacias',   (select count(*) from v_unidades where tipo = 'caja' and ubicacion = 'patio' and condicion is distinct from 'cargada'),
    'tractos',        (select count(*) from v_unidades where tipo = 'tractocamion' and ubicacion = 'patio'),
    'en_taller',      (select count(*) from v_unidades where ubicacion = 'taller'),
    'retenidas',      (select count(*) from v_unidades where ubicacion <> 'fuera' and situacion = 'retenida'),
    'personas_dentro', (select count(*) from v_personas_dentro),
    'conteo_hoy', exists (select 1 from conteos k where k.cerrado_en is not null
                           and (k.cerrado_en at time zone 'America/Matamoros')::date = hoy),
    'pendientes', coalesce((
      select jsonb_agg(case m.tipo_movimiento when 'entrada' then 'Entrada' else 'Salida' end || ' de '
                       || coalesce(_etiqueta_unidad(coalesce(m.caja_id, m.tractocamion_id)), 'unidad') order by m.fecha_local)
        from movimientos m where m.estado in ('pendiente_autorizacion', 'conflicto')
         and m.tipo_movimiento in ('entrada', 'salida')), '[]'),
    'incidencias', coalesce((
      select jsonb_agg(coalesce(i.numero, 'Sin unidad') || ': ' || left(i.descripcion, 100) order by i.fecha)
        from v_incidencias i where i.atendida_en is null), '[]')
  );
end $$;

-- Guardias que pueden recibir el turno (activos, de caseta o admin, que no sea yo)
create or replace function guardias_para_turno()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by nombre), '[]')
    from perfiles
   where mi_rol() is not null and activo and rol in ('caseta', 'admin') and id <> auth.uid()
$$;

create or replace function registrar_entrega_turno(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p->>'id')::uuid;
  v_recibe uuid := (p->>'recibe_por')::uuid;
begin
  perform _exigir(puedo_operar(), 'Solo la caseta registra la entrega de turno');
  perform _exigir(v_id is not null, 'La entrega no tiene id');
  if exists (select 1 from entregas_turno where id = v_id) then
    return jsonb_build_object('id', v_id, 'duplicado', true);
  end if;
  perform _exigir(v_recibe is not null, 'Elige quién recibe el turno');
  perform _exigir(v_recibe <> auth.uid(), 'Quien recibe debe ser otro guardia');
  perform _exigir(exists (select 1 from perfiles where id = v_recibe and activo and rol in ('caseta', 'admin')),
                  'Quien recibe debe ser un guardia activo');
  perform _exigir(coalesce(p->>'firma_entrega', '') like 'turnos/%', 'Falta la firma de quien entrega');
  perform _exigir(coalesce(p->>'firma_recibe', '') like 'turnos/%', 'Falta la firma de quien recibe');

  insert into entregas_turno (id, entrega_por, recibe_por, notas, resumen, firma_entrega, firma_recibe)
  values (v_id, auth.uid(), v_recibe, nullif(trim(p->>'notas'), ''), resumen_turno(),
          p->>'firma_entrega', p->>'firma_recibe');
  insert into correos_avisos (tipo, referencia) values ('entrega_turno', jsonb_build_object('entrega_id', v_id));
  perform _auditar('entrega_turno', 'entregas_turno', v_id, jsonb_build_object('recibe_por', v_recibe));
  perform _despertar_funcion();
  return jsonb_build_object('id', v_id, 'duplicado', false);
end $$;

create view v_entregas_turno as
select t.id, t.creado_en, t.notas, t.resumen,
       pe.nombre as entrega, pr.nombre as recibe
  from entregas_turno t
  join perfiles pe on pe.id = t.entrega_por
  join perfiles pr on pr.id = t.recibe_por;
alter view v_entregas_turno set (security_invoker = true);

-- Firmas de la entrega ya enviadas por correo (para borrarlas)
create or replace function firmas_turno_por_borrar()
returns table (id uuid, rutas text[])
language sql stable security definer set search_path = public as $$
  select t.id, array_remove(array[t.firma_entrega, t.firma_recibe], null)
    from entregas_turno t
   where t.firmas_borradas_en is null
     and (t.firma_entrega is not null or t.firma_recibe is not null)
     and exists (select 1 from correos_avisos a where a.tipo = 'entrega_turno'
                  and a.referencia->>'entrega_id' = t.id::text and a.enviado_en is not null)
$$;

create or replace function marcar_firmas_turno_borradas(p_ids uuid[])
returns void language sql security definer set search_path = public as $$
  update entregas_turno set firma_entrega = null, firma_recibe = null, firmas_borradas_en = now() where id = any (p_ids)
$$;

-- ---------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------
revoke execute on function _despertar_funcion(), _guardar_fotos(jsonb, uuid, uuid), evidencias_por_borrar(int),
  marcar_evidencias_borradas(uuid[]), _estado_actual_posicion(), _push(uuid, text[], text, text, jsonb),
  tomar_push(int), marcar_push(bigint, text), quitar_tokens_invalidos(text[]), _push_movimiento(), _push_incidencia(),
  _tick_correos(text), firmas_turno_por_borrar(), marcar_firmas_turno_borradas(uuid[])
  from public, anon, authenticated;
grant execute on function evidencias_por_borrar(int), marcar_evidencias_borradas(uuid[]), tomar_push(int),
  marcar_push(bigint, text), quitar_tokens_invalidos(text[]), firmas_turno_por_borrar(), marcar_firmas_turno_borradas(uuid[])
  to service_role;

revoke execute on function fotos_de(uuid, uuid), reportar_incidencia(jsonb), asignar_posicion(uuid, text),
  registrar_movimiento(jsonb), registrar_push(text, text), quitar_push(text), mi_push(), probar_push(),
  reporte_estadias(date, date), resumen_turno(), guardias_para_turno(), registrar_entrega_turno(jsonb)
  from public, anon;
grant execute on function fotos_de(uuid, uuid), reportar_incidencia(jsonb), asignar_posicion(uuid, text),
  registrar_movimiento(jsonb), registrar_push(text, text), quitar_push(text), mi_push(), probar_push(),
  reporte_estadias(date, date), resumen_turno(), guardias_para_turno(), registrar_entrega_turno(jsonb)
  to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table entregas_turno;
  end if;
end $$;
