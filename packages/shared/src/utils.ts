import {
  ORDER_STATUSES,
  TABLE_SESSION_STATUSES,
  type OrderStatus,
  type TableSessionStatus,
} from './types';

/** Type guard: ¿el valor es un estado válido de sesión de mesa? */
export function isTableSessionStatus(value: unknown): value is TableSessionStatus {
  return (
    typeof value === 'string' && (TABLE_SESSION_STATUSES as readonly string[]).includes(value)
  );
}

/** Type guard: ¿el valor es un estado válido de pedido? */
export function isOrderStatus(value: unknown): value is OrderStatus {
  return typeof value === 'string' && (ORDER_STATUSES as readonly string[]).includes(value);
}

/**
 * ¿La sesión admite nuevos pedidos?
 * Regla de docs/03-features.md (F3): no se puede pedir con sesión
 * `bill_requested`, `paid` ni `closed`.
 */
export function canPlaceOrder(status: TableSessionStatus): boolean {
  return status === 'open' || status === 'ordering';
}

/** ¿La sesión ya terminó? (el JWT de mesa deja de ser válido). */
export function isSessionClosed(status: TableSessionStatus): boolean {
  return status === 'paid' || status === 'closed';
}

/**
 * Formatea un precio en pesos uruguayos con formato local.
 * Regla de docs/03-features.md (F2): precios siempre en UYU con formato local.
 */
export function formatPriceUYU(amount: number): string {
  return new Intl.NumberFormat('es-UY', {
    style: 'currency',
    currency: 'UYU',
    minimumFractionDigits: 0,
    maximumFractionDigits: 2,
  }).format(amount);
}
