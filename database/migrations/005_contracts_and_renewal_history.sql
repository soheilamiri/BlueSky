-- BlueSky
-- Migration: 005_contracts_and_renewal_history
-- Purpose: Establish contract records, issuer references, and immutable renewal history.
-- Source of truth: docs/mvp1/erd.md and approved contract business rules.
--
-- Contract validity uses inclusive building-local calendar dates. The exclusion
-- constraint converts that interval to PostgreSQL's half-open [) date range.

BEGIN;

-- =========================================================
-- Contract issuers
-- =========================================================

CREATE TABLE public.contract_issuers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,

    CONSTRAINT ck_contract_issuers_name
        CHECK (length(btrim(name)) > 0)
);

COMMENT ON TABLE public.contract_issuers IS
    'Organizations responsible for issuing and maintaining building-scoped Contract IDs.';

-- =========================================================
-- Contracts
-- =========================================================

CREATE TABLE public.contracts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    building_id UUID NOT NULL,
    issuer_id UUID NOT NULL,
    contract_id TEXT NOT NULL,
    normalized_contract_id TEXT NOT NULL,
    apartment_id UUID NOT NULL,
    holder_user_id UUID,
    valid_from DATE NOT NULL,
    valid_to DATE NOT NULL,
    status VARCHAR(30) NOT NULL,
    revoked_at TIMESTAMPTZ,
    revoked_by_user_id UUID,
    revocation_reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_contracts_building
        FOREIGN KEY (building_id)
        REFERENCES public.buildings (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_contracts_issuer
        FOREIGN KEY (issuer_id)
        REFERENCES public.contract_issuers (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_contracts_apartment
        FOREIGN KEY (apartment_id)
        REFERENCES public.apartments (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_contracts_holder_user
        FOREIGN KEY (holder_user_id)
        REFERENCES public.users (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_contracts_revoked_by_user
        FOREIGN KEY (revoked_by_user_id)
        REFERENCES public.users (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_contracts_contract_id
        CHECK (contract_id ~ '^[A-Za-z0-9]+$'),

    CONSTRAINT ck_contracts_normalized_contract_id
        CHECK (
            normalized_contract_id ~ '^[A-Z0-9]+$'
            AND normalized_contract_id = upper(contract_id)
        ),

    CONSTRAINT ck_contracts_validity_period
        CHECK (valid_to >= valid_from),

    CONSTRAINT ck_contracts_status
        CHECK (status IN ('Scheduled', 'Active', 'Expired', 'Revoked')),

    CONSTRAINT ck_contracts_revocation_metadata
        CHECK (
            (
                status = 'Revoked'
                AND revoked_at IS NOT NULL
                AND revoked_by_user_id IS NOT NULL
                AND revocation_reason IS NOT NULL
                AND length(btrim(revocation_reason)) > 0
            )
            OR
            (
                status <> 'Revoked'
                AND revoked_at IS NULL
                AND revoked_by_user_id IS NULL
                AND revocation_reason IS NULL
            )
        ),

    CONSTRAINT ex_contracts_apartment_effective_period_no_overlap
        EXCLUDE USING gist (
            apartment_id WITH =,
            daterange(valid_from, valid_to + 1, '[)') WITH &&
        )
);

-- Contract IDs are unique within a building and are never reused there.
CREATE UNIQUE INDEX uq_contracts_building_normalized_contract_id
    ON public.contracts (building_id, normalized_contract_id);

-- A resident may hold at most one contract per building.
CREATE UNIQUE INDEX uq_contracts_building_holder_user
    ON public.contracts (building_id, holder_user_id)
    WHERE holder_user_id IS NOT NULL;

CREATE INDEX ix_contracts_issuer_id
    ON public.contracts (issuer_id);

CREATE INDEX ix_contracts_apartment_id
    ON public.contracts (apartment_id);

CREATE INDEX ix_contracts_holder_user_id
    ON public.contracts (holder_user_id);

COMMENT ON TABLE public.contracts IS
    'Current contract state for one apartment. Contract ID uniqueness is scoped to the building; renewal events are preserved separately.';

COMMENT ON COLUMN public.contracts.contract_id IS
    'Trimmed submitted Contract ID, preserving its letter case; only ASCII English letters and digits are accepted.';

COMMENT ON COLUMN public.contracts.normalized_contract_id IS
    'Uppercase ASCII comparison value used for building-scoped uniqueness; derived from contract_id.';

COMMENT ON COLUMN public.contracts.valid_to IS
    'Inclusive building-local calendar expiry date. The contract expires at local midnight on the following date.';

COMMENT ON CONSTRAINT ex_contracts_apartment_effective_period_no_overlap
    ON public.contracts IS
    'Prevents overlapping inclusive contract periods for the same apartment by enforcing half-open [valid_from, valid_to + 1 day) ranges.';

-- Validate that the selected apartment belongs to the contract building.
-- The row lock prevents a concurrent floor reassignment from racing this check.
CREATE FUNCTION public.validate_contract_apartment_building()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM 1
    FROM public.apartments AS a
    JOIN public.floors AS f
      ON f.id = a.floor_id
    WHERE a.id = NEW.apartment_id
      AND f.building_id = NEW.building_id
    FOR SHARE OF a, f;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Contract apartment % does not belong to building %',
            NEW.apartment_id,
            NEW.building_id
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_contracts_validate_apartment_building
BEFORE INSERT OR UPDATE OF building_id, apartment_id
ON public.contracts
FOR EACH ROW
EXECUTE FUNCTION public.validate_contract_apartment_building();

-- A floor cannot be moved to another building after contracts have been
-- recorded for any apartment on that floor.
CREATE FUNCTION public.prevent_floor_reassignment_with_contracts()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.building_id IS DISTINCT FROM OLD.building_id
       AND EXISTS (
           SELECT 1
           FROM public.apartments AS a
           JOIN public.contracts AS c
             ON c.apartment_id = a.id
           WHERE a.floor_id = OLD.id
       )
    THEN
        RAISE EXCEPTION
            'Floor % cannot be reassigned because it contains contracted apartments',
            OLD.id
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_floors_prevent_reassignment_with_contracts
BEFORE UPDATE OF building_id
ON public.floors
FOR EACH ROW
EXECUTE FUNCTION public.prevent_floor_reassignment_with_contracts();

-- An apartment with existing contracts may move only to a floor in the
-- same building. Locking the target floor and locking the apartment in the
-- contract-validation trigger serialize concurrent moves and contract inserts.
CREATE FUNCTION public.prevent_apartment_floor_reassignment_with_contracts()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $
DECLARE
    target_building_id UUID;
BEGIN
    IF NEW.floor_id IS NOT DISTINCT FROM OLD.floor_id THEN
        RETURN NEW;
    END IF;

    SELECT f.building_id
    INTO target_building_id
    FROM public.floors AS f
    WHERE f.id = NEW.floor_id
    FOR SHARE OF f;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Target floor % does not exist',
            NEW.floor_id
            USING ERRCODE = '23503';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.contracts AS c
        WHERE c.apartment_id = OLD.id
          AND c.building_id <> target_building_id
    ) THEN
        RAISE EXCEPTION
            'Apartment % cannot be moved to a floor in another building while contracts reference it',
            OLD.id
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$;

CREATE TRIGGER trg_apartments_prevent_cross_building_move_with_contracts
BEFORE UPDATE OF floor_id
ON public.apartments
FOR EACH ROW
EXECUTE FUNCTION public.prevent_apartment_floor_reassignment_with_contracts();

-- =========================================================
-- Immutable contract renewal history
-- =========================================================

CREATE TABLE public.contract_renewal_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    contract_id UUID NOT NULL,
    previous_valid_to DATE NOT NULL,
    new_valid_to DATE NOT NULL,
    renewed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    renewed_by_user_id UUID NOT NULL,

    CONSTRAINT fk_contract_renewal_history_contract
        FOREIGN KEY (contract_id)
        REFERENCES public.contracts (id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_contract_renewal_history_renewed_by_user
        FOREIGN KEY (renewed_by_user_id)
        REFERENCES public.users (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_contract_renewal_history_dates
        CHECK (new_valid_to > previous_valid_to)
);

CREATE INDEX ix_contract_renewal_history_contract_id
    ON public.contract_renewal_history (contract_id);

CREATE INDEX ix_contract_renewal_history_renewed_by_user_id
    ON public.contract_renewal_history (renewed_by_user_id);

COMMENT ON TABLE public.contract_renewal_history IS
    'Append-only record of each successful contract renewal. The current expiry remains on contracts.valid_to.';

-- Reject UPDATE and DELETE to preserve the renewal audit trail.
CREATE FUNCTION public.prevent_contract_renewal_history_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION
        'Contract renewal history is immutable; create a correcting business event instead'
        USING ERRCODE = '55000';
END;
$$;

CREATE TRIGGER trg_contract_renewal_history_immutable
BEFORE UPDATE OR DELETE
ON public.contract_renewal_history
FOR EACH ROW
EXECUTE FUNCTION public.prevent_contract_renewal_history_mutation();

COMMIT;
