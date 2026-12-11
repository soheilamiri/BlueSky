-- BlueSky
-- Migration: 008_asset_status_history
-- Purpose: Preserve each administrative asset lifecycle status change.
-- Status changes are written atomically with the corresponding asset update.

BEGIN;

CREATE TABLE public.asset_status_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    building_id UUID NOT NULL,
    asset_id UUID NOT NULL,
    previous_status VARCHAR(30) NOT NULL,
    new_status VARCHAR(30) NOT NULL,
    changed_by_user_id UUID NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_asset_status_history_asset_building
        FOREIGN KEY (asset_id, building_id)
        REFERENCES public.assets (id, building_id)
        ON DELETE RESTRICT,

    CONSTRAINT fk_asset_status_history_actor
        FOREIGN KEY (changed_by_user_id)
        REFERENCES public.users (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_asset_status_history_previous_status
        CHECK (previous_status IN ('Active', 'UnderMaintenance', 'Inactive', 'Retired')),

    CONSTRAINT ck_asset_status_history_new_status
        CHECK (new_status IN ('Active', 'UnderMaintenance', 'Inactive', 'Retired')),

    CONSTRAINT ck_asset_status_history_actual_change
        CHECK (previous_status <> new_status)
);

CREATE INDEX ix_asset_status_history_asset_changed_at
    ON public.asset_status_history (building_id, asset_id, changed_at DESC, id DESC);

COMMENT ON TABLE public.asset_status_history IS
    'Append-only history of asset lifecycle status changes performed by authorized building administrators.';

COMMENT ON COLUMN public.asset_status_history.changed_at IS
    'UTC instant when the asset status change was persisted.';

CREATE FUNCTION public.prevent_asset_status_history_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION
        'Asset status history is append-only and cannot be updated or deleted'
        USING ERRCODE = '55000';
END;
$$;

CREATE TRIGGER trg_asset_status_history_append_only
BEFORE UPDATE OR DELETE
ON public.asset_status_history
FOR EACH ROW
EXECUTE FUNCTION public.prevent_asset_status_history_mutation();

CREATE TRIGGER trg_asset_status_history_no_truncate
BEFORE TRUNCATE
ON public.asset_status_history
FOR EACH STATEMENT
EXECUTE FUNCTION public.prevent_asset_status_history_mutation();

COMMIT;
