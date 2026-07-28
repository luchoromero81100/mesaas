# 03 — Features (especificación funcional)

Cada feature indica: comportamiento esperado, actores y criterios de aceptación (CA).
Los estados y nombres de campos son los definidos en `02-arquitectura.md`.

## F1 — Apertura de mesa (QR/NFC)

El cliente escanea el QR o acerca el celular al tag NFC (ambos apuntan a la misma URL `/t/{qr_token}`).

- Si la mesa no tiene sesión abierta: se crea una y el cliente ve pantalla "Mesa abierta, ya le avisamos al mozo" con acceso al menú.
- Si ya hay sesión abierta: el cliente se suma a esa sesión (mismo carrito/cuenta de mesa).
- Si el token es inválido o la mesa está inactiva: pantalla de error amable con nombre del restaurante si es identificable.

**CA**: sesión creada en < 2s; evento notificado a mesero y caja; dos celulares en la misma mesa comparten sesión; token inválido no crea nada.

## F2 — Menú digital

- Categorías ordenables, ítems con nombre, descripción, precio y foto opcional.
- Ítems marcados `is_available = false` se muestran como "agotado" (no ocultos) o se ocultan según config simple del admin (v1: mostrarlos deshabilitados).
- El ABM **archiva, no borra**: "eliminar" un plato le pone `archived_at` y lo saca del menú del comensal, pero sigue listado en el panel para restaurarlo cuando el admin quiera. Son dos cosas distintas y la UI tiene que decirlo así: *agotado* = hoy no hay (se muestra tachado/deshabilitado), *archivado* = ya no lo vendemos (desaparece de la carta).
- El menú es público por restaurante (no requiere sesión para verse, sí para pedir).

**CA**: cambios del admin se reflejan sin redeploy; precios siempre en UYU con formato local.

## F3 — Pedidos del cliente

- Carrito local por dispositivo; al confirmar se crea `order` con sus `order_items` (precio snapshot).
- El cliente puede agregar notas por ítem ("sin cebolla").
- Puede hacer múltiples pedidos durante la sesión (ronda de bebidas, luego comida...).
- Ve el estado de cada pedido en vivo: `sent → preparing → delivered`.

**CA**: pedido llega a mesero/caja en < 3s; el cliente ve el cambio de estado sin refrescar; no se puede pedir con sesión `bill_requested`, `paid` o `closed`.

## F4 — Notificaciones al staff

Eventos que notifican: mesa abierta, pedido nuevo, cuenta pedida, pago aprobado.

- Mesero: push al celular (PWA) **solo de sus mesas asignadas** + lista en vivo en su panel.
- Caja/admin: dashboard en vivo con sonido; push opcional.
- Cada notificación deep-linkea a la mesa/pedido correspondiente.

**CA**: push llega con la app en segundo plano (Android e iOS con PWA instalada); mesero no recibe eventos de mesas ajenas.

## F5 — Cuenta y pago

- Botón "Pedir la cuenta" → sesión pasa a `bill_requested`, notifica al staff, y el cliente ve el detalle consolidado de todos los pedidos de la sesión.
- Botón "Pagar con Mercado Pago" → redirect a Checkout Pro del restaurante → al aprobarse, webhook cierra la sesión y el cliente ve pantalla de éxito.
- Alternativa: staff marca pago manual (efectivo/POS) y cierra la sesión. Va por la RPC `register_manual_payment` y es idempotente: tocar dos veces no cobra dos veces.
- Si el pago falla o se cancela, la sesión queda en `bill_requested` y puede reintentar.

**CA**: el monto cobrado coincide con `session_total()` de la sesión — suma de `qty × unit_price` de los pedidos **no cancelados** (un pedido cancelado no se cobra); webhook idempotente; una sesión no puede tener dos pagos aprobados; la mesa queda disponible para nueva sesión tras el cierre.

## F6 — Panel de mesero (PWA staff, rol waiter)

- Login (email + password, Supabase Auth).
- Lista de mesas asignadas con estado en vivo (libre / abierta / con pedido pendiente / cuenta pedida).
- Detalle de mesa: pedidos y sus ítems, botones para avanzar estado (`preparing`, `delivered`), marcar pago manual, cerrar sesión de mesa.
- Onboarding de push: pedir permiso y registrar suscripción; instrucciones de instalación en iOS.

**CA**: mesero solo ve/opera sus mesas; cambios de estado impactan al cliente en vivo.

## F7 — Panel de admin / caja (PWA staff, rol admin)

- Dashboard en vivo: grilla de todas las mesas del local con estado y tiempo transcurrido, con sonido ante eventos.
- ABM de menú (categorías e ítems, disponibilidad, precios, fotos).
- ABM de mesas: crear, activar/desactivar, regenerar `qr_token`, **descargar QR imprimible** (PNG/PDF con logo y número de mesa).
- ABM de meseros y asignación mesero ↔ mesas.
- Historial: sesiones cerradas, pedidos y pagos, con filtros por fecha. Totales del día.

**CA**: regenerar un QR invalida el anterior de inmediato; el QR descargado escanea correctamente a la URL de la mesa.

## F8 — Panel superadmin (interno, mínimo)

- Alta de restaurante: nombre, slug, credenciales MP (se guardan encriptadas), estado de suscripción.
- Crear el primer usuario admin del restaurante.
- Activar/suspender tenant (suspendido: sus URLs muestran "servicio no disponible").

**CA**: solo accesible con rol superadmin; las credenciales MP nunca se muestran de vuelta completas (solo últimos 4 caracteres).

## Matriz evento → notificación

| Evento | Cliente | Waiter asignado | Caja/Admin |
|---|---|---|---|
| Mesa abierta | pantalla de confirmación | push + panel | dashboard + sonido |
| Pedido nuevo | estado en vivo | push + panel | dashboard + sonido |
| Estado de pedido cambia | estado en vivo | panel | dashboard |
| Cuenta pedida | detalle de cuenta | push + panel | dashboard + sonido |
| Pago aprobado | pantalla de éxito | push + panel | dashboard + sonido |
| Cierre manual | pantalla de sesión cerrada | panel | dashboard |
