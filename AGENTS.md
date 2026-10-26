# AGENTS.md

## Structure

Two independent packages plus a root-level eval/gate harness.

- `frontend/` — Vite + React + TS (ESM). Own `package.json`, `node_modules`, configs. App entry: `frontend/src/main.tsx`.
- `backend/` — Node + Express (CommonJS). Own `package.json`. Entry: `backend/server.js`.
- Root — orchestration only (`package.json` with eval/test scripts). No app code.

## Commands

Run from root:
- `npm run verify:hardening` — gate tests + hardening evals. Run before any deploy-related change.
- `npm run test:gate` — `node --test` regression suite in `tests/gate/`.
- `npm run eval:hardening` — static-analysis checks in `evals/hardening/`.

Run from `frontend/`:
- `npm run dev` — Vite dev server.
- `npm run build` — `tsc -b && vite build`.
- `npm run lint:oxlint` — Oxlint with the anti-slop plugin. (The `npm run lint` script references eslint, which is not installed; use `lint:oxlint` instead.)

Run from `backend/`:
- `npm start` — `node server.js`.
- `npm run serve` — nodemon.

## Hardening checks are brittle — read this before moving files

`evals/hardening/checks.mjs` asserts on file contents via `String.includes` and `fs.readFileSync` with hardcoded relative paths (e.g. `'frontend/src/App.tsx'`, `'backend/server.js'`, `'backend/config/clerk.js'`). Any file move, rename, or string rewording that these checks key on will break `verify:hardening`. If you move or rename files, update `checks.mjs` in the same change. The gate test in `tests/gate/` imports from `evals/`, so the two stay in sync.

Invariants enforced by the hardening checks (do not break these):
- `backend/server.js`: `GET /health` registered before `authenticateToken` middleware, which is registered before `app.use('/', routes)`. No legacy `requireAuth()` must remain.
- `backend/middleware/auth.js`: uses `@clerk/express` `requireAuth` for authentication.
- `backend/routes/index.js`: exposes `GET /services` and `POST /services`, filters all queries by `user_id` from `getAuth(req).userId` (clerk-express 1.7.x uses `req.auth()` as a function — `req.auth.userId` property access is deprecated).
- `frontend/src/App.tsx`: keeps `ClerkTokenSync` component calling `setTokenGetter` and rendering `<ClerkTokenSync />`.
- `frontend/src/lib/axios.ts`: uses `setTokenGetter`/`tokenGetter` pattern for auth (no localStorage).
- `frontend/.env.example` and `backend/.env.example` must exist.
- `frontend/vercel.json`: SPA rewrite to `/index.html`, install command with `--include=dev`, build command `vite build`.
- `render.yaml`: `rootDir: backend`, `healthCheckPath: /health`, `autoDeployTrigger: commit`.
- `.gitignore`: ignores `.env`, `.env.*`, `backend/.env`.

## Anti-slop Oxlint plugin

Vendored at `frontend/tools/oxlint/anti-slop/` (15 rules, all at `"error"`). Configured in `frontend/oxlint.config.ts`. Depends on `@oxlint/plugins` (devDep in `frontend/package.json`). The plugin source is TypeScript; Oxlint loads it via type-stripping (Node >= 22.18 / 20.19 or >= 24). When fixing findings, do not suppress rules or weaken severity — use `SAFETY:` comments, `as const`, `satisfies`, or boundary parsing per the rule messages.

## Environment

- `frontend/.env` — `VITE_CLERK_PUBLISHABLE_KEY`, `VITE_API_URL` (defaults to `http://localhost:9000`). Examples in `frontend/.env.example`.
- `backend/.env` — `PORT=9000`, `CLERK_SECRET_KEY`, `CLERK_PUBLISHABLE_KEY`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_KEY`. Examples in `backend/.env.example`.
- Supabase migrations live in `supabase/migrations/` (0001–0003). `supabase/backfill_user_id.sql` is a manual one-off script — never auto-applied. Migration 0003 creates the `invoices` Storage bucket for logo uploads.

## Deployment

Frontend → Vercel (root directory `frontend/`, config in `frontend/vercel.json`).
Backend → Render (root directory `backend/`, config in root `render.yaml`).
Full guide: `docs/deployment.md`.

## Known pre-existing issues (not caused by recent changes)

- `frontend/` `eslint` is not installed; the `lint` script is dead. Use `lint:oxlint`.
- `braces@3.0.3` (transitive via tailwindcss 3.x → chokidar/micromatch) is flagged by OSV as CVE-2026-93687. No patched release exists; it only processes developer-controlled glob patterns at build time. Revisit when a fix ships or when migrating to Tailwind 4.
- `postcss-selector-parser` is pinned to `^7.1.7` via `overrides` in `frontend/package.json` (postcss-nested nominally wants ^6); verify the build after touching Tailwind/PostCSS config.

## Existing instruction files

- `.github/copilot-instructions.md` — Karpathy behavioral guidelines (alwaysApply). Surgical changes, simplicity first, goal-driven execution.
- `.github/skills/julien-guidelines/SKILL.md` — high-intensity shipping protocol: every feature ships with tests + evals, deterministic-over-latent-space, measurable outcomes.

## Conventions

- Backend is CommonJS (`require`); frontend is ESM (`"type": "module"`, Vite).
- Frontend alias `@/` → `frontend/src/` (configured in both `vite.config.ts` and `tsconfig.json`).
- No CI workflows. The `verify:hardening` gate is the only automated check — run it locally before considering work done.
