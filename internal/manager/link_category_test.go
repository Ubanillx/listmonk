package manager

import (
	"net/url"
	"testing"

	"github.com/knadh/listmonk/models"
)

func TestLinkCategoryClassifiesTrackedURLs(t *testing.T) {
	m := newTestManager()
	m.cfg.RootURL = "https://example.com"
	m.cfg.UnsubURL = "https://example.com/subscription/%s/%s"
	const campaign = "cccccccc-1111-4222-8333-444444444444"

	cases := []struct{ name, url, want string }{
		{"external website", "https://example.org/page", models.LinkCategoryLink},
		{"own website", "https://example.com/about", models.LinkCategoryLink},
		{"attachment view", "https://example.com/email-media/token/catalog.pdf", models.LinkCategoryAttachment},
		{"attachment download", "https://example.com/email-media/token/catalog.pdf?download=1", models.LinkCategoryAttachment},
		{"office viewer", "https://view.officeapps.live.com/op/view.aspx?src=" +
			url.QueryEscape("https://example.com/email-media/token/doc.docx"), models.LinkCategoryAttachment},
		{"office viewer other source", "https://view.officeapps.live.com/op/view.aspx?src=" +
			url.QueryEscape("https://other.example/email-media/token/doc.docx"), models.LinkCategoryLink},
		{"unsubscribe", "https://example.com/subscription/" + campaign + "/customer", models.LinkCategoryUnsubscribe},
		{"manage preferences", "https://example.com/subscription/" + campaign + "/customer?manage=true", models.LinkCategoryUnsubscribe},
		{"unsubscribe other campaign", "https://example.com/subscription/another-campaign/customer", models.LinkCategoryLink},
		{"optin sharing route", "https://example.com/subscription/optin/" + campaign, models.LinkCategoryLink},
		{"public form route", "https://example.com/subscription/form", models.LinkCategoryLink},
		{"unsubscribe other host", "https://evil.example/subscription/" + campaign + "/customer", models.LinkCategoryLink},
		{"lookalike media path", "https://example.com/email-media-other/file", models.LinkCategoryLink},
		{"empty", "", models.LinkCategoryLink},
	}
	for _, c := range cases {
		if got := m.linkCategory(c.url, campaign); got != c.want {
			t.Errorf("%s: category = %q, want %q", c.name, got, c.want)
		}
	}
}

func TestLinkCategoryHonorsRootPath(t *testing.T) {
	m := newTestManager()
	m.cfg.RootURL = "https://example.com/mail"
	m.cfg.UnsubURL = "https://example.com/mail/subscription/%s/%s"
	const campaign = "cccccccc-1111-4222-8333-444444444444"

	for _, c := range []struct{ url, want string }{
		{"https://example.com/mail/email-media/token/file.pdf", models.LinkCategoryAttachment},
		{"https://example.com/mail/subscription/" + campaign + "/customer", models.LinkCategoryUnsubscribe},
		{"https://example.com/email-media/token/file.pdf", models.LinkCategoryLink},
	} {
		if got := m.linkCategory(c.url, campaign); got != c.want {
			t.Errorf("%s: category = %q, want %q", c.url, got, c.want)
		}
	}
}

func TestTrackedLinkCategoriesAreStoredAtRegistration(t *testing.T) {
	store := &linkCaptureStore{}
	m := newTestManager()
	m.store = store
	m.cfg.RootURL = "https://example.com"
	m.cfg.UnsubURL = "https://example.com/subscription/%s/%s"
	m.cfg.LinkTrackURL = "https://listmonk.test/link/%s/%s/%s"
	m.cfg.IndividualTracking = true
	c := &models.Campaign{
		UUID:           "campaign",
		ContentType:    models.CampaignContentTypeHTML,
		AutoTrackLinks: true,
		Body: `<a href="https://example.com/subscription/campaign/customer">Unsubscribe</a>
<a href="https://example.com/subscription/optin/customer">Optin</a>
<a href="https://example.org/offer">Offer</a>`,
	}
	if err := c.CompileTemplate(m.TemplateFuncs(c)); err != nil {
		t.Fatalf("compile campaign template: %v", err)
	}
	if _, err := m.NewCampaignMessage(c, models.Customer{UUID: "customer"}); err != nil {
		t.Fatalf("new campaign message: %v", err)
	}

	want := []string{models.LinkCategoryUnsubscribe, models.LinkCategoryLink, models.LinkCategoryLink}
	if !equalStrings(store.categories, want) {
		t.Fatalf("stored categories = %v, want %v", store.categories, want)
	}
}
