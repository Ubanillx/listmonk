package migrations

import (
	"fmt"
	"io"
	"log"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jmoiron/sqlx"
)

func TestLinkCategorySchemaMatchesMigration(t *testing.T) {
	schema, err := os.ReadFile("../../schema.sql")
	if err != nil {
		t.Fatal(err)
	}
	normalize := func(s string) string { return strings.Join(strings.Fields(s), " ") }
	fragments := []string{
		"category TEXT NOT NULL DEFAULT 'link'",
		"CHECK (category IN ('link','attachment','unsubscribe'))",
	}
	for _, fragment := range fragments {
		if !strings.Contains(normalize(string(schema)), fragment) {
			t.Fatalf("schema.sql is missing %q", fragment)
		}
		if !strings.Contains(normalize(LinkCategorySQL), fragment) {
			t.Fatalf("migration is missing %q", fragment)
		}
	}
}

func TestLinkCategoryMigrationIsIdempotent(t *testing.T) {
	dsn := os.Getenv("MIGRATION_TEST_DSN")
	if dsn == "" {
		t.Skip("MIGRATION_TEST_DSN is not set")
	}
	db, err := sqlx.Connect("postgres", dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	db.SetMaxOpenConns(1)

	schema := fmt.Sprintf("link_category_%d", time.Now().UnixNano())
	if _, err := db.Exec("CREATE SCHEMA " + schema + "; SET search_path TO " + schema); err != nil {
		t.Fatal(err)
	}
	// Schema cleanup must run before the deferred db.Close.
	defer func() {
		if _, err := db.Exec("DROP SCHEMA IF EXISTS " + schema + " CASCADE"); err != nil {
			t.Logf("dropping schema %s: %v", schema, err)
		}
	}()
	for _, q := range []string{
		`CREATE TABLE settings (key TEXT PRIMARY KEY, value JSONB NOT NULL)`,
		`INSERT INTO settings(key, value) VALUES('app.root_url', '"https://mail.test"'::jsonb)`,
		`CREATE TABLE campaigns (id SERIAL PRIMARY KEY, uuid UUID NOT NULL UNIQUE)`,
		`INSERT INTO campaigns (uuid) VALUES
			('cccccccc-1111-4222-8333-444444444444'),
			('eeeeeeee-1111-4222-8333-444444444444'),
			('aaaaaaaa-1111-4222-8333-444444444444')`,
		`CREATE TABLE links (id SERIAL PRIMARY KEY, uuid UUID NOT NULL UNIQUE, url TEXT NOT NULL UNIQUE)`,
		`INSERT INTO links (uuid, url) VALUES
			(gen_random_uuid(), 'https://mail.test/email-media/token/catalog.pdf'),
			(gen_random_uuid(), 'https://view.officeapps.live.com/op/view.aspx?src=https%3A%2F%2Fmail.test%2Femail-media%2Ftoken%2Fdoc.docx'),
			(gen_random_uuid(), 'https://view.officeapps.live.com/op/view.aspx?src=https%3A%2F%2Fother.test%2Femail-media%2Ftoken%2Fdoc.docx'),
			(gen_random_uuid(), 'https://mail.test/subscription/cccccccc-1111-4222-8333-444444444444/dddddddd-1111-4222-8333-444444444444'),
			(gen_random_uuid(), 'https://mail.test/subscription/optin/dddddddd-1111-4222-8333-444444444444'),
			(gen_random_uuid(), 'https://example.org/offer')`,
		`CREATE TABLE campaign_links (campaign_id INT NOT NULL, link_id INT NOT NULL)`,
		`INSERT INTO campaign_links (campaign_id, link_id)
			SELECT c.id, l.id FROM campaigns c, links l
			WHERE c.uuid = 'cccccccc-1111-4222-8333-444444444444'
				AND l.url = 'https://mail.test/subscription/cccccccc-1111-4222-8333-444444444444/dddddddd-1111-4222-8333-444444444444'`,
		`INSERT INTO campaign_links (campaign_id, link_id)
			SELECT c.id, l.id FROM campaigns c, links l
			WHERE c.uuid = 'aaaaaaaa-1111-4222-8333-444444444444'
				AND l.url = 'https://example.org/offer'`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}

	logger := log.New(io.Discard, "", 0)
	if err := V6_76_0(db, nil, nil, logger); err != nil {
		t.Fatal(err)
	}
	assertCategories := func(stage string) {
		t.Helper()
		var categories []string
		if err := db.Select(&categories, `SELECT category FROM links ORDER BY id`); err != nil {
			t.Fatal(err)
		}
		want := []string{"attachment", "attachment", "link", "unsubscribe", "link", "link"}
		if strings.Join(categories, ",") != strings.Join(want, ",") {
			t.Fatalf("%s categories = %v, want %v", stage, categories, want)
		}
	}
	assertCategories("first run")

	// Rows registered after the upgrade carry their own category. Re-runs must
	// not reclassify a deliberate link to another campaign's unsubscribe URL:
	// the link is associated with a campaign that is not named in the URL.
	if _, err := db.Exec(`WITH l AS (
			INSERT INTO links (uuid, url, category)
			VALUES (gen_random_uuid(), 'https://mail.test/subscription/aaaaaaaa-1111-4222-8333-444444444444/dddddddd-1111-4222-8333-444444444444', 'link')
			RETURNING id
		)
		INSERT INTO campaign_links (campaign_id, link_id)
		SELECT (SELECT id FROM campaigns WHERE uuid = 'eeeeeeee-1111-4222-8333-444444444444'), id FROM l`); err != nil {
		t.Fatal(err)
	}
	if err := V6_76_0(db, nil, nil, logger); err != nil {
		t.Fatal(err)
	}
	var category string
	if err := db.Get(&category, `SELECT category FROM links WHERE url='https://mail.test/subscription/aaaaaaaa-1111-4222-8333-444444444444/dddddddd-1111-4222-8333-444444444444'`); err != nil {
		t.Fatal(err)
	}
	if category != "link" {
		t.Fatalf("post-upgrade link was reclassified: %q", category)
	}

	// Rows that already carry a classification keep it on re-runs.
	if _, err := db.Exec(`UPDATE links SET category='unsubscribe' WHERE url='https://mail.test/email-media/token/catalog.pdf'`); err != nil {
		t.Fatal(err)
	}
	if err := V6_76_0(db, nil, nil, logger); err != nil {
		t.Fatal(err)
	}
	if err := db.Get(&category, `SELECT category FROM links WHERE url='https://mail.test/email-media/token/catalog.pdf'`); err != nil {
		t.Fatal(err)
	}
	if category != "unsubscribe" {
		t.Fatalf("classified row was re-evaluated: %q", category)
	}
}
