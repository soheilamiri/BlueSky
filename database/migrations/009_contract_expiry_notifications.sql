-- BlueSky
-- Migration: 009_contract_expiry_notifications
-- Purpose: Persist expiry reminder delivery, retries, stale suppression and user failure alerts.
-- Reminder cadence is defined by BR-155; delivery/retry is defined by BR-157.

BEGIN;

CREATE TABLE public.notification_outbox (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    notification_type VARCHAR(60) NOT NULL,
    building_id UUID NOT NULL,
    contract_id UUID NOT NULL,
    recipient_user_id UUID NOT NULL,
    recipient_email VARCHAR(320) NOT NULL,
    contract_expiry_date DATE NOT NULL,
    days_before_expiry INTEGER NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'Pending',
    attempt_count INTEGER NOT NULL DEFAULT 0,
    first_attempt_at TIMESTAMPTZ,
    next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    locked_until TIMESTAMPTZ,
    lease_token UUID,
    provider_accepted_at TIMESTAMPTZ,
    last_error TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_notification_outbox_building
        FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE RESTRICT,
    CONSTRAINT fk_notification_outbox_contract_building
        FOREIGN KEY (contract_id, building_id)
        REFERENCES public.contracts(id, building_id) ON DELETE RESTRICT,
    CONSTRAINT fk_notification_outbox_recipient
        FOREIGN KEY (recipient_user_id) REFERENCES public.users(id) ON DELETE RESTRICT,
    CONSTRAINT ck_notification_outbox_type
        CHECK (notification_type = 'ContractExpiryReminder'),
    CONSTRAINT ck_notification_outbox_days
        CHECK (days_before_expiry BETWEEN 0 AND 60 AND days_before_expiry % 10 = 0),
    CONSTRAINT ck_notification_outbox_status
        CHECK (status IN ('Pending', 'Processing', 'Accepted', 'Failed', 'Stale')),
    CONSTRAINT ck_notification_outbox_attempts
        CHECK (attempt_count >= 0),
    CONSTRAINT ck_notification_outbox_acceptance
        CHECK (
            (status = 'Accepted' AND provider_accepted_at IS NOT NULL)
            OR (status <> 'Accepted' AND provider_accepted_at IS NULL)
        )
);

CREATE UNIQUE INDEX uq_notification_outbox_contract_recipient_expiry_interval
    ON public.notification_outbox
        (contract_id, recipient_user_id, contract_expiry_date, days_before_expiry);

CREATE INDEX ix_notification_outbox_due
    ON public.notification_outbox (status, next_attempt_at)
    WHERE status IN ('Pending', 'Processing');

CREATE TABLE public.notification_failure_alerts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    notification_outbox_id UUID NOT NULL,
    recipient_user_id UUID NOT NULL,
    title VARCHAR(160) NOT NULL,
    message VARCHAR(1000) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    read_at TIMESTAMPTZ,

    CONSTRAINT fk_notification_failure_alert_outbox
        FOREIGN KEY (notification_outbox_id)
        REFERENCES public.notification_outbox(id) ON DELETE RESTRICT,
    CONSTRAINT fk_notification_failure_alert_recipient
        FOREIGN KEY (recipient_user_id)
        REFERENCES public.users(id) ON DELETE RESTRICT
);

CREATE UNIQUE INDEX uq_notification_failure_alert_outbox
    ON public.notification_failure_alerts (notification_outbox_id);

CREATE INDEX ix_notification_failure_alerts_recipient
    ON public.notification_failure_alerts (recipient_user_id, created_at DESC);

COMMENT ON TABLE public.notification_outbox IS
    'Durable delivery queue for email notifications. Provider acceptance, not inbox delivery, is the success boundary.';
COMMENT ON TABLE public.notification_failure_alerts IS
    'In-app alerts created when an email notification has not been accepted by its provider within 24 hours.';

COMMIT;
