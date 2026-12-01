package main

import (
	"fmt"
	"log"
	"strings"

	"github.com/jmoiron/sqlx"
	"github.com/knadh/koanf/v2"
	"github.com/knadh/listmonk/internal/migrations"
	"github.com/knadh/stuffbin"
	"github.com/lib/pq"
	"golang.org/x/mod/semver"
)

// migFunc represents a migration function for a particular version.
// fn (generally) executes database migrations and additionally
// takes the filesystem and config objects in case there are additional bits
// of logic to be performed before executing upgrades. fn is idempotent.
type migFunc struct {
	version string
	fn      func(*sqlx.DB, stuffbin.FileSystem, *koanf.Koanf, *log.Logger) error
}

// migList is the customer_list of available migList ordered by the semver.
// Each migration is a Go file in internal/migrations named after the semver.
// The functions are named as: v0.7.0 => migrations.V0_7_0() and are idempotent.
var migList = []migFunc{
	{"v0.4.0", migrations.V0_4_0},
	{"v0.7.0", migrations.V0_7_0},
	{"v0.8.0", migrations.V0_8_0},
	{"v0.9.0", migrations.V0_9_0},
	{"v1.0.0", migrations.V1_0_0},
	{"v2.0.0", migrations.V2_0_0},
	{"v2.1.0", migrations.V2_1_0},
	{"v2.2.0", migrations.V2_2_0},
	{"v2.3.0", migrations.V2_3_0},
	{"v2.4.0", migrations.V2_4_0},
	{"v2.5.0", migrations.V2_5_0},
	{"v3.0.0", migrations.V3_0_0},
	{"v4.0.0", migrations.V4_0_0},
	{"v4.1.0", migrations.V4_1_0},
	{"v5.0.0", migrations.V5_0_0},
	{"v5.1.0", migrations.V5_1_0},
	{"v6.0.0", migrations.V6_0_0},
	{"v6.1.0", migrations.V6_1_0},
	{"v6.2.0", migrations.V6_2_0},
	{"v6.3.0", migrations.V6_3_0},
	{"v6.4.0", migrations.V6_4_0},
	{"v6.5.0", migrations.V6_5_0},
	{"v6.6.0", migrations.V6_6_0},
	{"v6.7.0", migrations.V6_7_0},
	{"v6.8.0", migrations.V6_8_0},
	{"v6.9.0", migrations.V6_9_0},
	{"v6.10.0", migrations.V6_10_0},
	{"v6.11.0", migrations.V6_11_0},
	{"v6.12.0", migrations.V6_12_0},
	{"v6.13.0", migrations.V6_13_0},
	{"v6.14.0", migrations.V6_14_0},
	{"v6.15.0", migrations.V6_15_0},
	{"v6.16.0", migrations.V6_16_0},
	{"v6.17.0", migrations.V6_17_0},
	{"v6.18.0", migrations.V6_18_0},
	{"v6.19.0", migrations.V6_19_0},
	{"v6.20.0", migrations.V6_20_0},
	{"v6.21.0", migrations.V6_21_0},
	{"v6.23.0", migrations.V6_23_0},
	{"v6.25.0", migrations.V6_25_0},
	{"v6.26.0", migrations.V6_26_0},
	{"v6.27.0", migrations.V6_27_0},
	{"v6.29.0", migrations.V6_29_0},
	{"v6.30.0", migrations.V6_30_0},
	{"v6.31.0", migrations.V6_31_0},
	{"v6.32.0", migrations.V6_32_0},
	{"v6.33.0", migrations.V6_33_0},
	{"v6.34.0", migrations.V6_34_0},
	{"v6.36.0", migrations.V6_36_0},
	{"v6.37.0", migrations.V6_37_0},
	{"v6.38.0", migrations.V6_38_0},
	{"v6.39.0", migrations.V6_39_0},
	{"v6.40.0", migrations.V6_40_0},
	{"v6.41.0", migrations.V6_41_0},
	{"v6.42.0", migrations.V6_42_0},
	{"v6.43.0", migrations.V6_43_0},
	{"v6.44.0", migrations.V6_44_0},
	{"v6.45.0", migrations.V6_45_0},
	{"v6.46.0", migrations.V6_46_0},
	{"v6.47.0", migrations.V6_47_0},
	{"v6.48.0", migrations.V6_48_0},
	{"v6.49.0", migrations.V6_49_0},
	{"v6.50.0", migrations.V6_50_0},
	{"v6.51.0", migrations.V6_51_0},
	{"v6.52.0", migrations.V6_52_0},
	{"v6.53.0", migrations.V6_53_0},
	{"v6.54.0", migrations.V6_54_0},
	{"v6.55.0", migrations.V6_55_0},
	{"v6.56.0", migrations.V6_56_0},
	{"v6.57.0", migrations.V6_57_0},
	{"v6.58.0", migrations.V6_58_0},
	{"v6.59.0", migrations.V6_59_0},
	{"v6.60.0", migrations.V6_60_0},
	{"v6.61.0", migrations.V6_61_0},
	{"v6.62.0", migrations.V6_62_0},
	{"v6.63.0", migrations.V6_63_0},
	{"v6.64.0", migrations.V6_64_0},
	{"v6.65.0", migrations.V6_65_0},
	{"v6.66.0", migrations.V6_66_0},
	{"v6.67.0", migrations.V6_67_0},
	{"v6.68.0", migrations.V6_68_0},
	{"v6.69.0", migrations.V6_69_0},
	{"v6.70.0", migrations.V6_70_0},
	{"v6.71.0", migrations.V6_71_0},
	{"v6.72.0", migrations.V6_72_0},
	{"v6.73.0", migrations.V6_73_0},
	{"v6.74.0", migrations.V6_74_0},
	{"v6.75.0", migrations.V6_75_0},
	{"v6.76.0", migrations.V6_76_0},
	{"v6.77.0", migrations.V6_77_0},
}

// upgrade upgrades the database to the current version by running SQL migration files
// for all version from the last known version to the current one.
// If record is false, migration versions are not recorded in the DB (used for nightly builds).
func upgrade(db *sqlx.DB, fs stuffbin.FileSystem, prompt bool, record bool) {
	if prompt {
		var ok string
		fmt.Printf("** IMPORTANT: Take a backup of the database before upgrading.\n")
		fmt.Print("continue (y/n)?  ")
		if _, err := fmt.Scanf("%s", &ok); err != nil {
			lo.Fatalf("error reading value from terminal: %v", err)
		}
		if strings.ToLower(ok) != "y" {
			fmt.Println("upgrade cancelled")
			return
		}
	}

	_, toRun, err := getPendingMigrations(db)
	if err != nil {
		lo.Fatalf("error checking migrations: %v", err)
	}

	// No migrations to run.
	if len(toRun) == 0 {
		lo.Printf("no upgrades to run. Database is up to date.")
		return
	}

	// Execute migrations in succession.
	for _, m := range toRun {
		lo.Printf("running migration %s", m.version)
		if err := m.fn(db, fs, ko, lo); err != nil {
			lo.Fatalf("error running migration %s: %v", m.version, err)
		}

		// Record the migration version in the settings table. There was no
		// settings table until v0.7.0, so ignore the no-table errors.
		// For nightly builds, skip recording so migrations re-run on each boot.
		if record {
			if err := recordMigrationVersion(m.version, db); err != nil {
				if isTableNotExistErr(err) {
					continue
				}
				lo.Fatalf("error recording migration version %s: %v", m.version, err)
			}
		}
	}

	lo.Printf("upgrade complete")
}

// checkUpgrade checks if the current database schema matches the expected
// binary version.
func checkUpgrade(db *sqlx.DB) {
	lastVer, toRun, err := getPendingMigrations(db)
	if err != nil {
		lo.Fatalf("error checking migrations: %v", err)
	}

	// No migrations to run.
	if len(toRun) == 0 {
		return
	}

	var vers []string
	for _, m := range toRun {
		vers = append(vers, m.version)
	}

	lo.Fatalf(`there are %d pending database upgrade(s): %v. The last upgrade was %s. Backup the database and run listmonk --upgrade`,
		len(toRun), vers, lastVer)
}

// getPendingMigrations gets the pending migrations by comparing the last
// recorded migration in the DB against all migrations listed in `migrations`.
func getPendingMigrations(db *sqlx.DB) (string, []migFunc, error) {
	lastVer, err := getLastMigrationVersion(db)
	if err != nil {
		return "", nil, err
	}

	// Iterate through the migration versions and get everything above the last
	// upgraded semver.
	var toRun []migFunc
	for i, m := range migList {
		if semver.Compare(m.version, lastVer) > 0 {
			toRun = migList[i:]
			break
		}
	}

	return lastVer, toRun, nil
}

// getLastMigrationVersion returns the last migration semver recorded in the DB.
// If there isn't any, `v0.0.0` is returned.
func getLastMigrationVersion(db *sqlx.DB) (string, error) {
	var v string
	if err := db.Get(&v, `
		SELECT COALESCE(
			(SELECT value->>-1 FROM settings WHERE key='migrations'),
		'v0.0.0')`); err != nil {
		if isTableNotExistErr(err) {
			return "v0.0.0", nil
		}
		return v, err
	}
	return v, nil
}

// isTableNotExistErr checks if the given error represents a Postgres/pq
// "table does not exist" error.
func isTableNotExistErr(err error) bool {
	if p, ok := err.(*pq.Error); ok {
		// `settings` table does not exist. It was introduced in v0.7.0.
		if p.Code == "42P01" {
			return true
		}
	}
	return false
}
