package migrations

import (
	"fmt"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jmoiron/sqlx"
)

func TestPoolMemberContactIndexSchemaMatchesMigration(t *testing.T) {
	schema, err := os.ReadFile("../../schema.sql")
	if err != nil {
		t.Fatal(err)
	}
	normalize := func(s string) string { return strings.Join(strings.Fields(s), " ") }
	fragment := "idx_pool_members_contact ON pool_members(contact_id)"
	if !strings.Contains(normalize(string(schema)), fragment) {
		t.Fatalf("schema.sql is missing %q", fragment)
	}
	if !strings.Contains(normalize(PoolMemberContactIndexSQL), fragment) {
		t.Fatalf("migration is missing %q", fragment)
	}
}

func TestPoolMemberContactIndexMigrationIsIdempotent(t *testing.T) {
	dsn := os.Getenv("MIGRATION_TEST_DSN")
	if dsn == "" {
		t.Skip("MIGRATION_TEST_DSN is not set")
	}
	db, err := sqlx.Connect("postgres", dsn)
	if err != nil {
		t.Fatal(err)
	}
	db.SetMaxOpenConns(1)
	defer db.Close()

	schema := fmt.Sprintf("pool_member_index_%d", time.Now().UnixNano())
	if _, err := db.Exec("CREATE SCHEMA " + schema + "; SET search_path TO " + schema); err != nil {
		t.Fatal(err)
	}
	defer func() {
		if _, err := db.Exec("DROP SCHEMA IF EXISTS " + schema + " CASCADE"); err != nil {
			t.Logf("dropping schema %s: %v", schema, err)
		}
	}()
	if _, err := db.Exec(`CREATE TABLE pool_members (
		pool_id INTEGER NOT NULL,
		contact_id BIGINT NOT NULL,
		PRIMARY KEY (pool_id, contact_id)
	)`); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ {
		if err := V6_77_0(db, nil, nil, nil); err != nil {
			t.Fatalf("migration run %d: %v", i+1, err)
		}
	}
	var count int
	if err := db.Get(&count, `SELECT COUNT(*) FROM pg_indexes
		WHERE schemaname=$1 AND tablename='pool_members' AND indexname='idx_pool_members_contact'`, schema); err != nil {
		t.Fatal(err)
	}
	if count != 1 {
		t.Fatalf("pool member contact index count = %d, want 1", count)
	}
}
