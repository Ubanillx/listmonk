import { ToastProgrammatic as Toast } from 'buefy';
import axios from 'axios';
import qs from 'qs';
import store from '../store';
import { models } from '../constants';
import Utils from '../utils';

const http = axios.create({
  baseURL: import.meta.env.VUE_APP_ROOT_URL || '/',
  // Keep browser sessions when the API base URL is overridden for local
  // development or a reverse-proxy setup.
  withCredentials: true,
  responseType: 'json',

  // Override the default serializer to switch params from becoming []id=a&[]id=b ...
  // in GET and DELETE requests to id=a&id=b.
  paramsSerializer: (params) => qs.stringify(params, { arrayFormat: 'repeat' }),
});

const utils = new Utils();
const workspaceHeader = 'X-Listmonk-Organization-ID';

// Intercept requests to set the 'loading' state of a model.
http.interceptors.request.use((config) => {
  const requestConfig = { ...config };

  // All authenticated resource requests are scoped by the active workspace.
  // Public endpoints deliberately do not receive the header.
  if (requestConfig.url && requestConfig.url.startsWith('/api/')) {
    const hasExplicitWorkspace = Object.prototype.hasOwnProperty.call(requestConfig, 'workspaceOrganizationId');
    const organizationId = hasExplicitWorkspace
      ? Number(requestConfig.workspaceOrganizationId)
      : Number(store.state.workspace && store.state.workspace.organizationId) || 0;
    if ((hasExplicitWorkspace && Number.isInteger(organizationId) && organizationId >= 0) || organizationId > 0) {
      requestConfig.headers = {
        ...requestConfig.headers,
        [workspaceHeader]: String(organizationId),
      };
    }
  }
  if ('loading' in requestConfig) {
    store.commit('setLoading', { model: requestConfig.loading, status: true });
  }
  return requestConfig;
}, (error) => Promise.reject(error));

// Intercept responses to set them to store.
http.interceptors.response.use((resp) => {
  // Clear the loading state for a model.
  if ('loading' in resp.config) {
    store.commit('setLoading', { model: resp.config.loading, status: false });
  }

  // Binary downloads (for example Excel exports) must bypass the normal
  // { data: ... } API envelope and camel-case conversion.
  if (resp.config.responseType === 'blob' || resp.config.rawResponse) {
    if (resp.config.includeHeaders) return { body: resp.data, contentType: resp.headers['content-type'] };
    return resp.data;
  }

  let data = {};
  const responseData = resp.data && resp.data.data;
  if (responseData !== null && typeof responseData === 'object') {
    if (responseData.constructor === Object) {
      data = { ...responseData };
    } else {
      data = [...responseData];
    }

    // Transform keys to camelCase.
    switch (typeof resp.config.camelCase) {
      case 'function':
        data = utils.camelKeys(data, resp.config.camelCase);
        break;
      case 'boolean':
        if (resp.config.camelCase) {
          data = utils.camelKeys(data);
        }
        break;
      default:
        data = utils.camelKeys(data);
        break;
    }
  } else {
    data = responseData;
  }

  // Store the API response for a model.
  if ('store' in resp.config) {
    store.commit('setModelResponse', { model: resp.config.store, data });
  }

  return data;
}, (err) => {
  // Clear the loading state for a model.
  if ('loading' in err.config) {
    store.commit('setLoading', { model: err.config.loading, status: false });
  }

  const status = err.response && err.response.status;
  const responseMessage = err.response && err.response.data && err.response.data.message;
  const invalidSession = (status === 401 || status === 403)
    && typeof responseMessage === 'string'
    && responseMessage.toLowerCase().includes('invalid session');

  // A stale cookie is an authentication transition, not an application
  // error. Route back to the server-rendered login page so the user can
  // establish a fresh session instead of being left on a blank SPA shell.
  if (invalidSession && typeof window !== 'undefined' && !window.location.pathname.endsWith('/login')) {
    const next = `${window.location.pathname}${window.location.search}${window.location.hash}`;
    window.location.assign(`/admin/login?next=${encodeURIComponent(next)}`);
  }

  if (invalidSession) {
    return Promise.reject(err);
  }

  let msg = '';
  if (err.response && err.response.data && err.response.data.message) {
    msg = err.response.data.message;
  } else {
    msg = err.toString();
  }

  if (!err.config.disableToast) {
    Toast.open({
      message: msg,
      type: 'is-danger',
      queue: false,
      position: 'is-top',
      pauseOnHover: true,
    });
  }

  return Promise.reject(err);
});

// API calls accept the following config keys.
// loading: modelName (set's the loading status in the global store: eg: store.loading.customer_lists = true)
// store: modelName (set's the API response in the global store. eg: store.customer_lists: { ... } )

// Health check endpoint that does not throw a toast.
export const getHealth = () => http.get(
  '/api/health',
  { disableToast: true },
);

export const reloadApp = () => http.post('/api/admin/reload');

// Platform delivery provider reports retain the provider's documented keys.
const providerOptions = { camelCase: false, disableToast: true };
export const getDeliveryProviderConfig = () => http.get('/api/delivery-provider/config', providerOptions);
export const saveDeliveryProviderConfig = (data) => http.put('/api/delivery-provider/config', data, providerOptions);
export const testDeliveryProvider = () => http.post('/api/delivery-provider/test', {}, providerOptions);
export const getDeliveryProviderAccount = () => http.get('/api/delivery-provider/account', providerOptions);
export const queryDeliveryProvider = (kind, params) => http.get(`/api/delivery-provider/${kind}`, { ...providerOptions, params });
export const exportDeliveryProviderFailures = (params) => http.get('/api/delivery-provider/failures/export', {
  ...providerOptions, params, responseType: 'blob',
});
// Moves one failed address into (or out of) the private and pool blocklists it
// resolves to. The server re-resolves the address and re-checks permissions.
export const blocklistDeliveryProviderFailure = (data) => http.put('/api/delivery-provider/failures/blocklist', data, providerOptions);
export const getProviderAutomation = () => http.get('/api/delivery-provider/automation', providerOptions);
export const saveProviderAutomation = (scope, data) => http.put(`/api/delivery-provider/automation/${scope}`, data, providerOptions);
export const previewProviderAutomation = (scope, data) => http.post(`/api/delivery-provider/automation/${scope}/preview`, data, providerOptions);
export const runProviderAutomation = (scope, data) => http.post(`/api/delivery-provider/automation/${scope}/run`, data, providerOptions);
export const getProviderAutomationItems = (scope, id, page) => http.get(`/api/delivery-provider/automation/${scope}/runs/${id}`, { ...providerOptions, params: { page } });

// Dashboard
export const getDashboardCounts = () => http.get(
  '/api/dashboard/counts',
  { loading: models.dashboard },
);

export const getDashboardCharts = () => http.get(
  '/api/dashboard/charts',
  { loading: models.dashboard },
);

// CustomerLists.
export const getLists = (params) => http.get(
  '/api/customer-lists',
  {
    params: (!params ? { per_page: 'all' } : params),
    loading: models.customer_lists,
    store: models.customer_lists,
  },
);

export const queryLists = (params) => http.get(
  '/api/customer-lists',
  {
    params: (!params ? { per_page: 'all' } : params),
    loading: models.listsFull,
  },
);

// Resource migration needs to show the caller's personal resources while an
// organization workspace is active. An explicit zero header takes precedence
// over the browser's workspace cookie without changing the UI selection.
export const getPersonalLists = () => http.get(
  '/api/customer-lists',
  {
    params: { per_page: 'all', status: 'active' },
    workspaceOrganizationId: 0,
  },
);

export const getPersonalTemplates = () => http.get(
  '/api/templates',
  { workspaceOrganizationId: 0 },
);

export const getPersonalCampaigns = () => http.get(
  '/api/campaigns',
  {
    params: { per_page: 'all' },
    workspaceOrganizationId: 0,
  },
);

export const getPersonalMedia = () => http.get(
  '/api/media',
  {
    params: { per_page: 'all' },
    workspaceOrganizationId: 0,
  },
);

export const getList = async (id) => http.get(
  `/api/customer-lists/${id}`,
  { loading: models.customer_list },
);

export const createList = (data) => http.post(
  '/api/customer-lists',
  data,
  { loading: models.customer_lists },
);

export const updateList = (data) => http.put(
  `/api/customer-lists/${data.id}`,
  data,
  { loading: models.customer_lists },
);

export const deleteList = (id, params = {}) => http.delete(
  `/api/customer-lists/${id}`,
  { params, loading: models.customer_lists },
);

export const deleteLists = (params) => http.delete(
  '/api/customer-lists',
  { params, loading: models.customer_lists },
);

// Public pool contacts and organization allocations. The server always applies
// masking for non-highest administrators; reply mailbox fields are internal
// addresses and are intentionally not transformed here.
export const getPoolContacts = (id, params) => http.get(`/api/customer-lists/${id}/pool-contacts`, { params });
export const getAllPoolContacts = (params) => http.get('/api/pools/contacts', { params });
export const getAllPoolContactFilters = () => http.get('/api/pools/contacts/filters');
export const getPoolDuplicateEmails = (params) => http.get('/api/pools/checks/duplicate-emails', { params, disableToast: true });
export const getPoolDuplicateGroup = (params) => http.get('/api/pools/checks/duplicate-emails/group', { params, disableToast: true });
export const resolvePoolDuplicates = (data) => http.post('/api/pools/checks/duplicate-emails/resolve', data, { disableToast: true });
export const getPoolPreviewEmailMatches = (data) => http.post('/api/pools/checks/email-matches', data, { disableToast: true });
export const getPoolContactEmailMatches = (params) => http.get('/api/pools/contact-email-matches', { params, disableToast: true });
export const getOrgPoolAllocations = (id) => http.get(`/api/customer-lists/${id}/org-pool-allocations`);
export const getPoolManagementTarget = (id, organizationID) => http.get(`/api/pools/${id}/management-target`, {
  params: { organization_id: organizationID },
});
export const getPoolOrganizations = (params = {}) => http.get('/api/pools/organizations', { params });
export const getAllocationManagement = (id) => http.get(`/api/pools/allocations/${id}/manage`);
export const changeAllocationManagement = (id, data) => http.put(`/api/pools/allocations/${id}/manage`, data);
export const getAllocationImpact = (id) => http.get(`/api/pools/allocations/${id}/impact`);
export const getAllocationMembers = (id, params) => http.get(`/api/pools/allocations/${id}/manage-members`, { params });
export const changeAllocationMembers = (id, data) => http.post(`/api/pools/allocations/${id}/manage-members`, data);
export const getAllocationEvents = (id, params) => http.get(`/api/pools/allocations/${id}/events`, { params });
export const getPoolImportConflicts = (id) => http.get(`/api/pools/${id}/import-conflicts`);
export const createPoolContact = (id, data, config) => http.post(`/api/customer-lists/${id}/pool-contacts`, data, config);
export const updatePoolContact = (listID, contactID, data, config) => http.put(`/api/customer-lists/${listID}/pool-contacts/${contactID}`, data, config);
export const createOrgPoolAllocation = (data) => http.post('/api/org-pool-allocations', data);
export const assignPoolContact = (data) => http.post('/api/org-pool-allocations/members', data);
export const importOrgPoolAllocationMembers = (allocationID, file) => {
  const form = new FormData();
  form.append('file', file);
  // Let the browser/axios set the multipart boundary automatically.
  return http.post(`/api/org-pool-allocations/${allocationID}/import-members`, form);
};
export const removePoolContact = (data) => http.delete('/api/org-pool-allocations/members', { data });
export const attachCampaignPool = (id, data) => http.post(`/api/campaigns/${id}/pools`, data);
// Readiness of a platform-level public-pool campaign: per-organization
// mailbox/SMTP readiness without exposing any SMTP credentials.
export const getCampaignPoolSendStatus = (id) => http.get(`/api/campaigns/${id}/pool-send-status`);
export const grantPoolOrganization = (data) => http.post('/api/pools/permissions', data);
export const revokePoolOrganization = (data) => http.delete('/api/pools/permissions', { data });
export const restorePoolContact = (data) => http.put('/api/pools/allocations/members', data);
export const importPoolList = (data) => http.post('/api/pools/import', data);
// The route accepts a first-level pool list or one of its allocation lists and
// resolves the first-level pool server-side.
export const clearPoolContactEmail = (listID, contactID) => http.delete(`/api/customer-lists/${listID}/pool-contacts/${contactID}/email`);
export const deletePoolContact = (listID, contactID) => http.delete(`/api/customer-lists/${listID}/pool-contacts/${contactID}`);
// Contact-level blocklist shared by every organization allocation of the
// selected first-level pool contacts.
export const setPoolContactsBlocklist = (data) => http.put('/api/pools/contacts/blocklist', data);

// Organizations and workspaces.
export const getCurrentWorkspace = (config = {}) => http.get('/api/workspace', config);

export const getMyOrganizations = (config = {}) => http.get('/api/organizations/me', config);

export const createOrganizationRequest = (data) => http.post('/api/organizations/requests', data);

export const getMyOrganizationRequests = () => http.get('/api/organizations/requests/mine');

export const withdrawOrganizationRequest = (id) => http.delete(`/api/organizations/requests/${id}`);

export const joinOrganization = (data) => http.post('/api/organizations/join', data);

// Management screens select an organization independently of the active
// workspace. Keep calls without an ID backward-compatible with the current
// workspace used elsewhere in the app.
const organizationWorkspaceConfig = (organizationID) => {
  const id = Number(organizationID);
  return Number.isInteger(id) && id >= 0 ? { workspaceOrganizationId: id } : {};
};

const organizationSMTPConfig = (id, poolId) => ({
  ...organizationWorkspaceConfig(id),
  ...(poolId ? { params: { pool_id: poolId } } : {}),
});
export const getOrganizationSMTP = (id, poolId) => http.get('/api/organizations/smtp', organizationSMTPConfig(id, poolId));
export const updateOrganizationSMTP = (data, id, poolId) => http.put('/api/organizations/smtp', data, organizationSMTPConfig(id, poolId));
export const deleteOrganizationSMTP = (smtpID, id, poolId) => http.delete(`/api/organizations/smtp/${smtpID}`, organizationSMTPConfig(id, poolId));
export const testOrganizationSMTP = (data, id, poolId) => http.post('/api/organizations/smtp/test', data, {
  ...organizationSMTPConfig(id, poolId), disableToast: true,
});
export const getOrganizationSMTPPools = (id) => http.get('/api/organizations/smtp-pools', organizationWorkspaceConfig(id));
export const createOrganizationSMTPPool = (data, id) => http.post('/api/organizations/smtp-pools', data, organizationWorkspaceConfig(id));
export const updateOrganizationSMTPPool = (poolId, data, id) => http.put(`/api/organizations/smtp-pools/${poolId}`, data, organizationWorkspaceConfig(id));
export const deleteOrganizationSMTPPool = (poolId, id) => http.delete(`/api/organizations/smtp-pools/${poolId}`, organizationWorkspaceConfig(id));
export const getCampaignSMTPOverview = (source, id, params = {}) => http.get(
  id ? `/api/campaigns/${id}/smtp-overview` : '/api/campaigns/smtp-overview',
  { params: { source, ...params } },
);
export const getCampaignSMTPPools = (id, params = {}) => http.get(
  id ? `/api/campaigns/${id}/smtp-pools` : '/api/campaigns/smtp-pools',
  { params },
);

export const leaveOrganization = (organizationID) => http.post(
  '/api/organizations/leave',
  {},
  organizationWorkspaceConfig(organizationID),
);

export const getOrganizationMembers = (organizationID) => http.get(
  '/api/organizations/members',
  organizationWorkspaceConfig(organizationID),
);

export const addOrganizationMember = (data, organizationID) => http.post(
  '/api/organizations/members',
  data,
  organizationWorkspaceConfig(organizationID),
);

export const updateOrganizationMember = (userID, data, organizationID) => http.put(
  `/api/organizations/members/${userID}`,
  data,
  organizationWorkspaceConfig(organizationID),
);

export const removeOrganizationMember = (userID, organizationID) => http.delete(
  `/api/organizations/members/${userID}`,
  organizationWorkspaceConfig(organizationID),
);

export const getOrganizationInvites = (organizationID) => http.get(
  '/api/organizations/invites',
  organizationWorkspaceConfig(organizationID),
);

export const createOrganizationInvite = (data, organizationID) => http.post(
  '/api/organizations/invites',
  data,
  organizationWorkspaceConfig(organizationID),
);

export const revokeOrganizationInvite = (id, organizationID) => http.delete(
  `/api/organizations/invites/${id}`,
  organizationWorkspaceConfig(organizationID),
);

export const getReplyForwardRules = (organizationID) => http.get(
  '/api/organizations/reply-forwarding',
  organizationWorkspaceConfig(organizationID),
);

export const updateReplyForwardRule = (id, data, organizationID) => http.put(
  `/api/organizations/reply-forwarding/${id}`,
  data,
  organizationWorkspaceConfig(organizationID),
);

export const deleteReplyForwardRule = (id, organizationID) => http.delete(
  `/api/organizations/reply-forwarding/${id}`,
  organizationWorkspaceConfig(organizationID),
);

export const updateOrganizationReplyMailbox = (id, mailboxID) => http.put(
  `/api/organizations/${id}/reply-mailbox`,
  { reply_mailbox_id: mailboxID || null },
  organizationWorkspaceConfig(id),
);

export const transferPendingOrganizationResources = (data, organizationID) => http.post(
  '/api/organizations/resources/transfer',
  data,
  organizationWorkspaceConfig(organizationID),
);

export const previewPendingOrganizationResources = (organizationID, page = 1) => http.get(
  '/api/organizations/resources/pending',
  { ...organizationWorkspaceConfig(organizationID), params: { page } },
);

export const getOrganizationMembersByID = (id) => http.get(`/api/organizations/${id}/members`);

export const transferArchivedOrganizationResources = (id, data) => http.post(`/api/organizations/${id}/resources/transfer`, data);

export const transferOrganizationTemplate = (id, data) => http.post(`/api/organizations/templates/${id}/transfer`, data);

export const unpublishOrganizationTemplate = (id) => http.post(`/api/organizations/templates/${id}/unpublish`);

export const migratePersonalLists = (data) => http.post('/api/organizations/resources/customer-lists/migrate', data);

export const migratePersonalResources = (data) => http.post('/api/organizations/resources/migrate', data);

export const getOrganizationRequests = () => http.get('/api/organizations/requests');

export const reviewOrganizationRequest = (id, data) => http.put(`/api/organizations/requests/${id}`, data);

export const getOrganizations = (includeArchived = false, config = {}) => http.get('/api/organizations', {
  ...config,
  params: { include_archived: includeArchived },
});

let organizationDirectoryRequest = null;

// One shared refresh prevents page-specific membership responses from
// overwriting the administrator's accessible workspaces. Concurrent callers
// share the same request, and both lists are published together on success.
export function refreshOrganizationDirectory(profile = store.state.profile) {
  if (organizationDirectoryRequest) return organizationDirectoryRequest;

  const isPlatformAdmin = Number(profile && profile.userRole && profile.userRole.id) === 1;
  store.commit('setOrganizationDirectoryLoading', true);
  organizationDirectoryRequest = Promise.all([
    getMyOrganizations({ disableToast: true }),
    isPlatformAdmin ? getOrganizations(false, { disableToast: true }) : Promise.resolve(null),
  ]).then(([memberRows, workspaceRows]) => {
    const memberships = memberRows || [];
    const organizations = isPlatformAdmin ? (workspaceRows || []) : memberships;
    if (!Array.isArray(memberships) || !Array.isArray(organizations)) {
      throw new Error('Invalid organization directory response');
    }
    const directory = { organizations, memberships };
    store.commit('setOrganizationDirectory', directory);
    return directory;
  }).catch((err) => {
    store.commit('setOrganizationDirectoryError');
    throw err;
  }).finally(() => {
    organizationDirectoryRequest = null;
    store.commit('setOrganizationDirectoryLoading', false);
  });
  return organizationDirectoryRequest;
}

export const createOrganization = (data) => http.post('/api/organizations', data);

export const addOrganizationMembersBulk = (id, data) => http.post(`/api/organizations/${id}/members/bulk`, data);

export const archiveOrganization = (id) => http.post(`/api/organizations/${id}/archive`);

export const purgeArchivedOrganization = (id) => http.delete(`/api/organizations/${id}`);

// Customers.
export const getCustomers = async (params) => http.get(
  '/api/customers',
  {
    params,
    loading: models.customers,
    store: models.customers,
    camelCase: (keyPath) => !keyPath.startsWith('.results.*.attribs'),
  },
);

export const getCustomer = async (id) => http.get(
  `/api/customers/${id}`,
  { loading: models.customers },
);

export const getCustomerActivity = async (id) => http.get(
  `/api/customers/${id}/activity`,
  { loading: models.customers },
);

export const getCustomerBounces = async (id) => http.get(
  `/api/customers/${id}/bounces`,
  { loading: models.bounces },
);

export const deleteCustomerBounces = async (id) => http.delete(
  `/api/customers/${id}/bounces`,
  { loading: models.bounces },
);

export const deleteBounce = async (id) => http.delete(
  `/api/bounces/${id}`,
  { loading: models.bounces },
);

export const deleteBounces = async (params) => http.delete(
  '/api/bounces',
  { params, loading: models.bounces },
);

export const blocklistBouncedCustomers = async () => http.put(
  '/api/bounces/blocklist',
  { loading: models.bounces },
);

export const createCustomer = (data) => http.post(
  '/api/customers',
  data,
  { loading: models.customers },
);

export const updateCustomer = (data) => http.put(
  `/api/customers/${data.id}`,
  data,
  { loading: models.customers },
);

// Customer custom field definitions.
export const getCustomFields = async () => http.get('/api/custom-fields', { loading: models.customFields });
export const createCustomField = async (data) => http.post('/api/custom-fields', data, { loading: models.customFields });
export const updateCustomField = async (key, data) => http.put(`/api/custom-fields/${encodeURIComponent(key)}`, data, { loading: models.customFields });
export const deleteCustomField = async (key) => http.delete(`/api/custom-fields/${encodeURIComponent(key)}`, { loading: models.customFields });

export const sendCustomerOptin = (id) => http.post(
  `/api/customers/${id}/optin`,
  {},
  { loading: models.customers },
);

export const deleteCustomer = (id) => http.delete(
  `/api/customers/${id}`,
  { loading: models.customers },
);

export const addCustomersToLists = (data) => http.put(
  '/api/customers/customer-lists',
  data,
  { loading: models.customers },
);

export const addCustomersToListsByFilter = (data) => http.put(
  '/api/customers/bulk/customer-lists',
  data,

  { loading: models.customers },
);

export const blocklistCustomers = (data) => http.put(
  '/api/customers/blocklist',
  data,
  { loading: models.customers },
);

export const blocklistCustomersByFilter = (data) => http.put(
  '/api/customers/bulk/blocklist',
  data,
  { loading: models.customers },
);

export const deleteCustomers = (params) => http.delete(
  '/api/customers',
  { params, loading: models.customers },
);

export const deleteCustomersByFilter = (data) => http.post(
  '/api/customers/bulk/delete',
  data,
  { loading: models.customers },
);

// Customer import.
export const importCustomers = (data) => http.post('/api/import/customers', data);

export const getImportStatus = () => http.get('/api/import/customers');

export const getImportLogs = async () => http.get(
  '/api/import/customers/logs',
  { camelCase: false },
);

export const stopImport = () => http.delete('/api/import/customers');

// Bounces.
export const getBounces = async (params) => http.get(
  '/api/bounces',
  { params, loading: models.bounces },
);

// Campaigns.
export const getCampaigns = async (params) => http.get('/api/campaigns', {
  params,
  loading: models.campaigns,
  store: models.campaigns,
  camelCase: (keyPath) => !keyPath.startsWith('.results.*.headers'),
});

export const getCampaign = async (id) => http.get(`/api/campaigns/${id}`, {
  loading: models.campaigns,
  camelCase: (keyPath) => !keyPath.startsWith('.headers'),
});

export const getCampaignStats = async () => http.get('/api/campaigns/running/stats', {});

export const getCampaignSendErrors = async (id, params = {}) => http.get(`/api/campaigns/${id}/send-errors`, { params });
export const getCampaignUnsubscribes = async (id, params = {}) => http.get(`/api/campaigns/${id}/unsubscribes`, { params });
export const exportCampaignSendErrors = async (id, params = {}) => http.get(`/api/campaigns/${id}/send-errors/export`, { params, responseType: 'blob' });
export const getCampaignDeliveryOverview = async (id) => http.get(`/api/campaigns/${id}/delivery-overview`);
export const getCampaignFailedRecipients = async (id, params = {}) => http.get(`/api/campaigns/${id}/failed-recipients`, { params });
export const exportCampaignFailedRecipients = async (id, params = {}) => http.get(`/api/campaigns/${id}/failed-recipients/export`, { params, responseType: 'blob' });
export const retryCampaignFailedRecipients = async (id, recipients) => http.post(`/api/campaigns/${id}/failed-recipients/retry`, { recipients });

export const createCampaign = async (data) => http.post(
  '/api/campaigns',
  data,
  { loading: models.campaigns },
);

export const cloneCampaign = async (id, data) => http.post(
  `/api/campaigns/${id}/clone`,
  data,
  { loading: models.campaigns },
);

export const getCampaignViewCounts = async (params) => http.get(
  '/api/campaigns/analytics/views',
  { params, loading: models.campaigns },
);

export const getCampaignClickCounts = async (params) => http.get(
  '/api/campaigns/analytics/clicks',
  { params, loading: models.campaigns },
);

export const getCampaignBounceCounts = async (params) => http.get(
  '/api/campaigns/analytics/bounces',
  { params, loading: models.campaigns },
);

export const getCampaignLinkCounts = async (params) => http.get(
  '/api/campaigns/analytics/links',
  { params, loading: models.campaigns },
);

export const getCampaignReportSummary = async (id, params) => http.get(
  `/api/campaigns/${id}/report/summary`,
  { params, loading: models.campaigns },
);

export const getCampaignsReportSummary = async (params) => http.get(
  '/api/campaigns/report/summary',
  { params, loading: models.campaigns },
);

export const getCampaignReportGeo = async (id, params) => http.get(
  `/api/campaigns/${id}/report/geo`,
  { params, loading: models.campaigns },
);

export const getCampaignsReportGeo = async (params) => http.get(
  '/api/campaigns/report/geo',
  { params, loading: models.campaigns },
);

export const getCampaignReportSeries = async (id, params) => http.get(
  `/api/campaigns/${id}/report/timeseries`,
  { params, loading: models.campaigns },
);

export const getCampaignsReportSeries = async (params) => http.get(
  '/api/campaigns/report/timeseries',
  { params, loading: models.campaigns },
);

export const getCampaignReportLinks = async (id, params) => http.get(
  `/api/campaigns/${id}/report/links`,
  { params, loading: models.campaigns },
);

export const getCampaignsReportLinks = async (params) => http.get(
  '/api/campaigns/report/links',
  { params, loading: models.campaigns },
);

export const getCampaignReportRecipients = async (id, params) => http.get(
  `/api/campaigns/${id}/report/recipients`,
  { params, loading: models.campaigns },
);

export const getCampaignsReportRecipients = async (params) => http.get(
  '/api/campaigns/report/recipients',
  { params, loading: models.campaigns },
);

export const convertCampaignContent = async (data) => http.post(
  `/api/campaigns/${data.id}/content`,
  data,
  { loading: models.campaigns },
);

export const testCampaign = async (data) => http.post(
  `/api/campaigns/${data.id}/test`,
  data,
  { loading: models.campaigns },
);

export const updateCampaign = async (id, data) => http.put(
  `/api/campaigns/${id}`,
  data,
  { loading: models.campaigns },
);

export const changeCampaignStatus = async (id, status) => http.put(
  `/api/campaigns/${id}/status`,
  { status },

  { loading: models.campaigns },
);

export const updateCampaignArchive = async (id, data) => http.put(
  `/api/campaigns/${id}/archive`,
  data,
  { loading: models.campaigns },
);

export const deleteCampaign = async (id) => http.delete(
  `/api/campaigns/${id}`,
  { loading: models.campaigns },
);

export const deleteCampaigns = (params) => http.delete(
  '/api/campaigns',
  { params, loading: models.campaigns },
);

// Media.
export const getMediaFolders = () => http.get(
  '/api/media/folders',
  { loading: models.media },
);

export const getPlatformMediaCategories = () => http.get('/api/media/categories', {
  params: { scope: 'all_owners' },
});

export const queryPlatformMedia = (params) => http.get('/api/media', {
  params: { ...params, scope: 'all_owners' }, loading: models.media,
});

export const getMedia = async (params) => http.get(
  '/api/media',
  { params, loading: models.media, store: models.media },
);

export const uploadMedia = (data) => http.post(
  '/api/media',
  data,
  { loading: models.media },
);

export const getMediaFile = (url) => http.get(url, { responseType: 'blob' });

export const renderPreview = (url, data = null) => {
  const config = { responseType: 'text', rawResponse: true, includeHeaders: true };
  return data ? http.post(url, data, config) : http.get(url, config);
};

export const deleteMedia = (id) => http.delete(
  `/api/media/${id}`,
  { loading: models.media },
);

export const createMediaFolder = (data) => http.post(
  '/api/media/folders',
  data,
  { loading: models.media },
);

export const renameMediaFolder = (id, data) => http.put(
  `/api/media/folders/${id}`,
  data,
  { loading: models.media },
);

export const deleteMediaFolder = (id) => http.delete(
  `/api/media/folders/${id}`,
  { loading: models.media },
);

export const moveMediaFolder = (id, parentID) => http.put(
  `/api/media/folders/${id}/move`,
  { parent_id: parentID || null },
  { loading: models.media },
);

export const moveMediaToFolder = (id, folderID) => http.put(
  `/api/media/${id}/folder`,
  { folder_id: folderID || null },
  { loading: models.media },
);

// Templates.
export const createTemplate = async (data) => http.post(
  '/api/templates',
  data,
  { loading: models.templates },
);

export const getTemplates = async () => http.get(
  '/api/templates',
  { loading: models.templates, store: models.templates },
);

export const getTemplate = async (id) => http.get(
  `/api/templates/${id}`,
  { loading: models.templates },
);

export const updateTemplate = async (data) => http.put(
  `/api/templates/${data.id}`,
  data,
  { loading: models.templates },
);

export const cloneTemplate = async (id, data) => http.post(
  `/api/templates/${id}/clone`,
  data,
  { loading: models.templates },
);

export const makeTemplateDefault = async (id) => http.put(
  `/api/templates/${id}/default`,
  {},
  { loading: models.templates },
);

export const deleteTemplate = async (id) => http.delete(
  `/api/templates/${id}`,
  { loading: models.templates },
);

// Settings.
export const getServerConfig = async () => http.get(
  '/api/config',
  { loading: models.serverConfig, store: models.serverConfig, camelCase: false },
);

export const getSettings = async () => http.get(
  '/api/settings',
  { loading: models.settings, store: models.settings, camelCase: false },
);

export const updateSettings = async (data) => http.put(
  '/api/settings',
  data,
  { loading: models.settings },
);

export const updateSettingsByKey = async (key, data) => http.put(
  `/api/settings/${key}`,
  data,
  { loading: models.settings },
);

export const testSMTP = async (data) => http.post(
  '/api/settings/smtp/test',
  data,
  { loading: models.settings, disableToast: true },
);

export const getLogs = async () => http.get(
  '/api/logs',
  { loading: models.logs, camelCase: false },
);

export const getAuditEvents = async (params = {}) => http.get(
  '/api/audit-events',
  { params, loading: models.auditEvents },
);

export const getAuditEvent = async (id) => http.get(
  `/api/audit-events/${id}`,
  { loading: models.auditEvents },
);

export const exportAuditEvents = async (params = {}) => http.get(
  '/api/audit-events/export',
  { params, responseType: 'blob', loading: models.auditEvents },
);

export const getLang = async (lang) => http.get(
  `/api/lang/${lang}`,
  { loading: models.lang, camelCase: false },
);

export const logout = async () => http.post('/api/logout');

export const deleteGCCampaignAnalytics = async (typ, beforeDate) => http.delete(
  `/api/maintenance/analytics/${typ}`,
  { loading: models.maintenance, params: { before_date: beforeDate } },
);

export const previewMaintenance = (dataset, typ, beforeDate) => http.get(
  `/api/maintenance/${dataset}/${typ}/preview`,
  { params: { before_date: beforeDate } },
);

export const deleteGCCustomers = async (typ) => http.delete(
  `/api/maintenance/customers/${typ}`,
  { loading: models.maintenance },
);

export const deleteGCSubscriptions = async (beforeDate) => http.delete(
  '/api/maintenance/subscriptions/unconfirmed',
  { loading: models.maintenance, params: { before_date: beforeDate } },
);

// Users.
export const getUsers = () => http.get(
  '/api/users',
  {
    loading: models.users,
    store: models.users,
  },
);

export const queryUsers = () => http.get(
  '/api/users',
  {
    loading: models.users,
    store: models.users,
  },
);

export const getUser = async (id) => http.get(
  `/api/users/${id}`,
  { loading: models.users },
);

export const createUser = (data) => http.post(
  '/api/users',
  data,
  { loading: models.users },
);

export const createUsers = (data) => http.post(
  '/api/users/bulk',
  data,
  { loading: models.users },
);

export const updateUser = (data) => http.put(
  `/api/users/${data.id}`,
  data,
  { loading: models.users },
);

export const deleteUser = (id) => http.delete(
  `/api/users/${id}`,
  { loading: models.users },
);

export const getUserIntegrationTokens = (id) => http.get(
  `/api/users/${id}/integration-tokens`,
  { loading: models.users },
);

export const createUserIntegrationToken = (id, data) => http.post(
  `/api/users/${id}/integration-tokens`,
  data,
  { loading: models.users },
);

export const deleteUserIntegrationToken = (id, tokenID) => http.delete(
  `/api/users/${id}/integration-tokens/${tokenID}`,
  { loading: models.users },
);

export const getUserProfile = () => http.get(
  '/api/profile',
  { loading: models.users, store: models.profile },
);

export const updateUserProfile = (data) => http.put(
  '/api/profile',
  data,
  { loading: models.users, store: models.profile },
);

export const getPersonalAPIKeyScopes = () => http.get(
  '/api/profile/api-key-scopes',
  { loading: models.users },
);

export const getPersonalAPIKeys = () => http.get(
  '/api/profile/api-keys',
  { loading: models.users },
);

export const createPersonalAPIKey = (data) => http.post(
  '/api/profile/api-keys',
  data,
  { loading: models.users },
);

export const updatePersonalAPIKey = (id, data) => http.put(
  `/api/profile/api-keys/${id}`,
  data,
  { loading: models.users },
);

export const rotatePersonalAPIKey = (id, data) => http.post(
  `/api/profile/api-keys/${id}/rotate`,
  data,
  { loading: models.users },
);

export const deletePersonalAPIKey = (id) => http.delete(
  `/api/profile/api-keys/${id}`,
  { loading: models.users },
);

export const getPersonalSMTP = () => http.get(
  '/api/profile/smtp',
  { loading: models.users },
);

export const updatePersonalSMTP = (data) => http.put(
  '/api/profile/smtp',
  data,
  { loading: models.users },
);

export const deletePersonalSMTP = (id) => http.delete(
  `/api/profile/smtp/${id}`,
  { loading: models.users },
);

export const testPersonalSMTP = (data) => http.post(
  '/api/profile/smtp/test',
  data,
  { loading: models.users, disableToast: true },
);

export const testBounceMailbox = (data) => http.post(
  '/api/settings/bounce/mailbox/test',
  data,
  { disableToast: true },
);

// Reply-AI gateway probing. Both endpoints accept the unsaved settings form so
// a model can be discovered and tested before saving; a blank or masked API key
// means "use the stored key". Errors are rendered inline by the settings page.
export const listReplyAIModels = (data) => http.post(
  '/api/settings/reply-ai/models',
  data,
  { disableToast: true },
);

export const testReplyAIModel = (data) => http.post(
  '/api/settings/reply-ai/test',
  data,
  { disableToast: true },
);

// Dedicated 263 customer-reply mailboxes. Credentials are accepted only on
// create/update/test and are never returned by the API.
export const getReplyMailboxes = (organizationID) => http.get(
  '/api/profile/reply-mailboxes',
  { loading: models.users, ...organizationWorkspaceConfig(organizationID) },
);

export const createReplyMailbox = (data, organizationID) => http.post(
  '/api/profile/reply-mailboxes',
  data,
  { loading: models.users, ...organizationWorkspaceConfig(organizationID) },
);

export const updateReplyMailbox = (id, data, organizationID) => http.put(
  `/api/profile/reply-mailboxes/${id}`,
  data,
  { loading: models.users, ...organizationWorkspaceConfig(organizationID) },
);

export const deleteReplyMailbox = (id, organizationID) => http.delete(
  `/api/profile/reply-mailboxes/${id}`,
  { loading: models.users, ...organizationWorkspaceConfig(organizationID) },
);

export const enableReplyMailbox = (id, organizationID) => http.put(
  `/api/profile/reply-mailboxes/${id}/enable`,
  {},
  { loading: models.users, ...organizationWorkspaceConfig(organizationID) },
);
// purgeReplyMailbox removes the mailbox row for good; disabling it is
// deleteReplyMailbox above. Only the owner, or a manager of the owning
// organization, may purge one, and the server refuses a mailbox that is the
// organization's unified reply mailbox or that an active forwarding rule uses.
export const purgeReplyMailbox = (id, organizationID) => http.post(
  `/api/profile/reply-mailboxes/${id}/delete`,
  {},
  { loading: models.users, ...organizationWorkspaceConfig(organizationID) },
);

export const testReplyMailbox = (data, organizationID) => http.post(
  '/api/profile/reply-mailboxes/test',
  data,
  { loading: models.users, disableToast: true, ...organizationWorkspaceConfig(organizationID) },
);

// Read-only diagnostics for reply-mailbox bounce processing. Neither call
// changes the mailbox, the scan cursor or any customer state.
export const inspectReplyMailbox = (id, organizationID) => http.post(
  `/api/profile/reply-mailboxes/${id}/inspect-latest`,
  {},
  { loading: models.users, disableToast: true, ...organizationWorkspaceConfig(organizationID) },
);

export const getReplyMailboxBounceEvents = (id, page, organizationID) => http.get(
  `/api/profile/reply-mailboxes/${id}/bounce-events`,
  {
    loading: models.users,
    disableToast: true,
    ...organizationWorkspaceConfig(organizationID),
    params: { page },
  },
);

export const getUserPersonalSMTP = (id) => http.get(
  `/api/users/${id}/smtp`,
  { loading: models.users },
);

export const getUserRoles = async () => http.get(
  '/api/roles/users',
  { loading: models.userRoles, store: models.userRoles },
);

export const getListRoles = async () => http.get(
  '/api/roles/customer-lists',
  { loading: models.customerListRoles, store: models.customerListRoles },
);

export const createUserRole = (data) => http.post(
  '/api/roles/users',
  data,
  { loading: models.userRoles },
);

export const createListRole = (data) => http.post(
  '/api/roles/customer-lists',
  data,
  { loading: models.customerListRoles },
);

export const updateUserRole = (data) => http.put(
  `/api/roles/users/${data.id}`,
  data,
  { loading: models.userRoles },
);

export const updateListRole = (data) => http.put(
  `/api/roles/customer-lists/${data.id}`,
  data,
  { loading: models.customerListRoles },
);

export const deleteRole = (id) => http.delete(
  `/api/roles/${id}`,
  { loading: models.userRoles },
);

// TOTP 2FA APIs
export const getTOTPQR = (id) => http.get(
  `/api/users/${id}/twofa/totp`,
  { camelCase: true },
);

export const enableTOTP = (id, data) => http.put(
  `/api/users/${id}/twofa`,
  data,
);

export const disableTOTP = (id, data) => http.delete(
  `/api/users/${id}/twofa`,
  { data },
);
