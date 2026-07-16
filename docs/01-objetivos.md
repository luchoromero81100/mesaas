# 01 — Objetivos y alcance

## Visión

Que cualquier restaurante pueda ofrecer una experiencia de mesa digital sin hardware propio
ni app descargable: el cliente escanea un QR (o acerca el celular a un tag NFC) pegado en la mesa,
se abre la mesa en el sistema, pide desde su navegador, pide la cuenta y paga online.
El personal recibe todo en tiempo real.

Se vende como SaaS a múltiples restaurantes (multi-tenant desde el día uno).

## Problema que resuelve

- El cliente espera para que lo atiendan, para pedir y para pagar. Tres esperas evitables.
- El restaurante pierde rotación de mesas y carga a los mozos con viajes innecesarios.
- Las soluciones existentes requieren hardware propietario, apps nativas o comisiones altas por transacción.

## Usuarios y roles

| Rol | Quién es | Qué hace |
|---|---|---|
| **Cliente** (sin cuenta) | Comensal en la mesa | Escanea QR/NFC → abre mesa → ve menú → pide → pide la cuenta → paga. Sin registro ni descarga. |
| **Waiter** (mesero) | Personal de piso, con login | Ve sus mesas asignadas, recibe notificaciones push (mesa abierta, pedido nuevo, cuenta pedida), actualiza estados de pedidos. |
| **Admin** (dueño / caja) | Responsable del local, con login | Dashboard en vivo de todas las mesas, gestiona menú, mesas, meseros y asignaciones, ve pagos y reportes. |
| **Superadmin** (nosotros) | Operador de la plataforma | Da de alta restaurantes manualmente, carga credenciales de Mercado Pago del restaurante, gestiona suscripciones. |

## Alcance del MVP (v1)

Incluye el ciclo completo:

1. Apertura de mesa vía QR/NFC (URL única por mesa, sin login del cliente)
2. Notificación en tiempo real a mesero asignado y a caja
3. Menú digital y pedidos desde el navegador del cliente
4. Estados de pedido visibles para el cliente (enviado → en preparación → entregado)
5. Pedir la cuenta y pagar online con Mercado Pago (cuenta MP propia de cada restaurante)
6. Cierre automático de la mesa al confirmarse el pago (con opción de cierre manual: pago en efectivo/POS)
7. Panel de mesero (PWA instalable, con Web Push)
8. Panel de admin/caja (dashboard en vivo + ABM de menú, mesas y personal)
9. Panel superadmin mínimo (alta manual de restaurantes y credenciales)

## Fuera de alcance del MVP

- Split de pagos / comisión por transacción (el modelo es suscripción fija)
- Onboarding self-service de restaurantes
- Integración con sistemas POS o de facturación electrónica (DGI)
- Propinas, división de cuenta entre comensales, reservas
- Multi-idioma (solo español por ahora)

Anotar ideas de estas features en `05-tasks.md` sección "Backlog futuro" si surgen, pero no implementarlas.

## Modelo de negocio

- **Suscripción fija mensual por restaurante.** No cobramos % de transacción.
- Consecuencia técnica: **no** se usa el modo marketplace/split de Mercado Pago.
  Cada restaurante conecta su propia cuenta de MP y recibe el 100% de sus cobros.
- El alta de restaurantes la hace el superadmin a mano (cargando credenciales MP del cliente).
- El cobro de la suscripción queda fuera del sistema en v1 (facturación manual); automatizarlo es fase futura.

## Criterios de éxito del MVP

- Un cliente puede completar el ciclo escanear → pedir → pagar en menos de 3 minutos sin ayuda.
- La notificación de mesa abierta llega al celular del mesero en menos de 5 segundos, incluso con la PWA en segundo plano.
- Un restaurante nuevo puede quedar operativo (mesas + menú + staff cargados) en menos de 1 hora de trabajo del superadmin.
- Cero fugas de datos entre tenants (verificado con tests de RLS).
