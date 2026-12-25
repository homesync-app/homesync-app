# Privacidad y Seguridad de los datos en Play (diciembre 2026)

La política publicada (mayo 2026) y la sección "Seguridad de los datos" de Play no coinciden con lo que hace la app. Este documento trae las respuestas para el formulario; el borrador de la política está en `privacy-policy.html`.

## Qué falta hoy

| Dónde | Dice | Lo que hace la app |
|---|---|---|
| Política | MercadoPago procesa los pagos | Cobra Google Play, con RevenueCat |
| Política | No recopila fotos | Fotos de tickets (Gemini) y de avatares (OpenAI) |
| Política | Proveedores: Supabase, Firebase, MercadoPago | También Gemini, OpenAI, PostHog, RevenueCat y Resend |
| Política | Solo mayores de 18 | El modo Familia tiene perfiles de hijas e hijos |
| Play | Nombre, email, ID, interacciones, fallos y diagnósticos | Faltan las filas marcadas abajo |

## Respuestas para el formulario

Datos cifrados en tránsito: **sí**. Se puede pedir la eliminación: **sí**, desde Ajustes o por correo.

| Tipo de dato | ¿Se recopila? | Obligatorio | Para qué | ¿Falta hoy? |
|---|---|---|---|---|
| Nombre, email, ID de usuario | Sí | Sí | Funciones de la app, gestión de la cuenta | |
| Otra información financiera (gastos, ingresos, metas) | Sí | No | Funciones de la app | **Falta** |
| Historial de compras (Premium) | Sí | No | Funciones de la app | **Falta** |
| Fotos (tickets y avatares) | Sí | No | Funciones de la app | **Falta** |
| Otros mensajes en la app (notas) | Sí | No | Funciones de la app | **Falta** |
| Otro contenido generado por usuarios (tareas, compras, comentarios) | Sí | No | Funciones de la app | **Falta** |
| Interacciones con la app | Sí | Sí | Estadísticas | |
| Registros de fallos y diagnósticos | Sí | Sí | Estadísticas, funciones de la app | |
| ID de dispositivo u otros (notificaciones, estadísticas) | Sí | Sí | Funciones de la app, estadísticas | **Falta** |

**¿Se comparten datos?** Para Play, enviarlos a un proveedor que los procesa por cuenta tuya no es "compartir". "No se comparten" se sostiene mientras todos los de la lista actúen así: confirmalo en las condiciones de Gemini y OpenAI para el plan que usás. En particular, el plan gratuito de Gemini puede usar el contenido para mejorar sus productos.

## Lo que tenés que decidir: menores

El modo Familia admite hijas e hijos, pero la política dice 18+. Hay dos caminos:

1. **Público de 13 años o más.** Es lo más simple. La política dice que un adulto administra el hogar y autoriza a quienes tienen entre 13 y 17. El modo Familia no debería invitar a sumar con cuenta propia a menores de 13.
2. **Incluir menores de 13.** Entran en juego las políticas de Familias de Play: consentimiento de los padres y límites a las estadísticas. Conviene una consulta legal antes.

La sección 8 del borrador queda marcada hasta que elijas. Este texto no reemplaza una revisión legal.

## Orden para publicar

1. Elegir el punto anterior y completar la sección 8 y la fecha.
2. Publicar primero la migración `20261225123000`, la función `delete-custom-avatar` y la versión de la app que la usa. Recién ahí es cierto que al eliminar la cuenta se borran los avatares y el correo de los comentarios.
3. Subir la política a `homesync-app/homesync-privacy` y avisar dentro de la app: la política actual promete 7 días de anticipación.
4. Actualizar el formulario de Play Console → Contenido de la app → Seguridad de los datos.
