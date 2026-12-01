DROP TYPE IF EXISTS customer_list_type CASCADE; CREATE TYPE customer_list_type AS ENUM ('public', 'private', 'temporary', 'pool', 'org_pool_allocation');
DROP TYPE IF EXISTS customer_list_optin CASCADE; CREATE TYPE customer_list_optin AS ENUM ('single', 'double');
DROP TYPE IF EXISTS customer_list_status CASCADE; CREATE TYPE customer_list_status AS ENUM ('active', 'archived');
DROP TYPE IF EXISTS customer_status CASCADE; CREATE TYPE customer_status AS ENUM ('enabled', 'disabled', 'blocklisted');
DROP TYPE IF EXISTS subscription_status CASCADE; CREATE TYPE subscription_status AS ENUM ('unconfirmed', 'confirmed', 'unsubscribed');
DROP TYPE IF EXISTS campaign_status CASCADE; CREATE TYPE campaign_status AS ENUM ('draft', 'running', 'scheduled', 'paused', 'deferred', 'cancelled', 'finished');
DROP TYPE IF EXISTS campaign_type CASCADE; CREATE TYPE campaign_type AS ENUM ('regular', 'optin');
DROP TYPE IF EXISTS campaign_recipient_status CASCADE; CREATE TYPE campaign_recipient_status AS ENUM ('pending', 'queued', 'deferred', 'sent', 'cancelled', 'failed');
DROP TYPE IF EXISTS content_type CASCADE; CREATE TYPE content_type AS ENUM ('richtext', 'html', 'plain', 'markdown', 'visual');
DROP TYPE IF EXISTS bounce_type CASCADE; CREATE TYPE bounce_type AS ENUM ('soft', 'hard', 'complaint');
DROP TYPE IF EXISTS template_type CASCADE; CREATE TYPE template_type AS ENUM ('campaign', 'campaign_visual', 'tx');
DROP TYPE IF EXISTS user_type CASCADE; CREATE TYPE user_type AS ENUM ('user', 'api');
DROP TYPE IF EXISTS user_status CASCADE; CREATE TYPE user_status AS ENUM ('enabled', 'disabled');
DROP TYPE IF EXISTS role_type CASCADE; CREATE TYPE role_type AS ENUM ('user', 'customer_list');
DROP TYPE IF EXISTS twofa_type CASCADE; CREATE TYPE twofa_type AS ENUM ('none', 'totp');

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Organization tenancy tables are declared after users below because they
-- reference user IDs. Drop them explicitly on a destructive fresh install.
DROP TABLE IF EXISTS audit_events CASCADE;
DROP TABLE IF EXISTS reply_bounce_events CASCADE;
DROP TABLE IF EXISTS reply_mailbox_scan_cursors CASCADE;
DROP TABLE IF EXISTS reply_ai_events CASCADE;
DROP TABLE IF EXISTS reply_forward_messages CASCADE;
DROP TABLE IF EXISTS reply_forward_rules CASCADE;
DROP TABLE IF EXISTS reply_mailboxes CASCADE;
DROP TABLE IF EXISTS organization_invites CASCADE;
DROP TABLE IF EXISTS organization_join_requests CASCADE;
DROP TABLE IF EXISTS organization_members CASCADE;
DROP TABLE IF EXISTS organizations CASCADE;

-- customers
DROP TABLE IF EXISTS customer_uuid_aliases CASCADE;
DROP TABLE IF EXISTS customers CASCADE;
CREATE TABLE customers (
    id              SERIAL PRIMARY KEY,
    uuid uuid       NOT NULL UNIQUE,
    email           TEXT NOT NULL UNIQUE,
    name            TEXT NOT NULL,
    attribs         JSONB NOT NULL DEFAULT '{}',
    status          customer_status NOT NULL DEFAULT 'enabled',
    customer_code   TEXT NOT NULL DEFAULT '',

    created_at      TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at      TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
DROP INDEX IF EXISTS idx_subs_email; CREATE UNIQUE INDEX idx_subs_email ON customers(LOWER(email));
DROP INDEX IF EXISTS idx_subs_status; CREATE INDEX idx_subs_status ON customers(status);
DROP INDEX IF EXISTS idx_subs_customer_code; CREATE INDEX idx_subs_customer_code ON customers(customer_code);
DROP INDEX IF EXISTS idx_subs_id_status; CREATE INDEX idx_subs_id_status ON customers(id, status);
DROP INDEX IF EXISTS idx_subs_created_at; CREATE INDEX idx_subs_created_at ON customers(created_at);
DROP INDEX IF EXISTS idx_subs_updated_at; CREATE INDEX idx_subs_updated_at ON customers(updated_at);

-- A customer can be merged into another record when scoped e-mail
-- duplicates are reconciled. Preserve previous UUIDs so delivered campaign
-- URLs continue resolving to the retained customer.
CREATE TABLE customer_uuid_aliases (
    uuid          UUID PRIMARY KEY,
    customer_id INTEGER NOT NULL REFERENCES customers(id) ON DELETE CASCADE ON UPDATE CASCADE,
    created_at    TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);
CREATE INDEX idx_customer_uuid_aliases_customer_id ON customer_uuid_aliases(customer_id);

-- customer_lists
DROP TABLE IF EXISTS customer_lists CASCADE;
CREATE TABLE customer_lists (
    id              SERIAL PRIMARY KEY,
    uuid            uuid NOT NULL UNIQUE,
    name            TEXT NOT NULL,
    type            customer_list_type NOT NULL,
    optin           customer_list_optin NOT NULL DEFAULT 'single',
    status          customer_list_status NOT NULL DEFAULT 'active',
    tags            VARCHAR(100)[],
    description     TEXT NOT NULL DEFAULT '',
    mask_emails     BOOLEAN NOT NULL DEFAULT false,
    pool_parent_id  INTEGER NULL REFERENCES customer_lists(id) ON DELETE CASCADE,

    created_at      TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at      TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
DROP INDEX IF EXISTS idx_lists_type; CREATE INDEX idx_lists_type ON customer_lists(type);
DROP INDEX IF EXISTS idx_lists_optin; CREATE INDEX idx_lists_optin ON customer_lists(optin);
DROP INDEX IF EXISTS idx_lists_status; CREATE INDEX idx_lists_status ON customer_lists(status);
DROP INDEX IF EXISTS idx_lists_name; CREATE INDEX idx_lists_name ON customer_lists(name);
DROP INDEX IF EXISTS idx_lists_created_at; CREATE INDEX idx_lists_created_at ON customer_lists(created_at);
DROP INDEX IF EXISTS idx_lists_updated_at; CREATE INDEX idx_lists_updated_at ON customer_lists(updated_at);
DROP INDEX IF EXISTS idx_customer_lists_pool_parent; CREATE INDEX idx_customer_lists_pool_parent ON customer_lists(pool_parent_id);


DROP TABLE IF EXISTS customer_list_memberships CASCADE;
CREATE TABLE customer_list_memberships (
    customer_id      INTEGER REFERENCES customers(id) ON DELETE CASCADE ON UPDATE CASCADE,
    customer_list_id            INTEGER NULL REFERENCES customer_lists(id) ON DELETE CASCADE ON UPDATE CASCADE,
    meta               JSONB NOT NULL DEFAULT '{}',
    status             subscription_status NOT NULL DEFAULT 'unconfirmed',

    created_at         TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at         TIMESTAMP WITH TIME ZONE DEFAULT NOW(),

    PRIMARY KEY(customer_id, customer_list_id)
);
DROP INDEX IF EXISTS idx_sub_lists_sub_id; CREATE INDEX idx_sub_lists_sub_id ON customer_list_memberships(customer_id);
DROP INDEX IF EXISTS idx_sub_lists_customer_list_id; CREATE INDEX idx_sub_lists_customer_list_id ON customer_list_memberships(customer_list_id);
DROP INDEX IF EXISTS idx_sub_lists_status; CREATE INDEX idx_sub_lists_status ON customer_list_memberships(status);

-- templates
DROP TABLE IF EXISTS templates CASCADE;
CREATE TABLE templates (
    name_fallback JSONB NOT NULL DEFAULT '{}'::jsonb,
    id              SERIAL PRIMARY KEY,
    name            TEXT NOT NULL,
    type            template_type NOT NULL DEFAULT 'campaign',
    subject         TEXT NOT NULL,
    body            TEXT NOT NULL,
    body_source     TEXT NULL,
    is_default      BOOLEAN NOT NULL DEFAULT false,

    created_at      TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at      TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
CREATE UNIQUE INDEX ON templates (is_default) WHERE is_default = true;

-- campaigns
DROP TABLE IF EXISTS campaigns CASCADE;
CREATE TABLE campaigns (
    name_fallback JSONB NOT NULL DEFAULT '{}'::jsonb,
    id               SERIAL PRIMARY KEY,
    uuid uuid        NOT NULL UNIQUE,
    name             TEXT NOT NULL,
    subject          TEXT NOT NULL,
    from_email       TEXT NOT NULL,
    body             TEXT NOT NULL,
    body_source      TEXT NULL,
    altbody          TEXT NULL,
    content_type     content_type NOT NULL DEFAULT 'richtext',
    send_at          TIMESTAMP WITH TIME ZONE,
    headers          JSONB NOT NULL DEFAULT '[]',
    attribs          JSONB NOT NULL DEFAULT '{}',
    status           campaign_status NOT NULL DEFAULT 'draft',
    -- Regular e-mail campaigns are capped at 300 messages per local day by
    -- default. SMTP server quotas may impose a lower effective limit.
    daily_send_limit INT NOT NULL DEFAULT 300,
    daily_resume_time TEXT NOT NULL DEFAULT '09:00',
    next_resume_at   TIMESTAMP WITH TIME ZONE,
    tags             VARCHAR(100)[],

    -- Public-pool audience scope. 'organization' keeps the legacy
    -- single-organization resolution (the campaign workspace's pool
    -- allocation). 'all_organizations' marks a platform-level campaign that
    -- resolves every active organization's pool allocation of the selected
    -- first-level pool, rotates organizations fairly and sends each recipient
    -- through the target organization's member SMTP pool.
    smtp_source         TEXT NOT NULL DEFAULT 'personal' CHECK (smtp_source IN ('personal', 'organization')),
    smtp_pool_id        BIGINT,
    smtp_rate_limit     INT NOT NULL DEFAULT 5 CHECK (smtp_rate_limit BETWEEN 0 AND 1000000),
    pool_reply_priority TEXT NOT NULL DEFAULT 'contact_first' CHECK (pool_reply_priority IN ('contact_first','organization_first')),
    pool_scope          TEXT NOT NULL DEFAULT 'organization' CHECK (pool_scope IN ('organization', 'all_organizations')),
    -- Round-robin position into the campaign's persisted organization order.
    -- It advances whenever a recipient is claimed for an organization, so a
    -- paused/restarted campaign resumes rotating where it stopped.
    pool_next_org_index INT NOT NULL DEFAULT 0,

    -- The subscription statuses of customers to which a campaign will be sent.
    -- For opt-in campaigns, this will be 'unsubscribed'.
    type campaign_type DEFAULT 'regular',

    -- The ID of the messenger backend used to send this campaign.
    messenger        TEXT NOT NULL,
    template_id      INTEGER REFERENCES templates(id) ON DELETE SET NULL,

    -- Progress and stats. planned_total is the historical audience size. It
    -- only grows after the first send starts, so deleting customers or lists
    -- cannot shrink the planned count of a finished campaign. to_send remains
    -- the live, sendable remainder for the scheduler.
    planned_total      INT NOT NULL DEFAULT 0,
    to_send            INT NOT NULL DEFAULT 0,
    sent               INT NOT NULL DEFAULT 0,
    send_errors        INT NOT NULL DEFAULT 0 CHECK (send_errors >= 0),
    retry_mode         BOOLEAN NOT NULL DEFAULT false,
    max_customer_id  INT NOT NULL DEFAULT 0,
    last_customer_id INT NOT NULL DEFAULT 0,

    -- Publishing.
    archive             BOOLEAN NOT NULL DEFAULT false,
    archive_slug        TEXT NULL UNIQUE,
    archive_template_id INTEGER REFERENCES templates(id) ON DELETE SET NULL,
    archive_meta        JSONB NOT NULL DEFAULT '{}',
    auto_track_links    BOOLEAN NOT NULL DEFAULT false,
    tracking_links_mapped BOOLEAN NOT NULL DEFAULT true,

    -- Manual, campaign-wide language of the attachment section appended to
    -- e-mail bodies. Every recipient sees this language; it is not detected
    -- from customer data.
    attachment_lang TEXT NOT NULL DEFAULT 'en'
        CHECK (attachment_lang IN ('en','zh-CN','zh-TW','es','fr','de','pt','it','ru','ja','ko')),

    started_at       TIMESTAMP WITH TIME ZONE,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
DROP INDEX IF EXISTS idx_camps_status; CREATE INDEX idx_camps_status ON campaigns(status);
DROP INDEX IF EXISTS idx_camps_name; CREATE INDEX idx_camps_name ON campaigns(name);
DROP INDEX IF EXISTS idx_camps_next_resume_at; CREATE INDEX idx_camps_next_resume_at ON campaigns(next_resume_at);
DROP INDEX IF EXISTS idx_camps_created_at; CREATE INDEX idx_camps_created_at ON campaigns(created_at);
DROP INDEX IF EXISTS idx_camps_updated_at; CREATE INDEX idx_camps_updated_at ON campaigns(updated_at);


DROP TABLE IF EXISTS campaign_customer_lists CASCADE;
CREATE TABLE campaign_customer_lists (
    id           BIGSERIAL PRIMARY KEY,
    campaign_id  INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE ON UPDATE CASCADE,

    -- CustomerLists may be deleted, so customer_list_id is nullable
    -- and a copy of the original customer_list name is maintained here.
    customer_list_id      INTEGER NULL REFERENCES customer_lists(id) ON DELETE SET NULL ON UPDATE CASCADE,
    customer_list_name    TEXT NOT NULL DEFAULT ''
);
CREATE UNIQUE INDEX ON campaign_customer_lists (campaign_id, customer_list_id);
DROP INDEX IF EXISTS idx_camp_lists_camp_id; CREATE INDEX idx_camp_lists_camp_id ON campaign_customer_lists(campaign_id);
DROP INDEX IF EXISTS idx_camp_lists_customer_list_id; CREATE INDEX idx_camp_lists_customer_list_id ON campaign_customer_lists(customer_list_id);

DROP TABLE IF EXISTS campaign_recipients CASCADE;
CREATE TABLE campaign_recipients (
    campaign_id    INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE ON UPDATE CASCADE,
    -- This is an immutable historical reference, not a live foreign key:
    -- recipient snapshots must survive customer deletion. Every query that
    -- sends or counts a live recipient joins customers explicitly.
    customer_id  INTEGER NOT NULL,
    status         campaign_recipient_status NOT NULL DEFAULT 'pending',
    retry_selected BOOLEAN NOT NULL DEFAULT false,
    email_snapshot TEXT,
	 reply_to_snapshot TEXT,
    name_snapshot  TEXT,
    attribs_snapshot JSONB,
    sent_at        TIMESTAMP WITH TIME ZONE,
    created_at     TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at     TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    PRIMARY KEY (campaign_id, customer_id)
);
DROP INDEX IF EXISTS idx_camp_recipients_status; CREATE INDEX idx_camp_recipients_status ON campaign_recipients(campaign_id, status, customer_id);
CREATE INDEX campaign_recipients_retry_idx ON campaign_recipients(campaign_id,customer_id) WHERE retry_selected;
DROP INDEX IF EXISTS idx_camp_recipients_sub_id; CREATE INDEX idx_camp_recipients_sub_id ON campaign_recipients(customer_id);

DROP TABLE IF EXISTS smtp_daily_usage CASCADE;
CREATE TABLE smtp_daily_usage (
    smtp_uuid    uuid NOT NULL,
    usage_date   DATE NOT NULL,
    sent_count   INT NOT NULL DEFAULT 0,
    updated_at   TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    PRIMARY KEY (smtp_uuid, usage_date)
);

DROP TABLE IF EXISTS campaign_daily_usage CASCADE;
CREATE TABLE campaign_daily_usage (
    campaign_id  INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE ON UPDATE CASCADE,
    usage_date   DATE NOT NULL,
    sent_count   INT NOT NULL DEFAULT 0,
    updated_at   TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    PRIMARY KEY (campaign_id, usage_date)
);

DROP TABLE IF EXISTS campaign_views CASCADE;
CREATE TABLE campaign_views (
    id               BIGSERIAL PRIMARY KEY,
    campaign_id      INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE ON UPDATE CASCADE,

    -- Customers may be deleted, but the view counts should remain.
    customer_id    INTEGER NULL REFERENCES customers(id) ON DELETE SET NULL ON UPDATE CASCADE,
    -- Approximate IP geolocation captured at open time. Raw IPs are not stored.
    country_code     TEXT NOT NULL DEFAULT '',
    country          TEXT NOT NULL DEFAULT '',
    region           TEXT NOT NULL DEFAULT '',
    city             TEXT NOT NULL DEFAULT '',
    latitude         DOUBLE PRECISION NULL,
    longitude        DOUBLE PRECISION NULL,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
DROP INDEX IF EXISTS idx_views_camp_id; CREATE INDEX idx_views_camp_id ON campaign_views(campaign_id);
DROP INDEX IF EXISTS idx_views_customer_id; CREATE INDEX idx_views_customer_id ON campaign_views(customer_id);
DROP INDEX IF EXISTS idx_views_date; CREATE INDEX idx_views_date ON campaign_views(created_at);

-- media
DROP TABLE IF EXISTS media_folders CASCADE;
DROP TABLE IF EXISTS media CASCADE;
CREATE TABLE media (
    id               SERIAL PRIMARY KEY,
    uuid uuid        NOT NULL UNIQUE,
    provider         TEXT NOT NULL DEFAULT '',
    filename         TEXT NOT NULL,
    content_type     TEXT NOT NULL DEFAULT 'application/octet-stream',
    thumb            TEXT NOT NULL,
    meta             JSONB NOT NULL DEFAULT '{}',
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
DROP INDEX IF EXISTS idx_media_filename; CREATE INDEX idx_media_filename ON media(provider, filename);

-- campaign_media
DROP TABLE IF EXISTS campaign_media CASCADE;
CREATE TABLE campaign_media (
    campaign_id  INTEGER REFERENCES campaigns(id) ON DELETE CASCADE ON UPDATE CASCADE,

    -- Media items may be deleted, so media_id is nullable
    -- and a copy of the original name is maintained here.
    media_id     INTEGER NULL REFERENCES media(id) ON DELETE SET NULL ON UPDATE CASCADE,

    filename     TEXT NOT NULL DEFAULT ''
);
DROP INDEX IF EXISTS idx_camp_media_id; CREATE UNIQUE INDEX idx_camp_media_id ON campaign_media (campaign_id, media_id);
DROP INDEX IF EXISTS idx_camp_media_camp_id; CREATE INDEX idx_camp_media_camp_id ON campaign_media(campaign_id);

-- template_media
CREATE TABLE template_media (
    template_id  INTEGER REFERENCES templates(id) ON DELETE CASCADE ON UPDATE CASCADE,

    -- Media items may be deleted, so media_id is nullable
    -- and a copy of the original name is maintained here.
    media_id     INTEGER NULL REFERENCES media(id) ON DELETE SET NULL ON UPDATE CASCADE,

    filename     TEXT NOT NULL DEFAULT ''
);
CREATE UNIQUE INDEX idx_template_media_id ON template_media (template_id, media_id);
CREATE INDEX idx_template_media_template_id ON template_media(template_id);


-- links
DROP TABLE IF EXISTS links CASCADE;
CREATE TABLE links (
    id               SERIAL PRIMARY KEY,
    uuid uuid        NOT NULL UNIQUE,
    url              TEXT NOT NULL UNIQUE,
    category         TEXT NOT NULL DEFAULT 'link',
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    CONSTRAINT links_category_check CHECK (category IN ('link','attachment','unsubscribe'))
);

DROP TABLE IF EXISTS campaign_links CASCADE;
CREATE TABLE campaign_links (
    campaign_id      INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE ON UPDATE CASCADE,
    link_id          INTEGER NOT NULL REFERENCES links(id) ON DELETE CASCADE ON UPDATE CASCADE,
    PRIMARY KEY (campaign_id, link_id)
);
DROP INDEX IF EXISTS idx_campaign_links_link_id; CREATE INDEX idx_campaign_links_link_id ON campaign_links(link_id);

DROP TABLE IF EXISTS link_clicks CASCADE;
CREATE TABLE link_clicks (
    id               BIGSERIAL PRIMARY KEY,
    campaign_id      INTEGER NULL REFERENCES campaigns(id) ON DELETE CASCADE ON UPDATE CASCADE,
    link_id          INTEGER NOT NULL REFERENCES links(id) ON DELETE CASCADE ON UPDATE CASCADE,

    -- Customers may be deleted, but the link counts should remain.
    customer_id    INTEGER NULL REFERENCES customers(id) ON DELETE SET NULL ON UPDATE CASCADE,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
DROP INDEX IF EXISTS idx_clicks_camp_id; CREATE INDEX idx_clicks_camp_id ON link_clicks(campaign_id);
DROP INDEX IF EXISTS idx_clicks_link_id; CREATE INDEX idx_clicks_link_id ON link_clicks(link_id);
DROP INDEX IF EXISTS idx_clicks_sub_id; CREATE INDEX idx_clicks_sub_id ON link_clicks(customer_id);
DROP INDEX IF EXISTS idx_clicks_date; CREATE INDEX idx_clicks_date ON link_clicks(created_at);

-- Durable recipient links are distinct from authenticated media-library URLs.
CREATE TABLE email_media_links (
    media_id INTEGER PRIMARY KEY REFERENCES media(id) ON DELETE CASCADE,
    token UUID NOT NULL UNIQUE,
    filename TEXT NOT NULL,
    media_uuid UUID NOT NULL,
    organization_id INTEGER,
    owner_user_id INTEGER,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- settings
DROP TABLE IF EXISTS settings CASCADE;
CREATE TABLE settings (
    key             TEXT NOT NULL UNIQUE,
    value           JSONB NOT NULL DEFAULT '{}',
    updated_at      TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
DROP INDEX IF EXISTS idx_settings_key; CREATE INDEX idx_settings_key ON settings(key);
INSERT INTO settings (key, value) VALUES
	('customer.custom_fields', '[]'),
    ('app.site_name', '"Mailing customer_list"'),
    ('app.root_url', '"http://localhost:9000"'),
    ('app.favicon_url', '""'),
    ('app.from_email', '"listmonk <noreply@listmonk.yoursite.com>"'),
    ('app.logo_url', '""'),
    ('app.concurrency', '10'),
    ('app.message_rate', '10'),
    ('app.batch_size', '1000'),
    ('app.max_send_errors', '1000'),
    ('app.send_error_alert_enabled', 'true'),
    ('app.send_error_alert_window', '"5m"'),
    ('app.send_error_alert_threshold', '50'),
    ('app.send_error_alert_cooldown', '"30m"'),
    ('app.message_sliding_window', 'false'),
    ('app.message_sliding_window_duration', '"1h"'),
    ('app.message_sliding_window_rate', '10000'),
    ('app.cache_slow_queries', 'false'),
    ('app.cache_slow_queries_interval', '"0 3 * * *"'),
    ('app.enable_public_archive', 'true'),
    ('app.enable_public_subscription_page', 'true'),
    ('app.enable_public_archive_rss_content', 'true'),
    ('app.send_optin_confirmation', 'true'),
    ('app.check_updates', 'true'),
    ('app.notify_emails', '[]'),
    ('app.lang', '"zh-CN"'),
    ('privacy.individual_tracking', 'false'),
    ('privacy.disable_tracking', 'false'),
    ('privacy.unsubscribe_header', 'true'),
    ('privacy.allow_blocklist', 'true'),
    ('privacy.allow_export', 'true'),
    ('privacy.allow_wipe', 'true'),
    ('privacy.allow_preferences', 'true'),
    ('privacy.exportable', '["profile", "subscriptions", "campaign_views", "link_clicks"]'),
    ('privacy.domain_blocklist', '[]'),
    ('privacy.domain_allowlist', '[]'),
    ('privacy.record_optin_ip', 'false'),
    ('security.captcha', '{"altcha": {"enabled": false, "complexity": 300000}, "hcaptcha": {"enabled": false, "key": "", "secret": ""}}'),
    ('security.oidc', '{"enabled": false, "provider_url": "", "provider_name": "", "client_id": "", "client_secret": "", "auto_create_users": false, "default_user_role_id": null, "default_list_role_id": null}'),
    ('security.cors_origins', '[]'),
    ('upload.provider', '"filesystem"'),
    ('upload.max_file_size', '5000'),
    ('upload.extensions', '["jpg","jpeg","png","gif","svg","*"]'),
    ('upload.filesystem.upload_path', '"uploads"'),
    ('upload.filesystem.upload_uri', '"/uploads"'),
    ('upload.s3.url', '"https://ap-south-1.s3.amazonaws.com"'),
    ('upload.s3.public_url', '""'),
    ('upload.s3.aws_access_key_id', '""'),
    ('upload.s3.aws_secret_access_key', '""'),
    ('upload.s3.aws_default_region', '"ap-south-1"'),
    ('upload.s3.bucket', '""'),
    ('upload.s3.bucket_domain', '""'),
    ('upload.s3.bucket_path', '"/"'),
    ('upload.s3.bucket_type', '"public"'),
    ('upload.s3.expiry', '"167h"'),
    ('smtp',
        '[{"enabled":true, "is_primary":true, "from_email":"listmonk <noreply@listmonk.yoursite.com>", "daily_limit":0, "host":"smtp.yoursite.com","port":465,"auth_protocol":"plain","username":"username","password":"password","hello_hostname":"","max_conns":10,"idle_timeout":"15s","wait_timeout":"5s","max_msg_retries":2,"tls_type":"TLS","tls_skip_verify":false,"email_headers":[]}]'),
    ('smtp_delivery', '{"max_conns":10,"max_msg_retries":2,"idle_timeout":"15s","wait_timeout":"5s","send_delay_min":0,"send_delay_max":0,"email_headers":[]}'),
    ('messengers', '[]'),
    ('bounce.enabled', 'false'),
    ('bounce.webhooks_enabled', 'false'),
    ('bounce.actions', '{"soft": {"count": 2, "action": "none"}, "hard": {"count": 1, "action": "blocklist"}, "complaint" : {"count": 1, "action": "blocklist"}}'),
    ('bounce.ses_enabled', 'false'),
    ('bounce.sendgrid_enabled', 'false'),
    ('bounce.sendgrid_key', '""'),
    ('bounce.postmark', '{"enabled": false, "username": "", "password": ""}'),
    ('bounce.forwardemail', '{"enabled": false, "key": ""}'),
    ('bounce.mailboxes',
        '[{"enabled":false, "type": "pop", "host":"pop.yoursite.com","port":995,"auth_protocol":"userpass","username":"username","password":"password","return_path": "bounce@listmonk.yoursite.com","scan_interval":"15m","tls_enabled":true,"tls_skip_verify":false}]'),
    ('reply_ai', '{"enabled": false, "base_url": "", "api_key": "", "model": "", "timeout": "15s", "scan_interval": "60s", "min_confidence": 0.98}'),
    ('appearance.admin.custom_css', '""'),
    ('appearance.admin.custom_js', '""'),
    ('appearance.public.custom_css', '""'),
    ('appearance.public.custom_js', '""'),
    ('maintenance.db', '{"vacuum": false, "vacuum_cron_interval": "0 2 * * *"}');

-- bounces
DROP TABLE IF EXISTS bounces CASCADE;
CREATE TABLE bounces (
    id               SERIAL PRIMARY KEY,
    customer_id    INTEGER NULL REFERENCES customers(id) ON DELETE CASCADE ON UPDATE CASCADE,
    pool_contact_id BIGINT NULL,
    source_pool_id INTEGER NULL,
    source_allocation_id BIGINT NULL,
    source_organization_id BIGINT NULL,
    campaign_id      INTEGER NULL REFERENCES campaigns(id) ON DELETE SET NULL ON UPDATE CASCADE,
    type             bounce_type NOT NULL DEFAULT 'hard',
    source           TEXT NOT NULL DEFAULT '',
    meta             JSONB NOT NULL DEFAULT '{}',
    reply_ai_event_id BIGINT NULL UNIQUE,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
DROP INDEX IF EXISTS idx_bounces_sub_id; CREATE INDEX idx_bounces_sub_id ON bounces(customer_id);
DROP INDEX IF EXISTS idx_bounces_camp_id; CREATE INDEX idx_bounces_camp_id ON bounces(campaign_id);
DROP INDEX IF EXISTS idx_bounces_source; CREATE INDEX idx_bounces_source ON bounces(source);
DROP INDEX IF EXISTS idx_bounces_date; CREATE INDEX idx_bounces_date ON bounces(created_at);

-- roles
DROP TABLE IF EXISTS roles CASCADE;
CREATE TABLE roles (
    id               SERIAL PRIMARY KEY,
    type             role_type NOT NULL DEFAULT 'user',
    parent_id        INTEGER NULL REFERENCES roles(id) ON DELETE CASCADE ON UPDATE CASCADE,
    customer_list_id          INTEGER NULL REFERENCES customer_lists(id) ON DELETE CASCADE ON UPDATE CASCADE,
    permissions      TEXT[] NOT NULL DEFAULT '{}',
    name             TEXT NULL,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
CREATE UNIQUE INDEX idx_roles ON roles (parent_id, customer_list_id);
CREATE UNIQUE INDEX idx_roles_name ON roles (type, name) WHERE name IS NOT NULL;

-- users
DROP TABLE IF EXISTS users CASCADE;
CREATE TABLE users (
    id               SERIAL PRIMARY KEY,
    username         TEXT NOT NULL UNIQUE,
    password_login   BOOLEAN NOT NULL DEFAULT false,
    password         TEXT NULL,
    email            TEXT NOT NULL UNIQUE,
    name             TEXT NOT NULL,
    attribs          JSONB NOT NULL DEFAULT '{}',
    avatar           TEXT NULL,
    type             user_type NOT NULL DEFAULT 'user',
    user_role_id     INTEGER NOT NULL REFERENCES roles(id) ON DELETE RESTRICT,
    list_role_id     INTEGER NULL REFERENCES roles(id) ON DELETE CASCADE,
    status           user_status NOT NULL DEFAULT 'disabled',
    twofa_type       twofa_type NOT NULL DEFAULT 'none',
    twofa_key        TEXT NULL,
    loggedin_at      TIMESTAMP WITH TIME ZONE NULL,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE TABLE integration_tokens (
    id               SERIAL PRIMARY KEY,
    user_id          INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE ON UPDATE CASCADE,
    kind             TEXT NOT NULL DEFAULT 'service' CHECK (kind IN ('service', 'personal')),
    workspace_organization_id BIGINT NULL,
    name             TEXT NOT NULL,
    token_hash       TEXT NOT NULL UNIQUE,
    scopes           TEXT[] NOT NULL DEFAULT '{}',
    expires_at       TIMESTAMP WITH TIME ZONE NULL,
    last_used_at     TIMESTAMP WITH TIME ZONE NULL,
    revoked_at       TIMESTAMP WITH TIME ZONE NULL,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    CHECK (kind = 'service' OR expires_at IS NOT NULL)
);
CREATE INDEX idx_integration_tokens_user_id ON integration_tokens(user_id);
CREATE INDEX idx_integration_tokens_active ON integration_tokens(user_id, revoked_at);
CREATE INDEX idx_integration_tokens_personal_workspace
    ON integration_tokens(user_id, workspace_organization_id, expires_at)
    WHERE kind = 'personal' AND revoked_at IS NULL;

-- personal SMTP servers
-- These credentials permanently belong to the account that created them.
-- They are deliberately separate from settings.smtp, which is the platform
-- system SMTP used for password resets and other system notifications.
DROP TABLE IF EXISTS user_smtp_daily_usage CASCADE;
DROP TABLE IF EXISTS user_smtp_servers CASCADE;
CREATE TABLE user_smtp_servers (
    id               SERIAL PRIMARY KEY,
    uuid             UUID NOT NULL UNIQUE,
    user_id          INTEGER REFERENCES users(id) ON DELETE CASCADE ON UPDATE CASCADE,
    name             TEXT NOT NULL DEFAULT '',
    enabled          BOOLEAN NOT NULL DEFAULT TRUE,
    from_email       TEXT NOT NULL DEFAULT '',
    daily_limit      INT NOT NULL DEFAULT 0 CHECK (daily_limit >= 0),
    host             TEXT NOT NULL DEFAULT '',
    hello_hostname   TEXT NOT NULL DEFAULT '',
    port             INT NOT NULL DEFAULT 465 CHECK (port > 0 AND port <= 65535),
    auth_protocol    TEXT NOT NULL DEFAULT 'plain' CHECK (auth_protocol IN ('plain', 'login', 'cram', 'none')),
    username         TEXT NOT NULL DEFAULT '',
    password         TEXT NOT NULL DEFAULT '',
    email_headers    JSONB NOT NULL DEFAULT '[]',
    max_conns        INT NOT NULL DEFAULT 10 CHECK (max_conns > 0),
    max_msg_retries  INT NOT NULL DEFAULT 2 CHECK (max_msg_retries > 0),
    idle_timeout     TEXT NOT NULL DEFAULT '15s',
    wait_timeout     TEXT NOT NULL DEFAULT '5s',
    tls_type         TEXT NOT NULL DEFAULT 'TLS' CHECK (tls_type IN ('none', 'TLS', 'STARTTLS')),
    tls_skip_verify  BOOLEAN NOT NULL DEFAULT FALSE,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
CREATE INDEX idx_user_smtp_servers_user_enabled ON user_smtp_servers(user_id, enabled);
CREATE UNIQUE INDEX idx_user_smtp_servers_user_name ON user_smtp_servers(user_id, LOWER(name)) WHERE name <> '';

CREATE TABLE user_smtp_daily_usage (
    smtp_uuid    UUID NOT NULL REFERENCES user_smtp_servers(uuid) ON DELETE CASCADE ON UPDATE CASCADE,
    usage_date   DATE NOT NULL,
    sent_count   INT NOT NULL DEFAULT 0,
    updated_at   TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    PRIMARY KEY (smtp_uuid, usage_date)
);
CREATE INDEX idx_user_smtp_daily_usage_date ON user_smtp_daily_usage(usage_date);

-- organizations and membership
CREATE TABLE organizations (
    id                 BIGSERIAL PRIMARY KEY,
    name               TEXT NOT NULL,
    description        TEXT NOT NULL DEFAULT '',
    status             TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'archived')),
    created_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    archived_at        TIMESTAMP WITH TIME ZONE,
    created_at         TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at         TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
ALTER TABLE user_smtp_servers ADD COLUMN organization_id BIGINT REFERENCES organizations(id) ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE user_smtp_servers ADD CONSTRAINT smtp_owner_exclusive CHECK ((user_id IS NULL) <> (organization_id IS NULL));
CREATE INDEX idx_smtp_organization_enabled ON user_smtp_servers(organization_id, enabled);
CREATE TABLE organization_smtp_pools (
    id BIGSERIAL PRIMARY KEY,
    organization_id BIGINT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    name TEXT NOT NULL CHECK (LENGTH(TRIM(name)) BETWEEN 1 AND 100),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(id, organization_id)
);
CREATE UNIQUE INDEX idx_organization_smtp_pool_name ON organization_smtp_pools(organization_id, LOWER(name));
ALTER TABLE user_smtp_servers ADD COLUMN smtp_pool_id BIGINT;
ALTER TABLE user_smtp_servers ADD CONSTRAINT smtp_pool_owner FOREIGN KEY(smtp_pool_id, organization_id)
    REFERENCES organization_smtp_pools(id, organization_id) ON DELETE CASCADE;
ALTER TABLE user_smtp_servers ADD CONSTRAINT smtp_pool_required CHECK ((organization_id IS NOT NULL) = (smtp_pool_id IS NOT NULL));
CREATE UNIQUE INDEX idx_smtp_pool_name ON user_smtp_servers(smtp_pool_id, LOWER(name)) WHERE name <> '';
CREATE INDEX idx_smtp_pool_enabled ON user_smtp_servers(smtp_pool_id, enabled);

CREATE UNIQUE INDEX idx_organizations_name_lower ON organizations (LOWER(name));
CREATE INDEX idx_organizations_status ON organizations(status);

CREATE TABLE organization_members (
    organization_id    BIGINT NOT NULL REFERENCES organizations(id) ON DELETE RESTRICT,
    user_id            INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    role               TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('member', 'manager')),
    joined_at          TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    removed_at         TIMESTAMP WITH TIME ZONE,
    removed_by_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    PRIMARY KEY (organization_id, user_id)
);
CREATE INDEX idx_organization_members_user_active ON organization_members(user_id, organization_id) WHERE removed_at IS NULL;
CREATE INDEX idx_organization_members_org_active ON organization_members(organization_id, role) WHERE removed_at IS NULL;

CREATE TABLE organization_join_requests (
    id                   BIGSERIAL PRIMARY KEY,
    requested_name       TEXT NOT NULL,
    description          TEXT NOT NULL DEFAULT '',
    status               TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'withdrawn')),
    requested_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_by_user_id  INTEGER REFERENCES users(id) ON DELETE SET NULL,
    reviewed_at          TIMESTAMP WITH TIME ZONE,
    review_note          TEXT NOT NULL DEFAULT '',
    organization_id      BIGINT REFERENCES organizations(id) ON DELETE SET NULL,
    created_at           TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at           TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX idx_organization_join_requests_pending_name ON organization_join_requests(LOWER(requested_name)) WHERE status = 'pending';
CREATE INDEX idx_organization_join_requests_status ON organization_join_requests(status, created_at DESC);

CREATE TABLE organization_invites (
    id                 BIGSERIAL PRIMARY KEY,
    organization_id    BIGINT NOT NULL REFERENCES organizations(id) ON DELETE RESTRICT,
    name               TEXT NOT NULL DEFAULT '',
    code_hash          TEXT NOT NULL UNIQUE,
    created_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    expires_at         TIMESTAMP WITH TIME ZONE,
    revoked_at         TIMESTAMP WITH TIME ZONE,
    max_uses           INTEGER,
    use_count          INTEGER NOT NULL DEFAULT 0,
    created_at         TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at         TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    CHECK (max_uses IS NULL OR max_uses > 0)
);
CREATE INDEX idx_organization_invites_org_active ON organization_invites(organization_id, created_at DESC) WHERE revoked_at IS NULL;

-- Dedicated 263 customer-reply mailboxes. They are receive-only credentials
-- and intentionally stay separate from account SMTP servers used to send
-- campaigns. A mailbox can be default in each of a user's workspaces.
CREATE TABLE reply_mailboxes (
    id               SERIAL PRIMARY KEY,
    user_id          INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE ON UPDATE CASCADE,
    organization_id  INTEGER NULL REFERENCES organizations(id) ON DELETE CASCADE ON UPDATE CASCADE,
    email            TEXT NOT NULL,
    name             TEXT NOT NULL DEFAULT '',
    username         TEXT NOT NULL DEFAULT '',
    imap_host        TEXT NOT NULL DEFAULT 'imap.263.net',
    imap_port        INTEGER NOT NULL DEFAULT 993 CHECK (imap_port > 0 AND imap_port <= 65535),
    imap_tls         BOOLEAN NOT NULL DEFAULT TRUE,
    folder           TEXT NOT NULL DEFAULT 'INBOX',
    password         TEXT NOT NULL DEFAULT '',
    status           TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','active','retained','disabled')),
    verified_at      TIMESTAMP WITH TIME ZONE NULL,
    is_default       BOOLEAN NOT NULL DEFAULT FALSE,
    ai_enabled       BOOLEAN NOT NULL DEFAULT FALSE,
    bounce_enabled   BOOLEAN NOT NULL DEFAULT FALSE,
    scan_enabled     BOOLEAN NOT NULL DEFAULT FALSE,
    last_sync_at     TIMESTAMP WITH TIME ZONE NULL,
    last_sync_error  TEXT NOT NULL DEFAULT '',
    forward_count    INTEGER NOT NULL DEFAULT 0,
    created_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at       TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
CREATE UNIQUE INDEX idx_reply_mailboxes_user_email
    ON reply_mailboxes(user_id, COALESCE(organization_id, 0), LOWER(email));
CREATE INDEX idx_reply_mailboxes_user_status
    ON reply_mailboxes(user_id, status);
CREATE UNIQUE INDEX idx_reply_mailboxes_user_default
    ON reply_mailboxes(user_id, COALESCE(organization_id, 0))
    WHERE is_default = TRUE AND status IN ('pending','active','retained');

ALTER TABLE campaigns
    ADD COLUMN reply_mailbox_id INTEGER NULL REFERENCES reply_mailboxes(id) ON DELETE SET NULL;

CREATE TABLE reply_forward_rules (
    id                SERIAL PRIMARY KEY,
    reply_mailbox_id  INTEGER NOT NULL REFERENCES reply_mailboxes(id) ON DELETE CASCADE ON UPDATE CASCADE,
    organization_id   INTEGER NOT NULL REFERENCES organizations(id) ON DELETE CASCADE ON UPDATE CASCADE,
    target_user_id    INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE CASCADE,
    target_email      TEXT NOT NULL,
    status            TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','disabled')),
    disabled_at       TIMESTAMP WITH TIME ZONE NULL,
    disabled_by       INTEGER NULL REFERENCES users(id) ON DELETE SET NULL ON UPDATE CASCADE,
    last_error        TEXT NOT NULL DEFAULT '',
    last_forward_at   TIMESTAMP WITH TIME ZONE NULL,
    created_at        TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at        TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    UNIQUE (reply_mailbox_id, organization_id)
);
CREATE INDEX idx_reply_forward_rules_active ON reply_forward_rules(status, reply_mailbox_id);

-- (rule_id, message_key) is the dedupe key: one row per source message, and a
-- send only ever happens for a row that a scan round successfully claimed.
-- Claiming sets status = 'pending' and bumps attempts, so the row doubles as the
-- lease: while updated_at is recent, no other round may take it over. A recorded
-- failure ('failed') is retried with exponential backoff until attempts reaches
-- the ceiling in cmd/reply_forwarder.go (replyForwardMaxAttempts); from there
-- the row is terminal and is left as an inspectable failure:
--   SELECT * FROM reply_forward_messages
--   WHERE status = 'failed' AND attempts >= 5 ORDER BY updated_at DESC;
CREATE TABLE reply_forward_messages (
    id                BIGSERIAL PRIMARY KEY,
    rule_id           INTEGER NOT NULL REFERENCES reply_forward_rules(id) ON DELETE CASCADE ON UPDATE CASCADE,
    message_key       TEXT NOT NULL,
    imap_uid          TEXT NOT NULL DEFAULT '',
    from_email        TEXT NOT NULL DEFAULT '',
    subject           TEXT NOT NULL DEFAULT '',
    status            TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','forwarded','failed')),
    attempts          INTEGER NOT NULL DEFAULT 0,
    last_error        TEXT NOT NULL DEFAULT '',
    received_at       TIMESTAMP WITH TIME ZONE NULL,
    forwarded_at      TIMESTAMP WITH TIME ZONE NULL,
    created_at        TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at        TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    UNIQUE (rule_id, message_key)
);
CREATE INDEX idx_reply_forward_messages_pending ON reply_forward_messages(status, created_at);

-- AI classifications are an idempotent, leased work queue. The normalized
-- message body is cleared once the item reaches a terminal state; the hash and
-- bounded decision fields remain for customer-level audit.
CREATE TABLE reply_mailbox_scan_cursors (
    mailbox_id INTEGER NOT NULL REFERENCES reply_mailboxes(id) ON DELETE CASCADE,
    consumer TEXT NOT NULL CHECK(consumer IN ('ai','forward')),
    connection_hash TEXT NOT NULL,
    uid_validity BIGINT NOT NULL,
    last_uid BIGINT NOT NULL DEFAULT 0,
    PRIMARY KEY(mailbox_id,consumer)
);

CREATE TABLE reply_ai_events (
	 reply_references TEXT NOT NULL DEFAULT '',
    id                BIGSERIAL PRIMARY KEY,
    reply_mailbox_id  INTEGER NOT NULL REFERENCES reply_mailboxes(id) ON DELETE CASCADE ON UPDATE CASCADE,
    customer_id       INTEGER NULL REFERENCES customers(id) ON DELETE SET NULL ON UPDATE CASCADE,
    pool_contact_id   BIGINT NULL,
    pool_id           INTEGER NULL,
    source_allocation_id BIGINT NULL,
    source_organization_id BIGINT NULL,
    message_key       TEXT NOT NULL,
    from_email        TEXT NOT NULL DEFAULT '',
    subject           TEXT NOT NULL DEFAULT '',
    body              TEXT NOT NULL DEFAULT '',
    body_hash         TEXT NOT NULL DEFAULT '',
    intent            TEXT NOT NULL DEFAULT 'other' CHECK (intent IN ('unsubscribe','complaint','product_complaint','other')),
    confidence        DOUBLE PRECISION NOT NULL DEFAULT 0,
    reason_code       TEXT NOT NULL DEFAULT '',
    model             TEXT NOT NULL DEFAULT '',
    action            TEXT NOT NULL DEFAULT 'pending' CHECK (action IN ('pending','ignored','blocklisted')),
    status            TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','processing','processed','ignored','failed')),
    attempts          INTEGER NOT NULL DEFAULT 0,
    last_error        TEXT NOT NULL DEFAULT '',
    received_at       TIMESTAMP WITH TIME ZONE NULL,
    classified_at     TIMESTAMP WITH TIME ZONE NULL,
    actioned_at       TIMESTAMP WITH TIME ZONE NULL,
    next_attempt_at   TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    lease_expires_at  TIMESTAMP WITH TIME ZONE NULL,
    lease_token       UUID NULL,
    created_at        TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at        TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    UNIQUE (reply_mailbox_id, message_key)
);
CREATE INDEX idx_reply_ai_events_claim ON reply_ai_events(status, next_attempt_at, created_at);
CREATE INDEX idx_reply_ai_events_customer ON reply_ai_events(customer_id, created_at DESC);
ALTER TABLE bounces
    ADD CONSTRAINT bounces_reply_ai_event_id_fkey
    FOREIGN KEY (reply_ai_event_id) REFERENCES reply_ai_events(id) ON DELETE SET NULL ON UPDATE CASCADE;

-- Deterministic DSN processing ledger for reply mailboxes. The unique key makes
-- repeated scans and IMAP retries idempotent; the row also powers the per-mailbox
-- processing history. No DSN body is stored.
CREATE TABLE reply_bounce_events (
    id                     BIGSERIAL PRIMARY KEY,
    reply_mailbox_id       INTEGER NOT NULL REFERENCES reply_mailboxes(id) ON DELETE CASCADE ON UPDATE CASCADE,
    message_key            TEXT NOT NULL,
    recipient              TEXT NOT NULL DEFAULT '',
    sender                 TEXT NOT NULL DEFAULT '',
    subject                TEXT NOT NULL DEFAULT '',
    report_status          TEXT NOT NULL DEFAULT '',
    diagnostic             TEXT NOT NULL DEFAULT '',
    bounce_type            TEXT NOT NULL DEFAULT 'unknown'
                           CHECK (bounce_type IN ('hard','soft','unknown')),
    outcome                TEXT NOT NULL DEFAULT 'ignored'
                           CHECK (outcome IN ('recorded','blocklisted','ignored')),
    reason_code            TEXT NOT NULL DEFAULT '',
    campaign_id            INTEGER NULL REFERENCES campaigns(id) ON DELETE SET NULL ON UPDATE CASCADE,
    customer_id            INTEGER NULL REFERENCES customers(id) ON DELETE SET NULL ON UPDATE CASCADE,
    pool_contact_id        BIGINT NULL,
    pool_id                INTEGER NULL,
    source_allocation_id   BIGINT NULL,
    source_organization_id BIGINT NULL,
    action_count           INTEGER NOT NULL DEFAULT 0,
    action_threshold       INTEGER NOT NULL DEFAULT 0,
    created_at             TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    processed_at           TIMESTAMP WITH TIME ZONE NULL,
    UNIQUE (reply_mailbox_id, message_key, recipient)
);
CREATE INDEX idx_reply_bounce_events_mailbox ON reply_bounce_events(reply_mailbox_id, created_at DESC);
CREATE INDEX idx_reply_bounce_events_customer ON reply_bounce_events(customer_id, created_at DESC) WHERE customer_id IS NOT NULL;

-- All user-owned resources receive an explicit tenancy and ownership scope.
-- organization_id is NULL for a personal workspace.
ALTER TABLE customer_lists
    ADD COLUMN organization_id BIGINT REFERENCES organizations(id) ON DELETE RESTRICT,
    ADD COLUMN owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN original_owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN visibility TEXT NOT NULL DEFAULT 'private' CHECK (visibility IN ('private', 'organization', 'global')),
    ADD COLUMN transfer_pending_at TIMESTAMP WITH TIME ZONE;
ALTER TABLE customers
    ADD COLUMN organization_id BIGINT REFERENCES organizations(id) ON DELETE RESTRICT,
    ADD COLUMN owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN original_owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN visibility TEXT NOT NULL DEFAULT 'private' CHECK (visibility IN ('private', 'organization', 'global')),
    ADD COLUMN transfer_pending_at TIMESTAMP WITH TIME ZONE;
ALTER TABLE templates
    ADD COLUMN organization_id BIGINT REFERENCES organizations(id) ON DELETE RESTRICT,
    ADD COLUMN owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN original_owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN visibility TEXT NOT NULL DEFAULT 'private' CHECK (visibility IN ('private', 'organization', 'global')),
    ADD COLUMN transfer_pending_at TIMESTAMP WITH TIME ZONE;
ALTER TABLE campaigns
    ADD COLUMN organization_id BIGINT REFERENCES organizations(id) ON DELETE RESTRICT,
    ADD COLUMN owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN original_owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN visibility TEXT NOT NULL DEFAULT 'private' CHECK (visibility IN ('private', 'organization', 'global')),
    ADD COLUMN transfer_pending_at TIMESTAMP WITH TIME ZONE;
ALTER TABLE campaigns ADD CONSTRAINT campaign_smtp_pool_fk FOREIGN KEY(smtp_pool_id)
    REFERENCES organization_smtp_pools(id) ON DELETE RESTRICT;
ALTER TABLE campaigns ADD CONSTRAINT campaign_smtp_pool_owner FOREIGN KEY(smtp_pool_id, organization_id)
    REFERENCES organization_smtp_pools(id, organization_id) ON DELETE RESTRICT;
ALTER TABLE media
    ADD COLUMN organization_id BIGINT REFERENCES organizations(id) ON DELETE RESTRICT,
    ADD COLUMN owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN original_owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN visibility TEXT NOT NULL DEFAULT 'private' CHECK (visibility IN ('private', 'organization', 'global')),
    ADD COLUMN transfer_pending_at TIMESTAMP WITH TIME ZONE,
    ADD COLUMN folder_id INTEGER;

-- Media folders are logical workspace containers. Provider object names stay
-- flat so historical /uploads links and cloned media remain valid. Personal
-- folders default to private. Folder visibility may explicitly share the
-- directory with organization members or all signed-in users.
CREATE TABLE media_folders (
    id                SERIAL PRIMARY KEY,
    name              TEXT NOT NULL CHECK (name <> ''),
    parent_id         INTEGER NULL REFERENCES media_folders(id) ON DELETE SET NULL,
    organization_id   BIGINT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    owner_user_id     INTEGER NULL REFERENCES users(id) ON DELETE SET NULL,
    created_by_user_id INTEGER NULL REFERENCES users(id) ON DELETE SET NULL,
    visibility        TEXT NOT NULL DEFAULT 'private',
    created_at        TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at        TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    CHECK (organization_id IS NOT NULL OR owner_user_id IS NOT NULL),
    CONSTRAINT media_folders_visibility_check CHECK (visibility IN ('private', 'organization', 'global')
        AND (visibility <> 'organization' OR organization_id IS NOT NULL))
);

ALTER TABLE media
    ADD CONSTRAINT media_folder_id_fkey
    FOREIGN KEY (folder_id) REFERENCES media_folders(id) ON DELETE SET NULL;

CREATE INDEX idx_media_folder_id ON media(folder_id);
CREATE INDEX idx_media_folders_parent_id ON media_folders(parent_id);
CREATE UNIQUE INDEX idx_media_folders_org_parent_name
    ON media_folders (organization_id, COALESCE(parent_id, 0), LOWER(name))
    WHERE organization_id IS NOT NULL;
CREATE UNIQUE INDEX idx_media_folders_personal_parent_name
    ON media_folders (owner_user_id, COALESCE(parent_id, 0), LOWER(name))
    WHERE organization_id IS NULL;

CREATE INDEX idx_lists_workspace_owner ON customer_lists(organization_id, owner_user_id);
CREATE INDEX idx_customers_workspace_owner ON customers(organization_id, owner_user_id);
CREATE INDEX idx_templates_workspace_owner_visibility ON templates(organization_id, owner_user_id, visibility);
CREATE INDEX idx_campaigns_workspace_owner_visibility ON campaigns(organization_id, owner_user_id, visibility);
CREATE INDEX idx_media_workspace_owner ON media(organization_id, owner_user_id);

ALTER TABLE customers DROP CONSTRAINT customers_email_key;
DROP INDEX idx_subs_email;
CREATE UNIQUE INDEX idx_customers_scope_owner_email
    ON customers ((COALESCE(organization_id, 0)), owner_user_id, LOWER(email))
    WHERE owner_user_id IS NOT NULL;

-- Defaults are local to an owner in a personal or organization workspace.
DROP INDEX IF EXISTS templates_is_default_idx;
CREATE UNIQUE INDEX idx_templates_workspace_default
    ON templates ((COALESCE(organization_id, 0)), owner_user_id)
    WHERE is_default AND owner_user_id IS NOT NULL;

-- user sessions
DROP TABLE IF EXISTS sessions CASCADE;
CREATE TABLE sessions (
    id TEXT NOT NULL PRIMARY KEY,
    data JSONB DEFAULT '{}'::jsonb NOT NULL,
    created_at TIMESTAMP WITHOUT TIME ZONE DEFAULT now() NOT NULL
);
DROP INDEX IF EXISTS idx_sessions; CREATE INDEX idx_sessions ON sessions (id, created_at);

-- resolve_campaign_recipient binds a public bearer (campaign UUID + customer
-- UUID) to an actual recipient of that campaign. It is the single definition of
-- that rule: the archive render lookup, view registration, link-click recording
-- and the bearer unsubscribe all consume it instead of each repeating the CTE,
-- so the four security-sensitive paths cannot drift apart.
--
-- A recipient snapshot is the authority for a sent message. Resource ownership
-- can legitimately change after delivery (for example when a departing member's
-- resources are transferred), so the snapshot branch is deliberately not bound
-- to the current owner or organization fields. Campaigns created before
-- recipient snapshots existed fall back to the historical
-- campaign-customer_list relationship, which must stay inside the same current
-- owner/workspace boundary.
--
-- An empty customer reference means "no customer" and resolves to no rows
-- instead of raising an invalid UUID cast, which the aggregate tracking paths
-- rely on.
DROP FUNCTION IF EXISTS resolve_campaign_recipient(UUID, TEXT);
CREATE FUNCTION resolve_campaign_recipient(campaign_uuid UUID, customer_ref TEXT)
RETURNS TABLE (campaign_id INT, customer_id INT)
AS $$
    WITH campaign AS (
        SELECT id, organization_id, owner_user_id
        FROM campaigns WHERE uuid = campaign_uuid
    ),
    customer AS (
        SELECT id, organization_id, owner_user_id
        FROM customers
        WHERE id IN (
            SELECT id FROM customers WHERE uuid = NULLIF(customer_ref, '')::UUID
            UNION
            SELECT customer_id FROM customer_uuid_aliases WHERE uuid = NULLIF(customer_ref, '')::UUID
        )
    ),
    snapshot_recipient AS (
        SELECT c.id AS campaign_id, s.id AS customer_id
        FROM campaign c
        JOIN customer s ON TRUE
        WHERE EXISTS (
            SELECT 1 FROM campaign_recipients cr
            WHERE cr.campaign_id = c.id AND cr.customer_id = s.id
        )
    ),
    legacy_recipient AS (
        SELECT c.id AS campaign_id, s.id AS customer_id
        FROM campaign c
        JOIN customer s ON TRUE
        WHERE NOT EXISTS (SELECT 1 FROM campaign_recipients cr WHERE cr.campaign_id = c.id)
            AND s.organization_id IS NOT DISTINCT FROM c.organization_id
            AND s.owner_user_id IS NOT DISTINCT FROM c.owner_user_id
            AND EXISTS (
                SELECT 1 FROM campaign_customer_lists cl
                JOIN customer_list_memberships sl ON sl.customer_list_id = cl.customer_list_id
                WHERE cl.campaign_id = c.id AND sl.customer_id = s.id
            )
    )
    SELECT campaign_id, customer_id FROM snapshot_recipient
    UNION ALL
    SELECT campaign_id, customer_id FROM legacy_recipient;
$$ LANGUAGE SQL STABLE;


-- materialized views

-- dashboard stats
DROP MATERIALIZED VIEW IF EXISTS mat_dashboard_counts;
CREATE MATERIALIZED VIEW mat_dashboard_counts AS
    WITH subs AS (
        SELECT COUNT(*) AS num, status FROM customers GROUP BY status
    )
    SELECT NOW() AS updated_at,
        JSON_BUILD_OBJECT(
            'customers', JSON_BUILD_OBJECT(
                'total', (SELECT SUM(num) FROM subs),
                'blocklisted', (SELECT num FROM subs WHERE status='blocklisted'),
                'orphans', (
                    SELECT COUNT(id) FROM customers
                    LEFT JOIN customer_list_memberships ON (customers.id = customer_list_memberships.customer_id)
                    WHERE customer_list_memberships.customer_id IS NULL
                )
            ),
            'customerLists', JSON_BUILD_OBJECT(
                'total', (SELECT COUNT(*) FROM customer_lists),
                'private', (SELECT COUNT(*) FROM customer_lists WHERE type='private'),
                'public', (SELECT COUNT(*) FROM customer_lists WHERE type='public'),
                'optin_single', (SELECT COUNT(*) FROM customer_lists WHERE optin='single'),
                'optin_double', (SELECT COUNT(*) FROM customer_lists WHERE optin='double')
            ),
            'poolLists', JSON_BUILD_OBJECT(
                'total', (SELECT COUNT(*) FROM customer_lists WHERE type='pool' AND status='active')
            ),
            'campaigns', JSON_BUILD_OBJECT(
                'total', (SELECT COUNT(*) FROM campaigns),
                'by_status', (
                    SELECT JSON_OBJECT_AGG (status, num) FROM
                    (SELECT status, COUNT(*) AS num FROM campaigns GROUP BY status) r
                )
            ),
            'messages', (SELECT SUM(sent) AS messages FROM campaigns)
        ) AS data;
DROP INDEX IF EXISTS mat_dashboard_stats_idx; CREATE UNIQUE INDEX mat_dashboard_stats_idx ON mat_dashboard_counts (updated_at);


DROP MATERIALIZED VIEW IF EXISTS mat_dashboard_charts;
CREATE MATERIALIZED VIEW mat_dashboard_charts AS
    WITH clicks AS (
        SELECT JSON_AGG(ROW_TO_JSON(row))
        FROM (
            WITH viewDates AS (
              SELECT created_at::DATE AS to_date,
                     created_at::DATE - INTERVAL '30 DAY' AS from_date
                     FROM link_clicks ORDER BY id DESC LIMIT 1
            )
            SELECT COUNT(*) AS count, created_at::DATE as date FROM link_clicks
              WHERE created_at >= (SELECT from_date FROM viewDates)
                AND created_at < (SELECT to_date FROM viewDates) + INTERVAL '1 day'
              GROUP by date ORDER BY date
        ) row
    ),
    views AS (
        SELECT JSON_AGG(ROW_TO_JSON(row))
        FROM (
            WITH viewDates AS (
              SELECT created_at::DATE AS to_date,
                     created_at::DATE - INTERVAL '30 DAY' AS from_date
                     FROM campaign_views ORDER BY id DESC LIMIT 1
            )
            SELECT COUNT(*) AS count, created_at::DATE as date FROM campaign_views
              WHERE created_at >= (SELECT from_date FROM viewDates)
                AND created_at < (SELECT to_date FROM viewDates) + INTERVAL '1 day'
              GROUP by date ORDER BY date
        ) row
    )
    SELECT NOW() AS updated_at, JSON_BUILD_OBJECT('link_clicks', COALESCE((SELECT * FROM clicks), '[]'),
                                  'campaign_views', COALESCE((SELECT * FROM views), '[]')
                                ) AS data;
DROP INDEX IF EXISTS mat_dashboard_charts_idx; CREATE UNIQUE INDEX mat_dashboard_charts_idx ON mat_dashboard_charts (updated_at);

-- customer counts stats for customer_lists
DROP MATERIALIZED VIEW IF EXISTS mat_customer_list_customer_stats;
CREATE MATERIALIZED VIEW mat_customer_list_customer_stats AS
    SELECT NOW() AS updated_at, customer_lists.id AS customer_list_id, customer_list_memberships.status, COUNT(customer_list_memberships.status) AS customer_count FROM customer_lists
    LEFT JOIN customer_list_memberships ON (customer_list_memberships.customer_list_id = customer_lists.id)
    GROUP BY customer_lists.id, customer_list_memberships.status
    UNION ALL
    SELECT NOW() AS updated_at, 0 AS customer_list_id, NULL AS status, COUNT(id) AS customer_count FROM customers;
DROP INDEX IF EXISTS mat_customer_list_customer_stats_idx; CREATE UNIQUE INDEX mat_customer_list_customer_stats_idx ON mat_customer_list_customer_stats (customer_list_id, status);

-- First-class public customer pools and organization allocations.
ALTER TABLE customer_lists ADD COLUMN IF NOT EXISTS pool_reply_mailbox_id INTEGER NULL REFERENCES reply_mailboxes(id) ON DELETE SET NULL;
DROP INDEX IF EXISTS idx_customer_lists_pool_reply_mailbox; CREATE INDEX idx_customer_lists_pool_reply_mailbox ON customer_lists(pool_reply_mailbox_id);

DROP TABLE IF EXISTS campaign_pool_recipients CASCADE;
DROP TABLE IF EXISTS pool_merge_conflicts CASCADE;
DROP TABLE IF EXISTS org_pool_allocation_exclusions CASCADE;
DROP TABLE IF EXISTS pool_organization_permissions CASCADE;
DROP TABLE IF EXISTS org_pool_allocation_members CASCADE;
DROP TABLE IF EXISTS org_pool_allocations CASCADE;
DROP TABLE IF EXISTS pool_members CASCADE;
DROP TABLE IF EXISTS pool_contacts CASCADE;

CREATE TABLE pool_contacts (
    reply_to TEXT NOT NULL DEFAULT '',
    id BIGSERIAL PRIMARY KEY,
    uuid UUID NOT NULL DEFAULT gen_random_uuid() UNIQUE,
    customer_code TEXT NOT NULL DEFAULT '',
    email TEXT NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    allocation_department TEXT NOT NULL DEFAULT '',
    attribs JSONB NOT NULL DEFAULT '{}',
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived','blocklisted')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX idx_pool_contacts_code ON pool_contacts(customer_code);
CREATE INDEX idx_pool_contacts_email ON pool_contacts(LOWER(email));
CREATE INDEX idx_pool_contacts_allocation_department ON pool_contacts(allocation_department);

CREATE TABLE pool_members (
    pool_id INTEGER NOT NULL REFERENCES customer_lists(id) ON DELETE CASCADE,
    contact_id BIGINT NOT NULL REFERENCES pool_contacts(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (pool_id, contact_id)
);
CREATE INDEX IF NOT EXISTS idx_pool_members_contact ON pool_members(contact_id);

CREATE TABLE org_pool_allocations (
    id BIGSERIAL PRIMARY KEY,
    state TEXT NOT NULL DEFAULT 'active' CHECK (state IN ('active','disabled','detached')),
    description TEXT NOT NULL DEFAULT '',
    version BIGINT NOT NULL DEFAULT 1,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    list_id INTEGER NOT NULL UNIQUE REFERENCES customer_lists(id) ON DELETE CASCADE,
    pool_id INTEGER NULL REFERENCES customer_lists(id) ON DELETE CASCADE,
    organization_id BIGINT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    created_by_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX idx_org_pool_allocations_pool_org ON org_pool_allocations(pool_id, organization_id);

CREATE TABLE org_pool_allocation_members (
    allocation_id BIGINT NOT NULL REFERENCES org_pool_allocations(id) ON DELETE CASCADE,
    contact_id BIGINT NOT NULL REFERENCES pool_contacts(id) ON DELETE CASCADE,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','removed')),
    removed_reason TEXT NOT NULL DEFAULT '',
    removed_at TIMESTAMPTZ,
    removed_by_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (allocation_id, contact_id)
);

CREATE TABLE pool_organization_permissions (
    pool_id INTEGER NOT NULL REFERENCES customer_lists(id) ON DELETE CASCADE,
    organization_id BIGINT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    granted_by_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (pool_id, organization_id)
);

CREATE TABLE org_pool_allocation_exclusions (
    pool_id INTEGER NOT NULL REFERENCES customer_lists(id) ON DELETE CASCADE,
    organization_id BIGINT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    contact_id BIGINT NOT NULL REFERENCES pool_contacts(id) ON DELETE CASCADE,
    allocation_id BIGINT REFERENCES org_pool_allocations(id) ON DELETE SET NULL,
    reason TEXT NOT NULL DEFAULT 'manual',
    source TEXT NOT NULL DEFAULT 'allocation',
    removed_by_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    removed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    restored_at TIMESTAMPTZ,
    PRIMARY KEY (pool_id, organization_id, contact_id)
);

CREATE TABLE pool_merge_conflicts (
    id BIGSERIAL PRIMARY KEY,
    pool_id INTEGER REFERENCES customer_lists(id) ON DELETE CASCADE,
    contact_id BIGINT REFERENCES pool_contacts(id) ON DELETE SET NULL,
    customer_code TEXT NOT NULL,
    existing_snapshot JSONB NOT NULL DEFAULT '{}',
    incoming_snapshot JSONB NOT NULL DEFAULT '{}',
    created_by_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- The organization's single unified reply mailbox. Public-pool audiences
-- resolve their reply route through it alone; org_pool_allocations deliberately
-- carries no mailbox of its own. This ALTER lives here because organizations is
-- created before reply_mailboxes, so the foreign key cannot be declared in the
-- CREATE TABLE above.
ALTER TABLE organizations ADD COLUMN IF NOT EXISTS reply_mailbox_id INTEGER NULL REFERENCES reply_mailboxes(id) ON DELETE SET NULL;
ALTER TABLE campaign_customer_lists ADD COLUMN IF NOT EXISTS pool_id INTEGER REFERENCES customer_lists(id) ON DELETE SET NULL;
ALTER TABLE campaign_customer_lists ADD COLUMN IF NOT EXISTS org_pool_allocation_id BIGINT REFERENCES org_pool_allocations(id) ON DELETE SET NULL;
ALTER TABLE campaign_customer_lists ADD COLUMN IF NOT EXISTS source_organization_id BIGINT REFERENCES organizations(id) ON DELETE SET NULL;
ALTER TABLE campaign_customer_lists ADD COLUMN IF NOT EXISTS resolved_reply_mailbox_id INTEGER REFERENCES reply_mailboxes(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_campaign_customer_lists_pool ON campaign_customer_lists(pool_id, org_pool_allocation_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_campaign_customer_lists_pool_unique ON campaign_customer_lists(campaign_id, pool_id, COALESCE(org_pool_allocation_id, 0)) WHERE pool_id IS NOT NULL;
ALTER TABLE campaign_recipients ADD COLUMN IF NOT EXISTS pool_contact_id BIGINT REFERENCES pool_contacts(id) ON DELETE SET NULL;
ALTER TABLE campaign_recipients ADD COLUMN IF NOT EXISTS source_pool_id INTEGER REFERENCES customer_lists(id) ON DELETE SET NULL;
ALTER TABLE campaign_recipients ADD COLUMN IF NOT EXISTS source_allocation_id BIGINT REFERENCES org_pool_allocations(id) ON DELETE SET NULL;
ALTER TABLE campaign_recipients ADD COLUMN IF NOT EXISTS source_organization_id BIGINT REFERENCES organizations(id) ON DELETE SET NULL;
ALTER TABLE campaign_recipients ADD COLUMN IF NOT EXISTS reply_mailbox_id INTEGER REFERENCES reply_mailboxes(id) ON DELETE SET NULL;
CREATE TABLE campaign_pool_recipients (
    reply_to_snapshot TEXT NOT NULL DEFAULT '',
    reply_to_source TEXT NOT NULL DEFAULT '',
    campaign_id INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE,
    -- Pool recipient snapshots outlive pool contact and pool list deletion.
    -- Live sends and counts join pool_contacts explicitly.
    pool_contact_id BIGINT NOT NULL,
    pool_id INTEGER NOT NULL,
    allocation_id BIGINT REFERENCES org_pool_allocations(id) ON DELETE SET NULL,
    organization_id BIGINT REFERENCES organizations(id) ON DELETE SET NULL,
    reply_mailbox_id INTEGER REFERENCES reply_mailboxes(id) ON DELETE SET NULL,
    status campaign_recipient_status NOT NULL DEFAULT 'pending',
    retry_selected BOOLEAN NOT NULL DEFAULT false,
    email_snapshot TEXT NOT NULL,
    name_snapshot TEXT NOT NULL DEFAULT '',
    -- Immutable send provenance of the SMTP account that this recipient was
    -- assigned to by the organization pool allocator. These are snapshots:
    -- deleting the SMTP row, the member or the account must not erase the
    -- delivery fact, so they deliberately carry no foreign keys.
    sender_smtp_uuid UUID NULL,
    sender_user_id INTEGER NULL,
    sender_from_snapshot TEXT NOT NULL DEFAULT '',
    sender_assigned_at TIMESTAMPTZ NULL,
    sent_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (campaign_id, pool_contact_id)
);
CREATE INDEX idx_campaign_pool_recipients_sender ON campaign_pool_recipients(sender_smtp_uuid) WHERE sender_smtp_uuid IS NOT NULL;
CREATE INDEX campaign_pool_recipients_retry_idx ON campaign_pool_recipients(campaign_id,pool_contact_id) WHERE retry_selected;

ALTER TABLE campaign_views ADD COLUMN pool_contact_id BIGINT NULL REFERENCES pool_contacts(id) ON DELETE SET NULL;
ALTER TABLE campaign_views ADD CONSTRAINT campaign_views_one_recipient CHECK (customer_id IS NULL OR pool_contact_id IS NULL);
CREATE INDEX idx_views_pool_contact_id ON campaign_views(pool_contact_id);
ALTER TABLE link_clicks ADD COLUMN pool_contact_id BIGINT NULL REFERENCES pool_contacts(id) ON DELETE SET NULL;
ALTER TABLE link_clicks ADD CONSTRAINT link_clicks_one_recipient CHECK (customer_id IS NULL OR pool_contact_id IS NULL);
CREATE INDEX idx_clicks_pool_contact_id ON link_clicks(pool_contact_id);

-- A tracking bearer can identify either an ordinary recipient or a pool
-- recipient. Keep the established ordinary/legacy rule in one place.
DROP FUNCTION IF EXISTS resolve_campaign_tracking_recipient(UUID, TEXT);
CREATE FUNCTION resolve_campaign_tracking_recipient(campaign_uuid UUID, recipient_ref TEXT)
RETURNS TABLE (campaign_id INT, customer_id INT, pool_contact_id BIGINT)
AS $$
    WITH ordinary AS (
        SELECT r.campaign_id, r.customer_id
        FROM resolve_campaign_recipient(campaign_uuid, recipient_ref) r
    )
    SELECT r.campaign_id, r.customer_id, NULL::BIGINT FROM ordinary r
    UNION ALL
    SELECT cpr.campaign_id, NULL::INT, cpr.pool_contact_id
    FROM campaigns c
    JOIN campaign_pool_recipients cpr ON cpr.campaign_id = c.id
    JOIN pool_contacts pc ON pc.id = cpr.pool_contact_id
    WHERE c.uuid = campaign_uuid
        AND pc.uuid = NULLIF(recipient_ref, '')::UUID
        AND NOT EXISTS (SELECT 1 FROM ordinary);
$$ LANGUAGE SQL STABLE;

-- Fair organization rotation for platform-level ('all_organizations')
-- public-pool campaigns. The order is generated once, when the campaign first
-- becomes runnable, and is never re-shuffled: pausing, restarting the service
-- or resuming the next day keeps the same sequence.
DROP TABLE IF EXISTS campaign_pool_org_orders CASCADE;
CREATE TABLE campaign_pool_org_orders (
    campaign_id     INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE ON UPDATE CASCADE,
    organization_id BIGINT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE ON UPDATE CASCADE,
    dispatch_order  INTEGER NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (campaign_id, organization_id)
);
CREATE INDEX idx_campaign_pool_org_orders_campaign ON campaign_pool_org_orders(campaign_id, dispatch_order);

-- Durable organization SMTP round-robin cursor. It is shared by every
-- platform-level public-pool campaign that sends through the organization's
-- member SMTP pool, so consecutive claims continue the rotation instead of
-- every campaign starting over at the first account.
DROP TABLE IF EXISTS org_pool_smtp_cursors CASCADE;
CREATE TABLE org_pool_smtp_cursors (
    organization_id BIGINT PRIMARY KEY REFERENCES organizations(id) ON DELETE CASCADE ON UPDATE CASCADE,
    next_smtp_uuid  UUID NULL,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE bounces ADD COLUMN IF NOT EXISTS pool_contact_id BIGINT;
ALTER TABLE bounces ADD COLUMN IF NOT EXISTS source_pool_id INTEGER;
ALTER TABLE bounces ADD COLUMN IF NOT EXISTS source_allocation_id BIGINT;
ALTER TABLE bounces ADD COLUMN IF NOT EXISTS source_organization_id BIGINT;
CREATE INDEX IF NOT EXISTS idx_bounces_pool_contact ON bounces(pool_contact_id);

-- Durable, privacy-safe business operation audit events. High-frequency
-- delivery/open/click facts remain in their dedicated tables.
CREATE TABLE audit_events (
    id BIGSERIAL PRIMARY KEY,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    -- 0 is the personal workspace. Keep organization IDs after deletion so
    -- organization history cannot fall into personal workspace queries.
    organization_id BIGINT NOT NULL DEFAULT 0,
    actor_type TEXT NOT NULL CHECK (actor_type IN ('user','api_key','system','webhook','customer','anonymous')),
    actor_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    actor_token_id INTEGER REFERENCES integration_tokens(id) ON DELETE SET NULL,
    action TEXT NOT NULL,
    object_type TEXT NOT NULL,
    object_id TEXT NOT NULL DEFAULT '',
    result TEXT NOT NULL DEFAULT 'success' CHECK (result IN ('success','failed','denied')),
    reason_code TEXT NOT NULL DEFAULT '',
    request_id TEXT NOT NULL DEFAULT '',
    metadata JSONB NOT NULL DEFAULT '{}'::JSONB,
    ip INET,
    user_agent TEXT NOT NULL DEFAULT ''
);
CREATE INDEX idx_audit_events_org_time ON audit_events(organization_id, occurred_at DESC, id DESC);
CREATE INDEX idx_audit_events_action_time ON audit_events(action, occurred_at DESC, id DESC);
CREATE INDEX idx_audit_events_object ON audit_events(object_type, object_id, occurred_at DESC);
CREATE INDEX idx_audit_events_actor ON audit_events(actor_user_id, occurred_at DESC, id DESC);
CREATE INDEX idx_audit_events_request ON audit_events(request_id) WHERE request_id <> '';

-- campaign_send_counts reads campaign_recipients, customers and
-- campaign_pool_recipients, so it has to be defined after every table above.
-- campaign_send_counts is the single definition of a campaign's effective
-- recipient set and the counters derived from it. Before this, the "valid
-- recipients" rules existed in four places: the list/detail/scheduler
-- projections counted customer snapshot rows only (and skipped the ownership
-- and transfer checks on some paths), the send-state query added pool
-- recipients, and sync-campaign-progress had its own copy of both rules. A
-- campaign whose audience includes pools therefore showed one unsent count in
-- the UI and another one to the sender.
--
-- Rules, applied to both relations:
--   * while a campaign can still send, a snapshot row counts only while its
--     customer/pool contact still exists and belongs to the campaign's
--     workspace; a moved, deleted or transfer-pending recipient will never be
--     sent to,
--   * a finished or cancelled campaign counts every retained snapshot row, so
--     deleting customers or lists cannot shrink its historical planned, sent
--     or failed counts,
--   * a pool snapshot row counts only while it still belongs to the campaign's
--     organization, except for platform-level 'all_organizations' campaigns
--     whose pool rows carry the target organization of each contact,
--   * unsent_count applies the persisted planned_total/to_send/sent fallback
--     only when the campaign has no snapshot rows at all, which is the state of
--     a draft that has not been expanded yet or a campaign whose old snapshot
--     was deleted before v6.72.0.
DROP VIEW IF EXISTS campaign_send_counts CASCADE;
CREATE TABLE campaign_send_errors (
    id BIGSERIAL PRIMARY KEY,
    campaign_id INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE,
    campaign_owner_user_id INTEGER,
    campaign_organization_id INTEGER,
    recipient_type TEXT NOT NULL CHECK(recipient_type IN ('private','pool')),
    recipient_id BIGINT NOT NULL CHECK(recipient_id > 0),
    recipient_organization_id INTEGER NOT NULL DEFAULT 0,
    customer_code TEXT NOT NULL DEFAULT '', name TEXT NOT NULL DEFAULT '', email TEXT NOT NULL DEFAULT '',
    stage TEXT NOT NULL CHECK(stage IN ('render','send')),
    category TEXT NOT NULL, smtp_code INTEGER NOT NULL DEFAULT 0, error TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX campaign_send_errors_campaign_idx ON campaign_send_errors(campaign_id,created_at,id);
CREATE INDEX campaign_send_errors_recipient_idx ON campaign_send_errors(campaign_id,recipient_type,recipient_id,created_at DESC,id DESC);

-- Per-campaign cooldown for the independent send-error window alerts. A row is
-- only written when an alert is actually claimed, and is deleted with the
-- campaign.
DROP TABLE IF EXISTS campaign_send_error_alerts;
CREATE TABLE campaign_send_error_alerts (
    campaign_id   INTEGER PRIMARY KEY REFERENCES campaigns(id) ON DELETE CASCADE,
    last_alert_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Confirmed public opt-outs, deduplicated per campaign and recipient. Identity
-- IDs intentionally survive customer deletion; no address or name is stored.
DROP TABLE IF EXISTS campaign_unsubscriptions;
CREATE TABLE campaign_unsubscriptions (
    campaign_id INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE,
    recipient_type TEXT NOT NULL CHECK (recipient_type IN ('private','pool')),
    recipient_id BIGINT NOT NULL CHECK (recipient_id > 0),
    campaign_owner_user_id INTEGER,
    campaign_organization_id INTEGER,
    recipient_organization_id INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY(campaign_id,recipient_type,recipient_id)
);
CREATE INDEX campaign_unsubscriptions_time_idx ON campaign_unsubscriptions(campaign_id,created_at DESC);

-- Initial delivery plus max_recipient_retries failures exhausts a recipient.
-- The immutable error stream survives pauses, restarts and targeted retries.
CREATE OR REPLACE FUNCTION campaign_recipient_retry_exhausted(campaign_id INTEGER, recipient_type TEXT, recipient_id BIGINT)
RETURNS BOOLEAN LANGUAGE SQL STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM campaigns c WHERE c.id=$1 AND c.type='regular'
        AND (c.messenger='email' OR c.messenger LIKE 'email-%') AND EXISTS (
        SELECT 1 FROM campaign_send_errors e
        WHERE e.campaign_id=$1 AND e.recipient_type=$2 AND e.recipient_id=$3
        OFFSET GREATEST(0, COALESCE((SELECT (value->>'max_recipient_retries')::INT FROM settings WHERE key='smtp_delivery'),3))
        LIMIT 1
    ));
$$;

-- Pending and in-flight recipients share one retry round across both sources.
CREATE OR REPLACE VIEW campaign_retry_queue AS
WITH failures AS (
    SELECT campaign_id,recipient_type,recipient_id,COUNT(*) AS failures
    FROM campaign_send_errors GROUP BY campaign_id,recipient_type,recipient_id
), recipients AS (
    SELECT cr.campaign_id,'private'::TEXT AS recipient_type,cr.customer_id::BIGINT AS recipient_id,cr.status
    FROM campaign_recipients cr JOIN campaigns c ON c.id=cr.campaign_id
    JOIN customers s ON s.id=cr.customer_id
    WHERE cr.status IN ('pending','queued','deferred') AND c.owner_user_id IS NOT NULL
        AND c.transfer_pending_at IS NULL
        AND (c.organization_id IS NULL OR EXISTS(SELECT 1 FROM organizations o WHERE o.id=c.organization_id AND o.status='active'))
        AND s.organization_id IS NOT DISTINCT FROM c.organization_id AND s.owner_user_id=c.owner_user_id
        AND s.transfer_pending_at IS NULL AND (NOT c.retry_mode OR cr.retry_selected)
        AND NOT campaign_recipient_retry_exhausted(cr.campaign_id,'private',cr.customer_id)
        AND EXISTS(SELECT 1 FROM campaign_customer_lists cl
            JOIN customer_lists l ON l.id=cl.customer_list_id
            JOIN customer_list_memberships sl ON sl.customer_list_id=l.id AND sl.customer_id=s.id
            WHERE cl.campaign_id=c.id AND l.organization_id IS NOT DISTINCT FROM c.organization_id
                AND l.owner_user_id=c.owner_user_id AND l.transfer_pending_at IS NULL
                AND ((c.type='optin' AND sl.status='unconfirmed' AND l.optin='double')
                    OR (c.type<>'optin' AND ((l.optin='double' AND sl.status='confirmed')
                        OR (l.optin<>'double' AND sl.status<>'unsubscribed')))))
    UNION ALL
    SELECT cpr.campaign_id,'pool'::TEXT,cpr.pool_contact_id,cpr.status
    FROM campaign_pool_recipients cpr JOIN campaigns c ON c.id=cpr.campaign_id
    JOIN pool_contacts pc ON pc.id=cpr.pool_contact_id
    WHERE cpr.status IN ('pending','queued','deferred') AND pc.status='active'
        AND (NOT c.retry_mode OR cpr.retry_selected)
        AND (c.pool_scope='all_organizations' OR cpr.organization_id IS NOT DISTINCT FROM c.organization_id)
        AND NOT campaign_recipient_retry_exhausted(cpr.campaign_id,'pool',cpr.pool_contact_id)
        AND NOT EXISTS(SELECT 1 FROM org_pool_allocation_exclusions ex
            WHERE ex.pool_id=cpr.pool_id AND ex.organization_id=cpr.organization_id
                AND ex.contact_id=cpr.pool_contact_id AND ex.restored_at IS NULL)
        AND EXISTS(SELECT 1 FROM org_pool_allocations a
            JOIN organizations o ON o.id=a.organization_id AND o.status='active'
            JOIN customer_lists al ON al.id=a.list_id AND al.status='active' AND al.transfer_pending_at IS NULL
            JOIN customer_lists ap ON ap.id=a.pool_id AND ap.status='active' AND ap.transfer_pending_at IS NULL
            JOIN pool_members pm ON pm.pool_id=a.pool_id AND pm.contact_id=cpr.pool_contact_id
            JOIN org_pool_allocation_members am ON am.allocation_id=a.id AND am.contact_id=cpr.pool_contact_id AND am.status='active'
            WHERE a.id=cpr.allocation_id AND a.pool_id=cpr.pool_id
                AND a.organization_id=cpr.organization_id AND a.state='active')
        AND (c.pool_scope='all_organizations' OR EXISTS(SELECT 1 FROM pool_organization_permissions p
            WHERE p.pool_id=cpr.pool_id AND p.organization_id=cpr.organization_id))
)
SELECT r.*,COALESCE(f.failures,0) AS failures FROM recipients r
LEFT JOIN failures f ON f.campaign_id=r.campaign_id AND f.recipient_type=r.recipient_type AND f.recipient_id=r.recipient_id;

CREATE VIEW campaign_send_counts AS
SELECT
    c.id AS campaign_id,
    COALESCE(cu.total, 0) + COALESCE(po.total, 0) AS total_count,
    COALESCE(cu.sent, 0) + COALESCE(po.sent, 0) AS sent_count,
    COALESCE(cu.queued, 0) + COALESCE(po.queued, 0) AS queued_count,
    COALESCE(cu.unsent, 0) + COALESCE(po.unsent, 0) AS unsent_snapshot_count,
    CASE
        WHEN COALESCE(cu.total, 0) + COALESCE(po.total, 0) > 0
            THEN COALESCE(cu.unsent, 0) + COALESCE(po.unsent, 0)
        ELSE GREATEST(GREATEST(c.planned_total, c.to_send, c.sent) - c.sent, 0)
    END AS unsent_count,
    (COALESCE(cu.total, 0) + COALESCE(po.total, 0)) > 0 AS has_snapshot
FROM campaigns c
LEFT JOIN LATERAL (
    SELECT
        COUNT(*) AS total,
        COUNT(*) FILTER (WHERE cr.status = 'sent') AS sent,
        COUNT(*) FILTER (WHERE cr.status = 'queued') AS queued,
        COUNT(*) FILTER (WHERE cr.status = ANY('{pending,queued,deferred}'::campaign_recipient_status[])) AS unsent
    FROM campaign_recipients cr
    WHERE cr.campaign_id = c.id
        AND (
            c.status = ANY('{finished,cancelled}'::campaign_status[])
            OR EXISTS (
                SELECT 1 FROM customers s
                WHERE s.id = cr.customer_id
                    AND s.organization_id IS NOT DISTINCT FROM c.organization_id
                    AND s.owner_user_id = c.owner_user_id
                    AND s.transfer_pending_at IS NULL
            )
        )
) cu ON TRUE
LEFT JOIN LATERAL (
    SELECT
        COUNT(*) AS total,
        COUNT(*) FILTER (WHERE cpr.status = 'sent') AS sent,
        COUNT(*) FILTER (WHERE cpr.status = 'queued') AS queued,
        COUNT(*) FILTER (WHERE cpr.status = ANY('{pending,queued,deferred}'::campaign_recipient_status[])) AS unsent
    FROM campaign_pool_recipients cpr
    WHERE cpr.campaign_id = c.id
        AND (c.pool_scope = 'all_organizations' OR cpr.organization_id IS NOT DISTINCT FROM c.organization_id)
        AND (
            c.status = ANY('{finished,cancelled}'::campaign_status[])
            OR (
                EXISTS (SELECT 1 FROM pool_contacts pc WHERE pc.id = cpr.pool_contact_id)
                AND EXISTS (SELECT 1 FROM customer_lists pl
                    WHERE pl.id = cpr.pool_id AND pl.status = 'active' AND pl.transfer_pending_at IS NULL)
            )
        )
) po ON TRUE;

-- Unified, deduplicated unsubscribe funnel. A click never mutates subscriptions.
CREATE OR REPLACE VIEW campaign_unsubscription_activity AS
WITH valid_clicks AS (
    SELECT lc.campaign_id,
        CASE WHEN lc.customer_id IS NOT NULL THEN 'private' ELSE 'pool' END AS recipient_type,
        COALESCE(lc.customer_id::BIGINT,lc.pool_contact_id) AS recipient_id,
        c.owner_user_id AS campaign_owner_user_id,c.organization_id AS campaign_organization_id,
        COALESCE(pr.organization_id,c.organization_id,0)::INT AS recipient_organization_id,
        lc.created_at
    FROM link_clicks lc
    JOIN campaigns c ON c.id=lc.campaign_id
    JOIN links l ON l.id=lc.link_id
    JOIN settings root ON root.key='app.root_url'
    LEFT JOIN customers cu ON cu.id=lc.customer_id
    LEFT JOIN pool_contacts pc ON pc.id=lc.pool_contact_id
    LEFT JOIN campaign_pool_recipients pr ON pr.campaign_id=lc.campaign_id AND pr.pool_contact_id=lc.pool_contact_id
    WHERE lc.created_at IS NOT NULL AND (
        (lc.customer_id IS NOT NULL AND (
            split_part(split_part(l.url,'?',1),'#',1)=rtrim(root.value#>>'{}','/')||'/subscription/'||c.uuid::TEXT||'/'||cu.uuid::TEXT
            OR EXISTS(SELECT 1 FROM customer_uuid_aliases ca WHERE ca.customer_id=lc.customer_id
                AND split_part(split_part(l.url,'?',1),'#',1)=rtrim(root.value#>>'{}','/')||'/subscription/'||c.uuid::TEXT||'/'||ca.uuid::TEXT)
        ))
        OR (lc.pool_contact_id IS NOT NULL AND pr.pool_contact_id IS NOT NULL
            AND split_part(split_part(l.url,'?',1),'#',1)=rtrim(root.value#>>'{}','/')||'/subscription/'||c.uuid::TEXT||'/'||pc.uuid::TEXT)
    )
), clicks AS (
    SELECT campaign_id,recipient_type,recipient_id,campaign_owner_user_id,campaign_organization_id,recipient_organization_id,
        MIN(created_at) AS clicked_at,MAX(created_at) AS last_clicked_at,COUNT(*)::INT AS click_count
    FROM valid_clicks
    GROUP BY campaign_id,recipient_type,recipient_id,campaign_owner_user_id,campaign_organization_id,recipient_organization_id
)
SELECT COALESCE(u.campaign_id,cl.campaign_id) AS campaign_id,
    COALESCE(u.recipient_type,cl.recipient_type) AS recipient_type,
    COALESCE(u.recipient_id,cl.recipient_id) AS recipient_id,
    CASE WHEN u.campaign_id IS NOT NULL THEN u.campaign_owner_user_id ELSE cl.campaign_owner_user_id END AS campaign_owner_user_id,
    CASE WHEN u.campaign_id IS NOT NULL THEN u.campaign_organization_id ELSE cl.campaign_organization_id END AS campaign_organization_id,
    COALESCE(u.recipient_organization_id,cl.recipient_organization_id) AS recipient_organization_id,
    COALESCE(cl.clicked_at,u.created_at) AS created_at,
    cl.clicked_at,cl.last_clicked_at,u.created_at AS confirmed_at,COALESCE(cl.click_count,0) AS click_count,
    CASE WHEN u.campaign_id IS NOT NULL THEN 'confirmed' ELSE 'clicked' END AS status
FROM campaign_unsubscriptions u FULL OUTER JOIN clicks cl
    ON cl.campaign_id=u.campaign_id AND cl.recipient_type=u.recipient_type AND cl.recipient_id=u.recipient_id;

-- Recipient delivery states for reporting; never derive people from error attempts.
CREATE OR REPLACE VIEW campaign_delivery_counts AS
SELECT c.id AS campaign_id,
    CASE WHEN r.total > 0 THEN r.total ELSE GREATEST(c.planned_total, c.to_send, c.sent) END AS delivery_total,
    CASE WHEN r.total > 0 THEN r.sent ELSE c.sent END AS delivery_sent,
    CASE WHEN r.total > 0 THEN r.pending
        ELSE GREATEST(GREATEST(c.planned_total, c.to_send, c.sent) - c.sent, 0) END AS delivery_pending,
    r.unavailable AS delivery_unavailable
FROM campaigns c
CROSS JOIN LATERAL (
    SELECT COUNT(*)::INT AS total,
        COUNT(*) FILTER (WHERE status = 'sent')::INT AS sent,
        COUNT(*) FILTER (WHERE status IN ('pending', 'queued', 'deferred'))::INT AS pending,
        COUNT(*) FILTER (WHERE status IN ('failed', 'cancelled'))::INT AS unavailable
    FROM (
        SELECT cr.status FROM campaign_recipients cr
        WHERE cr.campaign_id = c.id
            AND (
                c.status = ANY('{finished,cancelled}'::campaign_status[])
                OR EXISTS (
                    SELECT 1 FROM customers cu
                    WHERE cu.id = cr.customer_id
                        AND cu.organization_id IS NOT DISTINCT FROM c.organization_id
                        AND cu.owner_user_id = c.owner_user_id
                        AND cu.transfer_pending_at IS NULL
                )
            )
        UNION ALL
        SELECT pr.status FROM campaign_pool_recipients pr WHERE pr.campaign_id = c.id
            AND (c.pool_scope = 'all_organizations' OR pr.organization_id IS NOT DISTINCT FROM c.organization_id)
            AND (
                c.status = ANY('{finished,cancelled}'::campaign_status[])
                OR (
                    EXISTS (SELECT 1 FROM pool_contacts pc WHERE pc.id = pr.pool_contact_id)
                    AND EXISTS (SELECT 1 FROM customer_lists pl
                        WHERE pl.id = pr.pool_id AND pl.status = 'active' AND pl.transfer_pending_at IS NULL)
                )
            )
    ) recipients
) r;

-- Platform-managed provider blocklist automation (v6.70.0).

CREATE TABLE IF NOT EXISTS provider_blocklist_rules (
    scope TEXT PRIMARY KEY CHECK (scope IN ('private', 'pool')),
    version BIGINT NOT NULL DEFAULT 1,
    config JSONB NOT NULL,
    next_run_at TIMESTAMPTZ,
    last_run_at TIMESTAMPTZ
);
INSERT INTO provider_blocklist_rules(scope, config)
SELECT scope, '{"enabled":false,"types":[1,3,6,8,9],"schedule":"daily","daily_time":"02:00","interval_hours":24,"lookback_days":7,"excluded_emails":[]}'::JSONB
FROM (VALUES ('private'), ('pool')) scopes(scope)
ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS provider_blocklist_runs (
    id BIGSERIAL PRIMARY KEY,
    scope TEXT NOT NULL REFERENCES provider_blocklist_rules(scope),
    version BIGINT NOT NULL,
    config JSONB NOT NULL,
    trigger TEXT NOT NULL,
    status TEXT NOT NULL,
    date_start TEXT NOT NULL,
    date_end TEXT NOT NULL,
    counts JSONB NOT NULL DEFAULT '{}',
    error TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    finished_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_provider_blocklist_runs_scope ON provider_blocklist_runs(scope,id DESC);
CREATE TABLE IF NOT EXISTS provider_blocklist_items (
    run_id BIGINT NOT NULL REFERENCES provider_blocklist_runs(id) ON DELETE CASCADE,
    position INTEGER NOT NULL,
    target_id BIGINT NOT NULL,
    email TEXT NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    evidence JSONB NOT NULL,
    outcome TEXT NOT NULL,
    PRIMARY KEY(run_id, position)
);
