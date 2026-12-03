# Usuarios y roles

| Rol en la app | `rol` en la base | Ve en el menú | Puede |
|---|---|---|---|
| **Administrador** | `admin` | Todo, incluido Usuarios | Todo: registrar, autorizar o rechazar, tablero, reportes, usuarios, catálogos y empleados |
| **Guardia** | `caseta` | Entrada y salida de unidad, Personal, Visitantes, Vehículo particular, Patio | Registrar entradas y salidas; consultar el patio; enviar a taller |
| **Despachador** | `despachador` | Patio, Pendientes, Tablero, Reportes | Consultar; mandar a taller; retener o liberar unidades; resolver conflictos; autorizar o rechazar anomalías **solo si** `puede_autorizar = true`. No registra entradas ni salidas |

Los permisos se validan en el servidor, no solo en el menú.

## Crear guardias y despachadores desde la app (recomendado)
El **administrador** entra a **Usuarios** en el menú:
- **Nuevo usuario:** nombre, **usuario** (por ejemplo `guardia1`, sin correo), contraseña y rol.
- Al tocar un usuario: **cambiar contraseña**, cambiar de rol, dar o quitar el permiso de **autorizar anomalías**, y **desactivar o reactivar**.
- Los **administradores** no aparecen editables: solo se crean y cambian desde Supabase.

El guardia inicia sesión escribiendo solo su **usuario** (`guardia1`) y su contraseña.

**Requisito (una sola vez):** instalar la función `admin-usuarios`:
1. Supabase → **Edge Functions → Deploy a new function → Via Editor**, con el nombre **`admin-usuarios`**.
2. Pega el contenido de `supabase/functions/admin-usuarios/index.ts` y presiona **Deploy**.
3. En **Details**, **desactiva "Enforce JWT verification"**. La función revisa ella misma que quien llama sea administrador.

> Los usuarios sin correo se guardan internamente como `usuario@usuarios.stx-patio.invalid`. Es una dirección que no existe a propósito, para que nadie pueda pedir un cambio de contraseña por correo. Si alguien olvida su contraseña, el admin se la cambia desde la app.

## Crear un usuario desde Supabase (administradores)
1. Supabase → **Authentication → Users → Add user → Create new user**.
2. Escribe el correo y la contraseña, y marca **Auto Confirm User**.
3. El usuario nace **desactivado**. Actívalo y asígnale su rol en **SQL Editor**:

**Guardia:**
```sql
update perfiles set rol = 'caseta', activo = true, nombre = 'Nombre del guardia'
where id = (select id from auth.users where email = 'guardia@correo.com');
```

**Despachador que puede autorizar anomalías:**
```sql
update perfiles set rol = 'despachador', puede_autorizar = true, activo = true, nombre = 'Nombre'
where id = (select id from auth.users where email = 'despachador@correo.com');
```

**Despachador que solo consulta** (sin autorizar): usa `puede_autorizar = false`.

## Desactivar a alguien
Por ejemplo, cuando un guardia deja la empresa. No se borra, para conservar su historial:
```sql
update perfiles set activo = false
where id = (select id from auth.users where email = 'guardia@correo.com');
```

## Ver todos los usuarios
```sql
select u.email, p.nombre, p.rol, p.puede_autorizar, p.activo
from perfiles p join auth.users u on u.id = p.id
order by p.rol, p.nombre;
```

## Consejo
Para los guardias, usa **un usuario por guardia**, no uno compartido. Así cada registro y cada firma quedan a nombre de quien realmente estuvo en caseta.
