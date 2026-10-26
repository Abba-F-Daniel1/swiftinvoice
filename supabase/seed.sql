--
-- Seed data for local development.
-- NOTE: user_id is NULL on every row — the backend filters by req.auth.userId,
-- so seeded rows are invisible until you run supabase/backfill_user_id.sql
-- with your Clerk user ID. All values below are fictional placeholders.
--

INSERT INTO public.clients (id, name, email, company, created_at, user_id) VALUES
  ('03f12b5a-34c6-41c8-a6a5-877f902865a6', 'Acme Corp',   'acme@example.com',      'Software',   '2024-12-25 05:55:40.73063+00', NULL),
  ('c8680202-96a7-4bf1-996d-a7810000e835', 'Jane Doe',    'jane.doe@example.com', 'Technology', '2024-12-26 22:19:57.52866+00', NULL),
  ('810279f7-e80d-417e-b998-d5f761a53284', 'John Smith',  'john.smith@example.com','Health',    '2024-12-28 08:38:43.184714+00', NULL),
  ('46237c6c-321a-4e05-8765-46944853675c', 'Widget LLC',  'info@example.com',     'Science',    '2024-12-30 08:13:28.00271+00', NULL);

INSERT INTO public.invoices (id, client_id, logo_url, status, created_at, user_id, total, date) VALUES
  ('014340ab-17af-4213-b6a3-f7ad24f8181d', '03f12b5a-34c6-41c8-a6a5-877f902865a6', NULL, 'draft', '2024-12-30 07:05:41.648842+00', NULL, 0.00, '2024-12-30 07:05:41.648842+00'),
  ('977aa7f9-7728-4324-86a6-6eb4f168d14a', '810279f7-e80d-417e-b998-d5f761a53284', NULL, 'draft', '2024-12-30 07:55:33.557827+00', NULL, 0.00, '2024-12-30 07:55:33.557827+00'),
  ('ed920625-4bfd-4640-bfdc-90a25878f00c', '46237c6c-321a-4e05-8765-46944853675c', NULL, 'draft', '2024-12-30 08:24:20.655334+00', NULL, 0.00, '2024-12-30 08:24:20.655334+00'),
  ('3b849968-ae50-4216-b9eb-2a27b83dc690', '810279f7-e80d-417e-b998-d5f761a53284', NULL, 'draft', '2024-12-31 05:45:12.222452+00', NULL, 0.00, '2024-12-31 05:45:12.222452+00');

INSERT INTO public.invoice_items (id, invoice_id, service_name, description, quantity, rate, created_at) VALUES
  ('23c2a7be-614f-4372-91dd-3e68b13bf4f4', '014340ab-17af-4213-b6a3-f7ad24f8181d', 'Consulting',  'Discovery session', 1, 30.00, '2024-12-30 07:05:41.831406+00'),
  ('b3002f3a-7a7b-46ea-8488-3adefcbc5a6c', '977aa7f9-7728-4324-86a6-6eb4f168d14a', 'Development', 'Frontend work',     1, 20.00, '2024-12-30 07:55:33.798077+00'),
  ('2c3711d3-a9ba-475b-ab3e-3888e2a1fc67', 'ed920625-4bfd-4640-bfdc-90a25878f00c', 'Design',      'Logo design',       1, 40.00, '2024-12-30 08:24:20.879763+00'),
  ('71649434-3fdd-4e90-a585-9165949bd7d6', '3b849968-ae50-4216-b9eb-2a27b83dc690', 'Support',     'Monthly retainer',  1, 10.00, '2024-12-31 05:45:12.46223+00');
