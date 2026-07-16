import { describe, expect, it } from 'vitest';
import {
  canPlaceOrder,
  formatPriceUYU,
  isOrderStatus,
  isSessionClosed,
  isTableSessionStatus,
  ORDER_STATUSES,
  TABLE_SESSION_STATUSES,
} from './index';

describe('canPlaceOrder', () => {
  it('permite pedir con sesión open u ordering', () => {
    expect(canPlaceOrder('open')).toBe(true);
    expect(canPlaceOrder('ordering')).toBe(true);
  });

  it('bloquea pedir con bill_requested, paid o closed (F3)', () => {
    expect(canPlaceOrder('bill_requested')).toBe(false);
    expect(canPlaceOrder('paid')).toBe(false);
    expect(canPlaceOrder('closed')).toBe(false);
  });
});

describe('isSessionClosed', () => {
  it('solo paid y closed cuentan como sesión terminada', () => {
    expect(isSessionClosed('paid')).toBe(true);
    expect(isSessionClosed('closed')).toBe(true);
    expect(isSessionClosed('open')).toBe(false);
    expect(isSessionClosed('bill_requested')).toBe(false);
  });
});

describe('type guards de estados', () => {
  it('reconoce todos los estados válidos', () => {
    for (const status of TABLE_SESSION_STATUSES) {
      expect(isTableSessionStatus(status)).toBe(true);
    }
    for (const status of ORDER_STATUSES) {
      expect(isOrderStatus(status)).toBe(true);
    }
  });

  it('rechaza valores inválidos', () => {
    expect(isTableSessionStatus('fulfillment')).toBe(false);
    expect(isTableSessionStatus(null)).toBe(false);
    expect(isOrderStatus(42)).toBe(false);
    expect(isOrderStatus('open')).toBe(false);
  });
});

describe('formatPriceUYU', () => {
  it('usa separador de miles local y símbolo de peso', () => {
    // Intl puede usar espacio no separable; lo normalizamos para el assert.
    const formatted = formatPriceUYU(1234).replace(/ /g, ' ');
    expect(formatted).toContain('1.234');
    expect(formatted).toContain('$');
  });

  it('mantiene hasta dos decimales', () => {
    const formatted = formatPriceUYU(99.5).replace(/ /g, ' ');
    expect(formatted).toContain('99,5');
  });
});
