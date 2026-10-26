-- Migration 0002: Reconcile schema with application contract
-- 1. Add 'sent' to invoice_status enum (app uses 'sent' not 'pending')
-- 2. Add service_name and description columns to invoice_items (app writes these, not service_id FK)

ALTER TYPE invoice_status ADD VALUE IF NOT EXISTS 'sent';

ALTER TABLE invoice_items
  ADD COLUMN IF NOT EXISTS service_name text,
  ADD COLUMN IF NOT EXISTS description text;

ALTER TABLE invoice_items
  ALTER COLUMN service_id DROP NOT NULL;
