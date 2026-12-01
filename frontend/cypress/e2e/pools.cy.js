/* eslint-env mocha */
/* global cy, Cypress */

// Requires dev/pools_e2e_seed.sql and a running backend and frontend. The spec
// is opt-in so the normal fresh-database suite stays deterministic.
describe('Public pools', function poolSuite() { // eslint-disable-line prefer-arrow-callback
  const password = Cypress.env('POOL_QA_PASSWORD') || 'possible1.';
  const superPassword = Cypress.env('POOL_QA_SUPER_PASSWORD') || password;
  let poolID = Number(Cypress.env('POOL_QA_POOL_ID')) || 0;
  let guidedOrganizationID = Number(Cypress.env('POOL_QA_GUIDED_ORGANIZATION_ID')) || 0;
  let temporaryAllocationListID = 0;

  before(function requirePoolFixture() {
    const enabled = Cypress.env('POOL_E2E');
    if (!(enabled === true || String(enabled).toLowerCase() === 'true')) this.skip();

    if (!poolID) {
      cy.request('/admin/login').then((response) => {
        const nonce = /name="nonce" value="([^"]+)"/.exec(response.body)[1];
        return cy.request({
          method: 'POST',
          url: '/admin/login',
          form: true,
          body: {
            username: Cypress.env('POOL_QA_USER') || 'wsqa_pool_manager',
            password,
            nonce,
            next: '/admin',
          },
        });
      }).then(() => cy.request({
        url: '/api/customer-lists?minimal=true&status=active',
        headers: { 'X-Listmonk-Organization-ID': '1' },
      })).then((response) => {
        const lists = response.body.data.results || [];
        const pool = lists.find((list) => list.name === 'wsqa-pool-primary' && list.type === 'pool');
        expect(pool, 'public-pool fixture').to.exist;
        poolID = Number(pool.id);
      });
    }

    if (guidedOrganizationID) return;
    return loginAs(Cypress.env('POOL_QA_SUPER_USER') || 'root', undefined, superPassword)
      .then(() => cy.request('/api/organizations')).then((response) => {
      const name = Cypress.env('POOL_QA_GUIDED_ORGANIZATION_NAME') || 'wsqa-pool-guided-org';
      const organization = (response.body.data || []).find((item) => item.name === name);
      expect(organization, 'guided pool-allocation organization').to.exist;
      guidedOrganizationID = Number(organization.id);
      });
  });

  function loginAs(username, workspaceID, loginPassword = password) {
    cy.clearCookies();
    cy.clearLocalStorage();
    cy.visit('/admin/login?next=/admin');
    cy.get('input[name=username]').clear().type(username);
    cy.get('input[name=password]').clear().type(loginPassword);
    cy.get('button').click();
    const targetWorkspaceID = workspaceID || 0;
    let selectedOnServer = false;
    cy.get('body').then(($body) => {
      const selector = `.space-option[data-org="${targetWorkspaceID}"]`;
      if (!$body.find(selector).length) return null;
      selectedOnServer = true;
      return cy.get(selector).click();
    }).then(() => {
      if (!workspaceID || selectedOnServer) return null;
      // Vite serves the SPA for /admin/select-workspace. Let that first boot
      // finish before replacing its persisted selection, otherwise it can
      // race this test and restore the personal workspace.
      return cy.get('.workspace-label').should('be.visible').then(() => cy.window()).then((win) => {
        win.localStorage.setItem('listmonk.workspace.organizationId', String(workspaceID));
      }).then(() => cy.setCookie('listmonk_workspace_organization_id', String(workspaceID))).then(() => cy.reload());
    });

    // The workspace selector may preserve /admin/404 while the SPA bootstraps
    // in a dev proxy; navigate through the menu rather than asserting the
    // intermediate URL.
    cy.get('[data-cy=customers]').filter(':visible').first().click();
    cy.get('[data-cy=pool-lists]').filter(':visible').first().click();
    return cy.url().should('include', '/admin/pool-lists');
  }

  afterEach(() => {
    if (!temporaryAllocationListID) return;
    cy.request({
      method: 'DELETE',
      url: `/api/customer-lists/${temporaryAllocationListID}`,
      headers: { 'X-Listmonk-Organization-ID': String(guidedOrganizationID) },
    }).its('status').should('eq', 200);
    temporaryAllocationListID = 0;
  });

  it('lets an organization admin split the pool inside the current organization', () => {
    loginAs(Cypress.env('POOL_QA_USER') || 'wsqa_pool_manager');
    cy.contains('a', 'wsqa-pool-primary').closest('tr').find('[data-cy=btn-manage-pool]').click();
    // The target organization is fixed to the caller's own workspace for an
    // organization admin: the cross-organization selector is replaced by a
    // read-only label showing that organization.
    cy.get('[data-cy=pool-target-organization]').should('not.exist');
    cy.get('[data-cy=pool-current-organization]').should('be.visible');
    cy.get('[data-cy=pool-allocation-panel]').scrollIntoView().should('be.visible');
    // Resolving an arbitrary organization's target stays highest-admin only.
    cy.request({
      url: `/api/pools/${poolID}/management-target?organization_id=1`,
      failOnStatusCode: false,
    }).its('status').should('eq', 403);
  });

  it('guides the highest administrator from organization selection to a ready-to-use pool allocation', () => {
    loginAs(Cypress.env('POOL_QA_SUPER_USER') || 'root', undefined, superPassword);
    cy.contains('a', 'wsqa-pool-primary').closest('tr').find('[data-cy=btn-manage-pool]').click();
    cy.get('[data-cy=pool-organization-option]').should('exist');
    cy.get('[data-cy=pool-contact-allocation]').should('not.exist');
    cy.get('[data-cy=pool-organization-option][data-organization-id="1"]').click();
    cy.get('[data-cy=pool-allocation-panel]').should('be.visible');
    cy.get('.pool-manager').should('be.visible');
    cy.get('[data-cy=org-pool-allocation-summary]').contains('wsqa-org-pool-allocation');
    cy.get('[data-cy=pool-contact-allocation]').should('not.exist');
  });

  it('manages organization allocations inside the public-pool import tab', () => {
    loginAs(Cypress.env('POOL_QA_SUPER_USER') || 'root', undefined, superPassword);
    cy.visit(`/admin/customers/import?customer_list_id=${poolID}`);
    cy.get('[data-cy=import-tab-pool]').should('have.attr', 'aria-selected', 'true');
    cy.get('[data-cy=import-pool-bindings] summary').click();
    cy.get('[data-cy=import-pool-manager]').should('be.visible');
    cy.get('[data-cy=pool-organization-option][data-organization-id="1"]').click();
    cy.get('[data-cy=org-pool-allocation-summary]').contains('wsqa-org-pool-allocation');
    cy.get('[data-cy=import-tab-private]').click();
    cy.get('[data-cy=import-pool-manager]').should('not.exist');
    cy.get('[data-cy=import-tab-pool]').click();
    cy.get('.customer_list-selector .customer_list').contains('wsqa-pool-primary');
  });

  it('shows a single split workflow without merge controls', () => {
    loginAs(Cypress.env('POOL_QA_SUPER_USER') || 'root', undefined, superPassword);
    cy.contains('a', 'wsqa-pool-primary').closest('tr').find('[data-cy=btn-manage-pool]').click();
    cy.get(`[data-cy=pool-organization-option][data-organization-id="${guidedOrganizationID}"]`).click();
    cy.window().its('localStorage').invoke('getItem', 'listmonk.workspace.organizationId').should('be.null');
    cy.get('[data-cy=org-pool-allocation-create]').scrollIntoView().should('be.visible');
    cy.get('[data-cy=create-org-pool-allocation]').scrollIntoView().should('be.visible');
    cy.get('[data-cy=org-pool-allocation-merge]').should('not.exist');
    cy.get('.pool-manager').should('not.contain', '合并已有公海分配');
  });

  it('creates and binds a pool allocation from the guided workflow', () => {
    const allocationName = `wsqa-ui-allocation-${Date.now()}`;
    const superUsername = Cypress.env('POOL_QA_SUPER_USER') || 'root';
    let superMembershipCount = 0;
    loginAs(Cypress.env('POOL_QA_SUPER_USER') || 'root', undefined, superPassword);
    cy.request(`/api/organizations/${guidedOrganizationID}/members`).then((response) => {
      superMembershipCount = (response.body.data || []).filter((member) => member.username === superUsername).length;
    });
    cy.contains('a', 'wsqa-pool-primary').closest('tr').find('[data-cy=btn-manage-pool]').click();
    cy.get(`[data-cy=pool-organization-option][data-organization-id="${guidedOrganizationID}"]`).click();
    cy.intercept('POST', '/api/org-pool-allocations').as('createAllocation');
    cy.get('[data-cy=org-pool-allocation-name]').scrollIntoView().clear().type(allocationName);
    cy.get('[data-cy=create-org-pool-allocation]').click();
    cy.wait('@createAllocation').then(({ request, response }) => {
      expect(response.statusCode).to.eq(200);
      expect(request.body.organization_id).to.eq(guidedOrganizationID);
      temporaryAllocationListID = Number(response.body.data.list_id);
    });
    cy.get('.pool-manager').contains(allocationName).should('be.visible');
    cy.request(`/api/organizations/${guidedOrganizationID}/members`).then((response) => {
      const currentCount = (response.body.data || []).filter((member) => member.username === superUsername).length;
      expect(currentCount).to.eq(superMembershipCount);
    });
  });

  it('hides a pool from an organization without delivery access', () => {
    loginAs('wsqa_pool_unassigned');
    cy.contains('wsqa-pool-primary').should('not.exist');
    cy.get('[data-cy=btn-manage-pool]').should('not.exist');
    cy.request({ url: `/api/customer-lists/${poolID}`, failOnStatusCode: false })
      .its('status').should('eq', 403);
  });

  it('opens a pool list from the customer menu', () => {
    loginAs(Cypress.env('POOL_QA_SUPER_USER') || 'root', undefined, superPassword);
    cy.get('[data-cy=pool-customers]').should('be.visible');
    cy.contains('tr', 'wsqa-pool-primary').should('be.visible');
    cy.get('[data-cy=all-customer_lists]').click();
    cy.url().should('include', '/admin/customer-lists');
    cy.contains('tr', 'wsqa-pool-primary').should('not.exist');
    cy.get('[data-cy=pool-lists]').click();
    cy.url().should('include', '/admin/pool-lists');
    // The list name opens the edit form; the customer count opens its scoped
    // contact view. The public-pool menu opens the aggregate.
    cy.contains('tr', 'wsqa-pool-primary')
      .find('a[href*="/pool-lists/"][href*="/contacts"]').first().click();
    cy.url().should('include', `/admin/pool-lists/${poolID}/contacts`);
    cy.get('[data-cy=pool-customers]').should('have.class', 'is-active');
    cy.get('[data-cy=all-customers]').should('not.have.class', 'is-active');
    cy.get('[data-cy=pool-list-type]').filter(':visible').should('be.visible');
    cy.get('[data-cy=pool-contacts-table]').filter(':visible').should('contain', 'DUP-001');
    cy.get('[data-cy=pool-search]').filter(':visible').should('be.visible');
    // The legacy path redirects to the scoped contact view.
    cy.visit(`/admin/customers/pool-lists/${poolID}`);
    cy.url().should('include', `/admin/pool-lists/${poolID}/contacts`);
    cy.get('[data-cy=pool-contacts-table]').filter(':visible').should('contain', 'DUP-001');
    cy.get('[data-cy=pool-customers]').click();
    cy.url().should('match', /\/admin\/pool\/?$/);
    cy.get('[data-cy=pool-contacts-table]').filter(':visible').should('contain', 'wsqa-pool-primary');
    cy.get('.cy-pool-list').should('exist');
    cy.contains('[data-cy=pool-contacts-table] a', 'wsqa-pool-primary').click();
    cy.url().should('include', `/admin/pool-lists/${poolID}/contacts`);
    cy.get('[data-cy=pool-customers]').should('have.class', 'is-active');
    cy.get('[data-cy=all-customers]').should('not.have.class', 'is-active');
  });

  it('serves pool contacts as a paginated page with sortable columns and no company name', () => {
    loginAs(Cypress.env('POOL_QA_SUPER_USER') || 'root', undefined, superPassword);

    cy.request(`/api/customer-lists/${poolID}/pool-contacts?page=1&per_page=2&order_by=customer_code&order=asc`)
      .then((response) => {
        expect(response.status).to.eq(200);
        const page = response.body.data;
        expect(page).to.have.property('total');
        expect(page).to.have.property('page', 1);
        expect(page).to.have.property('per_page', 2);
        expect(page.results).to.have.length.at.most(2);
        expect(page.results[0]).to.not.have.property('company_name');
        expect(page.results[0]).to.have.property('name');
      });

    cy.request('/api/pools/contacts?page=1&per_page=2&status=active').then((response) => {
      expect(response.status).to.eq(200);
      expect(response.body.data.results[0]).to.have.property('pool_name');
    });

    // The aggregate route renders one row per pool membership.
    cy.get('[data-cy=pool-customers]').click();
    cy.url().should('match', /\/admin\/pool\/?$/);
    cy.get('[data-cy=pool-contacts-table]').filter(':visible').within(() => {
      // The customer code is camel-cased in the API response; a snake-case-only
      // renderer would show "-" here.
      cy.get('tbody').should('contain', 'DUP-001');
      cy.get('.cy-pool-company_name').should('not.exist');
      cy.get('.pagination').should('exist');
    });

    // Both customer views remain available from the same navigation group.
    cy.get('[data-cy=all-customers]').click();
    cy.url().should('match', /\/admin\/customers\/?$/);
  });
});
