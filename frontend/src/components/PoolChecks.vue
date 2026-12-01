<template>
  <section v-if="organizationOptions.length" class="pool-checks" aria-labelledby="pool-checks-title"
    data-cy="pool-checks">
    <header class="pool-checks__header">
      <b-icon icon="clipboard-check-outline" size="is-small" />
      <h2 id="pool-checks-title" class="pool-checks__title">{{ $t('pool.checksTitle') }}</h2>
      <span class="pool-checks__summary" data-cy="pool-checks-summary">{{ summaryText }}</span>
      <b-button type="is-text" class="pool-checks__action" aria-controls="pool-checks-body"
        :aria-expanded="expanded ? 'true' : 'false'" data-cy="pool-checks-toggle" @click="expanded = !expanded">
        {{ $t(expanded ? 'pool.checksCollapse' : 'pool.checksExpand') }}
      </b-button>
    </header>

    <div v-show="expanded" id="pool-checks-body" class="pool-checks__body" data-cy="pool-checks-body">
      <fieldset class="pool-checks__organizations">
        <legend class="pool-checks__label">{{ $t('pool.duplicateEmailsCompare') }}</legend>
        <div class="pool-checks__organization-list" data-cy="pool-checks-organizations">
          <b-checkbox v-for="option in organizationOptions" :key="option.value || 'unassigned'"
            v-model="selected" class="pool-checks__organization" :native-value="option.value"
            data-cy="pool-checks-organization" @input="autoSelectNew = false">
            {{ option.label }}
          </b-checkbox>
        </div>
        <div class="pool-checks__organization-actions">
          <b-button type="is-text" class="pool-checks__link" data-cy="pool-checks-select-all" @click="selectAll">
            {{ $t('pool.selectAll') }}
          </b-button>
          <b-button type="is-text" class="pool-checks__link" data-cy="pool-checks-clear" @click="clearSelection">
            {{ $t('pool.clearAll') }}
          </b-button>
        </div>
      </fieldset>

      <p v-if="error" class="pool-checks__state pool-checks__error" data-cy="pool-checks-error">
        {{ $t('pool.duplicateEmailsError') }}
        <b-button type="is-text" class="pool-checks__link" @click="load">{{ $t('globals.buttons.retry') }}</b-button>
      </p>
      <p v-else-if="!selected.length" class="pool-checks__state" data-cy="pool-checks-none-selected">
        {{ $t('pool.duplicateEmailsNoneSelectedBody') }}
      </p>
      <p v-else-if="loading" class="pool-checks__state">{{ $t('pool.duplicateEmailsLoading') }}</p>
      <p v-else-if="!results.length" class="pool-checks__state" data-cy="pool-checks-empty">
        {{ $t('pool.duplicateEmailsEmpty', { organizations: selected.length }) }}
      </p>
      <div v-else class="pool-checks__results">
        <h3 class="pool-checks__results-title">{{ $t('pool.duplicateEmailsResultsTitle') }}</h3>
        <b-table :data="results" :mobile-cards="true" class="pool-checks__table">
          <b-table-column v-slot="props" field="email" :label="$t('pool.tableEmail')">
            <span data-cy="pool-checks-email">{{ props.row.email }}</span>
          </b-table-column>
          <b-table-column v-slot="props" field="contacts" :label="$t('pool.duplicateEmailCount')">
            {{ props.row.contacts }}
          </b-table-column>
          <b-table-column v-slot="props" field="departments" :label="$t('pool.tableDepartment')">
            {{ departmentLabel(props.row.departments) }}
          </b-table-column>
          <b-table-column v-slot="props" width="180" :label="$t('pool.tableActions')"
            header-class="has-text-right">
            <div class="pool-checks__actions">
              <b-button v-if="canResolve" type="is-text" class="pool-checks__link"
                data-cy="pool-checks-resolve" @click="openResolve(props.row)">
                {{ $t('pool.resolveAction') }}
              </b-button>
              <b-button v-if="!props.row.masked" type="is-text" class="pool-checks__link"
                :aria-label="$t('pool.duplicateEmailInspectNamed', { email: props.row.email })"
                data-cy="pool-checks-inspect"
                @click="$emit('inspect', { email: props.row.email, selected: selected.slice() })">
                {{ $t('pool.duplicateEmailInspect') }}
              </b-button>
            </div>
          </b-table-column>
        </b-table>
        <div class="pool-checks__pagination">
          <app-pagination :total="total" :current="page" :per-page="perPage"
            @change="changePage" @per-page-change="changeSize" />
        </div>
      </div>
    </div>

    <b-modal scroll="keep" :active.sync="resolveVisible" :width="1080" has-modal-card
      custom-content-class="pool-resolve-container" :can-cancel="!resolveSubmitting" @close="resetResolve">
      <div class="modal-card pool-resolve">
        <header class="modal-card-head">
          <h4 class="modal-card-title">{{ $t('pool.resolveTitle') }}</h4>
        </header>
        <section class="modal-card-body">
          <p class="pool-resolve__email">{{ resolveEmail }}</p>
          <p class="help pool-resolve__help">{{ $t('pool.resolveHelp') }}</p>
          <p v-if="resolveError" class="pool-resolve__error" role="alert" data-cy="pool-resolve-error">
            {{ resolveError }}
          </p>
          <p v-if="resolveLoading" class="help">{{ $t('pool.duplicateEmailsLoading') }}</p>
          <template v-else-if="resolveContacts.length">
            <b-table :data="resolveContacts" :mobile-cards="true" class="pool-resolve__table">
              <b-table-column v-slot="props" :label="$t('pool.resolveKeep')" width="64">
                <b-radio v-model="keepContactID" :native-value="props.row.id"
                  :data-cy="`pool-resolve-keep-${props.row.id}`" />
              </b-table-column>
              <b-table-column v-slot="props" field="customer_code" :label="$t('pool.tableCustomerCode')" width="100">
                {{ props.row.customerCode || '-' }}
              </b-table-column>
              <b-table-column v-slot="props" field="name" :label="$t('pool.tableName')" width="130">
                {{ props.row.name || '-' }}
              </b-table-column>
              <b-table-column v-slot="props" field="email" :label="$t('pool.tableEmail')" width="190">
                {{ props.row.email || '-' }}
              </b-table-column>
              <b-table-column v-slot="props" field="allocation_department" :label="$t('pool.tableDepartment')" width="120">
                {{ props.row.allocationDepartment || '-' }}
              </b-table-column>
              <b-table-column v-slot="props" field="status" :label="$t('pool.tableStatus')" width="110">
                <span class="pool-resolve__status">{{ statusLabel(props.row.status) }}</span>
              </b-table-column>
              <b-table-column v-slot="props" field="belongings" :label="$t('pool.resolveBelongings')">
                <div v-if="(props.row.pools || []).length" class="pool-resolve__belonging">
                  {{ $t('pool.resolvePools') }}：{{ props.row.pools.join('、') }}
                </div>
                <div v-if="(props.row.allocations || []).length" class="pool-resolve__belonging">
                  {{ $t('pool.resolveAllocations') }}：{{ props.row.allocations.join('、') }}
                </div>
                <span v-if="!(props.row.pools || []).length && !(props.row.allocations || []).length">-</span>
              </b-table-column>
              <b-table-column v-slot="props" field="signals" :label="$t('pool.resolveSignals')" width="140">
                <b-tag v-for="reason in props.row.blockedReasons" :key="reason" type="is-warning" class="is-light">
                  {{ blockedReasonLabel(reason) }}
                </b-tag>
                <b-tag v-if="(props.row.exclusions || []).length" type="is-warning" class="is-light">
                  {{ $t('pool.resolveExcluded', { count: props.row.exclusions.length }) }}
                </b-tag>
                <span v-if="!(props.row.blockedReasons || []).length && !(props.row.exclusions || []).length">-</span>
              </b-table-column>
            </b-table>
            <p v-if="blockedRemoveContacts.length" class="pool-resolve__blocked" role="alert">
              {{ $t('pool.resolveBlockedRemoves', { targets: blockedRemoveLabels }) }}
            </p>
            <p v-if="removeContacts.length > 100" class="pool-resolve__blocked" role="alert">
              {{ $t('pool.resolveTooMany', { count: removeContacts.length }) }}
            </p>
            <div v-if="resolveConfirm" ref="resolveConfirmBlock" class="pool-resolve__confirm"
              role="alertdialog" :aria-label="$t('pool.resolveConfirmTitle')">
              <h5>{{ $t('pool.resolveConfirmTitle') }}</h5>
              <p>{{ $t(resolveConfirm === 'merge' ? 'pool.resolveMergeHelp' : 'pool.resolveDeleteHelp') }}</p>
              <dl>
                <div>
                  <dt>{{ $t('pool.resolveKeepLabel') }}</dt>
                  <dd>{{ contactLabel(keepContact) }}</dd>
                </div>
                <div>
                  <dt>{{ $t('pool.resolveRemoveLabel', { count: removeContacts.length }) }}</dt>
                  <dd>
                    <span v-for="contact in removeContacts" :key="contact.id" class="pool-resolve__target">
                      {{ contactLabel(contact) }}
                    </span>
                  </dd>
                </div>
              </dl>
            </div>
          </template>
          <p v-else class="help">{{ $t('pool.resolveEmpty') }}</p>
        </section>
        <footer class="modal-card-foot pool-resolve__footer">
          <template v-if="resolveConfirm">
            <b-button ref="resolveCancel" :disabled="resolveSubmitting" @click="resolveConfirm = ''">
              {{ $t('globals.buttons.cancel') }}
            </b-button>
            <b-button :type="resolveConfirm === 'merge' ? 'is-warning' : 'is-danger'"
              :loading="resolveSubmitting" data-cy="pool-resolve-confirm" @click="submitResolve">
              {{ $t('pool.resolveSubmit') }}
            </b-button>
          </template>
          <template v-else>
            <b-button :disabled="resolveSubmitting" @click="resolveVisible = false">
              {{ $t('globals.buttons.cancel') }}
            </b-button>
            <b-button v-if="resolveContacts.length >= 2" type="is-warning" :disabled="!canResolveGroup"
              data-cy="pool-resolve-merge" @click="prepareResolve('merge')">
              {{ $t('pool.resolveMerge') }}
            </b-button>
            <b-button v-if="resolveContacts.length >= 2" type="is-danger" :disabled="!canResolveGroup"
              data-cy="pool-resolve-delete" @click="prepareResolve('delete')">
              {{ $t('pool.resolveDelete') }}
            </b-button>
          </template>
        </footer>
      </div>
    </b-modal>
  </section>
</template>

<script>
import Vue from 'vue';
import AppPagination from './AppPagination.vue';
import comparePoolDepartmentLabels from '../utils/poolDepartmentOrder';

export default Vue.extend({
  name: 'PoolChecks',
  components: { AppPagination },

  props: {
    poolId: { type: Number, default: 0 },
    poolFilterOptions: { type: Array, default: () => [] },
    initialExpanded: { type: Boolean, default: false },
    initialOrganizations: { type: Array, default: () => [] },
    revision: { type: Number, default: 0 },
    canResolve: { type: Boolean, default: false },
  },

  data() {
    return {
      expanded: !!this.initialExpanded,
      initialized: false,
      knownOptionValues: [],
      autoSelectNew: true,
      selected: [],
      results: [],
      total: 0,
      duplicateContacts: 0,
      page: 1,
      perPage: 10,
      loading: false,
      error: false,
      serial: 0,
      resolveVisible: false,
      resolveLoading: false,
      resolveError: '',
      resolveEmail: '',
      resolveContacts: [],
      keepContactID: 0,
      resolveConfirm: '',
      resolveSerial: 0,
    };
  },

  computed: {
    // Organizations already present in the visible pool contacts. The empty
    // value is the unassigned bucket returned by the filter options API.
    organizationOptions() {
      const poolID = Number(this.poolId) || 0;
      const values = new Set();
      this.poolFilterOptions.forEach((option) => {
        const optionPool = Number(option.poolId !== undefined ? option.poolId : option.pool_id) || 0;
        if (poolID > 0 && optionPool !== poolID) return;
        const value = option.allocationDepartment !== undefined
          ? option.allocationDepartment : (option.allocation_department || '');
        values.add(String(value || ''));
      });
      return Array.from(values).sort(comparePoolDepartmentLabels)
        .map((value) => ({ value, label: value || this.$t('pool.unassignedDepartment') }));
    },

    summaryText() {
      if (!this.initialized) return '';
      if (!this.selected.length) return this.$t('pool.duplicateEmailsNoneSelectedShort');
      if (this.error) return this.$t('pool.duplicateEmailsErrorShort');
      if (this.loading) return this.$t('pool.duplicateEmailsCheckingShort');
      return this.$t('pool.duplicateEmailsSummary', {
        organizations: this.selected.length,
        groups: this.total,
        contacts: this.duplicateContacts,
      });
    },

    keepContact() {
      return this.resolveContacts.find((contact) => contact.id === this.keepContactID);
    },

    removeContacts() {
      return this.resolveContacts.filter((contact) => contact.id !== this.keepContactID);
    },

    blockedRemoveContacts() {
      return this.removeContacts.filter((contact) => (contact.blockedReasons || []).length > 0);
    },

    blockedRemoveLabels() {
      return this.blockedRemoveContacts.map((contact) => this.contactLabel(contact)).join('、');
    },

    canResolveGroup() {
      return this.removeContacts.length > 0 && this.removeContacts.length <= 100
        && this.blockedRemoveContacts.length === 0;
    },

    resolveSubmitting() {
      return this.resolveLoading && !!this.resolveConfirm;
    },
  },

  watch: {
    organizationOptions: {
      immediate: true,
      handler(options) {
        const values = options.map((option) => option.value);
        if (!values.length) return;
        if (!this.initialized) {
          this.initialized = true;
          this.knownOptionValues = values;
          const restored = this.initialOrganizations.length
            ? values.filter((value) => this.initialOrganizations.includes(value))
            : [];
          this.selected = restored.length ? restored : values.slice();
          return;
        }
        // A pool mutation can add a department. Keep the selection complete
        // only while the operator has not changed it by hand.
        const allWereSelected = this.autoSelectNew && this.knownOptionValues.length > 0
          && this.knownOptionValues.every((value) => this.selected.includes(value));
        this.knownOptionValues = values;
        if (allWereSelected) {
          const changed = values.length !== this.selected.length
            || values.some((value) => !this.selected.includes(value));
          if (changed) {
            this.selected = values.slice();
          }
          return;
        }
        const next = this.selected.filter((value) => values.includes(value));
        if (next.length !== this.selected.length) {
          this.selected = next;
        }
      },
    },
    selected: {
      deep: true,
      handler() {
        if (!this.initialized) return;
        this.page = 1;
        this.load();
      },
    },
    revision() {
      if (this.initialized) this.load();
    },
  },

  methods: {
    openResolve(row) {
      const contactID = (row.contactIds || [])[0];
      if (!contactID) {
        return;
      }
      this.resolveSerial += 1;
      const serial = this.resolveSerial;
      this.resolveVisible = true;
      this.resolveLoading = true;
      this.resolveError = '';
      this.resolveEmail = row.email || '';
      this.resolveContacts = [];
      this.keepContactID = 0;
      this.resolveConfirm = '';
      const params = { contact_id: contactID, organization: this.selected.slice() };
      if (Number(this.poolId) > 0) {
        params.pool_id = Number(this.poolId);
      }
      this.$api.getPoolDuplicateGroup(params).then((contacts) => {
        if (serial !== this.resolveSerial) return;
        const list = Array.isArray(contacts) ? contacts : [];
        if (list.length < 2) {
          this.resolveError = this.$t('pool.resolveStale');
          return;
        }
        this.resolveContacts = list;
        const active = list.find((contact) => contact.status === 'active');
        this.keepContactID = (active || list[0]).id;
      }).catch((err) => {
        if (serial !== this.resolveSerial) return;
        this.resolveError = this.resolveErrorMessage(err);
      }).finally(() => {
        if (serial === this.resolveSerial) this.resolveLoading = false;
      });
    },

    resetResolve() {
      this.resolveSerial += 1;
      this.resolveVisible = false;
      this.resolveLoading = false;
      this.resolveError = '';
      this.resolveEmail = '';
      this.resolveContacts = [];
      this.keepContactID = 0;
      this.resolveConfirm = '';
    },

    prepareResolve(action) {
      if (!this.canResolveGroup || this.resolveLoading) {
        return;
      }
      this.resolveConfirm = action;
      this.$nextTick(() => {
        const block = this.$refs.resolveConfirmBlock;
        if (block && block.scrollIntoView) block.scrollIntoView({ block: 'nearest' });
        const button = this.$refs.resolveCancel;
        if (button && button.$el) button.$el.focus();
      });
    },

    submitResolve() {
      if (!this.resolveConfirm || !this.canResolveGroup || this.resolveLoading) {
        return;
      }
      const serial = this.resolveSerial;
      this.resolveLoading = true;
      this.resolveError = '';
      const payload = {
        action: this.resolveConfirm,
        keep_contact_id: this.keepContactID,
        remove_contact_ids: this.removeContacts.map((contact) => contact.id),
        organizations: this.selected.slice(),
      };
      if (Number(this.poolId) > 0) {
        payload.pool_id = Number(this.poolId);
      }
      this.$api.resolvePoolDuplicates(payload).then((result) => {
        if (serial !== this.resolveSerial) return;
        this.$utils.toast(this.$t('pool.resolveSuccess', { count: Number(result.removed) || 0 }));
        this.$emit('changed');
        this.resolveVisible = false;
      }).catch((err) => {
        if (serial !== this.resolveSerial) return;
        this.resolveError = this.resolveErrorMessage(err);
        this.resolveConfirm = '';
      }).finally(() => {
        if (serial === this.resolveSerial) this.resolveLoading = false;
      });
    },

    contactLabel(contact) {
      if (!contact) return this.$t('pool.contactFallback');
      const value = [contact.customerCode, contact.name, contact.email].filter(Boolean).join(' · ');
      return value || this.$t('pool.contactFallback');
    },

    blockedReasonLabel(reason) {
      return this.$t({
        campaign: 'pool.resolveBlockedCampaign',
        tracking: 'pool.resolveBlockedTracking',
        reply: 'pool.resolveBlockedReply',
        unsubscribe: 'pool.resolveBlockedUnsubscribe',
      }[reason] || 'pool.resolveBlockedCampaign');
    },

    statusLabel(status) {
      return this.$t({
        active: 'pool.activeContacts',
        archived: 'pool.statusArchived',
        blocklisted: 'customers.contactStates.blocklisted',
      }[status] || 'pool.activeContacts');
    },

    resolveErrorMessage(err) {
      const status = err && err.response && err.response.status;
      if (status === 409) return this.$t('pool.resolveBlockedError');
      if (status === 403) return this.$t('pool.resolveForbidden');
      return this.$t('pool.resolveFailed');
    },

    load() {
      this.serial += 1;
      const { serial } = this;
      if (!this.selected.length) {
        this.results = [];
        this.total = 0;
        this.duplicateContacts = 0;
        this.error = false;
        this.loading = false;
        return Promise.resolve();
      }
      this.loading = true;
      this.error = false;
      const params = { page: this.page, per_page: this.perPage };
      if (Number(this.poolId) > 0) {
        params.pool_id = Number(this.poolId);
      }
      params.organization = this.selected.slice();
      return this.$api.getPoolDuplicateEmails(params).then((resp) => {
        if (serial !== this.serial) return;
        const { results = [] } = Array.isArray(resp) ? { results: resp } : resp;
        this.results = results;
        this.total = Array.isArray(resp) ? results.length : (Number(resp.total) || 0);
        this.duplicateContacts = Array.isArray(resp)
          ? 0 : (Number(resp.duplicateContacts || resp.duplicate_contacts) || 0);
      }).catch(() => {
        if (serial !== this.serial) return;
        this.error = true;
        this.results = [];
        this.total = 0;
        this.duplicateContacts = 0;
      }).finally(() => {
        if (serial === this.serial) this.loading = false;
      });
    },

    selectAll() {
      this.autoSelectNew = true;
      this.selected = this.organizationOptions.map((option) => option.value);
    },

    clearSelection() {
      this.autoSelectNew = false;
      this.selected = [];
    },

    changePage(page) {
      this.page = page;
      this.load();
    },

    changeSize(size) {
      this.perPage = size;
      this.page = 1;
      this.load();
    },

    departmentLabel(departments) {
      const labels = (departments || []).map(
        (department) => department || this.$t('pool.unassignedDepartment'),
      );
      return labels.join('、') || '-';
    },
  },
});
</script>
