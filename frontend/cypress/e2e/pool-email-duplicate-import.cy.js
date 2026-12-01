/* eslint-env mocha */
/* global cy, expect */

describe('Public pool duplicate e-mail import', () => {
  it('warns about an address stored by another organization without blocking the import', () => {
    cy.resetDB();
    cy.intercept('GET', '/api/config', (req) => req.continue((res) => { res.body.data.lang = 'en'; }));
    cy.loginAndVisit('/admin/customers/import');
    cy.request('/api/profile').then(({ body }) => {
      const managerID = body.data.id;
      cy.request('POST', '/api/organizations', { name: 'Alpha', manager_user_id: managerID });
      cy.request('POST', '/api/organizations', { name: 'Beta', manager_user_id: managerID });
    });
    let poolID;
    cy.request('POST', '/api/customer-lists', { name: 'Duplicate import pool', type: 'pool', optin: 'single' })
      .then(({ body }) => { poolID = body.data.id; });
    cy.then(() => cy.request('POST', `/api/customer-lists/${poolID}/pool-contacts`, {
      customer_code: 'OLD', name: 'Existing', email: 'shared@example.test', allocation_department: 'Alpha',
    }));
    cy.visit('/admin/customers/import');
    cy.get('[data-cy=import-tab-pool]').click();
    const fileContent = 'customer_code,name,email,allocation_department\n'
      + 'NEW,New one,shared@example.test,Beta\n';
    cy.get('input[type=file]').attachFile({
      fileContent, fileName: 'duplicate-email.csv', mimeType: 'text/csv',
    });
    cy.get('.customer_list-selector input').type('Duplicate import pool');
    cy.contains('.customer_list-selector .autocomplete a', 'Duplicate import pool').click();
    cy.get('[data-cy=import-preview-duplicates]').should('contain', '1');
    cy.get('[data-cy=import-preview-duplicate-tag]').should('have.length', 1);
    cy.intercept('POST', '/api/import/customers').as('importPool');
    cy.get('[data-cy=btn-upload-import]').click();
    cy.wait('@importPool').then(({ response }) => {
      expect(response.statusCode).to.eq(200);
      expect(response.body.data).to.include({ total: 1, created: 1, email_duplicates: 1 });
      expect(response.body.data.issues).to.deep.include({
        row: 2,
        customer_code: 'NEW',
        allocation_department: 'Beta',
        reason: 'email_duplicate',
        existing_departments: ['Alpha'],
      });
    });
    cy.get('[data-cy=pool-email-duplicate-hints]').should('contain', 'NEW').and('contain', 'Alpha');
    cy.get('[data-cy=pool-result-email-duplicates]').should('contain', '1');
    cy.get('[data-cy=pool-issue-range]').should('contain', 'of 0');
  });
});
