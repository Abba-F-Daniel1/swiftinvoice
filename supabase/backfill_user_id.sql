-- Backfill user_id on existing data and fix invoice dates.
--
-- This is a MANUAL operational script, not a migration — it deliberately
-- lives outside supabase/migrations/ so `supabase db push` can never apply
-- it automatically. Run it in the Supabase SQL Editor (or psql) AFTER
-- migration 0003, BEFORE the app starts serving traffic again.
--
-- STEP 1: Replace YOUR_CLERK_USER_ID with your actual Clerk user ID
-- (Clerk Dashboard → Users → your user → copy the ID, e.g. user_xxx...).
-- Run this file as-is and every existing row becomes owned by a literal
-- 'YOUR_CLERK_USER_ID' — invisible to all users, including you.
--
-- Context: The original production DB had no user_id columns. Migration 0003
-- added them as nullable text, so all existing rows have user_id = NULL.
-- The backend filters every query by user_id (req.auth.userId), so NULL
-- rows are invisible. This backfill assigns ownership of existing data to a
-- single Clerk user so the migrated rows become visible.

UPDATE public.clients  SET user_id = 'YOUR_CLERK_USER_ID' WHERE user_id IS NULL;
UPDATE public.invoices SET user_id = 'YOUR_CLERK_USER_ID' WHERE user_id IS NULL;
UPDATE public.services SET user_id = 'YOUR_CLERK_USER_ID' WHERE user_id IS NULL;

-- The date column was added in 0003 with DEFAULT now(), so all existing
-- invoices got the migration timestamp instead of their real created_at
-- date. Restore the original dates. This must run before new invoices are
-- created — it rewrites the date of every row.
UPDATE public.invoices SET date = created_at;

-- Now that every row is owned, enforce tenancy at the database level.
-- These will fail if any rows remain unowned — fix them before re-running.
ALTER TABLE public.clients  ALTER COLUMN user_id SET NOT NULL;
ALTER TABLE public.services ALTER COLUMN user_id SET NOT NULL;
ALTER TABLE public.invoices ALTER COLUMN user_id SET NOT NULL;
