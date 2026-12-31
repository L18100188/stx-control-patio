set timezone = 'America/Matamoros';  -- las fechas del sistema son de Nuevo Laredo
-- =====================================================================
-- Pruebas de aceptación del modelo de datos (sección 10 del plan)
-- Ejecutar con: supabase/tests/correr_pruebas.sh
-- =====================================================================
\set ON_ERROR_STOP on
set client_min_messages = notice;
\pset tuples_only on
\o /dev/null

-- ---------------------------------------------------------------------
-- Ayudantes de prueba
-- ---------------------------------------------------------------------
create schema pruebas;
grant usage on schema pruebas to authenticated, anon;

create function pruebas.ok(cond boolean, etiqueta text) returns void language plpgsql as $$
begin
  if cond is distinct from true then raise exception 'FALLÓ: %', etiqueta; end if;
  raise notice 'OK  %', etiqueta;
end $$;

create function pruebas.falla(sql text, contiene text, etiqueta text) returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FALLÓ (no dio error): %', etiqueta;
exception when others then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  if position(lower(contiene) in lower(sqlerrm)) = 0 then
    raise exception 'FALLÓ: % — error inesperado: %', etiqueta, sqlerrm;
  end if;
  raise notice 'OK  % (rechazado: %)', etiqueta, sqlerrm;
end $$;

-- Inspección completa; p_anomalia = número de punto con anomalía (0 = ninguna)
create function pruebas.insp(p_elemento text, p_anomalia int default 0) returns jsonb language sql as $$
  select jsonb_build_object(
    'id', gen_random_uuid(), 'elemento', p_elemento,
    'plantilla', case p_elemento when 'caja' then 'caja_10' else 'tractocamion_7' end,
    'puntos', (select jsonb_agg(jsonb_build_object('orden', n,
                 'resultado', case when n = p_anomalia then 'anomalia' else 'correcto' end))
                 from generate_series(1, case p_elemento when 'caja' then 10 else 7 end) n))
$$;


-- Datos nuevos obligatorios: CTPAT, firmas e intercambio
create function pruebas.extra() returns jsonb language sql as $$
  select jsonb_build_object(
    'ctpat', jsonb_build_object('placas', 'abc-123', 'tipo_remolque', 'caja', 'largo_pies', 53,
             'libre_larvas', true, 'libre_maleza', true, 'libre_aranas', true, 'libre_tarimas', true,
             'accion_requerida', jsonb_build_array('limpieza')),
    'firmas', jsonb_build_object('guardia', jsonb_build_object('ruta', 'firmas/x/guardia.png'),
                                 'operador', jsonb_build_object('nombre', 'Juan Operador', 'ruta', 'firmas/x/operador.png')),
    'intercambio', jsonb_build_object('marca', 'Utility', 'llantas_ok', true),
    'linea_id', '10000000-0000-0000-0000-000000000001')
$$;

create function pruebas.como(p_usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claim.sub', p_usuario::text, false)
$$;
grant execute on all functions in schema pruebas to authenticated, anon;

-- ---------------------------------------------------------------------
-- Usuarios (el trigger crea su perfil)
-- ---------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', 'admin@prueba',  '{"nombre":"Admin"}'),
  ('00000000-0000-0000-0000-00000000000d', 'desp@prueba',   '{"nombre":"Despachador autorizado"}'),
  ('00000000-0000-0000-0000-0000000000d2', 'desp2@prueba',  '{"nombre":"Despachador sin permiso"}'),
  ('00000000-0000-0000-0000-00000000000c', 'caseta@prueba', '{"nombre":"Guardia caseta"}'),
  ('00000000-0000-0000-0000-0000000000c2', 'caseta2@prueba','{"nombre":"Guardia caseta 2"}'),
  ('00000000-0000-0000-0000-0000000000f0', 'consulta@prueba','{"nombre":"Consulta"}');
update perfiles set activo = true;  -- el admin los activa
update perfiles set rol = 'admin'                              where id = '00000000-0000-0000-0000-00000000000a';
update perfiles set rol = 'despachador', puede_autorizar = true where id = '00000000-0000-0000-0000-00000000000d';
update perfiles set rol = 'despachador'                        where id = '00000000-0000-0000-0000-0000000000d2';
update perfiles set rol = 'caseta'                             where id in ('00000000-0000-0000-0000-00000000000c',
                                                                            '00000000-0000-0000-0000-0000000000c2');

insert into empresas (id, nombre)  values ('10000000-0000-0000-0000-000000000001', 'Transportes Norte');
insert into clientes (id, nombre)  values ('20000000-0000-0000-0000-000000000001', 'Cliente Uno');
insert into empleados (id, nombre, numero_empleado) values ('30000000-0000-0000-0000-000000000001', 'Ana Oficina', 'E-01');

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000ee', 'nuevo@prueba');

update configuracion set valor = '{"activo": false}' where clave = 'bloqueo_pendientes';

-- A partir de aquí todo corre como usuario autenticado, igual que la app
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');

-- ---------------------------------------------------------------------
-- 1. Entrada de caja cargada
-- ---------------------------------------------------------------------
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-100', 'condicion_caja', 'cargada',
  'sellos', jsonb_build_array(jsonb_build_object('tipo','botella','numero','S1','condicion','integro')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'requiere cliente', 'Caja cargada sin cliente se rechaza');

select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-100', 'condicion_caja', 'cargada', 'cliente_id', '20000000-0000-0000-0000-000000000001',
  'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'sello', 'Caja cargada sin sello se rechaza');

select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-100', 'condicion_caja', 'cargada', 'cliente_id', '20000000-0000-0000-0000-000000000001',
  'sellos', jsonb_build_array(jsonb_build_object('tipo','botella','numero','S1','condicion','integro')))) $q$,
  'inspección de la caja', 'Caja sin inspección se rechaza');

select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-100', 'condicion_caja', 'vacia',
  'inspecciones', jsonb_build_array(pruebas.insp('caja') - 'puntos' || '{"puntos":[{"orden":1,"resultado":"correcto"}]}'))) $q$,
  'incompleta', 'Inspección incompleta se rechaza');

select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '40000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'c-100 ', 'tractocamion_numero', 'T-1', 'empresa_id', '10000000-0000-0000-0000-000000000001',
  'condicion_caja', 'cargada', 'cliente_id', '20000000-0000-0000-0000-000000000001',
  'fecha_local', '2026-12-01T08:00:00-06',
  'sellos', jsonb_build_array(jsonb_build_object('tipo','botella','numero','S1','condicion','integro')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja'), pruebas.insp('tractocamion'))))->>'estado') = 'confirmado',
  'Entrada de caja cargada con tractocamión queda confirmada');

select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-999', 'condicion_caja', 'no_especificada',
  'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'cargada_o_vacia', 'Caja sin indicar cargada o vacía se rechaza');

-- ---------------------------------------------------------------------
-- 4. Caja con tractocamión genera dos inspecciones independientes
-- ---------------------------------------------------------------------
select pruebas.ok((select count(*) from inspecciones where movimiento_id = '40000000-0000-0000-0000-000000000001') = 2,
  'Caja con tractocamión: 2 inspecciones (caja y tractor)');
select pruebas.ok((select ubicacion = 'patio' and condicion = 'cargada' from v_unidades where numero = 'C-100'),
  'C-100 aparece en patio, cargada (número normalizado)');

-- ---------------------------------------------------------------------
-- 2. Entrada de caja vacía: sin cliente ni sello
-- ---------------------------------------------------------------------
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-200', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T08:10:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'estado') = 'confirmado',
  'Entrada de caja vacía sin cliente ni sello');

-- ---------------------------------------------------------------------
-- 3. Trompo: sin caja ni sello, inspección del tractor
-- ---------------------------------------------------------------------
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'T-9', 'caja_numero', 'C-1',
  'inspecciones', jsonb_build_array(pruebas.insp('tractocamion')))) $q$,
  'no lleva caja', 'Trompo con caja se rechaza');

select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'T-9', 'fecha_local', '2026-12-01T08:20:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))))->>'estado') = 'confirmado',
  'Entrada de trompo confirmada');

-- Salida del tractor T-1 como trompo (dejó la caja en patio)
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'T-1', 'fecha_local', '2026-12-01T08:30:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))))->>'estado') = 'confirmado',
  'T-1 sale como trompo, la caja C-100 se queda');
select pruebas.ok((select ubicacion from v_unidades where numero = 'C-100') = 'patio'
              and (select ubicacion from v_unidades where numero = 'T-1') = 'fuera',
  'Estado: C-100 en patio, T-1 fuera');

-- ---------------------------------------------------------------------
-- Idempotencia: reenviar el mismo registro no duplica
-- ---------------------------------------------------------------------
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '40000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-100', 'condicion_caja', 'vacia'))->>'duplicado')::boolean,
  'Reenvío del mismo id devuelve duplicado');
select pruebas.ok((select count(*) from movimientos where id = '40000000-0000-0000-0000-000000000001') = 1,
  'Sigue existiendo un solo movimiento');

-- ---------------------------------------------------------------------
-- Dos dispositivos: la misma caja (misma línea) entra dos veces -> se bloquea
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-0000000000c2');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '40000000-0000-0000-0000-0000000000c1', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-200', 'condicion_caja', 'cargada', 'cliente_id', '20000000-0000-0000-0000-000000000001',
  'fecha_local', '2026-12-01T09:00:00-06',
  'sellos', jsonb_build_array(jsonb_build_object('condicion','sin_sello')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'ya está registrada dentro', 'Segunda entrada de C-200 (misma línea) se bloquea');
select pruebas.ok((select condicion from v_unidades where numero = 'C-200') = 'vacia',
  'El estado de C-200 NO se sobrescribió');

-- Registro con hora anterior al último movimiento (llegó tarde) -> conflicto
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '40000000-0000-0000-0000-0000000000c2', 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
  'caja_numero', 'C-100', 'condicion_caja', 'cargada', 'fecha_local', '2026-12-01T07:00:00-06',
  'sellos', jsonb_build_array(jsonb_build_object('tipo','plastico','numero','S2','condicion','integro')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'estado') = 'conflicto',
  'Salida con hora anterior a la entrada queda en conflicto');

-- Caseta no puede resolver conflictos
select pruebas.falla($q$ select resolver_conflicto('40000000-0000-0000-0000-0000000000c2', 'descartar', 'x') $q$,
  'despachador', 'Caseta no resuelve conflictos');

select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((resolver_conflicto('40000000-0000-0000-0000-0000000000c2', 'descartar', 'Llegó tarde')->>'estado') = 'descartado',
  'Despachador descarta el conflicto; queda en historial');

-- ---------------------------------------------------------------------
-- 7. Anomalía: queda pendiente hasta autorización válida
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '40000000-0000-0000-0000-0000000000a1', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-300', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T10:00:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('caja', 7))))->>'estado') = 'pendiente_autorizacion',
  'Entrada con anomalía en el piso queda pendiente de autorización');
select pruebas.ok(not exists (select 1 from v_unidades where numero = 'C-300'),
  'C-300 todavía no aparece como dentro del patio');

select pruebas.falla($q$ select autorizar_movimiento('40000000-0000-0000-0000-0000000000a1', 'ok') $q$,
  'no tiene permiso', 'Caseta no puede autorizar');
select pruebas.como('00000000-0000-0000-0000-0000000000d2');
select pruebas.falla($q$ select autorizar_movimiento('40000000-0000-0000-0000-0000000000a1', 'ok') $q$,
  'no tiene permiso', 'Despachador sin permiso explícito no puede autorizar');

select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((autorizar_movimiento('40000000-0000-0000-0000-0000000000a1', 'Daño menor documentado')->>'estado') = 'confirmado',
  'Despachador autorizado libera el movimiento');
select pruebas.ok((select ubicacion from v_unidades where numero = 'C-300') = 'patio',
  'C-300 ya aparece en patio');
select pruebas.ok((select bool_and(tiene_anomalia) from inspecciones where movimiento_id = '40000000-0000-0000-0000-0000000000a1')
              and exists (select 1 from inspeccion_puntos ip join inspecciones i on i.id = ip.inspeccion_id
                           where i.movimiento_id = '40000000-0000-0000-0000-0000000000a1' and ip.resultado = 'anomalia'),
  'La anomalía original se conserva intacta');

-- ---------------------------------------------------------------------
-- Cambios: taller, aclarar condición y cliente
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'cambio_ubicacion',
  'unidad_id', (select id from unidades where numero = 'C-300'), 'ubicacion_destino', 'taller')) $q$,
  'solicitud de OT', 'TAL-1 El guardia no manda a taller a mano ninguna unidad (ni de otra línea): pide OT');
select pruebas.como('00000000-0000-0000-0000-00000000000a');  -- el admin sí (como taller)
select pruebas.ok((registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'cambio_ubicacion',
  'unidad_id', (select id from unidades where numero = 'C-300'), 'ubicacion_destino', 'taller',
  'fecha_local', '2026-12-01T11:00:00-06'))->>'estado') = 'confirmado', 'C-300 pasa a taller');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'actualizacion',
  'unidad_id', (select id from unidades where numero = 'C-200'), 'cliente_id', '20000000-0000-0000-0000-000000000001',
  'fecha_local', '2026-12-01T11:05:00-06'))->>'estado') = 'confirmado', 'Caja vacía recibe cliente después');
select pruebas.falla($q$ select registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'actualizacion',
  'unidad_id', (select id from unidades where numero = 'C-200'), 'situacion', 'retenida')) $q$,
  'despachador', 'Caseta no cambia la situación operativa');

-- ---------------------------------------------------------------------
-- 5 y 6. Empleados, visitantes/mecánicos y vehículos particulares
-- ---------------------------------------------------------------------
select pruebas.falla($q$ select registrar_acceso(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'visitante',
  'sentido', 'entrada', 'nombre', 'Pedro', 'empresa', 'Taller X', 'verificado', false)) $q$,
  'verificación', 'Acceso sin verificación se rechaza');

select registrar_acceso(jsonb_build_object('id', '50000000-0000-0000-0000-000000000001', 'tipo', 'visitante',
  'sentido', 'entrada', 'nombre', 'Pedro Mecánico', 'empresa', 'Taller X', 'verificado', true));
select registrar_acceso(jsonb_build_object('id', '50000000-0000-0000-0000-000000000002', 'tipo', 'vehiculo_particular',
  'sentido', 'entrada', 'nombre', 'Luis Conductor', 'empresa', 'Proveedor Y',
  'acompanantes', jsonb_build_array('María', 'José'), 'verificado', true));
select registrar_acceso(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'empleado', 'sentido', 'entrada',
  'empleado_id', '30000000-0000-0000-0000-000000000001', 'verificado', true));

select pruebas.ok((select count(*) from v_personas_dentro) = 3, 'Hay 3 registros dentro (visitante, vehículo, empleada)');
select pruebas.ok((select acompanantes = '{María,José}' from v_personas_dentro where tipo = 'vehiculo_particular'),
  'Vehículo particular conserva acompañantes');

select registrar_acceso(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'visitante', 'sentido', 'salida',
  'entrada_id', '50000000-0000-0000-0000-000000000001', 'verificado', true));
select pruebas.falla($q$ select registrar_acceso(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'visitante',
  'sentido', 'salida', 'entrada_id', '50000000-0000-0000-0000-000000000001', 'verificado', true)) $q$,
  'ya fue registrada', 'No se registra dos veces la salida del mismo visitante');
select registrar_acceso(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'empleado', 'sentido', 'salida',
  'empleado_id', '30000000-0000-0000-0000-000000000001', 'verificado', true));
select pruebas.ok((select count(*) from v_personas_dentro) = 1, 'Salen visitante y empleada; queda el vehículo');


-- ---------------------------------------------------------------------
-- CTPAT, firmas, intercambio y correos
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select registrar_movimiento((pruebas.extra() #- '{firmas,operador,ruta}') || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-500', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'firma del operador', 'Sin firma del operador se rechaza');
select pruebas.falla($q$ select registrar_movimiento((pruebas.extra() - 'intercambio') || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-500', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'intercambio', 'Caja sin intercambio se rechaza');
select pruebas.falla($q$ select registrar_movimiento((pruebas.extra() #- '{ctpat,libre_maleza}') || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-500', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'libre de', 'Sin revisar plagas se rechaza');

select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '70000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-500', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T12:00:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'folio_intercambio') is not null,
  'Entrada de caja abre intercambio con folio');
select pruebas.ok((intercambio_abierto('c-500')->'datos_entrada'->>'marca') = 'Utility',
  'Se puede consultar el intercambio abierto para la salida');
select pruebas.ok((select count(*) from firmas where movimiento_id = '70000000-0000-0000-0000-000000000001') = 2
              and (select nombre from firmas where movimiento_id = '70000000-0000-0000-0000-000000000001' and firmante = 'guardia') = 'Guardia caseta',
  'Se guardan firma del guardia (con su nombre) y del operador');
select pruebas.ok((select placas = 'ABC-123' and accion_requerida = '{limpieza}' from ctpat_datos
                    where movimiento_id = '70000000-0000-0000-0000-000000000001'), 'Se guardan los datos CTPAT');

select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '70000000-0000-0000-0000-000000000002', 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
  'caja_numero', 'C-500', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T13:00:00-06',
  'intercambio', jsonb_build_object('marca', 'Utility', 'danos', jsonb_build_array('Techo')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'folio_intercambio')::bigint
  = (select folio from intercambios where entrada_movimiento_id = '70000000-0000-0000-0000-000000000001'),
  'La salida cierra el mismo intercambio (mismo folio)');
select pruebas.ok((select salida_movimiento_id is not null and datos_salida->'danos'->>0 = 'Techo'
                     from intercambios where entrada_movimiento_id = '70000000-0000-0000-0000-000000000001'),
  'El intercambio guarda el lado de salida');
select pruebas.ok(intercambio_abierto('C-500') is null, 'Ya no hay intercambio abierto de C-500');

select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '70000000-0000-0000-0000-000000000003', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'T-77', 'fecha_local', '2026-12-01T13:30:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))));
select pruebas.ok(not exists (select 1 from intercambios where entrada_movimiento_id = '70000000-0000-0000-0000-000000000003'),
  'Trompo no genera intercambio');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((select count(*) from correos_pendientes where movimiento_id in
                    ('70000000-0000-0000-0000-000000000001', '70000000-0000-0000-0000-000000000002')) = 2,
  'Cada entrada y salida de caja deja un correo pendiente');
select pruebas.ok(exists (select 1 from correos_pendientes where movimiento_id = '70000000-0000-0000-0000-000000000003'),
  'El trompo también deja correo pendiente (CTPAT)');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((registrar_movimiento(jsonb_build_object('id', '70000000-0000-0000-0000-000000000001'))->>'folio_intercambio') is not null,
  'Reenvío devuelve el mismo folio sin duplicar');
select pruebas.ok((select count(*) from correos_pendientes) = 0, 'Caseta no ve la cola de correos');


-- ---------------------------------------------------------------------
-- Rechazo de movimientos con anomalía
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '80000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'EXT-1', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T14:00:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('caja', 3))));
select pruebas.falla($q$ select rechazar_movimiento('80000000-0000-0000-0000-000000000001', 'no') $q$,
  'no tiene permiso', 'Caseta no puede rechazar');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((rechazar_movimiento('80000000-0000-0000-0000-000000000001', 'Línea externa: daño en puertas')->>'estado') = 'rechazado',
  'Despachador autorizado rechaza la entrada');
select pruebas.ok(not exists (select 1 from v_unidades where numero = 'EXT-1') and intercambio_abierto('EXT-1') is null
              and not exists (select 1 from v_pendientes where id = '80000000-0000-0000-0000-000000000001'),
  'Entrada rechazada: la caja no entra, su intercambio se cancela y sale de pendientes');
select pruebas.ok((select decision = 'rechazado' from autorizaciones where movimiento_id = '80000000-0000-0000-0000-000000000001'),
  'El rechazo queda registrado con su motivo');

-- Salida rechazada: C-600 sigue dentro y su intercambio se reabre
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '80000000-0000-0000-0000-000000000002', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'C-600', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T14:10:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))));
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '80000000-0000-0000-0000-000000000003', 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
  'caja_numero', 'C-600', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T14:20:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('caja', 5))));
select pruebas.ok(intercambio_abierto('C-600') is null, 'La salida pendiente ocupa el intercambio');
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select rechazar_movimiento('80000000-0000-0000-0000-000000000003', 'No se libera: daño');
select pruebas.ok((select ubicacion from v_unidades where numero = 'C-600') = 'patio'
              and intercambio_abierto('C-600') is not null,
  'Salida rechazada: la caja sigue en patio y su intercambio se reabre');
select pruebas.como('00000000-0000-0000-0000-00000000000c');


-- ---------------------------------------------------------------------
-- Reportes
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((select count(*) from v_rep_movimientos) = 0 and (select count(*) from v_rep_accesos) = 0,
  'Caseta no ve los reportes');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((select count(*) from v_rep_movimientos) >= 10, 'Despachador ve el reporte de movimientos');
select pruebas.ok((select sellos = 'S1 (íntegro)' from v_rep_movimientos
                    where id = '40000000-0000-0000-0000-000000000001'), 'Movimientos muestra sellos');
select pruebas.ok((select folio_intercambio is not null from v_rep_movimientos
                    where id = '70000000-0000-0000-0000-000000000001'), 'Movimientos muestra el folio de intercambio');
select pruebas.ok((select decision = 'rechazado' and decidio = 'Despachador autorizado' and anomalias = 1
                     from v_rep_movimientos where id = '80000000-0000-0000-0000-000000000001'),
  'Movimientos muestra anomalías y quién decidió');
select pruebas.ok((select count(*) from v_rep_accesos where tipo = 'vehiculo_particular' and acompanantes = 'María, José') = 1,
  'Accesos muestra acompañantes');
select pruebas.ok((select entradas = 1 and not sigue_dentro and horas_dentro >= 0 from v_rep_asistencia where nombre = 'Ana Oficina'),
  'Asistencia calcula entradas y horas por día');
select pruebas.ok((select count(*) from v_rep_anomalias where decision = 'autorizado') >= 1
              and (select count(*) from v_rep_anomalias where decision = 'rechazado') = 2,
  'Anomalías con su decisión');
select pruebas.ok((select punto from v_rep_anomalias where movimiento_id = '80000000-0000-0000-0000-000000000001') = 10,
  'Anomalía de remolque numerada como en el formato (3 -> 10)');
select pruebas.como('00000000-0000-0000-0000-00000000000c');


-- ---------------------------------------------------------------------
-- Roles: el despachador no registra entradas/salidas
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'T-D1', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion')))) $q$,
  'no tiene permiso', 'Despachador no registra entradas');
select pruebas.falla($q$ select registrar_acceso(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'visitante',
  'sentido', 'entrada', 'nombre', 'X', 'empresa', 'Y', 'verificado', true)) $q$,
  'no tiene permiso', 'Despachador no registra accesos');
select pruebas.falla($q$ select registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'cambio_ubicacion',
  'unidad_id', (select id from unidades where numero = 'C-600'), 'ubicacion_destino', 'taller')) $q$,
  'solicitud de OT', 'TAL-2 Despachador ya no manda a taller a mano: pide OT');
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select pruebas.ok((registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'cambio_ubicacion',
  'unidad_id', (select id from unidades where numero = 'C-600'), 'ubicacion_destino', 'taller',
  'fecha_local', '2026-12-01T14:50:00-06'))->>'estado') = 'confirmado', 'Taller (admin) manda C-600 a taller');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla($q$ select registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'actualizacion',
  'unidad_id', (select id from unidades where numero = 'C-600'), 'condicion_caja', 'cargada')) $q$,
  'no tiene permiso', 'Despachador no cambia la condición de la caja');
select pruebas.ok((registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'actualizacion',
  'unidad_id', (select id from unidades where numero = 'C-600'), 'situacion', 'retenida',
  'fecha_local', '2026-12-01T15:00:00-06'))->>'estado') = 'confirmado',
  'Despachador puede retener una unidad');
select pruebas.ok((select situacion from v_unidades where numero = 'C-600') = 'retenida', 'La unidad queda retenida');
select pruebas.como('00000000-0000-0000-0000-00000000000c');


-- ---------------------------------------------------------------------
-- Borrado de imágenes de firmas
-- ---------------------------------------------------------------------
reset role;
update correos_pendientes set enviado_en = now();  -- simula que ya se enviaron
select pruebas.ok(exists (select 1 from firmas_por_borrar() b join firmas f on f.id = b.id
                           where f.movimiento_id = '70000000-0000-0000-0000-000000000001'),
  'Firmas de una entrada cuyo intercambio ya cerró se pueden borrar');
select pruebas.ok(not exists (select 1 from firmas_por_borrar() b join firmas f on f.id = b.id
                               where f.movimiento_id = '80000000-0000-0000-0000-000000000002'),
  'Firmas de una caja que sigue en patio se conservan');
select marcar_firmas_borradas(array(select id from firmas_por_borrar()));
select pruebas.ok((select count(*) from firmas where ruta_storage is null and imagen_borrada_en is not null) > 0
              and (select count(*) from firmas where movimiento_id = '70000000-0000-0000-0000-000000000001' and nombre is not null) = 2,
  'Se borra la imagen pero se conserva quién firmó');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select pruebas.falla($q$ select * from firmas_por_borrar() $q$, 'permission denied', 'La app no puede usar la limpieza de firmas');
select pruebas.como('00000000-0000-0000-0000-00000000000c');


-- ---------------------------------------------------------------------
-- Mejoras: correo de decisiones, historial, gráficas, alerta de días
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((select count(*) from correos_pendientes where tipo = 'decision'
                    and movimiento_id in ('40000000-0000-0000-0000-0000000000a1', '80000000-0000-0000-0000-000000000001')) = 2,
  'Autorizar y rechazar generan correo de decisión');
select pruebas.ok((select count(*) from historial_unidad('c-500')) = 2
              and (select count(*) from historial_unidad('C-300') where tipo_movimiento = 'cambio_ubicacion') = 1,
  'Historial de una unidad con entradas, salidas y cambios');
select pruebas.ok((select detalle_anomalias like '10.%' and decision = 'rechazado' from historial_unidad('EXT-1')),
  'El historial muestra anomalías y decisión');
select pruebas.ok((datos_graficas('2026-11-30', '2026-12-01')->'totales'->>'entradas')::int >= 5
              and jsonb_array_length(datos_graficas('2026-11-30', '2026-12-01')->'por_dia') = 2,
  'Datos para gráficas por día');
select pruebas.ok((datos_graficas('2026-11-30', '2026-12-01')->'totales'->>'horas_promedio_patio') is not null,
  'Gráficas calculan tiempo promedio en patio');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select datos_graficas('2026-11-01', '2026-12-31') $q$, 'gráficas', 'El guardia no ve gráficas');
select pruebas.ok((select count(*) from historial_unidad('C-500')) = 2, 'El guardia sí ve el historial de una caja');
reset role;
update configuracion set valor = '0' where clave = 'dias_alerta_patio';
set role authenticated;
select pruebas.ok((select con_alerta > 0 and dias_alerta = 0 from v_resumen_patio), 'Resumen cuenta unidades con alerta de días');
do $$ declare n int; begin
  update configuracion set valor = '3' where clave = 'dias_alerta_patio';
  get diagnostics n = row_count;
  perform pruebas.ok(n = 0, 'El guardia no puede cambiar la configuración');
end $$;


-- ---------------------------------------------------------------------
-- Inventario por correo programado
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select guardar_programacion_inventario(true, array['07:00']) $q$, 'administrador',
  'El guardia no programa el inventario');
select pruebas.falla($q$ select solicitar_inventario() $q$, 'administrador', 'El guardia no pide el inventario');
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select pruebas.falla($q$ select guardar_programacion_inventario(true, array['25:00']) $q$, 'no válida', 'Hora inválida se rechaza');
select pruebas.falla($q$ select guardar_programacion_inventario(true, array[]::text[]) $q$, 'al menos una hora',
  'Activo sin horas se rechaza');
select pruebas.ok((guardar_programacion_inventario(true, array['15:00', '07:00', '07:00'])->'horas') = '["07:00", "15:00"]',
  'Guarda horas ordenadas y sin repetir');
-- Programar la hora actual (Nuevo Laredo) para que toque ahora
select guardar_programacion_inventario(true,
  array[to_char((now() - interval '1 minute') at time zone 'America/Matamoros', 'HH24:MI')]);
reset role;
select pruebas.ok(_inventarios_programados() = 1, 'Llega la hora: se crea el envío de inventario');
select pruebas.ok(_inventarios_programados() = 0, 'No se duplica en la misma hora');
select pruebas.ok((_tick_correos(null)->>'pendientes')::int > 0, 'El reloj detecta correos pendientes');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select pruebas.ok((solicitar_inventario()->>'id') is not null, 'El admin puede pedir el inventario ahora');
select pruebas.ok((select count(*) from correos_inventario) = 2, 'El admin ve los envíos de inventario');
select pruebas.falla($q$ select _tick_correos(null) $q$, 'permission denied', 'La app no ejecuta el reloj');
select pruebas.como('00000000-0000-0000-0000-00000000000c');


-- ---------------------------------------------------------------------
-- Fallas de entrada visibles mientras la unidad está en patio
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((select anomalias_entrada = 1 and detalle_anomalias_entrada like '14. Piso%'
                          and autorizo_entrada = 'Despachador autorizado' and motivo_autorizacion = 'Daño menor documentado'
                     from v_unidades where numero = 'C-300'),
  'Patio muestra las anomalías con que entró y quién autorizó');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '90000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'DAN-1', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T16:00:00-06',
  'intercambio', jsonb_build_object('danos', jsonb_build_array(jsonb_build_object('zona', 'techo', 'descripcion', 'Abolladura')),
                                    'llantas', jsonb_build_array(jsonb_build_object('posicion', 3, 'nota', 'Ponchada')),
                                    'accesorios', jsonb_build_object('gomas', 'falta', 'manivela', 'ok')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))));
select pruebas.ok((select danos_entrada from v_unidades where numero = 'DAN-1')
                  = 'Techo: Abolladura · Llanta 3: Ponchada · gomas FALTA',
  'Patio muestra daños, llantas y accesorios del intercambio de entrada');
select pruebas.ok((select anomalias_entrada = 0 from v_unidades where numero = 'DAN-1'), 'Sin anomalías de inspección: 0');


-- ---------------------------------------------------------------------
-- Salida de unidades retenidas o en taller: requiere autorización
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
-- C-600 quedó retenida y en taller en pruebas anteriores
select pruebas.ok((select r->>'estado' = 'pendiente_autorizacion' and r->>'motivo_retencion' = 'C-600: RETENIDA y EN TALLER'
                     from (select registrar_movimiento(pruebas.extra() || jsonb_build_object(
                       'id', 'a0000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
                       'caja_numero', 'C-600', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T17:00:00-06',
                       'inspecciones', jsonb_build_array(pruebas.insp('caja')))) as r) x),
  'Salida de caja retenida y en taller queda pendiente de autorización');
select pruebas.ok((select ubicacion <> 'fuera' from v_unidades where numero = 'C-600'), 'La caja retenida NO sale del patio');
select pruebas.ok((select motivo_retencion = 'C-600: RETENIDA y EN TALLER' from v_pendientes
                    where id = 'a0000000-0000-0000-0000-000000000001'), 'Aparece en Pendientes con el motivo');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select autorizar_movimiento('a0000000-0000-0000-0000-000000000001', 'Ya se reparó y se liberó');
select pruebas.ok((select ubicacion = 'fuera' and situacion = 'disponible' from v_unidades where numero = 'C-600'),
  'Al autorizar, la caja sale y queda disponible');

-- DAN-1: taller la mete a taller, el guardia intenta sacarla y se rechaza
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'cambio_ubicacion',
  'unidad_id', (select id from unidades where numero = 'DAN-1'), 'ubicacion_destino', 'taller',
  'fecha_local', '2026-12-01T16:30:00-06'));
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', 'a0000000-0000-0000-0000-000000000002', 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
  'caja_numero', 'DAN-1', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-01T16:45:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'motivo_retencion') = 'DAN-1: EN TALLER',
  'Salida de caja en taller queda pendiente');
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select rechazar_movimiento('a0000000-0000-0000-0000-000000000002', 'Sigue en reparación');
select pruebas.ok((select ubicacion = 'taller' from v_unidades where numero = 'DAN-1') and intercambio_abierto('DAN-1') is not null,
  'Al rechazar, la caja se queda en taller y su intercambio sigue abierto');
select pruebas.como('00000000-0000-0000-0000-00000000000c');


-- ---------------------------------------------------------------------
-- Controles: pase, unidades en espera, recordatorios y conteo físico
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((select p->>'decision' = 'autorizado' and p->>'decidio' = 'Despachador autorizado' and p->>'caja' = 'C-300'
                     from (select pase_movimiento('40000000-0000-0000-0000-0000000000a1') as p) x),
  'El pase muestra la decisión y quién autorizó');
select pruebas.ok(exists (select 1 from jsonb_array_elements(unidades_en_espera()) e
                           where e->>'id' = '40000000-0000-0000-0000-0000000000a1' and e->>'decision' = 'autorizado'),
  'La caseta ve las decisiones recientes en "unidades en espera"');

-- Recordatorios (se deja una entrada con anomalía esperando decisión)
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja', 'caja_numero', 'REC-1',
  'condicion_caja', 'vacia', 'fecha_local', '2026-12-02T07:00:00-06', 'inspecciones', jsonb_build_array(pruebas.insp('caja', 1))));
select pruebas.falla($q$ select guardar_recordatorio(true, 30, 60) $q$, 'administrador', 'El guardia no cambia los recordatorios');
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select pruebas.falla($q$ select guardar_recordatorio(true, 1, 60) $q$, 'entre 5', 'Primer aviso muy corto se rechaza');
select guardar_recordatorio(true, 30, 60);
reset role;
update movimientos set recibido_en = now() - interval '2 hours' where estado in ('pendiente_autorizacion', 'conflicto');
select pruebas.ok(_recordatorios_pendientes() >= 1, 'Pendientes de más de 30 minutos generan recordatorio');
select pruebas.ok(_recordatorios_pendientes() = 0, 'No se repite antes de la hora');
select pruebas.ok((select count(*) from correos_avisos where tipo = 'recordatorio') = 1
              and (_tick_correos(null)->>'pendientes')::int > 0, 'El recordatorio queda en la cola de correos');
set role authenticated;

-- Conteo físico
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla($q$ select iniciar_conteo() $q$, 'no puede hacer conteos', 'El despachador no hace conteos');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
create temp table t_conteo as select iniciar_conteo() as id;
select pruebas.ok((select id from t_conteo) = iniciar_conteo(), 'Solo hay un conteo abierto a la vez');
select pruebas.ok((select count(*) from conteo_items where conteo_id = (select id from t_conteo))
                  = (select count(*) from v_unidades where ubicacion <> 'fuera'),
  'El conteo toma la foto del inventario actual');
select pruebas.falla($q$ select cerrar_conteo((select id from t_conteo)) $q$, 'Faltan', 'No se cierra con unidades sin revisar');
select pruebas.falla($q$ select marcar_conteo((select id from t_conteo), 'NO-EXISTE', false) $q$, 'no está en el inventario',
  'No se marca como faltante algo que no está en el inventario');
select marcar_conteo((select id from t_conteo), 'FANTASMA-1', true, 'caja');
select marcar_conteo((select id from t_conteo), numero, numero <> 'C-300')
  from conteo_items where conteo_id = (select id from t_conteo) and en_sistema;
select pruebas.falla($q$ select cerrar_conteo((select id from t_conteo)) $q$, 'áreas del rondín',
  'No se cierra el conteo sin el rondín de instalaciones');
select pruebas.falla($q$ select marcar_rondin((select id from t_conteo), 4, false, true, true, true, '  ') $q$,
  'escribe qué está mal', 'Un área en mal estado exige comentario');
select marcar_rondin((select id from t_conteo), id, true, true, true, true) from rondin_areas where activa;
select marcar_rondin((select id from t_conteo), 4, false, true, true, true, 'Baches en subida');
select pruebas.ok((select rondin_revisadas = 14 and rondin_fallas = 1 from v_conteos where id = (select id from t_conteo)),
  'Rondín: 14 áreas revisadas, 1 con falla (se puede corregir antes de cerrar)');
select pruebas.ok((select (cerrar_conteo((select id from t_conteo), 'Ronda turno A')->>'no_encontradas')::int = 1), 'Cierra el conteo');
select pruebas.falla($q$ select marcar_rondin((select id from t_conteo), 1, true, true, true, true) $q$,
  'ya está cerrado', 'El rondín no se cambia con el conteo cerrado');
select pruebas.ok((select no_encontradas = 1 and sin_registro = 1 and por_revisar = 0 from v_conteos
                    where id = (select id from t_conteo)), 'Resumen: 1 no encontrada y 1 sin registro');
reset role;
select pruebas.ok(exists (select 1 from correos_avisos where tipo = 'conteo'), 'El resultado del conteo se envía por correo');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');


-- ---------------------------------------------------------------------
-- Bloqueo de caseta mientras una unidad espera autorización
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select guardar_bloqueo_pendientes(true) $q$, 'administrador', 'El guardia no cambia el bloqueo');
reset role;
update movimientos set estado = 'descartado' where estado = 'pendiente_autorizacion';  -- caseta libre para la prueba
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select guardar_bloqueo_pendientes(true);
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', 'b0000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'BLQ-1', 'condicion_caja', 'vacia', 'fecha_local', '2026-12-02T08:00:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('caja', 2))));
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'T-BLQ', 'fecha_local', '2026-12-02T08:05:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('tractocamion')))) $q$,
  'esperando autorización', 'Con una unidad pendiente, la caseta no registra otra entrada');
select pruebas.ok((registrar_movimiento(jsonb_build_object('id', 'b0000000-0000-0000-0000-000000000001'))->>'duplicado')::boolean,
  'Reenviar el mismo registro pendiente no se bloquea');
select registrar_acceso(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'visitante', 'sentido', 'entrada',
  'nombre', 'Visita durante bloqueo', 'empresa', 'X', 'verificado', true));
select pruebas.ok(exists (select 1 from accesos where nombre = 'Visita durante bloqueo'), 'Las personas no se bloquean');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select rechazar_movimiento('b0000000-0000-0000-0000-000000000001', 'Prueba de bloqueo');
-- Quedan otros pendientes de pruebas anteriores: se resuelven para liberar la caseta
reset role;
update movimientos set estado = 'descartado' where estado = 'pendiente_autorizacion';
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'T-BLQ', 'fecha_local', '2026-12-02T08:10:00-06',
  'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))))->>'estado') = 'confirmado',
  'Resuelto el pendiente, la caseta vuelve a registrar');


-- ---------------------------------------------------------------------
-- Correcciones de caseta: línea, bloqueos, incidencias y conteo diario
-- ---------------------------------------------------------------------
reset role;
insert into empresas (id, nombre) values ('10000000-0000-0000-0000-000000000002', 'PURE');
update configuracion set valor = '{"activo": false}' where clave = 'bloqueo_pendientes';
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja', 'caja_numero', '1001',
  'condicion_caja', 'vacia', 'fecha_local', '2026-12-03T08:00:00-06', 'inspecciones', jsonb_build_array(pruebas.insp('caja'))));
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja', 'caja_numero', '1001',
  'linea_id', '10000000-0000-0000-0000-000000000002',
  'condicion_caja', 'vacia', 'fecha_local', '2026-12-03T08:05:00-06', 'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'estado')
  = 'confirmado', 'Caja 1001 de PURE entra aunque ya esté la 1001 de otra línea');
select pruebas.ok((select count(*) from v_unidades where numero = '1001' and ubicacion = 'patio') = 2,
  'Las dos cajas 1001 (distinta línea) están en patio');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja', 'caja_numero', '1001', 'linea_id', null,
  'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'línea', 'La entrada de caja exige la línea');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja', 'caja_numero', '1001',
  'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'varias unidades', 'Salida por número con dos cajas iguales: pide elegir de la lista');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
  'caja_id', (select u.id from unidades u join empresas e on e.id = u.empresa_id where u.numero = '1001' and e.nombre = 'PURE'),
  'condicion_caja', 'vacia', 'fecha_local', '2026-12-03T09:00:00-06', 'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'estado')
  = 'confirmado', 'Salida eligiendo la caja de la lista (id)');
select pruebas.ok((select count(*) from v_unidades where numero = '1001' and ubicacion = 'patio') = 1,
  'Salió solo la 1001 de PURE');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja', 'caja_numero', 'NUNCA-ENTRO',
  'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'no está registrada en patio', 'Salida de una caja que nunca entró se bloquea');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo', 'tractocamion_numero', 'T-9',
  'inspecciones', jsonb_build_array(pruebas.insp('tractocamion')))) $q$,
  'ya está registrada dentro', 'Entrada de un tracto que ya está dentro se bloquea');

-- Conflicto viejo de salida sin entrada: ahora se puede descartar y no se puede aceptar
reset role;
insert into unidades (id, tipo, numero) values ('c0000000-0000-0000-0000-000000000001', 'caja', 'VIEJA-1');
insert into movimientos (id, tipo_movimiento, tipo_operacion, caja_id, condicion_caja, estado, motivo_conflicto, registrado_por, fecha_local)
values ('c0000000-0000-0000-0000-000000000002', 'salida', 'caja', 'c0000000-0000-0000-0000-000000000001', 'vacia', 'conflicto',
        'no está registrada dentro', '00000000-0000-0000-0000-00000000000c', now());
insert into intercambios (caja_id, salida_movimiento_id, datos_salida, cerrado_en)
values ('c0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000002', '{}', now());
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla($q$ select resolver_conflicto('c0000000-0000-0000-0000-000000000002', 'aplicar', 'x') $q$,
  'no está registrada en patio', 'No se puede aceptar la salida de una caja que no está en patio');
select pruebas.ok((resolver_conflicto('c0000000-0000-0000-0000-000000000002', 'descartar', 'Nunca entró')->>'estado') = 'descartado',
  'Descartar esa salida ya no da error');

-- Incidencias
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select reportar_incidencia(jsonb_build_object('id', 'd0000000-0000-0000-0000-000000000001', 'tipo', 'unidad_sin_registro',
  'numero', 'fant-9', 'linea', 'Línea X', 'descripcion', 'Está saliendo y no aparece en el sistema', 'origen', 'salida'));
select pruebas.ok((select numero = 'FANT-9' and reportado_por = 'Guardia caseta' and atendida_en is null
                     from v_incidencias where id = 'd0000000-0000-0000-0000-000000000001'), 'El guardia reporta una incidencia');
select pruebas.falla($q$ select atender_incidencia('d0000000-0000-0000-0000-000000000001', 'ok') $q$, 'despachador',
  'El guardia no atiende incidencias');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select atender_incidencia('d0000000-0000-0000-0000-000000000001', 'Se revisó con cámaras: era de otra línea');
select pruebas.ok((select atendida_por = 'Despachador autorizado' from v_incidencias where id = 'd0000000-0000-0000-0000-000000000001'),
  'El despachador atiende la incidencia');
reset role;
select pruebas.ok(exists (select 1 from correos_avisos where tipo = 'incidencia'), 'La incidencia se avisa por correo');
set role authenticated;

-- Conteo por unidad y conteo diario
select pruebas.como('00000000-0000-0000-0000-00000000000c');
create temp table t_conteo2 as select iniciar_conteo() as id;
select pruebas.ok((select linea = 'Transportes Norte' from conteo_items where conteo_id = (select id from t_conteo2) and numero = '1001'),
  'El conteo guarda la línea de cada unidad');
select marcar_conteo_item(id, true) from conteo_items where conteo_id = (select id from t_conteo2) and en_sistema;
select agregar_conteo_extra((select id from t_conteo2), 'extra-7', 'caja', 'PURE');
select marcar_rondin((select id from t_conteo2), id, true, true, true, true) from rondin_areas where activa;
select cerrar_conteo((select id from t_conteo2), null);
select pruebas.ok((select sin_registro = 1 and no_encontradas = 0 from v_conteos where id = (select id from t_conteo2)),
  'Conteo con extra registrado por línea');
select pruebas.ok((estado_conteo_hoy()->>'hecho')::boolean, 'El sistema sabe que ya se hizo el conteo de hoy');
reset role;
delete from correos_avisos where tipo = 'conteo_faltante';
update conteos set cerrado_en = cerrado_en - interval '3 days';
update configuracion set valor = '{"activo": true, "hora_limite": "00:00"}' where clave = 'conteo_diario';
select pruebas.ok(_aviso_conteo_diario() = 1, 'Sin conteo hoy y pasada la hora: se avisa por correo');
select pruebas.ok(_aviso_conteo_diario() = 0, 'El aviso del conteo se manda una sola vez al día');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');

-- ---------------------------------------------------------------------
-- Fotos, ubicación en patio, push, estadías y entrega de turno
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select registrar_push(repeat('t', 40), 'android');
select pruebas.ok((mi_push()->>'telefonos')::int = 1, 'El despachador registra su teléfono para notificaciones');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select probar_push() $q$, 'no tiene teléfonos', 'Prueba de notificación sin teléfono registrado avisa');

select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', 'f0000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'FOTO-1', 'condicion_caja', 'vacia', 'posicion_patio', ' a-12 ',
  'fecha_local', now() - interval '3 days',
  'fotos', jsonb_build_array(jsonb_build_object('id', 'f1000000-0000-0000-0000-000000000001', 'ruta', 'fotos/f0000000/1.jpg'),
                             jsonb_build_object('id', 'f1000000-0000-0000-0000-000000000002', 'ruta', 'fotos/f0000000/2.jpg')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja', 2))));
select pruebas.ok(jsonb_array_length(fotos_de('f0000000-0000-0000-0000-000000000001')) = 2, 'La entrada guarda sus 2 fotos');
select pruebas.ok((select estado = 'pendiente_autorizacion' from movimientos where id = 'f0000000-0000-0000-0000-000000000001'),
  'La entrada con anomalía queda pendiente');
reset role;
select pruebas.ok(exists (select 1 from push_cola where 'despachador' = any (roles) and datos->>'movimiento_id' = 'f0000000-0000-0000-0000-000000000001'),
  'Se manda notificación al despachador por la unidad en espera');
select pruebas.ok((select repeat('t', 40) = any (tokens) from tomar_push(50) where datos->>'movimiento_id' = 'f0000000-0000-0000-0000-000000000001'),
  'La notificación llega al teléfono del despachador');
select pruebas.ok(not exists (select 1 from tomar_push(50)), 'Una notificación tomada no se toma dos veces');
select pruebas.ok(not exists (select 1 from evidencias_por_borrar() where ruta_storage like 'fotos/f0000000/%'),
  'Las fotos no se borran mientras la unidad espera decisión');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select autorizar_movimiento('f0000000-0000-0000-0000-000000000001', 'Daño menor, se acepta');
select pruebas.ok((select posicion = 'A-12' from v_unidades where numero = 'FOTO-1'), 'La caja autorizada queda en su ubicación A-12');
reset role;
select pruebas.ok(exists (select 1 from push_cola where usuario_id = '00000000-0000-0000-0000-00000000000c' and titulo like '%autorizada%'),
  'El guardia recibe notificación de la autorización');
update correos_pendientes set enviado_en = now() where movimiento_id = 'f0000000-0000-0000-0000-000000000001';
select pruebas.ok((select count(*) from evidencias_por_borrar() where ruta_storage like 'fotos/f0000000/%') = 2,
  'Ya decidida y enviada por correo: sus fotos se pueden borrar');
select marcar_evidencias_borradas(array(select id from evidencias where ruta_storage like 'fotos/f0000000/%'));
set role authenticated;
select pruebas.ok((select bool_and((x->>'borrada')::boolean) from jsonb_array_elements(fotos_de('f0000000-0000-0000-0000-000000000001')) x),
  'Las fotos borradas quedan registradas');

select pruebas.como('00000000-0000-0000-0000-00000000000c');
select asignar_posicion((select id from unidades where numero = 'FOTO-1'), 'b-3');
select pruebas.ok((select posicion = 'B-3' from v_unidades where numero = 'FOTO-1'), 'El guardia cambia la ubicación a B-3');
select pruebas.ok((select count(*) from posiciones_historial ph join unidades u on u.id = ph.unidad_id where u.numero = 'FOTO-1') = 1,
  'El cambio de ubicación queda en el historial');
select pruebas.falla($q$ select asignar_posicion((select id from unidades where numero = 'FOTO-1'), repeat('x', 30)) $q$,
  'muy larga', 'Ubicación demasiado larga se rechaza');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', 'f0000000-0000-0000-0000-000000000002', 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
  'caja_id', (select id from unidades where numero = 'FOTO-1'), 'condicion_caja', 'vacia',
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))));
select pruebas.ok((select ubicacion = 'fuera' and posicion is null from v_unidades where numero = 'FOTO-1'),
  'Al salir, la ubicación en patio se borra');
select pruebas.falla($q$ select asignar_posicion((select id from unidades where numero = 'FOTO-1'), 'C-1') $q$,
  'no está en patio', 'No se asigna ubicación a una unidad que no está en patio');

-- Incidencia con foto
select reportar_incidencia(jsonb_build_object('id', 'd0000000-0000-0000-0000-000000000002', 'tipo', 'dano',
  'numero', 'X-1', 'descripcion', 'Golpe en puerta', 'origen', 'menu',
  'fotos', jsonb_build_array(jsonb_build_object('ruta', 'fotos/inc/d2/1.jpg'))));
select pruebas.ok(jsonb_array_length(fotos_de(null, 'd0000000-0000-0000-0000-000000000002')) = 1, 'La incidencia guarda su foto');
reset role;
select pruebas.ok(exists (select 1 from push_cola where datos->>'incidencia_id' = 'd0000000-0000-0000-0000-000000000002'),
  'La incidencia se notifica al teléfono');
set role authenticated;

-- Estadías
select pruebas.falla($q$ select * from reporte_estadias(current_date - 30, current_date) $q$,
  'acceso a reportes', 'El guardia no ve el reporte de estadías');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((select not dentro and salida is not null and dias >= 2.9 and linea = 'Transportes Norte'
                     from reporte_estadias(current_date - 30, current_date) where caja = 'FOTO-1'),
  'Estadía terminada de FOTO-1: unos 3 días, con su línea');
select pruebas.ok((select count(*) = 1 from reporte_estadias(current_date - 30, current_date)
                    where caja = '1001' and linea = 'Transportes Norte' and dentro and salida is null),
  'La caja que sigue dentro aparece como dentro');
select pruebas.ok((select dias_periodo <= 1.01 from reporte_estadias((now() at time zone 'America/Matamoros')::date, (now() at time zone 'America/Matamoros')::date) where caja = 'FOTO-1'),
  'Los días en el periodo se cortan a las fechas elegidas');

-- Entrega de turno
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((resumen_turno() ? 'pendientes') and (resumen_turno() ? 'incidencias'), 'Resumen del turno con pendientes e incidencias');
select pruebas.ok(jsonb_array_length(guardias_para_turno()) >= 1, 'Lista de guardias que pueden recibir el turno');
select pruebas.falla($q$ select registrar_entrega_turno(jsonb_build_object('id', gen_random_uuid(),
  'recibe_por', '00000000-0000-0000-0000-00000000000c', 'firma_entrega', 'turnos/a.png', 'firma_recibe', 'turnos/b.png')) $q$,
  'otro guardia', 'No se entrega el turno a uno mismo');
select pruebas.falla($q$ select registrar_entrega_turno(jsonb_build_object('id', gen_random_uuid(),
  'recibe_por', '00000000-0000-0000-0000-00000000000d', 'firma_entrega', 'turnos/a.png', 'firma_recibe', 'turnos/b.png')) $q$,
  'guardia activo', 'El turno solo se entrega a un guardia');
select pruebas.falla($q$ select registrar_entrega_turno(jsonb_build_object('id', gen_random_uuid(),
  'recibe_por', '00000000-0000-0000-0000-0000000000c2', 'firma_entrega', 'turnos/a.png')) $q$,
  'firma de quien recibe', 'La entrega exige las dos firmas');
select registrar_entrega_turno(jsonb_build_object('id', 'e0000000-0000-0000-0000-000000000001',
  'recibe_por', '00000000-0000-0000-0000-0000000000c2', 'notas', 'Radio con batería baja',
  'firma_entrega', 'turnos/e1/entrega.png', 'firma_recibe', 'turnos/e1/recibe.png'));
select pruebas.ok((select entrega = 'Guardia caseta' and recibe = 'Guardia caseta 2' from v_entregas_turno
                    where id = 'e0000000-0000-0000-0000-000000000001'), 'Entrega de turno registrada');
select pruebas.ok((registrar_entrega_turno(jsonb_build_object('id', 'e0000000-0000-0000-0000-000000000001'))->>'duplicado')::boolean,
  'Reenviar la misma entrega no la duplica');
reset role;
select pruebas.ok(exists (select 1 from correos_avisos where tipo = 'entrega_turno'), 'La entrega de turno se manda por correo');
select pruebas.ok(not exists (select 1 from firmas_turno_por_borrar()), 'Las firmas del turno no se borran antes del correo');
update correos_avisos set enviado_en = now() where tipo = 'entrega_turno';
select pruebas.ok((select array_length(rutas, 1) = 2 from firmas_turno_por_borrar()), 'Después del correo, las firmas del turno se borran');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');

-- ---------------------------------------------------------------------
-- Sello de caja cargada que entra: solo ÍNTEGRO pasa sin autorización
-- ---------------------------------------------------------------------
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '5e000000-0000-0000-0000-000000000001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'SELLO-1', 'condicion_caja', 'cargada', 'cliente_id', '20000000-0000-0000-0000-000000000001',
  'sellos', jsonb_build_array(jsonb_build_object('tipo','plastico','numero','A1','condicion','integro')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'estado') = 'confirmado',
  'Caja cargada con sello íntegro entra directo');
select pruebas.ok((select r->>'estado' = 'pendiente_autorizacion' and r->>'anomalia_sello' = 'Sello B2 dañado'
  from registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '5e000000-0000-0000-0000-000000000002', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'SELLO-2', 'condicion_caja', 'cargada', 'cliente_id', '20000000-0000-0000-0000-000000000001',
  'sellos', jsonb_build_array(jsonb_build_object('tipo','plastico','numero','B2','condicion','danado')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja')))) r),
  'Caja cargada con sello dañado queda en espera aunque la inspección esté bien');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '5e000000-0000-0000-0000-000000000003', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'SELLO-3', 'condicion_caja', 'cargada', 'cliente_id', '20000000-0000-0000-0000-000000000001',
  'sellos', jsonb_build_array(jsonb_build_object('condicion','sin_sello')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'anomalia_sello') = 'Sin sello',
  'Caja cargada sin sello (faltante) es anomalía');
select pruebas.ok((select anomalia_sello = 'Sin sello' from v_pendientes where id = '5e000000-0000-0000-0000-000000000003'),
  'Pendientes muestra el problema del sello');
select pruebas.ok((pase_movimiento('5e000000-0000-0000-0000-000000000002')->>'anomalia_sello') = 'Sello B2 dañado',
  'El pase muestra el problema del sello');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', '5e000000-0000-0000-0000-000000000004', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'SELLO-4', 'condicion_caja', 'vacia',
  'sellos', jsonb_build_array(jsonb_build_object('condicion','sin_sello')),
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))))->>'estado') = 'confirmado',
  'Caja vacía sin sello no es anomalía');
select pruebas.ok((estado_push()->>'telefonos')::int = 0 and estado_push() ? 'ultimos', 'Diagnóstico de notificaciones');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((select count(*) >= 1 from jsonb_array_elements(estado_push()->'ultimos')), 'El despachador ve sus últimos avisos');
select autorizar_movimiento('5e000000-0000-0000-0000-000000000002', 'Se revisó con el cliente');
select rechazar_movimiento('5e000000-0000-0000-0000-000000000003', 'Sin sello, no entra');
select pruebas.como('00000000-0000-0000-0000-00000000000c');

-- ---------------------------------------------------------------------
-- Taller — Fase 0: roles, módulos, unidades propias, operadores, proveedores
-- ---------------------------------------------------------------------
reset role;
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a1', 'jefe@prueba',    '{"nombre":"Jefe de taller"}'),
  ('00000000-0000-0000-0000-0000000000a2', 'alexis@prueba',  '{"nombre":"Asistente de taller"}'),
  ('00000000-0000-0000-0000-0000000000a3', 'mecanico@prueba','{"nombre":"Mecánico"}'),
  ('00000000-0000-0000-0000-0000000000a4', 'directora@prueba','{"nombre":"Directora"}');
update perfiles set activo = true, rol = 'taller'    where id in ('00000000-0000-0000-0000-0000000000a1',
                                                                   '00000000-0000-0000-0000-0000000000a2');
update perfiles set activo = true, rol = 'mecanico'  where id = '00000000-0000-0000-0000-0000000000a3';
update perfiles set activo = true, rol = 'direccion' where id = '00000000-0000-0000-0000-0000000000a4';
set role authenticated;

select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok(tengo_modulo('taller') and administro_taller() and not puedo_operar(),
  'TALLER-1 Asistente de taller tiene el módulo de taller y no opera caseta');
select pruebas.ok((select modulos from perfiles where id = auth.uid()) = array['taller', 'diesel'],
  'TALLER-2 Al poner el rol se asignan sus módulos');
select pruebas.ok((ajustes_taller()->>'monto_autorizacion')::numeric = 8000, 'TALLER-3 Monto de autorización inicial 8,000');
select pruebas.falla($q$ select guardar_ajustes_taller('{"monto_autorizacion": 9000}') $q$,
  'Solo el administrador', 'TALLER-4 Solo el admin cambia los ajustes');

-- Unidades
select pruebas.ok(guardar_unidad('{"tipo":"tractocamion","numero":" 701 ","placas":"abc12","marca":"Freightliner","anio":2019,"km_actual":1134737}') is not null,
  'TALLER-5 Alta de tracto propio');
select pruebas.ok((select propia and numero = '701' and placas = 'ABC12' and km_actualizado_en is not null
                     from unidades where tipo = 'tractocamion' and numero = '701'), 'TALLER-6 Datos del tracto guardados');
reset role;
insert into unidades (tipo, numero, empresa_id) values ('caja', 'CJ-77', '10000000-0000-0000-0000-000000000001'),
                                                       ('caja', 'CJ-78', null);
set role authenticated;
select pruebas.ok((select guardar_unidad('{"tipo":"caja","numero":"cj-77"}') <> id and not propia
                     from unidades where numero = 'CJ-77' and empresa_id is not null),
  'TALLER-7 Una caja de otra línea con el mismo número no se vuelve de STX');
select pruebas.ok((select guardar_unidad('{"tipo":"caja","numero":"cj-78"}') = id from unidades where numero = 'CJ-78'),
  'TALLER-7b Una caja sin línea que ya pasó por caseta se reutiliza');
select pruebas.ok((select propia and empresa_id is not null from unidades where numero = 'CJ-78'),
  'TALLER-7c Y queda de STX con su línea');
select pruebas.ok(guardar_unidad('{"tipo":"tractocamion","numero":"702"}') is not null, 'TALLER-8 Alta de segundo tracto');
select pruebas.falla($q$ select guardar_unidad(jsonb_build_object('id', (select id from unidades where numero = '702'),
  'tipo','tractocamion','numero','701')) $q$, 'Ya existe la unidad', 'TALLER-9 No se repite el número económico');
select pruebas.falla($q$ select guardar_unidad('{"tipo":"avion","numero":"9"}') $q$, 'tracto o caja', 'TALLER-10 Tipo inválido');
select pruebas.falla($q$ select guardar_unidad('{"tipo":"caja","numero":"  "}') $q$, 'número económico', 'TALLER-11 Número obligatorio');

-- Documentos
select guardar_documento(jsonb_build_object('unidad_id', (select id from unidades where numero = '701'),
  'tipo', 'tarjeta_circulacion', 'folio', 'TC-1', 'vence', '2020-01-01'));
select guardar_documento(jsonb_build_object('unidad_id', (select id from unidades where numero = '701'),
  'tipo', 'poliza_seguro', 'vence', ((now() at time zone 'America/Matamoros')::date + 10)::text));
select guardar_documento(jsonb_build_object('unidad_id', (select id from unidades where numero = '701'),
  'tipo', 'tarjeta_circulacion', 'folio', 'TC-2', 'vence', '2020-06-01'));
select pruebas.ok((select count(*) from unidad_documentos d join unidades u on u.id = d.unidad_id
                    where u.numero = '701' and d.tipo = 'tarjeta_circulacion') = 1
                  and (select folio from v_documentos_unidad where numero = '701' and tipo = 'tarjeta_circulacion') = 'TC-2',
  'TALLER-12 Renovar un documento edita el mismo');
select pruebas.ok((select documentos_vencidos = 1 and documentos_por_vencer = 1 and activa
                     from v_unidades_propias where numero = '701'), 'TALLER-13 Expediente cuenta vencidos y por vencer');
select pruebas.falla($q$ select guardar_documento(jsonb_build_object('unidad_id', (select id from unidades where numero = '701'),
  'tipo', 'otro')) $q$, 'documento_otro_con_descripcion', 'TALLER-14 Documento "otro" requiere descripción');

-- Baja y reactivación
select pruebas.falla($q$ select baja_unidad((select id from unidades where numero = '702'), ' ') $q$,
  'motivo', 'TALLER-15 La baja requiere motivo');
select baja_unidad((select id from unidades where numero = '702'), 'Vendida');
select pruebas.ok((select not activa from v_unidades_propias where numero = '702'), 'TALLER-16 Unidad dada de baja');
select reactivar_unidad((select id from unidades where numero = '702'));
select pruebas.ok((select activa from v_unidades_propias where numero = '702'), 'TALLER-17 Unidad reactivada');

-- Operadores
select pruebas.ok(guardar_operador('{"nombre":"Operador Uno","numero_empleado":"op-01","licencia_vence":"2030-01-01"}') is not null,
  'TALLER-18 Alta de operador');
select pruebas.falla($q$ select guardar_operador('{"nombre":"Otro","numero_empleado":"OP-01"}') $q$,
  'Ya existe un operador', 'TALLER-19 Número de empleado único');
select pruebas.falla($q$ select guardar_operador('{"nombre":"Sin número"}') $q$, 'número de empleado', 'TALLER-20 Número de empleado obligatorio');
select baja_operador((select id from operadores where numero_empleado = 'OP-01'), 'Renuncia');
select pruebas.ok((select not activo and estado_licencia = 'vigente' from v_operadores_propios where numero_empleado = 'OP-01'),
  'TALLER-21 Baja de operador conserva su registro');
select reactivar_operador((select id from operadores where numero_empleado = 'OP-01'));
select pruebas.ok((select activo from operadores where numero_empleado = 'OP-01'), 'TALLER-22 Operador reactivado');

-- Proveedores
select pruebas.ok(guardar_proveedor('{"nombre":"Taller Diesel del Norte","rfc":"tdn010101ab1","giro":"Taller externo"}') is not null,
  'TALLER-23 Alta de proveedor');
select pruebas.falla($q$ select guardar_proveedor('{"nombre":"taller diesel del norte"}') $q$, 'Ya existe un proveedor', 'TALLER-24 Proveedor sin repetir');
select pruebas.falla($q$ select guardar_proveedor('{"nombre":"Otro","rfc":"123"}') $q$, 'RFC', 'TALLER-25 RFC con formato');
select pruebas.falla($q$ insert into proveedores (nombre) values ('Directo') $q$, 'permission denied', 'TALLER-26 Sin escritura directa');

-- El jefe tiene exactamente lo mismo que el asistente
select pruebas.como('00000000-0000-0000-0000-0000000000a1');
select pruebas.ok(administro_taller() and (select count(*) from proveedores) = 1, 'TALLER-27 Jefe de taller con los mismos permisos');

-- Mecánico: ve taller, no administra
select pruebas.como('00000000-0000-0000-0000-0000000000a3');
select pruebas.ok(tengo_modulo('taller') and not administro_taller() and (select count(*) from proveedores) = 1,
  'TALLER-28 Mecánico ve taller pero no administra');
select pruebas.falla($q$ select guardar_unidad('{"tipo":"caja","numero":"X1"}') $q$, 'No tienes permiso', 'TALLER-29 Mecánico no da de alta unidades');

-- Director(a): mismos permisos que el admin
select pruebas.como('00000000-0000-0000-0000-0000000000a4');
select pruebas.ok(mi_rol() = 'admin' and puedo_ver_reportes() and tengo_modulo('taller') and administro_taller()
                  and puedo_autorizar() and puedo_supervisar(), 'TALLER-30 Director(a) tiene permisos de admin');
select pruebas.ok((guardar_ajustes_taller('{"dias_aviso_gerencia": 30}')->>'dias_aviso_gerencia')::numeric = 30,
  'TALLER-38 Director(a) cambia ajustes de taller');
select pruebas.falla($q$ update perfiles set rol = 'consulta' where id = '00000000-0000-0000-0000-0000000000a4' $q$,
  'propio rol', 'TALLER-39 Director(a) no se quita su propio rol');
do $$ declare n int; begin
  update perfiles set nombre = nombre where id = '00000000-0000-0000-0000-0000000000a3';
  get diagnostics n = row_count;
  perform pruebas.ok(n = 1, 'TALLER-40 Director(a) edita usuarios como el admin');
end $$;
-- Avisos de caseta para la directora: apagados hasta que ella los prenda
select registrar_push(repeat('d', 40), 'android');
select pruebas.ok(not mis_avisos_caseta(), 'TALLER-41 Avisos de caseta de la directora vienen apagados');
reset role;
insert into push_cola (roles, titulo, cuerpo) values (array['admin', 'despachador'], 'PRUEBA-DIR-1', 'x');
select pruebas.ok(not exists (select 1 from tomar_push(50) where titulo = 'PRUEBA-DIR-1' and repeat('d', 40) = any (tokens)),
  'TALLER-42 Sin activarlos, a la directora no le llegan los avisos de caseta');
set role authenticated;
select cambiar_avisos_caseta(true);
select pruebas.ok(mis_avisos_caseta(), 'TALLER-43 La directora activa los avisos de caseta');
reset role;
insert into push_cola (roles, titulo, cuerpo) values (array['admin', 'despachador'], 'PRUEBA-DIR-2', 'x');
insert into push_cola (roles, titulo, cuerpo) values (array['taller'], 'PRUEBA-DIR-3', 'x');
select pruebas.ok((select repeat('d', 40) = any (tokens) from tomar_push(50) where titulo = 'PRUEBA-DIR-2'),
  'TALLER-44 Con los avisos activos, le llegan los de caseta');
select pruebas.ok(not exists (select 1 from push_cola c where titulo = 'PRUEBA-DIR-3' and enviado_en is null
                                 and exists (select 1 from tomar_push(50) t where t.id = c.id and repeat('d', 40) = any (t.tokens))),
  'TALLER-45 Los avisos para otros roles no le llegan');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a3');
select pruebas.falla($q$ select cambiar_avisos_caseta(true) $q$, 'Solo la directora', 'TALLER-46 Solo la directora usa ese interruptor');

-- Caseta no ve taller
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok(not tengo_modulo('taller') and (select count(*) from proveedores) = 0
                  and (select count(*) from unidad_documentos) = 0, 'TALLER-31 Caseta no ve datos de taller');
select pruebas.falla($q$ select guardar_operador('{"nombre":"X","numero_empleado":"X"}') $q$, 'No tienes permiso', 'TALLER-32 Caseta no da de alta operadores de STX');

-- Admin: ajustes y todos los módulos
select pruebas.como('00000000-0000-0000-0000-00000000000a');
select pruebas.ok((guardar_ajustes_taller('{"monto_autorizacion": 9000}')->>'monto_autorizacion')::numeric = 9000,
  'TALLER-33 Admin cambia el monto de autorización');
select pruebas.falla($q$ select guardar_ajustes_taller('{"dias_aviso_gerencia": -1}') $q$, 'mayor a cero', 'TALLER-34 Ajuste inválido');
select pruebas.falla($q$ select guardar_ajustes_taller('{"empresa_propia_id": "99999999-0000-0000-0000-000000000000"}') $q$,
  'no existe', 'TALLER-35 Línea propia debe existir');
select guardar_ajustes_taller('{"empresa_propia_id": "10000000-0000-0000-0000-000000000001"}');
do $$ declare v uuid := guardar_operador('{"nombre":"Operador Dos","numero_empleado":"OP-02"}'); begin
  perform pruebas.ok((select empresa_id from operadores where id = v) = '10000000-0000-0000-0000-000000000001',
    'TALLER-36 Operadores nuevos quedan en la línea propia');
end $$;
select pruebas.ok(tengo_modulo('taller') and administro_taller(), 'TALLER-37 Admin tiene el módulo de taller');
select pruebas.como('00000000-0000-0000-0000-00000000000c');

-- ---------------------------------------------------------------------
-- Taller — Fase 1A: órdenes de trabajo y tareas (taller marca a nombre del mecánico)
-- ---------------------------------------------------------------------
reset role;
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a5', 'mecanico2@prueba', '{"nombre":"Pedro con app"}');
update perfiles set activo = true, rol = 'mecanico' where id = '00000000-0000-0000-0000-0000000000a5';
update configuracion set valor = valor || '{"monto_autorizacion": 8000}' where clave = 'taller';
set role authenticated;

select pruebas.como('00000000-0000-0000-0000-0000000000a2');  -- Alexis
select guardar_personal_taller('{"nombre":"Juan Mecánico","numero_empleado":"m-01","especialidad":"Mecánico"}');
select guardar_personal_taller('{"nombre":"Pedro Mecánico","numero_empleado":"M-02"}');
select pruebas.ok((select numero_empleado = 'M-01' from personal_taller where nombre = 'Juan Mecánico'),
  'OT-0 Taller da de alta personal de taller sin usuario');
select pruebas.falla($q$ select guardar_personal_taller('{"nombre":"Otro","numero_empleado":"M-01"}') $q$,
  'número de empleado', 'OT-0b Número de empleado sin repetir');
reset role;
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
-- Pedro quiere ver sus tareas en su teléfono (opcional): taller liga su usuario
select pruebas.falla($q$ select guardar_personal_taller(jsonb_build_object('nombre', 'Juan Mecánico', 'id',
  (select id from personal_taller where nombre = 'Juan Mecánico'), 'perfil_id', '00000000-0000-0000-0000-0000000000a2')) $q$,
  'no es de mecánico', 'OT-0c Solo se liga un usuario de mecánico');
select guardar_personal_taller(jsonb_build_object('id', (select id from personal_taller where nombre = 'Pedro Mecánico'),
  'nombre', 'Pedro Mecánico', 'numero_empleado', 'M-02', 'perfil_id', '00000000-0000-0000-0000-0000000000a5'));
select pruebas.ok((select perfil_id = '00000000-0000-0000-0000-0000000000a5' from personal_taller where nombre = 'Pedro Mecánico'),
  'OT-0d Taller liga el usuario del mecánico a su registro');
select pruebas.falla($q$ select guardar_personal_taller(jsonb_build_object('id', (select id from personal_taller where nombre = 'Juan Mecánico'),
  'nombre', 'Juan Mecánico', 'perfil_id', '00000000-0000-0000-0000-0000000000a5')) $q$,
  'ya está ligado', 'OT-0e Un usuario se liga a una sola persona');

-- Las anomalías de caseta en unidades de otras líneas ya abrieron solicitudes de OT
select pruebas.ok((select count(*) = 1 and bool_and(m.estado = 'confirmado')
                     from ordenes_trabajo o join movimientos m on m.id = o.movimiento_origen_id),
  'CAS-1 Una entrada con anomalía no abre OT al registrarse: primero se autoriza (solo abre la que no necesitaba autorización)');
reset role;
delete from ot_historial where ot_id in (select id from ordenes_trabajo);
delete from ordenes_trabajo;
set role authenticated;
select guardar_unidad('{"tipo":"tractocamion","numero":"OT-T1","km_actual":1000}');
select guardar_proveedor('{"nombre":"Taller Externo Uno","giro":"taller externo"}');
select crear_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'OT-T1'),
  'km', 1500, 'prioridad', 'urgente', 'sistema', 'frenos', 'falla', 'Frena chueco'));
select pruebas.ok((select folio_texto = 'OT-000001' and estado = 'diagnostico' and km = 1500
                     from v_ordenes_trabajo where unidad_numero = 'OT-T1'), 'OT-1 Taller crea la OT-000001 en diagnóstico');
select pruebas.ok((select km_actual = 1500 from unidades where numero = 'OT-T1'), 'OT-2 El km de la OT actualiza la unidad');
select pruebas.falla($q$ select crear_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'OT-T1'),
  'falla', 'Otra')) $q$, 'ya tiene abierta la OT-000001', 'OT-3 Una sola OT abierta por unidad');
select pruebas.falla($q$ select pedir_autorizacion_ot((select id from ordenes_trabajo where folio = 1)) $q$,
  'costo estimado', 'OT-4 Sin costo no se autoriza');
select editar_ot(jsonb_build_object('id', (select id from ordenes_trabajo where folio = 1), 'costo_estimado', 5000,
  'diagnostico', 'Balatas gastadas'));
select pruebas.ok(pedir_autorizacion_ot((select id from ordenes_trabajo where folio = 1)) = 'autorizada',
  'OT-5 Hasta 8,000 MXN autoriza taller');

-- Tareas: una que empieza ya, una sin asignar, una en cola
select agregar_tarea(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 1),
  'descripcion', 'Cambiar balatas', 'mecanico_id', (select id from personal_taller where nombre = 'Juan Mecánico'), 'minutos_estimados', 90, 'iniciar', true));
select pruebas.ok((select estado = 'en_curso' and en_curso_desde is not null and mecanico = 'Juan Mecánico'
                     from v_tareas where descripcion = 'Cambiar balatas')
                  and (select estado = 'en_reparacion' from ordenes_trabajo where folio = 1),
  'OT-6 Taller asigna y empieza la tarea a nombre del mecánico; la OT pasa a reparación');
select pruebas.ok((select registrado_por = '00000000-0000-0000-0000-0000000000a2' from ot_tramos
                     where tarea_id = (select id from ot_tareas where descripcion = 'Cambiar balatas')),
  'OT-7 El tramo guarda quién lo registró');
select agregar_tarea(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 1),
  'descripcion', 'Revisar fuga de aire'));
select agregar_tarea(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 1),
  'descripcion', 'Ajustar frenos', 'mecanico_id', (select id from personal_taller where nombre = 'Juan Mecánico')));
select pruebas.falla($q$ select iniciar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire')) $q$,
  'Asigna la tarea', 'OT-8 Sin asignar no se empieza');
select pruebas.falla($q$ select iniciar_tarea((select id from ot_tareas where descripcion = 'Ajustar frenos')) $q$,
  'Juan Mecánico ya tiene una tarea en curso', 'OT-9 Solo una tarea en curso por mecánico');
select pruebas.falla($q$ select pausar_tarea((select id from ot_tareas where descripcion = 'Cambiar balatas'), ' ') $q$,
  'motivo', 'OT-10 La pausa pide motivo');
select pausar_tarea((select id from ot_tareas where descripcion = 'Cambiar balatas'), 'Esperando refacción');
select pruebas.ok((select estado = 'en_pausa' and en_curso_desde is null from v_tareas where descripcion = 'Cambiar balatas')
                  and (select cerrado_por = '00000000-0000-0000-0000-0000000000a2' from ot_tramos
                         where tarea_id = (select id from ot_tareas where descripcion = 'Cambiar balatas')),
  'OT-11 En pausa, el contador se detiene y queda quién la pausó');
select iniciar_tarea((select id from ot_tareas where descripcion = 'Cambiar balatas'));
select revisar_tarea((select id from ot_tareas where descripcion = 'Cambiar balatas'), true, 'Balatas nuevas');
select pruebas.ok((select estado = 'aprobada' and terminada_en is not null and nota_mecanico = 'Balatas nuevas'
                     from ot_tareas where descripcion = 'Cambiar balatas')
                  and (select count(*) = 2 and bool_and(fin is not null) from ot_tramos
                         where tarea_id = (select id from ot_tareas where descripcion = 'Cambiar balatas'))
                  and (select minutos_trabajados >= 0 and minutos_totales >= minutos_trabajados
                         from v_tareas where descripcion = 'Cambiar balatas'),
  'OT-12 El jefe la da por terminada y aprobada en un paso; se guardan tramos y tiempos');
select pruebas.ok((select estado = 'en_reparacion' from ordenes_trabajo where folio = 1),
  'OT-13 La OT sigue abierta mientras haya tareas pendientes');
select asignar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire'), (select id from personal_taller where nombre = 'Pedro Mecánico'));
select pruebas.ok((select mecanico = 'Pedro Mecánico' and estado = 'asignada' from v_tareas
                     where descripcion = 'Revisar fuga de aire'), 'OT-14 Taller asigna la tarea pendiente');
reset role;
select pruebas.ok(exists (select 1 from push_cola where usuario_id = '00000000-0000-0000-0000-0000000000a5'
                            and titulo = 'Tarea nueva asignada'), 'OT-15 Si el mecánico usa la app, le llega aviso');
set role authenticated;

-- El mecánico con usuario (opcional) solo consulta
select id as fuga from ot_tareas where descripcion = 'Revisar fuga de aire' \gset
select pruebas.como('00000000-0000-0000-0000-0000000000a5');
select pruebas.ok((select (r->>'ligado')::boolean and jsonb_array_length(r->'tareas') = 1
                             and r->'tareas'->0->>'descripcion' = 'Revisar fuga de aire'
                             and not (r->'tareas'->0 ? 'minutos_trabajados')
                        from mis_tareas_mecanico() r),
  'OT-16 El mecánico ve las tareas que le asignaron, sin tiempos');
select pruebas.ok((select jsonb_array_length(r) >= 1 and not (r->0 ? 'costo_estimado') and not (r->0 ? 'proveedor')
                        from ot_abiertas_mecanico() r),
  'OT-16b El mecánico ve las OT abiertas, sin costos');
select pruebas.ok((select count(*) from ordenes_trabajo) = 0 and (select count(*) from v_ordenes_trabajo) = 0
                  and (select count(*) from v_tareas) = 0 and (select count(*) from ot_tramos) = 0
                  and (select count(*) from personal_taller) = 0,
  'OT-16c El mecánico no lee costos ni tiempos directo de las tablas');
select pruebas.falla(format('select iniciar_tarea(%L)', :'fuga'),
  'Solo taller marca', 'OT-17 El mecánico no empieza tareas, ni las suyas');
select pruebas.falla(format('select tomar_tarea(%L)', :'fuga'),
  'las asigna taller', 'OT-17b El mecánico no toma tareas');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select iniciar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire'));
select terminar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire'), 'Cambió manguera');
select pruebas.ok((select estado = 'por_revisar' from ot_tareas where descripcion = 'Revisar fuga de aire'),
  'OT-17c Taller puede dejar una tarea por revisar');
select pruebas.falla($q$ select revisar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire'), false, '') $q$,
  'qué hay que corregir', 'OT-18 Regresar pide motivo');
select revisar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire'), false, 'Sigue la fuga');
select pruebas.ok((select estado = 'asignada' and veces_regresada = 1 from ot_tareas where descripcion = 'Revisar fuga de aire'),
  'OT-19 La tarea regresada vuelve a la cola del mismo mecánico');

-- El costo sube por encima del monto: vuelve a pedir autorización
select pruebas.ok(editar_ot(jsonb_build_object('id', (select id from ordenes_trabajo where folio = 1), 'costo_final', 9500))
                  = 'por_autorizar', 'OT-20 Si el costo pasa del monto, vuelve a autorización');
reset role;
select pruebas.ok(exists (select 1 from push_cola where 'direccion' = any (roles) and titulo like 'OT por autorizar%'),
  'OT-21 La directora recibe aviso de la OT por autorizar');
set role authenticated;
select pruebas.falla($q$ select iniciar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire')) $q$,
  'espera la autorización', 'OT-22 Mientras espera autorización no se empieza trabajo');
select pruebas.falla($q$ select autorizar_ot((select id from ordenes_trabajo where folio = 1), true) $q$,
  'Solo la directora', 'OT-23 Taller no autoriza arriba del monto');
select pruebas.como('00000000-0000-0000-0000-0000000000a4');
select autorizar_ot((select id from ordenes_trabajo where folio = 1), true, 'Va');
select pruebas.ok((select estado = 'en_reparacion' and monto_autorizado = 9500 from ordenes_trabajo where folio = 1),
  'OT-24 La directora autoriza y la OT regresa a reparación');

select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select iniciar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire'));
select revisar_tarea((select id from ot_tareas where descripcion = 'Revisar fuga de aire'), true);
select pruebas.falla($q$ select liberar_ot((select id from ordenes_trabajo where folio = 1)) $q$,
  'terminada', 'OT-25 No se libera con tareas pendientes');
select pruebas.falla($q$ select baja_personal_taller((select id from personal_taller where nombre = 'Juan Mecánico'), 'Renunció') $q$,
  'tareas pendientes', 'OT-26 No se da de baja a quien tiene tareas pendientes');
select asignar_tarea((select id from ot_tareas where descripcion = 'Ajustar frenos'), (select id from personal_taller where nombre = 'Pedro Mecánico'));
select cancelar_tarea((select id from ot_tareas where descripcion = 'Ajustar frenos'));
select pruebas.ok((select estado = 'en_reparacion' from ordenes_trabajo where folio = 1),
  'OT-27 Con todas las tareas terminadas la OT no se termina sola');
reset role;
select pruebas.ok(exists (select 1 from push_cola where 'taller' = any (roles) and titulo = 'Tareas terminadas'),
  'OT-27b Taller recibe aviso de que ya puede terminar la OT');
set role authenticated;
select pruebas.falla($q$ select terminar_ot((select id from ordenes_trabajo where folio = 1), null) $q$,
  'Captura el costo final', 'OT-27c Para terminar la OT se captura lo que se gastó');
select pruebas.ok(terminar_ot((select id from ordenes_trabajo where folio = 1), 9400, 'Revisada') = 'terminada',
  'OT-27d Taller termina la OT con el costo final');
select pruebas.ok((select estado = 'terminada' and costo_final = 9400 and terminada_en is not null
                         from ordenes_trabajo where folio = 1),
  'OT-27e La OT guarda lo que se gastó');
select liberar_ot((select id from ordenes_trabajo where folio = 1), 'Prueba de camino bien');
reset role;
select pruebas.ok((select estado = 'liberada' and liberada_en is not null and cerrada_en is not null
                     from ordenes_trabajo where folio = 1)
                  and exists (select 1 from push_cola where 'despachador' = any (roles) and titulo like '%liberada%'),
  'OT-28 Taller libera la unidad y el despachador recibe aviso');
select pruebas.ok((select count(*) >= 6 from ot_historial where ot_id = (select id from ordenes_trabajo where folio = 1)),
  'OT-29 Cada cambio de estado queda en el historial');
select pruebas.ok((select count(*) filter (where nota = 'Cambiar balatas — Empezó Juan Mecánico') = 1
                          and count(*) filter (where nota = 'Cambiar balatas — Reanudó Juan Mecánico') = 1
                          and count(*) filter (where nota = 'Cambiar balatas — Pausa: Esperando refacción') = 1
                          and count(*) filter (where nota like 'Revisar fuga de aire — Regresada: Sigue la fuga%') = 1
                          and count(*) filter (where nota like 'Cambiar balatas — Terminada y aprobada%'
                                                 and usuario_id = '00000000-0000-0000-0000-0000000000a2') = 1
                     from ot_historial where ot_id = (select id from ordenes_trabajo where folio = 1)),
  'OT-29b El historial guarda los avances de cada tarea y quién los marcó');
set role authenticated;

-- Taller externo: siempre autoriza la directora; puede rechazar
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select crear_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'OT-T1'), 'falla', 'Motor'));
select pruebas.falla($q$ select editar_ot(jsonb_build_object('id', (select id from ordenes_trabajo where folio = 2),
  'externo', true)) $q$, 'proveedor', 'OT-30 Taller externo pide proveedor');
select editar_ot(jsonb_build_object('id', (select id from ordenes_trabajo where folio = 2), 'externo', true,
  'proveedor_id', (select id from proveedores where nombre = 'Taller Externo Uno'), 'costo_estimado', 1000));
select pruebas.ok(pedir_autorizacion_ot((select id from ordenes_trabajo where folio = 2)) = 'por_autorizar',
  'OT-31 Taller externo siempre va con la directora');
select pruebas.como('00000000-0000-0000-0000-0000000000a4');
select pruebas.falla($q$ select autorizar_ot((select id from ordenes_trabajo where folio = 2), false, '') $q$,
  'motivo', 'OT-32 Rechazar pide motivo');
select pruebas.ok(autorizar_ot((select id from ordenes_trabajo where folio = 2), false, 'Muy caro') = 'rechazada',
  'OT-33 La directora rechaza');

-- Cancelar, ordenar la cola y baja de personal
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select crear_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'OT-T1'), 'falla', 'Luces'));
select agregar_tarea(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 3),
  'descripcion', 'Luz trasera', 'mecanico_id', (select id from personal_taller where nombre = 'Juan Mecánico')));
select agregar_tarea(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 3),
  'descripcion', 'Luz de freno', 'mecanico_id', (select id from personal_taller where nombre = 'Juan Mecánico')));
select ordenar_cola((select id from personal_taller where nombre = 'Juan Mecánico'),
  array[(select id from ot_tareas where descripcion = 'Luz de freno'), (select id from ot_tareas where descripcion = 'Luz trasera')]);
select pruebas.ok((select posicion = 1 from ot_tareas where descripcion = 'Luz de freno')
                  and (select posicion = 2 from ot_tareas where descripcion = 'Luz trasera'), 'OT-34 Taller ordena la cola');
select pruebas.falla($q$ select editar_ot(jsonb_build_object('id', (select id from ordenes_trabajo where folio = 3),
  'costo_final', 500)) $q$, 'después de autorizar', 'OT-34a El costo final se captura hasta autorizar');
select pruebas.falla($q$ select iniciar_tarea((select id from ot_tareas where descripcion = 'Luz de freno')) $q$,
  'Autoriza la OT antes de empezar', 'OT-34b Sin autorizar la OT no se empieza ninguna tarea');
select pruebas.falla($q$ select agregar_tarea(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 3),
  'descripcion', 'Faro', 'mecanico_id', (select id from personal_taller where nombre = 'Pedro Mecánico'), 'iniciar', true)) $q$,
  'Autoriza la OT antes de empezar', 'OT-34c Tampoco con "Empieza ahora"');
select pruebas.falla($q$ select cancelar_ot((select id from ordenes_trabajo where folio = 3), '') $q$,
  'motivo', 'OT-35 Cancelar pide motivo');
select cancelar_ot((select id from ordenes_trabajo where folio = 3), 'Se duplicó');
select pruebas.ok((select estado = 'cancelada' from ordenes_trabajo where folio = 3)
                  and not exists (select 1 from ot_tareas t join ordenes_trabajo o on o.id = t.ot_id
                                   where o.folio = 3 and t.estado <> 'cancelada'), 'OT-36 Cancelar la OT cancela sus tareas');
select baja_personal_taller((select id from personal_taller where nombre = 'Juan Mecánico'), 'Renunció');
select pruebas.ok(not exists (select 1 from v_mecanicos where nombre = 'Juan Mecánico')
                  and (select mecanico = 'Juan Mecánico' from v_tareas where descripcion = 'Cambiar balatas'),
  'OT-37 La baja lo quita de la lista y conserva su historial');
select crear_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'OT-T1'), 'falla', 'Llantas'));
select editar_ot(jsonb_build_object('id', (select id from ordenes_trabajo where folio = 4), 'costo_estimado', 100));
select pedir_autorizacion_ot((select id from ordenes_trabajo where folio = 4));
select pruebas.falla($q$ select cambiar_estado_ot((select id from ordenes_trabajo where folio = 4), 'terminada') $q$,
  'ninguna tarea terminada', 'OT-37b Una OT sin tareas terminadas no se termina');

select pruebas.falla($q$ select agregar_tarea(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
  'descripcion', 'x', 'mecanico_id', (select id from personal_taller where nombre = 'Juan Mecánico'))) $q$,
  'personal de taller activo', 'OT-38 No se asigna a personal dado de baja');
select agregar_tarea(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4), 'descripcion', 'Rotar llantas',
  'mecanico_id', (select id from personal_taller where nombre = 'Pedro Mecánico'), 'iniciar', true));
select revisar_tarea((select id from ot_tareas where descripcion = 'Rotar llantas'), true);
select pruebas.ok(terminar_ot((select id from ordenes_trabajo where folio = 4), 12000) = 'por_autorizar',
  'OT-38b Si lo gastado pasa del monto, antes de terminar va con la directora');
select pruebas.como('00000000-0000-0000-0000-0000000000a4');
select autorizar_ot((select id from ordenes_trabajo where folio = 4), true);
select pruebas.ok((select estado = 'en_reparacion' from ordenes_trabajo where folio = 4),
  'OT-38c Autorizada, regresa a reparación para que taller la termine');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok(terminar_ot((select id from ordenes_trabajo where folio = 4), 12000) = 'terminada',
  'OT-38d Ya autorizado el gasto, taller la termina');

-- Caseta no ve órdenes de trabajo
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((select count(*) from ordenes_trabajo) = 0 and (select count(*) from v_tareas) = 0,
  'OT-39 Caseta no ve órdenes de trabajo');
select pruebas.ok((select count(*) from personal_taller) = 0 and (select count(*) from v_mecanicos) = 0,
  'OT-39b Caseta no ve al personal de taller');
select pruebas.falla($q$ select crear_ot('{}') $q$, 'No tienes permiso', 'OT-40 Caseta no crea OT');
select pruebas.falla($q$ select ot_abiertas_mecanico() $q$, 'Solo para usuarios de mecánico',
  'OT-40b Caseta no usa las consultas del mecánico');
select pruebas.falla($q$ select guardar_personal_taller('{"nombre":"X"}') $q$, 'No tienes permiso',
  'OT-41 Caseta no da de alta personal de taller');

-- ---------------------------------------------------------------------
-- Fase 2 — Diésel
-- ---------------------------------------------------------------------
select pruebas.como('00000000-0000-0000-0000-0000000000a2');  -- Alexis (taller)
select pruebas.ok((select (d->>'folio')::int = 6035 and not d ? 'totalizador_inicial'
                     from datos_carga_diesel((select id from unidades where numero = '702')) d),
  'DIESEL-1 La captura muestra el folio D-6035 y no muestra totalizador');
reset role;
select pruebas.ok(not exists (select 1 from information_schema.columns
                                where table_name in ('diesel_cargas', 'v_diesel_cargas') and column_name like '%totalizador%')
                  and not exists (select 1 from configuracion where clave = 'taller' and valor::text like '%totalizador%'),
  'DIESEL-2 El totalizador no queda en ninguna tabla, vista ni ajuste');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select (r->>'folio')::int = 6035 and r->>'rendimiento' is null and jsonb_array_length(r->'alertas') = 0
                     from registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'operador_id', (select id from operadores where nombre = 'Operador Uno'),
                       'km', 1133184, 'galones', 100)) r),
  'DIESEL-4 Primera carga: folio D-6035, sin rendimiento');
select pruebas.ok((select km_actual = 1133184 from unidades where numero = '702'), 'DIESEL-5 El km del camión queda al día');
select pruebas.ok((select litros = 378.5 from diesel_cargas where folio = 6035), 'DIESEL-6 Litros = galones × 3.785');
-- Ejemplo de la nota D-6034: 144 gal, 1,553 km → 2.85 km/L
select pruebas.ok((select (r->>'rendimiento')::numeric = 2.85 and (r->>'km_recorridos')::numeric = 1553
                          and jsonb_array_length(r->'alertas') = 0
                     from registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'operador_id', (select id from operadores where nombre = 'Operador Uno'),
                       'km', 1134737, 'galones', 144)) r),
  'DIESEL-7 Rendimiento = km recorridos ÷ litros (2.85 km/L), sin alertas');
select pruebas.falla($q$ select registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'km', 1134000,
  'galones', 50)) $q$, 'debe ser mayor al del relleno anterior',
  'DIESEL-8 El km no puede ir para atrás');
-- Rendimiento bajo
select registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'km', 1135237, 'galones', 50));
select pruebas.ok((select cardinality(alertas) = 1 and alertas[1] like 'Rendimiento bajo%' from diesel_cargas where folio = 6037),
  'DIESEL-9 Avisa rendimiento bajo');
reset role;
select pruebas.ok(exists (select 1 from push_cola where 'taller' = any (roles) and titulo like '⛽ Revisar carga de diésel D-6037'),
  'DIESEL-10 Taller recibe aviso de la carga por revisar');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.falla($q$ select revisar_carga_diesel((select id from diesel_cargas where folio = 6037), 'ok') $q$,
  'está retenida', 'DIESEL-11 Con la unidad retenida, la carga no se marca como revisada');
select pruebas.ok(to_regproc('anular_carga_diesel') is null,
  'DIESEL-11b Las cargas ya no se anulan (se confirman antes de guardar)');
select liberar_retencion_taller((select id from retenciones_taller where carga_id = (select id from diesel_cargas where folio = 6037)),
  'RH habló con el operador');
select pruebas.ok((select not por_revisar and nota_revision = 'Unidad liberada: RH habló con el operador'
                     from v_diesel_cargas where folio = 6037), 'DIESEL-12 Al liberar la unidad, la carga queda revisada');
select pruebas.ok((select (d->>'km_anterior')::numeric = 1135237 from datos_carga_diesel((select id from unidades where numero = '702')) d),
  'DIESEL-14 El km anterior es el de la última carga');
-- Pipas y tanque
select registrar_pipa(jsonb_build_object('litros', 10000, 'precio_litro', 24.5, 'factura', 'F-100'));
select registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'km', 1136237, 'galones', 100));
select pruebas.ok((select precio_litro = 24.5 and costo = round(378.5 * 24.5, 2) from v_diesel_cargas where folio = 6038),
  'DIESEL-15 La carga toma el precio de la última pipa');
select pruebas.ok((select (t->>'litros_entrados')::numeric = 10000 and (t->>'litros_cargados')::numeric = 378.5 + 545.0 + 189.3 + 378.5
                          and not t ? 'ultimo_totalizador'
                     from resumen_tanque_diesel() t), 'DIESEL-16 Tanque: entradas contra cargas, sin totalizador');
select pruebas.ok((select cargas = 4 and rendimiento is not null
                     from reporte_diesel_unidades(current_date - 1, current_date + 1) where unidad_numero = '702'),
  'DIESEL-17 Reporte de rendimiento por unidad');
-- Quién puede
select pruebas.como('00000000-0000-0000-0000-00000000000c');  -- guardia sin módulo
select pruebas.falla($q$ select datos_carga_diesel() $q$, 'No tienes permiso', 'DIESEL-18 Un guardia sin el módulo no carga diésel');
select pruebas.ok((select count(*) from diesel_cargas) = 0, 'DIESEL-19 Ni ve las cargas');
reset role;
update perfiles set modulos = array['diesel'] where id = '00000000-0000-0000-0000-00000000000c';
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((select (r->>'folio')::int = 6039 from registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'),
  'km', 1137237, 'galones', 100)) r),
  'DIESEL-20 Con el módulo diésel, el guardia captura cargas');
select pruebas.falla($q$ select registrar_pipa('{"litros": 100}') $q$, 'Solo taller', 'DIESEL-21 Pero no registra pipas');
select pruebas.falla($q$ select reporte_diesel_unidades(current_date, current_date) $q$, 'Solo taller',
  'DIESEL-23 Ni ve los reportes');
reset role;
update perfiles set modulos = '{}' where id = '00000000-0000-0000-0000-00000000000c';
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a5');  -- mecánico con usuario
select pruebas.falla($q$ select datos_carga_diesel() $q$, 'No tienes permiso', 'DIESEL-24 El mecánico no carga diésel');
select pruebas.como('00000000-0000-0000-0000-0000000000a4');  -- directora
select registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'km', 1138237, 'galones', 50));
-- Tanque: capacidad, medición y nivel aproximado
select guardar_ajustes_taller('{"tanque_capacidad_l": 20000, "tanque_minimo_l": 4000}');
select pruebas.falla($q$ select guardar_ajustes_taller('{"tanque_minimo_l": 30000}') $q$,
  'menor a su capacidad', 'DIESEL-30 El mínimo debe ser menor a la capacidad');
select pruebas.ok((select t->>'nivel' is null from resumen_tanque_diesel() t), 'DIESEL-31 Sin medición no hay nivel');
select pruebas.falla($q$ select registrar_medicion_tanque(25000, null) $q$, 'pasa de la capacidad',
  'DIESEL-32 La medición no pasa de la capacidad');
select registrar_medicion_tanque(5000, 'Medición con regla');
select registrar_pipa('{"litros": 3000, "precio_litro": 25}');
select registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'km', 1139237, 'galones', 100));
select pruebas.ok((select (t->>'nivel')::numeric = round(5000 + 3000 - 378.5) and (t->>'capacidad')::numeric = 20000
                     from resumen_tanque_diesel() t), 'DIESEL-33 Nivel = medición + pipas − cargas desde la medición');
select registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'km', 1140237, 'galones', 1000));
reset role;
select pruebas.ok(exists (select 1 from push_cola where titulo = '⛽ Tanque de diésel bajo'),
  'DIESEL-34 Al bajar del mínimo avisa para pedir pipa');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select (r->>'diferencia')::numeric = 3800 - 3836.5 from registrar_medicion_tanque(3800, null) r),
  'DIESEL-35 La medición muestra la diferencia contra lo calculado');

-- Captura mínima: solo km actual y galones (nota D-6048: 937 km, 80 gal → 3.09 km/L)
select pruebas.ok((select (r->>'rendimiento')::numeric = 3.09
                     from registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '702'), 'km', 1141174, 'galones', 80)) r),
  'DIESEL-36 Solo km y galones: el sistema pone km inicial y rendimiento');
select pruebas.ok((select (r->>'rendimiento')::numeric = 3.09 and (r->>'km_inicial')::numeric = 1373024
                     from registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '701'), 'km', 1373961, 'galones', 80,
                       'km_inicial', 1373024)) r),
  'DIESEL-38 Primer relleno de una unidad: se puede dar el km inicial de la nota anterior');
select pruebas.ok((select (r->>'km_inicial')::numeric = 1373961
                     from registrar_carga_diesel(jsonb_build_object('unidad_id', (select id from unidades where numero = '701'), 'km', 1374961, 'galones', 80,
                       'km_inicial', 1)) r),
  'DIESEL-39 Si ya hay relleno anterior, el km inicial siempre sale del sistema');
reset role;
select pruebas.ok((select count(*) from correos_avisos where tipo = 'diesel') >= 1
                  and exists (select 1 from correos_avisos a where a.tipo = 'diesel'
                     and (carga_diesel_correo((a.referencia->>'carga_id')::uuid)->>'por_revisar')::boolean),
  'DIESEL-40 El rendimiento bajo manda correo');
set role authenticated;

-- Rendimiento bajo: se acepta el relleno pero la unidad queda retenida
select pruebas.ok((select count(*) = 1 from retenciones_taller r join unidades u on u.id = r.unidad_id
                    where u.numero = '702' and r.liberada_en is null and r.motivo like 'Rendimiento de diésel bajo%'),
  'RET-1 Con rendimiento bajo la unidad queda retenida (una sola retención activa)');
select pruebas.ok(exists (select 1 from retenciones_taller where nota_liberacion = 'RH habló con el operador'),
  'RET-2 La liberación queda con su nota');
reset role;
select pruebas.ok(exists (select 1 from push_cola where titulo = '🔒 Unidad 702 retenida' and 'caseta' = any (roles)),
  'RET-3 Caseta y taller reciben el aviso de unidad retenida');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');  -- guardia
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', '702', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))));
select pruebas.ok(jsonb_array_length(retenciones_taller_lista()) >= 1, 'RET-4 Caseta ve las unidades retenidas');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'trompo',
  'tractocamion_numero', '702', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion')))) $q$,
  'RETENIDA por taller', 'RET-5 Caseta no puede registrar la salida de la unidad retenida');
select pruebas.como('00000000-0000-0000-0000-00000000000d');  -- despachador que autoriza
select pruebas.falla(format('select liberar_retencion_taller(%L, %L)',
  (retenciones_taller_lista()->0->>'id'), 'ok'), 'Solo taller', 'RET-6 El despachador no libera la retención');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');  -- Alexis
select pruebas.falla(format('select liberar_retencion_taller(%L, %L)',
  (retenciones_taller_lista()->0->>'id'), ''), 'por qué se libera', 'RET-7 Liberar pide nota');
select liberar_retencion_taller((retenciones_taller_lista()->0->>'id')::uuid, 'Se habló con el operador, venía con carga pesada');
select pruebas.ok(jsonb_array_length(retenciones_taller_lista()) = 0
                  and (retenciones_taller_lista(false)->0->>'liberada_por') = 'Asistente de taller',
  'RET-8 Taller libera la unidad y queda quién y por qué');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'trompo',
  'tractocamion_numero', '702', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))))->>'estado') = 'confirmado',
  'RET-9 Ya liberada, caseta registra la salida');

-- =====================================================================
-- Fase 1B: cotizaciones, facturas y fotos de las OT
-- =====================================================================
select pruebas.como('00000000-0000-0000-0000-0000000000a2');  -- Alexis
create temp table cfdi_prueba as select $x$<?xml version="1.0" encoding="UTF-8"?>
<cfdi:Comprobante xmlns:cfdi="http://www.sat.gob.mx/cfd/4" Version="4.0" Serie="A" Folio="981" Fecha="2026-12-20T10:15:00" SubTotal="1000.00" Total="1160.00" Moneda="MXN" TipoDeComprobante="I">
<cfdi:Emisor Rfc="RNL010101AB1" Nombre="REFACCIONARIA DEL NORTE &amp; CIA"/><cfdi:Receptor Rfc="SFI990101XX1" Nombre="STX FREIGHT"/>
<cfdi:Conceptos><cfdi:Concepto NoIdentificacion="BAL-22" Cantidad="2" Unidad="PZA" Descripcion="Balata trasera" Importe="800.00"/><cfdi:Concepto Cantidad="1" Descripcion="Mano de obra" Importe="200.00"/></cfdi:Conceptos>
<cfdi:Impuestos TotalImpuestosTrasladados="160.00"/>
<cfdi:Complemento><tfd:TimbreFiscalDigital xmlns:tfd="http://www.sat.gob.mx/TimbreFiscalDigital" UUID="1a2b3c4d-0000-4000-8000-000000000981"/></cfdi:Complemento>
</cfdi:Comprobante>$x$::text as xml;
grant select on cfdi_prueba to authenticated;
select pruebas.ok((select leer_cfdi(xml) from cfdi_prueba) @> jsonb_build_object('folio', 'A-981', 'total', 1160.00,
     'iva', 160.00, 'nombre_emisor', 'REFACCIONARIA DEL NORTE & CIA', 'rfc_emisor', 'RNL010101AB1',
     'uuid', '1A2B3C4D-0000-4000-8000-000000000981', 'fecha', '2026-12-20')
  and jsonb_array_length((select leer_cfdi(xml) from cfdi_prueba)->'conceptos') = 2,
  'DOC-1 Lee el XML del CFDI: proveedor, folio, fecha, IVA, total, UUID y conceptos');
select pruebas.falla($q$ select leer_cfdi('<hola') $q$, 'no es un XML válido', 'DOC-2 Un archivo que no es XML se rechaza');
select pruebas.falla($q$ select leer_cfdi('<cfdi:Comprobante xmlns:cfdi="http://www.sat.gob.mx/cfd/4" Total="5" TipoDeComprobante="I"/>') $q$,
  'no está timbrada', 'DOC-3 Una factura sin timbrar se rechaza');
select pruebas.falla($q$ select leer_cfdi(replace(xml, 'TipoDeComprobante="I"', 'TipoDeComprobante="E"')) from cfdi_prueba $q$,
  'Solo se registran facturas de ingreso', 'DOC-4 Solo facturas de ingreso');

select pruebas.ok((agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'factura', 'xml', (select xml from cfdi_prueba),
    'tarea_id', (select id from ot_tareas where descripcion = 'Rotar llantas'),
    'archivo', 'ot/' || (select id from ordenes_trabajo where folio = 4) || '/f981.pdf', 'archivo_tipo', 'application/pdf'))
  ->> 'proveedor_nuevo')::boolean, 'DOC-5 Con el XML se registra la factura');
select pruebas.ok(exists (select 1 from proveedores where rfc = 'RNL010101AB1' and nombre = 'REFACCIONARIA DEL NORTE & CIA'),
  'DOC-5b El proveedor de la factura se da de alta con su RFC');
select pruebas.falla($q$ select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 3),
    'tipo', 'factura', 'xml', (select xml from cfdi_prueba))) $q$,
  'está cancelada', 'DOC-6 No se agregan documentos a una OT cancelada');
select pruebas.falla($q$ select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'factura', 'xml', (select xml from cfdi_prueba))) $q$,
  'ya está registrada en', 'DOC-7 La misma factura (UUID) no se registra dos veces');
select pruebas.falla($q$ select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'factura', 'total', 350)) $q$, 'proveedor', 'DOC-8 Sin XML pide proveedor');
select pruebas.falla($q$ select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'factura', 'total', 350, 'proveedor_nombre', 'Refaccionaria El Tornillo')) $q$,
  'captura el folio o adjunta', 'DOC-9 Sin XML pide folio o archivo');
select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'factura', 'total', 350.5, 'proveedor_nombre', 'Refaccionaria El Tornillo', 'folio', 'T-77'));
select pruebas.ok(((documentos_ot((select id from ordenes_trabajo where folio = 4)))->>'facturado')::numeric = 1510.50,
  'DOC-10 Ticket sin XML: proveedor nuevo por nombre y suma de lo facturado');

select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'cotizacion', 'total', 4000, 'proveedor_nombre', 'Refaccionaria El Tornillo', 'concepto', 'Juego de balatas'));
select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'cotizacion', 'total', 3500, 'proveedor_id', (select id from proveedores where rfc = 'RNL010101AB1'),
    'concepto', 'Juego de balatas'));
select pruebas.ok(elegir_cotizacion((select id from ot_documentos where tipo = 'cotizacion' and total = 3500), true) = 3500,
  'DOC-11 Elegir cotización regresa lo cotizado');
select pruebas.falla($q$ select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'foto', 'archivo', 'otra/ruta.jpg')) $q$, 'Ruta de archivo no válida', 'DOC-12 La foto debe ir en la carpeta de la OT');
select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'foto', 'momento', 'despues', 'archivo', 'ot/' || (select id from ordenes_trabajo where folio = 4) || '/fotos/a.jpg'));
select pruebas.ok(jsonb_array_length(documentos_ot((select id from ordenes_trabajo where folio = 4))->'documentos') = 5
  and exists (select 1 from v_ot_historial where nota like 'Factura de REFACCIONARIA DEL NORTE%$1,160.00'),
  'DOC-13 La OT muestra sus documentos y el historial los registra');
select pruebas.falla(format('select anular_documento_ot(%L, %L)',
  (select id from ot_documentos where folio = 'T-77'), ''), 'motivo', 'DOC-14 Quitar una factura pide motivo');
select anular_documento_ot((select id from ot_documentos where folio = 'T-77'), 'Se capturó dos veces');
select pruebas.ok(((documentos_ot((select id from ordenes_trabajo where folio = 4)))->>'facturado')::numeric = 1160,
  'DOC-15 La factura quitada ya no suma');
select pruebas.ok(jsonb_array_length(gastos_taller('2026-12-01', '2026-12-31')) = 1
  and (gastos_taller('2026-12-01', '2026-12-31')->0->>'unidad') is not null,
  'DOC-16 Reporte de facturas del periodo con OT y unidad');

select set_config('pruebas.ot4', (select id from ordenes_trabajo where folio = 4)::text, false);
select pruebas.como('00000000-0000-0000-0000-0000000000a5');  -- mecánico de consulta
select pruebas.ok((select jsonb_array_length(d->'documentos') = 1 and d->'facturado' = 'null'::jsonb
                     from documentos_ot(current_setting('pruebas.ot4')::uuid) d),
  'DOC-17 El mecánico de consulta solo ve las fotos, sin montos');
select pruebas.falla($q$ select agregar_documento_ot(jsonb_build_object('ot_id', current_setting('pruebas.ot4'),
    'tipo', 'foto', 'archivo', 'x')) $q$, 'No tienes permiso', 'DOC-18 El mecánico no agrega documentos');
select pruebas.como('00000000-0000-0000-0000-00000000000c');  -- guardia
select pruebas.falla($q$ select documentos_ot(current_setting('pruebas.ot4')::uuid) $q$, 'No tienes permiso',
  'DOC-19 Caseta no ve documentos de taller');
select pruebas.ok((select count(*) from ot_documentos) = 0, 'DOC-20 Caseta no lee la tabla de documentos');
reset role;
update ordenes_trabajo set cerrada_en = now() - interval '200 days' where folio = 4;
select pruebas.ok((select count(*) from taller_fotos_por_borrar()) = 1,
  'DOC-21 Las fotos se borran 180 días después de cerrar la OT');
set role authenticated;

-- Correcciones 2.4: OT de otras líneas, cobro y editar cotizaciones
select pruebas.como('00000000-0000-0000-0000-0000000000a2');  -- Alexis
select pruebas.falla($q$ select crear_ot(jsonb_build_object('linea_externa_id', '10000000-0000-0000-0000-000000000001',
  'tipo_unidad', 'tractocamion', 'numero_unidad', 'X1', 'falla', 'Frenos')) $q$, 'línea de STX', 'EXT-1 La línea de STX no es externa');
select set_config('pruebas.otx', crear_ot(jsonb_build_object('linea_externa_id', '10000000-0000-0000-0000-000000000002',
  'tipo_unidad', 'tractocamion', 'numero_unidad', 'pu-77', 'falla', 'Cambio de balatas', 'km', 50000))::text, false);
select pruebas.ok((select cliente = 'PURE' and unidad_numero = 'PU-77' from v_ordenes_trabajo
                    where id = current_setting('pruebas.otx')::uuid)
  and (select not propia and km_actual is null from unidades where numero = 'PU-77'),
  'EXT-2 OT de otra línea: solo línea y número, sin expediente ni km');
select pruebas.falla(format('select registrar_cobro_ot(%L, 1500, true)', current_setting('pruebas.otx')),
  'cuando la OT ya está terminada', 'EXT-3 No se marca cobrada antes de terminar');
select registrar_cobro_ot(current_setting('pruebas.otx')::uuid, 1500, false, 'Precio acordado');
select pruebas.ok((select (x->>'cobro_monto')::numeric = 1500 and x->>'cobrada_en' is null
                     from jsonb_array_elements(servicios_externos(current_date - 30, current_date)) x
                    where x->>'ot_id' = current_setting('pruebas.otx')),
  'EXT-4 Queda por cobrar con su monto');
select pruebas.falla(format('select registrar_cobro_ot(%L, 10, false)', (select id from ordenes_trabajo where folio = 4)),
  'no es de otra línea', 'EXT-5 Una OT de STX no lleva cobro');
select pruebas.falla(format('select crear_ot(%L)', jsonb_build_object('linea_externa_id', '10000000-0000-0000-0000-000000000002',
  'tipo_unidad', 'tractocamion', 'numero_unidad', 'PU-77', 'falla', 'Otra')), 'ya tiene abierta', 'EXT-6 Una OT abierta por unidad');
select cancelar_ot(current_setting('pruebas.otx')::uuid, 'La línea ya no la trajo');
select pruebas.ok((select estado = 'cancelada' from ordenes_trabajo where id = current_setting('pruebas.otx')::uuid),
  'EXT-7 La OT se cancela (no se borra)');

select editar_documento_ot(jsonb_build_object('id', (select id from ot_documentos where tipo = 'cotizacion' and total = 4000),
  'total', 3800, 'concepto', 'Balatas con instalación'));
select pruebas.ok((select total = 3800 and concepto = 'Balatas con instalación' from ot_documentos
                    where tipo = 'cotizacion' and proveedor_id = (select id from proveedores where nombre = 'Refaccionaria El Tornillo'))
  and exists (select 1 from v_ot_historial where nota = 'Cotización corregida: $4,000.00 → $3,800.00'),
  'EDIT-1 Se corrige una cotización y queda en el historial');
select editar_documento_ot(jsonb_build_object('id', (select id from ot_documentos where uuid_cfdi is not null), 'total', 1,
  'concepto', 'Balatas traseras'));
select pruebas.ok((select total = 1160 and concepto = 'Balatas traseras' from ot_documentos where uuid_cfdi is not null),
  'EDIT-2 De una factura con XML no cambia el total, solo concepto, tarea y nota');

-- Facturas que llegan después de terminar (OT folio 4, terminada)
select pruebas.ok((select costo_final = 12000 + 1160 from ordenes_trabajo where folio = 4),
  'TARDE-0 Las facturas agregadas a la OT terminada ya ajustaron su costo final (12,000 + 1,160)');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 4),
    'tipo', 'factura', 'total', 500, 'proveedor_nombre', 'Grúas del Norte', 'folio', 'G-1'));
select pruebas.ok((select costo_final = 13660 from ordenes_trabajo where folio = 4)
  and exists (select 1 from v_ot_historial where nota like 'Costo final actualizado por factura agregada: $13,160.00 → $13,660.00'),
  'TARDE-1 Factura después de terminar: sube el costo final y queda en el historial');
reset role;
select pruebas.ok(exists (select 1 from push_cola where titulo = 'Gasto de OT arriba de lo autorizado'),
  'TARDE-2 Si pasa de lo autorizado, avisa a la directora');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select anular_documento_ot((select id from ot_documentos where folio = 'G-1'), 'No era de esta OT');
select pruebas.ok((select costo_final = 13160 from ordenes_trabajo where folio = 4),
  'TARDE-3 Al quitarla, el costo final regresa');

-- =====================================================================
-- Fase 1C: conexión con caseta
-- =====================================================================
select pruebas.como('00000000-0000-0000-0000-00000000000c');  -- guardia
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', 'a0000000-0000-0000-0000-0000000c0001', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', '702', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion', 3))));
reset role;
select pruebas.ok(not exists (select 1 from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = '702'),
  'CAS-0 Con anomalía queda por autorizar: todavía no va a taller');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok(fallas_de_movimiento('a0000000-0000-0000-0000-0000000c0001') like '702: %',
  'CAS-0b Al autorizar, el despachador ve las fallas');
select autorizar_movimiento('a0000000-0000-0000-0000-0000000c0001', 'Entra directo a taller', true);
reset role;
select set_config('pruebas.ot702', (select o.id::text from ordenes_trabajo o join unidades u on u.id = o.unidad_id
  where u.numero = '702' and o.origen = 'caseta'), false);
select pruebas.ok((select count(*) = 1 from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                    where u.numero = '702' and o.origen = 'caseta' and o.estado = 'solicitud'
                      and o.falla like 'Reportado en caseta al entrar:%'
                      and o.movimiento_origen_id = 'a0000000-0000-0000-0000-0000000c0001'),
  'CAS-1 Al autorizar y decir que sí, se abre la solicitud de OT');
select pruebas.ok(exists (select 1 from push_cola where titulo = '🔧 Solicitud de OT desde caseta: unidad 702'
                            and 'taller' = any (roles)), 'CAS-2 Taller recibe el aviso');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok(exists (select 1 from jsonb_array_elements(bloqueos_salida()) b
                           where b->>'motivo' like 'EN TALLER con la OT-%'), 'CAS-3 Caseta ve que la unidad está en taller');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'trompo',
  'tractocamion_numero', '702', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion')))) $q$,
  'EN TALLER con la OT-', 'CAS-4 Con OT abierta, caseta no puede sacar la unidad');
select pruebas.falla(format('select permitir_salida_ot(%L, true, %L)', current_setting('pruebas.ot702'), 'x'),
  'No tienes permiso', 'CAS-5 El guardia no puede permitir la salida');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');  -- taller
select pruebas.falla(format('select permitir_salida_ot(%L, true, %L)', current_setting('pruebas.ot702'), ''),
  'Escribe por qué', 'CAS-6 Permitir la salida pide el motivo');
select permitir_salida_ot(current_setting('pruebas.ot702')::uuid, true, 'Espera refacción, puede rodar');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'trompo',
  'tractocamion_numero', '702', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))))->>'estado') = 'confirmado',
  'CAS-7 Con permiso de taller, la unidad sale aunque la OT siga abierta');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', 'a0000000-0000-0000-0000-0000000c0002', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', '702', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion', 4))));
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select autorizar_movimiento('a0000000-0000-0000-0000-0000000c0002', 'Entra', true);
reset role;
select pruebas.ok((select count(*) = 1 from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                    where u.numero = '702' and o.estado not in ('cancelada', 'rechazada'))
  and exists (select 1 from ot_historial where ot_id = current_setting('pruebas.ot702')::uuid
                and nota like 'Caseta reportó al entrar:%'),
  'CAS-8 Si ya tiene OT abierta, la nueva falla se anota en esa OT');
select pruebas.ok((select count(*) = 0 from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                    where u.numero = 'OT-T1' and o.origen = 'caseta'),
  'CAS-9 Sin fallas en la entrada no se abre OT');

-- Aviso de OT con muchos días abierta (una sola vez)
update ordenes_trabajo set creado_en = now() - interval '40 days' where id = current_setting('pruebas.ot702')::uuid;
select pruebas.ok(_aviso_ot_vencidas() >= 1, 'AVISO-1 OT con más de 30 días genera el aviso');
select pruebas.ok(exists (select 1 from push_cola where titulo = '⏰ OT con más de 30 días' and 'direccion' = any (roles)),
  'AVISO-1b El aviso llega a taller y a la directora');
select pruebas.ok(_aviso_ot_vencidas() = 0, 'AVISO-2 El aviso no se repite');

-- Al liberar la OT de una unidad que está dentro, caseta recibe aviso
update ordenes_trabajo set estado = 'liberada', liberada_en = now(), cerrada_en = now()
 where id = current_setting('pruebas.ot702')::uuid;
select pruebas.ok(exists (select 1 from push_cola where titulo = '🔓 Unidad 702 liberada' and 'caseta' = any (roles)),
  'CAS-10 Al liberar la OT, caseta recibe el aviso');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok(not exists (select 1 from jsonb_array_elements(bloqueos_salida()) b
                               where b->>'unidad_id' = (select id::text from unidades where numero = '702')),
  'CAS-11 Liberada la OT, la unidad ya no está bloqueada');

-- =====================================================================
-- Fase 1E: reportes
-- =====================================================================
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok(jsonb_array_length(reporte_taller_mecanicos(current_date - 60, current_date)) >= 1,
  'REP-1 Reporte por mecánico');
select pruebas.ok(exists (select 1 from jsonb_array_elements(reporte_taller_unidades(current_date - 60, current_date)) x
                           where x->>'unidad' = 'OT-T1' and (x->>'ots')::int >= 1), 'REP-2 Reporte por unidad');
select pruebas.ok(exists (select 1 from jsonb_array_elements(reporte_diesel_operadores(current_date - 60, current_date)) x
                           where (x->>'cargas')::int >= 1 and (x->>'rellenos_bajos')::int >= 1),
  'REP-3 Diésel por operador, con rellenos bajos');
select pruebas.ok((select jsonb_array_length(e->'ots') >= 1 and (e->'diesel'->>'cargas')::int >= 1
                     from expediente_taller_unidad((select id from unidades where numero = '702')) e),
  'REP-4 Expediente de la unidad con sus OT y su diésel');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select reporte_taller_unidades(current_date - 60, current_date) $q$,
  'No tienes permiso', 'REP-5 Caseta no ve los reportes de taller');

-- =====================================================================
-- Operador asignado a cada tracto
-- =====================================================================
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select guardar_operador('{"nombre":"Fernando Alvarado","numero_empleado":"op-17"}');
select asignar_operador((select id from unidades where numero = '702'), (select id from operadores where nombre = 'Operador Uno'), null);
select pruebas.ok((select operador_asignado = 'Operador Uno' from v_unidades_propias where numero = '702')
                  and (select unidad_asignada = '702' from v_operadores_propios where nombre = 'Operador Uno'),
  'ASIG-1 Unidad 702 - Operador Uno, visto desde la unidad y desde el operador');
select pruebas.ok((select r->>'operador_anterior' = 'Operador Uno'
                     from asignar_operador((select id from unidades where numero = '702'),
                                           (select id from operadores where nombre = 'Fernando Alvarado'), 'Cambio de turno') r),
  'ASIG-2 Otro operador toma la unidad');
select pruebas.ok((select unidad_asignada is null from v_operadores_propios where nombre = 'Operador Uno'),
  'ASIG-2b El operador anterior queda sin unidad');
select pruebas.ok((select r->>'dejo_unidad' = '702'
                     from asignar_operador((select id from unidades where numero = '701'),
                                           (select id from operadores where nombre = 'Fernando Alvarado'), '702 entra a taller') r),
  'ASIG-3 El operador pasa a otra unidad');
select pruebas.ok((select operador_asignado is null from v_unidades_propias where numero = '702')
                  and (select operador_asignado = 'Fernando Alvarado' from v_unidades_propias where numero = '701'),
  'ASIG-3b La unidad anterior queda libre');
select pruebas.ok(jsonb_array_length(historial_asignaciones(null, (select id from operadores where nombre = 'Fernando Alvarado'))) = 2,
  'ASIG-4 Queda el historial de unidades del operador');
select pruebas.ok((select d->>'operador' = 'Fernando Alvarado' from datos_carga_diesel((select id from unidades where numero = '701')) d)
                  and (select r->>'operador' = 'Fernando Alvarado' from registrar_carga_diesel(jsonb_build_object(
                         'unidad_id', (select id from unidades where numero = '701'), 'km', 1375961, 'galones', 80)) r),
  'ASIG-5 El diésel toma el operador asignado a la unidad');
select pruebas.falla($q$ select asignar_operador((select id from unidades where numero = 'OT-T1'), gen_random_uuid(), null) $q$,
  'operador de STX activo', 'ASIG-6 Solo operadores de STX activos');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select asignar_operador((select id from unidades where numero = '702'), null, null) $q$,
  'Solo taller', 'ASIG-7 Caseta no asigna operadores');

-- =====================================================================
-- Taller registra la entrada al patio; caseta reconoce las del catálogo
-- =====================================================================
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select guardar_unidad('{"tipo":"tractocamion","numero":"ent-1"}');
select guardar_unidad('{"tipo":"tractocamion","numero":"ENT-2"}');
select guardar_unidad('{"tipo":"caja","numero":"ENT-C1"}');
select pruebas.ok(exists (select 1 from jsonb_array_elements(unidades_fuera_de_patio()) x where x->>'numero' = 'ENT-1'),
  'ENT-1 La unidad dada de alta aparece para registrar su entrada');
select entrada_taller(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENT-1'),
  'km', 5000, 'posicion', 'a-1', 'operador_id', (select id from operadores where nombre = 'Operador Uno')));
select pruebas.ok((select ubicacion = 'patio' and posicion = 'A-1' from v_unidades where numero = 'ENT-1')
                  and (select km_actual = 5000 from unidades where numero = 'ENT-1'),
  'ENT-2 Taller la mete al inventario en vivo, con su fila/cajón y km');
select pruebas.falla($q$ select entrada_taller(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENT-1'))) $q$,
  'ya está registrada dentro', 'ENT-3 No entra dos veces');
select pruebas.falla($q$ select entrada_taller(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENT-C1'))) $q$,
  'vacía o cargada', 'ENT-4 La caja pide si viene vacía o cargada');
select entrada_taller(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENT-C1'),
  'condicion_caja', 'vacia', 'en_taller', true, 'falla', 'Piso roto'));
select pruebas.ok((select ubicacion = 'taller' from v_unidades where numero = 'ENT-C1')
                  and exists (select 1 from v_ordenes_trabajo where unidad_numero = 'ENT-C1' and estado = 'diagnostico'),
  'ENT-5 Si entra directo a taller, se abre su OT y queda en taller');
reset role;
select set_config('pruebas.linea_propia', coalesce(valor ->> 'empresa_propia_id', ''), false) from configuracion where clave = 'taller';
update configuracion set valor = jsonb_set(valor, '{empresa_propia_id}', '"10000000-0000-0000-0000-000000000001"') where clave = 'taller';
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select entrada_taller(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENT-2'))) $q$,
  'Solo taller', 'ENT-6 El guardia usa su propia pantalla de entrada');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', ' ent-2 ', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))));
select pruebas.ok((select count(*) = 1 from unidades where upper(trim(numero)) = 'ENT-2')
                  and (select e.ubicacion = 'patio' from estado_actual e join unidades u on u.id = e.unidad_id
                        where u.numero = 'ENT-2' and u.propia),
  'ENT-7 Caseta reconoce la unidad que taller dio de alta (sin duplicarla)');
reset role;
update configuracion set valor = jsonb_set(valor, '{empresa_propia_id}',
  coalesce(to_jsonb(nullif(current_setting('pruebas.linea_propia'), '')), 'null'::jsonb)) where clave = 'taller';
set role authenticated;

-- =====================================================================
-- Despacho pide la OT; taller acepta y la unidad pasa a taller
-- =====================================================================
select pruebas.como('00000000-0000-0000-0000-00000000000d');  -- despachador
select pruebas.falla($q$ select registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'cambio_ubicacion',
  'unidad_id', (select id from unidades where numero = 'ENT-1'), 'ubicacion_destino', 'taller')) $q$,
  'solicitud de OT', 'SOL-1 Una unidad de STX no se manda a taller a mano');
select pruebas.ok((select r->>'nueva' = 'true' from solicitar_ot(jsonb_build_object(
  'unidad_id', (select id from unidades where numero = 'ENT-1'), 'falla', 'Ruido en el diferencial', 'prioridad', 'urgente')) r)
  and (select ubicacion = 'patio' from v_unidades where numero = 'ENT-1'),
  'SOL-2 El despachador pide la OT y la unidad sigue en patio');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select set_config('pruebas.otent', (select id::text from v_ordenes_trabajo where unidad_numero = 'ENT-1' and estado = 'solicitud'), false);
select pruebas.ok((select origen = 'despacho' from ordenes_trabajo where id = current_setting('pruebas.otent')::uuid),
  'SOL-3 La OT queda con origen despacho');
select responder_solicitud_ot(current_setting('pruebas.otent')::uuid, true, null);
select pruebas.ok((select estado = 'diagnostico' from ordenes_trabajo where id = current_setting('pruebas.otent')::uuid)
                  and (select ubicacion = 'taller' from v_unidades where numero = 'ENT-1'),
  'SOL-4 Taller acepta: pasa a diagnóstico y la unidad queda en taller');
reset role;
select pruebas.ok(exists (select 1 from push_cola where titulo = '🟢 Taller aceptó la solicitud'
                            and usuario_id = '00000000-0000-0000-0000-00000000000d'),
  'SOL-5 El despachador recibe la respuesta');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla($q$ select registrar_cambio(jsonb_build_object('id', gen_random_uuid(), 'tipo', 'cambio_ubicacion',
  'unidad_id', (select id from unidades where numero = 'ENT-1'), 'ubicacion_destino', 'patio')) $q$,
  'cuando taller la libere', 'SOL-6 No se regresa al patio con la OT abierta');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select cancelar_ot(current_setting('pruebas.otent')::uuid, 'Era ruido normal');
select pruebas.ok((select ubicacion = 'patio' from v_unidades where numero = 'ENT-1'),
  'SOL-7 Al cerrar la OT, la unidad regresa al patio');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select solicitar_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENT-1'), 'falla', 'Luces'));
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.falla(format('select responder_solicitud_ot(%L, false, %L)',
  (select id from v_ordenes_trabajo where unidad_numero = 'ENT-1' and estado = 'solicitud'), ''),
  'por qué se rechaza', 'SOL-8 Rechazar pide motivo');
select responder_solicitud_ot((select id from v_ordenes_trabajo where unidad_numero = 'ENT-1' and estado = 'solicitud'),
  false, 'Las luces las cambia el operador');
select pruebas.ok((select ubicacion = 'patio' from v_unidades where numero = 'ENT-1')
                  and exists (select 1 from v_ordenes_trabajo where unidad_numero = 'ENT-1' and estado = 'rechazada'),
  'SOL-9 Taller rechaza: la unidad sigue en patio');
select pruebas.ok((select (t->>'propia')::boolean and t->>'ot' is null from taller_de_unidad((select id from unidades where numero = 'ENT-1')) t),
  'SOL-10 La ficha del inventario sabe si es de STX y si tiene OT');

-- OT de caja: sin kilometraje
select crear_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENT-2'), 'km', 1, 'falla', 'x'));
select cancelar_ot((select id from v_ordenes_trabajo where unidad_numero = 'ENT-2' and estado <> 'cancelada'), 'prueba');
select guardar_unidad('{"tipo":"caja","numero":"ENT-C2"}');
select crear_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENT-C2'), 'km', 12345, 'falla', 'Puerta'));
select pruebas.ok((select km is null from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = 'ENT-C2'),
  'OTC-1 La OT de una caja no guarda kilometraje');

-- Reporte avanzado
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select set_config('pruebas.rep', reporte_taller_avanzado(current_date - 30, current_date)::text, false);
select pruebas.ok((select (r->'kpis'->>'rendimiento')::numeric > 0 and (r->'kpis'->>'cargas')::int > 0
                          and jsonb_array_length(r->'rendimiento_unidades') >= 2
                          and jsonb_array_length(r->'meses') >= 1
                          and (r->'kpis'->>'disponibilidad')::numeric between 0 and 100
                     from (select current_setting('pruebas.rep')::jsonb r) x),
  'REP-1 El reporte avanzado trae indicadores, rendimiento por unidad y meses');
select pruebas.ok((select exists (select 1 from jsonb_array_elements(r->'fallas_unidades') f where f->>'numero' = 'ENT-C1')
                          and (r->'sin_fallas') ? '702'
                     from (select current_setting('pruebas.rep')::jsonb r) x),
  'REP-2 Fallas por unidad y lista de tractos sin fallas');
select pruebas.ok((select (u->>'base_bytes')::bigint > 0 and (u->>'base_limite')::bigint = 524288000
                          and jsonb_array_length(u->'tablas') > 0 from uso_almacenamiento() u),
  'ESP-1 Taller ve el espacio usado de la base y de los archivos');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla($q$ select reporte_taller_avanzado(current_date, current_date) $q$, 'Solo taller',
  'REP-3 Solo taller ve los reportes avanzados');
select pruebas.falla($q$ select uso_almacenamiento() $q$, 'No tienes permiso', 'ESP-2 El despachador no ve el espacio usado');

-- Las vistas solo usan funciones que los usuarios pueden ejecutar
-- (en Supabase, si no, la pantalla marca "permission denied for function").
reset role;
select pruebas.ok(not exists (
  select 1 from pg_rewrite r
    join pg_class v on v.oid = r.ev_class and v.relkind = 'v'
    join pg_namespace nv on nv.oid = v.relnamespace and nv.nspname = 'public'
    join pg_depend d on d.objid = r.oid and d.classid = 'pg_rewrite'::regclass and d.refclassid = 'pg_proc'::regclass
    join pg_proc p on p.oid = d.refobjid
   where not has_function_privilege('authenticated', p.oid, 'execute')),
  'SEG-V1 Ninguna vista usa una función que los usuarios no pueden ejecutar');
select pruebas.ok(not exists (
  select 1 from pg_policy pol
    join pg_depend d on d.objid = pol.oid and d.classid = 'pg_policy'::regclass and d.refclassid = 'pg_proc'::regclass
   where not has_function_privilege('authenticated', d.refobjid, 'execute')),
  'SEG-V2 Ninguna regla de RLS usa una función que los usuarios no pueden ejecutar');
set role authenticated;

-- ---------------------------------------------------------------------
-- Seguridad: sin escritura directa, consulta solo lee, anónimo no ve
-- ---------------------------------------------------------------------
select pruebas.falla($q$ insert into movimientos (id, tipo_movimiento, estado, registrado_por, fecha_local)
  values (gen_random_uuid(), 'actualizacion', 'confirmado', auth.uid(), now()) $q$,
  'row-level security', 'Caseta no puede insertar directo en movimientos');
do $$ declare n int; begin
  update estado_actual set ubicacion = 'fuera';
  get diagnostics n = row_count;
  perform pruebas.ok(n = 0, 'Update directo a estado_actual no afecta ninguna fila');
end $$;
do $$ declare n int; begin
  delete from movimientos;
  get diagnostics n = row_count;
  perform pruebas.ok(n = 0, 'Nadie puede borrar el historial');
end $$;

select pruebas.como('00000000-0000-0000-0000-0000000000f0');
select pruebas.ok((select count(*) from v_unidades) > 0, 'Usuario de consulta puede ver el patio');
select pruebas.falla($q$ select registrar_movimiento('{"id":"60000000-0000-0000-0000-000000000001"}') $q$,
  'no tiene permiso', 'Usuario de consulta no puede registrar');
select pruebas.ok((select count(*) from auditoria) = 0, 'Usuario de consulta no ve la auditoría');

select pruebas.como('00000000-0000-0000-0000-00000000000a');
select pruebas.ok((select count(*) from auditoria) > 0, 'Administrador ve la auditoría');
select pruebas.falla($q$ update perfiles set rol = 'caseta' where id = auth.uid() $q$,
  'propio rol', 'El admin no puede quitarse su propio rol');

select pruebas.como('00000000-0000-0000-0000-0000000000ee');
select pruebas.ok((select count(*) from movimientos) = 0 and mi_rol() is null,
  'Usuario recién creado (sin activar) no ve nada');

reset role;
set role anon;
select pruebas.falla($q$ select count(*) from movimientos $q$, 'permission denied', 'Anónimo no ve nada');
reset role;

-- =====================================================================
-- 2.9.0: líneas del grupo, OT para todas las unidades, documentos y
-- entrada con fecha
-- =====================================================================
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');  -- taller
select pruebas.ok(lineas_grupo() @> '[{"nombre":"MILLENNIAL"},{"nombre":"JIGSAW"}]',
  'LIN-1 Las líneas del grupo (STX, MILLENNIAL, JIGSAW) quedan configuradas');
select guardar_unidad('{"tipo":"tractocamion","numero":"LIN-5"}');
select pruebas.como('00000000-0000-0000-0000-00000000000c');  -- guardia
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'empresa_id', (select id from empresas where nombre = 'MILLENNIAL'),
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'MIL-9', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))));
reset role;
select pruebas.ok((select not propia from unidades where numero = 'MIL-9'),
  'LIN-2 Una unidad que solo pasa por caseta no queda registrada (solo taller registra unidades)');
set role authenticated;
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'empresa_id', null,
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo',
  'tractocamion_numero', 'LIN-5', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))));
reset role;
select pruebas.ok((select count(*) = 1 from unidades where numero = 'LIN-5'),
  'LIN-3 Si el guardia no elige línea, caseta usa la unidad que dio de alta taller');
set role authenticated;

-- Unidad de otra línea (PURE): el despachador pide la OT, taller acepta
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'linea_id', '10000000-0000-0000-0000-000000000002',
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'EXT-9', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja'))));
select pruebas.como('00000000-0000-0000-0000-00000000000d');  -- despachador
select solicitar_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'EXT-9'), 'falla', 'Luces traseras'));
reset role;
select pruebas.ok((select cliente_empresa_id = '10000000-0000-0000-0000-000000000002' and estado = 'solicitud'
         from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = 'EXT-9'),
  'SOLX-1 Una caja de otra línea también se pide a taller (servicio a esa línea)');
select pruebas.ok(exists (select 1 from push_cola where titulo = '🔧 Solicitud de OT: unidad EXT-9 (PURE)'),
  'SOLX-2 Taller recibe el aviso con la línea');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.falla($q$ select responder_solicitud_ot((select o.id from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                                where u.numero = 'EXT-9'), true, null) $q$,
  'Escribe quién de PURE autorizó', 'AUTL-1 Otra línea: para aceptar se anota quién de la línea autorizó');
select responder_solicitud_ot((select o.id from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                                where u.numero = 'EXT-9'), true, 'Juan de PURE por teléfono');
select pruebas.ok((select ubicacion = 'taller' from v_unidades where numero = 'EXT-9'),
  'SOLX-3 Al aceptar, queda en taller en el inventario');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'linea_id', '10000000-0000-0000-0000-000000000002',
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
  'caja_numero', 'EXT-9', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja')))) $q$,
  'EN TALLER con la OT-', 'SOLX-4 Y no sale hasta que taller la libere');
reset role;
select pruebas.ok(not exists (select 1 from movimientos m join unidades u on u.id = m.caja_id
                               where u.numero = 'EXT-9' and m.tipo_movimiento = 'salida'),
  'SOLX-5 La salida rechazada no deja rastro');
set role authenticated;

-- Operadores: tipo, línea y documentos
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok(guardar_operador('{"nombre":"Permi Sin Número","tipo_operador":"permisionario"}') is not null,
  'OPE-1 Un permisionario se da de alta sin número de empleado');
select pruebas.falla($q$ select guardar_operador('{"nombre":"X","numero_empleado":"OPE-X","rfc":"ABC"}') $q$,
  'RFC no es válido', 'OPE-2 El RFC se valida');
select pruebas.falla($q$ select guardar_operador('{"nombre":"X","numero_empleado":"OPE-X","empresa_id":"10000000-0000-0000-0000-000000000002"}') $q$,
  'líneas de caseta', 'OPE-3 La línea del operador es una de las de caseta');
select guardar_operador(jsonb_build_object('nombre', 'Transfer Uno', 'numero_empleado', 'OPE-T1', 'tipo_operador', 'transfer',
  'empresa_id', (select id from empresas where nombre = 'JIGSAW'), 'rfc', 'tuno800101ab1', 'direccion', 'Calle 1',
  'licencia', 'L1', 'licencia_vence', '2030-01-01', 'examen_medico_vence', '2030-01-01',
  'visa', 'v1', 'visa_vence', '2020-01-01', 'fast', 'f1', 'fast_vence', '2030-01-01', 'gafete_anam', 'g1'));
select pruebas.ok((select jsonb_array_length(documentos) = 5 and documentos_vencidos = 1 and documentos_sin_fecha = 1
                          and empresa = 'JIGSAW' and rfc = 'TUNO800101AB1'
                     from v_operadores_propios where numero_empleado = 'OPE-T1'),
  'OPE-4 Transfer/B1: licencia, examen, visa, FAST y gafete ANAM con su vigencia');
select guardar_operador(jsonb_build_object('id', (select id from operadores where numero_empleado = 'OPE-T1'),
  'nombre', 'Transfer Uno', 'numero_empleado', 'OPE-T1', 'tipo_operador', 'nacional', 'visa', 'v1'));
select pruebas.ok((select jsonb_array_length(documentos) = 2 and visa is null and empresa = 'JIGSAW'
                     from v_operadores_propios where numero_empleado = 'OPE-T1'),
  'OPE-5 Nacional: solo licencia y examen médico; conserva su línea');

-- Unidades: servicio, línea y documentos
select pruebas.falla($q$ select guardar_unidad('{"tipo":"tractocamion","numero":"UNI-1","empresa_id":"10000000-0000-0000-0000-000000000002"}') $q$,
  'líneas de caseta', 'UNI-1 La línea de la unidad es una de las de caseta');
select guardar_unidad(jsonb_build_object('tipo', 'tractocamion', 'numero', 'UNI-1', 'servicio', 'b1_transfer',
  'empresa_id', (select id from empresas where nombre = 'MILLENNIAL')));
select pruebas.ok((select jsonb_array_length(documentos_faltantes) = 6 and linea = 'MILLENNIAL'
                     from v_unidades_propias where numero = 'UNI-1'),
  'UNI-2 B1/transfer pide aseguranza MX y USA, tarjeta de circulación y 3 TAGs');
select guardar_documento(jsonb_build_object('unidad_id', (select id from unidades where numero = 'UNI-1'),
  'tipo', 'seguro_usa', 'folio', 'POL-1', 'descripcion', 'Progressive', 'vence', '2030-01-01'));
select guardar_documento(jsonb_build_object('unidad_id', (select id from unidades where numero = 'UNI-1'),
  'tipo', 'tag_anam', 'folio', 'TAG-1'));
select pruebas.ok((select documentos_faltantes = '["poliza_seguro", "tarjeta_circulacion", "tag_laredo_expo", "tag_laredo_impo"]'::jsonb
                     from v_unidades_propias where numero = 'UNI-1'),
  'UNI-3 Al registrar documentos dejan de faltar');
select guardar_unidad(jsonb_build_object('id', (select id from unidades where numero = 'UNI-1'),
  'tipo', 'tractocamion', 'numero', 'UNI-1', 'servicio', 'nacional'));
select pruebas.ok((select documentos_faltantes = '["poliza_seguro"]'::jsonb and linea = 'MILLENNIAL'
                     from v_unidades_propias where numero = 'UNI-1'),
  'UNI-4 Nacional solo pide la aseguranza MX; editar sin línea conserva la suya');

-- Entrada de taller con fecha
select guardar_unidad('{"tipo":"tractocamion","numero":"ENTF-1"}');
select guardar_unidad('{"tipo":"tractocamion","numero":"ENTF-2"}');
select pruebas.falla($q$ select entrada_taller(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENTF-1'),
  'fecha', now() + interval '1 day')) $q$, 'no puede ser futura', 'ENTF-1 La fecha de entrada no puede ser futura');
select entrada_taller(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENTF-1'),
  'fecha', date_trunc('minute', now() - interval '3 days')));
select pruebas.ok((select fecha_ingreso = date_trunc('minute', now() - interval '3 days')
                     from estado_actual e join unidades u on u.id = e.unidad_id where u.numero = 'ENTF-1'),
  'ENTF-2 Los días en patio cuentan desde la fecha que puso taller');
select entrada_taller(jsonb_build_object('unidad_id', (select id from unidades where numero = 'ENTF-2'),
  'fecha', date_trunc('minute', now() - interval '2 days'), 'en_taller', true, 'falla', 'Fuga de aire', 'sistema', 'Frenos'));
select pruebas.ok((select o.creado_en = date_trunc('minute', now() - interval '2 days') and o.estado = 'diagnostico'
                     from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = 'ENTF-2')
                  and (select ubicacion = 'taller' from v_unidades where numero = 'ENTF-2'),
  'ENTF-3 Si entró con fallas, su OT cuenta desde esa fecha y queda en taller');
select pruebas.ok((select kpis ? 'cargas_dudosas' and kpis ? 'costo_km_diesel'
                     from (select reporte_taller_avanzado(current_date - 30, current_date) -> 'kpis' as kpis) x),
  'REP-4 El reporte separa los rellenos dudosos y el costo por km');
reset role;

-- =====================================================================
-- 2.10.0: OT visible en patio, listas de caseta y el guardia decide
-- =====================================================================
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');  -- guardia
-- Caja de otra línea con anomalía: el guardia dice que NO va a taller
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'linea_id', '10000000-0000-0000-0000-000000000002', 'enviar_taller', false,
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'ASK-1', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja', 3))));
reset role;
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select autorizar_movimiento((select m.id from movimientos m join unidades u on u.id = m.caja_id where u.numero = 'ASK-1'), 'Entra', false);
reset role;
select pruebas.ok(not exists (select 1 from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = 'ASK-1'),
  'ASK-1 Si al autorizar se dice que no, la anomalía no abre OT (solo el correo)');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
-- Al salir encuentra otra anomalía y SÍ la manda a taller
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'linea_id', '10000000-0000-0000-0000-000000000002', 'enviar_taller', true,
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'caja',
  'caja_id', (select id from unidades where numero = 'ASK-1'),
  'caja_numero', 'ASK-1', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja', 5))));
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select autorizar_movimiento((select m.id from movimientos m join unidades u on u.id = m.caja_id
                              where u.numero = 'ASK-1' and m.tipo_movimiento = 'salida'), 'Sale', true);
reset role;
select pruebas.ok((select o.estado = 'solicitud' and o.falla like 'Reportado en caseta al salir:%'
                     from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = 'ASK-1'),
  'ASK-2 Si al autorizar se dice que sí (también al salir), se abre la solicitud de OT');
set role authenticated;

-- La solicitud no se cancela; rechazada sigue visible en patio
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'linea_id', '10000000-0000-0000-0000-000000000002',
  'id', 'a0000000-0000-0000-0000-0000000a5c03', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'ASK-3', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja', 2))));
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select autorizar_movimiento('a0000000-0000-0000-0000-0000000a5c03', 'Entra', true);
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.falla(format('select cancelar_ot(%L, %L)',
  (select o.id from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = 'ASK-3'), 'x'),
  'no se cancela', 'CANC-1 Una OT en solicitud no se cancela: se acepta o se rechaza');
select responder_solicitud_ot((select o.id from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = 'ASK-3'),
  false, 'Lo repara su línea');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((select t ->> 'ultima_estado' = 'rechazada' and t ->> 'ultima_motivo' = 'Lo repara su línea' and t ->> 'ot' is null
                     from taller_de_unidad((select id from unidades where numero = 'ASK-3')) t),
  'PAT-1 Rechazada: la ficha de la unidad sigue mostrando la OT y el motivo');
select pruebas.ok(exists (select 1 from jsonb_array_elements(taller_en_patio()) x
                           where x ->> 'unidad_id' = (select id::text from unidades where numero = 'ASK-3')
                             and x ->> 'estado' = 'rechazada'),
  'PAT-2 Y la lista del patio la marca');
select pruebas.ok(exists (select 1 from jsonb_array_elements(taller_en_patio()) x
                           where x ->> 'unidad_id' = (select id::text from unidades where numero = 'EXT-9')
                             and x ->> 'estado' = 'diagnostico'),
  'PAT-3 Una OT aceptada también se ve en la lista');

-- Listas de caseta
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((select jsonb_array_length(c -> 'lineas') >= 3
                          and not (c -> 'lineas') @> '[{"nombre":"PURE"}]'
                          and (c -> 'operadores') @> '[{"nombre":"Transfer Uno"}]'
                          and not (c -> 'operadores') @> '[{"nombre":"Juan Operador"}]'
                          and (c -> 'unidades') @> '[{"numero":"UNI-1"}]'
                          and not (c -> 'unidades') @> '[{"numero":"ASK-1"}]'
                     from catalogo_caseta() c),
  'LINC-1 Caseta ve solo las líneas elegidas y lo que registró taller');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'linea_id', null, 'linea_nombre', '  transportes   del sur ', 'empresa_nombre', 'Transportes del Sur',
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'OTRA-1', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja'))));
reset role;
select pruebas.ok((select e.nombre = 'TRANSPORTES DEL SUR' from unidades u join empresas e on e.id = u.empresa_id
                    where u.numero = 'OTRA-1')
                  and (select count(*) = 1 from empresas where nombre = 'TRANSPORTES DEL SUR'),
  'LINC-2 Una línea escrita a mano (OTRA) se guarda en esa entrada sin duplicarse');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla($q$ select guardar_lineas_caseta('{}') $q$, 'Solo taller', 'LINC-3 El guardia no cambia las líneas');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');  -- taller
select pruebas.falla(format('select guardar_lineas_caseta(%L)', jsonb_build_object(
  'excepciones', jsonb_build_array('10000000-0000-0000-0000-000000000002'),
  'permisionarios', jsonb_build_array('10000000-0000-0000-0000-000000000002'))),
  'solo puede estar en un grupo', 'LINC-4 Una línea va en un solo grupo');
select guardar_lineas_caseta(jsonb_build_object(
  'propias', '[]'::jsonb,
  'excepciones', (select jsonb_agg(id) from empresas where nombre in ('MILLENNIAL', 'JIGSAW')),
  'permisionarios', jsonb_build_array('10000000-0000-0000-0000-000000000002')));
select pruebas.ok((select (c -> 'lineas') @> '[{"nombre":"PURE","grupo":"permisionario"},{"nombre":"MILLENNIAL","grupo":"excepcion"}]'
                          and (c -> 'lineas') @> '[{"id":"10000000-0000-0000-0000-000000000001","grupo":"propia"}]'
                          and not (c -> 'lineas') @> '[{"nombre":"TRANSPORTES DEL SUR"}]'
                     from catalogo_caseta() c),
  'LINC-5 Taller elige propias, excepciones y permisionarios; la principal siempre es propia');
select agregar_linea_caseta('juan perez', 'permisionario');
select renombrar_linea((select id from empresas where nombre = 'JUAN PEREZ'), 'Juan Pérez García');
select pruebas.ok((select (c -> 'lineas') @> '[{"nombre":"JUAN PÉREZ GARCÍA","grupo":"permisionario"}]' from catalogo_caseta() c),
  'LINC-6 Taller agrega un permisionario y le cambia el nombre');
select pruebas.falla(format('select renombrar_linea(%L, %L)', (select id from empresas where nombre = 'JUAN PÉREZ GARCÍA'), 'pure'),
  'Ya existe otra línea', 'LINC-7 No se repite el nombre');

-- Taller: cuenta la línea transportista del viaje
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'empresa_id', '10000000-0000-0000-0000-000000000002', 'linea_id', '10000000-0000-0000-0000-000000000001',
  'id', 'a0000000-0000-0000-0000-0000000a7101', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'VIA-1', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja', 2))));
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select autorizar_movimiento('a0000000-0000-0000-0000-0000000a7101', 'Entra', true);
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select autoriza_linea = 'PURE' and autoriza_grupo = 'permisionario'
                     from v_ordenes_trabajo where unidad_numero = 'VIA-1'),
  'VIAJE-1 Caja propia traída por un permisionario: la reparación la autoriza el permisionario');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'empresa_id', '10000000-0000-0000-0000-000000000001', 'linea_id', '10000000-0000-0000-0000-000000000002',
  'id', 'a0000000-0000-0000-0000-0000000a7102', 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'VIA-2', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja', 2))));
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select autorizar_movimiento('a0000000-0000-0000-0000-0000000a7102', 'Entra', true);
select solicitar_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'VIA-1'), 'falla', 'Otra'));
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select autoriza_empresa_id is null and cliente_empresa_id is null
                     from v_ordenes_trabajo where unidad_numero = 'VIA-2'),
  'VIAJE-2 Caja de otra línea en viaje propio: taller decide, sin cobro');
select responder_solicitud_ot((select id from v_ordenes_trabajo where unidad_numero = 'VIA-2'), true, null);
select pruebas.ok((select estado = 'diagnostico' from v_ordenes_trabajo where unidad_numero = 'VIA-2'),
  'VIAJE-3 Viaje propio: taller acepta sin pedir autorización a nadie');

-- Unidades: solo las registra taller; se pueden quitar de la lista
select guardar_unidad(jsonb_build_object('tipo', 'caja', 'numero', 'VIA-2',
  'empresa_id', '10000000-0000-0000-0000-000000000002'));
select pruebas.ok((select count(*) = 1 and bool_and(propia) from unidades where numero = 'VIA-2'),
  'REG-1 Taller registra una caja que ya pasó por caseta (mismo registro)');
select pruebas.falla(format('select quitar_unidad_registrada(%L)', (select id from unidades where numero = 'VIA-2')),
  'OT abierta', 'REG-2 Con OT abierta no se quita');
select quitar_unidad_registrada((select id from unidades where numero = 'UNI-1'));
select pruebas.ok((select not propia from unidades where numero = 'UNI-1')
                  and not (select (c -> 'unidades') @> '[{"numero":"UNI-1"}]' from catalogo_caseta() c),
  'REG-3 Taller quita una unidad de la lista (su historial se conserva)');
-- 2.12.0: panel, flota, baja formal y reporte de diésel
select pruebas.ok((select (p -> 'cifras') ? 'en_taller' and jsonb_typeof(p -> 'urgentes') = 'array'
                          and (p -> 'en_taller') @> '[{"unidad":"VIA-2"}]'
                     from panel_taller() p),
  'PANEL-1 Taller ve el panel con cifras, lo urgente y las unidades en taller');
select pruebas.ok((select (f) @> '[{"numero":"VIA-2","estado":"taller"}]' from flota_taller() f),
  'FLOTA-1 La flota marca la unidad con OT aceptada como en taller');
select pruebas.ok((select not (f) @> '[{"numero":"UNI-1"}]' from flota_taller() f),
  'FLOTA-2 La flota no incluye unidades quitadas de la lista');
select pruebas.falla(format('select baja_unidad(%L, %L, %L)', (select id from unidades where numero = 'VIA-2'), 'Vendida', 'venta'),
  'Ciérrala o cancélala', 'BAJA-1 No se da de baja con OT abierta');
select pruebas.falla(format('select baja_unidad(%L, %L, %L)', (select id from unidades where numero = '702'), 'X', 'regalo'),
  'tipo de baja', 'BAJA-2 El tipo de baja es obligatorio y de la lista');
select pruebas.falla(format('select baja_unidad(%L, %L, %L, %L)', (select id from unidades where numero = '702'), 'Vendida', 'venta',
  current_date + 5), 'futura', 'BAJA-3 La fecha de baja no puede ser futura');
select baja_unidad((select id from unidades where numero = '702'), 'Vendida a Transportes X', 'venta', current_date - 2);
select pruebas.ok((select not activa and baja_tipo = 'venta' and operador_id is null from v_unidades_propias where numero = '702')
                  and not (select (c -> 'unidades') @> '[{"numero":"702"}]' from catalogo_caseta() c)
                  and not (select (f) @> '[{"numero":"702"}]' from flota_taller() f)
                  and not exists (select 1 from retenciones_taller r join unidades u on u.id = r.unidad_id
                                   where u.numero = '702' and r.liberada_en is null),
  'BAJA-4 Baja con tipo y fecha: suelta al operador, libera retención y sale de caseta y flota');
select pruebas.falla(format('select baja_unidad(%L, %L, %L)', (select id from unidades where numero = '702'), 'Otra', 'venta'),
  'ya está dada de baja', 'BAJA-5 No se da de baja dos veces');
select reactivar_unidad((select id from unidades where numero = '702'));
select pruebas.ok((select activa and baja_tipo is null from v_unidades_propias where numero = '702'),
  'BAJA-6 Reactivar limpia el tipo de baja');
select pruebas.ok((select (r -> 'resumen' ->> 'cargas')::int >= 1 and (r -> 'resumen' ->> 'litros_pipas')::numeric >= 10000
                          and jsonb_array_length(r -> 'pipas') >= 1 and jsonb_array_length(r -> 'unidades') >= 1
                          and jsonb_array_length(r -> 'operadores') >= 1
                          and jsonb_array_length(r -> 'por_dia') = 31
                     from reporte_diesel(current_date - 30, current_date) r),
  'DREP-1 Reporte de diésel: resumen, pipas, rellenos por unidad y operador, y por día');
select pruebas.falla('select reporte_diesel(current_date, current_date - 1)', 'después de la inicial',
  'DREP-2 Rango de fechas al revés');
select pruebas.ok((select bool_and((c ->> 'semana')::int = extract(week from ((c ->> 'fecha')::timestamptz at time zone 'America/Matamoros'))::int
                                   and (c ->> 'km_inicial' is null or (c ->> 'km')::numeric - (c ->> 'km_inicial')::numeric = (c ->> 'recorridos')::numeric))
                     from jsonb_array_elements((select reporte_diesel(current_date - 30, current_date) -> 'cargas')) c),
  'DREP-4 Cada relleno trae su semana y su km inicial (km final − km inicial = distancia)');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla('select panel_taller()', 'permiso', 'PANEL-2 El despachador no ve el panel de taller');
select pruebas.falla('select reporte_diesel(current_date - 1, current_date)', 'Solo taller', 'DREP-3 El despachador no ve el reporte de diésel');
reset role;

-- 2.13.0: Fase 3 Preventivo
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select count(*) filter (where s ->> 'tipo_unidad' = 'tractocamion') = 9
                          and count(*) filter (where s ->> 'tipo_unidad' = 'caja') = 7
                     from jsonb_array_elements((select servicios_preventivos_lista() -> 'servicios')) s),
  'PREV-1 Viene cargado el plan típico (9 servicios de tracto y 7 de caja, con la revisión de llantas)');
select pruebas.ok((select bool_and(s ->> 'estado' = 'sin_dato')
                     from jsonb_array_elements((select preventivo_de_unidad((select id from unidades where numero = '701' and propia)) -> 'servicios')) s),
  'PREV-2 Sin capturar, los servicios salen "sin dato"');
select iniciar_preventivo((select id from unidades where numero = '701' and propia));
select pruebas.ok((select count(*) = 9 from preventivo_unidad where unidad_id = (select id from unidades where numero = '701' and propia))
                  and (select bool_and(s ->> 'estado' = 'al_dia')
                         from jsonb_array_elements((select preventivo_de_unidad((select id from unidades where numero = '701' and propia)) -> 'servicios')) s),
  'PREV-3 Empezar desde hoy: todos al día con el km actual');
select pruebas.falla(format('select registrar_servicio_hecho(%L, %L, 2000000, (now() at time zone ''America/Matamoros'')::date)',
  (select id from unidades where numero = '701' and propia),
  (select id from servicios_preventivos where nombre = 'Engrasado general')), 'mayor al km actual',
  'PREV-4 El km del último servicio no puede pasar el km actual');
select registrar_servicio_hecho((select id from unidades where numero = '701' and propia),
  (select id from servicios_preventivos where nombre = 'Engrasado general'), 1375961 - 10500, current_date - 5);
select registrar_servicio_hecho((select id from unidades where numero = '701' and propia),
  (select id from servicios_preventivos where nombre = 'Revisión de frenos'), 1375961 - 24000, current_date - 10);
select pruebas.ok((select count(*) filter (where s ->> 'servicio' = 'Engrasado general' and s ->> 'estado' = 'vencido') = 1
                          and count(*) filter (where s ->> 'servicio' = 'Revisión de frenos' and s ->> 'estado' = 'por_vencer') = 1
                     from jsonb_array_elements((select preventivo_de_unidad((select id from unidades where numero = '701' and propia)) -> 'servicios')) s),
  'PREV-5 Por km: pasado el intervalo vence; a menos de 2,000 km está por vencer');
select registrar_servicio_hecho((select id from unidades where numero = 'CJ-77' and propia),
  (select id from servicios_preventivos where nombre = 'Engrasado de caja'), null, current_date - 31);
select pruebas.ok((select s ->> 'estado' = 'vencido'
                     from jsonb_array_elements((select preventivo_de_unidad((select id from unidades where numero = 'CJ-77' and propia)) -> 'servicios')) s
                    where s ->> 'servicio' = 'Engrasado de caja'),
  'PREV-6 Caja por días: a los 31 días el engrasado mensual está vencido');
reset role;
select _aviso_preventivo();
select pruebas.ok((select _aviso_preventivo()) = 0
                  and exists (select 1 from push_cola where titulo like '%Servicio vencido%' and cuerpo like 'Tracto 701%'),
  'PREV-7 Aviso a taller de servicio vencido, una sola vez por unidad');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select ot_preventiva(jsonb_build_object('unidad_id', (select id from unidades where numero = '701' and propia),
  'servicios', jsonb_build_array((select id from servicios_preventivos where nombre = 'Engrasado general'))));
select pruebas.ok((select o.tipo = 'preventiva' and o.prioridad = 'programada' and o.tareas_total = 2
                     from v_ordenes_trabajo o where o.unidad_numero = '701' and _ot_abierta(o.estado))
                  , 'PREV-8 OT preventiva con las tareas del servicio');
select pruebas.ok((select s ->> 'estado' = 'en_ot'
                     from jsonb_array_elements((select preventivo_de_unidad((select id from unidades where numero = '701' and propia)) -> 'servicios')) s
                    where s ->> 'servicio' = 'Engrasado general'),
  'PREV-9 El servicio queda "en OT" mientras la OT está abierta');
select ot_preventiva(jsonb_build_object('unidad_id', (select id from unidades where numero = '701' and propia),
  'servicios', jsonb_build_array((select id from servicios_preventivos where nombre = 'Revisión de frenos'))));
select pruebas.ok((select count(*) = 1 and sum(tareas_total) = 5 from v_ordenes_trabajo
                    where unidad_numero = '701' and _ot_abierta(estado)),
  'PREV-10 Otro servicio con OT abierta se agrega a la misma OT');
reset role;
select _cambiar_estado_ot((select id from ordenes_trabajo o where o.unidad_id = (select id from unidades where numero = '701' and propia)
                             and _ot_abierta(o.estado)), 'terminada', 'Prueba');
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select count(*) filter (where s ->> 'servicio' in ('Engrasado general', 'Revisión de frenos')
                                             and s ->> 'estado' = 'al_dia' and (s ->> 'ultima_fecha')::date = current_date) = 2
                     from jsonb_array_elements((select preventivo_de_unidad((select id from unidades where numero = '701' and propia)) -> 'servicios')) s),
  'PREV-11 Al terminar la OT se reinicia el contador de sus servicios');
select pruebas.ok((select (r ->> 'hechos')::int = 2 and (r ->> 'tarde')::int = 1 and (r ->> 'a_tiempo')::int = 1
                          and (r -> 'tipos') @> '[{"tipo":"preventiva"}]'
                     from reporte_preventivo(current_date - 30, current_date) r),
  'PREV-12 Cumplimiento: el engrasado salió tarde y los frenos a tiempo');
select aplica_servicio((select id from unidades where numero = '702' and propia),
  (select id from servicios_preventivos where nombre = 'Filtro de aire'), false);
select pruebas.ok((select s ->> 'estado' = 'no_aplica'
                     from jsonb_array_elements((select preventivo_de_unidad((select id from unidades where numero = '702' and propia)) -> 'servicios')) s
                    where s ->> 'servicio' = 'Filtro de aire'),
  'PREV-13 Un servicio se puede marcar "no aplica" para una unidad');
select pruebas.falla($q$ select guardar_servicio_preventivo('{"nombre":"Lavado","tipo_unidad":"caja"}') $q$,
  'cada cuántos', 'PREV-14 El servicio necesita km o días');
select guardar_servicio_preventivo('{"nombre":"Lavado","tipo_unidad":"caja","cada_km":5000,"cada_dias":15,"tareas":["Lavar"," "]}');
select pruebas.ok((select cada_km is null and cada_dias = 15 and tareas = array['Lavar'] from servicios_preventivos where nombre = 'Lavado'),
  'PREV-15 Las cajas no llevan km: solo se guardan los días');
select pruebas.ok((select (p -> 'cifras') ? 'prev_vencidos' from panel_taller() p)
                  and (select f @> '[{"numero":"CJ-77","servicios_vencidos":1}]' from flota_taller() f),
  'PREV-16 Panel y flota muestran el preventivo vencido');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla('select preventivo_unidades()', 'permiso', 'PREV-17 El despachador no ve el preventivo');
select pruebas.falla(format('select iniciar_preventivo(%L)', (select id from unidades where numero = '702' and propia)), 'permiso',
  'PREV-18 El despachador no captura servicios');
reset role;

-- =====================================================================
-- Fase 4: Inventario de refacciones (2.14.0)
-- =====================================================================
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select guardar_refaccion('{"codigo":" fl-2016 ","descripcion":"Filtro de aceite Fleetguard","unidad_medida":"pieza","minimo":2,"maximo":10,"existencia_inicial":4,"costo_inicial":300}');
select pruebas.ok((select codigo = 'FL-2016' and existencia = 4 and costo_promedio = 300 from refacciones where codigo = 'FL-2016')
                  and (select count(*) = 1 from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
                        where r.codigo = 'FL-2016' and m.motivo = 'Existencia inicial'),
  'INV-1 Alta con existencia inicial: clave en mayúsculas y movimiento de existencia inicial');
select pruebas.falla($q$ select guardar_refaccion('{"codigo":"FL-2016","descripcion":"Otro"}') $q$, 'Ya existe', 'INV-2 No se repite la clave');
select pruebas.falla($q$ select guardar_refaccion('{"codigo":"X1","descripcion":"X","minimo":5,"maximo":2}') $q$, 'máximo', 'INV-3 Máximo menor al mínimo se rechaza');
select entrada_refaccion(jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'FL-2016'),
  'cantidad', 6, 'costo_unitario', 350, 'factura', 'A-123', 'proveedor_id', (select id from proveedores where nombre = 'Taller Diesel del Norte')));
select pruebas.ok((select existencia = 10 and costo_promedio = 330 and ultimo_costo = 350 from refacciones where codigo = 'FL-2016'),
  'INV-4 Entrada: sube existencia y recalcula costo promedio ((4×300+6×350)/10 = 330)');
select pruebas.falla(format($q$ select salida_refaccion('{"refaccion_id":"%s","cantidad":11,"ot_id":"%s"}') $q$,
    (select id from refacciones where codigo = 'FL-2016'), (select id from ordenes_trabajo where folio = 17)),
  'Solo hay', 'INV-5 No se saca más de lo que hay');
select pruebas.falla(format($q$ select salida_refaccion('{"refaccion_id":"%s","cantidad":1,"ot_id":"%s"}') $q$,
    (select id from refacciones where codigo = 'FL-2016'), (select id from ordenes_trabajo where folio = 16)),
  'no admite', 'INV-6 Una solicitud no recibe refacciones');
select pruebas.falla(format($q$ select salida_refaccion('{"refaccion_id":"%s","cantidad":1}') $q$, (select id from refacciones where codigo = 'FL-2016')),
  'para qué', 'INV-7 Sin OT hay que decir para qué se usa');
select salida_refaccion(jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'FL-2016'),
  'cantidad', 3, 'ot_id', (select id from ordenes_trabajo where folio = 17)));
select pruebas.ok((select existencia = 7 from refacciones where codigo = 'FL-2016')
                  and (select (r ->> 'total')::numeric = 990 from refacciones_de_ot((select id from ordenes_trabajo where folio = 17)) r),
  'INV-8 Salida a OT al costo promedio: la OT suma $990 de refacciones');
select devolver_refaccion(jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'FL-2016'),
  'cantidad', 1, 'ot_id', (select id from ordenes_trabajo where folio = 17)));
select pruebas.ok((select existencia = 8 from refacciones where codigo = 'FL-2016')
                  and (select (r ->> 'total')::numeric = 660 and r -> 'lineas' @> '[{"cantidad":2}]'
                         from refacciones_de_ot((select id from ordenes_trabajo where folio = 17)) r),
  'INV-9 Devolución: regresa al almacén y baja el costo de la OT');
select pruebas.falla(format($q$ select devolver_refaccion('{"refaccion_id":"%s","cantidad":3,"ot_id":"%s"}') $q$,
    (select id from refacciones where codigo = 'FL-2016'), (select id from ordenes_trabajo where folio = 17)),
  'solo se le han dado', 'INV-10 No se devuelve más de lo que se dio a la OT');
select salida_refaccion(jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'FL-2016'),
  'cantidad', 1, 'ot_id', (select id from ordenes_trabajo where folio = 18)));
select pruebas.ok((select costo_final = 330 from ordenes_trabajo where folio = 18)
                  and exists (select 1 from ot_historial h join ordenes_trabajo o on o.id = h.ot_id
                               where o.folio = 18 and h.nota like 'Costo final actualizado por refacción FL-2016%'),
  'INV-11 Refacción a una OT terminada ajusta su costo final y queda en el historial');
select salida_refaccion(jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'FL-2016'),
  'cantidad', 5, 'motivo', 'Taller general'));
reset role;
select pruebas.ok((select existencia = 2 and avisado_minimo_en is not null from refacciones where codigo = 'FL-2016')
                  and (select count(*) = 1 from push_cola where titulo like '%mínimo%' and cuerpo like 'FL-2016%'),
  'INV-12 Al llegar al mínimo avisa a taller (una vez)');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.falla(format($q$ select ajustar_refaccion('%s', 2, 'conteo') $q$, (select id from refacciones where codigo = 'FL-2016')),
  'igual', 'INV-13 Ajuste sin diferencia se rechaza');
select ajustar_refaccion((select id from refacciones where codigo = 'FL-2016'), 5, 'Conteo físico: aparecieron 3');
select pruebas.ok((select existencia = 5 and avisado_minimo_en is null from refacciones where codigo = 'FL-2016')
                  and (select k -> 0 ->> 'tipo' = 'ajuste' and (k -> 0 ->> 'cantidad')::numeric = 3
                         from kardex_refaccion((select id from refacciones where codigo = 'FL-2016')) k),
  'INV-14 Ajuste por conteo deja lo contado, queda en el kárdex y quita el aviso');
select pruebas.ok((select l @> '[{"codigo":"FL-2016","estado":"ok","existencia":5}]' from inventario_lista() l)
                  and (select (r ->> 'valor_almacen')::numeric = 1650 and r -> 'por_unidad' @> '[{"unidad":"701"}]'
                         from reporte_inventario(current_date - 30, current_date) r)
                  and (select (p -> 'cifras') ? 'refacciones_minimo' from panel_taller() p),
  'INV-15 Lista, reporte (valor del almacén y consumo por unidad) y panel');
select pruebas.como('00000000-0000-0000-0000-0000000000a5');
select pruebas.falla(format($q$ select entrada_refaccion('{"refaccion_id":"%s","cantidad":1,"costo_unitario":1}') $q$,
    (select id from refacciones where codigo = 'FL-2016')), 'permiso', 'INV-16 El mecánico no mueve el inventario');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla('select inventario_lista()', 'permiso', 'INV-17 El despachador no ve el inventario');
reset role;

-- =====================================================================
-- Inventario como sección (2.15.0)
-- =====================================================================
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select guardar_refaccion('{"codigo":"BAL-01","descripcion":"Balata delantera","categoria":"Frenos","unidad_medida":"juego","minimo":1,"maximo":4}');
select guardar_refaccion('{"codigo":"ACE-01","descripcion":"Aceite 15W40","categoria":"Lubricantes","unidad_medida":"litro","minimo":20,"maximo":200}');
select pruebas.ok((select entrada_compra(jsonb_build_object('factura', 'F-900', 'proveedor_id', (select id from proveedores where nombre = 'Taller Diesel del Norte'),
    'lineas', jsonb_build_array(
       jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'BAL-01'), 'cantidad', 4, 'costo_unitario', 1200),
       jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'ACE-01'), 'cantidad', 200, 'costo_unitario', 90)))) like 'E-%'),
  'INV-18a La compra regresa folio E-');
select pruebas.ok((select count(distinct m.folio) = 1 and count(*) = 2 from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
        where r.codigo in ('BAL-01', 'ACE-01') and m.tipo = 'entrada'),
  'INV-18 Compra con dos renglones: un solo folio E-');
select pruebas.falla(format($q$ select entrada_compra('{"lineas":[{"refaccion_id":"%s","cantidad":1,"costo_unitario":1},{"refaccion_id":"%s","cantidad":0,"costo_unitario":1}]}') $q$,
    (select id from refacciones where codigo = 'BAL-01'), (select id from refacciones where codigo = 'ACE-01')),
  'Renglón 2 (ACE-01)', 'INV-19 Un renglón malo cancela toda la compra y dice cuál');
select pruebas.ok((select existencia = 4 from refacciones where codigo = 'BAL-01'), 'INV-20 La compra cancelada no movió nada');
select pruebas.ok((select salida_vale(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 17), 'recibe', 'Juan Mecánico',
    'lineas', jsonb_build_array(
       jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'BAL-01'), 'cantidad', 1),
       jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'ACE-01'), 'cantidad', 38)))) like 'S-%'),
  'INV-21a El vale regresa folio S-');
select pruebas.ok((select bool_and(m.recibe = 'Juan Mecánico') and count(distinct m.folio) = 1 from inventario_movimientos m
        join refacciones r on r.id = m.refaccion_id where r.codigo in ('BAL-01', 'ACE-01') and m.tipo = 'salida'),
  'INV-21 Vale de salida con dos renglones, un folio S- y quién recibe');
select pruebas.ok((select (r ->> 'total')::numeric = 660 + 1200 + 38 * 90 from refacciones_de_ot((select id from ordenes_trabajo where folio = 17)) r),
  'INV-22 El vale suma a las refacciones de la OT');
select pruebas.ok((select (c ->> 'ajustadas')::int = 1 and (c ->> 'sin_diferencia')::int = 1 and (c ->> 'valor_diferencia')::numeric = -180
                          and c ->> 'folio' like 'A-%'
                     from conteo_inventario(jsonb_build_object('motivo', 'Conteo mensual', 'lineas', jsonb_build_array(
                       jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'BAL-01'), 'contado', 3),
                       jsonb_build_object('refaccion_id', (select id from refacciones where codigo = 'ACE-01'), 'contado', 160)))) c),
  'INV-23a El conteo devuelve cuántas se ajustaron y el valor');
select pruebas.ok((select ultimo_conteo is not null and existencia = 160 from refacciones where codigo = 'ACE-01'),
  'INV-23 Conteo: ajusta solo lo que cambió, da el valor de la diferencia y marca la fecha de conteo');
select pruebas.ok((select jsonb_array_length(m) >= 6 and m @> '[{"tipo":"salida","recibe":"Juan Mecánico","codigo":"ACE-01"}]'
                     from movimientos_inventario(current_date - 1, current_date) m),
  'INV-24 Lista de movimientos con folio, OT y quién recibe');
select pruebas.ok((select (p -> 'cifras') ? 'valor' and jsonb_array_length(p -> 'ultimos') > 0
                          and p -> 'top_unidades' @> '[{"unidad":"VIA-2"}]'
                     from panel_inventario() p),
  'INV-25 Panel del inventario: cifras, últimos movimientos y unidades que más consumen');
select pruebas.ok((select r -> 'por_categoria' @> '[{"categoria":"Lubricantes"}]' and r -> 'por_proveedor' @> '[{"proveedor":"Taller Diesel del Norte"}]'
                          and jsonb_array_length(r -> 'por_dia') = 31 and jsonb_array_length(r -> 'ajustes_lista') >= 1
                     from reporte_inventario(current_date - 30, current_date) r),
  'INV-26 Reporte con desglose por día, categoría, proveedor y ajustes');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla('select panel_inventario()', 'permiso', 'INV-27 El despachador no ve el panel del inventario');
reset role;

-- =====================================================================
-- Facturas: OT y almacén sin contar doble (2.16.0)
-- =====================================================================
create temp table cfdi_alm as select n, replace(replace($x$<?xml version="1.0" encoding="UTF-8"?>
<cfdi:Comprobante xmlns:cfdi="http://www.sat.gob.mx/cfd/4" Version="4.0" Serie="R" Folio="XFOL" Fecha="2026-12-22T09:00:00" SubTotal="1200.00" Total="1392.00" Moneda="MXN" TipoDeComprobante="I">
<cfdi:Emisor Rfc="RFA020202CD2" Nombre="REFACCIONES FRONTERA"/><cfdi:Receptor Rfc="SFI990101XX1" Nombre="STX FREIGHT"/>
<cfdi:Conceptos><cfdi:Concepto NoIdentificacion="FL-77" Cantidad="3" Unidad="PZA" Descripcion="Filtro de aceite" Importe="900.00"/><cfdi:Concepto Cantidad="1" Descripcion="Mano de obra" Importe="300.00"/></cfdi:Conceptos>
<cfdi:Impuestos TotalImpuestosTrasladados="192.00"/>
<cfdi:Complemento><tfd:TimbreFiscalDigital xmlns:tfd="http://www.sat.gob.mx/TimbreFiscalDigital" UUID="1a2b3c4d-0000-4000-8000-000000000XNUM"/></cfdi:Complemento>
</cfdi:Comprobante>$x$, 'XFOL', n::text), 'XNUM', n::text) as xml from (values (982), (983)) v(n);
grant select on cfdi_alm to authenticated;
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select guardar_refaccion('{"codigo":"FL-77","descripcion":"Filtro de aceite","unidad_medida":"pieza"}');
select set_config('stx.t0', (select r ->> 'total' from refacciones_de_ot((select id from ordenes_trabajo where folio = 17)) r), false);
select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 17), 'tipo', 'factura',
  'xml', (select xml from cfdi_alm where n = 982)));
select set_config('stx.doc', (select id::text from ot_documentos where folio = 'R-982'), false);
select pruebas.ok((select jsonb_array_length(a -> 'conceptos') = 2 and (a ->> 'factor_ot')::numeric = 1.16
                          and a -> 'conceptos' -> 0 ->> 'importe_ot' = '1044.00'
                     from almacen_de_factura(current_setting('stx.doc')::uuid) a),
  'FAC-1 Detalle de la factura para mandar al almacén: conceptos con su costo con IVA');
select pruebas.ok((select factura_al_almacen(jsonb_build_object('documento_id', current_setting('stx.doc'), 'lineas', jsonb_build_array(
    jsonb_build_object('concepto', 0, 'refaccion_id', (select id from refacciones where codigo = 'FL-77'), 'cantidad_factura', 1))))
  like 'E-%'), 'FAC-2 Un filtro que sobró de la factura de la OT se manda al almacén');
select pruebas.ok((select existencia = 1 and costo_promedio = 300 from refacciones where codigo = 'FL-77')
              and (select (r ->> 'total')::numeric = current_setting('stx.t0')::numeric - 348
                     from refacciones_de_ot((select id from ordenes_trabajo where folio = 17)) r),
  'FAC-3 Entra al almacén a costo sin IVA y la OT descuenta su parte con IVA');
select pruebas.falla(format($q$ select factura_al_almacen('{"documento_id":"%s","lineas":[{"concepto":0,"refaccion_id":"%s"}]}') $q$,
    current_setting('stx.doc'), (select id from refacciones where codigo = 'FL-77')),
  'ya se mandó al almacén', 'FAC-4 Un concepto no se manda dos veces');
select pruebas.falla(format($q$ select anular_documento_ot('%s', 'error') $q$, current_setting('stx.doc')),
  'conceptos en el almacén', 'FAC-5 No se quita una factura con conceptos en el almacén');
select pruebas.ok((select s -> 0 ->> 'codigo' = 'FL-77' and (s -> 0 ->> 'aprendida')::boolean and s -> 1 ->> 'refaccion_id' is null
                     from sugerir_refacciones((select proveedor_id from ot_documentos where id = current_setting('stx.doc')::uuid),
                                              (select conceptos from ot_documentos where id = current_setting('stx.doc')::uuid)) s),
  'FAC-6 La siguiente vez sugiere la refacción por proveedor y clave');
select regresar_del_almacen(current_setting('stx.doc')::uuid, 0);
select pruebas.ok((select existencia = 0 from refacciones where codigo = 'FL-77')
              and (select (r ->> 'total')::numeric = current_setting('stx.t0')::numeric
                     from refacciones_de_ot((select id from ordenes_trabajo where folio = 17)) r),
  'FAC-7 Regresar el concepto: sale del almacén y la OT vuelve a su costo');
select pruebas.falla(format($q$ select entrada_compra(jsonb_build_object('xml', (select xml from cfdi_alm where n = 982),
    'lineas', '[{"refaccion_id":"%s","cantidad":1,"costo_unitario":300}]'::jsonb)) $q$, (select id from refacciones where codigo = 'FL-77')),
  'ya está registrada en OT-', 'FAC-8 Una factura de OT no se registra también como compra');
select pruebas.ok((select entrada_compra(jsonb_build_object('xml', (select xml from cfdi_alm where n = 983),
    'lineas', jsonb_build_array(jsonb_build_object('concepto', 0, 'refaccion_id', (select id from refacciones where codigo = 'FL-77'),
                                                   'cantidad', 3, 'costo_unitario', 300)))) like 'E-%'),
  'FAC-9 Entrada de compra con XML');
select pruebas.ok((select f.folio_factura = 'R-983' and p.rfc = 'RFA020202CD2' and m.factura = 'R-983'
                     from inventario_facturas f join proveedores p on p.id = f.proveedor_id
                     join inventario_movimientos m on m.folio = f.folio
                    where f.uuid_cfdi = '1A2B3C4D-0000-4000-8000-000000000983'),
  'FAC-9b La compra guarda la factura, su proveedor y el folio en el movimiento');
select pruebas.falla($q$ select agregar_documento_ot(jsonb_build_object('ot_id', (select id from ordenes_trabajo where folio = 17),
    'tipo', 'factura', 'xml', (select xml from cfdi_alm where n = 983))) $q$,
  'ya está registrada en la entrada de compra E-', 'FAC-10 Una factura de compra no se registra también en una OT');
select pruebas.ok((select (a -> 'conceptos' -> 1 ->> 'es_servicio')::boolean and not (a -> 'conceptos' -> 0 ->> 'es_servicio')::boolean
                     from almacen_de_factura(current_setting('stx.doc')::uuid) a),
  'FAC-12 La mano de obra se reconoce como servicio');
select pruebas.falla(format($q$ select factura_al_almacen('{"documento_id":"%s","lineas":[{"concepto":1,"refaccion_id":"%s"}]}') $q$,
    current_setting('stx.doc'), (select id from refacciones where codigo = 'FL-77')),
  'es un servicio', 'FAC-13 Un servicio no se manda al almacén');
select pruebas.ok(_es_servicio('{"clave_sat":"78101802","descripcion":"Traslado"}') and _es_servicio('{"clave_unidad":"E48"}')
              and not _es_servicio('{"clave_sat":"25174800","descripcion":"Kit de servicio de frenos","unidad":"PZA"}'),
  'FAC-14 Servicio por clave SAT o unidad; una refacción no');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla(format($q$ select almacen_de_factura('%s') $q$, current_setting('stx.doc')), 'permiso',
  'FAC-11 El despachador no manda facturas al almacén');
reset role;

-- =====================================================================
-- Reporte de falla del operador y revisión de llantas (2.17.0)
-- =====================================================================
update operadores set telefono = '867-123-4567' where nombre = 'Operador Uno';
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select pruebas.ok(reportes_operador_activo(), 'OPR-1 Los reportes en línea vienen encendidos');
select pruebas.falla($q$ select reportar_falla('{"tipo":"tractocamion","numero":"T-1","nombre":"Juan Pérez","telefono":"8671112233","falla":"No arranca"}') $q$,
  'no está en el patio STX', 'OPR-2 Una unidad fuera del patio no se puede reportar');
select pruebas.falla($q$ select reportar_falla('{"tipo":"tractocamion","numero":"702","nombre":"Juan Pérez","telefono":"12345","falla":"No arranca"}') $q$,
  '10 dígitos', 'OPR-3 El teléfono va a 10 dígitos');
select pruebas.ok((select r ->> 'folio_texto' like 'OT-%' and (r ->> 'nueva')::boolean
                     from reportar_falla('{"tipo":"tractocamion","numero":"702","nombre":"Juan Pérez","telefono":"(867) 111-2233",
                                           "sistema":"Frenos y aire","falla":"Fuga de aire en la llanta trasera","puede_rodar":false}') r),
  'OPR-4 El operador reporta sin cuenta y se crea la solicitud de OT');
select pruebas.ok((select count(*) = 0 from reportes_operador) and (select count(*) = 0 from ordenes_trabajo),
  'OPR-5 Sin cuenta no se puede leer nada');
reset role;
select pruebas.ok((select o.origen = 'operador' and o.estado = 'solicitud' and o.prioridad = 'urgente' and o.puede_rodar = false
                          and o.falla like '%Reportó: Juan Pérez (tel. 8671112233, no registrado)%'
                     from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = '702' and _ot_abierta(o.estado)),
  'OPR-6 La OT dice quién reportó, que no puede rodar y va urgente');
select pruebas.ok(exists (select 1 from push_cola where titulo like '🚨 Falla reportada por operador: unidad 702%'),
  'OPR-7 Aviso a taller');
set role anon;
select pruebas.ok((select not (r ->> 'nueva')::boolean
                     from reportar_falla('{"tipo":"tractocamion","numero":"702","nombre":"Operador Uno","telefono":"8671234567",
                                           "falla":"También truena la suspensión"}') r),
  'OPR-8 Con OT abierta el reporte se agrega a esa OT');
select reportar_falla('{"tipo":"tractocamion","numero":"702","nombre":"Otro","telefono":"8670000001","falla":"Tercera falla"}');
select pruebas.falla($q$ select reportar_falla('{"tipo":"tractocamion","numero":"702","nombre":"Otro","telefono":"8670000000","falla":"Otra falla más"}') $q$,
  'se reportó hace poco', 'OPR-9 Máximo 3 reportes por unidad por hora');
reset role;
select pruebas.ok(exists (select 1 from ot_historial h join ordenes_trabajo o on o.id = h.ot_id join unidades u on u.id = o.unidad_id
                           where u.numero = '702' and h.nota like '%Operador Uno (tel. 8671234567, operador registrado)%'),
  'OPR-10 Si el teléfono es de un operador registrado, lo dice');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select activar_reportes_operador(false);
set role anon;
select pruebas.falla($q$ select reportar_falla('{"tipo":"caja","numero":"C-100","nombre":"Juan Pérez","telefono":"8671112233","falla":"Luces fundidas"}') $q$,
  'apagados', 'OPR-11 Taller puede apagar los reportes en línea');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select activar_reportes_operador(true);
select pruebas.ok((select (l ->> 'activo')::boolean and jsonb_array_length(l -> 'reportes') = 3
                          and l -> 'reportes' @> '[{"nombre":"Operador Uno","registrado":true}]'
                     from reportes_operador_lista() l),
  'OPR-13 Taller ve los últimos reportes y quién los hizo');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla('select activar_reportes_operador(false)', 'permiso', 'OPR-12 El despachador no apaga los reportes');

-- Revisión de llantas
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select (p ->> 'llantas_servicio_id') is not null and jsonb_array_length(p -> 'revisiones_llantas') = 0
                     from preventivo_de_unidad((select id from unidades where numero = 'CJ-77' and propia)) p),
  'LLA-1 La caja tiene el servicio de revisión de llantas');
select pruebas.falla(format($q$ select registrar_revision_llantas('{"unidad_id":"%s","ejes":[{"eje":"Eje 1","estado":"mal"}]}') $q$,
    (select id from unidades where numero = 'CJ-77' and propia)), 'bien, regular o cambiar', 'LLA-2 Cada eje: bien, regular o cambiar');
select pruebas.ok((select (r ->> 'folio_texto') like 'OT-%'
                     from registrar_revision_llantas(jsonb_build_object('unidad_id', (select id from unidades where numero = 'CJ-77' and propia),
                       'crear_ot', true, 'nota', 'Revisión mensual',
                       'ejes', '[{"eje":"Eje 1","estado":"bien","presion":100,"profundidad":12},{"eje":"Eje 2","estado":"cambiar","profundidad":3}]'::jsonb)) r),
  'LLA-3 Lo marcado "cambiar" abre una OT');
select pruebas.ok((select o.sistema = 'Llantas' and o.tareas_total = 1
                     from v_ordenes_trabajo o where o.unidad_numero = 'CJ-77' and _ot_abierta(o.estado)),
  'LLA-4 La OT trae la tarea de cambiar las llantas del eje');
select pruebas.ok((select s ->> 'estado' = 'al_dia' and (s ->> 'ultima_fecha')::date = current_date
                     from jsonb_array_elements((select preventivo_de_unidad((select id from unidades where numero = 'CJ-77' and propia)) -> 'servicios')) s
                    where s ->> 'servicio' = 'Revisión de llantas')
              and (select jsonb_array_length(p -> 'revisiones_llantas') = 1 and p -> 'revisiones_llantas' -> 0 ->> 'ot' like 'OT-%'
                     from preventivo_de_unidad((select id from unidades where numero = 'CJ-77' and propia)) p),
  'LLA-5 La revisión cuenta como servicio hecho hoy y queda en el historial');
select pruebas.falla(format($q$ select registrar_revision_llantas('{"unidad_id":"%s","km":5000,"ejes":[{"eje":"Eje 1","estado":"bien"}]}') $q$,
    (select id from unidades where numero = 'CJ-77' and propia)), 'no llevan km', 'LLA-6 Las cajas no llevan km');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla(format($q$ select registrar_revision_llantas('{"unidad_id":"%s","ejes":[{"eje":"Eje 1","estado":"bien"}]}') $q$,
    (select id from unidades where numero = 'CJ-77' and propia)), 'permiso', 'LLA-7 El despachador no registra revisiones');
reset role;

-- =====================================================================
-- Varias fallas en un reporte (2.18.0)
-- =====================================================================
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.ok((select (r ->> 'nueva')::boolean and (r ->> 'fallas')::int = 2
                     from solicitar_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'C-200'),
                       'fallas', '[{"sistema":"Eléctrico y luces","falla":"Luces traseras fundidas"},{"falla":"Puerta no cierra"},{"falla":"  "}]'::jsonb)) r),
  'FAL-1 El despachador manda 2 fallas en una solicitud (las vacías no cuentan)');
reset role;
select pruebas.ok((select o.sistema = 'Eléctrico y luces'
                          and o.falla = E'1. [Eléctrico y luces] Luces traseras fundidas\n2. Puerta no cierra'
                     from ordenes_trabajo o join unidades u on u.id = o.unidad_id where u.numero = 'C-200' and _ot_abierta(o.estado))
              and (select count(*) = 2 and bool_and(f.origen = 'despacho' and f.reporto is not null and not f.automatica)
                     from ot_fallas f join ordenes_trabajo o on o.id = f.ot_id join unidades u on u.id = o.unidad_id
                    where u.numero = 'C-200' and _ot_abierta(o.estado)),
  'FAL-2 La OT trae las fallas numeradas y cada una en la lista con quién la reportó');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select solicitar_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'C-200'),
  'fallas', '[{"sistema":"Llantas","falla":"Llanta ponchada eje 2"}]'::jsonb));
reset role;
select pruebas.ok((select count(*) = 3 and max(f.orden) = 3
                          and bool_or(f.orden = 3 and f.origen = 'caseta' and f.sistema = 'Llantas')
                     from ot_fallas f join ordenes_trabajo o on o.id = f.ot_id join unidades u on u.id = o.unidad_id
                    where u.numero = 'C-200' and _ot_abierta(o.estado)),
  'FAL-3 Lo que reporta el guardia después se agrega como falla 3 de la misma OT');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select crear_ot(jsonb_build_object('unidad_id', (select id from unidades where numero = 'LIN-5' and propia),
  'fallas', '[{"sistema":"Motor","falla":"Tira aceite"},{"sistema":"Frenos y aire","falla":"Fuga de aire"},{"falla":"Espejo roto"}]'::jsonb));
select pruebas.ok((select count(*) = 3 and bool_and(f.origen = 'taller')
                     from ot_fallas f join ordenes_trabajo o on o.id = f.ot_id join unidades u on u.id = o.unidad_id
                    where u.numero = 'LIN-5' and _ot_abierta(o.estado)),
  'FAL-4 Taller crea una OT con 3 fallas');
select pruebas.ok((select fallas_a_tareas(o.id) = 3 from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                    where u.numero = 'LIN-5' and _ot_abierta(o.estado)), 'FAL-5 Las 3 fallas pasan a tareas');
select pruebas.ok((select t.tareas_total = 3 from v_ordenes_trabajo t where t.unidad_numero = 'LIN-5' and _ot_abierta(t.estado))
              and (select fallas_a_tareas(o.id) = 0 from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                    where u.numero = 'LIN-5' and _ot_abierta(o.estado))
              and (select bool_and(f.tarea_id is not null) from ot_fallas f join ordenes_trabajo o on o.id = f.ot_id
                     join unidades u on u.id = o.unidad_id where u.numero = 'LIN-5' and _ot_abierta(o.estado)),
  'FAL-6 Cada falla queda ligada a su tarea y no se duplica');
select pruebas.falla(format($q$ select crear_ot('{"unidad_id":"%s","fallas":[%s]}') $q$,
    (select id from unidades where numero = 'ENT-1' and propia),
    (select string_agg('{"falla":"f' || i || '"}', ',') from generate_series(1, 11) i)),
  'Máximo 10', 'FAL-7 Máximo 10 fallas por reporte');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select pruebas.ok((select r ? 'folio_texto' and not r ? 'ot_id'
                     from reportar_falla('{"tipo":"caja","numero":"C-100","nombre":"Pedro Gómez","telefono":"8679990000",
                       "fallas":[{"sistema":"Eléctrico y luces","falla":"Sin luces de freno"},{"sistema":"Carrocería y caja","falla":"Lona rota"}],
                       "puede_rodar":true}') r),
  'FAL-8 El operador reporta 2 fallas desde el link');
reset role;
select pruebas.ok((select count(*) = 2 and bool_and(f.origen = 'operador' and f.reporto = 'Pedro Gómez (tel. 8679990000)')
                     from ot_fallas f join ordenes_trabajo o on o.id = f.ot_id join unidades u on u.id = o.unidad_id
                    where u.numero = 'C-100' and _ot_abierta(o.estado)),
  'FAL-9 Las fallas del operador quedan con su nombre y teléfono');
create temp table una_falla as select ot_id from ot_fallas group by ot_id having count(*) = 1 limit 1;
update ordenes_trabajo set falla = 'Corregida por taller' where id = (select ot_id from una_falla);
select pruebas.ok((select count(*) = 1 and min(f.falla) = 'Corregida por taller' from ot_fallas f where f.ot_id = (select ot_id from una_falla))
              and not exists (select 1 from ordenes_trabajo o where o.falla is not null and not exists (select 1 from ot_fallas f where f.ot_id = o.id)),
  'FAL-10 Las OT de siempre tienen su falla en la lista y se corrige con la OT');

set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select set_config('pruebas.rep2', reporte_taller_avanzado(current_date - 30, current_date)::text, false);
select pruebas.ok(
  (select sum((s ->> 'fallas')::int) from jsonb_array_elements(current_setting('pruebas.rep2')::jsonb -> 'sistemas') s)
    = (current_setting('pruebas.rep2')::jsonb -> 'kpis' ->> 'fallas')::int + 2
  and current_setting('pruebas.rep2')::jsonb -> 'sistemas' @> '[{"sistema":"Motor"},{"sistema":"Frenos y aire"},{"sistema":"Sin clasificar"}]',
  'FAL-11 Fallas por sistema cuenta cada falla (la OT de LIN-5 con 3 fallas suma en 3 sistemas)');
select pruebas.ok(
  (select sum((s ->> 'costo')::numeric) from jsonb_array_elements(current_setting('pruebas.rep2')::jsonb -> 'sistemas') s)
    between 0.01 and (current_setting('pruebas.rep2')::jsonb -> 'kpis' ->> 'costo_mant')::numeric,
  'FAL-12 El costo de la OT se reparte entre sus fallas sin pasar el total');
reset role;

-- =====================================================================
-- Fase 6: panel pulido y costo por unidad (2.19.0)
-- =====================================================================
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select (p -> 'cifras') ?& array['reportes_operador_hoy', 'fallas_sin_tarea', 'llantas_vencidas', 'ot_muchos_dias']
                          and (p -> 'cifras' ->> 'reportes_operador_hoy')::int >= 4
                          and jsonb_array_length(p -> 'reportes_operador') between 1 and 5
                          and not p ? 'costos'
                     from panel_taller() p),
  'PAN-1 El panel trae reportes de operadores, fallas sin tarea y llantas; taller no ve costos');
select pruebas.ok((select (panel_taller() -> 'cifras' ->> 'fallas_sin_tarea')::int >= 1),
  'PAN-2 Cuenta las fallas de OT abiertas que no son tarea');
select pruebas.falla('select costo_por_unidad(current_date - 30, current_date)', 'Solo el administrador',
  'PAN-3 Taller no ve el costo por unidad');
select pruebas.como('00000000-0000-0000-0000-0000000000a4');
select set_config('pruebas.costo', costo_por_unidad(current_date - 60, current_date)::text, false);
select pruebas.ok(
  (select (current_setting('pruebas.costo')::jsonb -> 'totales' ->> 'costo_total')::numeric
        = (current_setting('pruebas.costo')::jsonb -> 'totales' ->> 'costo_diesel')::numeric
        + (current_setting('pruebas.costo')::jsonb -> 'totales' ->> 'costo_mant')::numeric)
  and (current_setting('pruebas.costo')::jsonb -> 'totales' ->> 'costo_diesel')::numeric > 0
  and exists (select 1 from jsonb_array_elements(current_setting('pruebas.costo')::jsonb -> 'unidades') e
               where e ->> 'tipo' = 'caja')
  and jsonb_array_length(current_setting('pruebas.costo')::jsonb -> 'meses') >= 2,
  'PAN-4 La directora ve el costo por unidad: diésel + mantenimiento, tractos y cajas, por mes');
select pruebas.ok((select (e ->> 'costo_km')::numeric = round((e ->> 'costo_total')::numeric / (e ->> 'km')::numeric, 2)
                     from jsonb_array_elements(current_setting('pruebas.costo')::jsonb -> 'unidades') e
                    where (e ->> 'km')::numeric > 0 limit 1),
  'PAN-5 Costo por km = costo total entre km recorridos');
select pruebas.ok((select p ? 'costos' and (p -> 'costos' -> 'totales') ? 'costo_total' from panel_taller() p),
  'PAN-6 Admin y directora ven el costo del mes en el panel');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla('select costo_por_unidad(current_date - 30, current_date)', 'Solo el administrador',
  'PAN-7 El despachador no ve costos');
reset role;

-- ---------------------------------------------------------------------
-- Reportes de taller completos (2.20.0)
-- ---------------------------------------------------------------------
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
select pruebas.ok((select jsonb_array_length(r) >= 1
                          and bool_and(o ? 'fallas' and o ? 'mecanicos' and o ? 'refacciones' and o ? 'minutos' and o ? 'dias'
                                       and (o ->> 'dias')::numeric >= 0)
                     from (select reporte_taller_ordenes(current_date - 60, current_date) r) z,
                          jsonb_array_elements(z.r) o group by z.r),
  'RTC-1 Reporte por OT: fallas, mecánicos, refacciones, horas y días');
select pruebas.ok((select count(*) = 0 from jsonb_array_elements(reporte_taller_ordenes(current_date - 60, current_date)) o
                    where o ->> 'estado' in ('cancelada', 'rechazada')),
  'RTC-2 Sin OT canceladas ni rechazadas');
select pruebas.ok((select bool_and((u ->> 'correctivas')::int + (u ->> 'preventivas')::int = (u ->> 'ots')::int
                                   and (u ->> 'dias_en_taller')::numeric >= 0
                                   and abs((u ->> 'refacciones')::numeric + (u ->> 'externo_otros')::numeric - (u ->> 'gasto')::numeric) < 0.01
                                       or (u ->> 'refacciones')::numeric > (u ->> 'gasto')::numeric)
                     from jsonb_array_elements(reporte_taller_unidades(current_date - 60, current_date)) u),
  'RTC-3 Por unidad: correctivas + preventivas = OT; refacciones + externo = gasto');
select pruebas.ok((select (select count(*) from jsonb_array_elements(reporte_taller_ordenes(current_date - 60, current_date)))
                        = (select sum((u ->> 'ots')::int) from jsonb_array_elements(reporte_taller_unidades(current_date - 60, current_date)) u)),
  'RTC-4 Las OT del reporte por OT cuadran con las de por unidad');
select pruebas.ok((select bool_and(m ? 'ots_atendidas' and m ? 'eficiencia' and m ? 'tareas_pendientes')
                     from jsonb_array_elements(reporte_taller_mecanicos(current_date - 60, current_date)) m),
  'RTC-5 Mecánicos: OT atendidas, eficiencia y tareas pendientes');
select pruebas.como('00000000-0000-0000-0000-00000000000d');
select pruebas.falla('select reporte_taller_ordenes(current_date - 1, current_date)', 'permiso',
  'RTC-6 El despachador no ve el reporte por OT');
reset role;

-- ---------------------------------------------------------------------
-- Reporte de inventario completo (2.21.0)
-- ---------------------------------------------------------------------
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000a2');
create temp table _ri as select reporte_inventario(current_date - 60, current_date) r;
select pruebas.ok((select jsonb_array_length(r -> 'existencias') = (select count(*) from refacciones where activo) from _ri),
  'RIC-1 Existencias: todas las refacciones activas');
select pruebas.ok((select abs(sum((e ->> 'valor')::numeric) - (r ->> 'valor_almacen')::numeric) < 0.05
                     from _ri, jsonb_array_elements(r -> 'existencias') e group by r),
  'RIC-2 La suma del valor de existencias cuadra con el valor del almacén');
select pruebas.ok((select jsonb_array_length(r -> 'movimientos') = (select count(*) from inventario_movimientos
                     where creado_en >= (current_date - 60)::timestamp at time zone 'America/Matamoros') from _ri),
  'RIC-3 Movimientos: todos los del periodo');
select pruebas.ok((select abs(coalesce(sum((c ->> 'importe')::numeric), 0) - (r ->> 'entradas')::numeric) < 0.05
                     from _ri, jsonb_array_elements(r -> 'compras_lista') c group by r),
  'RIC-4 Compras por folio cuadran con el total de compras');
select pruebas.ok((select abs(coalesce(sum((o ->> 'importe')::numeric), 0) - (r ->> 'salidas_ot')::numeric) < 0.05
                     from _ri, jsonb_array_elements(r -> 'por_ot') o group by r),
  'RIC-5 Consumo por OT cuadra con el consumo cargado a OT');
select pruebas.ok((select bool_and(u ? 'principales' and u ? 'renglones') from _ri, jsonb_array_elements(r -> 'por_unidad') u),
  'RIC-6 Por unidad trae renglones y refacciones principales');
drop table _ri;
reset role;

-- ---------------------------------------------------------------------
-- Operaciones Fase 1: tablero de cruces
-- ---------------------------------------------------------------------
reset role;
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000b1', 'opsus@prueba', '{"nombre":"Despacho Americano"}'),
  ('00000000-0000-0000-0000-0000000000b2', 'opsmx@prueba', '{"nombre":"Despacho Nacional"}'),
  ('00000000-0000-0000-0000-0000000000b3', 'opssup@prueba', '{"nombre":"Supervisor Ops"}'),
  ('00000000-0000-0000-0000-0000000000b4', 'opsfac@prueba', '{"nombre":"Facturación"}');
update perfiles set activo = true, rol = 'despachador' where id in ('00000000-0000-0000-0000-0000000000b1',
  '00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000b3');
update perfiles set activo = true, rol = 'consulta' where id = '00000000-0000-0000-0000-0000000000b4';
update perfiles set modulos = '{ops_americano}' where id = '00000000-0000-0000-0000-0000000000b1';
update perfiles set modulos = '{ops_nacional}' where id = '00000000-0000-0000-0000-0000000000b2';
update perfiles set modulos = '{ops_supervisor}' where id = '00000000-0000-0000-0000-0000000000b3';
update perfiles set modulos = '{ops_consulta}' where id = '00000000-0000-0000-0000-0000000000b4';
insert into unidades (tipo, numero, propia, empresa_id, servicio) values
  ('tractocamion', 'OPS-T1', true, (select id from empresas where nombre = 'MILLENNIAL'), 'b1_transfer'),
  ('tractocamion', 'OPS-T2', true, (select id from empresas where nombre = 'MILLENNIAL'), 'b1_transfer'),
  ('tractocamion', 'OPS-T3', true, (select id from empresas where nombre = 'STX'), 'b1_transfer');
insert into operadores (nombre, propio, tipo_operador, empresa_id, licencia_vence, examen_medico_vence, visa_vence, fast_vence, gafete_anam_vence) values
  ('Ops Cruce Uno', true, 'transfer', (select id from empresas where nombre = 'MILLENNIAL'), current_date + 300, current_date + 300, current_date + 300, current_date + 300, current_date + 300),
  ('Ops Cruce Dos', true, 'b1', (select id from empresas where nombre = 'MILLENNIAL'), current_date + 300, current_date + 300, current_date + 300, current_date + 300, current_date + 300),
  ('Ops Visa Vencida', true, 'transfer', (select id from empresas where nombre = 'MILLENNIAL'), current_date + 300, current_date + 300, current_date - 1, current_date + 300, current_date + 300);
update operadores set opera_stx = true where nombre like 'Ops %';
-- Tractos de prueba con placas y documentos completos (3.7.0: faltantes bloquean)
update unidades set placas = coalesce(placas, 'PL-' || numero) where numero like 'OPS-%';
insert into unidad_documentos (unidad_id, tipo, vence, creado_por)
select u.id, t, current_date + 300, '00000000-0000-0000-0000-00000000000a'
  from unidades u cross join unnest(_documentos_requeridos('b1_transfer')) t
 where u.numero like 'OPS-%' and u.tipo = 'tractocamion'
on conflict do nothing;
-- OPS-T3 con una OT abierta
insert into ordenes_trabajo (folio, unidad_id, tipo, estado, falla)
select (select max(folio) + 1 from ordenes_trabajo), id, 'correctiva', 'diagnostico', 'Prueba ops' from unidades where numero = 'OPS-T3';

set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b2');
select pruebas.falla($q$ select ops_guardar_movimiento('{"tipo":"cruce_transfer","caja":"OPS-C1"}') $q$,
  'permiso', 'OPS-1 El despachador nacional no opera cruces');
select pruebas.como('00000000-0000-0000-0000-0000000000b4');
select pruebas.ok(jsonb_typeof(ops_tablero(current_date, current_date)) = 'array', 'OPS-2 Facturación consulta el tablero');
select pruebas.falla($q$ select ops_guardar_lugar('{"nombre":"X"}') $q$, 'permiso', 'OPS-3 Facturación no edita catálogos');
select pruebas.como('00000000-0000-0000-0000-0000000000a5');
select pruebas.falla($q$ select ops_tablero(current_date, current_date) $q$, 'permiso', 'OPS-4 Un mecánico no ve operaciones');

select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select ops_guardar_lugar('{"nombre":" protrans ","tipo":"bodega","lado":"us","ciudad":"Laredo, TX"}');
select pruebas.ok((select lado = 'us' from ops_lugares where nombre = 'PROTRANS'), 'OPS-5 Alta de lugar en mayúsculas');
select pruebas.falla($q$ select ops_guardar_lugar('{"nombre":"Protrans"}') $q$, 'Ya existe', 'OPS-6 No duplica lugares');

create temp table _m (k text primary key, id uuid);
grant all on _m to authenticated;
insert into _m select 'a', (ops_guardar_movimiento(jsonb_build_object('tipo', 'cruce_transfer', 'sentido', 'expo', 'caja', 'OPS-C1',
  'linea_id', (select id from empresas where nombre = 'MILLENNIAL'), 'cliente', 'Cliente Prueba', 'guia', 'REF-1',
  'origen', 'STX', 'destino', 'PROTRANS', 'avc_tipo', 'normal', 'avc_fecha', current_date)) ->> 'id')::uuid;
select pruebas.ok((select estado_op = 'pendiente' and estado_docs = 'layout_pending' and avc_vence = current_date + 3
                     and caja_id is not null from ops_movimientos where id = (select id from _m where k = 'a')),
  'OPS-7 Cruce sin asignar: pendiente, LAYOUT PENDING y AVC normal a 3 días');
select pruebas.ok(_ops_avc_vence('remesa', '2026-12-30') = '2027-01-03' and _ops_avc_vence('remesa', '2027-01-03') = '2027-01-03',
  'OPS-8 AVC remesa vence el domingo de esa semana');
select pruebas.falla($q$ select ops_guardar_movimiento('{"tipo":"cruce_transfer","caja":"OPS-STX"}') $q$, 'servicio a cliente o el supervisor',
  'OPS-9 El despachador no crea servicios de STX (los crea servicio a cliente o el supervisor)');
select pruebas.falla(format('select ops_cambiar_estado(%L, ''docs'', ''paper_pending'')', (select id from _m where k = 'a')),
  'completa el tracto, el operador', 'OPS-10 No sale de LAYOUT PENDING sin tracto ni operador');

-- Disponibilidad conectada
select pruebas.ok((select (d ->> 'puede')::boolean = false and d::text like '%OT%'
                     from ops_disponibilidad(jsonb_build_object('unidad_id', (select id from unidades where numero = 'OPS-T3'))) d),
  'OPS-12 Tracto con OT abierta no se puede asignar');
select pruebas.ok((select (d ->> 'puede')::boolean = false and d::text like '%Visa vencido%'
                     from ops_disponibilidad(jsonb_build_object('operador_id', (select id from operadores where nombre = 'Ops Visa Vencida'))) d),
  'OPS-13 Operador con visa vencida no se puede asignar');
select ops_guardar_jornada((select id from operadores where nombre = 'Ops Cruce Dos'), current_date, 'vacaciones');
select pruebas.ok((select (d ->> 'puede')::boolean = false and d::text like '%vacaciones%'
                     from ops_disponibilidad(jsonb_build_object('operador_id', (select id from operadores where nombre = 'Ops Cruce Dos'))) d),
  'OPS-14 Operador de vacaciones no se puede asignar');
select pruebas.ok((select (d -> 'bloqueos') ? (select 'Caja C-200 RETENIDA en caseta' ) or d::text like '%RETENIDA%'
                     from ops_disponibilidad(jsonb_build_object('caja_id', (select unidad_id from estado_actual where situacion = 'retenida' limit 1))) d)
                  or not exists (select 1 from estado_actual where situacion = 'retenida'),
  'OPS-15 Caja retenida en caseta no se puede asignar');
select pruebas.falla(format('select ops_guardar_movimiento(%L)', jsonb_build_object('id', (select id from _m where k = 'a'),
  'tipo', 'cruce_transfer', 'caja', 'OPS-C1', 'unidad_id', (select id from unidades where numero = 'OPS-T3'),
  'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno'))), 'Pide autorización',
  'OPS-16 El despachador no puede forzar una asignación bloqueada');
select pruebas.como('00000000-0000-0000-0000-0000000000b3');
select pruebas.ok((ops_guardar_movimiento(jsonb_build_object('cliente', 'Cliente Prueba', 'tipo', 'trompo', 'unidad_id', (select id from unidades where numero = 'OPS-T3'),
  'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno'), 'forzar_motivo', 'Autorizó supervisor Millennial por teléfono'))
  ->> 'estado_op') = 'asignado', 'OPS-17 El supervisor fuerza con motivo y queda registrado');
select pruebas.ok((select forzado_motivo is not null and carga = 'trompo' and caja_id is null and estado_docs is null
                     from ops_movimientos where tipo = 'trompo' order by creado_en desc limit 1),
  'OPS-18 Trompo: sin caja ni estatus de documentos');

-- Asignar y avanzar
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select ops_guardar_movimiento(jsonb_build_object('id', (select id from _m where k = 'a'), 'tipo', 'cruce_transfer', 'sentido', 'expo',
  'caja', 'OPS-C1', 'linea_id', (select id from empresas where nombre = 'MILLENNIAL'), 'cliente', 'Cliente Prueba', 'guia', 'REF-1',
  'origen', 'STX', 'destino', 'PROTRANS', 'avc_tipo', 'normal', 'avc_fecha', current_date,
  'unidad_id', (select id from unidades where numero = 'OPS-T1'), 'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno')));
select pruebas.ok((select estado_op = 'asignado' and despachador_id = '00000000-0000-0000-0000-0000000000b1'
                     from ops_movimientos where id = (select id from _m where k = 'a'))
              and exists (select 1 from ops_historial where mov_id = (select id from _m where k = 'a') and campo = 'asignacion'),
  'OPS-19 Al asignar tracto y operador queda asignado con despachador e historial');
select pruebas.ok((select estado = 'trabajando' from ops_jornadas where operador_id = (select id from operadores where nombre = 'Ops Cruce Uno')
                     and fecha = current_date), 'OPS-20 El operador asignado queda trabajando ese día (asistencia)');
select ops_cambiar_estado((select id from _m where k = 'a'), 'docs', 'paper_pending');
select ops_cambiar_estado((select id from _m where k = 'a'), 'docs', 'docs_in_process');
select pruebas.ok((select count(*) = 2 from ops_historial where mov_id = (select id from _m where k = 'a') and campo = 'docs'),
  'OPS-11 Con caja, tracto y operador avanza; cada cambio queda en el historial con su hora');
select ops_cambiar_estado((select id from _m where k = 'a'), 'docs', 'ready');
select ops_cambiar_estado((select id from _m where k = 'a'), 'op', 'en_camino');
select ops_cambiar_estado((select id from _m where k = 'a'), 'docs', 'crossing');
select pruebas.ok((select estado_op = 'cruzando' and hora_salida is not null and hora_aduana_mx is not null
                     from ops_movimientos where id = (select id from _m where k = 'a')),
  'OPS-21 CROSSING pone el movimiento cruzando con sus horas');
select ops_cambiar_estado((select id from _m where k = 'a'), 'op', 'entregado');
select pruebas.ok((select estado_docs = 'closed' and hora_llegada is not null from ops_movimientos where id = (select id from _m where k = 'a')),
  'OPS-22 Entregado cierra los documentos (CLOSED)');
select pruebas.falla(format('select ops_cancelar(%L, ''x'')', (select id from _m where k = 'a')), 'terminado',
  'OPS-23 No se cancela un movimiento terminado');

-- B1 en team
select pruebas.ok((ops_disponibilidad(jsonb_build_object('tipo', 'cruce_b1', 'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno'))))::text
                  like '%team%', 'OPS-24 Cruce B1 con un operador avisa que va en team');
select pruebas.falla(format('select ops_guardar_movimiento(%L)', jsonb_build_object('tipo', 'cruce_b1', 'caja', 'OPS-C2',
  'linea_id', (select id from empresas where nombre = 'MILLENNIAL'), 'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno'), 'operador2_id', (select id from operadores where nombre = 'Ops Cruce Uno'))),
  'mismo', 'OPS-25 El team no puede repetir operador');

-- Caseta marca la salida sola
insert into _m select 'b', (ops_guardar_movimiento(jsonb_build_object('cliente', 'Cliente Prueba', 'tipo', 'trompo', 'origen', 'STX', 'destino', 'STX',
  'unidad_id', (select id from unidades where numero = 'OPS-T2'), 'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno'))) ->> 'id')::uuid;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object('empresa_id', (select id from empresas where nombre = 'MILLENNIAL'),
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo', 'tractocamion_numero', 'OPS-T2',
  'fecha_local', now() - interval '1 hour', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))));
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object('empresa_id', (select id from empresas where nombre = 'MILLENNIAL'),
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'trompo', 'tractocamion_numero', 'OPS-T2',
  'fecha_local', now(), 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))))->>'estado') = 'confirmado',
  'OPS-26 Caseta registra la salida del tracto asignado');
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.ok((select estado_op = 'en_camino' and hora_salida is not null from ops_movimientos where id = (select id from _m where k = 'b'))
              and exists (select 1 from ops_historial where mov_id = (select id from _m where k = 'b') and nota like '%caseta%'),
  'OPS-27 La salida en caseta pone el movimiento en camino con la hora');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object('empresa_id', (select id from empresas where nombre = 'MILLENNIAL'),
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo', 'tractocamion_numero', 'OPS-T2',
  'fecha_local', now() + interval '1 minute', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))));
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.ok((select estado_op = 'entregado' from ops_movimientos where id = (select id from _m where k = 'b')),
  'OPS-28 La entrada en caseta entrega el movimiento con destino STX');

select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.ok((select jsonb_array_length(t) >= 3 and bool_and(x ? 'avc_estado' and x ? 'docs_desde') from ops_tablero(current_date, current_date, 'americano') t,
                     jsonb_array_elements(t) x group by t), 'OPS-29 Tablero del día con AVC y hora del último estatus');
select pruebas.ok((select jsonb_array_length(m -> 'historial') >= 5 from ops_movimiento((select id from _m where k = 'a')) m),
  'OPS-30 Detalle del movimiento con su historial');
select pruebas.ok((select (r -> 'areas') = '["americano"]'::jsonb and jsonb_array_length(r -> 'operadores') >= 3
                     and not exists (select 1 from jsonb_array_elements(r -> 'operadores') o where o ->> 'tipo' in ('nacional', 'permisionario'))
                     from ops_recursos(current_date, 'americano') r), 'OPS-31 Recursos del área: solo operadores que cruzan');
drop table _m;
reset role;

select pruebas.como('00000000-0000-0000-0000-0000000000b4');
create temp table _rop as select ops_reporte(current_date - 1, current_date + 1) r;
select pruebas.ok((select jsonb_array_length(r -> 'dias') = 3 and jsonb_array_length(r -> 'movimientos') = (select count(*) from ops_movimientos)
                     from _rop), 'OPS-32 Reporte: días y todos los movimientos del periodo (facturación lo consulta)');
select pruebas.ok((select (b ->> 'trompos')::int >= 1 and (b ->> 'salidas_caseta')::int >= 1 and jsonb_array_length(b -> 'detalle') >= 1
                     from _rop, jsonb_array_elements(r -> 'bitacora') b where b ->> 'unidad' = 'OPS-T2'),
  'OPS-33 Bitácora por tracto con movimientos y salidas de caseta');
select pruebas.ok((select (o ->> 'movimientos')::int >= 3 and o -> 'asistencia' ->> current_date::text = 'trabajando'
                     from _rop, jsonb_array_elements(r -> 'operadores') o where o ->> 'operador' = 'Ops Cruce Uno'),
  'OPS-34 Control por operador con asistencia del día');
select pruebas.ok((select o -> 'asistencia' ->> current_date::text = 'vacaciones'
                     from _rop, jsonb_array_elements(r -> 'operadores') o where o ->> 'operador' = 'Ops Cruce Dos'),
  'OPS-35 La asistencia toma la jornada marcada (vacaciones)');
select pruebas.ok((select (c ->> 'horas_docs') is not null from _rop, jsonb_array_elements(r -> 'tiempos' -> 'por_cliente') c
                    where c ->> 'nombre' = 'Cliente Prueba'), 'OPS-36 Tiempo de documentos por cliente');
drop table _rop;
select pruebas.falla($q$ select ops_reporte(current_date - 200, current_date) $q$, '3 meses', 'OPS-37 Periodo máximo de 3 meses');
reset role;

-- Servicio a cliente (solo STX, sin asignar ni mover estatus)
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000b5', 'opssc@prueba', '{"nombre":"Servicio a Cliente"}');
update perfiles set activo = true, rol = 'consulta' where id = '00000000-0000-0000-0000-0000000000b5';
update perfiles set modulos = '{ops_servicio}' where id = '00000000-0000-0000-0000-0000000000b5';
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
create temp table _sc (id uuid);
grant all on _sc to authenticated;
insert into _sc select (ops_guardar_movimiento(jsonb_build_object('tipo', 'cruce_transfer', 'sentido', 'impo', 'caja', 'SC-1',
  'linea_id', (select id from empresas where nombre = 'STX'), 'cliente', 'Cliente SC', 'destino', 'PROTRANS',
  'estado_docs', 'ready', 'autorizo', 'Yo')) ->> 'id')::uuid;
select pruebas.ok((select estado_op = 'pendiente' and estado_docs = 'layout_pending' and autorizo is null and despachador_id is null
                     from ops_movimientos where id = (select id from _sc)),
  'OPS-38 Servicio a cliente da de alta la solicitud sin asignar y sin tocar estatus');
select pruebas.falla(format('select ops_guardar_movimiento(%L)', jsonb_build_object('tipo', 'cruce_transfer', 'caja', 'SC-2',
  'linea_id', (select id from empresas where nombre = 'MILLENNIAL'))), 'solo da de alta movimientos de STX',
  'OPS-39 Servicio a cliente no da de alta movimientos de Millennial');
select pruebas.falla(format('select ops_guardar_movimiento(%L)', jsonb_build_object('tipo', 'cruce_b1', 'caja', 'SC-2',
  'linea_id', (select id from empresas where nombre = 'STX'))), 'transfer, colocaciones',
  'OPS-40 Servicio a cliente no da de alta B1');
insert into _sc select (ops_guardar_movimiento(jsonb_build_object('cliente', 'Cliente Prueba', 'tipo', 'cruce_transfer', 'caja', 'SC-3',
  'linea_id', (select id from empresas where nombre = 'STX'), 'unidad_id', (select id from unidades where numero = 'OPS-T1'),
  'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno'))) ->> 'id')::uuid;
select pruebas.ok((select unidad_id is null and operador_id is null and estado_op = 'pendiente' from ops_movimientos
                    where caja_id = (select id from unidades where numero = 'SC-3')),
  'OPS-41 Servicio a cliente no asigna tracto ni operador (lo hace despacho)');
select ops_cancelar((select id from ops_movimientos where caja_id = (select id from unidades where numero = 'SC-3')), 'prueba');
delete from _sc where id = (select id from ops_movimientos where caja_id = (select id from unidades where numero = 'SC-3'));
select pruebas.falla(format('select ops_guardar_movimiento(%L)', jsonb_build_object('tipo', 'trompo',
  'linea_id', (select id from empresas where nombre = 'STX'))), 'trompos los crea despacho',
  'OPS-41a Servicio a cliente no captura trompos');
insert into _sc select (ops_guardar_movimiento(jsonb_build_object('tipo', 'cruce_transfer',
  'linea_id', (select id from empresas where nombre = 'STX'), 'cliente', 'Cliente SC', 'destino', 'PROTRANS')) ->> 'id')::uuid;
select pruebas.ok((select caja_id is null and estado_docs = 'layout_pending' from ops_movimientos where id = (select id from _sc offset 1)),
  'OPS-41b Servicio a cliente guarda sin caja (despacho la completa)');
select ops_cancelar((select id from _sc offset 1), 'prueba');
delete from _sc where id = (select id from _sc offset 1);
select pruebas.falla(format('select ops_cambiar_estado(%L, ''docs'', ''layout_email'')', (select id from _sc)), 'permiso',
  'OPS-42 Servicio a cliente no mueve estatus de documentos');
select ops_guardar_movimiento(jsonb_build_object('id', (select id from _sc), 'tipo', 'cruce_transfer', 'sentido', 'impo', 'caja', 'SC-1',
  'guia', 'REF-SC', 'linea_id', (select id from empresas where nombre = 'STX'), 'cliente', 'Cliente SC', 'destino', 'PROTRANS'));
select pruebas.ok((select guia = 'REF-SC' from ops_movimientos where id = (select id from _sc)),
  'OPS-43 Servicio a cliente corrige su solicitud mientras está por asignar');
select pruebas.ok((select (r ->> 'servicio')::boolean and r ->> 'linea_stx' is not null from ops_recursos(current_date, 'americano') r),
  'OPS-44 La app sabe que es servicio a cliente y cuál es la línea STX');
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select ops_guardar_movimiento(jsonb_build_object('id', (select id from _sc), 'tipo', 'cruce_transfer', 'sentido', 'impo', 'caja', 'SC-1',
  'guia', 'REF-SC', 'linea_id', (select id from empresas where nombre = 'STX'), 'cliente', 'Cliente SC', 'destino', 'PROTRANS',
  'unidad_id', (select id from unidades where numero = 'OPS-T1'), 'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno')));
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
select pruebas.falla(format('select ops_guardar_movimiento(%L)', jsonb_build_object('id', (select id from _sc), 'tipo', 'cruce_transfer',
  'caja', 'SC-9', 'linea_id', (select id from empresas where nombre = 'STX'))), 'Ya está asignado',
  'OPS-45 Ya asignado, servicio a cliente ya no lo cambia');
select pruebas.falla(format('select ops_cancelar(%L, ''x'')', (select id from _sc)), 'permiso',
  'OPS-46 Ya asignado, servicio a cliente no lo cancela');
drop table _sc;
reset role;

-- Fase 2: órdenes de servicio, transfer externo, viaje nacional, seguimiento, ofertas y entrega de turno
insert into unidades (tipo, numero, propia, empresa_id, servicio) values
  ('tractocamion', 'OPS-N1', true, (select id from empresas where nombre = 'STX'), 'nacional'),
  ('tractocamion', 'OPS-P1', false, null, 'nacional');
insert into operadores (nombre, propio, tipo_operador, empresa_id, licencia_vence, examen_medico_vence) values
  ('Ops Nacional Uno', true, 'nacional', (select id from empresas where nombre = 'STX'), current_date + 300, current_date + 300),
  ('Ops Permisionario', false, 'permisionario', null, current_date + 300, current_date + 300);
update operadores set opera_stx = true where nombre like 'Ops %';
-- Tractos de prueba con placas y documentos completos (3.7.0: faltantes bloquean)
update unidades set placas = coalesce(placas, 'PL-' || numero) where numero like 'OPS-%';
insert into unidad_documentos (unidad_id, tipo, vence, creado_por)
select u.id, t, current_date + 300, '00000000-0000-0000-0000-00000000000a'
  from unidades u cross join unnest(_documentos_requeridos('b1_transfer')) t
 where u.numero like 'OPS-%' and u.tipo = 'tractocamion'
on conflict do nothing;
insert into asignaciones_operador (unidad_id, operador_id, asignado_por)
select (select id from unidades where numero = 'OPS-P1'), id, '00000000-0000-0000-0000-00000000000a' from operadores where nombre = 'Ops Permisionario';
create temp table _os (k text, id uuid);
grant all on _os to authenticated;
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
insert into _os select 'o', (ops_guardar_orden(jsonb_build_object('cliente', 'Cliente Sur', 'ref_cliente', 'PO-77', 'caja', 'OS-C1',
  'caja_de', 'millennial', 'sentido', 'impo', 'destino', 'BODEGA CELAYA', 'ruta', 'Impo al sur', 'tramos', jsonb_build_array(
    jsonb_build_object('tipo', 'recepcion_externo', 'linea_id', (select id from empresas where nombre = 'MILLENNIAL'), 'destino', 'STX'),
    jsonb_build_object('tipo', 'viaje_nacional', 'origen', 'STX', 'destino', 'BODEGA CELAYA',
                       'paradas', jsonb_build_array(jsonb_build_object('lugar', 'BODEGA QRO'), jsonb_build_object('lugar', 'BODEGA CELAYA'))))))
  ->> 'id')::uuid;
select pruebas.ok((select o ->> 'folio' like 'OS-%' and jsonb_array_length(o -> 'tramos') = 2
                          and o -> 'tramos' -> 0 ->> 'area' = 'nacional' and o -> 'tramos' -> 1 ->> 'tipo' = 'viaje_nacional'
                          and (o -> 'tramos' -> 1 ->> 'espera_tramo')::boolean and not (o -> 'tramos' -> 0 ->> 'espera_tramo')::boolean
                          and jsonb_array_length(o -> 'tramos' -> 1 -> 'paradas') = 2 and o ->> 'estado' = 'solicitada'
                     from ops_orden((select id from _os where k = 'o')) o),
  'OPS-47 Servicio a cliente captura la orden con sus tramos; el segundo espera al primero');
insert into _os select 'r', id from ops_movimientos where orden_id = (select id from _os where k = 'o') and orden_paso = 1;
insert into _os select 'v', id from ops_movimientos where orden_id = (select id from _os where k = 'o') and orden_paso = 2;
select pruebas.falla(format('select ops_guardar_orden(%L)', jsonb_build_object('cliente', '')), 'Falta el cliente',
  'OPS-48 La orden necesita cliente');
select pruebas.ok((select (d -> 'avisos') @> '["El tramo anterior de la orden no ha terminado"]'
                     from ops_disponibilidad(jsonb_build_object('id', (select id from _os where k = 'v'), 'tipo', 'viaje_nacional',
                                                                'area', 'nacional')) d),
  'OPS-49 Asignar un tramo antes de que termine el anterior avisa');
-- La caja llega con Millennial a caseta: la recepción se marca sola
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object('empresa_id', (select id from empresas where nombre = 'MILLENNIAL'),
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja', 'caja_numero', 'OS-C1', 'condicion_caja', 'vacia',
  'inspecciones', jsonb_build_array(pruebas.insp('caja'))));
select pruebas.como('00000000-0000-0000-0000-0000000000b2');
select pruebas.ok((select estado_op = 'entregado' from ops_movimientos where id = (select id from _os where k = 'r'))
              and (select estado = 'en_proceso' from ops_ordenes where id = (select id from _os where k = 'o'))
              and not (select (ops_movimiento((select id from _os where k = 'v')) ->> 'espera_tramo')::boolean),
  'OPS-50 La entrada de la caja en caseta marca la recepción del transfer externo y libera el viaje nacional');
select pruebas.falla(format('select ops_cambiar_estado(%L, ''op'', ''en_camino'')', (select id from _os where k = 'r')), 'transfer externo',
  'OPS-51 La recepción de un transfer externo no lleva estatus de camino');
-- Despacho nacional asigna el viaje (sin carta porte avisa)
select pruebas.ok((select (r -> 'avisos') @> '["Falta la carta porte"]' from ops_guardar_movimiento(
  (select to_jsonb(m) from ops_movimientos m where m.id = (select id from _os where k = 'v'))
  || jsonb_build_object('unidad_id', (select id from unidades where numero = 'OPS-N1'),
                        'operador_id', (select id from operadores where nombre = 'Ops Nacional Uno'))) r),
  'OPS-52 Despacho nacional asigna el viaje; sin carta porte avisa');
select ops_marcar((select id from _os where k = 'v'), '{"carta_porte_lista": true, "carta_porte_folio": "CP-1"}');
select ops_seguimiento((select id from _os where k = 'v'), 'comida');
select pruebas.falla(format('select ops_seguimiento(%L, ''imprevisto'')', (select id from _os where k = 'v')), 'Escribe qué pasó',
  'OPS-53 El imprevisto necesita nota');
select ops_seguimiento((select id from _os where k = 'v'), 'imprevisto', 'Ponchadura en Saltillo');
select ops_hito((select id from _os where k = 'v'), 'llega_parada', (select id from ops_paradas where mov_id = (select id from _os where k = 'v') and orden = 1));
select pruebas.ok((select f ->> 'estado_op' = 'en_camino' and (f -> 'carta_porte_lista')::boolean
                          and f -> 'ultimo_seguimiento' ->> 'tipo' = 'imprevisto' and f -> 'paradas' -> 0 ->> 'llegada' is not null
                     from ops_movimiento((select id from _os where k = 'v')) f),
  'OPS-54 Carta porte, seguimiento con un toque y llegada a la parada (la unidad queda en camino)');
select ops_hito((select id from _os where k = 'v'), 'descargado');
select pruebas.ok((select estado_op = 'entregado' and hora_descarga is not null from ops_movimientos where id = (select id from _os where k = 'v'))
              and (select estado = 'terminada' from ops_ordenes where id = (select id from _os where k = 'o')),
  'OPS-55 Descargado entrega el viaje y termina la orden');
select pruebas.ok((select bool_or(u ->> 'numero' = 'OPS-N1' and u ->> 'libre_en' = 'BODEGA CELAYA')
                          and bool_or(u ->> 'numero' = 'OPS-P1' and (u -> 'permisionario')::boolean)
                     from ops_recursos(current_date, 'nacional') r, jsonb_array_elements(r -> 'unidades') u),
  'OPS-56 Unidades libres por ciudad y tractos de permisionarios en nacional');
-- Viaje corto redondo: el regreso es su propio tramo (lo crea el supervisor)
select pruebas.como('00000000-0000-0000-0000-0000000000b3');
insert into _os select 'c', (ops_guardar_movimiento(jsonb_build_object('cliente', 'Cliente Prueba', 'tipo', 'viaje_nacional', 'caja', 'OS-C2', 'corto', true,
  'redondo', true, 'origen', 'STX', 'destino', 'BODEGA MTY', 'linea_id', (select id from empresas where nombre = 'STX'))) ->> 'id')::uuid;
select pruebas.ok((select count(*) = 1 from ops_movimientos where regreso_de = (select id from _os where k = 'c') and corto
                     and destino_id = (select id from ops_lugares where nombre = 'STX')),
  'OPS-57 Viaje corto redondo: el regreso queda como su propio tramo');
select pruebas.como('00000000-0000-0000-0000-0000000000b2');
-- Oferta a permisionario fuera de ruta
insert into _os select 'f', ops_ofrecer((select id from _os where k = 'c'), (select id from operadores where nombre = 'Ops Permisionario'));
select pruebas.falla(format('select ops_ofrecer(%L, %L)', (select id from _os where k = 'c'), (select id from operadores where nombre = 'Ops Nacional Uno')),
  'esperando respuesta', 'OPS-58 Una oferta a la vez');
select pruebas.falla(format('select ops_responder_oferta(%L, false)', (select id from _os where k = 'f')), 'por qué',
  'OPS-59 El rechazo necesita motivo');
select ops_responder_oferta((select id from _os where k = 'f'), false, 'No va a Monterrey');
insert into _os select 'f2', ops_ofrecer((select id from _os where k = 'c'), (select id from operadores where nombre = 'Ops Permisionario'));
select ops_responder_oferta((select id from _os where k = 'f2'), true);
select pruebas.ok((select estado_op = 'asignado' and unidad_id = (select id from unidades where numero = 'OPS-P1')
                     from ops_movimientos where id = (select id from _os where k = 'c'))
              and (select count(*) = 2 from ops_ofertas where mov_id = (select id from _os where k = 'c')),
  'OPS-60 Si el permisionario acepta se asigna con su tracto; queda el registro del rechazo');
-- Entrega de turno
select pruebas.ok((select jsonb_array_length(r -> 'en_ruta') >= 1 and r -> 'imprevistos' -> 0 ->> 'nota' = 'Ponchadura en Saltillo'
                          and r -> 'recibe' @> jsonb_build_array(jsonb_build_object('id', '00000000-0000-0000-0000-0000000000b3'))
                     from ops_resumen_turno('nacional') r), 'OPS-61 Resumen del turno nacional');
insert into _os select 't', ops_entregar_turno('nacional', '00000000-0000-0000-0000-0000000000b3', 'Pendiente OS-C2');
select pruebas.falla($q$ select ops_resumen_turno('americano') $q$, 'permiso', 'OPS-62 Nacional no ve el turno internacional');
select pruebas.como('00000000-0000-0000-0000-0000000000b3');
select pruebas.ok((select r -> 'pendiente_recibir' ->> 'notas' = 'Pendiente OS-C2' from ops_resumen_turno('nacional') r),
  'OPS-63 Quien recibe ve la entrega pendiente');
select ops_recibir_turno((select id from _os where k = 't'));
select pruebas.ok((select recibido_en is not null from ops_entregas_turno where id = (select id from _os where k = 't')),
  'OPS-64 Recibe el turno');
-- Cancelar la orden cancela los tramos que no han salido
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
insert into _os select 'o2', (ops_guardar_orden(jsonb_build_object('cliente', 'Cliente Norte', 'caja', 'OS-C3', 'caja_de', 'stx',
  'tramos', jsonb_build_array(jsonb_build_object('tipo', 'viaje_nacional', 'destino', 'STX'),
                              jsonb_build_object('tipo', 'cruce_transfer', 'sentido', 'expo', 'destino', 'LAREDO')))) ->> 'id')::uuid;
select ops_estado_orden((select id from _os where k = 'o2'), 'cancelada', 'El cliente canceló');
select pruebas.ok((select bool_and(estado_op = 'cancelado') from ops_movimientos where orden_id = (select id from _os where k = 'o2'))
              and (select estado = 'cancelada' from ops_ordenes where id = (select id from _os where k = 'o2')),
  'OPS-65 Servicio a cliente cancela la orden y sus tramos');
select pruebas.ok((select jsonb_array_length(ops_ordenes(current_date, current_date)) >= 2), 'OPS-66 Lista de órdenes');
reset role;
drop table _os;

-- 3.3.0: tractos y operadores por área, alias, servicio completo con regreso
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b2');
select pruebas.ok((select bool_and(u ->> 'numero' not in ('OPS-T1', 'OPS-T2', 'OPS-T3')) and bool_or(u ->> 'numero' = 'OPS-N1')
                     from ops_recursos(current_date, 'nacional') r, jsonb_array_elements(r -> 'unidades') u),
  'OPS-67 Nacional solo ve tractos nacionales');
select pruebas.ok((select (d -> 'bloqueos')::text like '%es de cruces%'
                     from ops_disponibilidad(jsonb_build_object('tipo', 'viaje_nacional', 'unidad_id',
                                             (select id from unidades where numero = 'OPS-T1'))) d),
  'OPS-68 Un tracto de cruces no se asigna a nacional');
select pruebas.ok((select (d -> 'bloqueos')::text like '%operador de cruces%'
                     from ops_disponibilidad(jsonb_build_object('tipo', 'viaje_nacional', 'operador_id',
                                             (select id from operadores where nombre = 'Ops Cruce Uno'))) d),
  'OPS-69 Un operador de cruces no se asigna a nacional');
select pruebas.ok((select jsonb_array_length(d -> 'bloqueos') = 0
                     from ops_disponibilidad(jsonb_build_object('tipo', 'colocacion', 'area', 'nacional',
                       'unidad_id', (select id from unidades where numero = 'OPS-N1'),
                       'operador_id', (select id from operadores where nombre = 'Ops Nacional Uno'))) d),
  'OPS-70 Nacional hace colocaciones con sus tractos (sin documentos de cruce)');
select ops_guardar_alias('operador', ' ops  nacional ', (select id from operadores where nombre = 'Ops Nacional Uno'));
select pruebas.ok((select r -> 'alias' @> jsonb_build_array(jsonb_build_object('tipo', 'operador', 'texto', 'OPS NACIONAL'))
                     from ops_recursos(current_date, 'nacional') r), 'OPS-71 La app recuerda cómo viene escrito el operador');
select ops_guardar_lugar('{"nombre": "Patio prueba", "tipo": "patio"}');
select pruebas.ok((select tipo = 'patio' from ops_lugares where nombre = 'PATIO PRUEBA'),
  'OPS-72 Lugar tipo patio (de donde se engancha la caja)');
-- Servicio completo nacional + regreso, asignado desde el mismo formulario (supervisor)
select pruebas.como('00000000-0000-0000-0000-0000000000b3');
create temp table _sc3 as select ops_guardar_orden(jsonb_build_object('caja', 'SC3-1', 'caja_de', 'stx', 'tramos', jsonb_build_array(
  jsonb_build_object('tipo', 'viaje_nacional', 'area', 'nacional', 'origen', 'STX', 'destino', 'BODEGA MTY',
                     'unidad_id', (select id from unidades where numero = 'OPS-N1'),
                     'operador_id', (select id from operadores where nombre = 'Ops Nacional Uno')),
  jsonb_build_object('tipo', 'viaje_nacional', 'area', 'nacional', 'origen', 'BODEGA MTY', 'destino', 'STX', 'carga', 'vacia',
                     'regreso_de_paso', 1)))) o;
select pruebas.ok((select (o ->> 'cliente') = 'Sin cliente' and o -> 'tramos' -> 0 ->> 'estado_op' = 'asignado'
                          and (o -> 'tramos' -> 0 ->> 'redondo')::boolean
                          and o -> 'tramos' -> 1 ->> 'regreso_de' = o -> 'tramos' -> 0 ->> 'id'
                          and o -> 'tramos' -> 1 ->> 'carga' = 'vacia'
                     from _sc3), 'OPS-73 Viaje con regreso armado y asignado desde el mismo formulario');
reset role;
drop table _sc3;

-- 3.4.0: lugares con estado y ciudad
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b2');
select ops_guardar_lugar('{"nombre": "Bodega Estado", "tipo": "bodega", "lado": "mx", "estado": "NUEVO LEÓN", "ciudad": "Apodaca", "direccion": "Calle 1"}');
select pruebas.ok((select l ->> 'estado' = 'NUEVO LEÓN' and l ->> 'ciudad' = 'Apodaca'
                     from ops_recursos(current_date, 'nacional') r, jsonb_array_elements(r -> 'lugares') l
                    where l ->> 'nombre' = 'BODEGA ESTADO'), 'OPS-74 El lugar guarda país, estado, ciudad y dirección');
reset role;

-- 3.5.0: servicio a cliente completo
update perfiles set activo = true, rol = 'consulta', modulos = '{ops_servicio}' where id = '00000000-0000-0000-0000-0000000000b5';
update perfiles set activo = true, rol = 'consulta', modulos = '{ops_consulta}' where id = '00000000-0000-0000-0000-0000000000b4';
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
create temp table _cli (id uuid, mov uuid);
grant all on _cli to authenticated;
insert into _cli (id) select ops_guardar_cliente(jsonb_build_object('nombre', 'Cliente Prueba Uno', 'rfc', 'cpu010101aaa',
  'contactos', jsonb_build_array(jsonb_build_object('nombre', 'Contacto Uno', 'whatsapp', '5550000001', 'correo', 'c1@ejemplo.test', 'recibe_estatus', true)),
  'correos', 'c1@ejemplo.test', 'instrucciones', 'Llamar antes de llegar'));
select pruebas.ok((select c ->> 'nombre' = 'CLIENTE PRUEBA UNO' and c ->> 'rfc' = 'CPU010101AAA' and jsonb_array_length(c -> 'contactos') = 1
                     from ops_cliente((select id from _cli)) c), 'OPS-75 Servicio a cliente da de alta un cliente con contactos');
select pruebas.falla(format('select ops_guardar_cliente(%L)', '{"nombre": "cliente prueba uno"}'), 'Ya existe el cliente',
  'OPS-76 No se duplica un cliente');
select pruebas.ok((select (r ->> 'nuevas')::int = 1 and (r ->> 'clientes_nuevos')::int = 1 and (r ->> 'omitidas')::int = 1
                          and (r ->> 'sin_lugar')::int = 1 and r -> 'errores' ->> 0 like '%país, estado o ciudad%'
                     from ops_importar_tarifas(jsonb_build_array(
                       jsonb_build_object('cliente', 'Cliente Prueba Uno', 'origen', 'Bodega A', 'pais_origen', 'México', 'estado_origen', 'NL',
                                          'ciudad_origen', 'Monterrey', 'destino', 'Laredo TX', 'pais_destino', 'EE.UU.', 'estado_destino', 'TX',
                                          'ciudad_destino', 'Laredo', 'flete', 400, 'cruce', 100),
                       jsonb_build_object('cliente', 'Cliente Prueba Dos', 'origen', 'Bodega B', 'destino', 'Laredo TX', 'flete', 1500.5, 'cruce', 100),
                       jsonb_build_object('cliente', '', 'origen', 'X', 'destino', 'Y'))) r),
  'OPS-77 Importa el Excel de tarifas y crea el cliente que falta; sin país, estado y ciudad no entra');
select pruebas.ok((select t.origen_lugar_id is not null and l.lado = 'us' and l.estado = 'TX' and l.ciudad = 'Laredo'
                     from ops_tarifas t join ops_lugares l on l.id = t.destino_lugar_id
                    where t.cliente_id = (select id from _cli) and t.origen = 'BODEGA A'),
  'OPS-77a La tarifa queda ligada al lugar con país, estado y ciudad');
select pruebas.ok((select (r ->> 'actualizadas')::int = 1 from ops_importar_tarifas(jsonb_build_array(
                     jsonb_build_object('cliente', 'CLIENTE PRUEBA UNO', 'origen', 'bodega a', 'destino', 'laredo tx', 'flete', 420, 'cruce', 110))) r),
  'OPS-78a Volver a importar cuenta como actualizada');
select pruebas.ok((select count(*) = 1 and min(flete) = 420 and min(cruce) = 110 from ops_tarifas
                    where cliente_id = (select id from _cli) and origen = 'BODEGA A'),
  'OPS-78 Volver a importar actualiza la tarifa (no la duplica)');
select ops_guardar_plantilla(jsonb_build_object('cliente_id', (select id from _cli), 'nombre', 'Expo Laredo',
  'datos', jsonb_build_object('tipo', 'viaje_nacional', 'area', 'nacional', 'origen', 'BODEGA A', 'destino', 'STX')));
select pruebas.ok((select jsonb_array_length(c -> 'lista_plantillas') = 1 and jsonb_array_length(c -> 'lista_tarifas') = 1
                     from ops_cliente((select id from _cli)) c), 'OPS-79 Plantillas y tarifas del cliente');
-- Servicio con precio, documentos y cierre
update _cli set mov = (ops_guardar_movimiento(jsonb_build_object('tipo', 'viaje_nacional', 'area', 'nacional', 'caja', 'CLI-1',
  'cliente', 'Cliente Prueba Uno', 'origen', 'BODEGA A', 'destino', 'STX', 'linea_id', (select id from empresas where nombre = 'STX'),
  'hora_cita', '10:00')) ->> 'id')::uuid;
select ops_precio((select mov from _cli), 420, 'USD');
select pruebas.falla(format('select ops_facturacion(%L, ''listo'')', (select mov from _cli)), 'no está entregado',
  'OPS-80 No se cierra para facturar si no está entregado');
reset role;
update ops_movimientos set estado_op = 'entregado', hora_llegada = (current_date + time '09:50') at time zone 'America/Matamoros'
 where id = (select mov from _cli);
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
select pruebas.falla(format('select ops_facturacion(%L, ''listo'')', (select mov from _cli)), 'Falta el POD', 'OPS-81 Sin POD no se cierra');
select ops_agregar_documento((select mov from _cli), 'pod', 'POD firmado', 'mov/' || (select mov from _cli) || '/pod.pdf');
select ops_facturacion((select mov from _cli), 'listo');
select pruebas.ok((select f ->> 'precio' = '420.00' and (f ->> 'listo_facturar')::boolean and (f ->> 'documentos')::int = 1
                          and (f ->> 'pod_recibido')::boolean
                     from ops_movimiento((select mov from _cli)) f), 'OPS-82 Con POD queda listo para facturar');
select pruebas.falla(format('select ops_facturacion(%L, ''facturado'', ''F-1'')', (select mov from _cli)), 'Solo facturación',
  'OPS-83 Servicio a cliente no marca facturado');
select pruebas.como('00000000-0000-0000-0000-0000000000b4');
select ops_facturacion((select mov from _cli), 'facturado', 'f-100');
select pruebas.falla(format('select ops_guardar_cliente(%L)', '{"nombre": "Otro"}'), 'Solo servicio a cliente',
  'OPS-84 Facturación no da de alta clientes');
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
select pruebas.falla(format('select ops_precio(%L, 1, ''USD'')', (select mov from _cli)), 'Ya está facturado',
  'OPS-85 Facturado ya no cambia de precio');
select ops_guardar_llamada(jsonb_build_object('cliente_id', (select id from _cli), 'tipo', 'reclamo', 'nota', 'Llegó tarde la caja',
  'mov_id', (select mov from _cli)));
select pruebas.ok((select x ->> 'cliente' = 'CLIENTE PRUEBA UNO' and (x ->> 'servicios')::int = 1 and (x ->> 'a_tiempo')::int = 1
                          and (x ->> 'facturados')::int = 1 and (x ->> 'importe_usd')::numeric = 420 and (x ->> 'reclamos')::int = 1
                     from jsonb_array_elements(ops_indicadores_clientes(current_date - 1, current_date + 1)) x
                    where x ->> 'cliente' = 'CLIENTE PRUEBA UNO'), 'OPS-86 Indicadores por cliente: a tiempo, facturado, importe y reclamos');
reset role;
drop table _cli;

-- 3.6.0: jornada por rango, operadores de operaciones, altas del supervisor, amarre, LAYOUT PENDING
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.ok(ops_guardar_jornada_rango((select id from operadores where nombre = 'Ops Cruce Uno'), current_date + 10, current_date + 14,
                                            'vacaciones', 'Vacaciones de prueba') = 5, 'OPS-87a El rango cuenta 5 días');
select pruebas.ok((select count(*) = 5 from ops_jornadas where operador_id = (select id from operadores where nombre = 'Ops Cruce Uno')
                     and estado = 'vacaciones' and fecha between current_date + 10 and current_date + 14),
  'OPS-87 Jornada por rango: marca todos los días de vacaciones');
select pruebas.ok((select (o ->> 'jornada_desde')::date = current_date + 10 and (o ->> 'jornada_hasta')::date = current_date + 14
                     from ops_recursos(current_date + 12, 'americano') r, jsonb_array_elements(r -> 'operadores') o
                    where o ->> 'nombre' = 'Ops Cruce Uno'), 'OPS-88 La jornada dice desde y hasta cuándo');
select ops_guardar_jornada_rango((select id from operadores where nombre = 'Ops Cruce Uno'), current_date + 10, current_date + 14, null);
select pruebas.ok(not exists (select 1 from ops_jornadas where operador_id = (select id from operadores where nombre = 'Ops Cruce Uno')
                                and fecha between current_date + 10 and current_date + 14), 'OPS-89 Quitar el rango completo');
select pruebas.falla(format('select ops_guardar_jornada_rango(%L, current_date, current_date - 1, ''falta'')',
  (select id from operadores where nombre = 'Ops Cruce Uno')), 'Revisa las fechas', 'OPS-90 "Hasta" antes de "desde" no se acepta');
reset role;
insert into operadores (nombre, propio, tipo_operador, empresa_id, licencia_vence, examen_medico_vence, visa_vence, gafete_anam_vence) values ('Ops Solo Caseta', true, 'transfer', null, current_date + 300, current_date + 300, current_date + 300, current_date + 300),
  ('Ops Externo Caseta', false, 'transfer', null, null, null, null, null);
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.ok(not exists (select 1 from ops_recursos(current_date, 'americano') r, jsonb_array_elements(r -> 'operadores') o
                               where o ->> 'nombre' = 'Ops Solo Caseta'), 'OPS-91 Jornada y asignación solo muestran operadores de operaciones');
select pruebas.falla($q$ select ops_operadores_stx() $q$, 'Solo supervisor', 'OPS-92 El despachador no administra quién opera para STX');
select pruebas.como('00000000-0000-0000-0000-0000000000b3');
select ops_marcar_opera_stx((select id from operadores where nombre = 'Ops Solo Caseta'), true);
select pruebas.ok(exists (select 1 from ops_recursos(current_date, 'americano') r, jsonb_array_elements(r -> 'operadores') o
                           where o ->> 'nombre' = 'Ops Solo Caseta'), 'OPS-93 El supervisor lo marca y ya sale');
select ops_marcar_opera_stx((select id from operadores where nombre = 'Ops Externo Caseta'), true);
select pruebas.ok(not exists (select 1 from ops_recursos(current_date, 'americano') r, jsonb_array_elements(r -> 'operadores') o
                               where o ->> 'nombre' = 'Ops Externo Caseta'), 'OPS-93a Si no lo dio de alta taller no sale aunque se marque');
select guardar_operador(jsonb_build_object('nombre', 'Ops Alta Supervisor', 'numero_empleado', 'OPS-E1', 'tipo_operador', 'nacional'));
select pruebas.ok((select opera_stx from operadores where nombre = 'Ops Alta Supervisor'),
  'OPS-94 El supervisor da de alta operadores (quedan en operaciones)');
select pruebas.ok(guardar_unidad(jsonb_build_object('numero', 'OPS-SUP1', 'tipo', 'tractocamion', 'servicio', 'nacional')) is not null,
  'OPS-95 El supervisor da de alta unidades');
select guardar_documento(jsonb_build_object('unidad_id', (select id from unidades where numero = 'OPS-SUP1'),
                    'tipo', 'poliza_seguro', 'vence', current_date + 200));
select pruebas.ok(exists (select 1 from v_documentos_unidad where unidad_id = (select id from unidades where numero = 'OPS-SUP1')),
  'OPS-95a El supervisor registra y ve los documentos de la unidad');
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.falla($q$ select guardar_unidad('{"numero": "OPS-X", "tipo": "tractocamion"}') $q$, 'permiso',
  'OPS-96 El despachador no da de alta unidades');
-- Despacho crea cruces de Millennial (vienen autorizados) y trompos; el STX lo crea servicio
create temp table _m6 (k text, id uuid);
grant all on _m6 to authenticated;
insert into _m6 select 'b1', (ops_guardar_movimiento(jsonb_build_object('cliente', 'Cliente Prueba', 'tipo', 'cruce_b1', 'linea_id', (select id from empresas where nombre = 'MILLENNIAL'),
  'caja', 'OPS-B1X', 'unidad_id', (select id from unidades where numero = 'OPS-T1'),
  'operador_id', (select id from operadores where nombre = 'Ops Cruce Uno'))) ->> 'id')::uuid;
select ops_cambiar_estado((select id from _m6 where k = 'b1'), 'docs', 'layout_email');
select pruebas.ok((select estado_docs = 'layout_email' from ops_movimientos where id = (select id from _m6 where k = 'b1')),
  'OPS-97 B1 puede ir con un solo operador');
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
insert into _m6 select 'sc', (ops_guardar_movimiento(jsonb_build_object('tipo', 'cruce_transfer', 'linea_id', (select id from empresas where nombre = 'STX'),
  'cliente', 'Cliente Amarre', 'destino', 'PROTRANS')) ->> 'id')::uuid;
select ops_amarre((select id from _m6 where k = 'sc'), '{"bandas": 2, "gatas": 1, "cadenas": 0}');
select pruebas.ok((select f -> 'amarre' = '{"bandas": 2, "gatas": 1}'::jsonb from ops_movimiento((select id from _m6 where k = 'sc')) f),
  'OPS-98 Servicio a cliente indica el equipo de amarre (bandas 2, gatas 1)');
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.falla(format('select ops_cambiar_estado(%L, ''docs'', ''layout_email'')', (select id from _m6 where k = 'sc')),
  'completa la caja, el tracto, el operador', 'OPS-99 Sin caja, tracto ni operador no sale de LAYOUT PENDING');
select ops_guardar_movimiento((select to_jsonb(m) from ops_movimientos m where m.id = (select id from _m6 where k = 'sc'))
  || jsonb_build_object('caja', 'OPS-AM1', 'caja_id', null, 'linea_id', (select id from empresas where nombre = 'STX'),
                        'destino', 'PROTRANS', 'unidad_id', (select id from unidades where numero = 'OPS-T2'),
                        'operador_id', (select id from operadores where nombre = 'Ops Solo Caseta')));
select ops_cambiar_estado((select id from _m6 where k = 'sc'), 'docs', 'layout_email');
select pruebas.ok((select estado_docs = 'layout_email' and amarre is not null from ops_movimientos where id = (select id from _m6 where k = 'sc')),
  'OPS-100 Despacho completa caja, tracto y operador y lo avanza (el amarre se conserva)');
reset role;
drop table _m6;

-- 3.6.1: despacho completa sin cambiar lo capturado, aduanas, stops y entrega de turno
set role authenticated;
create temp table _m7 (k text, id uuid);
grant all on _m7 to authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
insert into _m7 select 'sc', (ops_guardar_movimiento(jsonb_build_object('tipo', 'cruce_transfer', 'sentido', 'expo',
  'linea_id', (select id from empresas where nombre = 'STX'), 'cliente', 'Cliente Fijo', 'guia', 'REF-FIJA',
  'origen', 'STX', 'destino', 'PROTRANS')) ->> 'id')::uuid;
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select ops_guardar_movimiento((select to_jsonb(m) from ops_movimientos m where m.id = (select id from _m7 where k = 'sc'))
  || jsonb_build_object('caja', 'OPS-FIJ1', 'caja_id', null, 'guia', 'OTRA', 'cliente', 'Otro', 'sentido', 'impo',
                        'tipo', 'colocacion', 'destino', 'STX', 'destino_id', null, 'notas', 'Nota de despacho',
                        'paradas', jsonb_build_array(jsonb_build_object('lugar', 'PROTRANS'))));
select pruebas.ok((select guia = 'REF-FIJA' and cliente = 'Cliente Fijo' and sentido = 'expo' and tipo = 'cruce_transfer'
                          and destino_id = (select id from ops_lugares where nombre = 'PROTRANS') and caja_id is not null
                          and notas = 'Nota de despacho'
                          and not exists (select 1 from ops_paradas where mov_id = m.id)
                     from ops_movimientos m where id = (select id from _m7 where k = 'sc')),
  'OPS-101 Despacho completa caja y notas pero no cambia tipo, sentido, cliente, referencia, ruta ni stops');
select pruebas.falla(format('select ops_guardar_movimiento(%L)', jsonb_build_object('tipo', 'cruce_transfer', 'caja', 'OPS-X9',
  'linea_id', (select id from empresas where nombre = 'STX'))), 'servicio a cliente o el supervisor',
  'OPS-102 Despacho no crea cruces de líneas que no son excepción');
select pruebas.ok((select bool_or(l ->> 'nombre' = 'MILLENNIAL' and l ->> 'grupo' = 'excepcion')
                     from ops_recursos(current_date, 'americano') r, jsonb_array_elements(r -> 'lineas') l),
  'OPS-103 La app sabe qué líneas son excepción');
insert into _m7 select 'st', ops_solicitar_stop((select id from _m7 where k = 'sc'), 'Bodega Stop', 'Pidió el cliente');
select pruebas.ok((select jsonb_array_length(f -> 'solicitudes') = 1 from ops_movimiento((select id from _m7 where k = 'sc')) f),
  'OPS-104 Despacho pide un stop; queda pendiente');
select pruebas.falla(format('select ops_resolver_solicitud(%L, true)', (select id from _m7 where k = 'st')), 'autoriza',
  'OPS-105 Despacho no se autoriza su propio stop');
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
select ops_resolver_solicitud((select id from _m7 where k = 'st'), true);
select pruebas.ok((select count(*) = 1 from ops_paradas where mov_id = (select id from _m7 where k = 'sc'))
              and (select jsonb_array_length(f -> 'solicitudes') = 0 from ops_movimiento((select id from _m7 where k = 'sc')) f),
  'OPS-106 Servicio a cliente autoriza y el stop se agrega');
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select ops_aduana((select id from _m7 where k = 'sc'), 'mx', 'verde', now());
select ops_aduana((select id from _m7 where k = 'sc'), 'us', 'dot', now(), 'Revisión DOT');
select pruebas.ok((select aduana_mx ->> 'resultado' = 'verde' and aduana_us ->> 'resultado' = 'dot' and inspeccionada
                     and aduana_us ->> 'liberado' is not null
                     from ops_movimientos where id = (select id from _m7 where k = 'sc')),
  'OPS-107 Estatus de aduana mexicana y americana con hora de liberación');
select pruebas.falla(format('select ops_aduana(%L, ''us'', ''otra'')', (select id from _m7 where k = 'sc')), 'qué inspección',
  'OPS-108 "Otra" inspección pide nota');
reset role;
insert into ops_movimientos (area, tipo, sentido, carga, linea_id, cliente, fecha, estado_op, estado_docs, creado_por)
values ('americano', 'cruce_transfer', 'expo', 'cargada', (select id from empresas where nombre = 'MILLENNIAL'), 'Cita Lejana',
        current_date + 2, 'pendiente', 'layout_pending', '00000000-0000-0000-0000-0000000000b1');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.ok((select bool_or(x ->> 'cliente' = 'Cita Lejana') from ops_resumen_turno('americano') r,
                     jsonb_array_elements(r -> 'por_asignar') x), 'OPS-109 Entrega de turno: muestra lo por asignar de días siguientes');
select ops_entregar_turno('americano', '00000000-0000-0000-0000-0000000000b3', 'Revisar la cita lejana');
select pruebas.como('00000000-0000-0000-0000-0000000000b3');
select pruebas.ok((select jsonb_array_length(ops_turno_pendiente()) = 1), 'OPS-110 Quien recibe el turno lo ve al iniciar sesión');
select ops_recibir_turno((ops_turno_pendiente() -> 0 ->> 'id')::uuid);
select pruebas.ok((select jsonb_array_length(ops_turno_pendiente()) = 0), 'OPS-111 Al darlo por enterado ya no aparece');
reset role;
drop table _m7;

-- 3.7.0: documentos obligatorios, diésel, borrar cliente, cliente obligatorio y jornada automática
insert into unidades (tipo, numero, propia, empresa_id, servicio) values
  ('tractocamion', 'DOC-T1', true, (select id from empresas where nombre = 'MILLENNIAL'), 'b1_transfer');
insert into operadores (nombre, propio, tipo_operador, empresa_id, licencia_vence, examen_medico_vence) values
  ('Doc Sin Visa', true, 'transfer', (select id from empresas where nombre = 'MILLENNIAL'), current_date + 300, current_date + 300);
select pruebas.ok((select r -> 'bloqueos' @> '["Tracto DOC-T1: faltan las placas"]'::jsonb
                          and r -> 'bloqueos' @> '["Tracto DOC-T1: falta registrar TAG ANAM"]'::jsonb
                          and r -> 'bloqueos' @> '["Tracto DOC-T1: falta registrar tarjeta de circulación"]'::jsonb
                          and not (r::text like '%Colombia%')
                     from _ops_revisar_unidad((select id from unidades where numero = 'DOC-T1'), current_date, null, true) r),
  'OPS-112 Tracto B1/transfer sin placas ni documentos no se asigna (TAG Colombia ya no es obligatorio)');
select pruebas.ok((select r -> 'bloqueos' @> '["Doc Sin Visa: falta registrar visa"]'::jsonb
                          and r -> 'bloqueos' @> '["Doc Sin Visa: falta registrar gafete anam"]'::jsonb
                          and not (r::text like '%FAST%')
                     from _ops_revisar_operador((select id from operadores where nombre = 'Doc Sin Visa'), current_date, null) r),
  'OPS-113 Operador transfer sin visa ni gafete ANAM no se asigna (FAST no es obligatorio)');
update unidades set placas = 'PL-DOC1' where numero = 'DOC-T1';
insert into unidad_documentos (unidad_id, tipo, vence, creado_por)
select (select id from unidades where numero = 'DOC-T1'), t, current_date + 300, '00000000-0000-0000-0000-00000000000a'
  from unnest(_documentos_requeridos('b1_transfer')) t;
update unidad_documentos set vence = current_date - 1
 where unidad_id = (select id from unidades where numero = 'DOC-T1') and tipo = 'seguro_usa';
select pruebas.ok((select r -> 'bloqueos' = jsonb_build_array('Tracto DOC-T1: aseguranza USA vencido el ' || to_char(current_date - 1, 'DD/MM/YYYY'))
                     from _ops_revisar_unidad((select id from unidades where numero = 'DOC-T1'), current_date, null, true) r),
  'OPS-114 Documento vencido bloquea');
update unidad_documentos set vence = current_date + 300
 where unidad_id = (select id from unidades where numero = 'DOC-T1') and tipo = 'seguro_usa';
insert into diesel_cargas (folio, unidad_id, km, galones, rendimiento)
values ((select coalesce(max(folio), 0) + 1 from diesel_cargas), (select id from unidades where numero = 'DOC-T1'), 1000, 50, 1.5);
select pruebas.ok((select (r -> 'bloqueos')::text like '%RETENIDA por taller: Rendimiento de diésel bajo%'
                     from _ops_revisar_unidad((select id from unidades where numero = 'DOC-T1'), current_date, null, true) r),
  'OPS-115 Rendimiento de diésel bajo: la unidad queda retenida y no se asigna');
update retenciones_taller set liberada_en = now() where unidad_id = (select id from unidades where numero = 'DOC-T1');
select pruebas.ok((select jsonb_array_length(r -> 'bloqueos') = 0
                     from _ops_revisar_unidad((select id from unidades where numero = 'DOC-T1'), current_date, null, true) r),
  'OPS-116 Liberada la retención ya se puede asignar');
-- Jornada automática: su unidad en taller
update operadores set opera_stx = true where nombre = 'Doc Sin Visa';
insert into asignaciones_operador (unidad_id, operador_id, asignado_por)
values ((select id from unidades where numero = 'OPS-T3'), (select id from operadores where nombre = 'Doc Sin Visa'),
        '00000000-0000-0000-0000-00000000000a');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b3');
select pruebas.ok((select o ->> 'jornada_auto' = 'unidad_taller' and o ->> 'unidad_asignada' = 'OPS-T3'
                     from ops_recursos(current_date, 'americano') r, jsonb_array_elements(r -> 'operadores') o
                    where o ->> 'nombre' = 'Doc Sin Visa'), 'OPS-117 Jornada: su unidad en taller se ve sola');
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
select pruebas.falla(format('select ops_guardar_movimiento(%L)', jsonb_build_object('tipo', 'cruce_transfer', 'sentido', 'expo',
  'linea_id', (select id from empresas where nombre = 'STX'), 'guia', 'R-1', 'origen', 'STX', 'destino', 'PROTRANS')),
  'Escribe el cliente', 'OPS-118 La solicitud de servicio pide cliente');
select ops_borrar_cliente((select id from ops_clientes where nombre = 'CLIENTE PRUEBA DOS'));
select pruebas.ok(not exists (select 1 from jsonb_array_elements(ops_clientes()) c where c ->> 'nombre' like 'CLIENTE PRUEBA DOS%')
              and not exists (select 1 from jsonb_array_elements(ops_tarifas()) t where t ->> 'cliente' like 'CLIENTE PRUEBA DOS%'),
  'OPS-119 Cliente borrado sale del catálogo y de las tarifas');
select ops_guardar_cliente('{"nombre": "Cliente Prueba Dos"}');
select pruebas.ok((select count(*) = 1 from jsonb_array_elements(ops_clientes()) c where c ->> 'nombre' = 'CLIENTE PRUEBA DOS'),
  'OPS-120 Se puede volver a dar de alta con el mismo nombre');
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.falla(format('select ops_borrar_cliente(%L)', (select id from ops_clientes where nombre = 'CLIENTE PRUEBA DOS')),
  'permiso', 'OPS-121 Despacho no borra clientes');
reset role;

-- 3.8.0: aviso cuando llega la caja y revisión de documentos en la salida
insert into unidades (tipo, numero, empresa_id) values ('caja', 'AV-C1', (select id from empresas where nombre = 'MILLENNIAL'));
create temp table _r8 (k text, id uuid);
grant all on _r8 to authenticated;
with x as (insert into ops_movimientos (tipo, area, sentido, linea_id, cliente, caja_id, origen_id, destino_id, estado_op, creado_por)
  values ('cruce_transfer', 'americano', 'expo', (select id from empresas where nombre = 'STX'), 'Cliente Prueba',
          (select id from unidades where numero = 'AV-C1'), (select id from ops_lugares where nombre = 'STX'),
          (select id from ops_lugares where nombre = 'PROTRANS'), 'pendiente', '00000000-0000-0000-0000-0000000000b5')
  returning id) insert into _r8 select 'av', id from x;
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-0000000000b5');
select ops_guardar_movimiento((select to_jsonb(m) from ops_movimientos m where id = (select id from _r8 where k = 'av'))
                              || jsonb_build_object('avisar_caja', true, 'origen', 'STX', 'destino', 'PROTRANS', 'caja', 'AV-C1'));
select pruebas.ok((select (f ->> 'avisar_caja')::boolean and f ->> 'caja_llego_en' is null
                     from ops_movimiento((select id from _r8 where k = 'av')) f), 'OPS-122 Se marca "avisarme cuando llegue la caja"');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object(
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'caja',
  'caja_numero', 'av-c1', 'condicion_caja', 'vacia', 'inspecciones', jsonb_build_array(pruebas.insp('caja'))));
reset role;
select pruebas.ok((select caja_llego_en is not null from ops_movimientos where id = (select id from _r8 where k = 'av'))
              and exists (select 1 from push_cola where datos ->> 'tipo' = 'ops_caja'
                             and usuario_id = '00000000-0000-0000-0000-0000000000b5' and titulo = 'Llegó la caja AV-C1')
              and exists (select 1 from push_cola where datos ->> 'tipo' = 'ops_caja' and usuario_id = '00000000-0000-0000-0000-0000000000b1'),
  'OPS-123 Al entrar la caja por caseta avisa a quien capturó y a despacho del área');

-- Revisión de documentos: cruce de STX con el tracto DOC-T1 (ya con placas y documentos)
insert into unidades (tipo, numero, empresa_id, placas) values ('caja', 'REV-C1', (select id from empresas where nombre = 'MILLENNIAL'), 'PC-1');
with x as (insert into ops_movimientos (tipo, area, sentido, linea_id, cliente, caja_id, origen_id, destino_id, unidad_id,
                                                   estado_op, creado_por)
  values ('cruce_transfer', 'americano', 'expo', (select id from empresas where nombre = 'MILLENNIAL'), 'Cliente Prueba',
          (select id from unidades where numero = 'REV-C1'), (select id from ops_lugares where nombre = 'STX'),
          (select id from ops_lugares where nombre = 'PROTRANS'), (select id from unidades where numero = 'DOC-T1'),
          'asignado', '00000000-0000-0000-0000-0000000000b1')
  returning id) insert into _r8 select 'rv', id from x;
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select registrar_movimiento(pruebas.extra() || jsonb_build_object('empresa_id', (select id from empresas where nombre = 'MILLENNIAL'),
  'id', gen_random_uuid(), 'tipo_movimiento', 'entrada', 'tipo_operacion', 'trompo', 'tractocamion_numero', 'DOC-T1',
  'fecha_local', now() - interval '2 hour', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))));
select pruebas.ok((select r ->> 'estado' = 'pendiente' and r ->> 'cliente' = 'Cliente Prueba' and r ->> 'linea' = 'MILLENNIAL'
                          and r ->> 'caja' = 'REV-C1' and r ->> 'placas' = 'PL-DOC1' and jsonb_array_length(r -> 'documentos') = 0
                     from ops_revision_salida((select id from unidades where numero = 'DOC-T1')) r),
  'OPS-124 Caseta ve lo que debe revisar: cliente, línea, caja y placas');
select pruebas.ok((select bool_or(r ->> 'caja' = 'REV-C1') from jsonb_array_elements(ops_salidas_por_revisar()) r),
  'OPS-125 Salidas del día por revisar');
select pruebas.falla(format('select registrar_movimiento(%L)', pruebas.extra() || jsonb_build_object(
  'empresa_id', (select id from empresas where nombre = 'MILLENNIAL'), 'id', gen_random_uuid(), 'tipo_movimiento', 'salida',
  'tipo_operacion', 'trompo', 'tractocamion_numero', 'DOC-T1', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion')))),
  'Falta revisar los documentos', 'OPS-126 Sin revisión de documentos no sale');
select ops_revisar_salida((select id from _r8 where k = 'rv'), '{"cliente": true, "linea": true, "caja": true, "placas": true}');
reset role;
select pruebas.ok((select revision_salida = 'detenida' and revision_nota like '%no ha subido las fotos%'
                     from ops_movimientos where id = (select id from _r8 where k = 'rv'))
              and exists (select 1 from push_cola where datos ->> 'tipo' = 'ops_revision' and usuario_id = '00000000-0000-0000-0000-0000000000b1'),
  'OPS-127 Sin fotos de documentos la salida se detiene y avisa a operaciones');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.falla(format('select ops_agregar_documento(%L, ''salida'', ''Carta porte'', ''mov/x/1.jpg'')', (select id from _r8 where k = 'rv')),
  'permiso', 'OPS-128 Caseta no sube documentos de operaciones');
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select ops_agregar_documento((select id from _r8 where k = 'rv'), 'salida', 'Carta porte', 'mov/' || (select id from _r8 where k = 'rv') || '/1.jpg');
select ops_resolver_salida((select id from _r8 where k = 'rv'), 'revisar', 'Ya subí la carta porte');
reset role;
select pruebas.ok((select revision_salida is null from ops_movimientos where id = (select id from _r8 where k = 'rv'))
              and exists (select 1 from push_cola where roles = array['caseta'] and titulo like 'Revisa de nuevo%'),
  'OPS-129 Operaciones sube las fotos y pide a caseta revisar de nuevo');
set role authenticated;
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((select r ->> 'estado' = 'detenida' and r ->> 'nota' like '%placas%'
                     from ops_revisar_salida((select id from _r8 where k = 'rv'), '{"cliente": true, "linea": true, "caja": true, "placas": false}') r),
  'OPS-130 Placas que no coinciden detienen la salida');
select pruebas.falla(format('select registrar_movimiento(%L)', pruebas.extra() || jsonb_build_object(
  'empresa_id', (select id from empresas where nombre = 'MILLENNIAL'), 'id', gen_random_uuid(), 'tipo_movimiento', 'salida',
  'tipo_operacion', 'trompo', 'tractocamion_numero', 'DOC-T1', 'inspecciones', jsonb_build_array(pruebas.insp('tractocamion')))),
  'Salida detenida', 'OPS-131 Salida detenida no se registra');
select pruebas.como('00000000-0000-0000-0000-0000000000b1');
select pruebas.falla(format('select ops_resolver_salida(%L, ''autorizar'', ''ok'')', (select id from _r8 where k = 'rv')),
  'motivo', 'OPS-132 Autorizar pide motivo');
select ops_resolver_salida((select id from _r8 where k = 'rv'), 'autorizar', 'Placas cambiadas, el permiso viene en camino');
select pruebas.como('00000000-0000-0000-0000-00000000000c');
select pruebas.ok((registrar_movimiento(pruebas.extra() || jsonb_build_object('empresa_id', (select id from empresas where nombre = 'MILLENNIAL'),
  'id', gen_random_uuid(), 'tipo_movimiento', 'salida', 'tipo_operacion', 'trompo', 'tractocamion_numero', 'DOC-T1',
  'inspecciones', jsonb_build_array(pruebas.insp('tractocamion'))))->>'estado') = 'confirmado',
  'OPS-133 Autorizada por operaciones, caseta registra la salida');
reset role;
select pruebas.ok((select estado_op = 'en_camino' from ops_movimientos where id = (select id from _r8 where k = 'rv')),
  'OPS-133a Con la salida el cruce va en camino');
-- Cambiar la caja después de revisar: caseta revisa de nuevo
update ops_movimientos set estado_op = 'asignado', revision_salida = 'ok' where id = (select id from _r8 where k = 'rv');
update ops_movimientos set caja_id = (select id from unidades where numero = 'AV-C1' limit 1) where id = (select id from _r8 where k = 'rv');
select pruebas.ok((select revision_salida is null and revision_nota like 'Cambiaron%' from ops_movimientos where id = (select id from _r8 where k = 'rv')),
  'OPS-134 Si cambia la caja después de revisar, se revisa de nuevo');
update ops_movimientos set estado_op = 'cancelado' where id = (select id from _r8 where k = 'rv');
drop table _r8;

-- Resumen final del patio
\o
\pset tuples_only off
select * from v_resumen_patio;
\echo '===== TODAS LAS PRUEBAS PASARON ====='
