# API / Campaigns

## Campaign attachment section language (2026-11-26)

`POST /api/campaigns`, `PUT /api/campaigns/{id}` and campaign test sends accept `attachment_lang`: one of `en` (default), `zh-CN`, `zh-TW`, `es`, `fr`, `de`, `pt`, `it`, `ru`, `ja`, `ko`. The language is a campaign-level manual choice: every recipient sees it, and it is not detected from customer attributes. Regional spellings such as `en-US`, `zh_HK` or `pt-BR` are normalized to the canonical code; any other value, including the removed `auto` mode, returns HTTP 400. Responses and clones expose `attachment_lang`.

Preview POSTs accept the same form field and reject unsupported values with HTTP 400. If omitted, a saved preview uses the campaign's language, and a new draft preview uses English. GET previews only use the saved value. Updates and test sends preserve the saved language when the field is omitted. A test send that omits `template_id` uses both the saved template's body and its media.

## Campaign preview attachments (2026-11-25)

Campaign previews use the same attachment layout as delivery. Unreferenced attached images appear as `<img>`; the first unreferenced non-image file gets the cover and the rest appear as compact rows. The section follows the campaign content inside the email column, before the template footer. A standalone HTML email without a discernible column uses its HTML body. Preview labels follow the campaign's `attachment_lang` (English by default). The preview uses the site-relative protected library URL `/api/media/file/{id}/{filename}` in place of the per-recipient `/email-media/` link (relative so the admin UI can inline it whatever origin `app.root_url` names), issues no delivery token and reads no blob.

`POST /api/campaigns/{id}/preview` and `POST /api/campaigns/preview` accept an optional `media` form field: a JSON array of up to 200 media IDs such as `[12,15]`. When present (including `[]`) it replaces the campaign's saved `campaign_media` for that render, so unsaved attachment changes in the editor appear immediately. When omitted, the saved set is used. The selected template's `template_media` is always included, matching delivery. `GET /api/campaigns/{id}/preview` renders the saved set; a `media` query parameter is ignored. Saved campaign/template attachments follow their read rules; an unsaved `media` ID outside those associations also requires the `media:get` permission and, for a personal API key, the `media:read` scope. Unreadable or out-of-workspace media is skipped, and malformed, `null` or oversized lists return HTTP 400.

## Unsaved campaign preview and render validation (2026-11-20)

`POST /api/campaigns/preview` renders an unsaved campaign without persisting anything. It accepts form fields `template_id`, `content_type`, `body`, and `auto_track_links`; `media` and `attachment_lang` were added later (see the 2026-11-25 sections above). The selected template must be readable in the active workspace, and the caller needs campaign management permission plus a `campaigns:write` API key scope. The response is the rendered HTML with the sandbox CSP header, or plain text when `content_type=plain`. Compile and render failures return HTTP 400 with the `templates.errorCompiling` / `templates.errorRendering` message. Saved campaigns keep using `GET|POST /api/campaigns/{id}/preview`, which remains read-only (`campaigns:read`).

`POST /api/campaigns` and `PUT /api/campaigns/{id}` now compile and render the campaign against a sample customer before saving. `PUT /api/campaigns/{id}/status` to `scheduled` or `running` renders first, using the same default-template fallback as the sender. Broken template expressions are rejected with HTTP 400 instead of failing per recipient during delivery. In this fork the campaign render context is `*manager.CampaignMessage` with the `.Campaign` and `.Customer` fields; legacy upstream `.Subscriber.*` expressions fail validation.

## 营销活动分组统计（v6.69.0，2026-10-30）

采用 B 方案，将列表分为营销活动、发送情况、客户互动、发送错误、退订相关人数；归属、受众及状态集中在活动信息，日期位于进度下方。错误列仅显示「有发送错误 / 无发送错误」，沿用原明细权限及历史诊断，不展示累计尝试数。退订区域分别展示点击人数和确认人数，两项分别按收件人去重，允许同一客户同时计入两项；零值显示 0，不改变订阅状态。

只读 `campaign_delivery_counts` 视图按当前工作区有效快照汇总 `delivery_total/delivery_sent/delivery_pending/delivery_unavailable`，列表、详情、运行轮询共用，页面不逐活动调用概览。sent=已发送，pending/queued/deferred=待发送，failed/cancelled=无法发送（含重试耗尽、退订和失效取消）；暂时失败仍可重试者在待发送内。三类之和等于有效快照目标，不使用 `send_errors` 或目标减法猜失败人数。无快照时沿用持久目标/成功数，无法发送为 0；删除、转移或工作区失效的历史快照不推断补齐，因此当前范围目标可能与旧 `to_send` 不同。旧发送器视图 `campaign_send_counts`、调度、重试和所有状态均不变，迁移只安装视图。仍在运行的另一活动不会阻止已结束活动刷新持久统计。原型仅保留在 `codex/prototype-campaign-stats`（`d08a1093`），正式分支从 master 独立实现。

回归：`cmd/campaign_delivery_counts_test.go`（真实 PostgreSQL、混合受众、全组织、重试成功、无快照、工作区有效性、新装升级幂等）及 `frontend/cypress/e2e/campaign-stats-grouped.cy.js`（布局、运行刷新、错误/退订明细、手机边界）。

## Confirmed unsubscribe recipients

Since v6.66.0, campaign list/detail responses and `GET /api/campaigns/running/stats` include the read-only integer `unsubscribes`. It counts distinct recipients who confirmed an unsubscribe through that campaign's public email link (including One-Click POST). Opening the GET landing page alone does not count. Repeated or concurrent confirmations count once per campaign, recipient type, and recipient ID. Removing a subscription on the preferences page counts only when the removed list belongs to this campaign; editing profile details alone does not count. Administrative unsubscribe, bounce processing, and reply/AI blocklisting do not create these events.

New and cloned campaigns start at zero. Confirmed counts survive recipient deletion, pauses, resumes, and restarts; deleting the campaign removes its events. Public-pool unsubscribe affects only the source organization and preserves already-sent delivery history. The original `bounces` field and bounce APIs remain available.

Since v6.68.0, the same responses also include `unsubscribe_clicks`: distinct identifiable recipients who clicked a tracked unsubscribe URL. The URL must match the configured site root, campaign and event recipient (including old private UUID aliases); unrelated links and anonymous aggregate clicks are excluded. A click does not unsubscribe or blocklist the recipient. Both counters and the unified report use `campaign_unsubscription_activity`. Click history follows existing tracking retention and depends on available recipient identity and the current site root; confirmed history remains durable. Historical confirmations are repaired only when a successful public self-service POST audit has a matching list unsubscribe or source-organization exclusion change within one minute. Current status alone is insufficient proof.

The same responses also expose `unsubscribe_activity`, the distinct union of recipients who clicked or confirmed. A recipient appearing in both groups counts once, and a confirmation without a recorded click still counts. The campaign list displays `unsubscribe_clicks` and `unsubscribes` separately as clicked and confirmed recipient counts, including zero values. A recipient who clicked and confirmed belongs to both counts. The union remains available through the API.

`GET /api/campaigns/{id}/unsubscribes` accepts `page`, `per_page` (default 20, maximum 100), `search` (maximum 500 characters), and `status` (`confirmed` by default for compatibility, `visited` for every recipient with a recorded click including confirmed recipients, `clicked` for clicks without confirmation, or `all`). The list's clicked count opens `visited`; its confirmed count opens `confirmed`. Invalid status returns 400. It returns `data.results`, `total`, `page`, and `per_page`. Rows contain `recipient_type` (`private`/`pool`), `recipient_id`, `organization_id`, `customer_code`, `name`, `email`, `created_at` (first click, falling back to confirmation), nullable `clicked_at`, nullable `confirmed_at`, `click_count` (attempts, separate from people), and `status` (`clicked`/`confirmed`). A recipient who clicks and confirms appears once in each matching report. No public recipient UUID or bearer URL is returned. Search matches current customer code/name and authorized email fields; deleted confirmed identities have empty identity fields.

Details require the campaign owner/administrative boundary, active workspace and existing list access, `campaigns:get_analytics`, `campaigns:recipients`, and customer read permission for the corresponding source. Personal API keys additionally require `campaigns:recipients` and `customers:read` for private recipients or `customer_lists:read` for pool recipients. Private emails are masked without sensitive-read permission; pool emails are masked for non-platform administrators. Masked emails cannot be searched by their raw value. Former-owner snapshots and transferred private identities are hidden from ordinary users; therefore authorized detail totals may differ from the campaign's aggregate total. Responses use `Cache-Control: no-store`.

## Send errors and automatic deferral

Since v6.65.0, `smtp_delivery.max_recipient_retries` limits cumulative retries
for each regular SMTP campaign and recipient. The default is 3 additional retries
after the initial delivery; 0 permits only the initial delivery. Rendering and
delivery failures persist across pauses, resumes and restarts. Quota deferrals
and intentional stops do not consume this allowance. Opt-in, transactional and
system mail do not use this campaign limit.

Since v6.67.0, regular SMTP campaigns yield after the first failed delivery
attempt instead of immediately retrying that recipient. They complete the
lowest failure-count round across all eligible private/public-pool recipients
before starting the next round. In-flight recipients also block later rounds,
so a fast failure cannot overtake another recipient's first delivery. Pauses,
resumes and restarts preserve the order through saved failure history. Explicit
targeted retries consider only their selected recipients. Unsubscribed, moved,
unavailable and exhausted recipients do not block later rounds. Ordinary
campaign sends use one SMTP network attempt per queue delivery; `max_msg_retries`
still applies to opt-in, transactional and system messages. Existing daily caps,
cumulative recipient limits and campaign error-threshold protections remain in force.

Exhausted recipients have snapshot `status:"failed"` and `retryable:false`.
They remain in failed-recipient lists and exports and in overview `failed`
counts, but are excluded from runnable `unsent`/`waiting` counts. Ordinary resume,
audience refresh and targeted retry cannot revive them. Increasing the setting
does not automatically revive a terminal recipient. The cumulative allowance
uses all saved failure events, independently of report filters and diagnostic
visibility. Migration applies existing detailed history without inventing
recipient counts from older campaign-only error totals.

Campaign list/detail responses and `GET /api/campaigns/running/stats` include the read-only integer `send_errors`. The admin campaign list displays this cumulative number of failed attempts. Rendering failures, delivery failures and unavailable delivery/reply routes encountered by workers are counted for both private and public-pool recipients. Repeated failed retries add to the count; successful retries, pause/resume and server restarts retain it. It is separate from unsent recipients and bounces. New and cloned campaigns start at zero. Existing campaigns default to zero on upgrade because historical failures were not stored.

Daily campaign or SMTP quotas defer remaining sends until the next day's `daily_resume_time`, in the server's local timezone. Quota deferrals and intentional cancellation/shutdown do not increment `send_errors`. Ordinary send/render errors meeting the configured maximum error threshold pause the campaign instead; this threshold applies to the current run, independently of the cumulative count. Repair the delivery configuration and resume a paused campaign to retry unsent recipients.

### Error reasons, customer statistics and Excel export

Since v6.60.0, each failed attempt stores a recipient snapshot and diagnostic atomically with the campaign counter. Click a campaign's send error count to open the report. Repeated failures with the same customer snapshot, stage, category and diagnostic are grouped. The report works even when individual tracking is disabled.

`GET /api/campaigns/{id}/send-errors` accepts `page`, `per_page` (default 20, maximum 50), optional `category`, and optional `search` (up to 500 characters). Search matches customer code/name; email and error-text search additionally require sensitive access. Categories are `smtp_auth`, `smtp_rejected`, `smtp_temporary`, `timeout`, `network`, `smtp_unavailable`, `reply_unavailable`, `media`, `render`, and `other`. Unresolved image/media errors immediately pause delivery and leave the customer pending, independently of the ordinary maximum-error threshold.

The normal `data` envelope contains `results`, `total` (grouped row count), `page`, `per_page`, `reasons` (category/count pairs), `recorded_errors` (matching failed attempts), `historical_errors` (all historical count-only failures without details), and `can_export`. Rows contain `recipient_type` (`private`/`pool`), `recipient_id`, `organization_id`, `customer_code`, `name`, `email`, `stage` (`render`/`send`), `category`, `smtp_code` (zero when unavailable), `error`, `count`, `first_at` and `last_at`. Customer data reflects the failed attempt rather than later edits. A successful retry retains these statistics.

`GET /api/campaigns/{id}/send-errors/export` accepts the same category/search filters and optional `lang`. It returns an `.xlsx` workbook with every matching grouped row, independently of pagination, plus a reason summary sheet. Customer values and raw diagnostics are literal text, including values beginning with formula characters. Historical failures without details are labeled separately; the upgrade does not invent recipients or reasons for them.

Both endpoints require the campaign owner/administrative boundary, existing list access, `campaigns:get_analytics`, `campaigns:recipients`, and read permission for the corresponding customer source. Export additionally requires `customers:export` for included private rows and `pools:export` for included pool rows. Organization sharing and manager inspection do not grant access to another owner's error identities. Personal API keys need `campaigns:recipients` plus `customers:read` for private data or `customer_lists:read` for pool data. Without private sensitive-read access, emails are masked and raw diagnostics are omitted; pool emails and diagnostics are similarly protected for non-platform users. Category and SMTP status remain visible. Transferred private customers and a transferred campaign's former-owner snapshots are excluded from ordinary users' results.

### Delivery overview and selected failed-recipient retry

`GET /api/campaigns/{id}/delivery-overview` returns `data` with `campaign_id`, `status`, `source` (`private`, `pool`, or `mixed`), `planned`, `sent`, `unsent`, `waiting`, `failed`, `progress` (0–100), `send_errors`, and `organizations`. Public-pool organization entries contain `organization_id`, `name`, `planned`, `sent`, `unsent`, and `failed`. `failed` counts distinct current unsent recipients with a saved send failure; `send_errors` remains the cumulative number of failed attempts. A previously failed recipient who was later sent successfully no longer appears in `failed`. For finished or cancelled campaigns, retained recipient snapshots remain counted after their customers or pool contacts are deleted, and `failed` falls back to the immutable send-error history when no snapshot rows remain. Access follows campaign analytics permissions.

`GET /api/campaigns/{id}/failed-recipients` accepts `page`, `per_page` (maximum 100), `search`, `category`, and optional positive `organization_id` (only public-pool recipients in that target organization). It returns distinct current unsent recipients in `data.results`, plus `total`, `page`, `per_page`, `can_export`, and `can_retry`. Rows include `recipient_type`, `recipient_id`, `organization_id`, `customer_code`, `name`, `email`, `status`, `retryable`, `stage`, `category`, `smtp_code`, `error`, `count`, and `last_at`. Category, stage, and diagnostic fields come from the most recent failure; `count` is the total saved attempts for that recipient. `retryable` requires a pending/deferred snapshot and a currently eligible audience. In-flight queued rows remain visible but cannot be selected. For finished or cancelled campaigns, retained snapshots whose customer or pool contact was deleted remain visible as non-retryable history. The existing `/send-errors` endpoint continues to show historical attempts, including recipients later sent successfully.

`GET /api/campaigns/{id}/failed-recipients/export` applies the same filters and exports all matching distinct rows to Excel independently of pagination. The read and export permissions, private email masking, separate private diagnostic permission, and public-pool redaction rules are the same as `/send-errors` and `/send-errors/export`.

`POST /api/campaigns/{id}/failed-recipients/retry` accepts JSON such as `{"recipients":[{"type":"private","id":123},{"type":"pool","id":456}]}`. It accepts 1–500 unique recipients, validates all of them against current unsent failure state and audience eligibility, and starts a **paused** campaign with only those recipients selected. Any stale, sent, unavailable, unauthorized, or duplicate entry rejects the whole request. It requires campaign recipient/analytics access, `campaigns:send`, sender ownership, interactive Super Admin authority, or explicit public-pool send grant, API send scope where applicable, and normal SMTP/reply/audience readiness. The response contains `campaign_id`, `selected`, and `status:"running"`. The sender retains daily limits, SMTP assignment, retry error threshold, and audit behavior. Once selected recipients are exhausted, the campaign returns to `paused` if other unsent recipients remain, otherwise to `finished`; a normal manual resume clears the selection and resumes the usual audience. Repeating the request while running returns a conflict.

These endpoints were added in v6.63.0. The admin edit page exposes them in the `#overview` marketing overview tab; its pool organization filter is applied server-side so pagination and export share the same scope.

### Images in the admin rich text editor

Upload a local image in the image dialog, or paste/drag it into the editor. Local images are uploaded to the current workspace's media library and associated with the campaign automatically. Preview, save, test sending and starting/scheduling wait for uploads to finish; failed uploads keep the image in the editor and require a successful retry before continuing. Uploading requires media maintenance permission. Images selected from the media library reuse the existing media record. The server also reconciles saved body references if an API/editor omits the association array. Missing, ambiguous, or unauthorized media reject the save/start. Referenced campaign images use anonymous, file-specific `/email-media/` recipient links; recipients do not need a private media-library session. The actual sender refuses unresolved protected URLs and invalid image sources before handing a message to SMTP. Previously delivered messages remain unchanged; clients may still require recipients to allow remote images.

## Public-pool reply email priority

Create and update accept `pool_reply_priority`; responses and clones retain it. Allowed values:

| Value | Resolution order |
| --- | --- |
| `contact_first` (default) | Imported customer `reply_to` → verified active organization mailbox |
| `organization_first` | Verified active organization mailbox → imported customer `reply_to` |

The winning source is resolved separately for each customer. When the imported customer source wins, the whole `reply_to` list is used and every listed address receives the reply; when the organization source wins, its single mailbox is used. Invalid priority values return 400. An omitted field on update keeps the saved order. This applies to organization and all-organization public-pool campaigns; ordinary private-customer campaigns retain their selected campaign mailbox. Actual send snapshots save the selected address/source and do not rewrite queued or delivered history.

The admin form calls the imported source **List reply mailbox** and compares it with **Organization reply mailbox**. The list source is still each imported row's `reply_to`; the API values above remain the same. Configuration is grouped into Basics, Recipients, Sender & replies, and Delivery. Tags, messenger and custom headers are under More settings; test sending becomes available after saving the campaign.


| Method | Endpoint                                                                    | Description                               |
| :----- | :-------------------------------------------------------------------------- | :---------------------------------------- |
| GET    | [/api/campaigns](#get-apicampaigns)                                         | Retrieve all campaigns.                   |
| GET    | [/api/campaigns/{campaign_id}](#get-apicampaignscampaign_id)                | Retrieve a specific campaign.             |
| GET    | [/api/campaigns/{campaign_id}/preview](#get-apicampaignscampaign_idpreview) | Retrieve preview of a campaign.           |
| GET    | [/api/campaigns/running/stats](#get-apicampaignsrunningstats)               | Retrieve stats of specified campaigns.    |
| GET    | [/api/campaigns/analytics/{type}](#get-apicampaignsanalyticstype)           | Retrieve view counts for a  campaign.     |
| GET    | [/api/campaigns/{campaign_id}/report/summary](#get-apicampaignscampaign_idreportsummary) | Retrieve summary analytics for a campaign. |
| GET    | [/api/campaigns/report/geo](#get-apicampaignsreportgeo) | Retrieve approximate open locations for multiple campaigns. |
| GET    | [/api/campaigns/{campaign_id}/report/geo](#get-apicampaignscampaign_idreportgeo) | Retrieve approximate open locations for a campaign. |
| GET    | [/api/campaigns/{campaign_id}/report/timeseries](#get-apicampaignscampaign_idreporttimeseries) | Retrieve time series analytics for a campaign. |
| GET    | [/api/campaigns/{campaign_id}/report/links](#get-apicampaignscampaign_idreportlinks) | Retrieve link analytics for a campaign.   |
| GET    | [/api/campaigns/{campaign_id}/report/recipients](#get-apicampaignscampaign_idreportrecipients) | Retrieve recipient-level analytics for a campaign. |
| GET    | `/api/campaigns/{campaign_id}/delivery-overview` | Retrieve delivery progress and current failed-recipient totals. |
| GET    | `/api/campaigns/{campaign_id}/failed-recipients` | Retrieve current unsent recipients with saved failures. |
| GET    | `/api/campaigns/{campaign_id}/failed-recipients/export` | Export the filtered failed-recipient list. |
| GET    | `/api/campaigns/{campaign_id}/unsubscribes` | Retrieve distinct confirmed unsubscribe recipients. |
| POST   | `/api/campaigns/{campaign_id}/failed-recipients/retry` | Retry selected current failed recipients in a paused campaign. |
| POST   | [/api/campaigns](#post-apicampaigns)                                        | Create a new campaign.                    |
| POST   | [/api/campaigns/{campaign_id}/clone](#post-apicampaignscampaign_idclone)    | Clone a campaign into a new draft.         |
| POST   | [/api/campaigns/{campaign_id}/test](#post-apicampaignscampaign_idtest)      | Test campaign with arbitrary customers. |
| PUT    | [/api/campaigns/{campaign_id}](#put-apicampaignscampaign_id)                | Update a campaign.                        |
| PUT    | [/api/campaigns/{campaign_id}/status](#put-apicampaignscampaign_idstatus)   | Change status of a campaign.              |
| PUT    | [/api/campaigns/{campaign_id}/archive](#put-apicampaignscampaign_idarchive) | Publish campaign to public archive.       |
| DELETE | [/api/campaigns/{campaign_id}](#delete-apicampaignscampaign_id)             | Delete a campaign.                        |
| DELETE | [/api/campaigns](#delete-apicampaigns)                                      | Delete multiple campaigns.                |

____________________________________________________________________________________________________________________________________

#### GET /api/campaigns

Retrieve all campaigns.

##### Example Request

```shell
 curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns?page=1&per_page=100'
```

##### Parameters

| Name     | Type     | Required | Description                                                              |
| :------- | :------- | :------- | :----------------------------------------------------------------------- |
| order    | string   |          | Sorting order: ASC for ascending, DESC for descending.                   |
| order_by | string   |          | Result sorting field. Options: name, status, created_at, updated_at.     |
| query    | string   |          | String to filtter by campaign name and subject (fulltext and substring). |
| status   | []string |          | Status to filter campaigns. Repeat in the query for multiple values.     |
| tags     | []string |          | Tags to filter campaigns. Repeat in the query for multiple values.       |
| page     | number   |          | Page number for paginated results.                                       |
| per_page | number   |          | Results per page. Set as 'all' for all results.                          |
| no_body  | boolean  |          | When set to true, returns response without body content.                 |

##### Example Response

```json
{
    "data": {
        "results": [
            {
                "id": 1,
                "created_at": "2020-03-14T17:36:41.29451+01:00",
                "updated_at": "2020-03-14T17:36:41.29451+01:00",
                "views": 0,
                "clicks": 0,
                "customerLists": [
                    {
                        "id": 1,
                        "name": "Default customer_list"
                    }
                ],
                "started_at": null,
                "to_send": 0,
                "sent": 0,
                "uuid": "57702beb-6fae-4355-a324-c2fd5b59a549",
                "type": "regular",
                "name": "Test campaign",
                "subject": "Welcome to listmonk",
                "from_email": "No Reply <noreply@yoursite.com>",
                "body": "<h3>Hi {{ .Customer.FirstName }}!</h3>\n\t\t\tThis is a test e-mail campaign. Your second name is {{ .Customer.LastName }} and you are from {{ .Customer.Attribs.city }}.",
                "body_source": null,
                "send_at": "2020-03-15T17:36:41.293233+01:00",
                "status": "draft",
                "content_type": "richtext",
                "tags": [
                    "test-campaign"
                ],
                "template_id": 1,
                "messenger": "email"
            }
        ],
        "query": "",
        "total": 1,
        "per_page": 20,
        "page": 1
    }
}
```

______________________________________________________________________

#### GET /api/campaigns/report/geo

Retrieve approximate country, region, city and coordinate aggregates for opens across multiple campaigns. Repeat the `id` parameter to select specific campaigns. When no `id` is supplied, the endpoint includes all campaigns available to the authenticated user; clients may send `all=true` to make that intent explicit. The local GeoIP City database must be configured for new opens to be located; source IP addresses are not returned or stored.

##### Parameters

| Name | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| id | number[] | No | Campaign IDs to include. Repeat the parameter for multiple campaigns. |
| all | boolean | No | Explicitly request all campaigns available to the authenticated user when no `id` is supplied. |
| from | string | Yes | Start value of date range. |
| to | string | Yes | End value of date range. |

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/report/geo?id=1&id=2&from=2024-08-04&to=2024-08-12'
```

Use `all=true` instead of campaign IDs to aggregate all accessible campaigns:

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/report/geo?all=true&from=2024-08-04&to=2024-08-12'
```

##### Example Response

The response has the same shape as the single-campaign endpoint, with locations aggregated across the selected campaigns.

```json
{
  "data": {
    "enabled": true,
    "total_opens": 1240,
    "located_opens": 1168,
    "unknown_opens": 72,
    "locations": [
      {
        "country_code": "US",
        "country": "United States",
        "region": "California",
        "city": "San Francisco",
        "latitude": 37.7749,
        "longitude": -122.4194,
        "count": 51
      }
    ]
  }
}
```

______________________________________________________________________

#### GET /api/campaigns/{campaign_id}/report/geo

Retrieve approximate country, region, city and coordinate aggregates for campaign opens. The local GeoIP City database must be configured for new opens to be located; source IP addresses are not returned or stored. Use the same `from` and `to` date parameters as the summary endpoint.

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/1/report/geo?from=2024-08-04&to=2024-08-12'
```

##### Example Response

```json
{
  "data": {
    "enabled": true,
    "total_opens": 640,
    "located_opens": 598,
    "unknown_opens": 42,
    "locations": [
      {
        "country_code": "US",
        "country": "United States",
        "region": "California",
        "city": "San Francisco",
        "latitude": 37.7749,
        "longitude": -122.4194,
        "count": 24
      }
    ]
  }
}
```

______________________________________________________________________

#### GET /api/campaigns/{campaign_id}

Retrieve a specific campaign.

##### Parameters

| Name        | Type    | Required | Description                                              |
| :---------- | :------ | :------- | :------------------------------------------------------- |
| campaign_id | number  | Yes      | Campaign ID.                                             |
| no_body     | boolean |          | When set to true, returns response without body content. |

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/1'
```

##### Example Response

```json
{
    "data": {
        "id": 1,
        "created_at": "2020-03-14T17:36:41.29451+01:00",
        "updated_at": "2020-03-14T17:36:41.29451+01:00",
        "views": 0,
        "clicks": 0,
        "customerLists": [
            {
                "id": 1,
                "name": "Default customer_list"
            }
        ],
        "started_at": null,
        "to_send": 0,
        "sent": 0,
        "uuid": "57702beb-6fae-4355-a324-c2fd5b59a549",
        "type": "regular",
        "name": "Test campaign",
        "subject": "Welcome to listmonk",
        "from_email": "No Reply <noreply@yoursite.com>",
        "body": "<h3>Hi {{ .Customer.FirstName }}!</h3>\n\t\t\tThis is a test e-mail campaign. Your second name is {{ .Customer.LastName }} and you are from {{ .Customer.Attribs.city }}.",
        "body_source": null,
        "send_at": "2020-03-15T17:36:41.293233+01:00",
        "status": "draft",
        "content_type": "richtext",
        "tags": [
            "test-campaign"
        ],
        "template_id": 1,
        "messenger": "email"
    }
}
```

______________________________________________________________________

#### GET /api/campaigns/{campaign_id}/preview

Preview a specific campaign.

##### Parameters

| Name        | Type   | Required | Description             |
| :---------- | :----- | :------- | :---------------------- |
| campaign_id | number | Yes      | Campaign ID to preview. |

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/1/preview'
```

##### Example Response

```html
<h3>Hi John!</h3>
This is a test e-mail campaign. Your second name is Doe and you are from Bengaluru.
```

______________________________________________________________________

#### GET /api/campaigns/running/stats

Retrieve stats of specified campaigns.

##### Parameters

| Name        | Type   | Required | Description                    |
| :---------- | :----- | :------- | :----------------------------- |
| campaign_id | number | Yes      | Campaign IDs to get stats for. |

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/running/stats?campaign_id=1'
```

##### Example Response

```json
{
    "data": []
}
```

______________________________________________________________________

#### GET /api/campaigns/analytics/{type}

Retrieve stats of specified campaigns.

##### Parameters

| Name | Type       | Required | Description                                   |
| :--- | :--------- | :------- | :-------------------------------------------- |
| id   | number\[\] | Yes      | Campaign IDs to get stats for.                |
| type | string     | Yes      | Analytics type: views, links, clicks, bounces |
| from | string     | Yes      | Start value of date range.                    |
| to   | string     | Yes      | End value of date range.                      |


##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/analytics/views?id=1&from=2024-08-04&to=2024-08-12'
```

##### Example Response

```json
{
  "data": [
    {
      "campaign_id": 1,
      "count": 10,
      "timestamp": "2024-08-04T00:00:00Z"
    },
    {
      "campaign_id": 1,
      "count": 14,
      "timestamp": "2024-08-08T00:00:00Z"
    },
    {
      "campaign_id": 1,
      "count": 20,
      "timestamp": "2024-08-09T00:00:00Z"
    },
    {
      "campaign_id": 1,
      "count": 21,
      "timestamp": "2024-08-10T00:00:00Z"
    },
    {
      "campaign_id": 1,
      "count": 21,
      "timestamp": "2024-08-11T00:00:00Z"
    }
  ]
}
```

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/analytics/links?id=1&from=2024-08-04T18%3A30%3A00.624Z&to=2024-08-12T18%3A29%3A00.624Z'
```

##### Example Response

```json
{
  "data": [
    {
      "url": "https://freethebears.org",
      "count": 294
    },
    {
      "url": "https://calmcode.io",
      "count": 278
    },
    {
      "url": "https://climate.nasa.gov",
      "count": 261
    },
    {
      "url": "https://www.storybreathing.com",
      "count": 260
    }
  ]
}
```

______________________________________________________________________

#### GET /api/campaigns/{campaign_id}/report/summary

Retrieve a campaign analytics summary for a date range.

##### Parameters

| Name        | Type   | Required | Description                    |
| :---------- | :----- | :------- | :----------------------------- |
| campaign_id | number | Yes      | Campaign ID.                   |
| from        | string | Yes      | Start of reporting range.      |
| to          | string | Yes      | End of reporting range.        |

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/1/report/summary?from=2024-08-04&to=2024-08-12'
```

##### Example Response

```json
{
  "data": {
    "campaign_id": 1,
    "sent": 1200,
    "bounced": 12,
    "views_total": 640,
    "clicks_total": 184,
    "unique_viewers": 510,
    "unique_clickers": 121,
    "open_rate": 42.5,
    "click_rate": 10.08,
    "ctor": 23.73
  }
}
```

______________________________________________________________________

#### GET /api/campaigns/{campaign_id}/report/timeseries

Retrieve campaign time series analytics for views, clicks, and bounces.

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/1/report/timeseries?from=2024-08-04&to=2024-08-12'
```

##### Example Response

```json
{
  "data": {
    "views": [
      {
        "campaign_id": 1,
        "count": 10,
        "timestamp": "2024-08-04T00:00:00Z"
      }
    ],
    "clicks": [],
    "bounces": []
  }
}
```

______________________________________________________________________

#### GET /api/campaigns/{campaign_id}/report/links

Retrieve link performance analytics for a campaign.

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/1/report/links?from=2024-08-04&to=2024-08-12'
```

##### Example Response

```json
{
  "data": {
    "categories": [
      {
        "category": "link",
        "total_clicks": 88,
        "unique_clickers": 61,
        "unique_click_rate": 5.08,
        "links": [
          {
            "link_id": 18,
            "url": "https://listmonk.app",
            "category": "link",
            "total_clicks": 88,
            "unique_clickers": 61,
            "unique_click_rate": 5.08
          }
        ]
      },
      {
        "category": "attachment",
        "total_clicks": 12,
        "unique_clickers": 9,
        "unique_click_rate": 0.75,
        "links": [
          {
            "link_id": 19,
            "url": "https://listmonk.example/email-media/6f06411c/catalog.pdf",
            "category": "attachment",
            "total_clicks": 12,
            "unique_clickers": 9,
            "unique_click_rate": 0.75
          }
        ]
      },
      {
        "category": "unsubscribe",
        "total_clicks": 4,
        "unique_clickers": 3,
        "unique_click_rate": 0.25,
        "links": [
          {
            "link_id": 0,
            "url": "",
            "category": "unsubscribe",
            "total_clicks": 4,
            "unique_clickers": 3,
            "unique_click_rate": 0.25
          }
        ]
      }
    ]
  }
}
```

Links are classified as `link` (website links), `attachment` (delegated `/email-media/` file links, including the Office viewer wrapper) or `unsubscribe` (the campaign's `/subscription/` links, including manage-preferences variants). The response always contains the three categories in that order; categories without clicks report zero totals and an empty `links` array. Per-recipient unsubscribe URLs are never listed: the `unsubscribe` group carries a single aggregate pseudo row with `link_id: 0` and an empty `url`. `unique_clickers` and `unique_click_rate` are `null` when individual tracking is disabled. Detail rows are capped at 50 per category; category totals always cover all clicks inside the date range.

______________________________________________________________________

#### GET /api/campaigns/{campaign_id}/report/recipients

Retrieve recipient-level analytics for a campaign. This endpoint requires individual tracking to be enabled. Public-pool recipient rows include `pool_contact_id` and use `customer_id: 0`. They require `pools:get` in addition to the existing recipient and customer read permissions. Non-platform administrators only see public-pool rows assigned to their organization; their e-mail addresses are masked and their `uuid` field is empty.

##### Parameters

| Name        | Type   | Required | Description                                                 |
| :---------- | :----- | :------- | :---------------------------------------------------------- |
| campaign_id | number | Yes      | Campaign ID.                                                |
| from        | string | Yes      | Start of reporting range.                                   |
| to          | string | Yes      | End of reporting range.                                     |
| page        | number |          | Page number for pagination.                                 |
| per_page    | number |          | Results per page.                                           |
| search      | string |          | Filter recipients by e-mail or name.                        |
| opened      | string |          | Filter by open state.                                       |
| clicked     | string |          | Filter by click state.                                      |
| bounced     | string |          | Filter by bounce state.                                     |
| link_id     | number |          | Filter recipients who clicked a specific link.              |
| link_category | string |        | Filter recipients who clicked any link of a category: `link`, `attachment` or `unsubscribe`. |
| sort_by     | string |          | Sort field.                                                 |
| order       | string |          | Sort direction.                                             |

##### Example Request

```shell
curl -u "api_user:token" -X GET 'http://localhost:9000/api/campaigns/1/report/recipients?from=2024-08-04&to=2024-08-12&page=1&per_page=20'
```

##### Example Response

```json
{
  "data": {
    "results": [
      {
        "customer_id": 5,
        "uuid": "6f06411c-d505-4f48-a0db-98ab394c86c0",
        "email": "jane@example.com",
        "name": "Jane",
        "recipient_status": "sent",
        "sent_at": "2024-08-05T09:00:00Z",
        "bounce_count": 0,
        "view_count": 2,
        "click_count": 1,
        "first_viewed_at": "2024-08-05T09:14:00Z",
        "last_viewed_at": "2024-08-05T10:10:00Z",
        "first_clicked_at": "2024-08-05T10:12:00Z",
        "last_clicked_at": "2024-08-05T10:12:00Z",
        "last_link_id": 18,
        "last_link_url": "https://listmonk.app",
        "last_engaged_at": "2024-08-05T10:12:00Z"
      }
    ],
    "total": 1,
    "page": 1,
    "per_page": 20
  }
}
```

______________________________________________________________________

#### POST /api/campaigns

Create a new campaign.

##### Parameters

| Name         | Type       | Required | Description                                                                                                            |
| :----------- | :--------- | :------- | :--------------------------------------------------------------------------------------------------------------------- |
| name         | string     | Yes      | Campaign name.                                                                                                         |
| subject      | string     | Yes      | Campaign email subject.                                                                                                |
| customer_lists        | number\[\] | Yes      | CustomerList IDs to send campaign to.                                                                                          |
| from_email   | string     |          | Optional compatibility field. For `email` and `email-*` messengers, the final sender comes from the selected SMTP configuration. |
| daily_send_limit | number | Conditionally required | Required for `regular` campaigns using `email` or `email-*`. Limits successful SMTP sends per local day; failed attempts and retries do not consume the allowance. |
| daily_resume_time | string | Conditionally required | Required for `regular` campaigns using `email` or `email-*`. Local server time in `HH:MM` at which deferred sends resume. |
| type         | string     | Yes      | Campaign type: 'regular' or 'optin'.                                                                                   |
| content_type | string     | Yes      | Content type: 'richtext', 'html', 'markdown', 'plain', 'visual'.                                                       |
| body         | string     | Yes      | Content body of campaign.                                                                                              |
| body_source  | string     |          | If content_type is `visual`, the JSON block source of the body.                                                        |
| altbody      | string     |          | Alternate plain text body for HTML (and richtext) emails.                                                              |
| send_at      | string     |          | Timestamp to schedule campaign. Format: 'YYYY-MM-DDTHH:MM:SSZ'.                                                        |
| messenger    | string     |          | 'email' or a custom messenger defined in settings. Defaults to 'email' if not provided. For `email` and `email-*`, SMTP sender overrides and daily quotas apply. |
| template_id  | number     |          | Template ID to use. Defaults to default template if not provided.                                                      |
| tags         | string\[\] |          | Tags to mark campaign.                                                                                                 |
| headers      | JSON       |          | Key-value pairs to send as SMTP headers. Example: \[{"x-custom-header": "value"}\].                                    |
| attribs      | JSON       |          | Optional JSON object attributes that can be used in the campaign message template. Example `{"location": "Somewhere"}` |
| pool_scope   | string     |          | Public-pool audience scope: `organization` (default) resolves the campaign workspace's pool allocations; `all_organizations` covers all active target organizations across every selected first-level public pool and requires `campaigns:public_pool_send`. Explicit pool-allocation list IDs are rejected. An `all_organizations` campaign also rejects regular customer lists, persists a fair organization rotation, and sends using the campaign owner's personal SMTP or its organization's selected SMTP pool, with per-customer Reply-To resolved in the configured priority order. It is immutable after creation. |

##### Example request

```shell
curl -u "api_user:token" 'http://localhost:9000/api/campaigns' -X POST -H 'Content-Type: application/json;charset=utf-8' --data-raw '{"name":"Test campaign","subject":"Hello, world","customerLists":[1],"content_type":"richtext","messenger":"email","type":"regular","tags":["test"],"template_id":1}'
```

##### Example response

```json
{
    "data": {
        "id": 1,
        "created_at": "2021-12-27T11:50:23.333485Z",
        "updated_at": "2021-12-27T11:50:23.333485Z",
        "views": 0,
        "clicks": 0,
        "bounces": 0,
        "customerLists": [{
            "id": 1,
            "name": "Default customer_list"
        }],
        "started_at": null,
        "to_send": 1,
        "sent": 0,
        "uuid": "90c889cc-3728-4064-bbcb-5c1c446633b3",
        "type": "regular",
        "name": "Test campaign",
        "subject": "Hello, world",
        "from_email": "listmonk \u003cnoreply@listmonk.yoursite.com\u003e",
        "body": "",
        "body_source": null,
        "altbody": null,
        "send_at": null,
        "status": "draft",
        "content_type": "richtext",
        "tags": ["test"],
        "template_id": 1,
        "messenger": "email",
        "headers": {},
        "attribs": {}
    }
}
```

______________________________________________________________________

#### POST /api/campaigns/{campaign_id}/clone

Create a private draft from an authorized source campaign. Accepts an optional `name` and `target_organization_id`; omit the target to stay in the current workspace, or use `0` for personal space. Returns HTTP 201 with the new campaign in the usual `data` envelope. The source must be copyable and the destination workspace writable.

Cloning within the same workspace reuses the selected `template_id` when the new campaign owner can use that template for sending. It does not add a `(copy)` template or duplicate template-only media. Personal-space reuse also requires the source and destination owner to match. Later template edits affect all campaigns referencing it, just as when several newly created campaigns select the same template.

Copies into another workspace, and manager/administrator copies that depend on another owner's private template, retain an independent private template and its media in the destination. Administrative inspection rights alone never authorize retaining a private template reference for a different owner. Campaign-owned media is independently copied and its body references rewritten in either case. Visual campaigns without a saved template reference continue to copy their body and campaign media only.

Recipients, sending lists, delivery identity, schedule and sending history are not copied; the new draft starts with zero send counters. Existing copied templates are not automatically merged or deleted.

____________________________________________________________________________________________________________________________________

#### POST /api/campaigns/{campaign_id}/test

Test campaign with arbitrary customers.

Use the same parameters in [POST /api/campaigns](#post-apicampaigns) in addition to the below parameters.

`customer_list_ids` accepts first-level public pools using the same delivery-grant/allocation authorization as campaign creation and updates. Regular lists retain the active-workspace and list-permission checks. The saved campaign's immutable `pool_scope` controls validation; a request cannot override it. An `all_organizations` campaign accepts only first-level public pools. Test delivery targets only the specified customers that the caller can manage in the active workspace; it does not start bulk public-pool delivery.

##### Parameters

| Name        | Type       | Required | Description                                        |
| :---------- | :--------- | :------- | :------------------------------------------------- |
| customers | string\[\] | Yes      | CustomerList of customer e-mails to send the message to. |

______________________________________________________________________

#### PUT /api/campaigns/{campaign_id}

Update a specific campaign.

> Refer to parameters from [POST /api/campaigns](#post-apicampaigns)
> `pool_scope` is immutable: an existing campaign keeps the scope it was created with.

______________________________________________________________________

#### GET /api/campaigns/{campaign_id}/pool-send-status

Readiness of a platform-level public-pool campaign (`pool_scope = all_organizations`). The response covers every selected first-level public pool and returns each target organization once. Reply-route readiness must hold for every selected allocation of that organization. SMTP counts follow the saved campaign sender configuration: the campaign organization's selected pool for `organization`, or the owner's enabled personal accounts for `personal`. Recipient organizations do not select senders. Unallocated selected pools and unready organizations are reported as issues. It never returns SMTP credentials. The admin editor invalidates the displayed readiness when its sender, audience or reply priority changes; saving refreshes the status.

Single-organization campaigns (`pool_scope = organization`) always report `ready: true` here; their SMTP availability is checked separately for the selected personal or organization source.

##### Example Response

```json
{
    "data": {
        "pool_scope": "all_organizations",
        "ready": false,
        "organizations": [
            {
                "id": 1,
                "name": "Acme",
                "active": true,
                "mailbox_ready": true,
                "mailbox_email": "replies@acme.example",
                "smtp_count": 3
            },
            {
                "id": 2,
                "name": "Globex",
                "active": true,
                "mailbox_ready": false,
                "mailbox_email": "",
                "smtp_count": 1
            }
        ],
        "issues": ["Globex: unified reply mailbox is missing or not verified"]
    }
}
```

______________________________________________________________________

#### PUT /api/campaigns/{campaign_id}/status

Change status of a campaign.

##### Parameters

| Name        | Type   | Required | Description                                                             |
| :---------- | :----- | :------- | :---------------------------------------------------------------------- |
| campaign_id | number | Yes      | Campaign ID to change status.                                           |
| status      | string | Yes      | New status for campaign: 'scheduled', 'running', 'paused', 'cancelled'. |

##### Note

> - Only 'scheduled' campaigns can change status to 'draft'.
> - Only 'draft' campaigns can change status to 'scheduled'.
> - Only 'paused' and 'draft' campaigns can start ('running' status).
> - Only 'running' campaigns can change status to 'cancelled' and 'paused'.

##### Example Request

```shell
curl -u "api_user:token" -X PUT 'http://localhost:9000/api/campaigns/1/status' \
--header 'Content-Type: application/json' \
--data-raw '{"status":"scheduled"}'
```

##### Example Response

```json
{
    "data": {
        "id": 1,
        "created_at": "2020-03-14T17:36:41.29451+01:00",
        "updated_at": "2020-04-08T19:35:17.331867+01:00",
        "views": 0,
        "clicks": 0,
        "customerLists": [
            {
                "id": 1,
                "name": "Default customer_list"
            }
        ],
        "started_at": null,
        "to_send": 0,
        "sent": 0,
        "uuid": "57702beb-6fae-4355-a324-c2fd5b59a549",
        "type": "regular",
        "name": "Test campaign",
        "subject": "Welcome to listmonk",
        "from_email": "No Reply <noreply@yoursite.com>",
        "body": "<h3>Hi {{ .Customer.FirstName }}!</h3>\n\t\t\tThis is a test e-mail campaign. Your second name is {{ .Customer.LastName }} and you are from {{ .Customer.Attribs.city }}.",
        "send_at": "2020-03-15T17:36:41.293233+01:00",
        "status": "scheduled",
        "content_type": "richtext",
        "tags": [
            "test-campaign"
        ],
        "template_id": 1,
        "messenger": "email"
    }
}
```

______________________________________________________________________

#### PUT /api/campaigns/{campaign_id}/archive

Publish campaign to public archive.

##### Parameters

| Name                | Type        | Required | Description                                                               |
| :------------------ | :---------- | :------- | :------------------------------------------------------------------------ |
| campaign_id         | number      | Yes      | Campaign ID to publish to public archive.                                 |
| archive             | bool        | Yes      | State of the public archive.                                              |
| archive_template_id | number      | No       | Archive template id. Defaults to 0.                                       |
| archive_meta        | JSON string | No       | Optional Metadata to use in campaign message or template.Eg: name, email. |
| archive_slug        | string      | No       | Name for page to be used in public archive URL                            |


##### Example Request

```shell

curl -u "api_user:token" -X PUT 'http://localhost:9000/api/campaigns/33/archive'
--header 'Content-Type: application/json' 
--data-raw '{"archive":true,"archive_template_id":1,"archive_meta":{},"archive_slug":"my-newsletter-old-edition"}'
```

##### Example Response

```json
{
  "data": {
    "archive": true,
    "archive_template_id": 1,
    "archive_meta": {},
    "archive_slug": "my-newsletter-old-edition"
  }
}
```

______________________________________________________________________

#### DELETE /api/campaigns/{campaign_id}

Delete a campaign.

##### Parameters

| Name        | Type   | Required | Description            |
| :---------- | :----- | :------- | :--------------------- |
| campaign_id | number | Yes      | Campaign ID to delete. |

##### Example Request

```shell
curl -u "api_user:token" -X DELETE 'http://localhost:9000/api/campaigns/34'
```

##### Example Response

```json
{
    "data": true
}
```

______________________________________________________________________

#### DELETE /api/campaigns

Delete multiple campaigns by IDs or by a search query.

##### Parameters

| Name  | Type       | Required                      | Description                                                                 |
| :---- | :--------- | :---------------------------- | :-------------------------------------------------------------------------- |
| id    | number\[\] | Yes (if `query` not provided) | Onr or more campaign IDs to delete.                                         |
| query | string     | Yes (if `id` not provided)    | Fulltext search query to filter campaigns for deletion (same as GET query). |

##### Example Request (by IDs)

```shell
curl -u "api_user:token" -X DELETE 'http://localhost:9000/api/campaigns?id=10&id=11&id=12'
```

##### Example Request (by search query)

```shell
curl -u "api_user:token" -X DELETE 'http://localhost:9000/api/campaigns?query=test%20campaign'
```

##### Example Response

```json
{
    "data": true
}
```

## SMTP sender source and overview

The new campaign form defaults to organization visibility in an organization
workspace, or private visibility in a personal workspace, and to personal SMTP
(5 messages/minute) in both. Selecting organization SMTP defaults to 200
messages/minute and 2000 messages/day. Link tracking is
enabled by default in the form. Editing an existing campaign uses its saved values.
Upgrades change the default for new personal campaigns and zero-rate legacy
fallbacks; existing saved rate limits are preserved.
The daily resume time uses a 24-hour time picker with hour and minute selection
(native time selection on mobile). It is saved as `HH:mm` in server local time,
without converting it to a date or a UTC timestamp.

The daily send limit counts successful SMTP deliveries in the deployment's local
day. Queued recipients reserve capacity while sending; failed attempts release
that capacity for retries. Pausing and resuming preserve successful sends already
counted that day. A campaign defers only after its successful-send limit is
reached with recipients remaining; if all recipients are sent, it finishes.

Create, update and test requests accept `smtp_rate_limit`, an integer from 1 to
1000000 specifying the campaign's total SMTP messages per minute across all its
senders. Omitted/zero values on creation default to 5 for `personal` and 200 for
`organization`; updates retain the existing value when omitted. Tests may override
the saved rate. The activity's chosen rate sets its own pacing first; platform
aggregate rate and sliding window ceilings still apply. Excess messages wait.
Responses and clones preserve the rate. TLS is configured separately on each SMTP.

Campaign creation, updates and test requests accept `smtp_source`: `personal` (default, including old campaigns) or `organization`. Personal campaigns rotate the owner's enabled SMTP servers; organization campaigns may instead rotate the selected `smtp_pool_id` from the organization's independent marketing pools. Configure pools and their senders in **Manage organization → Organization marketing SMTP**. System notification SMTP is never a fallback. The selected SMTP determines the From address. Exhausted daily quotas are skipped; transport settings and random delays come from global SMTP delivery settings.

`organization` requires an organization campaign and a `smtp_pool_id` belonging to that organization, including `pool_scope=all_organizations`. If omitted on save, the first pool in the campaign organization is selected for compatibility. A personal campaign cannot use organization SMTP; switch to an organization workspace first. All-organization public-pool campaigns use the same sender rules as private audiences: the owner's personal SMTP or one selected pool in the campaign organization. Recipient organization membership never selects senders. Old all-organization organization-source campaigns without a sender pool must select and save one before sending. Send, test, owner and workspace permission checks still apply. Audience scope remains immutable. Changing audiences in the editor preserves the selected source, pool and rate; new campaigns default to personal SMTP.

`GET /api/campaigns/smtp-overview?source=organization&smtp_pool_id={id}` previews a new campaign's enabled senders in the selected pool. `GET /api/campaigns/{id}/smtp-overview?source=organization` previews the saved campaign's selected pool; `source=personal` previews its owner's pool for every audience scope. Responses contain only `id`, `name`, `from_email`, `daily_limit`, `sent_today`, and optional organization identity. Credentials and connection settings are excluded. An unavailable pool returns an empty array. New all-organization previews additionally accept `pool_scope=all_organizations` and comma-separated `customer_list_ids`; the dedicated public-pool send permission and audience checks apply. Saved all-organization previews also validate edited `customer_list_ids`, but audience changes do not change the sender configuration. An organization preview in a personal workspace returns no senders. `GET /api/campaigns/smtp-pools` and `/api/campaigns/{id}/smtp-pools` list only the current or saved campaign organization pools.
