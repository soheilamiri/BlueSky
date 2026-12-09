-- BlueSky
-- Migration: 006_prevent_cross_building_apartment_moves_with_contracts
-- Purpose: Preserve contract/building consistency when an apartment is moved
--          to another floor, and serialize apartment moves against contract creation.
-- Source of truth: docs/mvp1/erd.md and approved contract business rules.

BEGIN;

-- Lock both the apartment and its current floor while validating a contract.
-- This serializes contract creation/update against concurrent apartment floor moves.
CREATE OR REPLACE FUNCTION public.validate_contract_apartment_building()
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

-- An apartment with existing contracts may move only to a floor in the
-- same building. The target floor is locked while its building is checked.
CREATE FUNCTION public.prevent_apartment_floor_reassignment_with_contracts()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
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
$$;

CREATE TRIGGER trg_apartments_prevent_cross_building_move_with_contracts
BEFORE UPDATE OF floor_id
ON public.apartments
FOR EACH ROW
EXECUTE FUNCTION public.prevent_apartment_floor_reassignment_with_contracts();

COMMIT;
