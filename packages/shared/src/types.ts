// Tipos de dominio de Mesa SaaS.
// Fuente de verdad: docs/02-arquitectura.md (sección "Modelo de datos").
//
// Convención: los campos replican los nombres snake_case de las columnas
// de Postgres, así los rows que devuelve Supabase se tipan sin mapeos
// intermedios. El schema definitivo (tipos SQL, constraints) lo define
// db-architect en sus migraciones; si algo diverge, se ajusta acá.

/** Valor JSON serializable (payloads de eventos, etc.). */
export type Json = string | number | boolean | null | { [key: string]: Json } | Json[];

// ── Roles ────────────────────────────────────────────────────────────

/** Roles del personal de un restaurante (viajan en app_metadata del JWT de Supabase Auth). */
export const STAFF_ROLES = ['admin', 'waiter'] as const;
export type StaffRole = (typeof STAFF_ROLES)[number];

/** Todos los roles de la plataforma. `superadmin` somos nosotros (operación del SaaS). */
export type AppRole = 'superadmin' | StaffRole;

// ── Estados (uniones cerradas, ver docs/02-arquitectura.md) ──────────

export const SUBSCRIPTION_STATUSES = ['active', 'suspended'] as const;
export type SubscriptionStatus = (typeof SUBSCRIPTION_STATUSES)[number];

export const TABLE_SESSION_STATUSES = [
  'open',
  'ordering',
  'bill_requested',
  'paid',
  'closed',
] as const;
export type TableSessionStatus = (typeof TABLE_SESSION_STATUSES)[number];

export const ORDER_STATUSES = ['sent', 'preparing', 'delivered', 'cancelled'] as const;
export type OrderStatus = (typeof ORDER_STATUSES)[number];

export const PAYMENT_STATUSES = ['pending', 'approved', 'rejected'] as const;
export type PaymentStatus = (typeof PAYMENT_STATUSES)[number];

export const PAYMENT_METHODS = ['mp', 'cash', 'pos'] as const;
export type PaymentMethod = (typeof PAYMENT_METHODS)[number];

// ── Entidades ────────────────────────────────────────────────────────

export interface Restaurant {
  id: string;
  name: string;
  slug: string;
  /**
   * Public key de Mercado Pago del tenant (no sensible).
   * El `mp_access_token` encriptado NO se tipa acá a propósito: nunca sale
   * del server (solo lo desencriptan las Edge Functions con service_role).
   */
  mp_public_key: string | null;
  subscription_status: SubscriptionStatus;
  logo_url: string | null;
  primary_color: string | null;
  created_at: string;
}

/** Sucursal. En v1 puede haber una sola por restaurante. */
export interface Branch {
  id: string;
  restaurant_id: string;
  name: string;
  address: string | null;
}

/** Perfil de usuario staff. `id` = auth.users.id de Supabase. */
export interface UserProfile {
  id: string;
  restaurant_id: string;
  role: StaffRole;
  display_name: string;
}

export interface Table {
  id: string;
  restaurant_id: string;
  /** Null si se borró la sucursal (FK con `on delete set null (branch_id)`). */
  branch_id: string | null;
  number: number;
  /** Token del QR/NFC de la mesa. Regenerable por el admin (invalida el anterior). */
  qr_token: string;
  is_active: boolean;
}

/** Asignación mesero ↔ mesa. */
export interface WaiterTable {
  restaurant_id: string;
  waiter_id: string;
  table_id: string;
}

/** Sesión de mesa: una visita de clientes a una mesa. */
export interface TableSession {
  id: string;
  restaurant_id: string;
  table_id: string;
  status: TableSessionStatus;
  opened_at: string;
  closed_at: string | null;
}

export interface MenuCategory {
  id: string;
  restaurant_id: string;
  name: string;
  sort_order: number;
  is_active: boolean;
}

export interface MenuItem {
  id: string;
  restaurant_id: string;
  category_id: string;
  name: string;
  description: string | null;
  /** Precio en UYU. La precisión final en DB la define db-architect. */
  price: number;
  image_url: string | null;
  /** "Hoy no hay": el plato SE MUESTRA al comensal marcado como agotado (F2). */
  is_available: boolean;
  /**
   * "Ya no lo vendemos": null = activo; con fecha = archivado (desaparece de la
   * carta del comensal, el staff lo sigue viendo para restaurarlo).
   * No confundir con `is_available`.
   */
  archived_at: string | null;
}

export interface Order {
  id: string;
  restaurant_id: string;
  table_session_id: string;
  status: OrderStatus;
  created_at: string;
}

export interface OrderItem {
  id: string;
  order_id: string;
  menu_item_id: string;
  qty: number;
  /** Snapshot del nombre al momento de pedir: renombrar un plato no reescribe tickets históricos. */
  item_name: string;
  /** Snapshot del precio al momento de pedir: cambiar el menú no altera pedidos pasados. */
  unit_price: number;
  notes: string | null;
}

export interface Payment {
  id: string;
  restaurant_id: string;
  table_session_id: string;
  /** ID del pago en Mercado Pago. Null para pagos manuales (cash/pos). Único: garantiza idempotencia del webhook. */
  mp_payment_id: string | null;
  amount: number;
  status: PaymentStatus;
  method: PaymentMethod;
  created_at: string;
}

/** Suscripción Web Push (VAPID) de un usuario staff. */
export interface PushSubscriptionRecord {
  id: string;
  restaurant_id: string;
  user_id: string;
  endpoint: string;
  keys_p256dh: string;
  keys_auth: string;
  created_at: string;
}

/** Registro de auditoría de eventos por sesión. */
export interface EventLog {
  id: string;
  restaurant_id: string;
  table_session_id: string | null;
  type: string;
  payload: Json;
  created_at: string;
}

// ── JWT de sesión de mesa ────────────────────────────────────────────

/**
 * Claims mínimos del JWT de sesión de mesa que emite la Edge Function
 * `open-session` y que el comensal manda en cada request posterior.
 * Se valida server-side junto con el status de la sesión.
 */
export interface TableSessionJwtClaims {
  session_id: string;
  restaurant_id: string;
  table_id: string;
  /** Expiración unix en segundos (~4h desde la apertura). */
  exp: number;
}
