-- BlueSky
-- Migration: 006_asset_registry
-- Purpose: Establish a building-scoped registry for all physical assets.
-- Source of truth: docs/mvp1/erd.md and approved MVP1 asset rules.

BEGIN;

CREATE TABLE public.assets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    building_id UUID NOT NULL,
    asset_code VARCHAR(50) NOT NULL,
    normalized_asset_code VARCHAR(50) NOT NULL,
    name VARCHAR(150) NOT NULL,
    asset_type VARCHAR(30) NOT NULL,
    category VARCHAR(30) NOT NULL,
    description TEXT,
    status VARCHAR(30) NOT NULL DEFAULT 'Active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_assets_building
        FOREIGN KEY (building_id)
        REFERENCES public.buildings (id)
        ON DELETE RESTRICT,

    CONSTRAINT ck_assets_asset_code
        CHECK (asset_code ~ '^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$'),

    CONSTRAINT ck_assets_normalized_asset_code
        CHECK (
            normalized_asset_code ~ '^[A-Z0-9]+(-[A-Z0-9]+)*$'
            AND normalized_asset_code = upper(asset_code)
        ),

    CONSTRAINT ck_assets_name
        CHECK (length(btrim(name)) > 0),

    CONSTRAINT ck_assets_type
        CHECK (asset_type IN ('General', 'ParkingSpace', 'StorageUnit')),

    CONSTRAINT ck_assets_category
        CHECK (category IN (
            'Infrastructure',
            'Safety',
            'Electrical',
            'Mechanical',
            'IT',
            'Furniture',
            'Appliance',
            'Other'
        )),

    CONSTRAINT ck_assets_status
        CHECK (status IN ('Active', 'UnderMaintenance', 'Inactive', 'Retired'))
);

-- Asset codes are unique within a building, ignoring letter case.
CREATE UNIQUE INDEX uq_assets_building_normalized_asset_code
    ON public.assets (building_id, normalized_asset_code);

CREATE INDEX ix_assets_building_category_status
    ON public.assets (building_id, category, status);

CREATE INDEX ix_assets_building_type
    ON public.assets (building_id, asset_type);

COMMENT ON TABLE public.assets IS
    'Building-scoped registry for general assets, parking spaces, and storage units.';

COMMENT ON COLUMN public.assets.asset_code IS
    'Human-readable asset identifier. ASCII English letters and digits are allowed, with single internal hyphens as separators.';

COMMENT ON COLUMN public.assets.normalized_asset_code IS
    'Uppercase comparison value used for building-scoped asset-code uniqueness.';

COMMENT ON COLUMN public.assets.asset_type IS
    'General assets are inventory-only in MVP1. ParkingSpace and StorageUnit assets are eligible for contract assignment in section 4.8.';

COMMENT ON COLUMN public.assets.category IS
    'Controlled classification independent of asset_type.';

COMMENT ON COLUMN public.assets.updated_at IS
    'Last update timestamp; maintained by the asset application service when an asset is changed.';

COMMIT;
