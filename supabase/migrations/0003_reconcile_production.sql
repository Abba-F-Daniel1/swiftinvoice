-- Migration 0003: Reconcile with production schema
-- The production DB (from db_cluster backup) has NO user_id columns, NO RLS,
-- NO enum type, and NO service_id FK. This migration bridges the gap.
-- Run AFTER 0001 and 0002 if starting fresh, OR standalone against production.

-- 1. Add user_id columns (text, not uuid — Clerk user IDs are opaque strings)
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS user_id text;
ALTER TABLE public.services ADD COLUMN IF NOT EXISTS user_id text;
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS user_id text;

-- 2. Drop the wrong FK constraints from 0001 if they exist (they reference auth.users)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.table_constraints
    WHERE constraint_name = 'clients_user_id_fkey' AND table_name = 'clients'
  ) THEN
    ALTER TABLE public.clients DROP CONSTRAINT clients_user_id_fkey;
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.table_constraints
    WHERE constraint_name = 'services_user_id_fkey' AND table_name = 'services'
  ) THEN
    ALTER TABLE public.services DROP CONSTRAINT services_user_id_fkey;
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.table_constraints
    WHERE constraint_name = 'invoices_user_id_fkey' AND table_name = 'invoices'
  ) THEN
    ALTER TABLE public.invoices DROP CONSTRAINT invoices_user_id_fkey;
  END IF;
END $$;

-- 2a. Remove ALL row-level policies — deny-by-default for non-service roles.
-- Auth is Clerk (not Supabase Auth), so auth.uid() is always NULL and no
-- policy can scope rows per user. The service role key bypasses RLS, so the
-- backend is unaffected; anon/authenticated roles are denied outright.
-- These drops MUST precede the ALTER TYPE below: policies reference the
-- user_id column, and Postgres rejects ALTER TYPE on a column used in a
-- policy definition (SQLSTATE 0A000).
DROP POLICY IF EXISTS "Users can view their own clients" ON public.clients;
DROP POLICY IF EXISTS "Users can insert their own clients" ON public.clients;
DROP POLICY IF EXISTS "Users can update their own clients" ON public.clients;
DROP POLICY IF EXISTS "Users can delete their own clients" ON public.clients;
DROP POLICY IF EXISTS "Users can view their own services" ON public.services;
DROP POLICY IF EXISTS "Users can insert their own services" ON public.services;
DROP POLICY IF EXISTS "Users can update their own services" ON public.services;
DROP POLICY IF EXISTS "Users can delete their own services" ON public.services;
DROP POLICY IF EXISTS "Users can view their own invoices" ON public.invoices;
DROP POLICY IF EXISTS "Users can insert their own invoices" ON public.invoices;
DROP POLICY IF EXISTS "Users can update their own invoices" ON public.invoices;
DROP POLICY IF EXISTS "Users can delete their own invoices" ON public.invoices;
DROP POLICY IF EXISTS "Users can view invoice items through invoices" ON public.invoice_items;
DROP POLICY IF EXISTS "Users can insert invoice items through invoices" ON public.invoice_items;

-- 2b. Fresh-install path: 0001 already created these columns as uuid.
-- Convert them to text so Clerk IDs (e.g. 'user_2abc...') can be stored.
-- Must run after the FK and policy drops above — Postgres rejects ALTER
-- TYPE on a column used in a foreign key or policy definition.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'clients'
      AND column_name = 'user_id' AND data_type = 'uuid'
  ) THEN
    ALTER TABLE public.clients ALTER COLUMN user_id TYPE text USING user_id::text;
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'services'
      AND column_name = 'user_id' AND data_type = 'uuid'
  ) THEN
    ALTER TABLE public.services ALTER COLUMN user_id TYPE text USING user_id::text;
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'invoices'
      AND column_name = 'user_id' AND data_type = 'uuid'
  ) THEN
    ALTER TABLE public.invoices ALTER COLUMN user_id TYPE text USING user_id::text;
  END IF;
END $$;

-- 3. If invoice_status enum doesn't exist (production uses text), create it
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'invoice_status') THEN
    CREATE TYPE invoice_status AS ENUM ('draft', 'sent', 'paid', 'overdue');
  ELSE
    -- Add 'sent' if missing
    IF NOT EXISTS (
      SELECT 1 FROM pg_enum
      WHERE enumlabel = 'sent' AND enumtypid = (SELECT oid FROM pg_type WHERE typname = 'invoice_status')
    ) THEN
      ALTER TYPE invoice_status ADD VALUE 'sent';
    END IF;
  END IF;
END $$;

-- 4. Convert invoices.status from text to enum if it's still text
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'invoices' AND column_name = 'status' AND data_type = 'text'
  ) THEN
    -- Map any 'pending' values to 'sent' before conversion
    UPDATE public.invoices SET status = 'sent' WHERE status = 'pending';
    ALTER TABLE public.invoices
      ALTER COLUMN status TYPE invoice_status
      USING status::invoice_status;
  END IF;
END $$;

-- 5. Add service_name and description to invoice_items if missing
ALTER TABLE public.invoice_items ADD COLUMN IF NOT EXISTS service_name text;
ALTER TABLE public.invoice_items ADD COLUMN IF NOT EXISTS description text;

-- 6. Add total column to invoices if missing
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS total decimal(10,2) DEFAULT 0;

-- 7. Add logo_url to invoices if missing
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS logo_url text;

-- 8. Add date column to invoices if missing
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS date timestamptz DEFAULT now();

-- 9. Create indexes for query performance
CREATE INDEX IF NOT EXISTS idx_clients_user_id ON public.clients(user_id);
CREATE INDEX IF NOT EXISTS idx_services_user_id ON public.services(user_id);
CREATE INDEX IF NOT EXISTS idx_invoices_user_id ON public.invoices(user_id);
CREATE INDEX IF NOT EXISTS idx_invoices_client_id ON public.invoices(client_id);
CREATE INDEX IF NOT EXISTS idx_invoices_status ON public.invoices(status);
CREATE INDEX IF NOT EXISTS idx_invoices_created_at ON public.invoices(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_invoice_items_invoice_id ON public.invoice_items(invoice_id);

-- 10. Drop dead tables
DROP TABLE IF EXISTS public.activities;
DROP TABLE IF EXISTS public.users;

-- 11. Update invoice total trigger (idempotent)
-- On DELETE, NEW is NULL — the invoice id must come from OLD so the total
-- is recomputed when an item is removed.
CREATE OR REPLACE FUNCTION update_invoice_total()
RETURNS TRIGGER AS $$
DECLARE
  target_invoice uuid := COALESCE(NEW.invoice_id, OLD.invoice_id);
BEGIN
  UPDATE invoices
  SET total = (
    SELECT COALESCE(SUM(quantity * rate), 0)
    FROM invoice_items
    WHERE invoice_id = target_invoice
  )
  WHERE id = target_invoice;
  RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS update_invoice_total ON public.invoice_items;
CREATE TRIGGER update_invoice_total
AFTER INSERT OR UPDATE OR DELETE ON public.invoice_items
FOR EACH ROW
EXECUTE FUNCTION update_invoice_total();

-- 12. Enable RLS as defense-in-depth (app-level auth is primary)
ALTER TABLE public.clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.services ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_items ENABLE ROW LEVEL SECURITY;

-- 14. Normalize foreign keys. 0001 used ON DELETE CASCADE everywhere —
-- deleting a client would silently destroy its invoices. Items should die
-- with their invoice; invoices must never die with their client.
ALTER TABLE public.invoice_items DROP CONSTRAINT IF EXISTS invoice_items_invoice_id_fkey;
ALTER TABLE public.invoice_items
  ADD CONSTRAINT invoice_items_invoice_id_fkey
  FOREIGN KEY (invoice_id) REFERENCES public.invoices(id) ON DELETE CASCADE;

ALTER TABLE public.invoices DROP CONSTRAINT IF EXISTS invoices_client_id_fkey;
ALTER TABLE public.invoices
  ADD CONSTRAINT invoices_client_id_fkey
  FOREIGN KEY (client_id) REFERENCES public.clients(id) ON DELETE RESTRICT;

-- 15. Integrity constraints. Orphaned items (invoice_id IS NULL) are
-- unreachable by every query path — remove them before tightening.
DELETE FROM public.invoice_items WHERE invoice_id IS NULL;
ALTER TABLE public.invoice_items ALTER COLUMN invoice_id SET NOT NULL;
ALTER TABLE public.invoices ALTER COLUMN client_id SET NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'invoice_items_quantity_check'
  ) THEN
    ALTER TABLE public.invoice_items
      ADD CONSTRAINT invoice_items_quantity_check CHECK (quantity > 0);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'invoice_items_rate_check'
  ) THEN
    ALTER TABLE public.invoice_items
      ADD CONSTRAINT invoice_items_rate_check CHECK (rate >= 0);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'invoices_total_check'
  ) THEN
    ALTER TABLE public.invoices
      ADD CONSTRAINT invoices_total_check CHECK (total >= 0);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'services_rate_check'
  ) THEN
    ALTER TABLE public.services
      ADD CONSTRAINT services_rate_check CHECK (rate >= 0);
  END IF;
END $$;

-- 16. Storage bucket for invoice logos (public read — URLs are
-- timestamp-random). If invoice PDFs are ever stored here, switch to a
-- private bucket + signed URLs.
INSERT INTO storage.buckets (id, name, public)
VALUES ('invoices', 'invoices', true)
ON CONFLICT (id) DO NOTHING;

-- 17. Grant table privileges to service_role explicitly.
-- New Supabase projects no longer auto-expose tables to API roles — the
-- backend's service key needs these GRANTs to reach the tables at all
-- (RLS bypass only skips policies, not SQL privileges). Deliberately NOT
-- granted to anon/authenticated — deny-by-default stays intact.
GRANT SELECT, INSERT, UPDATE, DELETE
  ON public.clients, public.services, public.invoices, public.invoice_items
  TO service_role;
