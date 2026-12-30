-- =====================================================================
-- 3.2.0 · Operaciones Fase 2: nacional y órdenes de servicio
--
-- · Orden de servicio (OS-000001): lo que pidió el cliente, armada con
--   tramos libres. Cada tramo es un movimiento que cae en el tablero de
--   su área; el siguiente queda "listo para asignar" cuando el anterior
--   se entrega.
-- · Tramos nuevos: recepción de transfer externo (deja una impo en STX)
--   y entrega a transfer externo (se lleva una expo). Se marcan solos con
--   la entrada / salida de la caja en caseta.
-- · Viaje nacional: corto del mismo día, redondo (el regreso es su propio
--   tramo), paradas en varias bodegas, hitos, carta porte y POD.
-- · Seguimiento con un toque (fila, comida, verde, rojo, imprevisto...).
-- · Ofertas a permisionarios fuera de ruta (aceptó / rechazó y motivo).
-- · Cita en riesgo según el tiempo de traslado del lugar.
-- · Unidades libres por ciudad.
-- · Entrega de turno de despacho (nacional e internacional).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas y columnas
-- ---------------------------------------------------------------------
create sequence if not exists ops_folio_orden;

create table if not exists ops_ordenes (
  id              uuid primary key default gen_random_uuid(),
  folio           bigint not null default nextval('ops_folio_orden'),
  cliente         text not null,
  ref_cliente     text,
  contacto        text,
  caja_id         uuid references unidades (id),
  caja_de         text check (caja_de in ('stx', 'cliente', 'tsi', 'millennial', 'otro')),
  carga           text not null default 'cargada' check (carga in ('cargada', 'vacia')),
  sentido         text check (sentido in ('expo', 'impo')),
  origen_id       uuid references ops_lugares (id),
  destino_id      uuid references ops_lugares (id),
  cita_carga      timestamptz,
  cita_entrega    timestamptz,
  ruta            text,
  instrucciones   text,
  estado          text not null default 'solicitada'
                  check (estado in ('solicitada', 'confirmada', 'en_proceso', 'terminada', 'cancelada')),
  cancelado_motivo text,
  creado_por      uuid references perfiles (id),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz
);
create unique index if not exists ops_ordenes_folio on ops_ordenes (folio);
create index if not exists ops_ordenes_creado on ops_ordenes (creado_en desc);

alter table ops_movimientos add column if not exists orden_id uuid references ops_ordenes (id);
alter table ops_movimientos add column if not exists orden_paso int;
alter table ops_movimientos add column if not exists corto boolean not null default false;
alter table ops_movimientos add column if not exists redondo boolean not null default false;
alter table ops_movimientos add column if not exists regreso_de uuid references ops_movimientos (id);
alter table ops_movimientos add column if not exists carta_porte_folio text;
alter table ops_movimientos add column if not exists carta_porte_lista boolean not null default false;
alter table ops_movimientos add column if not exists ref_externa text;
alter table ops_movimientos add column if not exists hora_llega_carga timestamptz;
alter table ops_movimientos add column if not exists hora_sale_carga timestamptz;
alter table ops_movimientos add column if not exists hora_llega_destino timestamptz;
alter table ops_movimientos add column if not exists hora_descarga timestamptz;
alter table ops_movimientos add column if not exists pod_recibido boolean not null default false;
alter table ops_movimientos add column if not exists pod_en timestamptz;
create index if not exists ops_mov_orden on ops_movimientos (orden_id, orden_paso);

alter table ops_movimientos drop constraint if exists ops_movimientos_tipo_check;
alter table ops_movimientos add constraint ops_movimientos_tipo_check
  check (tipo in ('cruce_transfer', 'cruce_b1', 'colocacion', 'trompo', 'viaje_nacional', 'recepcion_externo', 'entrega_externo'));

alter table ops_historial drop constraint if exists ops_historial_campo_check;
alter table ops_historial add constraint ops_historial_campo_check
  check (campo in ('docs', 'op', 'asignacion', 'marca', 'alta', 'seguimiento', 'oferta', 'hito'));

-- Tiempo de traslado desde Nuevo Laredo (para la alerta de cita en riesgo)
alter table ops_lugares add column if not exists horas_traslado numeric(5, 1);

create table if not exists ops_paradas (
  id        uuid primary key default gen_random_uuid(),
  mov_id    uuid not null references ops_movimientos (id) on delete cascade,
  orden     int not null,
  lugar_id  uuid not null references ops_lugares (id),
  cita      timestamptz,
  llegada   timestamptz,
  salida    timestamptz,
  nota      text,
  unique (mov_id, orden)
);

create table if not exists ops_ofertas (
  id            uuid primary key default gen_random_uuid(),
  mov_id        uuid not null references ops_movimientos (id) on delete cascade,
  operador_id   uuid not null references operadores (id),
  respuesta     text not null default 'pendiente' check (respuesta in ('pendiente', 'acepto', 'rechazo')),
  motivo        text,
  ofrecido_por  uuid references perfiles (id),
  ofrecido_en   timestamptz not null default now(),
  respondido_en timestamptz
);
create index if not exists ops_ofertas_mov on ops_ofertas (mov_id, ofrecido_en desc);

create table if not exists ops_entregas_turno (
  id           uuid primary key default gen_random_uuid(),
  area         text not null check (area in ('americano', 'nacional')),
  entrega_por  uuid not null references perfiles (id),
  recibe_por   uuid not null references perfiles (id),
  notas        text,
  resumen      jsonb not null,
  creado_en    timestamptz not null default now(),
  recibido_en  timestamptz,
  check (entrega_por <> recibe_por)
);
create index if not exists ops_entregas_turno_en on ops_entregas_turno (area, creado_en desc);

alter table ops_ordenes enable row level security;
alter table ops_paradas enable row level security;
alter table ops_ofertas enable row level security;
alter table ops_entregas_turno enable row level security;
drop policy if exists lectura_ops on ops_ordenes;
drop policy if exists lectura_ops on ops_paradas;
drop policy if exists lectura_ops on ops_ofertas;
drop policy if exists lectura_ops on ops_entregas_turno;
create policy lectura_ops on ops_ordenes for select to authenticated using (_ops_veo());
create policy lectura_ops on ops_paradas for select to authenticated using (_ops_veo());
create policy lectura_ops on ops_ofertas for select to authenticated using (_ops_veo());
create policy lectura_ops on ops_entregas_turno for select to authenticated using (_ops_veo());

-- ---------------------------------------------------------------------
-- 2. Ayudantes
-- ---------------------------------------------------------------------
create or replace function _ops_folio_orden(p bigint) returns text
language sql immutable as $$ select 'OS-' || lpad(p::text, 6, '0') $$;

-- Cita en riesgo: no ha salido y ya no alcanza a llegar (traslado del lugar, 1 h si no está capturado)
create or replace function _ops_cita_estado(m ops_movimientos) returns text
language sql stable security definer set search_path = public as $$
  select case
    when m.hora_cita is null or m.estado_op not in ('pendiente', 'asignado') then null
    when now() > (m.fecha + m.hora_cita) at time zone 'America/Matamoros' then 'vencida'
    when now() + make_interval(mins => (coalesce((select l.horas_traslado from ops_lugares l
                                                  where l.id = coalesce((select pa.lugar_id from ops_paradas pa
                                                                          where pa.mov_id = m.id order by pa.orden limit 1),
                                                                         m.destino_id)), 1) * 60 + 30)::int)
         > (m.fecha + m.hora_cita) at time zone 'America/Matamoros' then 'en_riesgo'
    else null end
$$;

-- ¿Despacho da de alta un tramo sin asignar de una orden, aunque sea de otra área?
create or replace function _ops_tramo_de_orden(p jsonb, p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_id is null and nullif(p ->> 'orden_id', '') is not null
     and cardinality(coalesce(_ops_areas(), '{}')) > 0
     and nullif(p ->> 'unidad_id', '') is null and nullif(p ->> 'operador_id', '') is null
$$;

-- El estado de la orden sigue a sus tramos
create or replace function _ops_actualizar_orden(p_orden uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_total int; v_fin int; v_mov int;
begin
  select count(*) filter (where estado_op <> 'cancelado'),
         count(*) filter (where estado_op = 'entregado'),
         count(*) filter (where estado_op not in ('pendiente', 'asignado', 'cancelado'))
    into v_total, v_fin, v_mov
    from ops_movimientos where orden_id = p_orden;
  update ops_ordenes set
         estado = case when v_total > 0 and v_fin = v_total then 'terminada'
                       when v_mov > 0 then 'en_proceso'
                       when estado in ('en_proceso', 'terminada') then 'confirmada'
                       else estado end,
         actualizado_en = now()
   where id = p_orden and estado <> 'cancelada';
end $$;

-- Paradas del viaje: [{lugar | lugar_id, cita, nota}], en orden
create or replace function _ops_guardar_paradas(p_mov uuid, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  x jsonb; i int := 0;
begin
  for x in select * from jsonb_array_elements(coalesce(p, '[]'::jsonb)) loop
    continue when coalesce(nullif(x ->> 'lugar_id', ''), nullif(trim(coalesce(x ->> 'lugar', '')), '')) is null;
    i := i + 1;
    insert into ops_paradas (mov_id, orden, lugar_id, cita, nota)
    values (p_mov, i, coalesce(nullif(x ->> 'lugar_id', '')::uuid, _ops_lugar(x ->> 'lugar', true)),
            nullif(x ->> 'cita', '')::timestamptz, _texto(x, 'nota'))
    on conflict (mov_id, orden) do update set lugar_id = excluded.lugar_id, cita = excluded.cita, nota = excluded.nota,
           llegada = case when ops_paradas.lugar_id = excluded.lugar_id then ops_paradas.llegada end,
           salida = case when ops_paradas.lugar_id = excluded.lugar_id then ops_paradas.salida end;
  end loop;
  delete from ops_paradas where mov_id = p_mov and orden > i;
end $$;

-- ---------------------------------------------------------------------
-- 3. Movimientos (versiones con órdenes, tramos y viaje nacional)
-- ---------------------------------------------------------------------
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
  perform _exigir(coalesce(p ->> 'tipo', 'cruce_transfer') in ('cruce_transfer', 'colocacion', 'trompo', 'viaje_nacional',
                                                               'recepcion_externo', 'entrega_externo'),
                  'Servicio a cliente da de alta transfer, colocaciones, trompos y viajes nacionales de STX');
  perform _exigir(nullif(p ->> 'unidad_id', '') is null and nullif(p ->> 'operador_id', '') is null
                  and nullif(p ->> 'operador2_id', '') is null, 'La asignación de tracto y operador la hace despacho');
  if p_id is not null then
    select * into m from ops_movimientos where id = p_id;
    perform _exigir(m.estado_op = 'pendiente' and (_ops_es_stx(m.linea_id) or m.tipo in ('recepcion_externo', 'entrega_externo')),
                    'Ya está asignado: los cambios los hace despacho');
  end if;
  return true;
end $$;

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
    p := p - 'estado_docs' - 'forzar_motivo' - 'autorizo' - 'autorizo_medio';
  end if;
  v_carga := case when v_tipo = 'trompo' then 'trompo' else coalesce(nullif(p ->> 'carga', ''), 'cargada') end;
  perform _exigir(v_carga in ('cargada', 'vacia', 'trompo'), 'Carga no válida');
  perform _exigir(v_carga = 'trompo' or v_caja is not null or nullif(trim(coalesce(p ->> 'caja', '')), '') is not null,
                  'Falta la caja (o márcalo como trompo)');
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

create or replace function ops_disponibilidad(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_fecha date := coalesce(nullif(p ->> 'fecha', '')::date, (now() at time zone 'America/Matamoros')::date);
  v_mov   uuid := nullif(p ->> 'id', '')::uuid;
  v_tipo  text := coalesce(p ->> 'tipo', 'cruce_transfer');
  v_cruza boolean := v_tipo in ('cruce_transfer', 'cruce_b1', 'colocacion') or (v_tipo = 'trompo' and coalesce(nullif(p ->> 'area', ''), 'americano') = 'americano');
  x       jsonb;
  b       jsonb := '[]'::jsonb;
  a       jsonb := '[]'::jsonb;
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  for x in select * from jsonb_array_elements(jsonb_build_array(
             _ops_revisar_unidad(nullif(p ->> 'unidad_id', '')::uuid, v_fecha, v_mov, v_cruza),
             _ops_revisar_operador(nullif(p ->> 'operador_id', '')::uuid, v_fecha, v_mov),
             _ops_revisar_operador(nullif(p ->> 'operador2_id', '')::uuid, v_fecha, v_mov),
             _ops_revisar_caja(nullif(p ->> 'caja_id', '')::uuid, nullif(p ->> 'origen_id', '')::uuid, v_mov))) loop
    b := b || (x -> 'bloqueos');
    a := a || (x -> 'avisos');
  end loop;
  if v_tipo = 'viaje_nacional' and nullif(p ->> 'unidad_id', '') is not null and not coalesce((p ->> 'carta_porte_lista')::boolean, false) then
    a := a || to_jsonb('Falta la carta porte'::text);
  end if;
  if v_mov is not null and exists (
       select 1 from ops_movimientos x join ops_movimientos y on y.orden_id = x.orden_id and y.orden_paso < x.orden_paso
        where x.id = v_mov and y.estado_op not in ('entregado', 'cancelado')) then
    a := a || to_jsonb('El tramo anterior de la orden no ha terminado'::text);
  end if;
  if v_tipo = 'cruce_b1' and nullif(p ->> 'operador_id', '') is not null and nullif(p ->> 'operador2_id', '') is null then
    a := a || to_jsonb('Cruce B1 con un solo operador (normalmente va en team)'::text);
  end if;
  return jsonb_build_object('bloqueos', b, 'avisos', a, 'puede', jsonb_array_length(b) = 0);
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
    from (select 1) z
    left join unidades c on c.id = m.caja_id
    left join unidades t on t.id = m.unidad_id
$$;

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
    perform _exigir(p_estado not in ('ready', 'crossing', 'closed') or m.operador_id is not null,
                    'Primero asigna operador: los documentos se le entregan a él');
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

create or replace function ops_cancelar(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area) or (_ops_servicio() and m.estado_op = 'pendiente' and (_ops_es_stx(m.linea_id) or m.tipo in ('recepcion_externo', 'entrega_externo'))),
                  'No tienes permiso para operar esa área');
  perform _exigir(m.estado_op not in ('entregado', 'cancelado'), 'El movimiento ya está terminado');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la cancelación');
  update ops_movimientos set estado_op = 'cancelado', cancelado_motivo = trim(p_motivo), actualizado_en = now() where id = p_id;
  perform _ops_hist(p_id, 'op', m.estado_op, 'cancelado', trim(p_motivo));
  if m.orden_id is not null then
    perform _ops_actualizar_orden(m.orden_id);
  end if;
end $$;

create or replace function ops_tablero(p_desde date, p_hasta date, p_area text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  return coalesce((
    select jsonb_agg(_ops_fila(m) order by
             case when m.estado_op = 'pendiente' and exists (select 1 from ops_movimientos y where y.orden_id = m.orden_id
                                                              and y.orden_paso < m.orden_paso and y.estado_op not in ('entregado', 'cancelado'))
                  then 1 else 0 end,
             case m.estado_op when 'cruzando' then 0 when 'en_aduana' then 1 when 'en_camino' then 2 when 'asignado' then 3
                              when 'pendiente' then 4 when 'entregado' then 5 else 6 end,
             m.fecha, m.hora_cita nulls last, m.folio)
      from ops_movimientos m
     where (p_area is null or m.area = p_area)
       and ((m.fecha between p_desde and p_hasta)
            or (m.fecha < p_desde and m.estado_op not in ('entregado', 'cancelado')))), '[]'::jsonb);
end $$;

-- Marcas: AVC e inspección (Fase 1) + carta porte y POD
create or replace function ops_marcar(p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  update ops_movimientos set
         avc_tipo = case when p ? 'avc_tipo' then nullif(p ->> 'avc_tipo', '') else avc_tipo end,
         avc_fecha = case when p ? 'avc_fecha' then nullif(p ->> 'avc_fecha', '')::date else avc_fecha end,
         avc_rectificacion = coalesce((p ->> 'avc_rectificacion')::boolean, avc_rectificacion),
         inspeccionada = coalesce((p ->> 'inspeccionada')::boolean, inspeccionada),
         carta_porte_lista = coalesce((p ->> 'carta_porte_lista')::boolean, carta_porte_lista),
         carta_porte_folio = case when p ? 'carta_porte_folio' then _texto(p, 'carta_porte_folio') else carta_porte_folio end,
         pod_recibido = coalesce((p ->> 'pod_recibido')::boolean, pod_recibido),
         pod_en = case when (p ->> 'pod_recibido')::boolean then coalesce(pod_en, now())
                       when p ? 'pod_recibido' then null else pod_en end,
         actualizado_en = now()
   where id = p_id returning * into m;
  update ops_movimientos set avc_vence = _ops_avc_vence(m.avc_tipo, m.avc_fecha) where id = p_id returning * into m;
  perform _ops_hist(m.id, 'marca', null, p::text);
  return jsonb_build_object('id', m.id, 'avc_vence', m.avc_vence, 'avc_estado', _ops_avc_estado(m),
                            'inspeccionada', m.inspeccionada, 'avc_rectificacion', m.avc_rectificacion,
                            'carta_porte_lista', m.carta_porte_lista, 'pod_recibido', m.pod_recibido);
end $$;

-- Seguimiento con un toque: guarda la hora y lo que reporta el operador
create or replace function ops_seguimiento(p_id uuid, p_tipo text, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(p_tipo in ('reporte', 'fila', 'bano', 'comida', 'cargando', 'descargando', 'en_ruta', 'verde', 'rojo',
                             'imprevisto'), 'Tipo de seguimiento no válido');
  perform _exigir(p_tipo not in ('imprevisto', 'reporte') or nullif(trim(coalesce(p_nota, '')), '') is not null,
                  'Escribe qué pasó');
  if p_tipo = 'rojo' then
    update ops_movimientos set inspeccionada = true, actualizado_en = now() where id = p_id;
  end if;
  perform _ops_hist(p_id, 'seguimiento', null, p_tipo, nullif(trim(coalesce(p_nota, '')), ''));
end $$;

-- Hitos del viaje nacional; "descargado" lo da por entregado
create or replace function ops_hito(p_id uuid, p_hito text, p_parada uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(m.estado_op not in ('entregado', 'cancelado', 'pendiente'), 'Primero asigna y saca la unidad');
  perform _exigir(p_hito in ('llega_carga', 'sale_carga', 'llega_destino', 'descargado', 'llega_parada', 'sale_parada'),
                  'Hito no válido');
  if p_hito in ('llega_parada', 'sale_parada') then
    perform _exigir(exists (select 1 from ops_paradas where id = p_parada and mov_id = p_id), 'La parada no existe');
    update ops_paradas set llegada = case when p_hito = 'llega_parada' then coalesce(llegada, now()) else coalesce(llegada, now()) end,
                           salida = case when p_hito = 'sale_parada' then coalesce(salida, now()) else salida end
     where id = p_parada;
  end if;
  update ops_movimientos set
         estado_op = case when estado_op = 'asignado' then 'en_camino' else estado_op end,
         hora_salida = case when estado_op = 'asignado' then coalesce(hora_salida, now()) else hora_salida end,
         hora_llega_carga = case when p_hito = 'llega_carga' then coalesce(hora_llega_carga, now()) else hora_llega_carga end,
         hora_sale_carga = case when p_hito = 'sale_carga' then coalesce(hora_sale_carga, now()) else hora_sale_carga end,
         hora_llega_destino = case when p_hito in ('llega_destino', 'descargado') then coalesce(hora_llega_destino, now())
                                   else hora_llega_destino end,
         hora_descarga = case when p_hito = 'descargado' then coalesce(hora_descarga, now()) else hora_descarga end,
         actualizado_en = now()
   where id = p_id returning * into m;
  perform _ops_hist(p_id, 'hito', null, p_hito,
                    (select l.nombre from ops_paradas pa join ops_lugares l on l.id = pa.lugar_id where pa.id = p_parada));
  if p_hito = 'descargado' then
    perform ops_cambiar_estado(p_id, 'op', 'entregado', 'Descargado');
  elsif m.orden_id is not null then
    perform _ops_actualizar_orden(m.orden_id);
  end if;
  return _ops_fila((select x from ops_movimientos x where x.id = p_id));
end $$;

-- Ofertas a permisionarios (viajes fuera de su ruta contratada)
create or replace function ops_ofrecer(p_id uuid, p_operador uuid, p_nota text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos; v uuid;
begin
  select * into m from ops_movimientos where id = p_id;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(m.estado_op = 'pendiente', 'Solo se ofrecen movimientos por asignar');
  perform _exigir(exists (select 1 from operadores where id = p_operador and activo and baja_en is null), 'El operador no existe');
  perform _exigir(not exists (select 1 from ops_ofertas where mov_id = p_id and respuesta = 'pendiente'),
                  'Ya hay una oferta esperando respuesta');
  insert into ops_ofertas (mov_id, operador_id, motivo, ofrecido_por) values (p_id, p_operador, nullif(trim(coalesce(p_nota, '')), ''), auth.uid())
  returning id into v;
  perform _ops_hist(p_id, 'oferta', null, 'ofrecido', (select nombre from operadores where id = p_operador));
  return v;
end $$;

-- Respuesta del permisionario (hoy la captura despacho). Si acepta, se asigna con su tracto.
create or replace function ops_responder_oferta(p_oferta uuid, p_acepto boolean, p_motivo text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  o ops_ofertas; m ops_movimientos; v_unidad uuid; v_res jsonb; v_aviso text;
begin
  select * into o from ops_ofertas where id = p_oferta for update;
  perform _exigir(o.id is not null, 'La oferta no existe');
  perform _exigir(o.respuesta = 'pendiente', 'La oferta ya tiene respuesta');
  select * into m from ops_movimientos where id = o.mov_id;
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(p_acepto or nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe por qué lo rechazó');
  update ops_ofertas set respuesta = case when p_acepto then 'acepto' else 'rechazo' end,
         motivo = coalesce(nullif(trim(coalesce(p_motivo, '')), ''), motivo), respondido_en = now()
   where id = p_oferta;
  perform _ops_hist(m.id, 'oferta', 'ofrecido', case when p_acepto then 'acepto' else 'rechazo' end,
                    concat_ws(': ', (select nombre from operadores where id = o.operador_id), nullif(trim(coalesce(p_motivo, '')), '')));
  if p_acepto and m.estado_op = 'pendiente' then
    select a.unidad_id into v_unidad from asignaciones_operador a where a.operador_id = o.operador_id and a.hasta is null limit 1;
    if v_unidad is null then
      v_aviso := 'Aceptó; falta elegir su tracto';
      update ops_movimientos set operador_id = o.operador_id, actualizado_en = now() where id = m.id;
    else
      begin
        v_res := ops_guardar_movimiento(to_jsonb(m) || jsonb_build_object('operador_id', o.operador_id, 'unidad_id', v_unidad));
      exception when others then
        v_aviso := 'Aceptó, pero no se pudo asignar: ' || sqlerrm;
        update ops_movimientos set operador_id = o.operador_id, actualizado_en = now() where id = m.id;
      end;
    end if;
  end if;
  return jsonb_build_object('aviso', v_aviso);
end $$;

-- ---------------------------------------------------------------------
-- 4. Órdenes de servicio
-- ---------------------------------------------------------------------
create or replace function _ops_orden_fila(o ops_ordenes) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', o.id, 'folio', _ops_folio_orden(o.folio), 'cliente', o.cliente, 'ref_cliente', o.ref_cliente, 'contacto', o.contacto,
    'caja_id', o.caja_id, 'caja', (select numero from unidades where id = o.caja_id), 'caja_de', o.caja_de,
    'carga', o.carga, 'sentido', o.sentido,
    'origen_id', o.origen_id, 'origen', (select nombre from ops_lugares where id = o.origen_id),
    'destino_id', o.destino_id, 'destino', (select nombre from ops_lugares where id = o.destino_id),
    'cita_carga', o.cita_carga, 'cita_entrega', o.cita_entrega, 'ruta', o.ruta, 'instrucciones', o.instrucciones,
    'estado', o.estado, 'cancelado_motivo', o.cancelado_motivo, 'creado_en', o.creado_en,
    'creado_por', (select nombre from perfiles where id = o.creado_por),
    'tramos', coalesce((select jsonb_agg(_ops_fila(m) order by m.orden_paso, m.folio)
                          from ops_movimientos m where m.orden_id = o.id), '[]'::jsonb))
$$;

-- Guarda la orden. p.tramos (solo al crear): lista de movimientos sin asignar, en orden.
create or replace function ops_guardar_orden(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id   uuid := nullif(p ->> 'id', '')::uuid;
  o      ops_ordenes;
  v_caja uuid := nullif(p ->> 'caja_id', '')::uuid;
  x      jsonb;
  v_stx  uuid := (select id from empresas where upper(trim(nombre)) = 'STX' limit 1);
begin
  perform _exigir(_ops_servicio() or cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  perform _exigir(_texto(p, 'cliente') is not null, 'Falta el cliente');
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
    values (_texto(p, 'cliente'), _texto(p, 'ref_cliente'), _texto(p, 'contacto'), v_caja, nullif(p ->> 'caja_de', ''),
            coalesce(nullif(p ->> 'carga', ''), 'cargada'), nullif(p ->> 'sentido', ''),
            coalesce(nullif(p ->> 'origen_id', '')::uuid, _ops_lugar(p ->> 'origen', true)),
            coalesce(nullif(p ->> 'destino_id', '')::uuid, _ops_lugar(p ->> 'destino', true)),
            nullif(p ->> 'cita_carga', '')::timestamptz, nullif(p ->> 'cita_entrega', '')::timestamptz,
            _texto(p, 'ruta'), _texto(p, 'instrucciones'),
            case when coalesce((p ->> 'confirmada')::boolean, false) then 'confirmada' else 'solicitada' end, auth.uid())
    returning * into o;
    for x in select * from jsonb_array_elements(coalesce(p -> 'tramos', '[]'::jsonb)) loop
      perform ops_guardar_movimiento(jsonb_strip_nulls(jsonb_build_object(
        'cliente', o.cliente, 'caja_id', o.caja_id, 'carga', o.carga, 'sentido', o.sentido, 'guia', o.ref_cliente,
        'linea_id', v_stx)) || x - 'unidad_id' - 'operador_id' - 'operador2_id' - 'id'
        || jsonb_build_object('orden_id', o.id));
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

-- Confirmar o cancelar la orden (cancelar cancela los tramos que no han salido)
create or replace function ops_estado_orden(p_id uuid, p_estado text, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o ops_ordenes; t ops_movimientos;
begin
  select * into o from ops_ordenes where id = p_id for update;
  perform _exigir(o.id is not null, 'La orden no existe');
  perform _exigir(_ops_servicio() or cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  perform _exigir(p_estado in ('confirmada', 'cancelada'), 'Estado no válido');
  perform _exigir(o.estado not in ('terminada', 'cancelada'), 'La orden ya está cerrada');
  if p_estado = 'cancelada' then
    perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo');
    perform _exigir(not exists (select 1 from ops_movimientos where orden_id = p_id
                                  and estado_op in ('en_camino', 'en_aduana', 'cruzando')),
                    'Hay tramos en camino: termínalos o cancélalos uno por uno');
    for t in select * from ops_movimientos where orden_id = p_id and estado_op in ('pendiente', 'asignado') loop
      update ops_movimientos set estado_op = 'cancelado', cancelado_motivo = trim(p_motivo), actualizado_en = now() where id = t.id;
      perform _ops_hist(t.id, 'op', t.estado_op, 'cancelado', 'Orden cancelada: ' || trim(p_motivo));
    end loop;
    update ops_ordenes set estado = 'cancelada', cancelado_motivo = trim(p_motivo), actualizado_en = now() where id = p_id;
  else
    update ops_ordenes set estado = 'confirmada', actualizado_en = now() where id = p_id and estado = 'solicitada';
  end if;
  perform _auditar('ops_estado_orden', 'ops_ordenes', p_id, jsonb_build_object('estado', p_estado, 'motivo', p_motivo));
end $$;

-- Reordenar tramos (la operación no está escrita)
create or replace function ops_ordenar_tramos(p_orden uuid, p_ids uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare i int;
begin
  perform _exigir(_ops_servicio() or cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  perform _exigir((select count(*) from ops_movimientos where orden_id = p_orden and id = any (p_ids)) = cardinality(p_ids),
                  'Los tramos no son de esa orden');
  for i in 1 .. cardinality(p_ids) loop
    update ops_movimientos set orden_paso = i, actualizado_en = now() where id = p_ids[i];
  end loop;
end $$;

create or replace function ops_ordenes(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(_ops_orden_fila(o) order by
                     case o.estado when 'solicitada' then 0 when 'confirmada' then 1 when 'en_proceso' then 2 else 3 end,
                     o.folio desc)
                     from ops_ordenes o
                    where (o.creado_en at time zone 'America/Matamoros')::date between p_desde and p_hasta
                       or o.estado in ('solicitada', 'confirmada', 'en_proceso')), '[]'::jsonb);
end $$;

create or replace function ops_orden(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o ops_ordenes;
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  select * into o from ops_ordenes where id = p_id;
  perform _exigir(o.id is not null, 'La orden no existe');
  return _ops_orden_fila(o);
end $$;

-- ---------------------------------------------------------------------
-- 5. Detalle, recursos y lugares
-- ---------------------------------------------------------------------
create or replace function ops_movimiento(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m ops_movimientos;
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  select * into m from ops_movimientos where id = p_id;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  return _ops_fila(m) || jsonb_build_object(
    'historial', coalesce((select jsonb_agg(jsonb_build_object('campo', h.campo, 'de', h.de, 'a', h.a, 'nota', h.nota,
                                                               'por', pf.nombre, 'en', h.en) order by h.en, h.id)
                             from ops_historial h left join perfiles pf on pf.id = h.por where h.mov_id = m.id), '[]'::jsonb),
    'hitos', jsonb_build_object('llega_carga', m.hora_llega_carga, 'sale_carga', m.hora_sale_carga,
                                'llega_destino', m.hora_llega_destino, 'descargado', m.hora_descarga,
                                'pod_recibido', m.pod_recibido, 'pod_en', m.pod_en),
    'ofertas', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'operador', op.nombre, 'respuesta', o.respuesta,
                                                             'motivo', o.motivo, 'en', o.ofrecido_en, 'respondido_en', o.respondido_en)
                                          order by o.ofrecido_en)
                           from ops_ofertas o join operadores op on op.id = o.operador_id where o.mov_id = m.id), '[]'::jsonb),
    'tramos', case when m.orden_id is not null then
                (select jsonb_agg(jsonb_build_object('id', x.id, 'folio', _ops_folio(x.folio), 'paso', x.orden_paso, 'tipo', x.tipo,
                                                     'area', x.area, 'estado_op', x.estado_op,
                                                     'destino', (select nombre from ops_lugares where id = x.destino_id))
                                  order by x.orden_paso, x.folio)
                   from ops_movimientos x where x.orden_id = m.orden_id) end,
    'disponibilidad', case when m.estado_op in ('pendiente', 'asignado') then ops_disponibilidad(to_jsonb(m)) end);
end $$;

-- Lugares: con tiempo de traslado
create or replace function ops_guardar_lugar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid;
begin
  perform _exigir(cardinality(coalesce(_ops_areas(), '{}')) > 0 or _ops_servicio(), 'No tienes permiso');
  perform _exigir(nullif(p ->> 'horas_traslado', '') is null or (p ->> 'horas_traslado')::numeric between 0 and 99,
                  'Horas de traslado no válidas');
  perform _exigir(_texto(p, 'nombre') is not null, 'Escribe el nombre o alias del lugar');
  if v_id is null then
    insert into ops_lugares (nombre, tipo, lado, direccion, ciudad, notas, horas_traslado)
    values (upper(trim(p ->> 'nombre')), coalesce(p ->> 'tipo', 'bodega'), coalesce(p ->> 'lado', 'mx'),
            _texto(p, 'direccion'), _texto(p, 'ciudad'), _texto(p, 'notas'), nullif(p ->> 'horas_traslado', '')::numeric)
    returning id into v_id;
  else
    update ops_lugares set nombre = upper(trim(p ->> 'nombre')), tipo = coalesce(p ->> 'tipo', tipo),
           lado = coalesce(p ->> 'lado', lado), direccion = _texto(p, 'direccion'), ciudad = _texto(p, 'ciudad'),
           notas = _texto(p, 'notas'), horas_traslado = nullif(p ->> 'horas_traslado', '')::numeric, activo = coalesce((p ->> 'activo')::boolean, activo), actualizado_en = now()
     where id = v_id;
    perform _exigir(found, 'El lugar no existe');
  end if;
  perform _auditar('ops_guardar_lugar', 'ops_lugares', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Ya existe un lugar llamado ' || upper(trim(p ->> 'nombre')), errcode = 'P0001';
end $$;


create or replace function ops_recursos(p_fecha date, p_area text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return jsonb_build_object(
    'operadores', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'nombre', o.nombre, 'linea', e.nombre, 'linea_id', o.empresa_id, 'tipo', o.tipo_operador,
        'jornada', j.estado, 'jornada_nota', j.nota,
        'movimientos', (select count(*) from ops_movimientos m where (m.operador_id = o.id or m.operador2_id = o.id)
                          and m.fecha = p_fecha and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_operador(o.id, p_fecha, null)) order by o.nombre)
        from operadores o left join empresas e on e.id = o.empresa_id
        left join ops_jornadas j on j.operador_id = o.id and j.fecha = p_fecha
       where o.activo and o.baja_en is null and (p_area is null or _ops_area_operador(o) = p_area)), '[]'::jsonb),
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
         and (u.propia or _es_linea_grupo(u.empresa_id)
              or (coalesce(p_area, 'nacional') = 'nacional'
                  and exists (select 1 from asignaciones_operador a join operadores o on o.id = a.operador_id
                               where a.unidad_id = u.id and a.hasta is null and o.tipo_operador = 'permisionario')))), '[]'::jsonb),
    'lugares', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.nombre, 'tipo', l.tipo, 'lado', l.lado,
                                                             'ciudad', l.ciudad, 'direccion', l.direccion, 'notas', l.notas,
                                                             'activo', l.activo, 'horas_traslado', l.horas_traslado) order by l.nombre)
                          from ops_lugares l), '[]'::jsonb),
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.nombre)
                         from empresas e where e.activo), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(distinct m.cliente) from ops_movimientos m where m.cliente is not null), '[]'::jsonb),
    'areas', to_jsonb(_ops_areas()),
    'superviso', _ops_superviso(),
    'servicio', _ops_servicio() and cardinality(coalesce(_ops_areas(), '{}')) = 0,
    'linea_stx', (select id from empresas where upper(trim(nombre)) = 'STX' limit 1));
end $$;

create or replace function _ops_desde_caseta() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  m     ops_movimientos;
  v_hoy date := (new.fecha_local at time zone 'America/Matamoros')::date;
begin
  -- Recepción / entrega a un transfer externo: basta con que la caja entre o salga
  if new.estado = 'confirmado' and new.caja_id is not null and new.tipo_movimiento in ('entrada', 'salida')
     and not (tg_op = 'UPDATE' and old.estado = 'confirmado') then
    select * into m from ops_movimientos
     where estado_op = 'pendiente'
       and caja_id in (select c.id from unidades c where c.tipo = 'caja'
                          and upper(trim(c.numero)) = (select upper(trim(numero)) from unidades where id = new.caja_id))
       and tipo = case when new.tipo_movimiento = 'entrada' then 'recepcion_externo' else 'entrega_externo' end
     order by fecha, orden_paso nulls last, folio limit 1;
    if m.id is not null then
      update ops_movimientos set estado_op = 'entregado', hora_llegada = new.fecha_local, actualizado_en = now()
       where id = m.id;
      insert into ops_historial (mov_id, campo, de, a, nota, por)
      values (m.id, 'op', 'pendiente', 'entregado',
              case when new.tipo_movimiento = 'entrada' then 'Entrada de la caja en caseta' else 'Salida de la caja en caseta' end,
              new.registrado_por);
      if m.orden_id is not null then
        perform _ops_actualizar_orden(m.orden_id);
      end if;
      m := null;
    end if;
  end if;
  if new.estado <> 'confirmado' or new.tractocamion_id is null
     or new.tipo_movimiento not in ('entrada', 'salida')
     or (tg_op = 'UPDATE' and old.estado = 'confirmado') then
    return new;
  end if;
  if new.tipo_movimiento = 'salida' then
    select * into m from ops_movimientos
     where unidad_id = new.tractocamion_id and estado_op = 'asignado' and fecha between v_hoy - 1 and v_hoy
       and (caja_id is null or new.caja_id is null or caja_id = new.caja_id)
     order by (caja_id is not distinct from new.caja_id) desc, fecha, hora_cita nulls last, folio limit 1;
    if m.id is not null then
      update ops_movimientos set estado_op = 'en_camino', hora_salida = new.fecha_local, actualizado_en = now()
       where id = m.id;
      insert into ops_historial (mov_id, campo, de, a, nota, por)
      values (m.id, 'op', 'asignado', 'en_camino', 'Salida registrada en caseta', new.registrado_por);
      if m.orden_id is not null then
        perform _ops_actualizar_orden(m.orden_id);
      end if;
    end if;
  else
    select * into m from ops_movimientos o
     where o.unidad_id = new.tractocamion_id and o.estado_op in ('en_camino', 'en_aduana', 'cruzando')
       and exists (select 1 from ops_lugares l where l.id = o.destino_id and l.tipo = 'patio_stx')
     order by o.hora_salida nulls last limit 1;
    if m.id is not null then
      update ops_movimientos set estado_op = 'entregado', hora_llegada = new.fecha_local, actualizado_en = now(),
             estado_docs = case when estado_docs is not null then 'closed' end
       where id = m.id;
      insert into ops_historial (mov_id, campo, de, a, nota, por)
      values (m.id, 'op', m.estado_op, 'entregado', 'Entrada registrada en caseta', new.registrado_por);
      if m.orden_id is not null then
        perform _ops_actualizar_orden(m.orden_id);
      end if;
    end if;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------
-- 6. Entrega de turno de despacho (nacional e internacional)
-- ---------------------------------------------------------------------
create or replace function ops_resumen_turno(p_area text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_hoy date := (now() at time zone 'America/Matamoros')::date;
begin
  perform _exigir(p_area = any (coalesce(_ops_areas(), '{}')), 'No tienes permiso para esa área');
  return jsonb_build_object(
    'area', p_area,
    'por_asignar', coalesce((select jsonb_agg(_ops_fila(m) order by m.fecha, m.hora_cita nulls last, m.folio) from ops_movimientos m
                              where m.area = p_area and m.estado_op = 'pendiente' and m.fecha <= v_hoy + 1), '[]'::jsonb),
    'en_ruta', coalesce((select jsonb_agg(_ops_fila(m) order by m.hora_salida nulls last, m.folio) from ops_movimientos m
                          where m.area = p_area and m.estado_op in ('asignado', 'en_camino', 'en_aduana', 'cruzando')), '[]'::jsonb),
    'citas', coalesce((select jsonb_agg(_ops_fila(m) order by m.fecha, m.hora_cita) from ops_movimientos m
                        where m.area = p_area and m.estado_op in ('pendiente', 'asignado') and m.hora_cita is not null
                          and (m.fecha + m.hora_cita) at time zone 'America/Matamoros' between now() - interval '2 hours'
                                                                                        and now() + interval '12 hours'), '[]'::jsonb),
    'imprevistos', coalesce((select jsonb_agg(jsonb_build_object('folio', _ops_folio(m.folio), 'mov_id', m.id, 'tipo', h.a,
                                                                  'nota', h.nota, 'en', h.en) order by h.en desc)
                              from ops_historial h join ops_movimientos m on m.id = h.mov_id
                             where m.area = p_area and h.campo = 'seguimiento' and h.a in ('imprevisto', 'rojo')
                               and h.en > now() - interval '12 hours'), '[]'::jsonb),
    'recibe', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by p.nombre)
                         from perfiles p
                        where p.activo and p.id <> auth.uid()
                          and (p.modulos && array['ops_' || p_area, 'ops_supervisor', 'ops_manager']
                               or p.rol in ('admin', 'direccion'))), '[]'::jsonb),
    'pendiente_recibir', (select jsonb_build_object('id', e.id, 'entrega', pf.nombre, 'notas', e.notas, 'en', e.creado_en,
                                                    'resumen', e.resumen)
                            from ops_entregas_turno e join perfiles pf on pf.id = e.entrega_por
                           where e.area = p_area and e.recibe_por = auth.uid() and e.recibido_en is null
                           order by e.creado_en desc limit 1),
    'ultimas', coalesce((select jsonb_agg(x order by x ->> 'en' desc) from (
                           select jsonb_build_object('id', e.id, 'entrega', a.nombre, 'recibe', b.nombre, 'notas', e.notas,
                                                     'en', e.creado_en, 'recibido_en', e.recibido_en) x
                             from ops_entregas_turno e join perfiles a on a.id = e.entrega_por join perfiles b on b.id = e.recibe_por
                            where e.area = p_area order by e.creado_en desc limit 10) t), '[]'::jsonb));
end $$;

create or replace function ops_entregar_turno(p_area text, p_recibe uuid, p_notas text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; r jsonb := ops_resumen_turno(p_area);
begin
  perform _exigir(p_recibe <> auth.uid(), 'Elige a quien recibe el turno');
  perform _exigir(exists (select 1 from jsonb_array_elements(r -> 'recibe') x where (x ->> 'id')::uuid = p_recibe),
                  'Esa persona no despacha en esa área');
  insert into ops_entregas_turno (area, entrega_por, recibe_por, notas, resumen)
  values (p_area, auth.uid(), p_recibe, nullif(trim(coalesce(p_notas, '')), ''),
          jsonb_build_object('por_asignar', jsonb_array_length(r -> 'por_asignar'), 'en_ruta', jsonb_array_length(r -> 'en_ruta'),
                             'citas', jsonb_array_length(r -> 'citas'), 'imprevistos', jsonb_array_length(r -> 'imprevistos'),
                             'folios_por_asignar', (select coalesce(jsonb_agg(x -> 'folio'), '[]'::jsonb) from jsonb_array_elements(r -> 'por_asignar') x),
                             'folios_en_ruta', (select coalesce(jsonb_agg(x -> 'folio'), '[]'::jsonb) from jsonb_array_elements(r -> 'en_ruta') x)))
  returning id into v;
  perform _auditar('ops_entregar_turno', 'ops_entregas_turno', v, jsonb_build_object('area', p_area, 'recibe', p_recibe));
  return v;
end $$;

create or replace function ops_recibir_turno(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update ops_entregas_turno set recibido_en = now() where id = p_id and recibe_por = auth.uid() and recibido_en is null;
  perform _exigir(found, 'No hay entrega de turno pendiente para ti');
end $$;

-- ---------------------------------------------------------------------
-- 7. Permisos y tiempo real
-- ---------------------------------------------------------------------
revoke execute on function _ops_folio_orden(bigint), _ops_cita_estado(ops_movimientos), _ops_tramo_de_orden(jsonb, uuid),
  _ops_actualizar_orden(uuid), _ops_guardar_paradas(uuid, jsonb), _ops_orden_fila(ops_ordenes) from public, anon, authenticated;
revoke execute on function ops_seguimiento(uuid, text, text), ops_hito(uuid, text, uuid), ops_ofrecer(uuid, uuid, text),
  ops_responder_oferta(uuid, boolean, text), ops_guardar_orden(jsonb), ops_estado_orden(uuid, text, text),
  ops_ordenar_tramos(uuid, uuid[]), ops_ordenes(date, date), ops_orden(uuid), ops_resumen_turno(text),
  ops_entregar_turno(text, uuid, text), ops_recibir_turno(uuid) from public, anon;
grant execute on function ops_seguimiento(uuid, text, text), ops_hito(uuid, text, uuid), ops_ofrecer(uuid, uuid, text),
  ops_responder_oferta(uuid, boolean, text), ops_guardar_orden(jsonb), ops_estado_orden(uuid, text, text),
  ops_ordenar_tramos(uuid, uuid[]), ops_ordenes(date, date), ops_orden(uuid), ops_resumen_turno(text),
  ops_entregar_turno(text, uuid, text), ops_recibir_turno(uuid) to authenticated;
grant execute on function _ops_veo(), _ops_avc_vence(text, date) to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'ops_ordenes') then
    alter publication supabase_realtime add table ops_ordenes;
  end if;
end $$;
