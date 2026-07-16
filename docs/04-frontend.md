# 04 — Frontend

## Skill obligatorio: `impeccable`

Todo trabajo de UI (layouts, componentes, pantallas, estados, microinteracciones) debe hacerse
**usando el skill `impeccable`**. Antes de diseñar o modificar cualquier pantalla, el agente de
frontend carga el skill y sigue sus lineamientos de calidad visual. No se acepta UI "de template":
cada pantalla se diseña con intención, jerarquía tipográfica clara y estados completos
(loading / vacío / error / éxito). Si el skill no está disponible en el entorno, frenar y avisar
en lugar de improvisar.

## Dos aplicaciones

### `apps/client` — PWA del comensal

- **Mobile-first extremo**: se usa una sola vez, parado o sentado en un bar, con una mano, quizás con mala conexión. Cero fricción: sin registro, sin descarga, sin tutorial.
- Rutas: `/t/{qr_token}` (entrada), menú, carrito, estado de pedidos, cuenta, resultado de pago.
- Debe cargar rápido: bundle mínimo, imágenes de menú lazy y optimizadas, skeleton states.
- Branding por tenant liviano: nombre, logo y color primario del restaurante (config en DB). La estructura visual es común a todos.
- Textos en español rioplatense, tono cercano ("Pedí la cuenta", "Ya le avisamos al mozo").
- Persistir el JWT de sesión de mesa en storage local para sobrevivir refrescos.

### `apps/staff` — PWA del personal (waiter + admin)

- **Instalable** (manifest + service worker): requisito para Web Push en iOS. Incluir pantalla de onboarding que detecte iOS sin instalar y muestre los pasos ("Compartir → Agregar a inicio").
- Post-login se enruta por rol: waiter → sus mesas; admin → dashboard + gestión.
- Diseño denso pero legible: el mesero mira 3 segundos entre mesa y mesa; la caja lo tiene abierto todo el turno.
- Feedback sonoro y visual fuerte ante eventos nuevos (badge, highlight, sonido en caja).
- El dashboard de caja debe funcionar bien también en tablet/desktop (grilla responsive).

## Lineamientos comunes

- React + Vite + TypeScript + Tailwind. Componentes compartidos y tipos de dominio en `packages/shared`.
- TanStack Query para server state; suscripciones Supabase Realtime invalidan/actualizan queries.
- Accesibilidad base: contraste AA, targets táctiles ≥ 44px, focus visible, `aria-live` para estados que cambian solos.
- Manejo explícito de reconexión: si se corta Realtime, refetch al reconectar (el cliente no puede quedarse viendo un estado viejo).
- Nada de estado global innecesario: server state en Query, UI state local.
- Testing: Vitest + Testing Library para lógica de componentes críticos (carrito, cuenta, flujos de estado).
