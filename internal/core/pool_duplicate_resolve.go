package core

import (
	"database/sql"
	"fmt"
	"net/http"
	"strings"

	"github.com/jmoiron/sqlx"
	"github.com/knadh/listmonk/models"
	"github.com/labstack/echo/v4"
	"github.com/lib/pq"
)

// poolRecipientResolutionLockKey serializes this manual resolution with the
// campaign recipient snapshot writers. A new snapshot must not be inserted
// between the history check and the delete.
const poolRecipientResolutionLockKey int64 = 0x504F4F4C // "POOL"

func lockPoolRecipientResolution(tx *sqlx.Tx) error {
	_, err := tx.Exec(`SELECT pg_advisory_xact_lock($1)`, poolRecipientResolutionLockKey)
	return err
}

// poolDuplicateStatusRank makes merged e-mail suppression stick to the
// strictest state among the records being collapsed.
func poolDuplicateStatusRank(status string) int {
	switch status {
	case "blocklisted":
		return 3
	case "archived":
		return 2
	default:
		return 1
	}
}

type duplicateQueryer interface {
	Select(dest interface{}, query string, args ...interface{}) error
}

// poolContactReferenceCategories lists the history that makes a contact
// unsafe to merge or delete automatically. Re-pointing snapshots or old
// unsubscribe UUIDs is out of scope for this workflow, so such records are
// rejected instead.
func poolContactReferenceCategories(q duplicateQueryer, ids []int64) (map[int64][]string, error) {
	if len(ids) == 0 {
		return map[int64][]string{}, nil
	}
	var rows []struct {
		ContactID int64  `db:"contact_id"`
		Category  string `db:"category"`
	}
	if err := q.Select(&rows, `
		SELECT contact_id, category FROM (
			SELECT pool_contact_id AS contact_id, 'campaign' AS category
				FROM campaign_pool_recipients WHERE pool_contact_id = ANY($1)
			UNION ALL
			SELECT pool_contact_id, 'campaign'
				FROM campaign_recipients WHERE pool_contact_id = ANY($1)
			UNION ALL
			SELECT pool_contact_id, 'tracking'
				FROM campaign_views WHERE pool_contact_id = ANY($1)
			UNION ALL
			SELECT pool_contact_id, 'tracking'
				FROM link_clicks WHERE pool_contact_id = ANY($1)
			UNION ALL
			SELECT pool_contact_id, 'reply'
				FROM bounces WHERE pool_contact_id = ANY($1)
			UNION ALL
			SELECT pool_contact_id, 'reply'
				FROM reply_ai_events WHERE pool_contact_id = ANY($1)
			UNION ALL
			SELECT pool_contact_id, 'reply'
				FROM reply_bounce_events WHERE pool_contact_id = ANY($1)
			UNION ALL
			SELECT recipient_id, 'unsubscribe'
				FROM campaign_unsubscriptions WHERE recipient_type='pool' AND recipient_id = ANY($1)
			UNION ALL
			SELECT recipient_id, 'unsubscribe'
				FROM campaign_send_errors WHERE recipient_type='pool' AND recipient_id = ANY($1)
		) refs
		GROUP BY contact_id, category
		ORDER BY contact_id, category`, pq.Array(ids)); err != nil {
		return nil, err
	}
	out := make(map[int64][]string)
	for _, row := range rows {
		out[row.ContactID] = append(out[row.ContactID], row.Category)
	}
	return out, nil
}

// GetDuplicatePoolEmailGroup returns every contact sharing the address of the
// supplied contact inside the selected organization/pool scope.
func (c *Core) GetDuplicatePoolEmailGroup(contactID, poolID int64, organizations []string, filterOrganizations bool) ([]models.PoolDuplicateGroupContact, error) {
	if contactID <= 0 {
		return nil, echo.NewHTTPError(http.StatusBadRequest, "invalid contact id")
	}
	var email string
	if err := c.db.Get(&email, `SELECT email FROM pool_contacts WHERE id=$1`, contactID); err != nil {
		if err == sql.ErrNoRows {
			return nil, echo.NewHTTPError(http.StatusNotFound, "pool contact not found")
		}
		return nil, err
	}
	email = strings.TrimSpace(email)
	if email == "" {
		return nil, echo.NewHTTPError(http.StatusBadRequest, "contact has no e-mail address")
	}

	args := []any{email}
	where := ` WHERE LOWER(pc.email)=LOWER($1)`
	if poolID > 0 {
		args = append(args, poolID)
		where += fmt.Sprintf(` AND EXISTS(SELECT 1 FROM pool_members pm WHERE pm.pool_id=$%d AND pm.contact_id=pc.id)`, len(args))
	}
	if filterOrganizations {
		args = append(args, pq.Array(organizations))
		where += fmt.Sprintf(` AND BTRIM(pc.allocation_department)=ANY($%d::TEXT[])`, len(args))
	}

	var contacts []struct {
		ID                   int64  `db:"id"`
		Email                string `db:"email"`
		CustomerCode         string `db:"customer_code"`
		Name                 string `db:"name"`
		AllocationDepartment string `db:"allocation_department"`
		Status               string `db:"status"`
	}
	if err := c.db.Select(&contacts, `SELECT pc.id,pc.email,pc.customer_code,pc.name,pc.allocation_department,pc.status
		FROM pool_contacts pc`+where+` ORDER BY pc.id`, args...); err != nil {
		return nil, err
	}
	if len(contacts) == 0 {
		return nil, echo.NewHTTPError(http.StatusNotFound, "pool contact not found in this scope")
	}
	foundContact := false
	ids := make([]int64, 0, len(contacts))
	for _, contact := range contacts {
		if contact.ID == contactID {
			foundContact = true
		}
		ids = append(ids, contact.ID)
	}
	if !foundContact {
		return nil, echo.NewHTTPError(http.StatusNotFound, "pool contact not found in this scope")
	}

	pools := map[int64][]string{}
	var poolRows []struct {
		ContactID int64  `db:"contact_id"`
		Name      string `db:"name"`
	}
	if err := c.db.Select(&poolRows, `SELECT pm.contact_id, cl.name
		FROM pool_members pm JOIN customer_lists cl ON cl.id=pm.pool_id
		WHERE pm.contact_id=ANY($1) AND cl.type='pool'
		ORDER BY cl.name`, pq.Array(ids)); err != nil {
		return nil, err
	}
	for _, row := range poolRows {
		pools[row.ContactID] = append(pools[row.ContactID], row.Name)
	}

	allocations := map[int64][]string{}
	var allocationRows []struct {
		ContactID int64  `db:"contact_id"`
		Name      string `db:"name"`
	}
	if err := c.db.Select(&allocationRows, `SELECT am.contact_id, o.name
		FROM org_pool_allocation_members am
		JOIN org_pool_allocations a ON a.id=am.allocation_id
		JOIN organizations o ON o.id=a.organization_id
		WHERE am.contact_id=ANY($1) AND am.status='active'
		ORDER BY o.name`, pq.Array(ids)); err != nil {
		return nil, err
	}
	for _, row := range allocationRows {
		allocations[row.ContactID] = append(allocations[row.ContactID], row.Name)
	}

	exclusions := map[int64][]models.PoolDuplicateGroupExclusion{}
	var exclusionRows []struct {
		ContactID        int64  `db:"contact_id"`
		OrganizationName string `db:"organization_name"`
		Reason           string `db:"reason"`
		Source           string `db:"source"`
	}
	if err := c.db.Select(&exclusionRows, `SELECT e.contact_id, o.name AS organization_name, e.reason, e.source
		FROM org_pool_allocation_exclusions e
		JOIN organizations o ON o.id=e.organization_id
		WHERE e.contact_id=ANY($1) AND e.restored_at IS NULL
		ORDER BY o.name`, pq.Array(ids)); err != nil {
		return nil, err
	}
	for _, row := range exclusionRows {
		exclusions[row.ContactID] = append(exclusions[row.ContactID], models.PoolDuplicateGroupExclusion{
			OrganizationName: row.OrganizationName, Reason: row.Reason, Source: row.Source,
		})
	}

	blocked, err := poolContactReferenceCategories(c.db, ids)
	if err != nil {
		return nil, err
	}

	out := make([]models.PoolDuplicateGroupContact, 0, len(contacts))
	for _, contact := range contacts {
		out = append(out, models.PoolDuplicateGroupContact{
			ID: contact.ID, Email: contact.Email, CustomerCode: contact.CustomerCode,
			Name: contact.Name, AllocationDepartment: contact.AllocationDepartment, Status: contact.Status,
			Pools: pools[contact.ID], Allocations: allocations[contact.ID], Exclusions: exclusions[contact.ID],
			BlockedReasons: blocked[contact.ID],
		})
	}
	return out, nil
}

// PoolDuplicateResolveResult summarizes one merge or deletion.
type PoolDuplicateResolveResult struct {
	KeepID  int64  `json:"keep_id"`
	Removed int    `json:"removed"`
	Action  string `json:"action"`
	Status  string `json:"status"`
}

// ResolvePoolDuplicateContacts collapses one e-mail group. Callers must be
// personal-space master-data administrators; records with campaign, tracking,
// reply or unsubscribe history are rejected so existing snapshots and links
// remain valid.
func (c *Core) ResolvePoolDuplicateContacts(action string, keepID int64, removeIDs []int64, poolID int64, organizations []string, filterOrganizations bool) (PoolDuplicateResolveResult, error) {
	result := PoolDuplicateResolveResult{KeepID: keepID, Action: action}
	if action != "delete" && action != "merge" {
		return result, echo.NewHTTPError(http.StatusBadRequest, "invalid resolution action")
	}
	if keepID <= 0 {
		return result, echo.NewHTTPError(http.StatusBadRequest, "invalid keep contact")
	}
	remove := make([]int64, 0, len(removeIDs))
	seen := make(map[int64]struct{}, len(removeIDs))
	for _, id := range removeIDs {
		if id <= 0 || id == keepID {
			return result, echo.NewHTTPError(http.StatusBadRequest, "invalid remove contact")
		}
		if _, ok := seen[id]; ok {
			continue
		}
		seen[id] = struct{}{}
		remove = append(remove, id)
	}
	if len(remove) == 0 || len(remove) > 100 {
		return result, echo.NewHTTPError(http.StatusBadRequest, "select between 1 and 100 duplicate contacts")
	}

	tx, err := c.db.Beginx()
	if err != nil {
		return result, err
	}
	defer tx.Rollback()

	if err := lockPoolRecipientResolution(tx); err != nil {
		return result, err
	}

	ids := append([]int64{keepID}, remove...)
	var contacts []struct {
		ID                   int64  `db:"id"`
		Email                string `db:"email"`
		AllocationDepartment string `db:"allocation_department"`
		Status               string `db:"status"`
	}
	if err := tx.Select(&contacts, `SELECT id,email,allocation_department,status
		FROM pool_contacts WHERE id=ANY($1) ORDER BY id FOR UPDATE`, pq.Array(ids)); err != nil {
		return result, err
	}
	if len(contacts) != len(ids) {
		return result, echo.NewHTTPError(http.StatusNotFound, "one or more pool contacts no longer exist")
	}
	var email string
	newStatus := "active"
	for i, contact := range contacts {
		current := strings.ToLower(strings.TrimSpace(contact.Email))
		if current == "" {
			return result, echo.NewHTTPError(http.StatusBadRequest, "contacts without an e-mail address cannot be resolved")
		}
		if i == 0 {
			email = current
		} else if current != email {
			return result, echo.NewHTTPError(http.StatusBadRequest, "contacts do not share the same e-mail address")
		}
		if poolDuplicateStatusRank(contact.Status) > poolDuplicateStatusRank(newStatus) {
			newStatus = contact.Status
		}
	}
	if poolID > 0 {
		var memberCount int
		if err := tx.Get(&memberCount, `SELECT COUNT(*) FROM pool_members WHERE pool_id=$1 AND contact_id=ANY($2)`, poolID, pq.Array(ids)); err != nil {
			return result, err
		}
		if memberCount != len(ids) {
			return result, echo.NewHTTPError(http.StatusBadRequest, "contacts are outside the selected pool")
		}
	}
	if filterOrganizations {
		allowed := make(map[string]struct{}, len(organizations))
		for _, department := range organizations {
			allowed[strings.TrimSpace(department)] = struct{}{}
		}
		for _, contact := range contacts {
			if _, ok := allowed[strings.TrimSpace(contact.AllocationDepartment)]; !ok {
				return result, echo.NewHTTPError(http.StatusBadRequest, "contacts are outside the selected organizations")
			}
		}
	}

	blocked, err := poolContactReferenceCategories(tx, remove)
	if err != nil {
		return result, err
	}
	for _, categories := range blocked {
		if len(categories) > 0 {
			return result, echo.NewHTTPError(http.StatusConflict,
				"contacts with campaign, tracking, reply or unsubscribe history cannot be resolved automatically")
		}
	}

	if _, err := tx.Exec(`INSERT INTO org_pool_allocation_exclusions
		(pool_id,organization_id,contact_id,allocation_id,reason,source,removed_by_user_id,removed_at,restored_at)
		SELECT s.pool_id,s.organization_id,$2,s.allocation_id,s.reason,s.source,s.removed_by_user_id,s.removed_at,NULL
		FROM (
			SELECT DISTINCT ON (e.pool_id,e.organization_id)
				e.pool_id,e.organization_id,e.allocation_id,e.reason,e.source,e.removed_by_user_id,e.removed_at
			FROM org_pool_allocation_exclusions e
			WHERE e.contact_id=ANY($1) AND e.restored_at IS NULL
			ORDER BY e.pool_id,e.organization_id,e.removed_at DESC NULLS LAST,e.contact_id
		) s
		ON CONFLICT (pool_id,organization_id,contact_id) DO UPDATE
			SET allocation_id=EXCLUDED.allocation_id, reason=EXCLUDED.reason, source=EXCLUDED.source,
				removed_by_user_id=EXCLUDED.removed_by_user_id, removed_at=EXCLUDED.removed_at, restored_at=NULL
			WHERE org_pool_allocation_exclusions.restored_at IS NOT NULL`,
		pq.Array(remove), keepID); err != nil {
		return result, err
	}

	if action == "merge" {
		// Do not add the survivor to memberships tied to an allocation that is
		// being deleted concurrently.
		var lockedAllocationIDs []int64
		if err := tx.Select(&lockedAllocationIDs, `SELECT id FROM org_pool_allocations
			WHERE id IN (SELECT allocation_id FROM org_pool_allocation_members WHERE contact_id=ANY($1))
			ORDER BY id FOR SHARE`, pq.Array(remove)); err != nil {
			return result, err
		}
		if _, err := tx.Exec(`INSERT INTO pool_members(pool_id,contact_id)
			SELECT pm.pool_id,$2 FROM pool_members pm WHERE pm.contact_id=ANY($1)
			ON CONFLICT DO NOTHING`, pq.Array(remove), keepID); err != nil {
			return result, err
		}
		if _, err := tx.Exec(`INSERT INTO org_pool_allocation_members
			(allocation_id,contact_id,status,removed_reason,removed_at,removed_by_user_id)
			SELECT am.allocation_id,$2,am.status,am.removed_reason,am.removed_at,am.removed_by_user_id
			FROM org_pool_allocation_members am WHERE am.contact_id=ANY($1)
			ON CONFLICT (allocation_id,contact_id) DO NOTHING`, pq.Array(remove), keepID); err != nil {
			return result, err
		}
	}

	if newStatus != "" {
		if _, err := tx.Exec(`UPDATE pool_contacts SET status=$2,updated_at=NOW() WHERE id=$1`, keepID, newStatus); err != nil {
			return result, err
		}
	}
	res, err := tx.Exec(`DELETE FROM pool_contacts WHERE id=ANY($1)`, pq.Array(remove))
	if err != nil {
		return result, err
	}
	removed, err := res.RowsAffected()
	if err != nil {
		return result, err
	}
	if err := tx.Commit(); err != nil {
		return result, err
	}
	result.Removed = int(removed)
	result.Status = newStatus
	return result, nil
}

// MatchPoolContactEmailBatch checks a bounded list of addresses against the
// visible pool contacts for the import preview.
func (c *Core) MatchPoolContactEmailBatch(organizationID int, platformAdmin bool, emails []string, globalScope ...bool) ([]models.PoolEmailMatch, error) {
	addresses := make([]string, 0, len(emails))
	seen := make(map[string]struct{}, len(emails))
	for _, raw := range emails {
		address := strings.ToLower(strings.TrimSpace(raw))
		if address == "" {
			continue
		}
		if _, ok := seen[address]; ok {
			continue
		}
		seen[address] = struct{}{}
		addresses = append(addresses, address)
	}
	if len(addresses) == 0 {
		return []models.PoolEmailMatch{}, nil
	}
	fullScope := organizationID <= 0 && (platformAdmin || (len(globalScope) > 0 && globalScope[0]))
	if !fullScope && organizationID <= 0 {
		return []models.PoolEmailMatch{}, nil
	}
	args := []any{pq.Array(addresses)}
	joins := ""
	where := " WHERE LOWER(pc.email)=ANY($1)"
	if !fullScope {
		args = append(args, organizationID)
		joins = ` JOIN org_pool_allocations ps ON ps.pool_id=pm.pool_id AND ps.organization_id=$2 AND ` + poolAllocationReadPredicate("ps") + `
			JOIN org_pool_allocation_members psm ON psm.allocation_id=ps.id AND psm.contact_id=pc.id`
		where += ` AND psm.status IN ('active','removed')`
	}
	var rows []struct {
		Email       string         `db:"email"`
		Count       int            `db:"count"`
		Departments pq.StringArray `db:"departments"`
	}
	if err := c.db.Select(&rows, `SELECT LOWER(pc.email) AS email, COUNT(DISTINCT pc.id) AS count,
		COALESCE(ARRAY_AGG(DISTINCT BTRIM(pc.allocation_department) ORDER BY BTRIM(pc.allocation_department)), '{}') AS departments
		FROM pool_contacts pc
		JOIN pool_members pm ON pm.contact_id=pc.id
		JOIN customer_lists cl ON cl.id=pm.pool_id AND cl.type='pool'`+joins+where+`
		GROUP BY LOWER(pc.email)
		ORDER BY LOWER(pc.email)`, args...); err != nil {
		return nil, err
	}
	out := make([]models.PoolEmailMatch, 0, len(rows))
	for _, row := range rows {
		out = append(out, models.PoolEmailMatch{Email: row.Email, Count: row.Count, Departments: []string(row.Departments)})
	}
	return out, nil
}
