package core

import (
	"slices"
	"strings"
	"testing"

	"github.com/knadh/listmonk/models"
)

const poolDuplicateTestDDL = poolRecipientsTestDDL + `
ALTER TABLE pool_contacts ADD COLUMN allocation_department TEXT NOT NULL DEFAULT '';
`

func (env *poolRecipientsTestEnv) seedPoolContact(code, name, email, department, status string) int64 {
	env.t.Helper()
	return env.id(`INSERT INTO pool_contacts(customer_code,email,name,status,allocation_department)
		VALUES($1,$2,$3,$4,$5) RETURNING id`, code, email, name, status, department)
}

func findImportIssue(result models.PoolContactImportResult, reason string) *models.PoolContactImportIssue {
	for i := range result.Issues {
		if result.Issues[i].Reason == reason {
			return &result.Issues[i]
		}
	}
	return nil
}

func TestQueryDuplicatePoolEmailsScopeAndSelection(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateTestDDL)
	alpha := env.seedOrganization("Alpha")
	beta := env.seedOrganization("Beta")
	poolA := env.seedPool("Pool A")
	poolB := env.seedPool("Pool B")

	first := env.seedPoolContact("C1", "One", "Shared@Example.test", "Alpha", "active")
	second := env.seedPoolContact("C2", "Two", "shared@example.test", "Beta", "active")
	env.seedPoolContact("C3", "Other", "other@example.test", "Alpha", "active")
	env.seedPoolContact("C4", "No email", "", "Alpha", "active")
	env.seedPoolContact("C5", "No email", "", "Beta", "active")

	env.joinPool(poolA, first)
	env.joinPool(poolB, first) // One record in two pools is still one contact.
	env.joinPool(poolA, second)

	groups, total, duplicates, err := env.core.QueryDuplicatePoolEmails(0, true, 0, nil, false, 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if total != 1 || duplicates != 2 || len(groups) != 1 {
		t.Fatalf("global duplicate groups = %d/%d/%d, want 1 group, 2 contacts", len(groups), total, duplicates)
	}
	if groups[0].Masked || !strings.EqualFold(groups[0].Email, "shared@example.test") {
		t.Errorf("platform group = %+v, want plaintext stored address", groups[0])
	}
	if !slices.Equal(groups[0].Departments, []string{"Alpha", "Beta"}) {
		t.Errorf("departments = %v", groups[0].Departments)
	}

	// A single organization's workspace sees only its allocation members.
	alphaAllocation := env.seedAllocation(poolA, alpha)
	betaAllocation := env.seedAllocation(poolA, beta)
	env.allocate(alphaAllocation, first, "active")
	env.allocate(betaAllocation, second, "active")
	groups, total, _, err = env.core.QueryDuplicatePoolEmails(int(alpha), false, 0, nil, false, 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if total != 0 || len(groups) != 0 {
		t.Fatalf("organization scope groups = %d, want none", total)
	}

	// A platform administrator inside the organization workspace is scoped to
	// that workspace but keeps plaintext visibility.
	groups, total, _, err = env.core.QueryDuplicatePoolEmails(int(alpha), true, 0, nil, false, 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if total != 0 {
		t.Fatalf("platform admin in organization scope groups = %d, want none", total)
	}

	// A personal-space master-data delegate widens the scope but not plaintext.
	groups, total, _, err = env.core.QueryDuplicatePoolEmails(0, false, 0, nil, false, 0, 0, true)
	if err != nil {
		t.Fatal(err)
	}
	if total != 1 || len(groups) != 1 || !groups[0].Masked {
		t.Fatalf("global delegate = %+v, want one masked group", groups)
	}
	if groups[0].Email == "shared@example.test" || groups[0].Email == "Shared@Example.test" {
		t.Errorf("delegate e-mail = %q, want masked", groups[0].Email)
	}

	// The organization selection defines the comparison set.
	if _, total, _, err = env.core.QueryDuplicatePoolEmails(0, true, 0, []string{"Alpha"}, true, 0, 0); err != nil {
		t.Fatal(err)
	} else if total != 0 {
		t.Errorf("single selected organization groups = %d, want none", total)
	}
	groups, total, _, err = env.core.QueryDuplicatePoolEmails(0, true, 0, []string{"Alpha", "Beta"}, true, 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if total != 1 || len(groups) != 1 {
		t.Fatalf("selected organizations groups = %d, want one", total)
	}
	if _, total, _, err = env.core.QueryDuplicatePoolEmails(0, true, 0, []string{}, true, 0, 0); err != nil {
		t.Fatal(err)
	} else if total != 0 {
		t.Errorf("empty organization selection groups = %d, want none", total)
	}
	if _, total, _, err = env.core.QueryDuplicatePoolEmails(0, true, 0, []string{""}, true, 0, 0); err != nil {
		t.Fatal(err)
	} else if total != 0 {
		t.Errorf("unassigned selection groups = %d, want none (empty addresses are excluded)", total)
	}

	// Pool filtering follows the page context.
	groups, total, _, err = env.core.QueryDuplicatePoolEmails(0, true, int64(poolA), nil, false, 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if total != 1 {
		t.Errorf("pool A groups = %d, want one", total)
	}
	if _, total, _, err = env.core.QueryDuplicatePoolEmails(0, true, int64(poolB), nil, false, 0, 0); err != nil {
		t.Fatal(err)
	} else if total != 0 {
		t.Errorf("pool B groups = %d, want none (the shared contact appears once)", total)
	}
}

func TestMatchPoolContactEmailsScope(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateTestDDL)
	alpha := env.seedOrganization("Alpha")
	beta := env.seedOrganization("Beta")
	pool := env.seedPool("Pool")

	first := env.seedPoolContact("C1", "One", "shared@example.test", "Alpha", "active")
	second := env.seedPoolContact("C2", "Two", "SHARED@example.test", "Beta", "active")
	env.joinPool(pool, first)
	env.joinPool(pool, second)
	alphaAllocation := env.seedAllocation(pool, alpha)
	betaAllocation := env.seedAllocation(pool, beta)
	env.allocate(alphaAllocation, first, "active")
	env.allocate(betaAllocation, second, "active")

	count, departments, err := env.core.MatchPoolContactEmails("Shared@Example.test", 0, 0, true)
	if err != nil {
		t.Fatal(err)
	}
	if count != 2 || !slices.Equal(departments, []string{"Alpha", "Beta"}) {
		t.Errorf("platform match = %d/%v, want 2/[Alpha Beta]", count, departments)
	}
	if count, departments, err = env.core.MatchPoolContactEmails("shared@example.test", first, 0, true); err != nil {
		t.Fatal(err)
	} else if count != 1 || !slices.Equal(departments, []string{"Beta"}) {
		t.Errorf("excluding self match = %d/%v, want 1/[Beta]", count, departments)
	}
	if count, departments, err = env.core.MatchPoolContactEmails("shared@example.test", 0, int(alpha), false); err != nil {
		t.Fatal(err)
	} else if count != 1 || !slices.Equal(departments, []string{"Alpha"}) {
		t.Errorf("organization match = %d/%v, want 1/[Alpha]", count, departments)
	}
	if count, _, err = env.core.MatchPoolContactEmails("shared@example.test", 0, 0, false); err != nil {
		t.Fatal(err)
	} else if count != 0 {
		t.Errorf("personal non-delegate match = %d, want 0", count)
	}
	if count, _, err = env.core.MatchPoolContactEmails("shared@example.test", 0, 0, false, true); err != nil {
		t.Fatal(err)
	} else if count != 2 {
		t.Errorf("personal delegate match = %d, want 2", count)
	}
}

func TestPoolImportReportsDuplicateEmails(t *testing.T) {
	env := newPoolRecipientsTestEnvWithDDL(t, poolDuplicateTestDDL)
	env.seedOrganization("Alpha")
	env.seedOrganization("Beta")
	pool := env.seedPool("Import pool")
	existing := env.seedPoolContact("OLD", "Existing", "shared@example.test", "Alpha", "active")
	env.joinPool(pool, existing)

	rows := []models.PoolContactImportRow{
		{Row: 2, CustomerCode: "B1", Name: "Beta one", Email: "shared@example.test", AllocationDepartment: "Beta"},
		{Row: 3, CustomerCode: "B2", Name: "Beta two", Email: "file@example.test", AllocationDepartment: "Beta"},
		{Row: 4, CustomerCode: "A2", Name: "Alpha two", Email: "FILE@example.test", AllocationDepartment: "Alpha"},
		{Row: 5, CustomerCode: "A3", Name: "Alpha three", Email: "alone@example.test", AllocationDepartment: "Alpha"},
	}
	result, err := env.core.ImportPoolContacts(pool, 1, rows, false)
	if err != nil {
		t.Fatal(err)
	}
	if result.Valid != 4 || result.Created != 4 || result.EmailDuplicates != 2 {
		t.Fatalf("import result = %+v, want 4 valid/created and 2 e-mail duplicates", result)
	}
	firstDuplicate := findImportIssue(result, "email_duplicate")
	if firstDuplicate == nil || firstDuplicate.Row != 2 {
		t.Fatalf("first e-mail duplicate issue = %+v", firstDuplicate)
	}
	if !slices.Equal(firstDuplicate.ExistingDepartments, []string{"Alpha"}) {
		t.Errorf("existing departments = %v, want [Alpha]", firstDuplicate.ExistingDepartments)
	}
	var fileDuplicate *models.PoolContactImportIssue
	for i := range result.Issues {
		if result.Issues[i].Reason == "email_duplicate" && result.Issues[i].Row == 4 {
			fileDuplicate = &result.Issues[i]
		}
	}
	if fileDuplicate == nil || !slices.Equal(fileDuplicate.ExistingDepartments, []string{"Beta"}) {
		t.Fatalf("file duplicate issue = %+v, want row 4 in Beta", fileDuplicate)
	}

	// Re-importing the first identity updates the existing contact and still
	// reports the other organization's copy.
	again, err := env.core.ImportPoolContacts(pool, 1, rows[:1], false)
	if err != nil {
		t.Fatal(err)
	}
	if again.Existing != 1 || again.Created != 0 || again.EmailDuplicates != 1 {
		t.Fatalf("reimport result = %+v, want existing 1 and one warning", again)
	}
	if issue := findImportIssue(again, "email_duplicate"); issue == nil ||
		!slices.Equal(issue.ExistingDepartments, []string{"Alpha"}) {
		t.Fatalf("reimport duplicate issue = %+v", issue)
	}

	// Blocklist imports change suppression only and never emit this hint.
	blocked, err := env.core.ImportPoolContacts(pool, 1, rows, true)
	if err != nil {
		t.Fatal(err)
	}
	if blocked.EmailDuplicates != 0 || findImportIssue(blocked, "email_duplicate") != nil {
		t.Fatalf("blocklist result = %+v, want no e-mail duplicate hints", blocked)
	}
}
