import { describe, expect, it } from 'vitest';
import { canPlaceOrder, isSessionClosed } from '@mesa/shared';

// Smoke test del scaffolding: valida que la app resuelve @mesa/shared
// desde el workspace (linking de pnpm + transformación TS de Vite).
describe('apps/client — smoke', () => {
  it('resuelve @mesa/shared desde el workspace', () => {
    expect(canPlaceOrder('open')).toBe(true);
    expect(isSessionClosed('closed')).toBe(true);
  });
});
