/* eslint-env mocha */
/* global cy, expect */

describe('Public pool duplicate checks', () => {
  let poolID;

  before(() => {
    cy.resetDB();
    cy.loginAndVisit('/admin/customers');
    cy.request('/api/profile').then(({ body }) => {
      const managerID = body.data.id;
      cy.request('POST', '/api/organizations', { name: 'Alpha', manager_user_id: managerID });
      cy.request('POST', '/api/organizations', { name: 'Beta', manager_user_id: managerID });
    });
    cy.request('POST', '/api/customer-lists', {
      name: 'Duplicate QA pool', type: 'pool', optin: 'single',
    }).then(({ body }) => {
      poolID = body.data.id;
      return cy.request('POST', `/api/customer-lists/${poolID}/pool-contacts`, {
        customer_code: 'DUP-A', name: 'Alpha copy', email: 'dup@example.test', allocation_department: 'Alpha',
      }).then(() => cy.request('POST', `/api/customer-lists/${poolID}/pool-contacts`, {
        customer_code: 'DUP-B', name: 'Beta copy', email: 'DUP@example.test', allocation_department: 'Beta',
      })).then(() => cy.request('POST', `/api/customer-lists/${poolID}/pool-contacts`, {
        customer_code: 'SOLO', name: 'Solo', email: 'solo@example.test', allocation_department: 'Alpha',
      }));
    });
  });

  beforeEach(() => {
    cy.intercept('GET', '/api/config', (req) => req.continue((res) => { res.body.data.lang = 'zh-CN'; }));
  });

  it('shows duplicate e-mails, compares selected organizations and opens a group', () => {
    cy.visit('/admin/pool');
    cy.get('[data-cy=pool-duplicate-tag]').should('have.length', 2);
    cy.get('[data-cy=pool-checks-summary]').should('contain', '重复邮箱 1 组 · 2 条记录');
    cy.get('[data-cy=pool-checks-toggle]').click();
    cy.get('[data-cy=pool-checks-organizations]').should('contain', 'Alpha').and('contain', 'Beta');
    cy.contains('[data-cy=pool-checks] tbody tr', /dup@example\.test/i)
      .should('contain', 'Alpha、Beta');

    cy.contains('[data-cy=pool-checks-organization]', 'Beta').click();
    cy.get('[data-cy=pool-checks-summary]').should('contain', '重复邮箱 0 组 · 0 条记录');
    cy.get('[data-cy=pool-checks-empty]').should('be.visible');

    cy.contains('[data-cy=pool-checks-organization]', 'Beta').click();
    cy.get('[data-cy=pool-checks-summary]').should('contain', '重复邮箱 1 组 · 2 条记录');
    cy.get('[data-cy=pool-checks-inspect]').click();
    cy.location('search').should('contain', 'search=dup%40example.test').and('contain', 'pool_check_open=1');
    cy.get('[data-cy=pool-checks-body]').should('be.visible');
    cy.get('[data-cy=pool-contacts-table] tbody tr').should('have.length', 2);
  });

  it('warns in the create form without blocking the save action', () => {
    cy.visit('/admin/pool');
    cy.get('[data-cy=btn-new-pool-contact]').click();
    cy.get('[data-cy=pool-form-email]').type('dup@example.test');
    cy.get('[data-cy=pool-email-match-hint]')
      .should('contain', 'Alpha')
      .and('contain', 'Beta')
      .and('contain', '2 条记录')
      .and('contain', '仍可保存');
    cy.get('[data-cy=btn-save-pool-contact]').should('not.have.attr', 'disabled');
  });

  it('does not report zero when no organization is selected', () => {
    cy.visit('/admin/pool');
    cy.get('[data-cy=pool-checks-toggle]').click();
    cy.get('[data-cy=pool-checks-clear]').click();
    cy.get('[data-cy=pool-checks-summary]').should('contain', '未选择组织').and('not.contain', '0 组');
    cy.get('[data-cy=pool-checks-none-selected]').should('be.visible');
  });

  it('checks duplicates on a single first-level pool without losing the panel', () => {
    cy.visit(`/admin/pool-lists/${poolID}/contacts`);
    cy.get('[data-cy=pool-checks-summary]').should('contain', '重复邮箱 1 组 · 2 条记录');
    cy.get('[data-cy=pool-checks-toggle]').click();
    cy.get('[data-cy=pool-checks-inspect]').click();
    cy.get('[data-cy=pool-checks-body]').should('be.visible');
    cy.get('[data-cy=pool-contacts-table] tbody tr').should('have.length', 2);
  });

  it('keeps the check panel usable at 390 and from the keyboard', () => {
    cy.viewport(390, 844);
    cy.visit('/admin/pool');
    cy.get('[data-cy=pool-checks-toggle]').focus().type('{enter}');
    cy.get('[data-cy=pool-checks-body]').should('be.visible');
    cy.get('[data-cy=pool-checks-organizations] input[type=checkbox]').first().focus().should('have.focus');
    cy.get('[data-cy=pool-checks-inspect]').first().focus().type('{enter}');
    cy.get('[data-cy=pool-checks-body]').should('be.visible');
    cy.document().then((doc) => {
      expect(doc.documentElement.scrollWidth).to.be.at.most(391);
    });
  });

  it('resolves a duplicate group from the check panel', () => {
    cy.visit('/admin/pool');
    cy.get('[data-cy=pool-checks-toggle]').click();
    cy.get('[data-cy=pool-checks-resolve]').first().click();
    cy.get('[data-cy=pool-resolve-delete]').click();
    cy.get('[data-cy=pool-resolve-confirm]').click();
    cy.get('[data-cy=pool-checks-summary]').should('contain', '重复邮箱 0 组');
    cy.get('[data-cy=pool-contacts-table] tbody tr').should('have.length', 2);
  });
});
