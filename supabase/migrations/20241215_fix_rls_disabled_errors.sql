-- ============================================================================
-- Fix Supabase Linter Errors: RLS Disabled (Dec 15, 2026)
-- ============================================================================
-- Issues fixed:
-- 1. policy_exists_rls_disabled (8 tables): Policies exist but RLS is disabled
-- 2. rls_disabled_in_public (11 tables): Tables exposed without RLS
-- 3. sensitive_columns_exposed (2 tables): tax_id, license_number without RLS
-- 4. security_definer_view (1 view): audit_logs_enriched
--
-- Approach:
-- - Re-enable RLS on tables that already have policies (no-op if already on)
-- - Add RLS to tables that never had it, with safe default policies
-- - Fix audit_logs_enriched view to use SECURITY INVOKER
-- ============================================================================

-- ============================================================================
-- PART 1: Re-enable RLS on tables with existing policies
-- ============================================================================
-- These tables have policies but RLS got disabled somehow.
-- Re-enabling is safe — the policies are already there and tested.

ALTER TABLE approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE contacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE inspections ENABLE ROW LEVEL SECURITY;
ALTER TABLE maintenance_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE properties ENABLE ROW LEVEL SECURITY;
ALTER TABLE units ENABLE ROW LEVEL SECURITY;
ALTER TABLE vendors ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- PART 2: Enable RLS on tables that never had it
-- ============================================================================
-- These tables are exposed via PostgREST but have no RLS protection.
-- We enable RLS and add safe default policies.

-- communications: enable RLS, add tenant-scoped policies
ALTER TABLE communications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "communications_tenant_isolation" ON communications;
CREATE POLICY "communications_tenant_isolation"
  ON communications
  FOR ALL
  USING (
    association_id::TEXT IN (SELECT get_user_association_ids(auth.uid()))
    OR is_platform_support()
  );

-- compliance_matters: enable RLS, add tenant-scoped policies
ALTER TABLE compliance_matters ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "compliance_tenant_isolation" ON compliance_matters;
CREATE POLICY "compliance_tenant_isolation"
  ON compliance_matters
  FOR ALL
  USING (
    association_id::TEXT IN (SELECT get_user_association_ids(auth.uid()))
    OR is_platform_support()
  );

-- payment_records: enable RLS, add tenant-scoped policies
ALTER TABLE payment_records ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "payments_tenant_isolation" ON payment_records;
CREATE POLICY "payments_tenant_isolation"
  ON payment_records
  FOR ALL
  USING (
    association_id::TEXT IN (SELECT get_user_association_ids(auth.uid()))
    OR is_platform_support()
  );

-- associations: enable RLS (already has policies in emergency_rls_fix)
ALTER TABLE associations ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- PART 3: Fix sensitive columns exposed
-- ============================================================================
-- associations.tax_id and vendors.license_number are flagged because
-- the tables had no RLS. Now that RLS is enabled above, these errors
-- should clear on next linter run.
--
-- If you want extra protection, you can restrict these columns:
-- ALTER TABLE associations ALTER COLUMN tax_id DROP NOT NULL; -- if needed
-- But the RLS policies above (tenant isolation) are the correct fix.

-- ============================================================================
-- PART 4: Fix security_definer_view (audit_logs_enriched)
-- ============================================================================
DROP VIEW IF EXISTS audit_logs_enriched;

CREATE OR REPLACE VIEW audit_logs_enriched
WITH (security_invoker = on) AS
SELECT
    al.*,
    CASE
        WHEN al.success = true THEN 'Success'
        WHEN al.success = false THEN 'Failed'
        ELSE 'Unknown'
    END as status_label,
    CASE
        WHEN al.severity = 'critical' THEN 4
        WHEN al.severity = 'error' THEN 3
        WHEN al.severity = 'warning' THEN 2
        ELSE 1
    END as severity_rank
FROM audit_logs al
ORDER BY al.created_at DESC;

COMMENT ON VIEW audit_logs_enriched IS 'Enriched audit logs with computed labels. SECURITY INVOKER: respects caller RLS on audit_logs.';

-- ============================================================================
-- VERIFICATION
-- ============================================================================
SELECT
    n.nspname AS schema_name,
    c.relname AS table_name,
    c.relrowsecurity AS rls_enabled
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relname IN (
    'approvals', 'contacts', 'documents', 'inspections',
    'maintenance_requests', 'properties', 'units', 'vendors',
    'communications', 'compliance_matters', 'payment_records',
    'associations'
)
AND n.nspname = 'public'
ORDER BY c.relname;
