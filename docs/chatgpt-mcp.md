# Universal Web y ChatGPT

## Punto de partida

Universal Web 0.5.1 expone JSON-RPC por HTTP sin estado en `/mcp` y
negocia 2025-11-25, 2025-06-18, 2025-03-26 y 2024-11-05.
Autentica tokens nativos con Bearer o X-MCP-Token. Guarda una huella,
permite revocación y vuelve a resolver el rol del propietario. Tiene
permisos read, write, publish, messages, code y backup. Tokens globales
pueden seleccionar el sitio. El endpoint nativo no ofrece OAuth.

El perfil ChatGPT usa POST JSON por HTTPS en `/mcp/chatgpt`, acepta
notificaciones con 202 y devuelve 405 para GET sin stream. El descubrimiento
RFC 9728 queda en `/.well-known/oauth-protected-resource/mcp/chatgpt`.
El endpoint está desactivado sin configuración y conserva la comprobación
de red del MCP existente. El endpoint nativo sigue disponible para otros
clientes. La conexión ChatGPT usa un servidor de autorización externo.
Universal Web actúa como servidor de recursos y valida mediante introspección
HTTPS cada token. No implementa un servidor de autorización propio.

## Configuración de staging

1. Desplegar los archivos de esta rama exclusivamente en un staging
   autorizado con HTTPS y datos de ensayo. Elegir un proveedor OAuth que
   anuncie PKCE S256, acepte un cliente ChatGPT registrado y devuelva
   issuer, subject, client_id, audience, exp y scope en introspección.
   El recurso debe coincidir exactamente con la URL completa del MCP.
   Usar el redirect URI exacto que muestre ChatGPT. Consultar
   https://developers.openai.com/plugins/build/auth para la metadata del
   proveedor y las modalidades de registro de cliente.
2. Crear en ese sitio un editor dedicado y un token nativo de alcance
   exclusivamente read, limitado al sitio. El adaptador solo necesita el ID
   numérico del token. No introducir el valor Bearer nativo en ChatGPT.
   La revocación del token o la pérdida del rol editor retira la vinculación.
3. Configurar en el archivo privado del CMS la clave `chatgpt_mcp` con
   `enabled` (booleano), `host` (hostname de staging), `issuer`,
   `introspection_url`, `introspection_id`, `introspection_secret`
   (cliente confidencial del recurso), `client_id` (cliente OAuth de ChatGPT),
   `subject` (identidad OAuth del operador), `site_slug` y `token_id` (entero).
   El fichero debe quedar fuera del document root y legible solo por los
   usuarios necesarios. No incluir secretos en el repo, líneas de comandos ni
   logs. El adaptador requiere PHP cURL. Permitir salida HTTPS solo al
   endpoint de introspección según la política del staging.
4. Verificar en staging que el endpoint y el documento de descubrimiento
   sean alcanzables por ChatGPT. Un proxy que exige una sesión interactiva
   de Cloudflare Access antes de devolver el 401 MCP impide el flujo.
   Verificar que el plano de entrada elegido mantenga los controles del
   panel y de otros endpoints. Si el staging actual no es compatible,
   acordar un ingreso dedicado para MCP o un túnel seguro cuando el cliente
   lo soporte. No modificar la configuración de producción en esta fase.

## Validación

- Ejecutar `php -l app/mcp-chatgpt.php`, `php -l app/bootstrap.php` y
  `php tests/mcp-chatgpt-readonly.php`.
- Sin credencial, el POST de inicialización devuelve 401 y anuncia metadata.
  Un token revocado, caducado o de otro cliente, identidad o recurso se rechaza.
- Conectar el plugin personalizado en ChatGPT, completar OAuth y verificar
  initialize, tools/list y lectura de una entrada existente. Intentar
  post_save, media_upload, publish_now y post_delete directamente en el
  entorno de ensayo y verificar su rechazo sin que cambie SQLite.
- Confirmar que los borradores y contenido multimedia que se leen pueden
  compartirse con ChatGPT. El perfil excluye mensajes, secretos, backups,
  cambios de código y enlaces de previsualización firmados del site_get.
  Los resultados pueden contener texto editorial no confiable.
- La integración del publicador se comprobará en un destino de ensayo
  aislado. Las lecturas nunca deben marcar el sitio como pendiente.
  No usar el publicador productivo para probar permisos OAuth.

## Escritura y recuperación

Abrir una segunda fase solo después de validar la lectura real. Diseñar
herramientas separadas, con alcance adicional de borradores, que comprueben
el estado actual y fuercen estado draft sin publicar ni editar entradas
publicadas. Media debe anticipar que algunos archivos pueden acabar en la
exportación pública. SEO conserva lectura y edición solo en borradores.
Mantener publicación y eliminación en el panel hasta una autorización
explícita para operaciones concretas. Antes de habilitar escrituras, verificar
si una edición en borrador marca la cola y si el artefacto estático cambia.

Para recuperar, desactivar `enabled`, revocar el token nativo y la concesión
OAuth y rotar la credencial de introspección si se sospecha exposición.
Revertir el commit de la rama solo si hace falta retirar los archivos.
No se introducen tablas ni se modifica el publicador Wrangler en esta fase.


## Perfil Keycloak para staging

- Inventariar CPU, memoria disponible, disco, servicios, puertos, runtime
  de contenedores, PHP y la instalación de staging antes de provisionar.
  Inspeccionar los realms y los clientes por nombre y configuración desde
  una sesión administrativa. No exportar secretos ni reutilizar clientes
  de producción. Reutilizar un cliente solo si está dedicado a este staging,
  tiene el callback exacto y supera los controles de abajo.
- Usar un realm y una base de datos aislados y una instalación CMS con
  contenidos sintéticos. Mantener los servicios administrativos en
  loopback o red privada. La prueba desde ChatGPT exige una ruta HTTPS
  aprobada para el MCP y para el inicio de sesión de Keycloak. Evaluar
  el HTTPS ya disponible o un túnel autorizado; no modificar DNS ni
  los controles de acceso de producción.
- En la versión de Keycloak seleccionada, verificar el soporte de
  `resource-indicators` (experimental en la documentación revisada).
  Exigir `resource` idéntico en autorización y canje. Registrar el servidor
  de recursos con `resource_url` igual a la URL canónica completa del MCP
  y configurar el mapper Audience para el cliente de ChatGPT.
- Preferir cliente preinscrito con Authorization Code y PKCE S256,
  sin password grant ni callbacks comodín. Usar la URI literal de la ficha
  de conexión, que puede ser específica del callback del plugin. Vincular
  únicamente el alcance `uw:read` y el usuario sintético. No habilitar
  registro dinámico público para esta prueba.
- Desde Keycloak 26.6.2 el cliente de introspección debe pertenecer
  a la audiencia del token. Probar que el cliente confidencial de recursos
  puede introspectar manteniendo este control. Si el modo RFC 8707 emite
  solo la URL en aud, comprobar si se puede usar esa URL como ID del
  cliente confidencial, además de como resource_url. Una respuesta
  inactive bloquea la conexión; no habilitar excepciones de compatibilidad.
- Pruebas de aceptación: discovery anuncia S256; se rechazan callback
  ajeno y resource incorrecto o cambiado en el canje; introspección
  autenticada devuelve active, iss, sub, client_id, aud, exp y uw:read;
  el adaptador rechaza otro emisor, sujeto, cliente, audiencia o alcance;
  ChatGPT enumera herramientas y lee un artículo sintético. Probar la
  denegación de escritura en staging y que la lectura no encola publicación.
- Recuperación del staging: desactivar el perfil, revocar sesiones y
  credenciales de prueba, cerrar el ingreso dedicado y detener solamente
  la instancia de Keycloak de staging. Conservar la copia de configuración
  anterior. No tocar servicios productivos.

Referencias: https://www.keycloak.org/securing-apps/mcp-authz-server,
https://www.keycloak.org/docs/latest/upgrading/ y
https://developers.openai.com/plugins/build/auth.


## Entrada HTTPS con Cloudflare Tunnel

Propuesta pendiente de autorización DNS: `mcp-staging.carlosbarcelo.es`
y `auth-staging.carlosbarcelo.es`, ambos en un túnel dedicado
`uw-mcp-staging`. Inventariar `cloudflared` en el VPS y túneles en la
cuenta antes de provisionar. Reutilizar el ejecutable si está instalado y
soportado. Reutilizar un túnel solamente si es de staging y no sirve rutas
productivas. Un túnel dedicado puede ejecutarse con un usuario propio,
proxy dedicado en loopback y una credencial de conector en un fichero
privado; no usar una credencial administrativa general de la cuenta.

El proxy debe devolver 404 fuera de las rutas expresamente permitidas:

- Host MCP: solo `/mcp/chatgpt` y
  `/.well-known/oauth-protected-resource/mcp/chatgpt`.
- Host OAuth: discovery OIDC/RFC 8414 para `uw-mcp-staging`, las rutas
  necesarias del flujo OIDC y `login-actions` de ese realm, y los recursos
  estáticos requeridos por la pantalla de login. Mantener `/admin`,
  `/realms/master`, gestión y métricas fuera de la entrada. La
  introspección requiere HTTPS y autenticación de cliente confidencial;
  preferir una ruta privada si se dispone de TLS interno verificable.
- No publicar el servidor Keycloak de diagnóstico en modo dev. Preparar
  una instancia aislada con hostname HTTPS explícito y proxy confiable.
  Mantener la validación de audiencia activa. No poner una pantalla de
  Cloudflare Access delante del descubrimiento ni del intercambio OAuth.
- Verificar 404 en las rutas administrativas, 401 con metadata en el MCP
  anónimo y el recorrido OAuth real antes de ampliar el acceso. La reversión
  consiste en retirar las rutas nuevas, parar el conector dedicado y revocar
  su credencial sin tocar DNS ni servicios existentes.

Referencias: https://developers.cloudflare.com/tunnel/concepts/routing/
y https://www.keycloak.org/server/reverseproxy.

## Validación en ChatGPT y Contabo

El 25 de noviembre de 2026 se verificó el complemento en el laboratorio
sintético `universal-web-mcp-lab`. La conexión OAuth llegó a Keycloak y
`post_list` devolvió cuatro entradas (tres publicadas y un borrador).
También se probaron desde ChatGPT `post_get`, `page_list`, `page_get`,
`media_list` y `seo_analyze`. `seo_audit` devolvió inicialmente JSON-RPC
`-32603`. En dos llamadas posteriores devolvió 100/100, sin incidencias
para el contenido sintético. La causa del error inicial sigue sin
confirmarse. Las siete herramientas de lectura se han ejecutado con
éxito desde ChatGPT.

- El cliente de ChatGPT usa PKCE S256 y la URI de retorno exacta que
  muestra ChatGPT. El alcance editorial es `uw:read`. Keycloak debe
  aceptar también los ámbitos OIDC de la solicitud. En el intento
  observado fueron `openid email offline_access uw:read`. El cliente
  tiene `email`, `profile`, `offline_access` y `uw:read` como
  ámbitos opcionales. `offline_access` permite renovar la sesión.
- El proxy publica `userinfo` únicamente para el realm de staging.
  Sin token, debe devolver 401. Las rutas de administración del CMS y
  de Keycloak siguen fuera de las rutas permitidas.
- Si el canje devuelve 200, la introspección 401 y el MCP 503, revisar
  la autenticación del cliente de introspección. El identificador es
  la URL del recurso y contiene dos puntos. El commit `4da07ce`
  codifica el identificador y el secreto antes de construir HTTP Basic.
- Tras corregir la introspección, usar **Actualizar herramientas** en
  los detalles del complemento. La presencia de una cuenta vinculada
  solo acredita la vinculación. Para probar la lectura, seleccionar
  el complemento en un chat nuevo y ejecutar `post_list`.
- Limitar el diagnóstico HTTP al proxy de staging y registrar solo
  host, método, ruta sin parámetros y estado. Restaurar la directiva
  de registro anterior al terminar. Conservar la validación del
  emisor, audiencia, sujeto, cliente, expiración y alcance.

### Comprobaciones públicas de aislamiento

Desde fuera de Contabo, `initialize`, `tools/list` y `tools/call`
(`post_list`) devolvieron HTTP 401 sin token. También se observó
HTTP 401 en UserInfo y HTTP 404 en las rutas de administración de
staging y el descubrimiento del realm `master`. El catálogo recibido
desde ChatGPT contiene las siete herramientas esperadas de lectura.

El 25 de noviembre de 2026 el administrador confirmó la rotación del
token de `uw-mcp-staging` y su actualización en Contabo. El panel de
Cloudflare mostró una réplica activa y dos rutas. Tras el reinicio,
los metadatos de MCP y OAuth respondieron por HTTPS con 200 y
`post_list` volvió a funcionar desde ChatGPT con cuatro entradas de
prueba. El despliegue MCP en producción requiere autorización específica.

## Fase 2: borradores exclusivamente en el laboratorio

La rama `ops/chatgpt-mcp-drafts` mantiene el perfil de lectura por defecto.
Para habilitar escritura, usar la base sintética de
`universal-web-mcp-lab`, el host `mcp-staging.carlosbarcelo.es` y el
realm `uw-mcp-staging`. Activar `chatgpt_mcp.drafts_enabled = true`
solo en el archivo privado de configuración de ese laboratorio.
Mantener intactas las credenciales, rutas y unidades de producción.

Crear en ese realm el ámbito de cliente OIDC `uw:drafts:write` con
`include.in.token.scope=true`. Asignarlo como opcional a
`chatgpt-uw-staging` y solicitarlo explícitamente en la aplicación de
staging, junto a `uw:read`. Una sesión con solo `uw:read` conserva
el catálogo de lectura. Renovar el consentimiento y actualizar las
herramientas para usar la escritura. Confirmar que siguen vigentes
PKCE, audiencia, emisor, cliente y sujeto de staging.

- `draft_create` crea por título con estado borrador. Un slug
  duplicado se rechaza. `draft_update` modifica por ID, mantiene el
  slug e idioma existentes y conserva los campos omitidos.
- `post_get` devuelve los metadatos SEO. Los campos editables con
  `draft_update` son `seo.title`, `seo.description` y `seo.noindex`.
- El guardado verifica el estado y los indicios de publicación
  anterior dentro de una transacción SQLite `BEGIN IMMEDIATE`.
  Rechaza entradas publicadas, fechas de publicación existentes e
  historial conservado con estado publicado. Las herramientas
  genéricas de borrado, publicación, reprogramación y subida quedan
  fuera de la lista permitida.
- `mcp.draft.create` y `mcp.draft.update` quedan en `audit_log` con
  el actor de la vinculación MCP y el slug. Las ediciones conservan
  historial de contenido. Estas acciones no marcan `site_publish`
  como pendiente y un guardado de borrador no encola IndexNow.
- La biblioteca sintética se puede inspeccionar con `media_list`.
  La fase no admite subidas, descargas remotas ni edición de portada,
  audio o imagen SEO mediante los campos dedicados. Para una fase
  posterior, valorar referencias por ID de la biblioteca del mismo
  sitio y cargas locales en un directorio exclusivo de staging, con
  MIME real, límites y rechazo de URL remota en el servidor.

### Prueba de aceptación y recuperación

Ejecutar los contratos y la prueba de persistencia en un directorio
de datos vacío, con PHP CLI y SQLite:

```bash
php tests/mcp-chatgpt-readonly.php
test_data=$(mktemp -d)
(UW_DATA="$test_data" php tests/mcp-chatgpt-drafts.php)
rm -rf -- "$test_data"
```

La prueba de persistencia usa una instalación sintética, un registro
centinela de publicación estática sin credenciales y una entrada
publicada inmóvil. Comprueba creación, edición SEO parcial, auditoría,
rechazo con solo lectura, edición de publicados, publicación y borrado.
Tras habilitar el ámbito en Keycloak, repetir desde ChatGPT con un
borrador sintético. Comprobar la entrada y su estado mediante
`post_get`. Revisar la fila de publicación y los eventos de auditoría
del laboratorio. La prueba por OAuth y HTTP es independiente del
contrato PHP.

Para cortar la escritura, desactivar `drafts_enabled` en el
laboratorio. Quitar el ámbito opcional del cliente y revocar su
concesión o sesión offline para impedir nuevas renovaciones. La lectura
puede volver a vincularse con `uw:read`. Para recuperar el contenido,
revisar el historial desde el panel local de laboratorio o restaurar
una copia de su SQLite. Para revertir código, recuperar los archivos
de la revisión de solo lectura y conservar la base sintética y la
auditoría. No aplicar esa restauración a producción.

### Resultado de aceptación en Contabo

El 25 de noviembre de 2026, ChatGPT creó el borrador sintético
`prueba-mcp-fase-2-staging` (ID 6) con `draft_create` y cambió
únicamente título SEO, descripción y `noindex` con `draft_update`.
Una lectura independiente mediante el complemento original confirmó
la persistencia del borrador y sus metadatos. La prueba aislada en
Contabo también pasó y verificó que la fila de publicación estática
y el registro de contenido publicado permanecieron intactos.

Una segunda edición autenticada actualizó solo el cuerpo Markdown del
borrador ID 6. La lectura posterior por el complemento original confirmó
el texto nuevo, el SEO idéntico, el estado `draft` y la fecha de
publicación nula.

## Fase 3: multimedia y preparación para producción

La rama de integración añade dos herramientas de staging. La consulta
de la biblioteca sigue usando `media_list` con `uw:read`.

| Operación | Ámbitos requeridos |
| --- | --- |
| `draft_image_upload` | `uw:read` + `uw:drafts:media` |
| `draft_cover_set` | `uw:read` + `uw:drafts:media` + `uw:drafts:write` |

La subida recibe PNG o JPEG en base64 puro, hasta 32 KiB antes de
normalizar, 1024 píxeles por lado y 512 KiB después de decodificar y
reescribir con GD. El nombre debe ser simple y el texto alternativo
es obligatorio. No hay descargas remotas, SVG ni sustitución de
archivos existentes. La portada se selecciona por ID de una imagen
local del mismo sitio, con formato, tamaño y ruta comprobados. La
asignación usa la misma transacción y política de borrador que las
ediciones de texto. La subida registra `mcp.draft.media.upload` y
la asignación, `mcp.draft.update`.

### Revisión técnica

- Universal Web conserva la versión 0.5.1 y el esquema 15. No se añaden
  tablas, migraciones ni dependencias de Composer o npm al CMS.
  La subida requiere PHP GD con PNG y JPEG. SQLite y cURL siguen
  interviniendo en persistencia e introspección respectivamente.
- Se revisó la separación entre metadatos, catálogo, ejecución,
  validación de claims y token local. Las pruebas de contrato cubren
  expiración, `nbf`, token inactivo, emisor, audiencia, sujeto,
  cliente y alcance. El servidor consulta Keycloak en cada solicitud.
  Falta observar expiración y revocación con una sesión OAuth de
  prueba en Contabo, sin registrar ni copiar el token.
- Las escrituras quedan bajo el host, realm y sitio sintético
  permitidos. El sitio productivo y sus credenciales quedan fuera
  de la activación. El historial actual es acotado: si una
  despublicación manual borra la fecha y el historial ya se purgó,
  no hay prueba permanente de publicación anterior. Resolver este
  límite antes de habilitar edición de borradores en producción.
- El exportador copia el árbol multimedia completo de cada sitio.
  Aislar físicamente raíz pública y base de staging. No vincular su
  destino estático al proyecto Pages productivo. Las acciones
  `mcp.draft.*` no marcan la fila de publicación. Se comprobó con
  una fila centinela de publicación automática en SQLite sintético.
  No se ejecutó Wrangler ni se alteró el publicador.
- La prueba aislada pasó creación, edición y portada, rechazo por
  ámbito, formato o tamaño, rechazo de portadas en publicados,
  auditoría, `integrity_check` y `foreign_key_check`. Se ejecutó
  con PHP WASM con GD en una copia desechable y después con PHP
  nativo en Contabo. La aceptación desde ChatGPT figura abajo.

### Despliegue y rollback

1. Crear una copia consistente de la SQLite de laboratorio mediante
   la API de backup de SQLite. Guardar de forma privada la revisión,
   configuración y multimedia de staging. Verificar la copia con
   `PRAGMA integrity_check` y `PRAGMA foreign_key_check`.
2. Instalar la revisión fijada en una copia de trabajo independiente.
   Comprobar que `UW_DATA`, la raíz pública y `public/media` resuelven
   dentro del laboratorio y que GD admite PNG/JPEG. Ejecutar los dos
   scripts de aceptación con datos temporales vacíos.
3. Mantener el servicio productivo, las rutas DNS y el publicador.
   Activar `chatgpt_mcp.draft_media_enabled = true` en el laboratorio.
   Añadir `uw:drafts:media` como ámbito OIDC opcional del cliente de
   staging y solicitarlo explícitamente en una sesión de prueba.
   Actualizar herramientas. Probar con una imagen sintética y un
   borrador de ensayo. Verificar auditoría y fila del publicador.
4. Probar por separado la expiración y revocación en una sesión
   desechable. Tras expirar o invalidar el token, una solicitud
   que lo reutilice debe devolver 401. Probar también un token válido
   con solo lectura. Debe quedar excluido del catálogo de escritura
   y su llamada directa debe rechazarse. La renovación de ChatGPT
   puede ocultar la expiración; comprobar el token concreto desde
   un cliente de diagnóstico, sin imprimirlo.
5. Para cortar multimedia, poner `draft_media_enabled = false` y
   retirar el ámbito opcional. Revocar las concesiones y sesiones
   correspondientes si procede. Si hay que volver atrás en código,
   apuntar el servicio de staging a la revisión de fase 2 y
   recargar solo ese servicio. Recuperar portada desde el historial.
   Conservar la auditoría y evitar restaurar toda la base si basta
   revertir la configuración.

Para producción se requiere aprobación específica y una propuesta
separada de identidad OAuth, aislamiento, tratamiento de activos
exportados y marcador duradero de publicación previa. La rama no
habilita la escritura en producción.

### Aceptación multimedia en Contabo

El instalador verificó la separación de rutas de SQLite, configuración
y multimedia, pasó los contratos y la prueba SQLite con PHP nativo y
validó la copia de retorno. El MCP anunció los tres ámbitos por HTTPS.
Desde ChatGPT, el PNG sintético `mcp-fase3-prueba.png` quedó en la
biblioteca con ID 7 y se asignó como portada del borrador ID 6.
La consulta independiente confirmó la misma ruta en el medio y el
borrador, estado `draft`, fecha de publicación nula y `noindex=true`.
Una consulta posterior en modo de solo lectura verificó la integridad
SQLite y sus claves foráneas. El evento 27 registró la subida del medio
ID 7 y el evento 28 registró la edición posterior del borrador ID 6.
Las filas publicadas y las filas de `site_publish` del laboratorio
coincidieron con la copia previa a la activación multimedia.
El ensayo posterior de caducidad y revocación figura en el cierre OAuth.

### Ensayo OAuth con credenciales desechables

`ops/contabo/mcp-oauth-drill.py` usa PHP nativo y el Keycloak de Contabo.
Requiere iniciar sesión con privilegios para crear, configurar, consultar
y eliminar un cliente y su cuenta de servicio en `uw-mcp-staging`, y
leer el ámbito `uw:read` de ese realm. No requiere sudo. No modifica el
cliente de ChatGPT, su usuario ni sus sesiones.

El ensayo arranca una copia del CMS solo en loopback, con una copia
SQLite consistente y escritura MCP desactivada. Solicita dos tokens
reales de 30 segundos. Para ambos verifica que la introspección los
devuelve activos y que `post_list` permite leer. Deja expirar el
primero y revoca el segundo por el endpoint OAuth del realm. Verifica
introspección HTTP 200 con `active=false` y MCP HTTP 401 en ambos casos,
incluida la comprobación de que el token revocado aún no había vencido.
Compara todas las filas SQLite y comprueba la integridad y las claves
foráneas. El cliente se elimina al salir y se comprueba su ausencia.
Si se interrumpe por SIGKILL, eliminar exclusivamente el cliente
`uw-mcp-drill-…` cuyo identificador figure en la salida. Los informes
solo contienen horas, eventos, códigos y resultados.

El limitador de solicitudes MCP conserva una ventana de 120 peticiones
por minuto en archivos privados y con bloqueo, separados de SQLite.
Así un rechazo no modifica la base para actualizar los contadores.
El espacio queda limitado a 4096 grupos. Si dos IP coinciden en un
grupo, comparten su cuota. La prueba local cubre saturación y reinicio
de la ventana. El ensayo completo pasó en Contabo con la revisión `7dcce62`, en una
copia de trabajo aislada. El servicio activo conserva su revisión anterior.

### Cierre OAuth en Contabo

El 25 de noviembre de 2026, entre 21:37:28 y 21:38:12 UTC,
la revisión `7dcce62` superó el ensayo con un cliente y cuenta de
servicio desechables del realm `uw-mcp-staging`.

| Comprobación | Evidencia |
| --- | --- |
| Emisión y audiencia | Ambos tokens: HTTP 200 y audiencia esperada |
| Lectura válida | Ambos tokens: introspección 200, activo; MCP 200, autorizado |
| Caducidad real | Introspección 200, inactivo; MCP 401 |
| Revocación real antes de vencer | Revocación 200; introspección 200, inactivo; MCP 401 |
| SQLite | Integridad y claves foráneas correctas; todas las filas intactas |
| Limpieza | Cliente de prueba eliminado y ausencia comprobada |

La traza registró horas, códigos HTTP y decisiones, sin incluir tokens
ni secretos. El ensayo no cambió el cliente, usuarios ni sesiones de
ChatGPT. Los intentos anteriores se detuvieron antes de probar caducidad
por un 403 en la introspección pública. La solicitud del ensayo se
alineó con la del CMS y la ejecución final superó todas las comprobaciones
manteniendo la validación de audiencia.

### Plan de cambio productivo para revisión

1. Aprobar explícitamente el alcance, la revisión y la ventana.
   Empezar con `uw:read` y un cliente, usuario y enlace CMS propios
   de producción. Definir qué borradores y medios pueden consultarse.
   Mantener la configuración y los secretos fuera del repositorio.
2. Verificar una copia consistente de SQLite, configuración y medios.
   Identificar el árbol activo y conservar una revisión de vuelta.
   Confirmar la configuración y el último despliegue recuperable de
   Pages antes de cualquier cambio del CMS.
3. Preparar un candidato con el endpoint desactivado y ejecutar las
   pruebas del lector, proxy y OAuth contra un entorno separado.
   Revisar rutas y límites sin habilitar escritura ni tareas de
   publicación. La política duradera de publicación previa y la
   exportación selectiva de medios son requisitos para plantear
   escritura productiva.
4. Tras aprobación, instalar la revisión con un procedimiento de
   cambio reversible. Habilitar solo lectura y comprobar 401 anónimo,
   catálogo, una lectura autorizada y ausencia de cambios en las
   filas del publicador. Preservar el flujo estático existente.
5. Ante cualquier fallo, desactivar el endpoint, retirar la concesión
   y volver al árbol y configuración anteriores. Conservar SQLite
   y auditoría salvo que exista una incidencia de datos que requiera
   restaurar la copia consistente. Conservar producción y Pages
   intactos durante el ensayo de staging.

### Comprobación previa a la primera prueba productiva

La candidata `62aec2b` superó en una copia de trabajo limpia los
contratos MCP y la prueba de persistencia con PHP WASM, las
comprobaciones de sintaxis del instalador y del ensayo OAuth y
`git diff --check` del último cambio. El laboratorio activo siguió
devolviendo el borrador sintético ID 6 con su portada y estado
`draft`. El cierre OAuth de la candidata se ensayó por separado
en Contabo.

Línea base pública del 25 de noviembre de 2026: la portada de
`carlosbarcelo.es` devolvió 200 y `www` redirigió con 301 al dominio
principal. En el host CMS, tanto `/admin/` como la URL prevista de
metadatos MCP redirigieron con 302 a Cloudflare Access. Aún no se
ha verificado un trayecto público productivo compatible con OAuth
de ChatGPT. La propuesta debe identificar el trayecto exacto de
MCP y metadatos y mantener protegidos panel y rutas privadas.

Antes de abrir una prueba de solo lectura, confirmar con el
administrador la revisión instalada, una copia reciente y su
restauración aislada, el despliegue Pages de retorno, la identidad
OAuth productiva y los datos que se autorizan. El catálogo actual
de lectura incluye borradores: si se desea probar solo con contenido
publicado, debe aplicarse y verificarse ese límite antes de enlazar
ChatGPT. No se verificaron esas condiciones sobre datos de producción
durante esta revisión.

### Primera prueba productiva autorizada para preparación

El perfil fuera del laboratorio se limita por defecto a un catálogo
de páginas y artículos publicados. Las cuatro herramientas son
`page_list`, `page_get`, `post_list` y `post_get`. Devuelven solamente
slug, título, idioma, ruta pública y, en artículos, fecha de
publicación. El texto y los medios ya publicados se consultan en
la web pública. El perfil no entrega bloques, Markdown, traducciones
de borradores, inventario multimedia, mensajes ni configuración.
Un token con ámbitos adicionales tampoco amplía el catálogo.
En staging se puede ensayar con `chatgpt_mcp.published_catalog=true`
en una copia de trabajo privada y una sesión de prueba.

Las pruebas SQLite con datos sintéticos comprueban listado y consulta
por slug, rechazo de borradores y artículos futuros, filtrado de campos,
rechazo de herramientas fuera del catálogo y que la fila de
`site_publish` no cambia. El ensayo real de caducidad y revocación
está registrado arriba. Repetir los contratos con PHP nativo de
Contabo sobre la candidata antes de enlazar la identidad productiva.

#### Evidencia administrativa previa

- Identificar el árbol activo de Contabo en `/var/www/universal-web`.
  Registrar versión, esquema declarado y revisión Git si existe;
  para una release sin Git, registrar las huellas SHA-256 de
  `app/core.php` y `app/bootstrap.php` y contrastarlas con el
  manifiesto de la release. Registrar el estado de PHP-FPM,
  Nginx y del publicador configurado, sin volcar variables.
- Confirmar que la copia reciente procede de la instalación activa.
  Verificar hashes de la copia y recuperar SQLite y medios en un
  directorio privado independiente. Seguir el procedimiento de
  `ops/contabo/README.md`. Verificar `integrity_check`,
  `foreign_key_check`, esquema, tema y presencia de configuración.
  Si el backup externo omite configuración o tema, localizar y
  comprobar sus copias privadas por separado. Conservar el árbol
  anterior activo hasta disponer de una ruta de vuelta verificada.
- En Pages, abrir `carlos-barcelo-personal` → Implementaciones.
  Registrar ID y URL del despliegue productivo actual y de un
  despliegue productivo exitoso anterior disponible para rollback.
  La revisión del menú no ejecuta el rollback. La URL pública por
  sí sola no acredita que una revisión anterior siga retenida.
- Preparar un realm independiente `uw-mcp-prod`, un usuario dedicado
  y un cliente de código `chatgpt-uw-prod` con PKCE S256, callback
  exacto de ChatGPT y solo `uw:read` como ámbito MCP. Preparar una
  credencial confidencial distinta para introspección y un enlace
  local de solo lectura al sitio correcto. Separar persistencia y
  credenciales de las de staging. Verificar coincidencia exacta
  de emisor, audiencia, sujeto y cliente. Crear secretos solo en
  el entorno administrativo autorizado. La rama no contiene valores.
- La primera opción de red usa el host CMS existente, sin DNS nuevo.
  En origen, definir ubicaciones exactas para `/mcp/chatgpt` y
  `/.well-known/oauth-protected-resource/mcp/chatgpt`. Ubicar
  el realm en un prefijo aislado y permitir explícitamente el
  descubrimiento, el flujo OIDC y sus recursos; conservar cerrados
  administración de Keycloak, realm master y el MCP nativo.
  Revisar con el administrador qué rutas exactas quedarían fuera
  del login interactivo de Access. Solo el endpoint MCP debe
  aceptar el Bearer propio del recurso. Mantener la política del
  panel y el rechazo por defecto en el resto del host. Confirmar
  el diseño con una prueba aislada y autorización antes de aplicar
  cualquier excepción de Access.

#### Desactivación y vuelta atrás

Conservar la configuración anterior y establecer una vía de
desactivación inmediata: poner `chatgpt_mcp.enabled=false` en el
config privado, cerrar las rutas específicas que se hubieran
habilitado, recargar el servicio afectado y revocar la concesión
productiva. Verificar que el MCP deja de responder a tokens válidos,
que el panel sigue protegido por Access y que la portada pública
sigue disponible. Volver al árbol anterior si falla la versión del
CMS. Restaurar SQLite solo ante una incidencia de datos y con la
copia verificada. Usar el rollback de Pages únicamente si la web
estática se vio afectada. La primera prueba MCP no ejecuta Wrangler.

### Reanudación del 2 de diciembre de 2026

La revisión de código `f9dcf91` seguía en la rama de integración
y `main` estaba en `6eea7c7`. GitHub mostraba el PR #1 del publicador
genérico abierto y ningún PR MCP abierto. La consulta autenticada
al complemento original devolvió el borrador sintético del
laboratorio con URL localhost. Eso confirma que el recorrido
de lectura de staging seguía operativo. No se repitió el ensayo
de caducidad y revocación del 25 de noviembre.

Sigue pendiente la comprobación administrativa de la revisión
instalada, origen y restauración aislada de una copia reciente,
despliegues productivos de Pages y provisión OAuth exclusiva de
producción. El perfil publicado está probado con datos sintéticos.
No hay evidencia de que se haya activado o validado en producción
y esta revisión no lo despliega.

#### Evidencia de Cloudflare Pages del 2 de diciembre de 2026

El panel del proyecto `carlos-barcelo-personal` muestra como Production
activo `44cb2476` en la rama `main`. El despliegue productivo exitoso
inmediatamente anterior y aún listado es `00fb5df1`, candidato principal
de retorno. El despliegue `5e76f5ba` también sigue listado como Production
exitoso. Los valores son los prefijos visibles en las URLs de despliegue;
el UUID completo se puede consultar en Details si se usa la API.

El panel indica implementaciones automáticas en pausa. La captura
identifica los candidatos de rollback. No se ejecutó ningún rollback y
no se comprobó el menú de acciones del despliegue.

#### Restauración aislada de la copia productiva del 2 de diciembre

Contabo sirvió Universal Web 0.5.1 desde `/var/www/universal-web`,
con esquema declarado 15. `app/core.php` y `app/bootstrap.php`
coincidieron byte a byte con la release instalada 0.5.1. El árbol
activo carecía de Git, por lo que esta comprobación no identifica
un commit de toda la instalación.

- Copia R2 `2026-12-02_03-00-01`. El monitor registró éxito a las
  03:00:09 CET. `rclone check --download` verificó los tres objetos
  sin diferencias. La configuración recuperada coincidió con el
  archivo activo sin cargarlo ni mostrarlo.
- Ensayo en directorio privado: `restore=OK source_schema=15
  target_schema=15 sqlite=OK media=OK theme=OK`. El tema se tomó
  del árbol activo, ya que el conjunto R2 de tres objetos no lo
  incluye. No se arrancó el CMS recuperado ni se escribió en producción.
  Conservar una copia independiente del tema para un rollback completo.

Quedan por confirmar la opción de rollback de `00fb5df1` en Pages
y la provisión y validación del OAuth exclusivo de producción. Esta
comprobación no activa el MCP.

#### Preparación del retorno y de OAuth productivo

El preflight `ops/contabo/mcp-production-preflight.sh` crea una copia
privada del tema activo fuera del árbol web, la compara contra el
origen y registra SHA-256. También informa del estado de Nginx y
PHP-FPM y comprueba extensiones en PHP CLI. No lee la configuración
privada ni modifica servicios. Conservar su salida y archivo junto
a la referencia de la copia R2 restaurada. El instalador de la
candidata y esta comprobación son operaciones separadas.

Configuración prevista para la primera prueba, con valores a
provisionar durante la preparación administrativa:

| Campo | Valor previsto |
| --- | --- |
| `enabled` | `false` hasta autorizar la activación |
| `host` | `cms.carlosbarcelo.es` |
| `issuer` | URL HTTPS exacta que anuncie el realm exclusivo `uw-mcp-prod` |
| `introspection_url` | Endpoint HTTPS de introspección de ese realm |
| `introspection_id` / `introspection_secret` | Cliente confidencial propio y secreto privado; la audiencia del token debe incluir el recurso MCP y el cliente de introspección |
| `client_id` | `chatgpt-uw-prod`, código de autorización con PKCE S256 y callback exacto de ChatGPT |
| `subject` | ID del usuario dedicado del realm productivo |
| `site_slug` / `token_id` | Sitio seleccionado y enlace local OAuth a un token `read` vigente, de un editor de ese sitio |
| `published_catalog` | `true` |
| `drafts_enabled` / `draft_media_enabled` | `false` |

La configuración productiva real, las políticas Access y el
endpoint no se han aplicado. Antes de activar, confirmar en una
prueba privada que el realm anuncia emisor y PKCE correctos, el
cliente pide solo `uw:read` como ámbito editorial y el catálogo
solo devuelve las cuatro operaciones autorizadas. Probar que
`/admin/` y las rutas privadas siguen bajo Access y que tanto
el origen como Cloudflare rechazan rutas no permitidas. No
aplicar una excepción general al host.

El 2 de diciembre, el administrador ejecutó el preflight `b5a8bdf`
en Contabo. El archivo `theme.tar.gz` del tema activo se comparó
con el origen y pasó la comprobación SHA-256. Se conservó en un
directorio privado fuera del árbol web. Nginx y PHP-FPM estaban
activos. PHP CLI 8.3.6 tenía cURL, PDO SQLite y mbstring.
El resultado complementa la copia R2 `2026-12-02_03-00-01`.
Quedan pendientes la identidad OAuth y su recorrido HTTPS de
producción, y la confirmación visual de la acción de rollback
de Pages para `00fb5df1`.

#### Confirmación del punto de retorno en Pages

El administrador confirmó que el menú de `00fb5df1` ofrece
**Rollback to this deployment**. El despliegue activo observado
es `44cb2476`. La opción se verificó visualmente y no se ejecutó.
Con esta comprobación, la restauración aislada de R2 y el archivo
independiente del tema, queda documentada la evidencia de retorno
previa a la prueba.

Para preparar OAuth, provisionar primero la instancia privada de
Keycloak productivo con persistencia independiente y el realm
`uw-mcp-prod`. Crear allí el usuario dedicado, el cliente
`chatgpt-uw-prod` y la credencial de introspección, sin reutilizar
identidades de staging. Confirmar la URI exacta de retorno antes
de habilitar el flujo de autorización. Conservar el servidor MCP
productivo desactivado y la configuración candidata fuera del
árbol servido durante esa preparación.

#### OAuth de producción preparado y probado en privado

El 2 de diciembre se creó PostgreSQL 16 `uwmcp`, ligado a
`127.0.0.1:55432`, y la base y rol `uw_keycloak_prod`.
Keycloak 26.8.2 usa esa base y una unidad separada, con
`PrivateTmp=true` y listener en loopback en el puerto 8280.
El realm `uw-mcp-prod` y el ámbito `uw:read` ya existen.
El usuario dedicado y los clientes de ChatGPT e introspección
siguen deshabilitados. El administrador de arranque es temporal.

En Contabo, la revisión `2ab5acd` del ensayo HTTPS privado
pasó Nginx, los metadatos RFC 8414 y OIDC, el emisor exacto y
PKCE S256. El proxy temporal devolvió 404 para el panel, el realm
master, el MCP nativo, el MCP de ChatGPT y la URL de SQLite.
El resultado acredita el proxy en loopback. La prueba no abrió
rutas en Cloudflare, no conectó ChatGPT a producción y no probó
un token del usuario productivo.

Antes de la primera conexión real, registrar la URI de retorno
exacta de ChatGPT, configurar la audiencia y el enlace local de
solo lectura, y validar el trayecto HTTPS externo con autorización
de activación. Comprobar el 401 sin token, las cuatro herramientas
del catálogo y el rechazo de borradores y escritura. Antes de
conectar ChatGPT, comprobar que el panel y las rutas privadas
siguen bajo Cloudflare Access. La prueba puede detenerse cerrando
las rutas MCP, deshabilitando el endpoint y revocando el cliente
de prueba. No se requiere cambiar DNS, Pages ni el publicador.

#### Activación de origen del catálogo publicado

El 2 de diciembre, Contabo validó la activación `70c1b96`: metadatos
404 antes de habilitar, 200 con solo `uw:read` después y MCP 401
sin token. El instalador conservó la configuración anterior de Nginx.
El catálogo pasó con una copia aislada de SQLite productiva. El vínculo
local de solo lectura usa la fila 2 y no cambió `site_publish`.

#### Lectura de producción desde ChatGPT

El 2 de diciembre de 2026 ChatGPT mostró la cuenta OAuth conectada al
servidor `https://cms.carlosbarcelo.es/mcp/chatgpt`. Tras cargar las
herramientas, la sesión expuso `page_list`, `page_get`, `post_list` y
`post_get`. La llamada autenticada a `post_list` con límite 20 devolvió
un único artículo publicado, «Mi camino hacia la dirección de
automatización: mucho más que tecnología», con ruta
`/blog/mi-camino-direccion-automatizacion` en la web pública
`https://carlosbarcelo.es`. El estado publicado lo impone el perfil del
servidor. El esquema de la herramienta no pide el parámetro `status`.

Antes de conectar, las comprobaciones externas devolvieron 401 sin
token al MCP, 200 a los metadatos OAuth y OIDC, y redirección de
Cloudflare Access para `/admin/` y el descubrimiento del realm
`master`. Esta prueba de extremo a extremo valida una lectura
autenticada. Las pruebas de exclusión de borradores y escritura
corresponden al catálogo probado con la copia aislada de SQLite, y la
caducidad y revocación reales al ensayo con credenciales desechables
de staging.

### Preparación de la fase de borradores reales

Estado al 2 de diciembre de 2026. La fase está en preparación. El
endpoint productivo fija `published_catalog=true`,
`drafts_enabled=false` y `draft_media_enabled=false`. Además, el
servidor fuerza el catálogo publicado fuera del laboratorio y el
servicio de escritura solo acepta el sitio de ensayo. Mantener esos
controles en el endpoint activo.

#### Alcance propuesto para el piloto

- Preparar un perfil MCP separado con cliente OAuth, usuario, audiencia,
  vínculo local e interruptor de activación propios. Conservar
  `uw:read` en el catálogo actual. El perfil nuevo exige
  `uw:drafts:write` además de `uw:read` para crear y editar.
  Probar que los tokens de ambos perfiles no son intercambiables.
- Empezar con artículos creados por el perfil piloto. Permitir
  consultarlos por ID y editar título, cuerpo y SEO mediante una lista
  cerrada de campos. Identificar su procedencia en SQLite y comprobar
  sitio, procedencia, estado de borrador, fecha nula y ausencia de
  publicación previa dentro de la misma transacción de escritura.
  No incluir edición de páginas, cambios de estado, adjuntos ni
  eliminación.
- Exigir una revisión esperada al editar para detectar cambios
  concurrentes. Diseñar la creación con una clave de idempotencia
  ligada al sitio y al cliente para que un reintento no duplique
  el borrador. Auditar operación, ID, actor, revisión y campos
  modificados sin guardar secretos ni el cuerpo del borrador en el log.
- Revisar y, si procede, publicar los artículos desde el CMS protegido
  por Cloudflare Access bajo el flujo editorial habitual.

#### Pruebas requeridas antes de solicitar la activación

1. Ejecutar el perfil candidato sobre SQLite aislada con datos
   sintéticos, esquema 15 y publicación externa desconectada. Comprobar
   creación, consulta y edición SEO, reintento de creación, conflicto de
   revisión y rollback de una transacción fallida.
2. Probar rechazos con token de lectura, token de staging, token
   caducado o revocado y token con audiencia incorrecta. Comprobar
   también el rechazo de cambios de estado, borrados, adjuntos,
   artículos publicados, programados o publicados en el pasado,
   borradores ajenos al piloto y accesos a otro sitio.
3. Comparar las filas publicadas, `site_publish`, la actividad del
   publicador y el despliegue activo de Pages antes y después. Verificar
   integridad SQLite, claves foráneas y auditoría de las escrituras
   permitidas. Confirmar que el complemento de lectura conserva sus
   cuatro operaciones y que Access sigue protegiendo el panel.
4. Ensayar el apagado independiente del perfil candidato y el rechazo
   de sus credenciales tras la revocación. Probar la recuperación de los
   borradores afectados en una copia aislada. El apagado debe conservar
   los borradores para revisión en el CMS. Una restauración completa
   de SQLite es una operación separada que requiere autorización.

La apertura de rutas para el perfil nuevo, la emisión de credenciales
productivas de escritura y la primera prueba que escriba un borrador
real requieren autorización expresa. La documentación de esta fase
no activa el perfil ni modifica el publicador.

#### Candidata aislada y comprobaciones

La rama `ops/chatgpt-mcp-integration` incluye el módulo
`app/mcp-draft-pilot.php`, un router de ensayo limitado a loopback y
una base de ejemplo independiente de staging. No se ha añadido una
ruta al controlador del CMS ni al endpoint productivo de lectura.
Las únicas herramientas del piloto son `draft_create`, `draft_get`
y `draft_update`.

- La clave de creación identifica una solicitud en el ámbito de sitio y
  cliente. Un reintento con los mismos datos devuelve ese borrador y su
  revisión actual. Con datos distintos se rechaza. Si un operador
  elimina el borrador por otra vía, la clave queda consumida.
- El control de revisión cubre las ediciones del CMS sobre borradores
  propios, incluso dentro del mismo segundo. La marca de publicación no
  se borra al devolver la entrada a borrador. SQLite serializa cambios,
  comprobaciones y auditoría en una transacción.
- El SEO editable incluye título, descripción y `noindex`. Se conservan
  los campos omitidos, y se rechazan parámetros de publicación, fechas,
  multimedia, páginas y otras herramientas. El perfil permite leer
  exclusivamente sus propios borradores.
- La auditoría SQLite registra creación, edición y reintentos con actor,
  ID, revisión y nombres de campos. Las consultas y los rechazos quedan
  en el registro del proceso, sin cuerpos, secretos ni tokens.

Desde una copia desprendida de la rama en un entorno de staging,
`bash tests/mcp-draft-pilot.sh /usr/bin/php8.3` ejecuta la suite con una
base temporal y un servidor HTTP en loopback. GitHub Actions ejecuta
esa misma suite sin red externa durante las pruebas. Comprueba la
integridad de SQLite y las claves foráneas, recupera una copia aislada
del borrador y compara artículos ajenos, páginas y filas de
`site_publish`. La prueba del interruptor verifica HTTP 404 antes
de habilitar, HTTP 200 para los metadatos cuando está habilitado,
HTTP 401 sin token y HTTP 404 tras deshabilitar.

La ejecución [46963897423](https://github.com/DaddyCharlieSpain/universal-web/actions/runs/46963897423)
del commit `786af1489e7cf4eade38c8b2067a8cc3807e6f6a` terminó
correctamente en PHP 8.3.6. El job registró las comprobaciones de
permisos, concurrencia, reintentos, rollback, revocación del vínculo,
publicador, SQLite y apagado HTTP. Fue el único workflow del commit y
la prueba se ejecutó en un espacio de red con solo loopback. Las filas
del publicador sintético coincidieron antes y después. El historial de
despliegues del panel de Cloudflare Pages está pendiente de verificación
con una sesión autenticada.

#### Comprobación pendiente con un cliente real de staging

La suite usa respuestas de introspección sintéticas para probar el
filtro de autorización y revoca un vínculo real en la base temporal.
El ensayo de caducidad y revocación que se hizo para el catálogo de
lectura figura en su sección. Para validar el trayecto HTTPS del
**nuevo perfil** se necesita el acceso administrativo de staging:

1. Preparar en el realm `uw-mcp-staging` el cliente confidencial
   `chatgpt-uw-draft-pilot-staging`, un usuario desechable y el cliente
   de introspección con ID
   `https://mcp-staging.carlosbarcelo.es/mcp/draft-pilot`. Adjuntar
   `uw:read` y `uw:drafts:write` al cliente piloto únicamente.
   Requerir Authorization Code con PKCE S256 y una URI de retorno
   exacta, sin habilitar los flujos implícito, de contraseña ni de
   cuentas de servicio para el cliente de ChatGPT. Configurar como
   audiencia el recurso del piloto y confirmar que aparece también
   en la introspección. Dejar los clientes existentes intactos.
2. En un checkout separado, instalar datos sintéticos en un directorio
   temporal `uw-mcp-pilot.XXXXXXXX/data`. Aplicar
   `ops/contabo/mcp-draft-pilot.sql` únicamente a esa SQLite con claves
   foráneas activas. Crear ahí una identidad CMS dedicada de rol editor
   sin contraseña utilizable y un vínculo de nombre exacto
   `MCP OAuth draft pilot staging`, ámbito local `read` y hash sin
   secreto de acceso nativo asociado. Rellenar el ejemplo de
   configuración privado con ese ID, el `sub` desechable y el secreto
   de introspección. El permiso de escritura lo concede el ámbito
   OAuth validado por el perfil.
3. Servir el router en loopback con `UW_MCP_PILOT_HOME` y `UW_DATA`
   apuntando a la carpeta temporal y su subdirectorio `data`. Si
   se usa ChatGPT, configurar en el proxy de staging únicamente las
   rutas exactas del recurso y sus metadatos, manteniendo el origen
   TLS y el host de staging. Verificar los metadatos y el rechazo
   de un token del perfil de lectura. Por el perfil nuevo, crear
   un artículo sintético, consultarlo y editarlo con su revisión.
4. Revocar la sesión o el vínculo exclusivamente del piloto y
   comprobar el rechazo con el token anterior. Comprobar que la
   credencial de lectura sigue operativa. Retirar el marcador
   `enabled`, comprobar HTTP 404, retirar el proxy temporal y
   eliminar la identidad y los clientes desechables o desactivarlos
   si se conservan para trazabilidad. Registrar códigos, revisiones
   e IDs de auditoría, sin credenciales.

#### Desactivación y recuperación

Retirar primero el marcador `enabled` de la instancia del piloto y
cerrar sus rutas exclusivas. Revocar el vínculo local del piloto
verificando conjuntamente su ID, nombre y sitio. Deshabilitar solo
su cliente OAuth y terminar sus sesiones. Conservar SQLite y las
filas de procedencia, claves y revisiones. Si una petición ya había
entrado en la transacción, esperar su conclusión y revisar la auditoría
antes de declarar cerrado el incidente.

Para recuperar contenido, hacer una copia consistente de SQLite con
su API de backup o `VACUUM INTO`, preservarla fuera del árbol
servido y validar `integrity_check` y `foreign_key_check`.
Inspeccionar el borrador y su historial en esa copia. Si hace falta
corregir un cambio con el piloto todavía disponible, recuperar título,
Markdown y SEO mediante una edición con la revisión vigente. Si está
desactivado, preparar la recuperación puntual en una copia y revisarla
con el operador del CMS antes de aplicarla. Una restauración completa
de producción requiere autorización propia. No se debe reponer una
fila de procedencia por ID si el borrador fue borrado o si el ID
puede haberse reutilizado.

#### Primera escritura real controlada, pendiente de autorización

1. Cerrar la comprobación real del cliente OAuth de staging y el
   registro de Pages. Preparar la entrada HTTPS de producción del
   piloto en un proceso y ruta separados, inicialmente cerrados. Su
   configuración deberá fijar emisor, audiencia, cliente y sitio
   productivos del piloto, y denegar las credenciales de staging y
   del catálogo productivo. El router de ensayo actual solo acepta
   staging. Validar la candidata correspondiente sobre una copia
   aislada con la versión activa del CMS.
2. Con autorización, preparar una copia consistente reciente, anotar
   el ID y la hora del último despliegue de producción en Pages, y
   tomar una referencia de las filas publicadas y del estado del
   publicador. Mantener el panel bajo Cloudflare Access y el
   complemento vigente con su catálogo de solo lectura.
3. Habilitar únicamente el perfil nuevo y conectarlo con una identidad
   dedicada. Crear un único borrador acordado con una clave fija.
   Consultar por ID, confirmar que está en `draft` y que su fecha de
   publicación es nula, y verificar la revisión 1, el resultado y la
   auditoría sin editar el borrador durante esta primera prueba.
   Reutilizar la clave original si se pierde la respuesta a la creación.
4. Contrastar las filas publicadas, el estado del publicador y el
   despliegue de Pages contra la referencia. Desactivar y revocar el
   perfil piloto al terminar la ventana, incluso si hay un fallo.
   Mantener el borrador para revisión en el CMS conforme al flujo
   editorial habitual.

#### Cierre externo del 2 de diciembre de 2026

El complemento productivo de ChatGPT expuso exclusivamente
`page_list`, `page_get`, `post_list` y `post_get`. La consulta
autenticada `post_list` con límite 1 devolvió el registro publicado
`mi-camino-direccion-automatizacion`. Se repitió la misma consulta
tras el ensayo completo de staging y el catálogo productivo devolvió
el mismo artículo. La sesión de ChatGPT seguía exponiendo únicamente
las cuatro herramientas de lectura.

El script `ops/contabo/mcp-draft-pilot-oauth.py` del commit
`612760f609afbdc7e5dc5b499a6277cc53d76dc7` prepara el ensayo desde Contabo. La
comprobación local de sintaxis y el intercambio OAuth simulado
pasaron antes de ejecutar el ensayo con Keycloak real.

El primer ensayo en Contabo del 2 de diciembre terminó a las
20:42:53 UTC con `HTTPError` antes de registrar el intercambio de
código. Keycloak eliminó correctamente el usuario y ambos clientes
desechables. El estado HTTP del fallo inicial es desconocido. La
revisión `68bbf983c599293d0142f333a7bab35321df09c8` canaliza el intercambio PKCE por el
listener de staging en loopback con el host y esquema HTTPS
habituales, conserva la introspección HTTPS externa del piloto y
registra el código HTTP de cada paso sin exponer cuerpos ni secretos.
La prueba local con respuestas sintéticas verificó la cookie de sesión,
el estado de retorno y el verificador S256.

El segundo ensayo, commit `68bbf98`, confirmó en Contabo a las
20:46:40 UTC del 2 de diciembre el intercambio S256 HTTP 200 y
la introspección HTTPS HTTP 200 con token activo, audiencia,
ámbitos e identidad válidos. La creación autenticada devolvió
HTTP 200 para el borrador sintético 1 y el evento de auditoría 6.
Las filas publicadas y el publicador de la fixture no cambiaron.
La orden administrativa de cierre falló antes de comprobar el
rechazo del token. Los tres objetos temporales se eliminaron.
La revisión `c6284caa16f11991e799c0bf05c6124a962ad429` identifica la única
sesión del usuario de prueba y usa el endpoint de borrado por ID
de sesión. Verifica después que el usuario no tiene sesiones
y comprueba el rechazo del mismo token antes de que expire.

El ensayo completo con esa revisión se ejecutó el 2 de diciembre de
2026 entre 20:49:43 y 20:50:01 UTC. Estas son las comprobaciones del
operador de Contabo:

| Paso | Resultado |
| --- | --- |
| Código de autorización PKCE S256 | HTTP 200 |
| Introspección HTTPS | HTTP 200, `active=true`, audiencia, ámbitos e identidad correctos |
| Primera escritura sintética | HTTP 200, borrador 1, auditoría 6 |
| Aislamiento de contenido | Filas publicadas y publicador de la fixture sin cambios |
| Revocación por ID de la sesión desechable | Sesión eliminada |
| Introspección del mismo token revocado | HTTP 200, `active=false` |
| Reutilización del token en el piloto antes de caducar | HTTP 401, sin cambios en la fixture |
| Desactivación del piloto en staging | HTTP 404 |
| Limpieza | Usuario y dos clientes desechables eliminados. Resultado global `OK` |

El ensayo usa una SQLite sintética nueva,
dos clientes y un usuario desechables del realm de staging.
El inicio de sesión administrativo usa la cuenta de staging
en el endpoint local habitual. Toda operación administrativa
sobre clientes, ámbitos y usuarios queda fijada a
`uw-mcp-staging`. Aborta ante IDs de cliente existentes y
retira únicamente los objetos que ha creado. Los datos
privados de prueba permanecen en memoria o en un directorio
temporal con permisos privados.

El ensayo registra el intercambio de código con PKCE S256,
la audiencia y los ámbitos devueltos por introspección, una única
creación sintética auditada, el cierre de sesión y el rechazo
HTTP 401 antes de que caduque el token. Después verifica HTTP 404
al apagar el piloto y retira los objetos temporales.

El historial de Cloudflare Pages se revisó el 2 de diciembre de
2026 en el proyecto `carlos-barcelo-personal`. El despliegue
productivo activo era `e4886e7b-f757-4b23-82d0-274a3be29a89`,
con estado `success` y registro de despliegue a las
`2026-12-02T18:47:05.824561Z`. Pages muestra
`DaddyCharlieSpain/Personal`, rama `main`, como origen. Ese
despliegue precede a la primera ejecución del piloto en GitHub
Actions, iniciada después de las 20:26 UTC. No aparecían
despliegues posteriores en el historial consultado. El menú del
despliegue productivo anterior,
`44cb2476-61d5-4f2b-9dc8-72fa52364ad3`, ofrecía «Revertir a esta
implementación». La opción se verificó sin ejecutar el rollback.

#### Secuencia de la primera escritura autorizada

El ensayo de staging y la comprobación de Pages están registrados.
La ejecución de esta secuencia requiere autorización productiva expresa. El router de ensayo bloquea
producción. La candidata productiva debe prepararse y pasar sus
pruebas privadas antes de ejecutar el paso 1.

1. Con la ruta de escritura cerrada, apuntar la candidata a la
   versión verificada del CMS y aplicar la migración del piloto en
   una copia consistente. Anotar revisión de código, copia SQLite,
   estado del publicador, hash de filas publicadas, despliegue activo
   de Pages y estado de Access. Verificar 404 para la ruta cerrada.
   Preparar el mecanismo independiente de cierre y su revocación
   sin afectar al complemento de lectura.
2. En la ventana autorizada, aplicar la migración revisada y
   habilitar solo la ruta y los metadatos exactos del nuevo perfil.
   Verificar 401 sin token, rechazo del token del catálogo de lectura
   y catálogo exacto `draft_create`, `draft_get`, `draft_update`
   con la identidad exclusiva. Verificar Access en el panel.
3. Enviar **solo** `draft_create`, una vez, con el título y Markdown
   acordados, `seo.noindex=true` y una clave aleatoria de 16 a 80
   caracteres registrada antes de solicitar la creación. Obtener
   el ID y exigir revisión 1. Si se pierde la respuesta, usar los
   mismos campos y la misma clave para recuperar el resultado.
4. Consultar con `draft_get` por ID. En SQLite con apertura
   `mode=ro`, verificar `status='draft'`, `published_at IS NULL`,
   revisión 1 y un único evento de creación con el mismo ID.
   Contrastar título, Markdown y SEO con la solicitud. Verificar
   que filas publicadas, estado del publicador y despliegue de Pages
   coinciden con la referencia.
5. Ante cualquier fallo, detener las solicitudes. Retirar el
   marcador, cerrar por completo las rutas del piloto, revocar el
   vínculo local por ID, nombre y sitio, y terminar las sesiones
   únicamente de ese cliente. Verificar 404 y que el catálogo de
   lectura sigue funcionando. Hacer el mismo cierre al terminar la
   prueba aunque sea satisfactoria. Preservar el borrador y la
   auditoría. Una eventual restauración requiere autorización
   separada.
