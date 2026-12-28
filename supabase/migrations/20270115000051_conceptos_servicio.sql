-- =====================================================================
-- 2.16.2 · Conceptos de servicio no van al almacén
--
--  * leer_cfdi guarda la clave SAT del concepto (ClaveProdServ) y su
--    clave de unidad (ClaveUnidad).
--  * Un concepto es servicio si su clave SAT es de servicios (70 en
--    adelante), su unidad es E48/ACT, o dice servicio, mano de obra o
--    flete. Los servicios se quedan en la OT: no se mandan al almacén.
-- =====================================================================

do $$
declare v_def text; v_nuevo text;
begin
  select pg_get_functiondef('leer_cfdi(text)'::regprocedure) into v_def;
  if position('clave_sat' in v_def) = 0 then
    v_nuevo := replace(v_def,
      'valor_unitario numeric path ''@ValorUnitario'') d;',
      'valor_unitario numeric path ''@ValorUnitario'', clave_sat text path ''@ClaveProdServ'', clave_unidad text path ''@ClaveUnidad'') d;');
    v_nuevo := replace(v_nuevo,
      '''valor_unitario'', d.valor_unitario)',
      '''valor_unitario'', d.valor_unitario, ''clave_sat'', d.clave_sat, ''clave_unidad'', d.clave_unidad)');
    if position('clave_sat text path' in v_nuevo) = 0 or position('''clave_unidad'', d.clave_unidad' in v_nuevo) = 0 then
      raise exception 'No se pudo actualizar leer_cfdi';
    end if;
    execute v_nuevo;
  end if;
end $$;

create or replace function _es_servicio(c jsonb) returns boolean
language sql immutable as $$
  select coalesce(substring(c ->> 'clave_sat' from '^\d{2}')::int >= 70, false)
      or upper(coalesce(c ->> 'clave_unidad', '')) in ('E48', 'ACT')
      or upper(trim(coalesce(c ->> 'unidad', ''))) in ('SERVICIO', 'SERVICIOS', 'SERV', 'SRV', 'ACTIVIDAD', 'NO APLICA', 'E48', 'ACT')
      or coalesce(c ->> 'descripcion', '') ~* '(mano de obra|^servicio|flete|maniobra)'
$$;

create or replace function sugerir_refacciones(p_proveedor uuid, p_conceptos jsonb, p_tipo_cambio numeric default 1)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para el inventario');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'indice', c.i - 1, 'descripcion', c.v ->> 'descripcion', 'clave', c.v ->> 'clave',
             'cantidad', (c.v ->> 'cantidad')::numeric, 'unidad', c.v ->> 'unidad',
             'clave_sat', c.v ->> 'clave_sat', 'clave_unidad', c.v ->> 'clave_unidad', 'es_servicio', _es_servicio(c.v),
             'neto_mxn', round(_neto_concepto(c.v) * coalesce(p_tipo_cambio, 1), 2),
             'refaccion_id', r.id, 'codigo', r.codigo, 'refaccion', r.descripcion, 'unidad_medida', r.unidad_medida,
             'existencia', r.existencia, 'factor', coalesce(e.factor, 1),
             'cantidad_almacen', round(coalesce((c.v ->> 'cantidad')::numeric, 0) * coalesce(e.factor, 1), 4),
             'aprendida', e.refaccion_id is not null)
           order by c.i)
      from jsonb_array_elements(coalesce(p_conceptos, '[]'::jsonb)) with ordinality c(v, i)
      left join refaccion_equivalencias e on e.proveedor_id = p_proveedor and e.clave = _clave_concepto(c.v)
      left join lateral (select * from refacciones x
                          where x.activo and not _es_servicio(c.v) and (x.id = e.refaccion_id
                             or (e.refaccion_id is null and upper(x.codigo) = upper(trim(c.v ->> 'clave'))))
                          limit 1) r on true), '[]'::jsonb);
end $$;

-- factura_al_almacen: un servicio no entra al almacén
do $$
declare v_def text; v_nuevo text;
begin
  select pg_get_functiondef('factura_al_almacen(jsonb)'::regprocedure) into v_def;
  if position('_es_servicio' in v_def) = 0 then
    v_nuevo := replace(v_def,
      'perform _exigir(c is not null, ''Concepto no válido'');',
      'perform _exigir(c is not null, ''Concepto no válido'');
    perform _exigir(not _es_servicio(c), ''"'' || left(c ->> ''descripcion'', 40) || ''" es un servicio: se queda en la OT'');');
    if v_nuevo = v_def then
      raise exception 'No se pudo actualizar factura_al_almacen';
    end if;
    execute v_nuevo;
  end if;
end $$;

revoke execute on function _es_servicio(jsonb) from public, anon;
grant execute on function _es_servicio(jsonb) to authenticated;
