package migrations

import (
	"log"

	"github.com/jmoiron/sqlx"
	"github.com/knadh/koanf/v2"
	"github.com/knadh/stuffbin"
)

func V6_76_0(db *sqlx.DB, _ stuffbin.FileSystem, _ *koanf.Koanf, _ *log.Logger) error {
	_, err := db.Exec(LinkCategorySQL)
	return err
}

// LinkCategorySQL classifies tracked campaign links for reporting. The
// backfill is repeatable: unsubscribe rows must be associated with the campaign
// named in the URL, so re-runs never reclassify a deliberately linked foreign
// unsubscribe URL (runtime classifies those as ordinary links). Sharing routes
// such as /subscription/optin/<uuid> also stay ordinary links.
const LinkCategorySQL = `
ALTER TABLE links ADD COLUMN IF NOT EXISTS category TEXT NOT NULL DEFAULT 'link';

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'links_category_check' AND conrelid = 'links'::regclass
    ) THEN
        ALTER TABLE links ADD CONSTRAINT links_category_check CHECK (category IN ('link','attachment','unsubscribe'));
    END IF;
END $$;

WITH root AS (
    SELECT rtrim(value#>>'{}','/') AS base FROM settings WHERE key='app.root_url'
), encoded AS (
    SELECT base, replace(replace(replace(base,'%','%25'),':','%3A'),'/','%2F') AS enc FROM root
)
UPDATE links l SET category = CASE
    WHEN left(split_part(split_part(l.url,'?',1),'#',1), length(r.base||'/email-media/')) = r.base||'/email-media/'
        OR (left(l.url, 50) = 'https://view.officeapps.live.com/op/view.aspx?src='
            AND position(r.enc||'%2Femail-media%2F' in l.url) > 0)
        THEN 'attachment'
    WHEN left(split_part(split_part(l.url,'?',1),'#',1), length(r.base||'/subscription/')) = r.base||'/subscription/'
        AND substring(split_part(split_part(l.url,'?',1),'#',1) from length(r.base||'/subscription/') + 1)
            ~ '^[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}$'
        AND EXISTS (
            SELECT 1 FROM campaign_links cl
            JOIN campaigns c ON c.id = cl.campaign_id
            WHERE cl.link_id = l.id
                AND lower(c.uuid::TEXT) = lower(substring(
                    split_part(split_part(l.url,'?',1),'#',1)
                    from length(r.base||'/subscription/') + 1 for 36))
        )
        THEN 'unsubscribe'
    ELSE l.category
END
FROM encoded r
WHERE l.category = 'link' AND r.base <> ''
    AND (
        left(split_part(split_part(l.url,'?',1),'#',1), length(r.base||'/email-media/')) = r.base||'/email-media/'
        OR (left(l.url, 50) = 'https://view.officeapps.live.com/op/view.aspx?src='
            AND position(r.enc||'%2Femail-media%2F' in l.url) > 0)
        OR (left(split_part(split_part(l.url,'?',1),'#',1), length(r.base||'/subscription/')) = r.base||'/subscription/'
            AND substring(split_part(split_part(l.url,'?',1),'#',1) from length(r.base||'/subscription/') + 1)
                ~ '^[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}$')
    );
`
