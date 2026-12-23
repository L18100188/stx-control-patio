-- =====================================================================
-- Correcciones antes de probar la 2.7
--
-- 1. Diésel sin totalizador: la directora lo lleva en su propio sistema.
--    Se quitan las columnas, las lecturas guardadas, los ajustes, las
--    alertas que lo mencionaban y su rastro en la auditoría.
--    Una carga se anula si es la última de SU unidad.
-- 2. Operador asignado a cada tracto (017 - Fernando Alvarado), con
--    historial. Se puede cambiar: el operador pasa a otra unidad.
-- 3. Taller registra la entrada al patio de una unidad de STX (al darla
--    de alta o después). Si no está en patio, queda en el catálogo y
--    caseta la reconoce por su número al entrar.
-- 4. Las unidades de STX pasan a taller con una solicitud de OT: el
--    despachador (o el guardia) la pide, taller la acepta o la rechaza.
--    Al aceptar, la unidad pasa a "taller" en el inventario; al liberar,
--    cancelar o rechazar la OT, regresa al patio.
-- 5. OT de caja: sin kilometraje.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Diésel sin totalizador
-- ---------------------------------------------------------------------
drop view if exists v_diesel_cargas;
alter table diesel_cargas drop column diferencia_galones;
alter table diesel_cargas drop column totalizador_inicial;
alter table diesel_cargas drop column totalizador_final;
alter table diesel_cargas drop column totalizador_capturado;

update diesel_cargas
   set alertas = array(select x from unnest(alertas) x
                        where x not like '%sin registrar desde la carga anterior%'
                          and x not like '%avanzó el totalizador%')
 where exists (select 1 from unnest(alertas) x
                where x like '%sin registrar desde la carga anterior%' or x like '%avanzó el totalizador%');

update configuracion
   set valor = valor - 'diesel_totalizador_inicial' - 'diesel_totalizador_ajustado_en' - 'diesel_tolerancia_galones'
 where clave = 'taller';

update auditoria set datos = datos - 'totalizador_final' where accion = 'registrar_carga_diesel';
update auditoria set datos = null where accion = 'cambiar_totalizador_diesel';
update auditoria
   set datos = (datos #- '{antes,diesel_totalizador_inicial}' #- '{despues,diesel_totalizador_inicial}'
                      #- '{antes,diesel_totalizador_ajustado_en}' #- '{despues,diesel_totalizador_ajustado_en}'
                      #- '{antes,diesel_tolerancia_galones}' #- '{despues,diesel_tolerancia_galones}')
 where accion = 'ajustes_taller';

drop function if exists cambiar_totalizador_diesel(numeric, text);
drop function if exists _totalizador_diesel();

create view v_diesel_cargas as
select c.id, c.folio, 'D-' || c.folio as folio_texto, c.unidad_id, u.numero as unidad_numero,
       c.operador_id, o.nombre as operador, c.km, c.km_anterior, c.km - c.km_anterior as km_recorridos,
       c.galones, c.litros, c.rendimiento,
       c.precio_litro, round(c.litros * c.precio_litro, 2) as costo, c.alertas,
       cardinality(c.alertas) > 0 and c.revisada_en is null as por_revisar,
       c.revisada_en, pr.nombre as revisada_por, c.nota_revision, c.nota, c.imagenes, c.imagenes_borradas_en,
       c.anulada_en, c.motivo_anulacion, c.creado_en, pg.nombre as registrado_por
  from diesel_cargas c
  join unidades u on u.id = c.unidad_id
  left join operadores o on o.id = c.operador_id
  left join perfiles pr on pr.id = c.revisada_por
  left join perfiles pg on pg.id = c.registrado_por;
alter view v_diesel_cargas set (security_invoker = true);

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
  update configuracion set valor = v_nuevo where clave = 'taller';
  perform _auditar('ajustes_taller', 'configuracion', null, jsonb_build_object('antes', v_actual, 'despues', v_nuevo));
  return v_nuevo;
end $$;

-- ---------------------------------------------------------------------
-- 2. Operador asignado a cada tracto
-- ---------------------------------------------------------------------
create table asignaciones_operador (
  id           uuid primary key default gen_random_uuid(),
  unidad_id    uuid not null references unidades (id),
  operador_id  uuid not null references operadores (id),
  desde        timestamptz not null default now(),
  hasta        timestamptz,
  asignado_por uuid references perfiles (id) default auth.uid(),
  nota         text,
  check (hasta is null or hasta >= desde)
);
create unique index asignacion_activa_unidad   on asignaciones_operador (unidad_id)   where hasta is null;
create unique index asignacion_activa_operador on asignaciones_operador (operador_id) where hasta is null;
alter table asignaciones_operador enable row level security;
create policy lectura_asignaciones on asignaciones_operador for select to authenticated
  using (tengo_modulo('taller') or tengo_modulo('diesel') or administro_taller());
revoke insert, update, delete on asignaciones_operador from authenticated, anon;

create or replace function _operador_de(p_unidad uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select operador_id from asignaciones_operador where unidad_id = p_unidad and hasta is null
$$;

-- Asigna el operador a la unidad. Si el operador traía otra unidad, la
-- deja; si la unidad tenía otro operador, queda sin unidad.
-- p_operador null = la unidad se queda sin operador.
create or replace function asignar_operador(p_unidad uuid, p_operador uuid, p_nota text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_num        text;
  v_antes_op   uuid := _operador_de(p_unidad);
  v_antes_unid uuid;
begin
  perform _exigir(administro_taller(), 'Solo taller asigna operadores');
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

create or replace function historial_asignaciones(p_unidad uuid default null, p_operador uuid default null) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'unidad', u.numero, 'unidad_id', a.unidad_id, 'operador', o.nombre, 'operador_id', a.operador_id,
           'desde', a.desde, 'hasta', a.hasta, 'nota', a.nota, 'asignado_por', p.nombre)
         order by a.desde desc), '[]'::jsonb)
    from asignaciones_operador a
    join unidades u on u.id = a.unidad_id
    join operadores o on o.id = a.operador_id
    left join perfiles p on p.id = a.asignado_por
   where (tengo_modulo('taller') or administro_taller())
     and (p_unidad is null or a.unidad_id = p_unidad)
     and (p_operador is null or a.operador_id = p_operador)
$$;

-- Vistas con el operador asignado (columnas nuevas al final)
create or replace view v_unidades_propias as
select u.id, u.tipo, u.numero, u.placas, u.vin, u.marca, u.modelo, u.anio, u.motor, u.transmision,
       u.capacidad_tanque_l, u.fecha_compra, u.notas, u.km_actual, u.km_actualizado_en,
       u.baja_en, u.baja_motivo, (u.baja_en is null) as activa,
       coalesce(e.ubicacion::text, 'sin_registro') as ubicacion,
       e.ultima_fecha as ultimo_movimiento_fecha,
       op.nombre as ultimo_operador,
       coalesce(doc.vencidos, 0)   as documentos_vencidos,
       coalesce(doc.por_vencer, 0) as documentos_por_vencer,
       doc.proximo_vence,
       asg.operador_id, oa.nombre as operador_asignado, asg.desde as operador_desde,
       (select _folio_ot(ot.folio) from ordenes_trabajo ot where ot.unidad_id = u.id and _ot_abierta(ot.estado)) as ot_abierta
  from unidades u
  left join estado_actual e on e.unidad_id = u.id
  left join lateral (
    select o.nombre from movimientos m join operadores o on o.id = m.operador_id
     where u.id in (m.caja_id, m.tractocamion_id) and m.estado = 'confirmado'
     order by m.fecha_local desc limit 1
  ) op on true
  left join lateral (
    select count(*) filter (where estado = 'vencido')::int    as vencidos,
           count(*) filter (where estado = 'por_vencer')::int as por_vencer,
           min(vence) filter (where estado in ('vencido', 'por_vencer', 'vigente')) as proximo_vence
      from v_documentos_unidad d where d.unidad_id = u.id
  ) doc on true
  left join asignaciones_operador asg on asg.unidad_id = u.id and asg.hasta is null
  left join operadores oa on oa.id = asg.operador_id
 where u.propia;
alter view v_unidades_propias set (security_invoker = true);

create or replace view v_operadores_propios as
select o.id, o.nombre, o.numero_empleado, o.telefono, o.licencia, o.licencia_vence,
       o.activo, o.baja_en, o.baja_motivo, e.nombre as empresa,
       case
         when o.licencia_vence is null then 'sin_fecha'
         when o.licencia_vence < (now() at time zone 'America/Matamoros')::date then 'vencida'
         when o.licencia_vence <= (now() at time zone 'America/Matamoros')::date
                         + coalesce((ajustes_taller() ->> 'dias_aviso_documentos')::int, 30) then 'por_vencer'
         else 'vigente'
       end as estado_licencia,
       ul.fecha_local as ultimo_movimiento_fecha,
       ul.numero      as ultima_unidad,
       asg.unidad_id, ua.numero as unidad_asignada, asg.desde as unidad_desde
  from operadores o
  left join empresas e on e.id = o.empresa_id
  left join lateral (
    select m.fecha_local, coalesce(t.numero, c.numero) as numero
      from movimientos m
      left join unidades t on t.id = m.tractocamion_id
      left join unidades c on c.id = m.caja_id
     where m.operador_id = o.id and m.estado = 'confirmado'
     order by m.fecha_local desc limit 1
  ) ul on true
  left join asignaciones_operador asg on asg.operador_id = o.id and asg.hasta is null
  left join unidades ua on ua.id = asg.unidad_id
 where o.propio;
alter view v_operadores_propios set (security_invoker = true);

-- Al dar de baja al operador, deja su unidad
create or replace function _baja_operador_asignacion() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not new.activo and old.activo then
    update asignaciones_operador set hasta = now() where operador_id = new.id and hasta is null;
  end if;
  return null;
end $$;
create trigger baja_operador_asignacion after update of activo on operadores
  for each row execute function _baja_operador_asignacion();

-- ---------------------------------------------------------------------
-- 1b. Captura de diésel sin totalizador (el operador sale de la asignación)
-- ---------------------------------------------------------------------
create or replace function datos_carga_diesel(p_unidad uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare a jsonb := ajustes_taller();
begin
  perform _exigir(puedo_cargar_diesel(), 'No tienes permiso para registrar diésel');
  return jsonb_build_object(
    'folio', (select greatest(coalesce(max(folio) + 1, 0), coalesce((a ->> 'diesel_folio_inicial')::int, 1)) from diesel_cargas),
    'km_anterior', (select km from diesel_cargas where unidad_id = p_unidad and anulada_en is null order by folio desc limit 1),
    'fecha_anterior', (select creado_en from diesel_cargas where unidad_id = p_unidad and anulada_en is null order by folio desc limit 1),
    'km_actual', (select km_actual from unidades where id = p_unidad),
    'operador_id', _operador_de(p_unidad),
    'operador', (select nombre from operadores where id = _operador_de(p_unidad)),
    'rendimiento_minimo', coalesce((a ->> 'rendimiento_minimo')::numeric, 2.8),
    'rendimiento_maximo', coalesce((a ->> 'rendimiento_maximo')::numeric, 4));
end $$;

create or replace function registrar_carga_diesel(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  a        jsonb := ajustes_taller();
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_oper   uuid := nullif(p ->> 'operador_id', '')::uuid;
  v_km     numeric := (p ->> 'km')::numeric;
  v_gal    numeric := (p ->> 'galones')::numeric;
  v_kmini  numeric := nullif(p ->> 'km_inicial', '')::numeric;
  v_kmant  numeric;
  v_rend   numeric;
  v_folio  int;
  v_id     uuid;
  v_alertas text[] := '{}';
  v_num    text;
  v_img    text[];
  v_antes  numeric;
  v_despues numeric;
begin
  perform _exigir(puedo_cargar_diesel(), 'No tienes permiso para registrar diésel');
  perform _exigir(v_unidad is not null, 'Elige la unidad');
  select numero into v_num from unidades where id = v_unidad and tipo = 'tractocamion';
  perform _exigir(v_num is not null, 'Elige un tractocamión');
  v_oper := coalesce(v_oper, _operador_de(v_unidad));
  perform _exigir(v_oper is null or exists (select 1 from operadores where id = v_oper and activo), 'Elige un operador activo');
  perform _exigir(v_km is not null and v_km > 0, 'Captura el km actual de la unidad (tablero del camión)');
  perform _exigir(v_gal is not null and v_gal > 0, 'Captura los galones que marcó la bomba en esta carga');
  v_img := coalesce(array(select jsonb_array_elements_text(p -> 'imagenes')), '{}');
  perform _exigir(not exists (select 1 from unnest(v_img) r where r not like 'diesel/%'), 'Ruta de imagen no válida');

  -- Una carga a la vez: el folio va en orden
  perform pg_advisory_xact_lock(hashtext('diesel_cargas'));
  v_antes := _nivel_tanque_diesel();

  select km into v_kmant from diesel_cargas where unidad_id = v_unidad and anulada_en is null order by folio desc limit 1;
  if v_kmant is null and v_kmini is not null then
    perform _exigir(v_kmini > 0 and v_kmini < v_km, 'El km inicial debe ser menor al km actual');
    v_kmant := v_kmini;
  end if;
  perform _exigir(v_kmant is null or v_km > v_kmant,
    'El kilometraje (' || v_km || ') debe ser mayor al del relleno anterior de la unidad ' || v_num || ' (' || v_kmant || ')');

  if v_kmant is not null then
    v_rend := round((v_km - v_kmant) / (v_gal * 3.785), 2);
    if v_rend < coalesce((a ->> 'rendimiento_minimo')::numeric, 2.8) then
      v_alertas := v_alertas || ('Rendimiento bajo: ' || v_rend || ' km/L');
    elsif v_rend > coalesce((a ->> 'rendimiento_maximo')::numeric, 4) then
      v_alertas := v_alertas || ('Rendimiento muy alto: ' || v_rend || ' km/L (¿no se llenó el tanque o el km está mal?)');
    end if;
  end if;

  select greatest(coalesce(max(folio) + 1, 0), coalesce((a ->> 'diesel_folio_inicial')::int, 1))
    into v_folio from diesel_cargas;

  insert into diesel_cargas (folio, unidad_id, operador_id, km, km_anterior, galones, rendimiento, precio_litro,
                             alertas, nota, imagenes)
  values (v_folio, v_unidad, v_oper, v_km, v_kmant, v_gal, v_rend,
          (select precio_litro from diesel_pipas where anulada_en is null and precio_litro is not null
            order by fecha desc, creado_en desc limit 1),
          v_alertas, _texto(p, 'nota'), v_img)
  returning id into v_id;

  update unidades set km_actual = v_km, km_actualizado_en = now()
   where id = v_unidad and (km_actual is null or km_actual < v_km);

  v_despues := _nivel_tanque_diesel();
  if (a ->> 'tanque_minimo_l') is not null and v_despues is not null
     and v_despues < (a ->> 'tanque_minimo_l')::numeric
     and (v_antes is null or v_antes >= (a ->> 'tanque_minimo_l')::numeric) then
    perform _push(null, array['taller'], '⛽ Tanque de diésel bajo',
      'Quedan aproximadamente ' || round(v_despues) || ' litros. Hay que pedir pipa.',
      jsonb_build_object('pantalla', 'tanque'));
  end if;

  if cardinality(v_alertas) > 0 then
    insert into correos_avisos (tipo, referencia) values ('diesel', jsonb_build_object('carga_id', v_id));
    perform _push(null, array['taller'], '⛽ Revisar carga de diésel D-' || v_folio,
      'Unidad ' || v_num || ': ' || array_to_string(v_alertas, '. '),
      jsonb_build_object('pantalla', 'diesel', 'carga_id', v_id));
  end if;
  perform _auditar('registrar_carga_diesel', 'diesel_cargas', v_id, p - 'imagenes');
  return jsonb_build_object('id', v_id, 'folio', v_folio, 'litros', round(v_gal * 3.785, 1), 'rendimiento', v_rend,
                            'km_recorridos', v_km - v_kmant, 'km_inicial', v_kmant, 'alertas', to_jsonb(v_alertas),
                            'operador', (select nombre from operadores where id = v_oper));
end $$;

-- Sin totalizador, una carga se puede anular si es la última de su unidad
create or replace function anular_carga_diesel(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare c diesel_cargas;
begin
  perform _exigir(administro_taller(), 'Solo taller anula cargas de diésel');
  perform _exigir(not exists (select 1 from retenciones_taller where carga_id = p_id and liberada_en is null),
                  'La unidad está retenida por esta carga: no se anula. Taller la libera en Unidades retenidas cuando RH lo indique');
  perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo');
  perform pg_advisory_xact_lock(hashtext('diesel_cargas'));
  select * into c from diesel_cargas where id = p_id and anulada_en is null;
  perform _exigir(c.id is not null, 'La carga no existe o ya está anulada');
  perform _exigir(not exists (select 1 from diesel_cargas where anulada_en is null and unidad_id = c.unidad_id
                                and folio > c.folio),
                  'Solo se anula la última carga de la unidad. Anula primero las que siguen de esa unidad.');
  update diesel_cargas set anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = trim(p_motivo) where id = p_id;
  perform _auditar('anular_carga_diesel', 'diesel_cargas', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

create or replace function resumen_tanque_diesel() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  a jsonb := ajustes_taller();
  m record;
begin
  perform _exigir(administro_taller(), 'Solo taller ve el tanque');
  select litros, creado_en into m from diesel_mediciones order by creado_en desc limit 1;
  return jsonb_build_object(
    'capacidad', (a ->> 'tanque_capacidad_l')::numeric,
    'minimo', (a ->> 'tanque_minimo_l')::numeric,
    'nivel', round(_nivel_tanque_diesel(), 0),
    'medicion_litros', m.litros,
    'medicion_en', m.creado_en,
    'entradas_desde', coalesce((select sum(litros) from diesel_pipas where anulada_en is null and creado_en > m.creado_en), 0),
    'salidas_desde', coalesce((select sum(litros) from diesel_cargas where anulada_en is null and creado_en > m.creado_en), 0),
    'cargas_desde', (select count(*) from diesel_cargas where anulada_en is null and creado_en > m.creado_en),
    'litros_entrados', coalesce((select sum(litros) from diesel_pipas where anulada_en is null), 0),
    'litros_cargados', coalesce((select sum(litros) from diesel_cargas where anulada_en is null), 0),
    'por_revisar', (select count(*) from diesel_cargas where anulada_en is null and cardinality(alertas) > 0
                      and revisada_en is null),
    'precio_litro', (select precio_litro from diesel_pipas where anulada_en is null and precio_litro is not null
                      order by fecha desc, creado_en desc limit 1),
    'mediciones', coalesce((select jsonb_agg(x order by x.creado_en desc) from (
        select d.litros, d.estimado, round(d.litros - d.estimado, 1) as diferencia, d.nota, d.creado_en,
               p.nombre as registrado_por
          from diesel_mediciones d left join perfiles p on p.id = d.registrado_por
         order by d.creado_en desc limit 10) x), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- 3 y 4. Patio y taller
-- ---------------------------------------------------------------------
-- Mueve la unidad entre patio y taller con un movimiento confirmado
create or replace function _mover_ubicacion(p_unidad uuid, p_destino ubicacion_unidad, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare
  e   estado_actual;
  u   unidades;
  v_id uuid := gen_random_uuid();
begin
  select * into e from estado_actual where unidad_id = p_unidad;
  if e.unidad_id is null or e.ubicacion = 'fuera' or e.ubicacion = p_destino then
    return;
  end if;
  select * into u from unidades where id = p_unidad;
  insert into movimientos (id, tipo_movimiento, caja_id, tractocamion_id, ubicacion_destino, observaciones, estado,
                           registrado_por, fecha_local)
  values (v_id, 'cambio_ubicacion',
          case when u.tipo = 'caja' then u.id end, case when u.tipo = 'tractocamion' then u.id end,
          p_destino, p_nota, 'confirmado',
          coalesce((select id from perfiles where id = auth.uid()), e.actualizado_por),
          greatest(now(), e.ultima_fecha));
  perform _aplicar_movimiento(v_id);
end $$;

-- Aceptar la OT mete la unidad a taller; cerrarla la regresa al patio
create or replace function _ubicacion_por_ot() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (tg_op = 'INSERT' and new.estado <> 'solicitud' and _ot_abierta(new.estado))
     or (tg_op = 'UPDATE' and old.estado = 'solicitud' and new.estado <> 'solicitud' and _ot_abierta(new.estado)) then
    perform _mover_ubicacion(new.unidad_id, 'taller', 'Entra a taller con la ' || _folio_ot(new.folio));
  elsif tg_op = 'UPDATE' and _ot_abierta(old.estado) and not _ot_abierta(new.estado)
        and exists (select 1 from estado_actual where unidad_id = new.unidad_id and ubicacion = 'taller') then
    perform _mover_ubicacion(new.unidad_id, 'patio',
      'Sale de taller: ' || _folio_ot(new.folio) || ' ' || case new.estado when 'liberada' then 'liberada'
                                                                       when 'cancelada' then 'cancelada' else 'rechazada' end);
  end if;
  return null;
end $$;
create trigger ubicacion_por_ot after insert or update of estado on ordenes_trabajo
  for each row execute function _ubicacion_por_ot();

-- Nueva OT en solicitud (despachador, guardia o taller la piden)
create or replace function solicitar_ot(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_num    text;
  v_ot     ordenes_trabajo;
  v_folio  int;
  v_id     uuid;
  v_falla  text := _texto(p, 'falla');
  v_quien  text := (select nombre from perfiles where id = auth.uid());
begin
  perform _exigir(puedo_supervisar() or puedo_operar() or administro_taller(), 'No tienes permiso para pedir una OT');
  select numero into v_num from unidades where id = v_unidad and propia and baja_en is null;
  perform _exigir(v_num is not null, 'La solicitud de OT es para unidades de STX');
  perform _exigir(v_falla is not null, 'Describe la falla o lo que necesita la unidad');

  select * into v_ot from ordenes_trabajo where unidad_id = v_unidad and _ot_abierta(estado);
  if v_ot.id is not null then
    insert into ot_historial (ot_id, estado_anterior, estado, nota)
    values (v_ot.id, v_ot.estado, v_ot.estado, 'Falla reportada por ' || coalesce(v_quien, 'despacho') || ': ' || left(v_falla, 400));
    perform _push(null, array['taller'], 'Falla nueva en la unidad ' || v_num,
      _etiqueta_ot(v_ot.id) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_ot.id));
    return jsonb_build_object('ot_id', v_ot.id, 'folio_texto', _folio_ot(v_ot.folio), 'nueva', false);
  end if;

  perform pg_advisory_xact_lock(hashtext('folio_ot'));
  select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
    into v_folio from ordenes_trabajo;
  insert into ordenes_trabajo (folio, unidad_id, origen, prioridad, sistema, falla, puede_rodar, estado)
  values (v_folio, v_unidad, case when puedo_operar() and not puedo_supervisar() then 'caseta' else 'despacho' end,
          coalesce(_texto(p, 'prioridad'), 'normal'), _texto(p, 'sistema'), v_falla,
          (p ->> 'puede_rodar')::boolean, 'solicitud')
  returning id into v_id;
  insert into ot_historial (ot_id, estado, nota)
  values (v_id, 'solicitud', 'Solicitud de ' || coalesce(v_quien, 'despacho'));
  perform _push(null, array['taller'], '🔧 Solicitud de OT: unidad ' || v_num,
    coalesce(v_quien, 'Despacho') || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
  perform _auditar('solicitar_ot', 'ordenes_trabajo', v_id, p);
  return jsonb_build_object('ot_id', v_id, 'folio_texto', _folio_ot(v_folio), 'nueva', true);
end $$;

-- Taller acepta (pasa a diagnóstico y la unidad a taller) o rechaza la solicitud
create or replace function responder_solicitud_ot(p_id uuid, p_aceptar boolean, p_motivo text default null) returns text
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'Solo taller responde las solicitudes de OT');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(o.estado = 'solicitud', 'La OT ya no está en solicitud');
  if p_aceptar then
    perform _cambiar_estado_ot(p_id, 'diagnostico',
      'Solicitud aceptada' || coalesce(': ' || nullif(trim(coalesce(p_motivo, '')), ''), ''));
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

-- Las unidades de STX ya no se mandan a taller (ni se regresan) a mano
alter function registrar_cambio(jsonb) rename to _registrar_cambio_v38;
revoke execute on function _registrar_cambio_v38(jsonb) from public, anon, authenticated;

create or replace function registrar_cambio(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_folio int;
begin
  if p ->> 'tipo' = 'cambio_ubicacion' and not administro_taller()
     and not exists (select 1 from movimientos where id = (p ->> 'id')::uuid)
     and exists (select 1 from unidades where id = (p ->> 'unidad_id')::uuid and propia) then
    if p ->> 'ubicacion_destino' = 'taller' then
      raise exception 'Las unidades de STX pasan a taller con una solicitud de OT: toca «Solicitar OT» y taller la acepta.'
        using errcode = 'P0001';
    end if;
    select folio into v_folio from ordenes_trabajo
     where unidad_id = (p ->> 'unidad_id')::uuid and _ot_abierta(estado) and estado <> 'solicitud';
    if v_folio is not null then
      raise exception 'La unidad tiene la % abierta: regresa al patio cuando taller la libere.', _folio_ot(v_folio)
        using errcode = 'P0001';
    end if;
  end if;
  return _registrar_cambio_v38(p);
end $$;

-- Taller registra la entrada al patio de una unidad de STX
-- p: id (del movimiento), unidad_id, condicion_caja, cliente_id, km, operador_id, posicion,
--    observaciones, en_taller (bool) + falla, prioridad, puede_rodar, sistema
create or replace function entrada_taller(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := coalesce((p ->> 'id')::uuid, gen_random_uuid());
  u        unidades;
  v_conf   text;
  v_cond   condicion_caja;
  v_km     numeric := nullif(p ->> 'km', '')::numeric;
  v_oper   uuid := nullif(p ->> 'operador_id', '')::uuid;
  v_taller boolean := coalesce((p ->> 'en_taller')::boolean, false);
  v_folio  int;
  v_ot     uuid;
begin
  perform _exigir(administro_taller(), 'Solo taller registra estas entradas');
  if exists (select 1 from movimientos where id = v_id) then
    return jsonb_build_object('id', v_id, 'duplicado', true);
  end if;
  select * into u from unidades where id = (p ->> 'unidad_id')::uuid and propia and baja_en is null;
  perform _exigir(u.id is not null, 'Elige una unidad de STX activa');
  v_conf := _conflicto_unidad(u.id, 'entrada', now());
  perform _exigir(v_conf is null, v_conf);
  if u.tipo = 'caja' then
    begin
      v_cond := (p ->> 'condicion_caja')::condicion_caja;
    exception when others then v_cond := null;
    end;
    perform _exigir(v_cond is not null, 'Indica si la caja viene vacía o cargada');
    perform _exigir(v_cond <> 'cargada' or nullif(p ->> 'cliente_id', '') is not null, 'Elige el cliente de la carga');
  else
    perform _exigir(v_km is null or v_km > 0, 'El kilometraje debe ser mayor a cero');
    v_oper := coalesce(v_oper, _operador_de(u.id));
  end if;
  perform _exigir(not v_taller or _texto(p, 'falla') is not null, 'Describe la falla para abrir la OT');

  insert into movimientos (id, tipo_movimiento, tipo_operacion, caja_id, tractocamion_id, operador_id, empresa_id,
                           cliente_id, condicion_caja, observaciones, estado, registrado_por, fecha_local, posicion_patio)
  values (v_id, 'entrada', case when u.tipo = 'caja' then 'caja' else 'trompo' end::tipo_operacion,
          case when u.tipo = 'caja' then u.id end, case when u.tipo = 'tractocamion' then u.id end,
          case when u.tipo = 'tractocamion' then v_oper end, u.empresa_id,
          case when v_cond = 'cargada' then (p ->> 'cliente_id')::uuid end, v_cond,
          'Entrada registrada por taller' || coalesce(': ' || _texto(p, 'observaciones'), ''),
          'confirmado', auth.uid(), now(), _texto(p, 'posicion'));
  perform _aplicar_movimiento(v_id);

  if u.tipo = 'tractocamion' and v_km is not null then
    update unidades set km_actual = v_km, km_actualizado_en = now()
     where id = u.id and (km_actual is null or km_actual < v_km);
  end if;

  if v_taller then
    select id into v_ot from ordenes_trabajo where unidad_id = u.id and _ot_abierta(estado);
    if v_ot is null then
      perform pg_advisory_xact_lock(hashtext('folio_ot'));
      select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
        into v_folio from ordenes_trabajo;
      insert into ordenes_trabajo (folio, unidad_id, km, origen, prioridad, sistema, falla, puede_rodar, estado,
                                   movimiento_origen_id)
      values (v_folio, u.id, case when u.tipo = 'tractocamion' then v_km end, 'taller',
              coalesce(_texto(p, 'prioridad'), 'normal'), _texto(p, 'sistema'), _texto(p, 'falla'),
              (p ->> 'puede_rodar')::boolean, 'diagnostico', v_id)
      returning id into v_ot;
      insert into ot_historial (ot_id, estado, nota) values (v_ot, 'diagnostico', 'OT abierta al registrar la entrada');
    else
      perform _mover_ubicacion(u.id, 'taller', 'Entra a taller con su OT abierta');
    end if;
  end if;
  perform _auditar('entrada_taller', 'movimientos', v_id, p);
  return jsonb_build_object('id', v_id, 'ot_id', v_ot, 'duplicado', false);
end $$;

-- Unidades de STX que taller puede meter al patio (registradas fuera o sin registro)
create or replace function unidades_fuera_de_patio() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'tipo', u.tipo, 'numero', u.numero,
                                               'ubicacion', coalesce(e.ubicacion::text, 'sin_registro'),
                                               'km_actual', u.km_actual, 'operador_id', _operador_de(u.id))
                            order by u.tipo desc, u.numero), '[]'::jsonb)
    from unidades u left join estado_actual e on e.unidad_id = u.id
   where administro_taller() and u.propia and u.baja_en is null
     and (e.unidad_id is null or e.ubicacion = 'fuera')
$$;

-- Para la ficha de la unidad en el inventario: ¿es de STX?, OT y operador
create or replace function taller_de_unidad(p_unidad uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'propia', u.propia,
    'ot_id', o.id, 'ot', _folio_ot(o.folio), 'ot_estado', o.estado, 'ot_falla', o.falla,
    'permite_salida', o.permite_salida,
    'operador', (select nombre from operadores where id = _operador_de(u.id)))
    from unidades u
    left join ordenes_trabajo o on o.unidad_id = u.id and _ot_abierta(o.estado)
   where u.id = p_unidad and mi_rol() is not null
$$;

-- Caseta reconoce la unidad que taller dio de alta: si con la línea de STX
-- (o sin línea) no hay una exacta, usa la unidad de STX con ese número.
create or replace function _obtener_unidad(p_tipo tipo_unidad, p_numero text, p_empresa uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid;
  v_propia uuid := nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid;
begin
  perform _exigir(length(trim(coalesce(p_numero, ''))) > 0, 'Falta el número de ' || p_tipo::text);
  select id into v_id from unidades
   where tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero))
     and empresa_id is not distinct from p_empresa;
  if v_id is null and (p_empresa is null or p_empresa = v_propia) then
    select id into v_id from unidades
     where propia and tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero))
     order by (empresa_id is null) limit 1;
    if v_id is not null and p_empresa is not null then
      update unidades set empresa_id = p_empresa where id = v_id and empresa_id is null;
    end if;
  end if;
  if v_id is null then
    insert into unidades (tipo, numero, empresa_id)
    values (p_tipo, upper(trim(p_numero)), p_empresa)
    on conflict do nothing
    returning id into v_id;
    if v_id is null then  -- otro dispositivo la creó al mismo tiempo
      select id into v_id from unidades
       where tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero))
         and empresa_id is not distinct from p_empresa;
    end if;
  end if;
  return v_id;
end $$;

-- Al elegir la línea de STX en ajustes, las unidades de STX sin línea la toman
create or replace function _linea_propia_unidades() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_linea uuid := nullif(new.valor ->> 'empresa_propia_id', '')::uuid;
begin
  if new.clave = 'taller' and v_linea is not null
     and v_linea is distinct from nullif(old.valor ->> 'empresa_propia_id', '')::uuid then
    update unidades u set empresa_id = v_linea
     where u.propia and u.empresa_id is null
       and not exists (select 1 from unidades o where o.tipo = u.tipo and upper(trim(o.numero)) = upper(trim(u.numero))
                         and o.empresa_id = v_linea);
  end if;
  return null;
end $$;
create trigger linea_propia_unidades after update on configuracion
  for each row execute function _linea_propia_unidades();

-- La OT muestra el operador asignado a la unidad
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
       oa.id as operador_id, oa.nombre as operador_asignado
  from ordenes_trabajo o
  join unidades u on u.id = o.unidad_id
  left join proveedores pr on pr.id = o.proveedor_id
  left join perfiles pa on pa.id = o.autorizada_por
  left join perfiles pc on pc.id = o.creado_por
  left join empresas ce on ce.id = o.cliente_empresa_id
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
-- 5. OT de caja: sin kilometraje
-- ---------------------------------------------------------------------
create or replace function _ot_caja_sin_km() returns trigger
language plpgsql as $$
begin
  if new.km is not null and exists (select 1 from unidades where id = new.unidad_id and tipo = 'caja') then
    new.km := null;
  end if;
  return new;
end $$;
create trigger ot_caja_sin_km before insert or update of km on ordenes_trabajo
  for each row execute function _ot_caja_sin_km();

revoke execute on function _operador_de(uuid), _baja_operador_asignacion(), _mover_ubicacion(uuid, ubicacion_unidad, text),
  _ubicacion_por_ot(), _ot_caja_sin_km(), _linea_propia_unidades() from public, anon, authenticated;
revoke execute on function asignar_operador(uuid, uuid, text), historial_asignaciones(uuid, uuid), solicitar_ot(jsonb),
  responder_solicitud_ot(uuid, boolean, text), registrar_cambio(jsonb), entrada_taller(jsonb), unidades_fuera_de_patio(),
  taller_de_unidad(uuid) from public, anon;
grant execute on function asignar_operador(uuid, uuid, text), historial_asignaciones(uuid, uuid), solicitar_ot(jsonb),
  responder_solicitud_ot(uuid, boolean, text), registrar_cambio(jsonb), entrada_taller(jsonb), unidades_fuera_de_patio(),
  taller_de_unidad(uuid) to authenticated;
