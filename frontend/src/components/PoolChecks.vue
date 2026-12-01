<template>
  <section v-if="organizationOptions.length" class="pool-checks" aria-labelledby="pool-checks-title"
    data-cy="pool-checks">
    <header class="pool-checks__header">
      <span class="pool-checks__icon" aria-hidden="true">
        <b-icon icon="clipboard-check-outline" size="is-small" />
      </span>
      <div class="pool-checks__heading">
        <h2 id="pool-checks-title" class="pool-checks__title">{{ $t('pool.checksTitle') }}</h2>
        <p class="pool-checks__summary" data-cy="pool-checks-summary">{{ summaryText }}</p>
      </div>
      <b-button type="is-text" class="pool-checks__action" aria-controls="pool-checks-body"
        :aria-expanded="expanded ? 'true' : 'false'" :icon-right="expanded ? 'chevron-up' : 'chevron-down'"
        data-cy="pool-checks-toggle" @click="expanded = !expanded">
        {{ $t(expanded ? 'pool.checksCollapse' : 'pool.checksExpand') }}
      </b-button>
    </header>

    <div v-show="expanded" id="pool-checks-body" class="pool-checks__body" data-cy="pool-checks-body">
      <div class="pool-checks__organizations" role="group" aria-labelledby="pool-checks-organizations-label">
        <div class="pool-checks__organizations-head">
          <span id="pool-checks-organizations-label" class="pool-checks__label">
            {{ $t('pool.duplicateEmailsCompare') }}
          </span>
          <div class="pool-checks__organization-actions">
            <b-button type="is-text" class="pool-checks__link" data-cy="pool-checks-select-all" @click="selectAll">
              {{ $t('pool.selectAll') }}
            </b-button>
            <b-button type="is-text" class="pool-checks__link" data-cy="pool-checks-clear" @click="clearSelection">
              {{ $t('pool.clearAll') }}
            </b-button>
          </div>
        </div>
        <div class="pool-checks__organization-list" data-cy="pool-checks-organizations">
          <b-checkbox v-for="option in organizationOptions" :key="option.value || 'unassigned'"
            v-model="selected" class="pool-checks__organization" :native-value="option.value"
            data-cy="pool-checks-organization" @input="autoSelectNew = false">
            {{ option.label }}
          </b-checkbox>
        </div>
      </div>

      <p v-if="error" class="pool-checks__state pool-checks__state--error" role="alert"
        data-cy="pool-checks-error">
        <b-icon icon="alert-circle-outline" type="is-danger" size="is-small" />
        <span>{{ $t('pool.duplicateEmailsError') }}</span>
        <b-button type="is-text" class="pool-checks__link" @click="load">{{ $t('globals.buttons.retry') }}</b-button>
      </p>
      <p v-else-if="!selected.length" class="pool-checks__state" role="status"
        data-cy="pool-checks-none-selected">
        <b-icon icon="filter-variant" size="is-small" />
        <span>{{ $t('pool.duplicateEmailsNoneSelectedBody') }}</span>
      </p>
      <p v-else-if="loading" class="pool-checks__state" role="status">
        <b-icon icon="progress-clock" size="is-small" />
        <span>{{ $t('pool.duplicateEmailsLoading') }}</span>
      </p>
      <p v-else-if="!results.length" class="pool-checks__state" role="status" data-cy="pool-checks-empty">
        <b-icon icon="check-circle-outline" type="is-success" size="is-small" />
        <span>{{ $t('pool.duplicateEmailsEmpty', { organizations: selected.length }) }}</span>
      </p>
      <div v-else class="pool-checks__results">
        <h3 class="pool-checks__results-title">{{ $t('pool.duplicateEmailsResultsTitle') }}</h3>
        <b-table :data="results" :mobile-cards="true" class="pool-checks__table">
          <b-table-column v-slot="props" field="email" :label="$t('pool.tableEmail')" width="30%">
            <span class="pool-checks__email" data-cy="pool-checks-email">{{ props.row.email }}</span>
          </b-table-column>
          <b-table-column v-slot="props" field="contacts" :label="$t('pool.duplicateEmailCount')" width="96"
            header-class="has-text-right" cell-class="has-text-right">
            <span class="pool-checks__count">{{ formatCount(props.row.contacts) }}</span>
          </b-table-column>
          <b-table-column v-slot="props" field="departments" :label="$t('pool.tableDepartment')">
            {{ departmentLabel(props.row.departments) }}
          </b-table-column>
          <b-table-column v-slot="props" width="160" :label="$t('pool.tableActions')"
            header-class="has-text-right">
            <div class="pool-checks__actions">
              <b-button v-if="canResolve" type="is-text" class="pool-checks__link pool-checks__link--strong"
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

    <b-modal scroll="keep" :active.sync="resolveVisible" :width="760" has-modal-card
      custom-content-class="pool-resolve-container" :can-cancel="!resolveSubmitting" @close="resetResolve">
      <div class="modal-card pool-resolve">
        <header class="modal-card-head">
          <div class="pool-resolve__heading">
            <h4 class="modal-card-title">{{ $t('pool.resolveTitle') }}</h4>
            <p class="pool-resolve__subtitle">{{ resolveEmail }}</p>
          </div>
        </header>
        <section class="modal-card-body">
          <p class="pool-resolve__help">{{ $t('pool.resolveHelp') }}</p>
          <p v-if="resolveError" class="pool-resolve__error" role="alert" data-cy="pool-resolve-error">
            <b-icon icon="alert-circle-outline" size="is-small" />
            <span>{{ resolveError }}</span>
          </p>
          <p v-if="resolveLoading" class="pool-resolve__state" role="status">
            <b-icon icon="progress-clock" size="is-small" />
            <span>{{ $t('pool.duplicateEmailsLoading') }}</span>
          </p>
          <template v-else-if="resolveContacts.length">
            <fieldset class="pool-resolve__group">
              <legend class="pool-resolve__group-label">
                {{ $t('pool.resolveChooseKeep') }}
                <span class="pool-resolve__separator" aria-hidden="true">·</span>
                <span class="pool-resolve__count">
                  {{ $t('pool.resolveChooseCount', { count: formatCount(resolveContacts.length) }) }}
                </span>
              </legend>
              <div class="pool-resolve__options">
                <label v-for="contact in resolveContacts" :key="contact.id" class="pool-resolve__option"
                  :class="{ 'is-kept': keepContactID === contact.id }">
                  <input v-model="keepContactID" class="pool-resolve__radio-native" type="radio"
                    name="pool-resolve-keep" :value="contact.id"
                    :data-cy="`pool-resolve-keep-${contact.id}`" />
                  <span class="pool-resolve__radio" aria-hidden="true" />
                  <span class="pool-resolve__content">
                    <span class="pool-resolve__top">
                      <strong class="pool-resolve__name">
                        {{ contact.name || $t('pool.contactFallback') }}
                      </strong>
                      <span v-if="contact.customerCode" class="pool-resolve__code">{{ contact.customerCode }}</span>
                      <b-tag :type="statusTagType(contact.status)" class="is-light pool-resolve__status">
                        {{ statusLabel(contact.status) }}
                      </b-tag>
                    </span>
                    <span class="pool-resolve__email">{{ contact.email || '-' }}</span>
                    <span class="pool-resolve__meta">
                      <span class="pool-resolve__meta-item">
                        <span class="pool-resolve__meta-label">{{ $t('pool.tableDepartment') }}</span>
                        <span>{{ contact.allocationDepartment || '-' }}</span>
                      </span>
                      <span v-if="(contact.pools || []).length" class="pool-resolve__meta-item">
                        <span class="pool-resolve__meta-label">{{ $t('pool.resolvePools') }}</span>
                        <span>{{ contact.pools.join('、') }}</span>
                      </span>
                      <span v-if="(contact.allocations || []).length" class="pool-resolve__meta-item">
                        <span class="pool-resolve__meta-label">{{ $t('pool.resolveAllocations') }}</span>
                        <span>{{ contact.allocations.join('、') }}</span>
                      </span>
                    </span>
                    <span v-if="(contact.blockedReasons || []).length || (contact.exclusions || []).length"
                      class="pool-resolve__signals">
                      <b-tag v-for="reason in contact.blockedReasons" :key="reason"
                        type="is-warning" class="is-light">
                        {{ blockedReasonLabel(reason) }}
                      </b-tag>
                      <b-tag v-if="(contact.exclusions || []).length" type="is-warning" class="is-light">
                        {{ $t('pool.resolveExcluded', { count: contact.exclusions.length }) }}
                      </b-tag>
                    </span>
                  </span>
                </label>
              </div>
            </fieldset>
            <p v-if="blockedRemoveContacts.length" class="pool-resolve__blocked" role="alert">
              <b-icon icon="alert-outline" size="is-small" />
              <span>{{ $t('pool.resolveBlockedRemoves', { targets: blockedRemoveLabels }) }}</span>
            </p>
            <p v-if="removeContacts.length > 100" class="pool-resolve__blocked" role="alert">
              <b-icon icon="alert-outline" size="is-small" />
              <span>{{ $t('pool.resolveTooMany', { count: removeContacts.length }) }}</span>
            </p>
            <div v-if="resolveConfirm" ref="resolveConfirmBlock" class="pool-resolve__confirm"
              :class="{ 'is-danger': resolveConfirm === 'delete' }" role="alertdialog"
              :aria-label="resolveConfirmTitle">
              <h5>{{ resolveConfirmTitle }}</h5>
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
          <p v-else class="pool-resolve__state">{{ $t('pool.resolveEmpty') }}</p>
        </section>
        <footer class="modal-card-foot pool-resolve__footer">
          <template v-if="resolveConfirm">
            <b-button ref="resolveCancel" :disabled="resolveSubmitting" @click="resolveConfirm = ''">
              {{ $t('pool.resolveBack') }}
            </b-button>
            <b-button :type="resolveConfirm === 'delete' ? 'is-danger' : 'is-primary'"
              :loading="resolveSubmitting" data-cy="pool-resolve-confirm" @click="submitResolve">
              {{ $t(resolveConfirm === 'delete' ? 'pool.resolveDeleteSubmit' : 'pool.resolveMergeSubmit') }}
            </b-button>
          </template>
          <template v-else>
            <b-button :disabled="resolveSubmitting" @click="resolveVisible = false">
              {{ $t('globals.buttons.cancel') }}
            </b-button>
            <b-button v-if="resolveContacts.length >= 2" type="is-danger" outlined
              :disabled="!canResolveGroup" data-cy="pool-resolve-delete" @click="prepareResolve('delete')">
              {{ $t('pool.resolveDelete') }}
            </b-button>
            <b-button v-if="resolveContacts.length >= 2" type="is-primary" :disabled="!canResolveGroup"
              data-cy="pool-resolve-merge" @click="prepareResolve('merge')">
              {{ $t('pool.resolveMerge') }}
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
      perPage: 5,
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
        organizations: this.formatCount(this.selected.length),
        groups: this.formatCount(this.total),
        contacts: this.formatCount(this.duplicateContacts),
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

    resolveConfirmTitle() {
      return this.$t(this.resolveConfirm === 'delete'
        ? 'pool.resolveDeleteConfirmTitle' : 'pool.resolveMergeConfirmTitle');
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

    statusTagType(status) {
      return {
        active: 'is-success',
        archived: '',
        blocklisted: 'is-danger',
      }[status] || 'is-success';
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

    formatCount(value) {
      return new Intl.NumberFormat(this.$i18n.locale).format(Number(value) || 0);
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
