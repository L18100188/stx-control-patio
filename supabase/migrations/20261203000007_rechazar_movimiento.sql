-- =====================================================================
-- Rechazar un movimiento con anomalía (por ejemplo, unidades de líneas
-- externas que no se aceptan).
--
--  * Entrada rechazada: la unidad NO entra. Su intercambio queda cerrado
--    y no se usa para la salida.
--  * Salida rechazada: la unidad NO sale y sigue en patio. Su intercambio
--    vuelve a quedar abierto (se borra el lado de salida).
--  * La anomalía original y el motivo se conservan.
-- =====================================================================

alter type estado_movimiento add value if not exists 'rechazado';

alter table autorizaciones
  add column decision text not null default 'autorizado'
  check (decision in ('autorizado', 'rechazado'));

alter table intercambios add column cancelado boolean not null default false;

create or replace function rechazar_movimiento(p_movimiento uuid, p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m movimientos;
begin
  perform _exigir(puedo_autorizar(), 'Tu usuario no tiene permiso para rechazar movimientos');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo del rechazo');

  select * into m from movimientos where id = p_movimiento for update;
  perform _exigir(m.id is not null, 'Movimiento no encontrado');
  perform _exigir(m.estado = 'pendiente_autorizacion', 'Solo se rechazan movimientos pendientes de autorización');

  insert into autorizaciones (movimiento_id, autorizado_por, motivo, decision)
  values (m.id, auth.uid(), trim(p_motivo), 'rechazado');

  update movimientos set estado = 'rechazado', resuelto_por = auth.uid(), resuelto_en = now()
   where id = m.id;

  if m.tipo_movimiento = 'entrada' then
    update intercambios set cancelado = true, cerrado_en = now() where entrada_movimiento_id = m.id;
  else
    update intercambios set salida_movimiento_id = null, datos_salida = null, cerrado_en = null
     where salida_movimiento_id = m.id;
  end if;

  perform _auditar('rechazar_movimiento', 'movimientos', m.id, jsonb_build_object('motivo', p_motivo));
  return jsonb_build_object('id', m.id, 'estado', 'rechazado');
end $$;

revoke execute on function rechazar_movimiento(uuid, text) from public, anon;
grant execute on function rechazar_movimiento(uuid, text) to authenticated;

-- La salida ya no toma intercambios de entradas descartadas o rechazadas
create or replace function registrar_movimiento(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p->>'id')::uuid;
  v_ctpat  jsonb := p->'ctpat';
  v_firmas jsonb := p->'firmas';
  r        jsonb;
  m        movimientos;
  v_int    intercambios;
  v_folio  bigint;
  v_bool   text;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no tiene permiso para registrar movimientos');

  -- Validaciones de los datos nuevos (solo si el registro aún no existe)
  if v_id is not null and not exists (select 1 from movimientos where id = v_id) then
    perform _exigir(jsonb_typeof(v_ctpat) = 'object', 'Faltan los datos del formato CTPAT');
    foreach v_bool in array array['libre_larvas', 'libre_maleza', 'libre_aranas', 'libre_tarimas'] loop
      perform _exigir(jsonb_typeof(v_ctpat->v_bool) = 'boolean',
                      'Falta revisar la sección "El contenedor/unidad se encuentra libre de"');
    end loop;
    perform _exigir(nullif(v_firmas->'guardia'->>'ruta', '') is not null, 'Falta la firma del guardia');
    perform _exigir(nullif(v_firmas->'operador'->>'ruta', '') is not null, 'Falta la firma del operador');
    perform _exigir(length(trim(coalesce(v_firmas->'operador'->>'nombre', ''))) > 0, 'Falta el nombre del operador');
    perform _exigir(p->>'tipo_operacion' is distinct from 'caja' or jsonb_typeof(p->'intercambio') = 'object',
                    'Faltan los datos del intercambio');
  end if;

  r := _registrar_movimiento_base(p);

  if coalesce((r->>'duplicado')::boolean, false) then
    select folio into v_folio from intercambios where v_id in (entrada_movimiento_id, salida_movimiento_id);
    return r || jsonb_build_object('folio_intercambio', v_folio);
  end if;

  select * into m from movimientos where id = v_id;

  insert into ctpat_datos (movimiento_id, placas, localizacion, numero_chasis, tipo_remolque, largo_pies,
                           libre_larvas, libre_maleza, libre_aranas, libre_tarimas, accion_requerida)
  values (m.id,
          nullif(upper(trim(v_ctpat->>'placas')), ''),
          nullif(trim(v_ctpat->>'localizacion'), ''),
          nullif(upper(trim(v_ctpat->>'numero_chasis')), ''),
          nullif(v_ctpat->>'tipo_remolque', ''),
          (v_ctpat->>'largo_pies')::numeric,
          (v_ctpat->>'libre_larvas')::boolean, (v_ctpat->>'libre_maleza')::boolean,
          (v_ctpat->>'libre_aranas')::boolean, (v_ctpat->>'libre_tarimas')::boolean,
          coalesce((select array_agg(x) from jsonb_array_elements_text(v_ctpat->'accion_requerida') x), '{}'));

  insert into firmas (movimiento_id, firmante, nombre, ruta_storage)
  values (m.id, 'guardia', (select nombre from perfiles where id = auth.uid()), v_firmas->'guardia'->>'ruta'),
         (m.id, 'operador', trim(v_firmas->'operador'->>'nombre'), v_firmas->'operador'->>'ruta');

  if m.tipo_operacion = 'caja' then
    if m.tipo_movimiento = 'entrada' then
      insert into intercambios (caja_id, entrada_movimiento_id, datos_entrada)
      values (m.caja_id, m.id, p->'intercambio')
      returning folio into v_folio;
    else
      -- Busca el intercambio abierto de esta caja (su entrada no fue descartada)
      select i.* into v_int from intercambios i
       where i.caja_id = m.caja_id and i.salida_movimiento_id is null
         and (i.entrada_movimiento_id is null or exists (
               select 1 from movimientos e where e.id = i.entrada_movimiento_id and e.estado not in ('descartado', 'rechazado')))
       order by i.creado_en desc
       limit 1
       for update;
      if v_int.id is not null then
        update intercambios set salida_movimiento_id = m.id, datos_salida = p->'intercambio', cerrado_en = now()
         where id = v_int.id
         returning folio into v_folio;
      else
        -- La caja entró antes de usar el sistema: intercambio solo con salida
        insert into intercambios (caja_id, salida_movimiento_id, datos_salida, cerrado_en)
        values (m.caja_id, m.id, p->'intercambio', now())
        returning folio into v_folio;
      end if;
    end if;

    insert into correos_pendientes (movimiento_id) values (m.id);
  end if;

  return r || jsonb_build_object('folio_intercambio', v_folio);
end $$;

revoke execute on function registrar_movimiento(jsonb) from public, anon;
grant execute on function registrar_movimiento(jsonb) to authenticated;

-- Intercambio abierto: ignora los cancelados
create or replace function intercambio_abierto(p_caja_numero text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('folio', i.folio, 'datos_entrada', i.datos_entrada, 'creado_en', i.creado_en)
    from intercambios i
    join unidades u on u.id = i.caja_id
   where u.tipo = 'caja' and upper(trim(u.numero)) = upper(trim(p_caja_numero))
     and i.salida_movimiento_id is null
     and not i.cancelado
     and mi_rol() is not null
   order by i.creado_en desc
   limit 1
$$;

-- Al descartar un conflicto de entrada, su intercambio también se cancela
create or replace function _cancelar_intercambio_descartado() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.estado = 'descartado' and old.estado <> 'descartado' then
    if new.tipo_movimiento = 'entrada' then
      update intercambios set cancelado = true, cerrado_en = now() where entrada_movimiento_id = new.id;
    elsif new.tipo_movimiento = 'salida' then
      update intercambios set salida_movimiento_id = null, datos_salida = null, cerrado_en = null
       where salida_movimiento_id = new.id;
    end if;
  end if;
  return new;
end $$;

create trigger cancelar_intercambio_descartado
  after update of estado on movimientos
  for each row execute function _cancelar_intercambio_descartado();
