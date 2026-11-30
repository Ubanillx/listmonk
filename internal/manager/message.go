package manager

import (
	"bytes"
	"crypto/rand"
	"fmt"
	"regexp"
	"strings"

	"github.com/knadh/listmonk/internal/messenger/email"
	"github.com/knadh/listmonk/models"
)

var reAutoTrackHREF = regexp.MustCompile(`(?i)(href\s*=\s*)(['"])(https?://[^"'<>]+)(['"])`)

const trackingLinkMarker = "__listmonk_link_uuid__"

// CompileCampaignTemplate marks the content boundary only for campaign delivery and its preview.
func (m *Manager) CompileCampaignTemplate(c *models.Campaign) error {
	funcs := m.TemplateFuncs(c)
	if !email.IsMessengerName(c.Messenger) || c.ContentType == models.CampaignContentTypePlain || len(c.Attachments)+len(c.MediaIDs) == 0 {
		return c.CompileTemplate(funcs)
	}
	return c.CompileTemplateWithAttachmentSlot(funcs, attachmentSlotPrefix+rand.Text())
}

// NewCampaignMessage creates and returns a CampaignMessage that is made available
// to message templates while they're compiled. It represents a message from
// a campaign that's bound to a single Customer.
func (m *Manager) NewCampaignMessage(c *models.Campaign, s models.Customer) (CampaignMessage, error) {
	// Account custom fields are scoped to the campaign owner. Merge them into
	// the customer view exposed to templates, with account values taking
	// precedence if a legacy customer attribute uses the same key.
	if len(c.OwnerUserAttribs) > 0 {
		merged := make(models.JSON, len(s.Attribs)+len(c.OwnerUserAttribs))
		for key, value := range s.Attribs {
			merged[key] = value
		}
		for key, value := range c.OwnerUserAttribs {
			merged[key] = value
		}
		s.Attribs = merged
	}
	msg := CampaignMessage{
		Campaign: c,
		Customer: s,

		subject:  c.Subject,
		from:     c.FromEmail,
		to:       s.Email,
		unsubURL: fmt.Sprintf(m.cfg.UnsubURL, c.UUID, s.UUID),
	}

	if err := msg.render(); err != nil {
		return msg, err
	}
	if c.AttachmentSlot != "" {
		msg.body = placeRenderedAttachmentSlot(msg.body, c.AttachmentSlot, msg.unsubURL)
	}
	m.autoTrackMessageLinks(&msg)

	return msg, nil
}

// autoTrackMessageLinks rewrites links after all campaign and customer
// template fields have been rendered. This includes links introduced by a
// campaign template or a custom customer attribute, which are unavailable
// while the campaign body is compiled.
func (m *Manager) autoTrackMessageLinks(msg *CampaignMessage) {
	if msg == nil || msg.Campaign == nil {
		return
	}
	msg.body = m.autoTrackLinks(msg.body, msg.Campaign, msg.Customer.UUID)
}

// autoTrackLinks rewrites absolute hrefs into tracking links. Hrefs that
// already point at this campaign and recipient's tracking URL are left
// untouched, so a body can be tracked again after the send-time attachment
// section is spliced in.
func (m *Manager) autoTrackLinks(body []byte, c *models.Campaign, subUUID string) []byte {
	if c == nil || !c.AutoTrackLinks ||
		c.ContentType == models.CampaignContentTypePlain || m.cfg.DisableTracking {
		return body
	}

	src := string(body)
	matches := reAutoTrackHREF.FindAllStringSubmatchIndex(src, -1)
	if len(matches) == 0 {
		return body
	}

	trackedSubUUID := m.trackingCustomerUUID(subUUID)
	var (
		out  strings.Builder
		last int
	)
	out.Grow(len(src))
	for _, match := range matches {
		start, end := match[0], match[1]
		urlStart, urlEnd := match[6], match[7]
		url := src[urlStart:urlEnd]

		out.WriteString(src[last:start])
		if m.isCampaignTrackingURL(url, c.UUID, trackedSubUUID) {
			out.WriteString(src[start:end])
		} else {
			out.WriteString(src[start:urlStart])
			out.WriteString(m.trackLink(url, c.UUID, trackedSubUUID))
			out.WriteString(src[urlEnd:end])
		}
		last = end
	}
	out.WriteString(src[last:])
	return []byte(out.String())
}

func (m *Manager) trackingCustomerUUID(subUUID string) string {
	if !m.cfg.IndividualTracking {
		return dummyUUID
	}
	return subUUID
}

// isCampaignTrackingURL avoids registering an URL for a second redirect when
// the body already contains a link produced by the explicit @TrackLink syntax.
func (m *Manager) isCampaignTrackingURL(url, campUUID, subUUID string) bool {
	tracked := fmt.Sprintf(m.cfg.LinkTrackURL, trackingLinkMarker, campUUID, subUUID)
	prefix, suffix, found := strings.Cut(tracked, trackingLinkMarker)
	if !found || !strings.HasPrefix(url, prefix) || !strings.HasSuffix(url, suffix) {
		return false
	}

	linkUUID := strings.TrimSuffix(strings.TrimPrefix(url, prefix), suffix)
	return linkUUID != ""
}

// render takes a Message, executes its pre-compiled Campaign.Tpl
// and applies the resultant bytes to Message.body to be used in messages.
func (m *CampaignMessage) render() error {
	// Render a copy so envelopes, tracking and stored customer data retain the original name.
	data := *m
	rule := m.Campaign.TemplateNameFallback
	if m.Campaign.ContentType == models.CampaignContentTypeVisual {
		rule = m.Campaign.NameFallback
	}
	data.Customer.Name = rule.Resolve(data.Customer.Name)
	out := bytes.Buffer{}

	// Render the subject if it's a template.
	if m.Campaign.SubjectTpl != nil {
		if err := m.Campaign.SubjectTpl.ExecuteTemplate(&out, models.ContentTpl, &data); err != nil {
			return err
		}
		m.subject = out.String()
		out.Reset()
	}

	// Compile the main template.
	if err := m.Campaign.Tpl.ExecuteTemplate(&out, models.BaseTpl, &data); err != nil {
		return err
	}
	m.body = out.Bytes()

	// Is there an alt body?
	if m.Campaign.ContentType != models.CampaignContentTypePlain && m.Campaign.AltBody.Valid {
		if m.Campaign.AltBodyTpl != nil {
			b := bytes.Buffer{}
			if err := m.Campaign.AltBodyTpl.ExecuteTemplate(&b, models.ContentTpl, &data); err != nil {
				return err
			}
			m.altBody = b.Bytes()
		} else {
			m.altBody = []byte(m.Campaign.AltBody.String)
		}
	}

	return nil
}

// Subject returns a copy of the message subject
func (m *CampaignMessage) Subject() string {
	return m.subject
}

// Body returns a copy of the message body.
func (m *CampaignMessage) Body() []byte {
	if m.Campaign == nil || m.Campaign.AttachmentSlot == "" {
		return bytes.Clone(m.body)
	}
	return bytes.ReplaceAll(m.body, []byte(attachmentSlotComment(m.Campaign.AttachmentSlot)), nil)
}

func (m *CampaignMessage) linkAttachments(rootURL string, preview bool) ([]byte, []byte, []models.Attachment, error) {
	c := m.Campaign
	return linkMediaAttachments(m.body, m.altBody, c.Attachments, rootURL, c.ContentType == models.CampaignContentTypePlain,
		!preview, preview, c.AttachmentLang, attachmentSlotComment(c.AttachmentSlot))
}

// linkCampaignBody links media attachments and then click-tracks the resulting
// body. The attachment section is spliced in only here, at send time, so its
// links miss the per-recipient tracking pass in NewCampaignMessage. Test sends
// have no delivery pipe and their recipients may not be in the campaign
// snapshot, where tracked clicks would be rejected; they keep direct links.
func (m *Manager) linkCampaignBody(msg *CampaignMessage) ([]byte, []byte, []models.Attachment, error) {
	body, altBody, attachments, err := msg.linkAttachments(m.cfg.RootURL, false)
	if err != nil || msg.pipe == nil {
		return body, altBody, attachments, err
	}
	return m.autoTrackLinks(body, msg.Campaign, msg.Customer.UUID), altBody, attachments, nil
}

// PreviewBodyWithAttachments renders library links without minting delivery URLs.
func (m *CampaignMessage) PreviewBodyWithAttachments(rootURL string) ([]byte, error) {
	body, _, _, err := m.linkAttachments(rootURL, true)
	return body, err
}

// AltBody returns a copy of the message's alt body.
func (m *CampaignMessage) AltBody() []byte {
	out := make([]byte, len(m.altBody))
	copy(out, m.altBody)
	return out
}
