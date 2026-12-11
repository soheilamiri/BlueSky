-- BlueSky
-- Migration: 007_contract_asset_assignments
-- Purpose: Add historical contract-to-parking and contract-to-storage assignments.
-- Source of truth: docs/mvp1/erd.md and approved MVP1 business rules.
--
-- Note: Whether one physical parking/storage asset may be assigned to multiple
-- contracts over overlapping periods remains a deferred product decision.
-- This migration therefore does not add an asset-wide active-assignment
-- exclusion/unique constraint. It does prevent duplicate open assignments of
-- the same asset to the same contract at the service layer.

BEGIN;

-- Composite keys support database-enforced same-building relationships.
ALTER TABLE public.assets
    ADD CONSTRAINT uq_assets_id_building
    UNIQUE (id, building_id);

ALTER TABLE public.contracts
    ADD CONSTRAINT uq_contracts_id_building
    UNIQUE (id, building_id);

-- =========================================================
-- Contract-to-parking assignment history
-- =========================================================

CREATE TABLE public.contract_parking_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    building_id UUID NOT NULL,
    contract_id UUID NOT NULL,
    parking_space_id UUID NOT NULL,
    valid_from DATE NOT NULL,
    valid_to DATE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_contract_parking_assignments_contract_building
        FOREIGN KEY (contract_id, building_id)
        REFERENCES public.contracts (id, building_id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_contract_parking_assignments_parking_building
        FOREIGN KEY (parking_space_id, building_id)
        REFERENCES public.assets (id, building_id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_contract_parking_assignments_period
        CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE INDEX ix_contract_parking_assignments_contract_period
    ON public.contract_parking_assignments (building_id, contract_id, valid_from);

CREATE INDEX ix_contract_parking_assignments_asset_period
    ON public.contract_parking_assignments (building_id, parking_space_id, valid_from);

CREATE UNIQUE INDEX uq_contract_parking_assignments_open_contract_asset
    ON public.contract_parking_assignments (building_id, contract_id, parking_space_id)
    WHERE valid_to IS NULL;

COMMENT ON TABLE public.contract_parking_assignments IS
    'Historical relationship between a contract and a ParkingSpace asset. Close an open row by setting valid_to; never delete assignment history.';

-- =========================================================
-- Contract-to-storage assignment history
-- =========================================================

CREATE TABLE public.contract_storage_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    building_id UUID NOT NULL,
    contract_id UUID NOT NULL,
    storage_unit_id UUID NOT NULL,
    valid_from DATE NOT NULL,
    valid_to DATE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_contract_storage_assignments_contract_building
        FOREIGN KEY (contract_id, building_id)
        REFERENCES public.contracts (id, building_id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_contract_storage_assignments_storage_building
        FOREIGN KEY (storage_unit_id, building_id)
        REFERENCES public.assets (id, building_id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_contract_storage_assignments_period
        CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE INDEX ix_contract_storage_assignments_contract_period
    ON public.contract_storage_assignments (building_id, contract_id, valid_from);

CREATE INDEX ix_contract_storage_assignments_asset_period
    ON public.contract_storage_assignments (building_id, storage_unit_id, valid_from);

CREATE UNIQUE INDEX uq_contract_storage_assignments_open_contract_asset
    ON public.contract_storage_assignments (building_id, contract_id, storage_unit_id)
    WHERE valid_to IS NULL;

COMMENT ON TABLE public.contract_storage_assignments IS
    'Historical relationship between a contract and a StorageUnit asset. Close an open row by setting valid_to; never delete assignment history.';

-- =========================================================
-- Enforce that each relationship references the correct asset type.
-- FOR SHARE serializes the check with any concurrent change to the asset row.
-- =========================================================

CREATE FUNCTION public.validate_contract_parking_assignment_asset_type()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    actual_asset_type TEXT;
BEGIN
    SELECT asset_type
    INTO actual_asset_type
    FROM public.assets
    WHERE id = NEW.parking_space_id
      AND building_id = NEW.building_id
    FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Parking asset % does not belong to building %',
            NEW.parking_space_id,
            NEW.building_id
            USING ERRCODE = '23503';
    END IF;

    IF actual_asset_type <> 'ParkingSpace' THEN
        RAISE EXCEPTION
            'Asset % is %, not ParkingSpace',
            NEW.parking_space_id,
            actual_asset_type
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_contract_parking_assignments_asset_type
BEFORE INSERT OR UPDATE OF parking_space_id, building_id
ON public.contract_parking_assignments
FOR EACH ROW
EXECUTE FUNCTION public.validate_contract_parking_assignment_asset_type();

CREATE FUNCTION public.validate_contract_storage_assignment_asset_type()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    actual_asset_type TEXT;
BEGIN
    SELECT asset_type
    INTO actual_asset_type
    FROM public.assets
    WHERE id = NEW.storage_unit_id
      AND building_id = NEW.building_id
    FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Storage asset % does not belong to building %',
            NEW.storage_unit_id,
            NEW.building_id
            USING ERRCODE = '23503';
    END IF;

    IF actual_asset_type <> 'StorageUnit' THEN
        RAISE EXCEPTION
            'Asset % is %, not StorageUnit',
            NEW.storage_unit_id,
            actual_asset_type
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_contract_storage_assignments_asset_type
BEFORE INSERT OR UPDATE OF storage_unit_id, building_id
ON public.contract_storage_assignments
FOR EACH ROW
EXECUTE FUNCTION public.validate_contract_storage_assignment_asset_type();

-- Assignment validity must be contained in the contract's inclusive
-- validity period. Locking the contract row serializes this check with renewal.
CREATE FUNCTION public.validate_contract_parking_assignment_period()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    contract_valid_from DATE;
    contract_valid_to DATE;
BEGIN
    SELECT valid_from, valid_to
    INTO contract_valid_from, contract_valid_to
    FROM public.contracts
    WHERE id = NEW.contract_id
      AND building_id = NEW.building_id
    FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Contract % does not belong to building %',
            NEW.contract_id,
            NEW.building_id
            USING ERRCODE = '23503';
    END IF;

    IF NEW.valid_from < contract_valid_from
       OR NEW.valid_from > contract_valid_to
       OR (
           NEW.valid_to IS NOT NULL
           AND (
               NEW.valid_to < NEW.valid_from
               OR NEW.valid_to > contract_valid_to
           )
       )
    THEN
        RAISE EXCEPTION
            'Parking assignment period must be contained in the contract validity period'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_contract_parking_assignments_contract_period
BEFORE INSERT OR UPDATE OF building_id, contract_id, valid_from, valid_to
ON public.contract_parking_assignments
FOR EACH ROW
EXECUTE FUNCTION public.validate_contract_parking_assignment_period();

CREATE FUNCTION public.validate_contract_storage_assignment_period()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    contract_valid_from DATE;
    contract_valid_to DATE;
BEGIN
    SELECT valid_from, valid_to
    INTO contract_valid_from, contract_valid_to
    FROM public.contracts
    WHERE id = NEW.contract_id
      AND building_id = NEW.building_id
    FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Contract % does not belong to building %',
            NEW.contract_id,
            NEW.building_id
            USING ERRCODE = '23503';
    END IF;

    IF NEW.valid_from < contract_valid_from
       OR NEW.valid_from > contract_valid_to
       OR (
           NEW.valid_to IS NOT NULL
           AND (
               NEW.valid_to < NEW.valid_from
               OR NEW.valid_to > contract_valid_to
           )
       )
    THEN
        RAISE EXCEPTION
            'Storage assignment period must be contained in the contract validity period'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_contract_storage_assignments_contract_period
BEFORE INSERT OR UPDATE OF building_id, contract_id, valid_from, valid_to
ON public.contract_storage_assignments
FOR EACH ROW
EXECUTE FUNCTION public.validate_contract_storage_assignment_period();

-- An asset type must not be changed after it has appeared in assignment history.
CREATE FUNCTION public.prevent_assigned_asset_type_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.asset_type IS DISTINCT FROM OLD.asset_type
       AND (
           EXISTS (
               SELECT 1
               FROM public.contract_parking_assignments
               WHERE parking_space_id = OLD.id
           )
           OR EXISTS (
               SELECT 1
               FROM public.contract_storage_assignments
               WHERE storage_unit_id = OLD.id
           )
       )
    THEN
        RAISE EXCEPTION
            'Asset % type cannot change after assignment history exists',
            OLD.id
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_assets_prevent_assigned_asset_type_change
BEFORE UPDATE OF asset_type
ON public.assets
FOR EACH ROW
EXECUTE FUNCTION public.prevent_assigned_asset_type_change();

COMMIT;
