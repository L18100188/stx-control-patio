# Taller

Diseño completo (Fases 0 y 1): documento "Taller STX: diseño de la Fase 0 y 1".

## Fase 0: base común (versión 1.8.0)

| Qué | Dónde | Quién |
|---|---|---|
| Roles nuevos: taller (jefe y asistente), director(a) (mismos permisos que admin), mecánico | Usuarios | Admin |
| Usuarios de mecánicos | Menú → Mecánicos | Taller |
| Unidades de STX: alta una por una, expediente y documentos con vencimiento | Menú → Unidades de STX | Taller y admin (los demás con el módulo solo consultan) |
| Operadores de STX: alta, edición, baja y reactivación | Menú → Operadores | Taller y admin |
| Proveedores | Menú → Proveedores | Taller y admin |
| Monto de autorización (8,000 MXN), días de aviso, rendimiento mínimo (2.8 km/L), línea de STX | Menú → Ajustes de taller | Admin |
| Respaldo semanal cifrado | GitHub Actions (ver `docs/respaldos.md`) | Automático |

Reglas:

- Una unidad que ya pasó por caseta se reutiliza al darla de alta con el mismo número; queda marcada como **propia**.
- Documentos: tarjeta de circulación, verificación de contaminantes, verificación físico-mecánica, póliza de seguro, permiso SCT y "otro". Uno por tipo: al renovarlo se edita el mismo.
- Un documento está **por vencer** cuando faltan 30 días o menos (configurable).
- La baja de unidades y operadores pide motivo y conserva el historial. Un operador dado de baja deja de aparecer en caseta.
- Unidades y operadores nuevos quedan en la **línea de STX** elegida en Ajustes, para que caseta los encuentre al registrar.
- En la web, el módulo de taller se descarga solo cuando alguien lo abre.

## Instalar la Fase 0 en Supabase

1. **SQL Editor:** ejecuta, en orden, `supabase/migrations/20261218000021_roles_taller.sql` , luego `20261218000022_taller_base.sql` luego `20261219000023_director_admin.sql` y luego `20261219000024_avisos_caseta_director.sql` (cada uno por separado).
2. **Edge Functions → admin-usuarios:** pega el código nuevo de `supabase/functions/admin-usuarios/index.ts` y despliega.
3. Genera el APK y la web nuevos (versión 1.8.0).
4. En la app, como admin: *Ajustes de taller* → elige la **línea de STX**.
5. Crea los usuarios de taller (rol *Taller (jefe o asistente)*) y de dirección o gerencia.
