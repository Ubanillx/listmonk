package manager

import (
	"bytes"
	"fmt"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/knadh/listmonk/models"
	"github.com/paulbellamy/ratecounter"
)

type linkCaptureStore struct {
	Store
	urls       []string
	categories []string
}

func (s *linkCaptureStore) CreateLink(_ string, url, category string) (string, error) {
	s.urls = append(s.urls, url)
	s.categories = append(s.categories, category)
	return fmt.Sprintf("link-%d", len(s.urls)), nil
}

func (s *linkCaptureStore) MarkCampaignMessageSent(int, int) error             { return nil }
func (s *linkCaptureStore) MarkCampaignRecipientStatus(int, int, string) error { return nil }

type captureMessenger struct {
	sent chan models.Message
}

func (c *captureMessenger) Name() string                { return "email" }
func (c *captureMessenger) Push(m models.Message) error { c.sent <- m; return nil }
func (c *captureMessenger) Flush() error                { return nil }
func (c *captureMessenger) Close() error                { return nil }

func TestNewCampaignMessageUsesOwnerAccountAttribs(t *testing.T) {
	m := newTestManager()
	c := &models.Campaign{
		UUID:             "campaign",
		Subject:          "subject",
		Body:             `{{ .Customer.Attribs.whatsapp }}`,
		ContentType:      models.CampaignContentTypeHTML,
		OwnerUserAttribs: models.JSON{"whatsapp": "+8613800000000"},
	}
	if err := c.CompileTemplate(m.GenericTemplateFuncs()); err != nil {
		t.Fatalf("compile campaign template: %v", err)
	}

	msg, err := m.NewCampaignMessage(c, models.Customer{
		Email:   "recipient@example.com",
		Name:    "Recipient",
		UUID:    "customer",
		Attribs: models.JSON{"whatsapp": "customer-value"},
	})
	if err != nil {
		t.Fatalf("new campaign message: %v", err)
	}
	if got := string(msg.Body()); !strings.Contains(got, "8613800000000") {
		t.Fatalf("message body = %q, account field was not injected", got)
	} else if strings.Contains(got, "customer-value") {
		t.Fatalf("message body = %q, customer field overrode account field", got)
	}
}

func TestNewCampaignMessageAutoTracksRenderedTemplateAndCustomFieldLinks(t *testing.T) {
	store := &linkCaptureStore{}
	m := newTestManager()
	m.store = store
	m.cfg.IndividualTracking = true
	m.cfg.LinkTrackURL = "https://listmonk.test/link/%s/%s/%s"
	c := &models.Campaign{
		UUID:           "campaign",
		Subject:        "subject",
		ContentType:    models.CampaignContentTypeHTML,
		AutoTrackLinks: true,
		TemplateBody:   `<section><a href="https://template.example/path">Template</a>{{ template "content" . }}</section>`,
		Body: `<a href="{{ .Customer.Attribs.customURL }}">Custom field</a>
<a href="https://body.example/path">Body</a>
<a href="https://explicit.example/path@TrackLink">Explicit</a>`,
	}
	if err := c.CompileTemplate(m.TemplateFuncs(c)); err != nil {
		t.Fatalf("compile campaign template: %v", err)
	}

	msg, err := m.NewCampaignMessage(c, models.Customer{
		Email:   "recipient@example.com",
		UUID:    "customer",
		Attribs: models.JSON{"customURL": "https://custom.example/path"},
	})
	if err != nil {
		t.Fatalf("new campaign message: %v", err)
	}

	wantURLs := []string{
		"https://body.example/path",
		"https://explicit.example/path",
		"https://template.example/path",
		"https://custom.example/path",
	}
	if len(store.urls) != len(wantURLs) {
		t.Fatalf("registered links = %v, want %v", store.urls, wantURLs)
	}
	for _, want := range wantURLs {
		if !containsString(store.urls, want) {
			t.Fatalf("registered links = %v, missing %q", store.urls, want)
		}
	}

	body := string(msg.Body())
	for _, original := range wantURLs {
		if strings.Contains(body, original) {
			t.Fatalf("rendered message retained untracked URL %q: %q", original, body)
		}
	}
	for i := 1; i <= len(wantURLs); i++ {
		tracked := fmt.Sprintf("https://listmonk.test/link/link-%d/campaign/customer", i)
		if !strings.Contains(body, tracked) {
			t.Fatalf("rendered message missing tracked URL %q: %q", tracked, body)
		}
	}
}

func TestNewCampaignMessageDoesNotAutoTrackWhenDisabled(t *testing.T) {
	store := &linkCaptureStore{}
	m := newTestManager()
	m.store = store
	m.cfg.IndividualTracking = true
	m.cfg.LinkTrackURL = "https://listmonk.test/link/%s/%s/%s"
	c := &models.Campaign{
		UUID:         "campaign",
		Subject:      "subject",
		ContentType:  models.CampaignContentTypeHTML,
		TemplateBody: `<section><a href="https://template.example/path">Template</a>{{ template "content" . }}</section>`,
		Body:         `<a href="{{ .Customer.Attribs.customURL }}">Custom field</a>`,
	}
	if err := c.CompileTemplate(m.TemplateFuncs(c)); err != nil {
		t.Fatalf("compile campaign template: %v", err)
	}

	msg, err := m.NewCampaignMessage(c, models.Customer{
		Email:   "recipient@example.com",
		UUID:    "customer",
		Attribs: models.JSON{"customURL": "https://custom.example/path"},
	})
	if err != nil {
		t.Fatalf("new campaign message: %v", err)
	}
	if len(store.urls) != 0 {
		t.Fatalf("automatic links were registered while disabled: %v", store.urls)
	}
	for _, original := range []string{"https://template.example/path", "https://custom.example/path"} {
		if !strings.Contains(string(msg.Body()), original) {
			t.Fatalf("rendered message did not retain original URL %q: %q", original, msg.Body())
		}
	}
}

func TestNewCampaignMessageAutoTracksTemplateLinksWithAggregateTracking(t *testing.T) {
	store := &linkCaptureStore{}
	m := newTestManager()
	m.store = store
	m.cfg.LinkTrackURL = "https://listmonk.test/link/%s/%s/%s"
	c := &models.Campaign{
		UUID:           "campaign",
		Subject:        "subject",
		ContentType:    models.CampaignContentTypeHTML,
		AutoTrackLinks: true,
		TemplateBody:   `<a href="https://template.example/path">Template</a>{{ template "content" . }}`,
	}
	if err := c.CompileTemplate(m.TemplateFuncs(c)); err != nil {
		t.Fatalf("compile campaign template: %v", err)
	}

	msg, err := m.NewCampaignMessage(c, models.Customer{
		Email: "recipient@example.com",
		UUID:  "customer",
	})
	if err != nil {
		t.Fatalf("new campaign message: %v", err)
	}

	if got, want := store.urls, []string{"https://template.example/path"}; !equalStrings(got, want) {
		t.Fatalf("registered links = %v, want %v", got, want)
	}
	wantURL := fmt.Sprintf("https://listmonk.test/link/link-1/campaign/%s", dummyUUID)
	if !strings.Contains(string(msg.Body()), wantURL) {
		t.Fatalf("rendered message missing aggregate tracking URL %q: %q", wantURL, msg.Body())
	}
}

func TestCampaignAttachmentLinksAreAutoTrackedOnSend(t *testing.T) {
	store := &linkCaptureStore{}
	m := newTestManager()
	m.store = store
	m.cfg.RootURL = "https://example.com"
	m.cfg.IndividualTracking = true
	m.cfg.LinkTrackURL = "https://listmonk.test/link/%s/%s/%s"

	c := &models.Campaign{
		UUID: "campaign", Messenger: "email", ContentType: models.CampaignContentTypeHTML,
		AutoTrackLinks: true, Attachments: linkedTestMedia(),
	}
	original := `<html><body><p>Hello</p><a href="https://listmonk.test/link/existing/campaign/customer">Kept</a></body></html>`
	msg := CampaignMessage{
		Campaign: c, Customer: models.Customer{UUID: "customer"}, pipe: &pipe{},
		body: []byte(original), altBody: []byte("Hello"),
	}

	body, alt, remaining, err := m.linkCampaignBody(&msg)
	if err != nil || len(remaining) != 0 {
		t.Fatalf("link campaign body: %v %+v", err, remaining)
	}

	wantURLs := []string{
		"https://example.com/email-media/pdf-token/catalog.pdf",
		"https://example.com/email-media/pdf-token/catalog.pdf?download=1",
	}
	if !equalStrings(store.urls, wantURLs) {
		t.Fatalf("registered links = %v, want %v", store.urls, wantURLs)
	}
	if !equalStrings(store.categories, []string{models.LinkCategoryAttachment, models.LinkCategoryAttachment}) {
		t.Fatalf("stored categories = %v, want attachment", store.categories)
	}
	htmlBody := string(body)
	for _, want := range []string{
		`href="https://listmonk.test/link/link-1/campaign/customer"`,
		`href="https://listmonk.test/link/link-2/campaign/customer"`,
		`src="https://example.com/email-media/image-token/photo.png"`,
		`href="https://listmonk.test/link/existing/campaign/customer"`,
	} {
		if !strings.Contains(htmlBody, want) {
			t.Fatalf("message body missing %q: %s", want, htmlBody)
		}
	}
	if strings.Contains(htmlBody, `href="https://example.com/email-media/`) {
		t.Fatalf("attachment link was not tracked: %s", htmlBody)
	}
	if strings.Contains(string(alt), "/link/") ||
		!strings.Contains(string(alt), "catalog.pdf: https://example.com/email-media/pdf-token/catalog.pdf") {
		t.Fatalf("alternative text should keep direct file links: %s", alt)
	}
	if string(msg.body) != original {
		t.Fatalf("campaign message body was mutated: %s", msg.body)
	}

	// Campaign email pipes deliver through pushMessage, which runs a second
	// media pass. With the media attachments already reduced, that pass must
	// leave the tracked body and alternative text untouched.
	relinked, relinkedAlt, relinkedAtt, err := LinkMediaAttachments(body, alt, remaining, "https://example.com", false, "")
	if err != nil || len(relinkedAtt) != 0 || !bytes.Equal(relinked, body) || !bytes.Equal(relinkedAlt, alt) {
		t.Fatalf("tracked body changed on the second media pass: %v %q %q", err, relinked, relinkedAlt)
	}
}

func TestCampaignAttachmentLinksUseAggregateTracking(t *testing.T) {
	store := &linkCaptureStore{}
	m := newTestManager()
	m.store = store
	m.cfg.RootURL = "https://example.com"
	m.cfg.LinkTrackURL = "https://listmonk.test/link/%s/%s/%s"
	c := &models.Campaign{
		UUID: "campaign", Messenger: "email", ContentType: models.CampaignContentTypeHTML,
		AutoTrackLinks: true, Attachments: linkedTestMedia(),
	}
	msg := CampaignMessage{
		Campaign: c, Customer: models.Customer{UUID: "customer"}, pipe: &pipe{},
		body: []byte(`<html><body><p>Hello</p></body></html>`), altBody: []byte("Hello"),
	}

	body, _, _, err := m.linkCampaignBody(&msg)
	if err != nil {
		t.Fatalf("link campaign body: %v", err)
	}
	wantURL := "https://listmonk.test/link/link-1/campaign/" + dummyUUID
	if !strings.Contains(string(body), `href="`+wantURL+`"`) {
		t.Fatalf("attachment links did not use aggregate tracking %q: %s", wantURL, body)
	}
	if !equalStrings(store.urls, []string{
		"https://example.com/email-media/pdf-token/catalog.pdf",
		"https://example.com/email-media/pdf-token/catalog.pdf?download=1",
	}) {
		t.Fatalf("registered links = %v", store.urls)
	}
}

func TestCampaignAttachmentLinksStayDirectWhenNotTracked(t *testing.T) {
	cases := []struct {
		name string
		pipe *pipe
		edit func(*Manager, *models.Campaign)
	}{
		{"test send", nil, nil},
		{"auto-track disabled", &pipe{}, func(_ *Manager, c *models.Campaign) { c.AutoTrackLinks = false }},
		{"global tracking disabled", &pipe{}, func(m *Manager, _ *models.Campaign) { m.cfg.DisableTracking = true }},
		{"plain content", &pipe{}, func(_ *Manager, c *models.Campaign) { c.ContentType = models.CampaignContentTypePlain }},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			store := &linkCaptureStore{}
			m := newTestManager()
			m.store = store
			m.cfg.RootURL = "https://example.com"
			m.cfg.IndividualTracking = true
			m.cfg.LinkTrackURL = "https://listmonk.test/link/%s/%s/%s"

			c := &models.Campaign{
				UUID: "campaign", Messenger: "email", ContentType: models.CampaignContentTypeHTML,
				AutoTrackLinks: true, Attachments: linkedTestMedia(),
			}
			if tc.edit != nil {
				tc.edit(m, c)
			}
			msg := CampaignMessage{
				Campaign: c, Customer: models.Customer{UUID: "customer"}, pipe: tc.pipe,
				body: []byte(`<html><body><p>Hello</p></body></html>`), altBody: []byte("Hello"),
			}

			body, _, _, err := m.linkCampaignBody(&msg)
			if err != nil {
				t.Fatalf("link campaign body: %v", err)
			}
			if len(store.urls) != 0 {
				t.Fatalf("links were registered while tracking is off: %v", store.urls)
			}
			if strings.Contains(string(body), "/link/") {
				t.Fatalf("message body contains a tracking link: %s", body)
			}
			if c.ContentType != models.CampaignContentTypePlain &&
				!strings.Contains(string(body), `href="https://example.com/email-media/pdf-token/catalog.pdf"`) {
				t.Fatalf("attachment link did not stay direct: %s", body)
			}
		})
	}
}

func TestWorkerTracksAttachmentLinksBeforeDelivery(t *testing.T) {
	store := &linkCaptureStore{}
	m := newTestManager()
	m.store = store
	m.cfg.RootURL = "https://example.com"
	m.cfg.IndividualTracking = true
	m.cfg.LinkTrackURL = "https://listmonk.test/link/%s/%s/%s"
	t.Cleanup(m.Close)

	msgr := &captureMessenger{sent: make(chan models.Message, 1)}
	// Real email pipes deliver through pushMessage, which needs a personal
	// SMTP resolver. The fake pipe messenger captures the same outgoing
	// message; TestCampaignAttachmentLinksAreAutoTrackedOnSend pins that the
	// second media pass in pushMessage leaves the tracked body untouched.
	p := &pipe{messenger: msgr, wg: &sync.WaitGroup{}, rate: ratecounter.NewRateCounter(time.Minute)}
	c := &models.Campaign{
		UUID: "campaign", Messenger: "email", ContentType: models.CampaignContentTypeHTML,
		AutoTrackLinks: true, Attachments: linkedTestMedia(),
	}
	msg := CampaignMessage{
		Campaign: c, Customer: models.Customer{UUID: "customer"}, pipe: p,
		body: []byte(`<html><body><p>Hello</p></body></html>`), altBody: []byte("Hello"),
	}
	p.wg.Add(1)

	go m.worker()
	m.campMsgQ <- msg

	select {
	case out := <-msgr.sent:
		body := string(out.Body)
		for _, want := range []string{
			`href="https://listmonk.test/link/link-1/campaign/customer"`,
			`href="https://listmonk.test/link/link-2/campaign/customer"`,
			`src="https://example.com/email-media/image-token/photo.png"`,
		} {
			if !strings.Contains(body, want) {
				t.Fatalf("delivered message missing %q: %s", want, body)
			}
		}
		if !equalStrings(store.urls, []string{
			"https://example.com/email-media/pdf-token/catalog.pdf",
			"https://example.com/email-media/pdf-token/catalog.pdf?download=1",
		}) {
			t.Fatalf("registered links = %v", store.urls)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("worker did not deliver the campaign message")
	}
}

func containsString(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}

func equalStrings(got, want []string) bool {
	if len(got) != len(want) {
		return false
	}
	for i := range got {
		if got[i] != want[i] {
			return false
		}
	}
	return true
}
