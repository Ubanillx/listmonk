package models

// Tracked link categories shown as separate groups in campaign link reports.
const (
	LinkCategoryLink        = "link"
	LinkCategoryAttachment  = "attachment"
	LinkCategoryUnsubscribe = "unsubscribe"
)

// ValidLinkCategory reports whether c names one of the report link categories.
func ValidLinkCategory(c string) bool {
	switch c {
	case LinkCategoryLink, LinkCategoryAttachment, LinkCategoryUnsubscribe:
		return true
	}
	return false
}
