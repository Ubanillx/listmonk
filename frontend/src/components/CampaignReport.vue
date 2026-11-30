<template>
  <section class="campaign-report">
    <div class="columns is-vcentered">
      <div class="column is-8">
        <div class="notification is-info" v-if="trackingDisabled">
          {{ $t('analytics.trackingDisabled') }}
        </div>
        <div class="notification is-info" v-else-if="!serverConfig.privacy.individual_tracking">
          {{ $t('analytics.nonIndividualTracking') }}
        </div>
      </div>
      <div class="column is-4">
        <form @submit.prevent="onDateSubmit">
          <div class="columns">
            <div class="column is-6">
              <b-field :label="$t('analytics.fromDate')" label-position="on-border">
                <b-datetimepicker
                  v-model="filters.from"
                  icon="calendar-clock"
                  :timepicker="{ hourFormat: '24' }"
                  :datetime-formatter="formatDateTime" :datetime-parser="$utils.parseDateTime"
                />
              </b-field>
            </div>
            <div class="column is-6">
              <b-field :label="$t('analytics.toDate')" label-position="on-border">
                <b-datetimepicker
                  v-model="filters.to"
                  icon="calendar-clock"
                  :timepicker="{ hourFormat: '24' }"
                  :datetime-formatter="formatDateTime" :datetime-parser="$utils.parseDateTime"
                />
              </b-field>
            </div>
          </div>
          <b-button native-type="submit" type="is-primary" icon-left="magnify" size="is-small" expanded>
            {{ $t('analytics.refreshReport') }}
          </b-button>
        </form>
      </div>
    </div>

    <div class="columns is-multiline report-cards">
      <div class="column is-4-tablet is-3-desktop" v-for="card in summaryCards" :key="card.key">
        <div class="box has-text-centered">
          <p class="heading">{{ card.label }}</p>
          <p class="title is-5">{{ card.value }}</p>
        </div>
      </div>
    </div>

    <section class="report-section">
      <div class="columns is-vcentered">
        <div class="column">
          <h4 class="title is-5">{{ $t('analytics.breakdown') }}</h4>
        </div>
      </div>

      <div v-if="loading.summary" class="has-text-grey has-text-centered p-5">
        <b-loading :active="loading.summary" :is-full-page="false" />
      </div>
      <div v-else-if="breakdownChartData" class="columns is-variable is-6 breakdown-section">
        <div class="column is-5-tablet is-4-desktop">
          <div class="breakdown-chart">
            <chart type="pie" :data="breakdownChartData" />
          </div>
        </div>
        <div class="column is-7-tablet is-8-desktop">
          <div class="breakdown-legend">
            <div v-for="item in breakdownItems" :key="item.key" class="breakdown-item">
              <div class="breakdown-item-main">
                <span class="breakdown-swatch" :style="{ backgroundColor: item.color }" />
                <span class="breakdown-label">{{ item.label }}</span>
              </div>
              <div class="breakdown-item-meta">
                <strong>{{ $utils.niceNumber(item.value) }}</strong>
                <span>{{ formatPercent(item.percentage) }}</span>
              </div>
            </div>
          </div>
        </div>
      </div>
      <p v-else class="has-text-grey has-text-centered py-5" data-cy="breakdown-empty">
        {{ $t('analytics.breakdownUnavailable') }}
      </p>
    </section>

    <section class="report-section">
      <div class="columns is-vcentered">
        <div class="column">
          <h4 class="title is-5">{{ $t('analytics.trends') }}</h4>
        </div>
      </div>

      <div v-if="trackingDisabled" class="notification is-light">
        {{ $t('analytics.trackingChartsUnavailable') }}
      </div>
      <div v-else-if="chartData">
        <chart :key="chartVersion" type="line" :data="chartData" />
      </div>
      <div v-else class="has-text-grey has-text-centered p-5">
        <b-loading :active="loading.series" :is-full-page="false" />
      </div>
    </section>

    <campaign-geo-heatmap
      v-if="active && geoRefreshToken > 0 && !trackingDisabled"
      :campaign-id="campaign.id"
      :params="reportParams()"
      :refresh-token="geoRefreshToken"
    />

    <section class="report-section">
      <div class="columns is-vcentered">
        <div class="column">
          <h4 class="title is-5">{{ $t('analytics.links') }}</h4>
        </div>
        <div class="column is-narrow" v-if="activeLinkLabel">
          <b-tag type="is-info" closable @close="clearLinkFilter">
            {{ activeLinkLabel }}
          </b-tag>
        </div>
      </div>

      <div v-if="trackingDisabled" class="notification is-light">
        {{ $t('analytics.trackingChartsUnavailable') }}
      </div>
      <div v-else-if="loading.links" class="has-text-grey has-text-centered p-5">
        <b-loading :active="loading.links" :is-full-page="false" />
      </div>
      <template v-else>
        <div v-for="group in links" :key="group.category" class="link-category">
          <div class="link-category-header">
            <span class="link-category-title">{{ linkCategoryLabel(group.category) }}</span>
            <span class="link-category-meta">
              {{ $t('analytics.totalClicks') }} <strong>{{ group.totalClicks }}</strong>
              <template v-if="individualTracking">
                · {{ $t('analytics.uniqueClicks') }} <strong>{{ formatMetric(group.uniqueClickers) }}</strong>
              </template>
            </span>
          </div>
          <b-table v-if="group.links.length" :data="group.links" hoverable>
            <b-table-column v-slot="props" field="url" :label="$t('globals.terms.url')">
              <a href="#" @click.prevent="applyLinkFilter(props.row, group.category)">
                {{ props.row.url || linkCategoryLabel(group.category) }}
              </a>
            </b-table-column>
            <b-table-column v-slot="props" field="totalClicks" :label="$t('analytics.totalClicks')" numeric>
              {{ props.row.totalClicks }}
            </b-table-column>
            <b-table-column v-slot="props" field="uniqueClickers" :label="$t('analytics.uniqueClicks')" numeric>
              {{ formatMetric(props.row.uniqueClickers) }}
            </b-table-column>
            <b-table-column v-slot="props" field="uniqueClickRate" :label="$t('analytics.uniqueClickRate')" numeric>
              {{ formatRate(props.row.uniqueClickRate) }}
            </b-table-column>
          </b-table>
        </div>
      </template>
    </section>

    <section class="report-section">
      <div class="columns is-vcentered">
        <div class="column">
          <h4 class="title is-5">{{ $t('analytics.recipients') }}</h4>
        </div>
      </div>

      <div v-if="!serverConfig.privacy.individual_tracking" class="notification is-light">
        {{ $t('analytics.nonIndividualTracking') }}
      </div>
      <div v-else-if="trackingDisabled" class="notification is-light">
        {{ $t('analytics.recipientDetailsUnavailable') }}
      </div>
      <div v-else-if="!canReadCustomers" class="notification is-light">
        {{ $t('analytics.recipientPermission') }}
      </div>
      <div v-else>
        <div class="columns is-multiline recipient-filters">
          <div class="column is-4">
            <b-field :label="$t('globals.buttons.search')" label-position="on-border" class="lm-search-field">
              <b-input v-model="filters.search" :placeholder="$t('analytics.recipientSearch')" icon="magnify" />
            </b-field>
          </div>
          <div class="column is-2">
            <b-field :label="$t('analytics.hasOpened')" label-position="on-border">
              <b-select v-model="filters.opened" expanded>
                <option value="all">{{ $t('analytics.filterAll') }}</option>
                <option value="yes">{{ $t('analytics.filterYes') }}</option>
                <option value="no">{{ $t('analytics.filterNo') }}</option>
              </b-select>
            </b-field>
          </div>
          <div class="column is-2">
            <b-field :label="$t('analytics.hasClicked')" label-position="on-border">
              <b-select v-model="filters.clicked" expanded>
                <option value="all">{{ $t('analytics.filterAll') }}</option>
                <option value="yes">{{ $t('analytics.filterYes') }}</option>
                <option value="no">{{ $t('analytics.filterNo') }}</option>
              </b-select>
            </b-field>
          </div>
          <div class="column is-2">
            <b-field :label="$t('globals.terms.bounces')" label-position="on-border">
              <b-select v-model="filters.bounced" expanded>
                <option value="all">{{ $t('analytics.filterAll') }}</option>
                <option value="yes">{{ $t('analytics.filterYes') }}</option>
                <option value="no">{{ $t('analytics.filterNo') }}</option>
              </b-select>
            </b-field>
          </div>
          <div class="column is-2 recipient-filter-action-column">
            <b-field class="recipient-filter-action">
              <b-button type="is-primary" icon-left="magnify" expanded @click="applyRecipientFilters">
                {{ $t('analytics.applyFilters') }}
              </b-button>
            </b-field>
          </div>
        </div>

        <paginated-table
          :data="recipients.results || []"
          :loading="loading.recipients"
          hoverable
          paginated
          backend-pagination
          backend-sorting
          pagination-position="both"
          @page-change="onRecipientPageChange"
          @per-page-change="onRecipientPerPageChange"
          @sort="onRecipientSort"
          :current-page="recipientQuery.page"
          :per-page="recipients.perPage || recipientQuery.perPage"
          :total="recipients.total || 0"
        >
          <b-table-column v-slot="props" field="email" :label="$t('customers.email')" sortable>
            <span v-if="props.row.poolContactId">{{ props.row.email }}</span>
            <router-link v-else :to="{ name: 'customer', params: { id: props.row.customerId } }">
              {{ props.row.email }}
            </router-link>
            <p class="is-size-7 has-text-grey">{{ props.row.name }}</p>
          </b-table-column>

          <b-table-column v-slot="props" field="view_count" :label="$t('campaigns.views')" sortable numeric>
            <b-tag :type="props.row.viewCount > 0 ? 'is-success' : 'is-light'">
              {{ props.row.viewCount }}
            </b-tag>
          </b-table-column>

          <b-table-column v-slot="props" field="click_count" :label="$t('campaigns.clicks')" sortable numeric>
            <b-tag :type="props.row.clickCount > 0 ? 'is-info' : 'is-light'">
              {{ props.row.clickCount }}
            </b-tag>
          </b-table-column>

          <b-table-column v-slot="props" field="bounce_count" :label="$t('globals.terms.bounces')" numeric>
            <b-tag :type="props.row.bounceCount > 0 ? 'is-danger' : 'is-light'">
              {{ props.row.bounceCount }}
            </b-tag>
          </b-table-column>

          <b-table-column v-slot="props" field="last_engaged_at" :label="$t('analytics.lastEngagedAt')" sortable>
            {{ props.row.lastEngagedAt ? $utils.niceDate(props.row.lastEngagedAt, true) : '—' }}
          </b-table-column>

          <b-table-column v-slot="props" field="lastLinkUrl" :label="$t('analytics.lastClickedLink')">
            <a v-if="props.row.lastLinkUrl" :href="props.row.lastLinkUrl" target="_blank" rel="noopener noreferrer">
              {{ props.row.lastLinkUrl }}
            </a>
            <span v-else>—</span>
          </b-table-column>
        </paginated-table>
      </div>
    </section>
  </section>
</template>

<script>
import Vue from 'vue';
import { mapState } from 'vuex';
import dayjs from 'dayjs';
import Chart from './Chart.vue';
import { now, parse, zone } from '../time';

const chartColors = {
  views: '#0055d4',
  clicks: '#0f9d58',
  bounces: '#d9534f',
};

const breakdownColors = {
  clicked: '#0f9d58',
  openedOnly: '#4f8ef7',
  unopened: '#f5a623',
  bounced: '#d9534f',
};

export default Vue.extend({
  name: 'CampaignReport',

  components: {
    Chart,
    CampaignGeoHeatmap: () => import('./CampaignGeoHeatmap.vue'),
  },

  props: {
    campaign: {
      type: Object,
      required: true,
    },
    active: {
      type: Boolean,
      default: false,
    },
  },

  data() {
    return {
      initialized: false,
      chartVersion: 0,
      geoRefreshToken: 0,
      loading: {
        summary: false,
        series: false,
        links: false,
        recipients: false,
      },
      summary: {
        sent: 0,
        bounced: 0,
        viewsTotal: 0,
        clicksTotal: 0,
        uniqueViewers: null,
        uniqueClickers: null,
        openRate: null,
        clickRate: null,
        ctor: null,
      },
      series: {
        views: [],
        clicks: [],
        bounces: [],
      },
      chartData: null,
      links: [],
      recipients: {
        results: [],
        total: 0,
        perPage: 20,
      },
      filters: {
        from: null,
        to: null,
        search: '',
        opened: 'all',
        clicked: 'all',
        bounced: 'all',
        linkID: 0,
        linkCategory: '',
      },
      recipientQuery: {
        page: 1,
        perPage: 20,
        sortBy: 'last_engaged_at',
        order: 'desc',
      },
    };
  },

  computed: {
    ...mapState(['serverConfig']),

    trackingDisabled() {
      return this.serverConfig.privacy.disable_tracking;
    },

    individualTracking() {
      return this.serverConfig.privacy.individual_tracking;
    },

    canReadCustomers() {
      return this.$canReadCampaignRecipients(this.campaign);
    },

    canShowRecipients() {
      return !this.trackingDisabled && this.serverConfig.privacy.individual_tracking && this.canReadCustomers;
    },

    summaryCards() {
      return [
        { key: 'sent', label: this.$t('campaigns.sent'), value: this.summary.sent ?? 0 },
        { key: 'bounced', label: this.$t('globals.terms.bounces'), value: this.summary.bounced ?? 0 },
        { key: 'uniqueViewers', label: this.$t('analytics.uniqueOpens'), value: this.formatMetric(this.summary.uniqueViewers) },
        { key: 'uniqueClickers', label: this.$t('analytics.uniqueClicks'), value: this.formatMetric(this.summary.uniqueClickers) },
        { key: 'openRate', label: this.$t('analytics.openRate'), value: this.formatRate(this.summary.openRate) },
        { key: 'clickRate', label: this.$t('analytics.clickRate'), value: this.formatRate(this.summary.clickRate) },
        { key: 'ctor', label: this.$t('analytics.ctor'), value: this.formatRate(this.summary.ctor) },
      ];
    },

    breakdownItems() {
      if (this.trackingDisabled) {
        return [];
      }

      const sent = Math.max(this.summary.sent ?? 0, 0);
      const bounced = Math.min(Math.max(this.summary.bounced ?? 0, 0), sent);
      const { uniqueViewers, uniqueClickers } = this.summary;
      if (uniqueViewers === null || typeof uniqueViewers === 'undefined'
        || uniqueClickers === null || typeof uniqueClickers === 'undefined'
        || sent === 0) {
        return [];
      }

      const deliveredBase = Math.max(sent - bounced, 0);
      const clicked = Math.min(Math.max(uniqueClickers, 0), deliveredBase);
      const opened = Math.min(Math.max(uniqueViewers, 0), deliveredBase);
      const openedOnly = Math.max(opened - clicked, 0);
      const unopened = Math.max(deliveredBase - opened, 0);
      const total = clicked + openedOnly + unopened + bounced;

      return [
        {
          key: 'clicked',
          label: this.$t('analytics.breakdownClicked'),
          value: clicked,
          color: breakdownColors.clicked,
          percentage: total > 0 ? (clicked / total) * 100 : 0,
        },
        {
          key: 'openedOnly',
          label: this.$t('analytics.breakdownOpenedOnly'),
          value: openedOnly,
          color: breakdownColors.openedOnly,
          percentage: total > 0 ? (openedOnly / total) * 100 : 0,
        },
        {
          key: 'unopened',
          label: this.$t('analytics.breakdownUnopened'),
          value: unopened,
          color: breakdownColors.unopened,
          percentage: total > 0 ? (unopened / total) * 100 : 0,
        },
        {
          key: 'bounced',
          label: this.$t('analytics.breakdownBounced'),
          value: bounced,
          color: breakdownColors.bounced,
          percentage: total > 0 ? (bounced / total) * 100 : 0,
        },
      ].filter((item) => item.value > 0);
    },

    breakdownChartData() {
      if (this.breakdownItems.length === 0) {
        return null;
      }

      return {
        labels: this.breakdownItems.map((item) => item.label),
        datasets: [{
          data: this.breakdownItems.map((item) => item.value),
          backgroundColor: this.breakdownItems.map((item) => item.color),
          borderWidth: 6,
        }],
      };
    },

    activeLinkLabel() {
      if (this.filters.linkCategory) {
        return this.linkCategoryLabel(this.filters.linkCategory);
      }
      if (!this.filters.linkID) {
        return '';
      }

      const row = this.links
        .flatMap((group) => group.links)
        .find((item) => item.linkId === this.filters.linkID);
      return row ? (row.url || this.linkCategoryLabel(row.category)) : '';
    },
  },

  watch: {
    active(val) {
      if (val) {
        this.ensureLoaded();
      }
    },

    'campaign.id': function onCampaignChange() {
      this.initialized = false;
      this.chartData = null;
      this.resetFilters();
      if (this.active) {
        this.ensureLoaded();
      }
    },
  },

  mounted() {
    if (this.active) {
      this.ensureLoaded();
    }
  },

  methods: {
    ensureLoaded() {
      if (!this.campaign || !this.campaign.id) {
        return;
      }

      if (!this.initialized) {
        this.resetFilters();
        this.initialized = true;
      }

      this.refreshReport();
    },

    resetFilters() {
      const from = this.campaign.startedAt || this.campaign.createdAt;
      const to = this.campaign.status === 'finished' && this.campaign.updatedAt
        ? this.campaign.updatedAt
        : now().toDate();

      this.filters.from = this.$route.query.from
        ? dayjs.unix(Number(this.$route.query.from)).tz(zone()).toDate() : parse(from).toDate();
      this.filters.to = this.$route.query.to
        ? dayjs.unix(Number(this.$route.query.to)).tz(zone()).toDate() : parse(to).toDate();
      this.filters.search = '';
      this.filters.opened = 'all';
      this.filters.clicked = 'all';
      this.filters.bounced = 'all';
      this.filters.linkID = 0;
      this.filters.linkCategory = '';
      this.recipientQuery.page = 1;
      this.recipientQuery.sortBy = 'last_engaged_at';
      this.recipientQuery.order = 'desc';
    },

    reportParams() {
      return {
        from: this.filters.from,
        to: this.filters.to,
      };
    },

    recipientParams() {
      return {
        ...this.reportParams(),
        search: this.filters.search,
        opened: this.filters.opened,
        clicked: this.filters.clicked,
        bounced: this.filters.bounced,
        link_id: this.filters.linkID,
        ...(this.filters.linkCategory ? { link_category: this.filters.linkCategory } : {}),
        page: this.recipientQuery.page,
        per_page: this.recipientQuery.perPage,
        sort_by: this.recipientQuery.sortBy,
        order: this.recipientQuery.order,
      };
    },

    formatDateTime(value) {
      return this.$utils.niceDate(value, true);
    },

    formatMetric(value) {
      if (value === null || typeof value === 'undefined' || this.trackingDisabled) {
        return '—';
      }
      return this.$utils.niceNumber(value);
    },

    formatRate(value) {
      if (value === null || typeof value === 'undefined' || this.trackingDisabled) {
        return '—';
      }
      return `${value.toFixed(2)}%`;
    },

    formatPercent(value) {
      return `${value.toFixed(1)}%`;
    },

    buildChartData(series) {
      const mkDataset = (label, data, color) => ({
        label,
        data: (data || []).map((item) => ({
          x: this.formatDateTime(item.timestamp),
          y: item.count,
        })),
        borderColor: color,
        backgroundColor: color,
        borderWidth: 2,
        pointBorderWidth: 0.5,
      });

      return {
        datasets: [
          mkDataset(this.$t('campaigns.views'), series.views, chartColors.views),
          mkDataset(this.$t('campaigns.clicks'), series.clicks, chartColors.clicks),
          mkDataset(this.$t('globals.terms.bounces'), series.bounces, chartColors.bounces),
        ],
      };
    },

    refreshReport() {
      this.loadSummary();
      if (this.trackingDisabled) {
        this.chartData = null;
        this.links = [];
        this.recipients = { results: [], total: 0, perPage: this.recipientQuery.perPage };
        return;
      }

      this.geoRefreshToken += 1;
      this.loadSeries();
      this.loadLinks();
      if (this.canShowRecipients) {
        this.loadRecipients();
      }
    },

    loadSummary() {
      this.loading.summary = true;
      this.$api.getCampaignReportSummary(this.campaign.id, this.reportParams()).then((data) => {
        this.summary = data;
      }).finally(() => {
        this.loading.summary = false;
      });
    },

    loadSeries() {
      this.loading.series = true;
      this.$api.getCampaignReportSeries(this.campaign.id, this.reportParams()).then((data) => {
        this.series = data;
        this.chartData = this.buildChartData(data);
        this.chartVersion += 1;
      }).finally(() => {
        this.loading.series = false;
      });
    },

    loadLinks() {
      this.loading.links = true;
      this.$api.getCampaignReportLinks(this.campaign.id, this.reportParams()).then((data) => {
        this.links = (data && data.categories) || [];
      }).finally(() => {
        this.loading.links = false;
      });
    },

    loadRecipients() {
      this.loading.recipients = true;
      this.$api.getCampaignReportRecipients(this.campaign.id, this.recipientParams()).then((data) => {
        this.recipients = data;
      }).finally(() => {
        this.loading.recipients = false;
      });
    },

    onDateSubmit() {
      this.recipientQuery.page = 1;
      this.refreshReport();
    },

    applyLinkFilter(row, category) {
      if (row.linkId > 0) {
        this.filters.linkID = row.linkId;
        this.filters.linkCategory = '';
      } else {
        this.filters.linkID = 0;
        this.filters.linkCategory = category || row.category || '';
      }
      this.recipientQuery.page = 1;
      if (this.canShowRecipients) {
        this.loadRecipients();
      }
    },

    clearLinkFilter() {
      this.filters.linkID = 0;
      this.filters.linkCategory = '';
      this.recipientQuery.page = 1;
      if (this.canShowRecipients) {
        this.loadRecipients();
      }
    },

    linkCategoryLabel(category) {
      const keys = {
        link: 'analytics.linkCategoryWebsite',
        attachment: 'analytics.linkCategoryAttachment',
        unsubscribe: 'analytics.linkCategoryUnsubscribe',
      };
      return this.$t(keys[category] || keys.link);
    },

    applyRecipientFilters() {
      this.recipientQuery.page = 1;
      this.loadRecipients();
    },

    onRecipientPerPageChange(size) {
      this.recipientQuery.perPage = size;
      this.onRecipientPageChange(1);
    },

    onRecipientPageChange(page) {
      this.recipientQuery.page = page;
      this.loadRecipients();
    },

    onRecipientSort(field, order) {
      const fields = {
        email: 'email',
        view_count: 'view_count',
        click_count: 'click_count',
        last_engaged_at: 'last_engaged_at',
      };

      this.recipientQuery.sortBy = fields[field] || 'last_engaged_at';
      this.recipientQuery.order = order;
      this.loadRecipients();
    },
  },
});
</script>

<style scoped>
.report-section {
  margin-top: 2rem;
}

.link-category + .link-category {
  margin-top: 1.5rem;
}

.link-category-header {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 1rem;
  margin-bottom: 0.5rem;
}

.link-category-title {
  font-weight: 600;
}

.link-category-meta {
  color: #7a7a7a;
  font-size: 0.85rem;
}

.report-cards .box {
  min-height: 110px;
}

.recipient-filter-action-column {
  display: flex;
  align-items: flex-end;
}

.recipient-filter-action {
  width: 100%;
  margin-bottom: 0.75rem;
}

.breakdown-section {
  align-items: center;
}

.breakdown-chart {
  position: relative;
  min-height: 280px;
}

.breakdown-chart :deep(canvas) {
  height: 280px;
  max-width: 100%;
}

.breakdown-chart-empty :deep(canvas) {
  opacity: 0.75;
}

.breakdown-legend {
  display: grid;
  gap: 0.9rem;
}

.breakdown-empty-copy {
  display: flex;
  flex-direction: column;
  justify-content: center;
  min-height: 280px;
  padding: 1.25rem 1.5rem;
  border: 1px dashed #d7dce4;
  border-radius: 12px;
  background: #fbfcfe;
  color: #6b7280;
}

.breakdown-empty-copy .title {
  margin-bottom: 0.75rem;
  color: #374151;
}

.breakdown-empty-copy p {
  margin: 0;
  line-height: 1.7;
}

.breakdown-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 1rem;
  padding: 0.85rem 1rem;
  border: 1px solid #e8ecf2;
  border-radius: 12px;
  background: #fbfcfe;
}

.breakdown-item-main {
  display: flex;
  align-items: center;
  gap: 0.75rem;
}

.breakdown-swatch {
  width: 0.9rem;
  height: 0.9rem;
  border-radius: 999px;
  flex: 0 0 auto;
}

.breakdown-label {
  font-weight: 600;
}

.breakdown-item-meta {
  display: flex;
  align-items: baseline;
  gap: 0.75rem;
  color: #6b7280;
}

@media (max-width: 768px) {
  .recipient-filter-action-column {
    display: block;
  }

  .recipient-filter-action {
    margin-bottom: 0;
  }

  .breakdown-item {
    align-items: flex-start;
    flex-direction: column;
  }

  .breakdown-item-meta {
    width: 100%;
    justify-content: space-between;
  }

  .breakdown-empty-copy {
    min-height: auto;
  }
}
</style>
