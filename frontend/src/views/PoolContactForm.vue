<template>
  <form class="pool-contact-form" @submit.prevent="onSubmit">
    <div class="modal-card" style="width: auto;">
      <header class="modal-card-head">
        <p class="modal-card-title">{{ isEditing ? $t('globals.buttons.edit') : $t('pool.formTitle') }}</p>
      </header>
      <section class="modal-card-body">
        <b-field v-if="poolLists.length" :label="$t('pool.tablePoolList')" required>
          <b-select v-model="selectedPoolID" expanded :disabled="isEditing" data-cy="pool-form-list">
            <option v-for="list in poolLists" :key="list.id" :value="list.id">{{ list.name }}</option>
          </b-select>
        </b-field>

        <b-field :label="$t('pool.tableCustomerCode')">
          <b-input v-model.trim="form.customer_code" :disabled="isEditing && nameOnly" data-cy="pool-form-customer-code" />
        </b-field>

        <b-field :label="$t('pool.tableName')">
          <b-input v-model.trim="form.name" data-cy="pool-form-name" />
        </b-field>

        <b-field :label="$t('pool.tableEmail')" required>
          <b-input v-model.trim="form.email" type="email" required :disabled="isEditing && nameOnly"
            data-cy="pool-form-email" @input="scheduleEmailMatch" />
          <div v-if="emailMatch" class="pool-contact-form__email-match" role="status" data-cy="pool-email-match-hint">
            <b-icon icon="alert-outline" size="is-small" />
            <span>{{ $t('pool.emailMatchHint', { departments: emailMatchDepartments, count: emailMatch.count }) }}</span>
          </div>
        </b-field>

        <b-field :label="$t('pool.tableReplyTo')" :message="$t('import.mapReplyToFieldHelp')">
          <b-input v-model.trim="form.reply_to" type="text" :disabled="isEditing && nameOnly" data-cy="pool-form-reply-to" />
        </b-field>

        <b-field :label="$t('pool.tableDepartment')"
          :message="$t('pool.formDepartmentHelp')">
          <b-input v-model.trim="form.allocation_department" list="pool-form-organizations"
            :disabled="isEditing && nameOnly" data-cy="pool-form-department" />
          <datalist id="pool-form-organizations">
            <option v-for="organization in organizations" :key="organization.id" :value="organization.name" />
          </datalist>
        </b-field>
      </section>
      <footer class="modal-card-foot has-text-right">
        <b-button @click="$parent.close()">
          {{ $t('globals.buttons.cancel') }}
        </b-button>
        <b-button native-type="submit" type="is-primary" :loading="loading"
          :disabled="!targetPoolID || (!nameOnly && !form.email)"
          data-cy="btn-save-pool-contact">
          {{ $t('globals.buttons.save') }}
        </b-button>
      </footer>
    </div>
  </form>
</template>

<script>
import Vue from 'vue';

export default Vue.extend({
  name: 'PoolContactForm',

  props: {
    poolListID: { type: Number, default: 0 },
    poolLists: { type: Array, default: () => [] },
    contact: { type: Object, default: null },
    isEditing: { type: Boolean, default: false },
    nameOnly: { type: Boolean, default: false },
  },

  data() {
    return {
      loading: false,
      organizations: [],
      selectedPoolID: this.poolLists.length ? this.poolLists[0].id : 0,
      emailMatch: null,
      emailMatchSerial: 0,
      emailMatchTimer: null,
      form: {
        customer_code: '',
        name: '',
        email: '',
        reply_to: '',
        allocation_department: '',
      },
    };
  },

  computed: {
    targetPoolID() {
      return this.poolListID || Number(this.selectedPoolID);
    },

    emailMatchDepartments() {
      if (!this.emailMatch) return '';
      const labels = (this.emailMatch.departments || []).map(
        (department) => department || this.$t('pool.unassignedDepartment'),
      );
      return labels.join('、') || '-';
    },
  },

  mounted() {
    if (!this.nameOnly && this.$can('pools:delivery_manage', 'pools:allocation_platform_manage')) {
      const params = this.$can('pools:allocation_platform_manage') ? { purpose: 'allocations' } : {};
      this.$api.getPoolOrganizations(params).then((rows) => {
        this.organizations = rows || [];
      }).catch(() => this.$utils.toast(this.$t('pool.organizationLoadFailed'), 'is-danger'));
    }
  },

  beforeDestroy() {
    clearTimeout(this.emailMatchTimer);
  },

  watch: {
    contact: {
      immediate: true,
      handler(contact) {
        if (!contact) {
          this.form = {
            customer_code: '',
            name: '',
            email: '',
            reply_to: '',
            allocation_department: '',
          };
          this.selectedPoolID = this.poolLists.length ? this.poolLists[0].id : this.poolListID;
          this.scheduleEmailMatch();
          return;
        }
        this.form = {
          customer_code: contact.customerCode || contact.customer_code || '',
          name: contact.name || '',
          email: contact.email || '',
          reply_to: contact.replyTo || contact.reply_to || '',
          allocation_department: contact.allocationDepartment || contact.allocation_department || '',
        };
        this.selectedPoolID = Number(contact.poolId || contact.pool_id || this.selectedPoolID || 0);
        this.scheduleEmailMatch();
      },
    },
    poolLists(lists) {
      if (!this.selectedPoolID && lists.length) {
        this.selectedPoolID = lists[0].id;
      }
    },
  },

  methods: {
    // Discloses only departments and a count; the save path never blocks on it.
    scheduleEmailMatch() {
      clearTimeout(this.emailMatchTimer);
      this.emailMatchSerial += 1;
      const serial = this.emailMatchSerial;
      this.emailMatch = null;
      const email = (this.form.email || '').trim();
      if (this.nameOnly || !email || !email.includes('@') || email.includes('*')) {
        return;
      }
      this.emailMatchTimer = setTimeout(() => {
        this.$api.getPoolContactEmailMatches({
          email,
          exclude_contact_id: this.isEditing && this.contact ? this.contact.id : undefined,
        }).then((result) => {
          if (serial !== this.emailMatchSerial) return;
          if (result && Number(result.count) > 0) {
            this.emailMatch = result;
          }
        }).catch(() => {});
      }, 400);
    },

    // Rejects only what the server is guaranteed to reject as well: non-ASCII,
    // quotes and anything but one "@". Full validation and normalization stay
    // server-side; its 400 is shown with the localized message below.
    validReplyTo(value) {
      if (!value) return true;
      const parts = value.split(/[,;，；]/).map((part) => part.trim()).filter(Boolean);
      return parts.length > 0 && parts.every((part) => /^[\x21-\x7e]+$/.test(part)
        && !/[<>"]/.test(part) && part.split('@').length === 2);
    },

    onSubmit() {
      if (!this.targetPoolID || (!this.nameOnly && !this.form.email)) {
        return;
      }
      // Name-only editors never change the routing list; the server keeps the
      // stored value, including legacy rows the current rule would reject.
      if (!this.nameOnly && !this.validReplyTo(this.form.reply_to)) {
        this.$utils.toast(this.$t('import.poolIssueInvalidReplyTo'), 'is-danger');
        return;
      }
      this.loading = true;
      const config = { disableToast: true };
      const request = this.isEditing
        ? this.$api.updatePoolContact(this.targetPoolID, this.contact.id, this.form, config)
        : this.$api.createPoolContact(this.targetPoolID, this.form, config);
      request.then(() => {
        this.$utils.toast(this.$t(this.isEditing ? 'globals.messages.updated' : 'pool.toastContactCreated', {
          name: this.form.name || this.form.email,
        }));
        this.$emit('finished');
        this.$parent.close();
      }).catch((err) => {
        const status = err && err.response && err.response.status;
        const message = (err && err.response && err.response.data && err.response.data.message) || err.toString();
        // The interceptor already redirects invalid sessions without a toast.
        if ((status === 401 || status === 403) && message.toLowerCase().includes('invalid session')) {
          return;
        }
        this.$utils.toast(message.toLowerCase().includes('reply_to')
          ? this.$t('import.poolIssueInvalidReplyTo') : message, 'is-danger');
      }).finally(() => {
        this.loading = false;
      });
    },
  },
});
</script>

<style lang="scss" scoped>
.pool-contact-form__email-match {
  display: flex;
  align-items: flex-start;
  gap: var(--lm-space-2);
  margin-top: var(--lm-space-2);
  padding: var(--lm-space-2) var(--lm-space-3);
  border-left: 3px solid var(--lm-color-warning);
  border-radius: var(--lm-radius-sm);
  background: color-mix(in srgb, var(--lm-color-warning) 7%, var(--lm-color-surface));
  color: var(--lm-color-text);
  font-size: 13px;
  line-height: 1.5;
}

.pool-contact-form__email-match .icon {
  flex: none;
  margin-top: 2px;
  color: var(--lm-color-warning);
}
</style>
