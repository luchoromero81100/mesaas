/// <reference types="vite/client" />

// Tipado de las variables de entorno expuestas al bundle (prefijo VITE_).
// Los valores se configuran en `.env.local` (ver `.env.example` en la raíz).
interface ImportMetaEnv {
  readonly VITE_SUPABASE_URL: string;
  readonly VITE_SUPABASE_ANON_KEY: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
