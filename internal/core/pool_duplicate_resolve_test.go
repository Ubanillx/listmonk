package core

import (
	"strings"
	"testing"

	"github.com/knadh/listmonk/models"
)

const poolDuplicateResolveTestDDL = poolDuplicateTestDDL + `
CREATE TABLE campaign_recipients (pool_contact_id BIGINT);
CREATE TABLE campaign_views (pool_contact_id BIGINT);
CREATE TABLE link_clicks (pool_contact_id BIGINT);
CREATE TABLE bounces (id BIGSERIAL PRIMARY KEY, pool_contact_id BIGINT);
CREATE TABLE reply_ai_events (id BIGSERIAL PRIMARY KEY, pool_contact_id BIGINT);
CREATE TABLE reply_bounce_events (id BIGSERIAL PRIMARY KEY, pool_contact_id BIGINT);
CREATE TABLE campaign_unsubscriptions (recipient_type TEXT, recipient_id BIGINT);
CREATE TABLE campaign_send_errors (recipient_type TEXT, recipient_id BIGINT);
`

func TestDuplicateGroupDetailAndResolveMerge(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateResolveTestDDL)
	alpha := env.seedOrganization("Alpha")
	beta := env.seedOrganization("Beta")
	poolA := env.seedPool("Pool A")
	poolB := env.seedPool("Pool B")
	first := env.seedPoolContact("R1", "One", "dup@example.test", "Alpha", "active")
	second := env.seedPoolContact("R2", "Two", "DUP@example.test", "Beta", "blocklisted")
	env.joinPool(poolA, first)
	env.joinPool(poolB, second)
	alphaAllocation := env.seedAllocation(poolA, alpha)
	betaAllocation := env.seedAllocation(poolB, beta)
	env.allocate(alphaAllocation, first, "active")
	env.allocate(betaAllocation, second, "active")
	env.exclude(poolB, beta, betaAllocation, second, false)

	contacts, err := env.core.GetDuplicatePoolEmailGroup(first, 0, nil, false)
	if err != nil {
		t.Fatal(err)
	}
	if len(contacts) != 2 {
		t.Fatalf("group contacts = %d, want 2", len(contacts))
	}
	if len(contacts[1].Exclusions) != 1 || contacts[1].Exclusions[0].OrganizationName != "Beta" {
		t.Fatalf("group exclusions = %+v", contacts[1].Exclusions)
	}

	result, err := env.core.ResolvePoolDuplicateContacts("merge", first, []int64{second}, 0, nil, false)
	if err != nil {
		t.Fatal(err)
	}
	if result.Removed != 1 || result.Status != "blocklisted" {
		t.Fatalf("merge result = %+v, want one removed and blocklisted survivor", result)
	}
	var poolIDs []int
	if err := env.db.Select(&poolIDs, `SELECT pool_id FROM pool_members WHERE contact_id=$1 ORDER BY pool_id`, first); err != nil {
		t.Fatal(err)
	}
	if len(poolIDs) != 2 {
		t.Fatalf("merged pool memberships = %v, want both pools", poolIDs)
	}
	var allocationCount int
	if err := env.db.Get(&allocationCount, `SELECT COUNT(*) FROM org_pool_allocation_members WHERE contact_id=$1`, first); err != nil {
		t.Fatal(err)
	}
	if allocationCount != 2 {
		t.Fatalf("merged allocation memberships = %d, want 2", allocationCount)
	}
	var exclusionCount int
	if err := env.db.Get(&exclusionCount, `SELECT COUNT(*) FROM org_pool_allocation_exclusions WHERE contact_id=$1 AND restored_at IS NULL`, first); err != nil {
		t.Fatal(err)
	}
	if exclusionCount != 1 {
		t.Fatalf("merged exclusions = %d, want 1", exclusionCount)
	}
	var survivorStatus string
	if err := env.db.Get(&survivorStatus, `SELECT status FROM pool_contacts WHERE id=$1`, first); err != nil {
		t.Fatal(err)
	}
	if survivorStatus != "blocklisted" {
		t.Errorf("survivor status = %q, want blocklisted", survivorStatus)
	}
}

func TestDuplicateResolveBlocksHistoryAndValidatesScope(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateResolveTestDDL)
	alpha := env.seedOrganization("Alpha")
	poolA := env.seedPool("Pool A")
	first := env.seedPoolContact("R1", "One", "dup@example.test", "Alpha", "active")
	second := env.seedPoolContact("R2", "Two", "dup@example.test", "Beta", "active")
	env.joinPool(poolA, first)
	env.joinPool(poolA, second)
	alphaAllocation := env.seedAllocation(poolA, alpha)
	env.allocate(alphaAllocation, first, "active")
	env.allocate(alphaAllocation, second, "active")

	if _, err := env.core.ResolvePoolDuplicateContacts("delete", first, []int64{first}, 0, nil, false); err == nil {
		t.Fatal("resolving with keep in removes must fail")
	}
	if _, err := env.core.ResolvePoolDuplicateContacts("delete", first, []int64{second}, int64(poolA), []string{"Alpha"}, true); err == nil {
		t.Fatal("resolving outside the selected organizations must fail")
	}

	env.exec(`INSERT INTO campaign_recipients(pool_contact_id) VALUES($1)`, second)
	if _, err := env.core.ResolvePoolDuplicateContacts("delete", first, []int64{second}, 0, nil, false); err == nil {
		t.Fatal("resolving a contact with campaign history must fail")
	}
	var remaining int
	if err := env.db.Get(&remaining, `SELECT COUNT(*) FROM pool_contacts WHERE id=$1`, second); err != nil {
		t.Fatal(err)
	}
	if remaining != 1 {
		t.Fatal("blocked resolution must not delete the contact")
	}
}

func TestDuplicateResolveRejectsEmptyEmail(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateResolveTestDDL)
	env.seedOrganization("Alpha")
	pool := env.seedPool("Pool")
	empty := env.seedPoolContact("E1", "Empty", "", "Alpha", "active")
	other := env.seedPoolContact("E2", "Other", "", "Alpha", "active")
	env.joinPool(pool, empty)
	env.joinPool(pool, other)
	if _, err := env.core.ResolvePoolDuplicateContacts("delete", empty, []int64{other}, 0, nil, false); err == nil ||
		!strings.Contains(err.Error(), "e-mail") {
		t.Fatalf("empty e-mail resolution error = %v", err)
	}
}

func TestMatchPoolContactEmailBatchScope(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateResolveTestDDL)
	alpha := env.seedOrganization("Alpha")
	beta := env.seedOrganization("Beta")
	pool := env.seedPool("Pool")
	first := env.seedPoolContact("B1", "One", "batch@example.test", "Alpha", "active")
	second := env.seedPoolContact("B2", "Two", "BATCH@example.test", "Beta", "active")
	env.joinPool(pool, first)
	env.joinPool(pool, second)
	alphaAllocation := env.seedAllocation(pool, alpha)
	betaAllocation := env.seedAllocation(pool, beta)
	env.allocate(alphaAllocation, first, "active")
	env.allocate(betaAllocation, second, "active")

	matches, err := env.core.MatchPoolContactEmailBatch(0, true, []string{"Batch@Example.test", "none@example.test"})
	if err != nil {
		t.Fatal(err)
	}
	if len(matches) != 1 || matches[0].Count != 2 || len(matches[0].Departments) != 2 {
		t.Fatalf("global batch matches = %+v", matches)
	}
	matches, err = env.core.MatchPoolContactEmailBatch(int(alpha), false, []string{"batch@example.test"})
	if err != nil {
		t.Fatal(err)
	}
	if len(matches) != 1 || matches[0].Count != 1 || len(matches[0].Departments) != 1 {
		t.Fatalf("organization batch matches = %+v", matches)
	}
}

func TestDuplicateResolveDedupesTransferredExclusions(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateResolveTestDDL)
	org := env.seedOrganization("Org")
	pool := env.seedPool("Pool")
	keep := env.seedPoolContact("K", "Keep", "dup@example.test", "Org", "active")
	second := env.seedPoolContact("S", "Second", "dup@example.test", "Org", "active")
	third := env.seedPoolContact("T", "Third", "DUP@example.test", "Org", "active")
	env.joinPool(pool, keep)
	env.joinPool(pool, second)
	env.joinPool(pool, third)
	allocation := env.seedAllocation(pool, org)
	env.allocate(allocation, keep, "active")
	env.allocate(allocation, second, "active")
	env.allocate(allocation, third, "active")
	env.exclude(pool, org, allocation, second, false)
	env.exclude(pool, org, allocation, third, false)

	result, err := env.core.ResolvePoolDuplicateContacts("merge", keep, []int64{second, third}, 0, nil, false)
	if err != nil {
		t.Fatal(err)
	}
	if result.Removed != 2 {
		t.Fatalf("removed = %d, want 2", result.Removed)
	}
	var exclusionCount int
	if err := env.db.Get(&exclusionCount, `SELECT COUNT(*) FROM org_pool_allocation_exclusions
		WHERE contact_id=$1 AND restored_at IS NULL`, keep); err != nil {
		t.Fatal(err)
	}
	if exclusionCount != 1 {
		t.Fatalf("transferred exclusions = %d, want one deduplicated row", exclusionCount)
	}
}

func TestPoolImportScopedHints(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateTestDDL)
	env.seedOrganization("Alpha")
	env.seedOrganization("Beta")
	pool := env.seedPool("Import pool")
	existing := env.seedPoolContact("OLD", "Existing", "shared@example.test", "Alpha", "active")
	env.joinPool(pool, existing)
	rows := []models.PoolContactImportRow{
		{Row: 2, CustomerCode: "NEW", Name: "New", Email: "shared@example.test", AllocationDepartment: "Beta"},
	}
	result, err := env.core.ImportPoolContactsScoped(pool, 1, rows, false, false)
	if err != nil {
		t.Fatal(err)
	}
	if result.Created != 1 || result.EmailDuplicates != 0 || findImportIssue(result, "email_duplicate") != nil {
		t.Fatalf("scoped import result = %+v, want no e-mail hints", result)
	}
}

func TestPoolListDuplicateEmailCountScope(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateResolveTestDDL)
	alpha := env.seedOrganization("Alpha")
	pool := env.seedPool("Pool")
	first := env.seedPoolContact("C1", "One", "count@example.test", "Alpha", "active")
	second := env.seedPoolContact("C2", "Two", "count@example.test", "Alpha", "active")
	env.joinPool(pool, first)
	env.joinPool(pool, second)
	allocation := env.seedAllocation(pool, alpha)
	env.allocate(allocation, first, "active")
	env.allocate(allocation, second, "active")

	rows, _, err := env.core.QueryAllPoolContacts(0, true, "all", "", 0, nil, "id", "desc", 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	full, ok := rows.([]models.PoolContact)
	if !ok || len(full) == 0 {
		t.Fatalf("platform rows = %T %d", rows, len(full))
	}
	if full[0].DuplicateEmailCount != 1 {
		t.Errorf("platform duplicate count = %d, want 1", full[0].DuplicateEmailCount)
	}
	safeRows, _, err := env.core.QueryAllPoolContacts(int(alpha), false, "all", "", 0, nil, "id", "desc", 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := safeRows.([]models.SafePoolContact); !ok {
		t.Fatalf("organization rows = %T, want safe DTO", safeRows)
	}
}
