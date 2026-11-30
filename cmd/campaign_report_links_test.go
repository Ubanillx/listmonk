package main

import (
	"fmt"
	"testing"
	"time"

	"github.com/knadh/listmonk/models"
)

func TestCampaignReportLinkCategories(t *testing.T) {
	a := newOrgPoolAllocationTestApp(t)
	seedOrgPoolAllocationFixtures(t, a.db)

	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := a.db.Exec(q, args...); err != nil {
			t.Fatal(err)
		}
	}
	var campaignID int
	if err := a.db.Get(&campaignID, `INSERT INTO campaigns(uuid,name,subject,from_email,body,messenger,status,owner_user_id,organization_id,visibility)
		VALUES(gen_random_uuid(),'Link categories','Subject','sender@example.test','Body','email','finished',$1,$2,'organization') RETURNING id`,
		orgPoolAllocationTestMemberUser, orgPoolAllocationTestHomeOrgID); err != nil {
		t.Fatal(err)
	}

	newCustomer := func(email string) int {
		t.Helper()
		var id int
		if err := a.db.Get(&id, `INSERT INTO customers(uuid,email,name,owner_user_id,organization_id)
			VALUES(gen_random_uuid(),$1,$1,$2,$3) RETURNING id`,
			email, orgPoolAllocationTestMemberUser, orgPoolAllocationTestHomeOrgID); err != nil {
			t.Fatal(err)
		}
		exec(`INSERT INTO campaign_recipients(campaign_id,customer_id,status,sent_at)
			VALUES($1,$2,'sent',NOW() - INTERVAL '10 minutes')`, campaignID, id)
		return id
	}
	webClicker := newCustomer("web@example.test")
	fileClicker := newCustomer("file@example.test")
	unsubClicker := newCustomer("unsub@example.test")
	newCustomer("quiet@example.test")

	link := func(url, category string) int {
		t.Helper()
		var id int
		if err := a.db.Get(&id, `INSERT INTO links(uuid,url,category) VALUES(gen_random_uuid(),$1,$2) RETURNING id`, url, category); err != nil {
			t.Fatal(err)
		}
		return id
	}
	webLink := link("https://example.test/offer", models.LinkCategoryLink)
	fileLink := link("https://example.test/email-media/token/catalog.pdf", models.LinkCategoryAttachment)
	unsubLink1 := link("https://example.test/subscription/campaign/customer-1", models.LinkCategoryUnsubscribe)
	unsubLink2 := link("https://example.test/subscription/campaign/customer-2", models.LinkCategoryUnsubscribe)

	exec(`INSERT INTO link_clicks(campaign_id,link_id,customer_id,created_at) VALUES
		($1,$2,$3,NOW() - INTERVAL '3 minutes'),
		($1,$4,$5,NOW() - INTERVAL '2 minutes'), ($1,$4,$5,NOW() - INTERVAL '1 minute'),
		($1,$6,$7,NOW() - INTERVAL '4 minutes'), ($1,$8,$7,NOW() - INTERVAL '2 minutes')`,
		campaignID, webLink, webClicker, fileLink, fileClicker, unsubLink1, unsubClicker, unsubLink2)

	access := models.WorkspaceAccess{
		Workspace: models.Workspace{OrganizationID: orgPoolAllocationTestHomeOrgID},
		UserID:    orgPoolAllocationTestMemberUser,
	}
	var dbNow time.Time
	if err := a.db.Get(&dbNow, `SELECT NOW()`); err != nil {
		t.Fatal(err)
	}
	from := dbNow.Add(-time.Hour).Format(time.RFC3339)
	to := dbNow.Add(time.Hour).Format(time.RFC3339)

	report, err := a.core.GetWorkspaceCampaignReportLinks(access, campaignID, from, to, true)
	if err != nil {
		t.Fatal(err)
	}
	if len(report.Categories) != 3 {
		t.Fatalf("categories = %+v", report.Categories)
	}
	for i, want := range []string{models.LinkCategoryLink, models.LinkCategoryAttachment, models.LinkCategoryUnsubscribe} {
		if report.Categories[i].Category != want {
			t.Fatalf("category %d = %q, want %q", i, report.Categories[i].Category, want)
		}
	}
	if got := report.Categories[0]; got.TotalClicks != 1 || len(got.Links) != 1 ||
		got.Links[0].LinkID != webLink || got.Links[0].Category != models.LinkCategoryLink || *got.UniqueClickers != 1 {
		t.Fatalf("website category = %+v", got)
	}
	if got := report.Categories[1]; got.TotalClicks != 2 || len(got.Links) != 1 ||
		got.Links[0].LinkID != fileLink || *got.UniqueClickers != 1 {
		t.Fatalf("attachment category = %+v", got)
	}
	unsub := report.Categories[2]
	if unsub.TotalClicks != 2 || len(unsub.Links) != 1 || *unsub.UniqueClickers != 1 {
		t.Fatalf("unsubscribe category = %+v", unsub)
	}
	if row := unsub.Links[0]; row.LinkID != 0 || row.URL != "" || row.Category != models.LinkCategoryUnsubscribe || row.TotalClicks != 2 {
		t.Fatalf("unsubscribe pseudo row = %+v", row)
	}

	cross, err := a.core.GetWorkspaceCampaignsReportLinks(access, []int{campaignID}, from, to, true)
	if err != nil {
		t.Fatal(err)
	}
	if len(cross.Categories) != 3 {
		t.Fatalf("cross categories = %+v", cross.Categories)
	}
	crossUnsub := cross.Categories[2]
	if len(crossUnsub.Links) != 1 || crossUnsub.Links[0].LinkID != 0 || crossUnsub.Links[0].URL != "" ||
		crossUnsub.Links[0].CampaignID != campaignID || crossUnsub.TotalClicks != 2 {
		t.Fatalf("cross unsubscribe = %+v", crossUnsub.Links)
	}

	// A second campaign keeps one collapsed unsubscribe row per campaign while
	// deduplicating category unique clickers across campaigns.
	var campaign2ID int
	if err := a.db.Get(&campaign2ID, `INSERT INTO campaigns(uuid,name,subject,from_email,body,messenger,status,owner_user_id,organization_id,visibility)
		VALUES(gen_random_uuid(),'Link categories 2','Subject 2','sender@example.test','Body','email','finished',$1,$2,'organization') RETURNING id`,
		orgPoolAllocationTestMemberUser, orgPoolAllocationTestHomeOrgID); err != nil {
		t.Fatal(err)
	}
	exec(`INSERT INTO campaign_recipients(campaign_id,customer_id,status,sent_at)
		VALUES($1,$2,'sent',NOW() - INTERVAL '10 minutes')`, campaign2ID, unsubClicker)
	unsub2Link := link("https://example.test/subscription/campaign-2/customer-2", models.LinkCategoryUnsubscribe)
	exec(`INSERT INTO link_clicks(campaign_id,link_id,customer_id,created_at) VALUES
		($1,$2,$3,NOW() - INTERVAL '3 minutes'), ($1,$2,$3,NOW() - INTERVAL '1 minute')`,
		campaign2ID, unsub2Link, unsubClicker)

	cross, err = a.core.GetWorkspaceCampaignsReportLinks(access, []int{campaignID, campaign2ID}, from, to, true)
	if err != nil {
		t.Fatal(err)
	}
	crossUnsub = cross.Categories[2]
	if crossUnsub.TotalClicks != 4 || *crossUnsub.UniqueClickers != 1 || len(crossUnsub.Links) != 2 {
		t.Fatalf("cross unsubscribe across campaigns = %+v", crossUnsub)
	}
	perCampaign := map[int]int{}
	for _, row := range crossUnsub.Links {
		if row.LinkID != 0 || row.URL != "" || row.Category != models.LinkCategoryUnsubscribe {
			t.Fatalf("cross unsubscribe pseudo row = %+v", row)
		}
		perCampaign[row.CampaignID] = row.TotalClicks
	}
	if perCampaign[campaignID] != 2 || perCampaign[campaign2ID] != 2 {
		t.Fatalf("cross unsubscribe per campaign = %v", perCampaign)
	}

	// Per-category detail caps keep attachment rows visible even when website
	// clicks dominate the date range.
	for i := 0; i < 55; i++ {
		extra := link(fmt.Sprintf("https://example.test/bulk/%02d", i), models.LinkCategoryLink)
		exec(`INSERT INTO link_clicks(campaign_id,link_id,customer_id,created_at)
			VALUES($1,$2,$3,NOW() - INTERVAL '5 minutes')`, campaignID, extra, webClicker)
	}
	cross, err = a.core.GetWorkspaceCampaignsReportLinks(access, []int{campaignID}, from, to, true)
	if err != nil {
		t.Fatal(err)
	}
	if got := cross.Categories[0]; got.TotalClicks != 56 || len(got.Links) != 50 {
		t.Fatalf("website category cap = %+v", got)
	}
	if got := cross.Categories[1]; len(got.Links) != 1 || got.Links[0].LinkID != fileLink {
		t.Fatalf("attachment category was crowded out: %+v", got)
	}

	recipientEmails := func(category string) []string {
		t.Helper()
		rows, _, err := a.core.QueryWorkspaceCampaignReportRecipients(access, campaignID, from, to,
			models.CampaignReportRecipientFilters{Opened: "all", Clicked: "all", Bounced: "all", LinkCategory: category}, 0, 20, false)
		if err != nil {
			t.Fatal(err)
		}
		out := make([]string, 0, len(rows))
		for _, row := range rows {
			out = append(out, row.Email)
		}
		return out
	}
	for category, want := range map[string]string{
		models.LinkCategoryLink:        "web@example.test",
		models.LinkCategoryAttachment:  "file@example.test",
		models.LinkCategoryUnsubscribe: "unsub@example.test",
	} {
		emails := recipientEmails(category)
		if len(emails) != 1 || emails[0] != want {
			t.Fatalf("recipients for %s = %v, want [%s]", category, emails, want)
		}
	}
}
