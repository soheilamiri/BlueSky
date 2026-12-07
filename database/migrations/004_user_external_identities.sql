-- BlueSky
-- Migration: 004_user_external_identities
-- Purpose: Map trusted external identities to local BlueSky users.
-- Identity key: exact issuer + subject pair. Email is not an identity key.

BEGIN;

CREATE TABLE public.user_external_identities (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    issuer TEXT NOT NULL,
    subject TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_user_external_identities_user
        FOREIGN KEY (user_id)
        REFERENCES public.users (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_user_external_identities_issuer
        CHECK (length(btrim(issuer)) > 0),

    CONSTRAINT ck_user_external_identities_subject
        CHECK (length(btrim(subject)) > 0)
);

-- Use deterministic, case-sensitive comparison for OIDC identifiers.
-- Do not lowercase, trim, or otherwise rewrite issuer/subject values in application code.
CREATE UNIQUE INDEX uq_user_external_identities_issuer_subject
    ON public.user_external_identities (
        issuer COLLATE "C",
        subject COLLATE "C"
    );

CREATE INDEX ix_user_external_identities_user_id
    ON public.user_external_identities (user_id);

COMMENT ON TABLE public.user_external_identities IS
    'Maps a trusted external identity (exact issuer and subject pair) to a local BlueSky user. Email is not an identity key.';

COMMENT ON COLUMN public.user_external_identities.issuer IS
    'Exact issuer identifier from a validated external identity token.';

COMMENT ON COLUMN public.user_external_identities.subject IS
    'Exact stable subject identifier from a validated external identity token.';

COMMIT;
