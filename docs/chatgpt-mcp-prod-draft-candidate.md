# Candidata privada del piloto MCP de borradores

## Alcance y resultados

Rama `ops/chatgpt-mcp-prod-draft-candidate`. Candidata fijada en
`78b6997b567876b8578d4627b3521b2c157469f4`. El endpoint de escritura
tiene rutas propias y se prepara fuera del árbol activo del CMS.
La configuración de ejemplo está deshabilitada y carece de credenciales.
No se ha instalado en Contabo. La identidad y el ámbito de escritura
productivos todavía no se han provisionado.

- La [ejecución 46968845162](https://github.com/DaddyCharlieSpain/universal-web/actions/runs/46968845162)
  verificó la configuración de producción y la migración con una SQLite
  sintética de esquema 15, además de la regresión del módulo compartido con
  staging. El cambio posterior de FastCGI fija el archivo a una ruta de
  release inmutable y mantiene el mismo código PHP, SQL y pruebas de la
  candidata.
- Los controles de prueba cubren identidad, audiencia, ámbito y vínculo
  local separados, procedencia de los borradores, solicitudes simultáneas,
  reintentos, actualización parcial, historial de publicación, auditoría
  y recuperación. Se comparan las filas originales, las páginas y el
  publicador. La prueba usa PHP 8.3 y carece de salida de red.
- El 2 de diciembre se reconfirmó en Cloudflare Pages que
  `carlos-barcelo-personal` tiene activo `e4886e7b-f757-4b23-82d0-274a3be29a89`
  y que `44cb2476-61d5-4f2b-9dc8-72fa52364ad3` ofrece
  **Revertir a esta implementación**. El despliegue actual consta como
  exitoso desde las `18:47:05 UTC`. La revisión del panel fue de lectura.
- El ensayo real OAuth de staging, incluida la revocación, ya está
  [documentado](chatgpt-mcp.md#cierre-externo-del-2-de-diciembre-de-2026).
  No se volvió a emitir un token de staging.

## Ensayo privado en Contabo

El operador ejecutó el ensayo el 2 de diciembre de 2026 con el commit
fijado `78b6997b567876b8578d4627b3521b2c157469f4`. La salida fue:

| Comprobación | Resultado |
| --- | --- |
| Ruta activa | `/var/www/universal-web` |
| Versión y esquema | Universal Web 0.5.1, SQLite 15 |
| Huella SHA-256 del manifiesto de `app/` | `feb619ee962bfaa2901b704f98ef58992b03a1ae344bfd86ebdfcf1cb18957ae` |
| Comparación con `/opt/universal-web/releases/0.5.1/app` | Coincidencia completa del manifiesto |
| Commit de la instalación activa | Sin metadatos Git disponibles |
| Copia SQLite inicial | `production_copy=OK sqlite=OK foreign_keys=OK schema=15` |
| PHP de la candidata | Sintaxis válida en bootstrap, módulo, endpoint, configuración de ejemplo y suite |
| Datos originales de la copia | Artículos y filas del publicador intactos |
| Pruebas sobre la copia migrada | Permisos, concurrencia, reintentos, rollback, revocación local, auditoría, publicador, integridad y recuperación superados |
| Resultado | `prod_draft_private_check=OK migration=COPY_ONLY controls=OK recovery=OK` |

La huella identifica el árbol de aplicación desplegado observado. El
ensayo no permite atribuirle un commit Git original concreto. La prueba
ejecutó escrituras sintéticas exclusivamente dentro de la copia.


En el host, ejecutar `ops/contabo/mcp-prod-draft-private-check.sh` desde
un checkout desprendido de la candidata, como operador sin privilegios
dentro de un espacio de red aislado. Usar `sudo unshare --net runuser -u
"$(id -un)" -- bash ruta/al/script`. El ensayo:

1. Resuelve la ruta activa del CMS e imprime la versión y esquema
   declarados, el SHA-256 del manifiesto del árbol `app/`, la igualdad con
   el árbol de la release instalada 0.5.1 y el commit Git cuando existe.
   En una instalación sin metadatos Git, el manifiesto identifica el
   árbol activo y el commit original solo puede atribuirse si se dispone
   de un manifiesto de referencia coincidente.
2. Abre la base activa en modo `ro` y la copia con la API de backup de
   SQLite. Aplica la migración y crea exclusivamente fixtures sintéticas
   en la copia, sin importar la configuración privada. Comprueba esquema,
   integridad, referencias y que el original del snapshot conserva
   íntegros todos sus artículos y el publicador. Borra la copia temporal
   al salir. Solo emite resultados de comprobación y huellas de código.
3. Comprueba que conflictos, reintentos, fallos de auditoría y recuperación
   se comportan como en la prueba aislada. El resultado exigido es
   `prod_draft_private_check=OK migration=COPY_ONLY controls=OK recovery=OK`.

La migración `mcp-draft-pilot.sql` es aditiva y transaccional. En la
candidata se mantiene el esquema base 15. La transacción crea una tabla
de procedencia con clave de idempotencia por sitio y cliente, y un
disparador de revisión para los artículos asociados. Una publicación
queda registrada aunque el artículo vuelva después a borrador. El
borrado del artículo por el CMS conserva la clave usada. El endpoint
productivo verifica la presencia de ambos objetos y arranca con la
migración automática desactivada.

## Configuración privada preparada

| Elemento | Valor |
| --- | --- |
| Host | `cms.carlosbarcelo.es` |
| Recurso y audiencia del piloto | `https://cms.carlosbarcelo.es/mcp/draft-pilot` |
| Metadatos de recurso | `/.well-known/oauth-protected-resource/mcp/draft-pilot` |
| Emisor | `https://cms.carlosbarcelo.es/oidc-prod/realms/uw-mcp-prod` |
| Cliente OAuth dedicado | `chatgpt-uw-draft-pilot-prod` |
| Introspector dedicado | ID igual a la URL exacta del recurso |
| Ámbitos exigidos | `uw:read` y `uw:drafts:pilot` |
| Identidad | Usuario específico del piloto. Control por `sub`, emisor, cliente y audiencia |
| Vínculo local | `MCP OAuth draft pilot production`, sitio `carlos-barcelo-serrabona`, editor dedicado, ámbito local `read` |
| Configuración y cierre | `/etc/universal-web-mcp-draft-pilot/config.php` habilitado y marcador `enabled` presentes simultáneamente |

El futuro cliente confidencial usará Authorization Code con PKCE S256.
Configurar la URI de retorno exacta que muestre ChatGPT y denegar flujo
implícito, contraseña directa y cuentas de servicio para ese cliente.
Asignar la audiencia tanto al token como a la introspección. El perfil
rechaza la configuración del catálogo de lectura, el ámbito de
escritura de staging y cualquier otra combinación de emisor, cliente,
sitio o recurso. El vínculo CMS es independiente y no ha de tener token
nativo utilizable. Un usuario o cliente ya asociado a lectura se conserva
fuera de esta operación.

## Secuencia de despliegue y reversión. Pendiente de autorización

1. **Fijar y verificar la release.** Obtener autorización expresa para
   instalar. Acordar la huella activa de `app/` y el commit de candidata
   que haya pasado el ensayo en la copia real. Si la huella cambia,
   detenerse y repetir la comprobación sobre la revisión activa. Crear
   un respaldo SQLite consistente y verificar integridad, claves y esquema.
   Anotar el historial productivo de Pages, el estado del publicador y
   los hashes de filas publicadas. Preparar una copia de los archivos
   exactos de configuración de Nginx afectados.
2. **Instalar cerrada.** Extraer el commit fijado con `git archive` a un
   directorio temporal del mismo sistema de archivos. Comprobar archivos
   y permisos y mover ese directorio mediante renombrado atómico a
   `/opt/universal-web-mcp-draft-pilot/releases/<commit>`. El destino
   debe ser nuevo y controlado por root. Crear la configuración privada
   con permiso de lectura solo para root y el grupo del pool de PHP.
   Mantener `enabled=false` y el marcador ausente. Preparar los dos
   includes de Nginx a partir de los ejemplos y sustituir
   `__PILOT_COMMIT__` por el hash verificado. Validar sintaxis en una
   configuración temporal antes de instalar el include por renombrado.
   Ejecutar `nginx -t` antes de recargar. Si falla, reponer el archivo
   anterior sin recargar la configuración fallida.
3. **Probar el cierre y el aislamiento.** Verificar que ambas rutas
   devuelven 404 en el origen y que el MCP de lectura sigue respondiendo
   y el panel sigue protegido por Cloudflare Access. Si Access exige
   autenticación antes de la ruta nueva, detenerse y resolver el alcance
   con autorización separada. No cambiar el panel, el publicador, Pages
   ni la configuración del perfil de lectura para continuar.
4. **Preparar la apertura.** Solo en una ventana autorizada, aplicar la
   migración transaccional al SQLite productivo tras confirmar su ruta y
   que coinciden las comprobaciones previas. Provisionar las identidades
   y el vínculo dedicados cuando se autorice la emisión. Rellenar el
   ejemplo en un fichero temporal privado y activar la configuración
   mediante renombrado. Mantener el marcador ausente durante esos pasos.
   Crear el marcador también por renombrado en el mismo directorio
   como último paso. Comprobar HTTP 401 sin token, rechazo de
   credenciales del catálogo y lista exacta de las herramientas del
   piloto. Esta validación no necesita escribir contenido.
5. **Primera escritura.** Solicitar autorización específica antes de
   llamar a `draft_create`. Con ella, enviar una sola solicitud con
   clave fija, `noindex=true` y contenido acordado. Verificar por
   `draft_get` y SQLite de solo lectura el ID, `draft`,
   `published_at IS NULL`, revisión 1 y un único evento de creación.
   Verificar de nuevo las filas publicadas, el publicador y Pages.
6. **Revertir de forma independiente.** Retirar el marcador primero.
   Volver a consultar ambas rutas y comprobar el rechazo de acceso.
   Revocar el vínculo local del piloto y las sesiones de su cliente
   dedicado. Retirar solo su include, validar sintaxis y recargar Nginx.
   Confirmar estado del lector y del panel. Si hay una petición en
   curso, esperar su conclusión y reconciliarla con la auditoría.
   Conservar la tabla y el disparador aditivos y los datos del piloto.
   La reversión operativa no restaura el SQLite completo ni ejecuta un
   rollback de Pages. Una restauración de datos requiere una decisión
   separada y una referencia de las escrituras posteriores.

## Instalación cerrada autorizada

La revisión `9b2d4269c11aab1d0552daaf334747dbf7ebfdd2` proporciona el instalador
`ops/contabo/mcp-prod-draft-install-closed.sh`. Recibe un archivo
`git archive` de la candidata validada, verifica el identificador de
commit y la huella de la aplicación activa, e instala únicamente una
release inmutable, la configuración privada deshabilitada y las dos
ubicaciones exactas en Nginx. Comprueba 404 para el piloto y sus
metadatos en el origen, compara antes y después los metadatos de
lectura y verifica su 401 anónimo, además de comparar el estado
anónimo del panel y comprobar que el piloto queda cerrado también
desde el acceso público. El instalador conserva la copia anterior
de Nginx y la repone si falla una comprobación.

La instalación cerrada no aplica la migración ni crea identidades,
credenciales o borradores. La ejecución en Contabo se registra a continuación.

El primer intento no pasó la línea base del lector. La consulta de
metadatos en el origen devolvió HTTP 500 antes de validar o cambiar
Nginx y antes de instalar los archivos del piloto. La consulta
autenticada posterior de `post_list` desde ChatGPT también devolvió
un error interno. El instalador abortó antes de modificar el host.

El diagnóstico del origen identificó `SQLITE_CANTOPEN` (código
SQLite 14) en `app/core.php:67`. El usuario de PHP-FPM
`www-data` tenía lectura y escritura sobre la base principal,
pero carecía de acceso a los archivos `-wal` y `-shm`. Tras el
ajuste de permisos autorizado sobre esos dos archivos, los
metadatos devolvieron HTTP 200 y el MCP rechazó una petición
anónima con HTTP 401. Una consulta autenticada `post_list`
desde ChatGPT devolvió el artículo publicado esperado. La línea
base de lectura quedó restablecida y la instalación cerrada
se verificó de nuevo al instalar la misma candidata validada.

### Resultado de la instalación cerrada en Contabo

La candidata `78b6997b567876b8578d4627b3521b2c157469f4` quedó
instalada con su configuración deshabilitada y sin marcador de
activación. Nginx validó la sintaxis antes y después de instalar las
ubicaciones exactas, y PHP validó el endpoint y su configuración.

| Comprobación | Resultado |
| --- | --- |
| Origen, POST del piloto | HTTP 404 |
| Origen, GET de metadatos del piloto | HTTP 404 |
| Acceso público, piloto y metadatos | HTTP 302 en ambas rutas |
| Panel administrativo, acceso anónimo | HTTP 302 antes y después |
| Metadatos y respuesta anónima del lector en el origen | `reader=UNCHANGED` |
| Lectura autenticada posterior desde ChatGPT | `post_list` devolvió `mi-camino-direccion-automatizacion` |
| Respaldo de Nginx en Contabo | `/root/uw-mcp-draft-closed.i1G3H8AK` |

La instalación no aplicó la migración ni emitió credenciales de
escritura. El marcador permanece ausente.

## Riesgos pendientes

La ruta pública del piloto redirige con HTTP 302. Antes de abrirlo,
confirmar qué capa origina esa redirección y cómo accederán los
clientes autorizados a las dos rutas exactas sin modificar la
protección del panel. Si hace falta un cambio de Access, requiere
autorización separada. También siguen pendientes la aprobación de la
migración productiva y la creación de las identidades y el vínculo
OAuth independientes. Cualquier primera escritura real requiere
autorización específica.
