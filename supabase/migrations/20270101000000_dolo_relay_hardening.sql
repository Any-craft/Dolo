-- Dolo-Relay Supabase hardening migration (Postgres 17 / Supabase)
-- Idempotent migration covering:
--   1. pgcrypto extension in extensions schema
--   2. Least-privilege table, sequence, and function grants
--   3. Hardened SECURITY DEFINER RPCs (SET search_path = '') + DB-enforced join rate limiting
--   4. 48-bit CSPRNG invite_code default (12 uppercase hex chars)
--   5. Foreign keys, cascade hygiene, and performance/FK indexes
--   6. RLS policy hardening (advisor 0003 fix, drop direct cloud_groups INSERT)
--   7. Append-only enforcement (immutability trigger), sender attribution, event_type & payload checks

-- ---------------------------------------------------------------------------
-- 1. Extensions
-- ---------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- ---------------------------------------------------------------------------
-- 2. Join rate-limit ledger (internal server-only table)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.join_rate_limits (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  attempted_at timestamptz NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_join_rate_limits_user_attempted
  ON public.join_rate_limits (user_id, attempted_at DESC);

ALTER TABLE public.join_rate_limits ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.join_rate_limits FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE public.join_rate_limits_id_seq FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Upgrade cloud_groups.invite_code default to 48-bit CSPRNG (12 hex chars)
-- ---------------------------------------------------------------------------
ALTER TABLE public.cloud_groups
  ALTER COLUMN invite_code
  SET DEFAULT pg_catalog.upper(pg_catalog.encode(extensions.gen_random_bytes(6), 'hex'));

-- ---------------------------------------------------------------------------
-- 4. cloud_sync_journal attribution, FKs, CHECK constraints & indexes
-- ---------------------------------------------------------------------------
ALTER TABLE public.cloud_sync_journal
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid();

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conname = 'cloud_sync_journal_group_id_fkey'
      AND conrelid = 'public.cloud_sync_journal'::regclass
  ) THEN
    ALTER TABLE public.cloud_sync_journal
      ADD CONSTRAINT cloud_sync_journal_group_id_fkey
      FOREIGN KEY (group_id) REFERENCES public.cloud_groups(id) ON DELETE CASCADE NOT VALID;
  END IF;

  -- Ensure auth.users deletion is not blocked by legacy NO ACTION FKs.
  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conname = 'cloud_groups_created_by_fkey'
      AND conrelid = 'public.cloud_groups'::regclass
      AND confdeltype <> 'n'
  ) THEN
    ALTER TABLE public.cloud_groups
      DROP CONSTRAINT cloud_groups_created_by_fkey,
      ADD CONSTRAINT cloud_groups_created_by_fkey
        FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conname = 'cloud_group_members_user_id_fkey'
      AND conrelid = 'public.cloud_group_members'::regclass
      AND confdeltype <> 'n'
  ) THEN
    ALTER TABLE public.cloud_group_members
      DROP CONSTRAINT cloud_group_members_user_id_fkey,
      ADD CONSTRAINT cloud_group_members_user_id_fkey
        FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conname = 'cloud_sync_journal_event_type_check'
      AND conrelid = 'public.cloud_sync_journal'::regclass
  ) THEN
    ALTER TABLE public.cloud_sync_journal
      ADD CONSTRAINT cloud_sync_journal_event_type_check
      CHECK (
        event_type IN (
          'expense_created',
          'expense_edited',
          'expense_cancelled',
          'settlement_recorded',
          'contact_merged'
        )
      ) NOT VALID;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint
    WHERE conname = 'cloud_sync_journal_payload_size_check'
      AND conrelid = 'public.cloud_sync_journal'::regclass
  ) THEN
    ALTER TABLE public.cloud_sync_journal
      ADD CONSTRAINT cloud_sync_journal_payload_size_check
      CHECK (pg_catalog.pg_column_size(payload) <= 65536) NOT VALID;
  END IF;
END
$$;

CREATE INDEX IF NOT EXISTS idx_cloud_sync_journal_group_created
  ON public.cloud_sync_journal (group_id, created_at);

CREATE INDEX IF NOT EXISTS idx_cloud_sync_journal_created_by
  ON public.cloud_sync_journal (created_by);

CREATE INDEX IF NOT EXISTS idx_cloud_group_members_user_id
  ON public.cloud_group_members (user_id);

CREATE INDEX IF NOT EXISTS idx_cloud_groups_created_by
  ON public.cloud_groups (created_by);

-- ---------------------------------------------------------------------------
-- 5. Append-only immutability trigger on cloud_sync_journal
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.prevent_journal_mutation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  RAISE EXCEPTION 'cloud_sync_journal is append-only; % is not allowed', TG_OP;
END;
$$;

REVOKE ALL ON FUNCTION public.prevent_journal_mutation() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_cloud_sync_journal_immutable ON public.cloud_sync_journal;
CREATE TRIGGER trg_cloud_sync_journal_immutable
  BEFORE UPDATE OR DELETE ON public.cloud_sync_journal
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_journal_mutation();

-- ---------------------------------------------------------------------------
-- 6. Hardened SECURITY DEFINER RPCs (SET search_path = '')
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_group_member(gid text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.cloud_group_members
    WHERE group_id = gid
      AND user_id = (SELECT auth.uid())
  );
$$;

REVOKE ALL ON FUNCTION public.is_group_member(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_group_member(text) TO authenticated;

CREATE OR REPLACE FUNCTION public.create_group(
  gid text,
  gname text,
  gicon text,
  nick text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_gid text := pg_catalog.btrim(gid);
  v_gname text := pg_catalog.btrim(gname);
  v_gicon text := NULLIF(pg_catalog.btrim(COALESCE(gicon, '')), '');
  v_nick text := pg_catalog.btrim(nick);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF v_gid IS NULL
     OR pg_catalog.char_length(v_gid) = 0
     OR pg_catalog.char_length(v_gid) > 128
     OR pg_catalog.strpos(v_gid, ':') > 0 THEN
    RAISE EXCEPTION 'Invalid group id';
  END IF;

  IF v_gname IS NULL
     OR pg_catalog.char_length(v_gname) = 0
     OR pg_catalog.char_length(v_gname) > 100 THEN
    RAISE EXCEPTION 'Invalid group name';
  END IF;

  IF v_gicon IS NOT NULL AND pg_catalog.char_length(v_gicon) > 64 THEN
    RAISE EXCEPTION 'Invalid group icon';
  END IF;

  IF v_nick IS NULL
     OR pg_catalog.char_length(v_nick) = 0
     OR pg_catalog.char_length(v_nick) > 80 THEN
    RAISE EXCEPTION 'Invalid nickname';
  END IF;

  INSERT INTO public.cloud_groups (id, name, icon, created_by)
  VALUES (v_gid, v_gname, v_gicon, v_uid);

  INSERT INTO public.cloud_group_members (id, group_id, contact_id, nickname, user_id)
  VALUES (pg_catalog.gen_random_uuid()::text, v_gid, v_uid::text, v_nick, v_uid);
END;
$$;

REVOKE ALL ON FUNCTION public.create_group(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_group(text, text, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.add_shadow_member(
  gid text,
  cid text,
  nick text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_gid text := pg_catalog.btrim(gid);
  v_cid text := pg_catalog.btrim(cid);
  v_nick text := pg_catalog.btrim(nick);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF v_gid IS NULL
     OR pg_catalog.char_length(v_gid) = 0
     OR pg_catalog.char_length(v_gid) > 128
     OR pg_catalog.strpos(v_gid, ':') > 0 THEN
    RAISE EXCEPTION 'Invalid group id';
  END IF;

  IF NOT public.is_group_member(v_gid) THEN
    RAISE EXCEPTION 'Not a member of this group';
  END IF;

  IF v_cid IS NULL
     OR pg_catalog.char_length(v_cid) = 0
     OR pg_catalog.char_length(v_cid) > 128
     OR pg_catalog.strpos(v_cid, ':') > 0 THEN
    RAISE EXCEPTION 'Invalid contact id';
  END IF;

  IF v_nick IS NULL
     OR pg_catalog.char_length(v_nick) = 0
     OR pg_catalog.char_length(v_nick) > 80 THEN
    RAISE EXCEPTION 'Invalid nickname';
  END IF;

  INSERT INTO public.cloud_group_members (id, group_id, contact_id, nickname, user_id)
  VALUES (v_gid || ':' || v_cid, v_gid, v_cid, v_nick, NULL)
  ON CONFLICT (id) DO UPDATE
    SET nickname = EXCLUDED.nickname
    WHERE public.cloud_group_members.user_id IS NULL
      AND public.cloud_group_members.group_id = v_gid;
END;
$$;

REVOKE ALL ON FUNCTION public.add_shadow_member(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_shadow_member(text, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.join_group(
  code text,
  nick text
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_code text := pg_catalog.upper(pg_catalog.btrim(code));
  v_nick text := pg_catalog.btrim(nick);
  v_recent_failures integer;
  v_gid text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF v_nick IS NULL
     OR pg_catalog.char_length(v_nick) = 0
     OR pg_catalog.char_length(v_nick) > 80 THEN
    RAISE EXCEPTION 'Invalid nickname';
  END IF;

  -- Serialize concurrent join attempts per user to prevent race-bypassing the rate limit.
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_uid::text, 0::bigint));

  -- Prune expired rate-limit records for this user.
  DELETE FROM public.join_rate_limits
  WHERE user_id = v_uid
    AND attempted_at <= pg_catalog.now() - INTERVAL '15 minutes';

  SELECT pg_catalog.count(*)::integer
  INTO v_recent_failures
  FROM public.join_rate_limits
  WHERE user_id = v_uid
    AND attempted_at > pg_catalog.now() - INTERVAL '15 minutes';

  IF v_recent_failures >= 10 THEN
    RAISE EXCEPTION 'Too many join attempts. Try again later.';
  END IF;

  IF v_code IS NULL
     OR pg_catalog.char_length(v_code) < 6
     OR pg_catalog.char_length(v_code) > 32 THEN
    INSERT INTO public.join_rate_limits (user_id, attempted_at)
    VALUES (v_uid, pg_catalog.now());
    RETURN NULL;
  END IF;

  SELECT id
  INTO v_gid
  FROM public.cloud_groups
  WHERE invite_code = v_code;

  IF v_gid IS NULL THEN
    INSERT INTO public.join_rate_limits (user_id, attempted_at)
    VALUES (v_uid, pg_catalog.now());
    -- Return NULL instead of raising so the failed-attempt row commits.
    RETURN NULL;
  END IF;

  INSERT INTO public.cloud_group_members (id, group_id, contact_id, nickname, user_id)
  VALUES (pg_catalog.gen_random_uuid()::text, v_gid, v_uid::text, v_nick, v_uid)
  ON CONFLICT (group_id, user_id) DO NOTHING;

  -- Reset failure history for this user on successful join.
  DELETE FROM public.join_rate_limits
  WHERE user_id = v_uid;

  RETURN v_gid;
END;
$$;

REVOKE ALL ON FUNCTION public.join_group(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.join_group(text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7. RLS policies (drop groups_create bypass; keep read + append-only insert)
-- ---------------------------------------------------------------------------
ALTER TABLE public.cloud_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_group_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_sync_journal ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS groups_create ON public.cloud_groups;

DROP POLICY IF EXISTS groups_read ON public.cloud_groups;
CREATE POLICY groups_read
  ON public.cloud_groups
  FOR SELECT
  TO authenticated
  USING (public.is_group_member(id));

DROP POLICY IF EXISTS members_read ON public.cloud_group_members;
CREATE POLICY members_read
  ON public.cloud_group_members
  FOR SELECT
  TO authenticated
  USING (public.is_group_member(group_id));

DROP POLICY IF EXISTS journal_read ON public.cloud_sync_journal;
CREATE POLICY journal_read
  ON public.cloud_sync_journal
  FOR SELECT
  TO authenticated
  USING (public.is_group_member(group_id));

DROP POLICY IF EXISTS journal_append ON public.cloud_sync_journal;
CREATE POLICY journal_append
  ON public.cloud_sync_journal
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_group_member(group_id)
    AND created_by = (SELECT auth.uid())
  );

-- ---------------------------------------------------------------------------
-- 8. Least-privilege table & sequence grants
-- ---------------------------------------------------------------------------
REVOKE ALL ON TABLE
  public.cloud_groups,
  public.cloud_group_members,
  public.cloud_sync_journal
FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE
  public.cloud_groups,
  public.cloud_group_members,
  public.cloud_sync_journal
TO authenticated;

GRANT INSERT ON TABLE
  public.cloud_sync_journal
TO authenticated;

REVOKE ALL ON SEQUENCE public.cloud_sync_journal_id_seq FROM PUBLIC, anon;
GRANT USAGE, SELECT ON SEQUENCE public.cloud_sync_journal_id_seq TO authenticated;
