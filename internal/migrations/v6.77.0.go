package migrations

import (
	"log"

	"github.com/jmoiron/sqlx"
	"github.com/knadh/koanf/v2"
	"github.com/knadh/stuffbin"
)

// V6_77_0 adds the reverse membership index used by duplicate-email checks
// and row-level duplicate markers.
func V6_77_0(db *sqlx.DB, _ stuffbin.FileSystem, _ *koanf.Koanf, _ *log.Logger) error {
	_, err := db.Exec(PoolMemberContactIndexSQL)
	return err
}

const PoolMemberContactIndexSQL = `CREATE INDEX IF NOT EXISTS idx_pool_members_contact ON pool_members(contact_id)`
