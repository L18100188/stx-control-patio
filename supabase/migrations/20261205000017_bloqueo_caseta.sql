-- =====================================================================
-- Caseta bloqueada mientras una unidad espera autorización
--
-- Si hay una entrada o salida "pendiente de autorización" (anomalía o
-- unidad retenida/en taller), no se puede registrar otra entrada o salida
-- de unidades hasta que el despachador autorice o rechace. Los accesos
-- de personas no se bloquean. El admin puede apagar el bloqueo.
-- =====================================================================

insert into configuracion (clave, valor) values ('bloqueo_pendientes', '{"activo": true}')
on conflict (clave) do nothing;

create or replace function guardar_bloqueo_pendientes(p_activo boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador cambia el bloqueo');
  update configuracion set valor = jsonb_build_object('activo', p_activo) where clave = 'bloqueo_pendientes';
  perform _auditar('configurar_bloqueo', 'configuracion', null, jsonb_build_object('activo', p_activo));
  return jsonb_build_object('activo', p_activo);
end $$;
revoke execute on function guardar_bloqueo_pendientes(boolean) from public, anon;
grant execute on function guardar_bloqueo_pendientes(boolean) to authenticated;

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
  v_bloqueo text;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no tiene permiso para registrar movimientos');

  -- Validaciones de los datos nuevos (solo si el registro aún no existe)
  if v_id is not null and not exists (select 1 from movimientos where id = v_id) then
    -- Caseta bloqueada mientras una unidad espera autorización (anomalía o retenida)
    if coalesce((select (valor->>'activo')::boolean from configuracion where clave = 'bloqueo_pendientes'), true) then
      select string_agg(coalesce(cj.numero, tr.numero), ', ') into v_bloqueo
        from movimientos pm
        left join unidades cj on cj.id = pm.caja_id
        left join unidades tr on tr.id = pm.tractocamion_id
       where pm.estado = 'pendiente_autorizacion' and pm.tipo_movimiento in ('entrada', 'salida');
      perform _exigir(v_bloqueo is null,
        format('Hay una unidad esperando autorización (%s). Espera a que el despachador la autorice o rechace.', v_bloqueo));
    end if;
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

  end if;

  -- Correo para toda entrada y salida (cajas y trompos)
  insert into correos_pendientes (movimiento_id) values (m.id);

  return r || jsonb_build_object('folio_intercambio', v_folio);
end $$;

revoke execute on function registrar_movimiento(jsonb) from public, anon;
grant execute on function registrar_movimiento(jsonb) to authenticated;
