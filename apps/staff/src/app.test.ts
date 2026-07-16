import { describe, expect, it } from 'vitest';
import { isOrderStatus, STAFF_ROLES } from '@mesa/shared';

// Smoke test del scaffolding: valida que la app resuelve @mesa/shared
// desde el workspace (linking de pnpm + transformación TS de Vite).
describe('apps/staff — smoke', () => {
  it('resuelve @mesa/shared desde el workspace', () => {
    expect(isOrderStatus('sent')).toBe(true);
    expect(STAFF_ROLES).toContain('waiter');
  });
});
