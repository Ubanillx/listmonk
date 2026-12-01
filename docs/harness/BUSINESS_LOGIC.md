# 业务逻辑

## 公海重复邮箱处置（2026-12-01）

重复组的合并/删除只允许个人空间的平台管理员或 `pools:master_manage` 主数据管理者；组织空间 403，检查分组的 `contact_ids` 也只返回给主数据管理者。被移除记录只要在 `campaign_pool_recipients`、`campaign_recipients`、`campaign_views`、`link_clicks`、`bounces`、`reply_ai_events`、`reply_bounce_events`、`campaign_unsubscriptions` 或 `campaign_send_errors`（pool）中存在历史，就整笔 409 拒绝，避免删除投递快照、追踪归属或旧退订 UUID。事务按 ID 排序 `FOR UPDATE` 锁联系人，并与公海活动快照写入共用 `pg_advisory_xact_lock`；活动保存与 `attachPoolToCampaignTx` 也在资源行锁之前取同一把锁，避免“活动行/收件人行 + advisory”反向锁序。状态取最严格（`blocklisted` > `archived` > `active`）；有效组织剔除按 `(pool, organization)` 去重后转到保留记录，保留记录已有有效剔除时保留原值；合并还补齐池成员和组织分配成员（仅补缺，保留记录既有状态优先），删除不转移成员。空邮箱、`keep` 在移除列表、超过 100 条及组织/池范围外请求都拒绝。

列表的 `duplicate_email_count` 只在有效个人空间全局范围计算，要求对方联系人确有公海成员并排除空邮箱和当前行；组织空间不返回跨组织计数。导入结果的 `email_duplicate` 提示只对个人空间全局主数据管理者生成；导入预览通过批量接口检查前 5 行，最多 500 个唯一邮箱，组织空间不显示预览或结果提示，失败不影响导入。来源：`internal/core/pool_duplicate_resolve.go`、`internal/core/{pools,pools_tx,campaign_audience_tx}.go`、`cmd/pools.go`、`cmd/import.go`、`frontend/src/components/PoolChecks.vue`、`frontend/src/views/{Customers,Import}.vue`、`frontend/cypress/e2e/{pool-duplicate-checks,pool-email-duplicate-import}.cy.js`。

## 公海重复邮箱检查与提示（2026-12-01）

公海汇总页的只读检查面板先按 `pool_contacts.id` 去重，再以 `LOWER(email)` 分组，只返回同一邮箱对应两条及以上联系人记录的分组；同一联系人挂在多个公海仍计一次，空邮箱不参与。面板勾选的“比较组织”是可重复的 `organization` 集合，决定参与比较的 `allocation_department`；未提供时比较全部可见组织，空集合返回空结果。平台管理员沿用汇总列表的组织/个人范围与明文规则；组织空间只看到本组织分配成员（active/removed），非平台管理员邮箱始终脱敏。`pool_id` 跟随页面公海筛选，搜索不参与该检查，避免只命中组内一行时把组清空。

导入在订阅模式下预载同邮箱联系人并在事务内逐行比较：地址已存在于其他联系人（含文件内较早行）时增加 `email_duplicates` 计数和 `email_duplicate` 提示，列出已存在的组织名（不含邮箱），仍按原规则导入；`valid/created/existing/conflicts/invalid/duplicates` 语义、黑名单模式、客户编号冲突和事务回滚不变。新增/编辑表单的邮箱提示是只读请求，只返回数量和部门名，编辑时排除自身；不阻断保存，无读取权限时静默不显示。来源：`internal/core/pools.go::{QueryDuplicatePoolEmails,MatchPoolContactEmails,ImportPoolContacts}`、`cmd/pools.go`、`frontend/src/components/PoolChecks.vue`、`frontend/src/views/{Customers,PoolContactForm,Import}.vue`。

## 回信检测与处理开关（2026-11-05，v6.73.0）

`scan_enabled` 控制本邮箱是否自动检测；`ai_enabled`、`bounce_enabled` 只表示处理选择。总开关关闭后保留连接与两个子选项，后台候选和 AI/退信提交事务均必须重验，不能继续产生自动处理副作用。连接可先单独保存/测试，两项未选时不处理；各全局服务和邮箱生命周期继续独立生效。迁移仅第一次回填旧选择，重复升级不重启暂停；省略字段的旧 API 客户端按原子开关推断。来源：`cmd/reply_mailbox_scan_test.go`、`internal/migrations/v6.73.0{,_test}.go`、`frontend/cypress/e2e/reply-mailbox-config.cy.js`。

## 部门公海可见范围（2026-11-05）

组织空间的公海目录、minimal 选择器及直接详情只能返回当前部门实际绑定且未解除的分配与对应一级公海；投放授权不能替代分配，平台管理角色也不扩大该读取范围。停用但未解除分配仍可查看。客户数、退订人数、客户查询/筛选和导出均限定同一部门。个人空间显式平台管理及专用跨组织分配工作台保留独立授权。来源：`internal/core/pool_workspace_lists.go`、`cmd/pool_list_workspace_test.go`、`frontend/cypress/e2e/pool-workspace-permissions.cy.js`。

## 回信邮箱退信处理（v6.71.0，2026-11-05）

每个回信邮箱可单独开启 `bounce_enabled`，与 AI 分类共用 IMAP 连接、扫描间隔和验证状态；两者都关时只保存地址，不扫描。退信处理还必须全局 `bounce.enabled` 为真。扫描识别外层 `multipart/report; report-type=delivery-status` 或 `message/delivery-status`，嵌套在转发/附件中的 DSN 不处理；只使用 `Final-Recipient` / `Original-Recipient` / `X-Failed-Recipients` / `Status` / `Diagnostic-Code`，正文推断不参与动作。

匹配严格限定为该邮箱实际 `sent` 投递：优先用原始 `Message-ID`/引用定位，存在 `X-Listmonk-Customer` / `X-Listmonk-Campaign` 时做交叉校验，无引用时要求失败收件人唯一匹配；未匹配、歧义、跨工作区、头与投递不一致一律只写 `reply_bounce_events` 忽略记录，不改变客户。只有硬退信（5.x.x）按 `bounce.actions.hard` 阈值执行；软退信/unknown 只写 soft bounce。私域只设 `customers.status='blocklisted'`，不改列表成员（与现有退信策略一致）；公海只写来源组织的剔除记录。全局动作是 `unsubscribe`/`delete` 时只记录并写 `action_not_supported`，不执行删除或退订。

每封 DSN 的每个收件人在一个事务内重验邮箱、成员、组织、投递和客户，写入台账、bounce 和客户变更；事务失败不推进 IMAP 游标，重试由 `(reply_mailbox_id,message_key,recipient)` 唯一键幂等跳过。`RecordReplyBounceIgnored` 只写台账。处理记录与只读“检测最新一封”都按 `mailboxes:manage` + 所有者/组织经理/平台管理员授权，失败收件人按 `customers:sensitive_read` 脱敏，不返回正文或原始头。来源：`internal/bounce/mailbox/dsn.go`、`internal/core/reply_bounce.go`、`cmd/reply_ai.go::ingestReplyBounceDSN`、`cmd/reply_mailboxes.go::{InspectReplyMailbox,GetReplyMailboxBounceEvents}`、`internal/migrations/v6.71.0.go`、`frontend/src/components/ReplyMailboxSettings.vue`。

## 平台发件服务自动拉黑（v6.70.0，2026-11-03）

平台管理员统一管理 `private` / `pool` 两套独立规则，默认关闭，默认类型 1/3/6/8/9。私域覆盖个人/组织已有客户，公海覆盖共享联系人；普通查看/手动拉黑权限不授予自动化配置或明细读取。按部署时区独立安排每天时间或固定小时间隔，以最近1–31天日期范围获取全部失败记录后在服务器筛选，不要求批次、不把记录数视为 SMTP 尝试阈值。只 trim/lower 精确匹配，不创建或猜测修正邮箱。私域同时退订列表，公海影响全部组织；转移中、归档对象跳过，已拉黑幂等跳过。人工恢复前可先在对应规则添加排除名单；不自动恢复订阅或解除黑名单。

启用/更新已启用规则和手动执行要求15分钟内同 scope/version/config 成功预览，保存使旧预览失效；草稿预览零客户写入。手动run可传本次config，必须与当前版本的检查完全匹配；只执行客户处理，不保存或重排定时规则，取消不发送run/PUT。旧API省略config仍执行已保存规则。前端自动完成检查，用户不需要预览、保存、再预览。手动条件与未完成定时草稿隔离，隐藏的无效时间/间隔不进入手动请求。离页或切页签作废未确认检查，关闭确认且旧回调不能执行，返回必须重新检查。检查/保存/执行失败后刷新历史而不覆盖草稿/原始错误，历史失败可单独重试。执行前重验目标，全部客户变更与明细/成功状态原子提交；上游或存储失败无部分变更。scope advisory lock 跨进程隔离编辑/执行，未完成记录持久化并在恢复后标为 interrupted。逾期补一次，失败等下一计划，不高频自动重试。页面显示最新20条、明细50条分页，历史保留，不向普通报表用户或审计日志暴露明细邮箱。来源：`internal/providerautomation/{rules,service}.go`、`cmd/delivery_provider_automation.go`、`internal/migrations/v6.70.0.go`、`frontend/src/components/ProviderAutomation.vue`。

## 营销活动分组统计（v6.69.0，2026-10-30）

采用 B 方案，将列表分为营销活动、发送情况、客户互动、发送错误、退订相关人数；归属、受众及状态集中在活动信息，日期位于进度下方。错误列仅显示「有发送错误 / 无发送错误」，沿用原明细权限及历史诊断，不展示累计尝试数。退订仍为点击或确认的去重并集，不改变订阅状态。

只读 `campaign_delivery_counts` 视图按当前工作区有效快照汇总 `delivery_total/delivery_sent/delivery_pending/delivery_unavailable`，列表、详情、运行轮询共用，页面不逐活动调用概览。sent=已发送，pending/queued/deferred=待发送，failed/cancelled=无法发送（含重试耗尽、退订和失效取消）；暂时失败仍可重试者在待发送内。三类之和等于有效快照目标，不使用 `send_errors` 或目标减法猜失败人数。无快照时沿用持久目标/成功数，无法发送为 0；删除、转移或工作区失效的历史快照不推断补齐，因此当前范围目标可能与旧 `to_send` 不同。旧发送器视图 `campaign_send_counts`、调度、重试和所有状态均不变，迁移只安装视图。仍在运行的另一活动不会阻止已结束活动刷新持久统计。原型仅保留在 `codex/prototype-campaign-stats`（`d08a1093`），正式分支从 master 独立实现。

回归：`cmd/campaign_delivery_counts_test.go`（真实 PostgreSQL、混合受众、全组织、重试成功、无快照、工作区有效性、新装升级幂等）及 `frontend/cypress/e2e/campaign-stats-grouped.cy.js`（布局、运行刷新、错误/退订明细、手机边界）。

- **退订点击与确认对齐（2026-10-30，v6.68.0）**：`campaign_unsubscription_activity` 按活动/收件人合并精确匹配站点、活动和收件人令牌的追踪点击与确认事实。`unsubscribe_clicks` 为点击去重人数，`unsubscribes` 为确认人数，`unsubscribe_activity` 为两者去重并集，列表显示一项退订相关人数；报告 `status=all|clicked|confirmed` 共用同一视图，默认 confirmed 保持 API 兼容。点击本身不变更客户状态；只凭当前退订/黑名单不补确认，历史回填需成功自助 POST 审计与同一分钟对应状态变更，幂等保留首次时间、来源组织及投递状态。点击来源仍遵循追踪隐私与保留策略，明细仍按原权限脱敏。来源：`internal/migrations/v6.68.0.go`、`cmd/campaign_unsubscribe_activity_test.go`、`frontend/cypress/e2e/campaign-unsubscribes.cy.js`。

- **客户状态列与筛选（2026-10-30）**：黑名单与退订是独立状态，可同时标记。私域按当前列表/可见列表的现有订阅状态判断，公海按有效 source=unsubscribe 排除判断，组织成员及分配页只看对应组织；人工移除与其他组织退订不冒充本组织退订。私域 `contact_status` 与公海 `status` 在分页前筛选，导出及私域按筛选批量操作复用同一条件，权限与邮箱脱敏不扩大。页面默认全部状态，URL 保留条件并在更改时重置页码和勾选。来源：`internal/core/customer_status.go`、`cmd/customer_status_filters_test.go`、`frontend/src/views/Customers.vue`。

- **营销按轮重试（2026-10-30，v6.67.0）**：首次失败立即跳过，普通 SMTP 每次队列投递只尝试一次；全活动私域/公海共享最低失败次数轮次，先完成未尝试客户，再逐轮重试，queued 在途客户也阻止高轮次抢跑。无可领取但仍有在途客户时等待进度，不结束活动；无效/退订/转移/耗尽客户不阻塞，定向补发只比较已选客户。暂停、继续和重启依赖持久失败历史保序，不清空上限；日额度和错误阈值继续生效。非营销/opt-in 使用原网络重试设置。来源：`schema.sql::campaign_retry_queue`、`queries/campaigns.sql::{queue-campaign-customers,queue-campaign-pool-customers}`、`cmd/manager_store.go::nextPoolCustomers`、`cmd/campaign_retry_order_test.go`、`internal/messenger/email/campaign_retry_test.go`。

- **最高管理员私域列表钻取（2026-10-30）**：非个人 Key 的最高管理员按明确 ID 查看私域列表元数据与客户时可跨活动工作区；服务端内部派生 `InspectPrivateLists`，不接受客户端传入该能力。实际成员仍校验列表与客户 owner/org 一致，不扩展选择器、导出、导入、发送受众或批量写入。普通用户、组织管理员和个人 Key 沿用原边界。来源：`cmd/customer_list_inspection_test.go`、`frontend/cypress/e2e/customer-list-inspection.cy.js`。

- **活动退订人数（2026-10-30，v6.66.0）**：公开邮件入口确认 POST 才计数，按活动/私域或公海/收件人 ID 去重并保留首次时间；GET、资料编辑、后台批量退订、退信/AI 拉黑不计。偏好页仅撤销本活动关联订阅时归因。私域退订与事件同语句，公海来源组织排除与事件同事务，写事件失败不提交退订；公海 sent/sent_at 不被取消状态覆盖，其他组织分配不受影响。删除客户保留聚合事实，删除活动级联删除；迁移不虚构历史点击。明细按当前归属与敏感字段权限查询，不含公开 UUID，不允许用脱敏邮箱原文搜索。来源：`queries/customers.sql::{unsubscribe-by-campaign,unsubscribe-preferences-by-campaign}`、`internal/core/{campaigns,campaign_unsubscriptions}.go`、`cmd/campaign_unsubscriptions_test.go`。

- **营销收件人累计重试（2026-10-30，v6.65.0）**：`smtp_delivery.max_recipient_retries` 默认 3、0–1000，首次之外可重试 N 次（最多 N+1 次失败投递）；只约束 regular SMTP 营销，不改变单次网络重试、系统通知、事务邮件或 opt-in。判定键为活动/私域或公海类型/收件人 ID，来源为持久失败明细，不随暂停、恢复、重启、筛选或定向补发清零。failed/sent 不被 pending 回写覆盖，failed 不自动复活；超限客户保留失败列表和导出但不能补发。错误事件、累计数与终态同事务，失败历史不能持久化时暂停；额度延期、主动暂停和关闭不计失败。当前权限仍限制诊断读取，累计策略不因隐藏旧归属而重置。来源：`schema.sql::campaign_recipient_retry_exhausted`、`cmd/manager_store.go::RecordCampaignSendFailure`、`cmd/campaign_recipient_retries_test.go`、`internal/migrations/v6.65.0{,_test}.go`。

- **发件归属独立于受众（2026-11-05）**：公海与私域均使用活动所有者个人 SMTP，或活动所属组织中选定的发件池。切换受众/范围不改写来源、池、速率；个人空间选组织来源提示切换组织空间、隐藏邮箱并阻止提交。新建默认 personal，已有来源/池保留，管理员代管使用活动所有者配置。来源：`cmd/campaign_smtp_scope_test.go`、`frontend/cypress/e2e/campaign-smtp-defaults.cy.js`。

- **发件额度新建默认值（2026-11-11）**：新建个人 SMTP 账号的每日额度默认 50，组织 SMTP 账号仍默认 0（不限）。新建活动的发送安排中，个人来源每日上限按已启用发件邮箱数 × 50 自动计算，发件列表加载或来源切回个人时重新计算；用户手动修改后不再自动覆盖，切换发件来源会重新应用来源默认值，打开已有活动保留保存值。组织来源每日上限默认 2000、每分钟 200。来源：`frontend/src/components/PersonalSMTPSettings.vue::addServer`、`frontend/src/views/Campaign.vue::applyNewCampaignSMTPDefaults`、`models/campaigns.go::DefaultOrganizationSMTPRateLimit`、`frontend/cypress/e2e/{campaign-smtp-defaults,smtp-presets}.cy.js`。

- **个人轮询默认速率（v6.64.0，2026-10-29）**：新建个人 SMTP 活动、切回个人来源、API 未设速率及零值旧记录的兜底均为 5 封/分钟（平滑间隔 12 秒）；组织默认自 2026-11-11 起为 200，显式保存的自定义速度不改写。迁移仅调整列默认值，重跑不影响历史记录。来源：`models/campaigns.go::DefaultPersonalSMTPRateLimit`、`cmd/send_limits.go::normalizedCampaignSMTPRateLimit`、`frontend/src/views/Campaign.vue`、`internal/migrations/v6.64.0{,_test}.go`、`internal/messenger/email/delivery_limiter_test.go::TestCampaignPacingDefaultsAndIndependentCampaigns`。

- **图片依赖不变量（2026-10-23）**：保存、启动/排期和克隆按原所有者权限解析并补齐正文素材依赖，精确 ID 不回退到同名文件。发送管道先检查静态正文/模板，每封客户邮件在渲染和链接替换后再次检查；未解析的受保护地址、相对/blob/data 图片或无 MIME 部件的 CID 不得进入 SMTP。worker 对 `media` 错误立即暂停并保留待发送收件人，不受普通错误阈值影响。HTTP(S) 第三方图片只保证 URL 形态，网络可用性和客户端远程图片策略需单独验证。来源：`internal/core/campaign_media_references.go`、`internal/manager/{media_guard,pipe,manager}.go`。

- **概览筛选与选中补发 UI**：失败客户查询、分页、导出使用相同已应用的搜索/原因/目标组织条件；未提交的搜索输入不影响导出。勾选仅限当前页、由服务端 `can_retry` 与逐行 `retryable` 同时控制，筛选/翻页/刷新后清空，不把过滤条件当成补发身份或授权。运行中刷新只同步活动状态，不重置编辑器正文。来源：`frontend/src/components/CampaignDeliveryOverview.vue`、`frontend/cypress/e2e/campaign-delivery-overview.cy.js`。

- **失败客户与定向补发（v6.63.0）**：`send_errors` 是失败尝试次数；概览「失败客户」是有失败事件且当前仍未发送的去重收件人数。失败名单按最新事件显示分类/原因，成功发送者退出当前名单但保留历史错误报告。仅暂停活动可选 1–500 名当前可投放的失败客户，整单校验、原子选择，发送管道只领取选中快照；正常额度、SMTP 和公海组织分配规则继续执行。选中耗尽后还有其他未发送者回到暂停，全部完成才结束；普通继续发送清除定向选择。来源：`internal/core/campaign_failed_recipients.go`、`cmd/campaign_failed_recipients.go`、`queries/campaigns.sql`、`cmd/manager_store.go`。

- **BestEDM 平台报表（2026-10-20）**：发件服务菜单、页面与所有只读接口（含账号资料、安全配置状态、日志和 Excel）需独立 `delivery_provider:get`，最高管理员默认可用；账号保存/连接测试仍仅限最高管理员。新权限默认不授予普通角色，工作区或普通设置/邮箱/组织管理权限不扩大授权；个人 API Key 的路径 allowlist 不变。先保存凭据再测试，空密码仅在账号不变时保留；版本冲突/旧测试不能覆盖新凭据，密码和原始上游错误不进入 API 响应或审计。页面与接口只有真实数据源，请求失败即报错，不回退样例或零值。数据按上游返回汇总、缺字段显示未知；发送分析中批次候选从日期统计去重，下拉选择和点击行同步查询已应用范围；批次按组内最新统计日期倒序、组内记录倒序，分页不拆组。邮箱搜索与 Excel 同口径；页面与导出使用 `group_by=email` 对当前范围忽略邮箱大小写、去除首尾空白后汇总，保留每类错误说明及次数，不跨范围累计，也不把记录出现次数当成 SMTP 尝试次数；原始接口默认保留逐条记录。旧响应不得覆盖新批次。“查日志”带上邮箱与当前批次，按该批次最早统计日期查询一次；未选批次时取全部已加载统计最早日期，无有效日期则取已应用范围起日，不使用未提交草稿。统计日期不推断为真实发送日期，仍支持手动改期，不轮询或自动跨日重试。SMTP 无效地址按日期归属，发送任务/统计记录 ID 不混用，不自动关联 Listmonk 活动或改写发送状态。来源：`cmd/delivery_provider.go`、`internal/bestedm/client.go`、`frontend/src/views/DeliveryProvider.vue`。

- **BestEDM 失败地址导出可删除标记（2026-11-11）**：分组行只要任一错误分类为 1（邮箱不存在）、8（无效地址）或 9（格式错误）即导出“可删除=是”，其余为“否”；逐条导出按该行 `error_type` 判断。列文案随 `lang` 本地化，单元格用绿/灰底色和字色区分；该标记只辅助判断，不自动删除客户或地址，也不改变接口 JSON 结构或页面行为。来源：`cmd/delivery_provider.go::QueryDeliveryProvider`、`cmd/delivery_provider_failures.go::providerFailureDeletable`、`cmd/excel_exports.go::exportSheet.addRow`、`i18n/{en,zh-CN,zh-TW}.json`。

- **BestEDM 失败地址客户编码（2026-11-11）**：分组失败地址按邮箱匹配调用者可见的私域客户/公海联系人（平台管理员覆盖全部私域和一级公海；组织经理按本组织、普通成员按本人，公海按有效分配）后，把命中的 `customer_code` 去重、忽略大小写并用 `, ` 连接，展示在邮箱右侧；无命中或编码为空留空，不生成占位。页面搜索、接口 `search` 与 Excel 导出共用同一匹配与过滤结果，搜索逐条匹配邮箱与客户编码，不匹配拼接后的编码串；导出在邮箱后新增客户编码列，仍不向上游透传本地搜索。来源：`cmd/delivery_provider.go::QueryDeliveryProvider`、`cmd/delivery_provider_failures.go::providerFailureCustomerCodes`、`frontend/src/views/DeliveryProvider.vue::customerCode`、`cmd/delivery_provider_test.go`、`frontend/cypress/e2e/delivery-provider.cy.js`。

- **BestEDM 日期范围内按类型筛选（2026-11-03）**：全部批次不要求选择批次即可查询任意错误类型；后端按日期以 `type=-1` 获取全部失败记录，按 `error_type` 及邮箱搜索筛选后才聚合或导出，次数只统计所选类型。已有 `task_ident` / `task_id` 查询保留上游类型条件；不自动逐批次请求，不从日期记录推断批次归属，保留上游失败与 4 MB 上限错误。来源：`cmd/delivery_provider.go::QueryDeliveryProvider`、`frontend/src/views/DeliveryProvider.vue::refreshFailures`、`cmd/delivery_provider_test.go`、`frontend/cypress/e2e/delivery-provider.cy.js`。

- **BestEDM 失败邮箱 XML 兼容（2026-11-03）**：仅转义失败地址纯文本 `<email>` 字段中未转义的 `&`，随后严格解析；已有实体、CDATA、注释、属性和其它字段不变。原始邮箱、重复记录、错误分类和说明全部保留，页面聚合及 Excel 共用同一修复入口，其它 XML 错误仍整单报错，不跳过记录。来源：`internal/bestedm/failure_xml.go`、`internal/bestedm/client.go::Failures`、`internal/bestedm/client_test.go`。

- **EML/MSG 正文导入（2026-10-20）**：用户确认替换后，本地解析 EML 或 Outlook MSG，优先 HTML、其次纯文本；只上传正文引用且唯一匹配的内嵌图片，重复 CID 不重复上传，普通附件/邮件头不导入。校验全部引用后才开始上传，全部成功后才替换正文、切换编辑格式并关联媒体；取消、解析或上传失败不得覆盖原草稿，部分成功上传的素材保留在媒体库且明确提示。导入中阻止保存/预览，只读活动不可导入，不自动保存或发送。来源：`frontend/src/components/{Editor,EmlImport}.vue`、`frontend/src/utils/{importEml,emlParser.worker,msgParser,msgParser.worker}.js`。

- **活动编辑器占位符插入**：活动内容页的客户占位符按钮只能写入当前可编辑正文的光标/选区；插入替换选区并把光标放在占位符末尾，重复点击继续写入同一位置，撤销/重做由各编辑器原生历史栈处理。富文本按当前行内标签保留格式，备用纯文本和可视化文字字段分别使用自己的选区；只读活动禁用插入。来源：`frontend/src/views/Campaign.vue::onInsertPlaceholder`、`frontend/src/components/{Editor,RichtextEditor,CodeEditor,VisualEditor}.vue`、`frontend/src/utils/insertInputText.js`。

- **分配页签状态（2026-10-19）**：页签切换与目标选择不切换工作区、不重建外层列表。缓存只在当前工作台/目标有效；切组织清理，写入成功使缓存失效后局部重查，不能用客户端缓存替代后端动作/版本校验。旧页签未完成请求不覆盖当前页签；未保存信息草稿在页签间保留。来源：`frontend/src/App.vue::routeViewKey`、`frontend/src/components/PoolAllocationWorkbench.vue::changeTab/refresh`。

- **跨组织公海分配（v6.61.0）**：`pools:allocation_platform_manage` 仅扩大分配管理范围，不扩大主数据、投放、查看/导出或组织身份。创建不自动授权；成员移除/恢复仅作用于目标关系，不改黑名单和其他组织。分配启停独立于投放授权，解除保留历史且无未结束引用，恢复绑定返回停用。组织/来源/分配锁、乐观版本、批量事务与原子审计保证写入边界；claim 与 SMTP 前复核分配、成员和授权，已进入 SMTP 不可撤回。普通组织发送要求投放授权，显式全组织发送策略独立但不绕过分配停用。来源：`cmd/pool_allocation_management.go`、`internal/core/pool_allocation_management.go`、`cmd/pool_allocation_management_test.go`、`queries/campaigns.sql`。

- **活动受众改名传播（2026-10-19）**：重命名客户列表必须同时更新两类活动受众快照。私域列表按 `customer_list_id` 关联；公海受众行 `customer_list_id` 为 NULL、按 `pool_id` 关联，历史 SQL 只覆盖前者，导致公海池改名后活动列表页长期显示旧池名。现两条 UPDATE 放在同一个数据修改 CTE 中执行（`p` 追加 `customer_list_id IS NULL` 与 `c` 保持不重叠，避免同一行被两侧各更新一次而整体报错），主查询只读 `l`，因此返回值不再依赖活动引用数量——旧写法 `FROM l, c` 在列表没有任何活动引用时返回 0 行，会被上层当成“列表不存在”。来源：`queries/customer_lists.sql::update-customer-list`、`internal/core/workspace_resource_writes.go::UpdateListInWorkspace`、`internal/core/lists.go::UpdateList`。

- **公海客户编辑**：`pools:master_manage` 和 `pools:contacts_edit` 可编辑一级公海共享联系人的全部字段，`pools:contacts_name_edit` 只能编辑名称；列表页和 `/admin/pool` 汇总页按权限显示编辑入口，组织分配列表可作为只读上下文传入一级公海 ID。`PUT /api/customer-lists/:id/pool-contacts/:contact_id`（及 `/api/pools/:id/contacts/:contact_id`）在事务内重验列表成员关系、当前组织分配范围、邮箱/回信地址和启用组织分配部门；名称-only 请求服务端保留所有其他字段。部门变更只补齐新组织分配，不删除既有分配历史。重新填写邮箱会把 archived 联系人恢复 active，blocklisted 状态不被覆盖。非平台管理员响应仍使用安全 DTO 脱敏邮箱；编辑时回传脱敏邮箱按“未修改”处理，避免覆盖真实地址。

- **公海客户导入异常报告**：统一导入结果完整保留所有行级校验错误、文件内重复行和客户编号冲突（不截断前 200 条）；前端可按异常类别筛选、搜索、分页查看行号/客户编号/分配部门/原因并打开单条详情。Excel 报告导出全部异常，不受当前页面筛选/页码影响；导入响应和报告均不含邮箱，避免泄漏上传文件中的敏感联系信息。来源：`internal/core/pools.go::ImportPoolContacts`、`models/pools.go::PoolContactImportResult`、`frontend/src/views/Import.vue`、`frontend/cypress/e2e/pool-multi-email-import.cy.js`。

- **活动克隆模板引用（2026-10-12）**：同空间且目标所有者可以正常发送使用原模板时，复用 `template_id` 与模板素材，不因克隆活动而增加模板库记录；个人空间要求活动所有者不变。跨空间及他人私有模板依赖仍独立复制，平台管理员巡查权限不得当作模板复用授权。活动自身素材保持独立复制，组织/资源/素材图与目录权限继续在锁内重验；可视化无模板引用规则不变。已有模板副本不自动清理，复用后的模板编辑影响所有引用它的活动。来源：`internal/core/workspace_actions.go::{CloneCampaignForWorkspaceWithSource,canReuseCampaignTemplate}`、`cmd/campaign_clone_test.go`。

- **发送错误明细（v6.60.0）**：每次失败事件与活动总错误数同语句保存，事件快照按客户、具体错误、分类、阶段汇总，重试不覆盖。查询/Excel 导出都要求活动 owner 边界、列表授权与收件人/客户查看能力；导出按私域/公海源类型分别检查导出授权。私域具体诊断由独立 `campaigns:private_send_error_details` 控制显示、搜索和导出；无授权仍能查看分类、状态码和次数，敏感读取权限不替代诊断授权。私域邮箱仍由敏感权限脱敏/搜索门控制。公海非平台用户邮箱和诊断始终脱敏。普通用户不能读取转移活动前所有者快照或已转移私域客户的错误明细，删除活动清理事件。额度/主动停止不生成事件，缺历史明细的次数单独提示，追踪关闭也能诊断发送失败。来源：`cmd/campaign_send_errors.go`、`internal/core/campaign_send_errors.go`、`cmd/campaign_send_error_report_test.go`、`internal/manager/send_failure.go`。

- **活动发送错误**：`send_errors` 原子累计普通与公海收件人的失败尝试（包含渲染与发送前路由错误），重试失败重复累计，重试成功、暂停续发及重启保留；每日额度延期和主动停止/关闭不计入。错误不是失败收件人数或退信数，旧活动升级默认零且不猜测历史。渲染失败归还 pending 并参与本轮 `MaxSendErrors` 暂停阈值；无阈值时仍计数。列表及实时统计使用同一持久化字段。来源：`cmd/manager_store.go::RecordCampaignSendError`、`internal/manager/{manager,pipe,send_errors_test}.go`、`internal/migrations/v6.59.0.go`。

- **活动每日上限（2026-10-29）**：只消耗当天成功发送数，失败尝试、暂停与重试不额外消耗额度。queued 仅预占防超发；预占满额由 producer 本地等待 worker 结果，失败归还容量后继续，成功满额且仍有未发送收件人才延期，全已发送直接完成。普通/公海成功状态、每日计数与累计数同事务且幂等，活动行先于收件人行加锁；结果写入/失败归还出错须暂停，停止和关闭须中断 producer 及投递进度等待，暂停仍由收件人重置释放 queued 预占。来源：`cmd/{send_limits,manager_store,campaign_daily_limit_test}.go`、`internal/manager/{manager,pipe,daily_limit_test}.go`、`queries/campaigns.sql::mark-campaign-recipient-sent`。

- **活动暂停/继续**：手动状态变更与停止信号必须作为同一个生命周期操作执行，后台仅可从 running 完成、自动暂停或额度延迟；额度延迟及普通/公海收件人状态更新同事务。手动停止优先于旧管道的自动错误/SMTP 原因，旧管道不能把快速恢复的活动标为完成或再次暂停。已经进入 SMTP 的投递可完成并记 sent，未发送 queued 清理成 pending，恢复保留启动时间、历史 sent 和每日使用量，并重新验证当前发件条件；素材继续使用远程链接。来源：`cmd/campaigns.go::UpdateCampaignStatus`、`cmd/manager_store.go::{UpdateRunningCampaignStatus,DeferCampaign}`、`internal/manager/{manager,pipe,pause_test}.go`、`cmd/{campaign_pause_test,email_media_resume_test}.go`。

- **活动通知与错误率窗口告警（v6.74.0）**：生命周期通知收件人为 `app.notify_emails` 加活动 owner，系统名单与 owner 分别发送、互不可见；多个 owner/额外地址也逐个单独发送，避免额外收件人互相暴露。owner 账号禁用或无邮箱时只发系统名单。完成、错误阈值自动暂停、个人 SMTP 或组织发件池 SMTP 不可用、手动暂停/取消、每日额度延期都有邮件；手动暂停/取消原因带操作人，延期带部署时区恢复时间。错误阈值暂停只对 running 生效；若本轮先达到每日额度、活动已持久化为 deferred，则发送延期的真实终态通知而不是静默跳过（不得把暂停邮件发成与实际状态不符）。手动暂停的 cleanup 分支不重复发送。窗口告警独立于 `max_send_errors`：只统计 running 活动在 `send_error_alert_window` 内的 `campaign_send_errors` 事件数，达到阈值后向 owner 和系统名单告警，按 `campaign_send_error_alerts` 抢占冷却，不自动暂停；零成功发送释放本次 claim，部分成功保留。非 passive 实例才运行监控。告警邮件不含邮箱、错误原文或客户敏感信息；日志中的收件人也做脱敏。来源：`internal/notifs/notifs.go`、`internal/manager/{manager,pipe,notification_test}.go`、`cmd/{campaigns,campaign_notifications_test,send_error_alerts,send_error_alerts_test}.go`、`internal/migrations/v6.74.0{,_test}.go`。

- **客户列表删除与客户清理**：单个及批量（ID/筛选结果）删除列表默认保留客户。显式 `delete_customers=true` 只删除全部成员关系均在本次所删列表内的可维护客户，客户还属于其他列表（含归档、已退订）则保留；不清理无关孤立客户，不删除他人/其他工作区或待转移客户。公海同样保护其他一级公海及存续组织分配的共享联系人，分配删除不得清除主数据。私域另需客户删除权限，公海沿用主数据权限，个人 Key 另需客户写入 scope。先确认列表，再弹窗选取消/仅删列表/同时删除；两步中关闭或取消均不写入。Core 先锁客户再锁列表，重查共享关系及新增关联竞态，删除同事务，审计保存选项及实际删除数。来源：`cmd/customer_lists.go::{DeleteList,DeleteLists,requireListCustomerDeletion}`、`internal/core/list_customer_deletion.go`、`frontend/src/views/CustomerLists.vue`。

## 业务权限不变量（v6.56.0）

- 五个模块呈现 20 项易懂权限名称，见 [业务权限说明](../docs/content/business-permissions.md)。不预设角色；旧角色部分授权保存不扩权。
- 功能动作与数据范围取交集；所有者和组织经理不能绕过查看、导出、统计或私域敏感权限。
- 私域删除独立于维护；没有敏感权限时列表、明细、写响应、导出和收件人/退信记录保护邮箱、UUID、属性及含身份信息的元数据，省略字段的编辑保留原值。
- 公海组织分配、主数据、投放授权互不隐含；创建普通组织分配不得新增或恢复投放授权。委派主数据维护者仍收脱敏 DTO。
- 私域与公海客户邮箱统一使用星号 `*` 打码，示例 `liuxin@gmail.com` → `liu***@gmail.com`；保留前三位前缀，剩余部分逐位替换，三位及以下的用户名全部遮罩。页面、API 与导出沿用相同格式和现有权限边界。来源：`cmd/customers.go::maskEmail`、`models/pools.go::MaskPoolEmail`。
- 全局模板也需要查看/维护权限；改变共享范围及共享目录放置另需共享权限。共享模板的私有素材关联例外不绕过素材使用权限。
- 邮箱选用与配置独立，前者不返回凭据，后者不授予活动发送。原所有者、组织管理、API Key 与归档边界继续校验。

## 核心对象

- **发信媒体链接（v6.58.0）**：媒体使用授权后才签发独立随机收件人链接，图片以正文 `img src`/背景图远程加载；未引用的普通文件在正文栏尾部集中显示，按媒体 ID 排序，首件使用封面（类型、原始文件名和主要下载动作）；后续文件以紧凑行呈现。默认与自定义包裹模板跟随实际正文插槽，可视化邮件在正文列内、已识别的退订区前插入。自 2026-11-26 起该区文案由活动 `campaigns.attachment_lang`（v6.75.0，默认 `en`）统一决定，可选 en/zh-CN/zh-TW/es/fr/de/pt/it/ru/ja/ko，对活动内所有收件人一致，不读取客户属性；邮件正文无法按收件设备语言自动切换，预览与发送使用同一活动语言。Office 文件查看转到微软在线预览（微软服务器读取该能力链接），PDF 直接查看，其他文件仅下载；下载仍用原收件人文件 URL 加 `download=1` 返回原始字节与文件名。已引用的文件仅更新现有链接，纯文本仍保留原始文件名与 URL。不发送媒体库文件 MIME，事务 API 临时上传的原始附件仍作为 MIME 发送。新发、测试、暂停/延迟续发、事务模板媒体共用发送准备；试发只编译一次并保留已选或已保存模板的附件；预览未关联媒体额外要求 `media:get`，个人 API Key 还需 `media:read`；已开始且部分投递的历史活动暂停恢复后重新加载素材，剩余收件人直接切换到链接，保留原始正文、启动时间及已发送记录，不重发已发送收件人。重启不更改已寄出链接，精确媒体 ID 不回退到同名克隆。匿名路由仅允许能力指定的精确文件；删除/替换/待转移/归属变化/组织归档后拒绝访问，目录权限变化只控制新发送授权。来源：`cmd/email_media.go`、`cmd/email_media_resume_test.go::TestStartedCampaignResumesWithRemoteMedia`、`internal/manager/linked_media.go`、`internal/migrations/v6.58.0.go`。

- **工作区**：个人工作区或组织工作区；请求必须先解析并验证当前用户的成员资格和组织状态。
- **组织目录**：可进入组织与实际成员组织分别维护；最高管理员可进入未加入的活跃组织，但“已加入组织”和个人资源迁移目标仍只取真实成员关系。刷新失败不能当作空列表，也不能把网络错误当作成员资格撤销；业务组件必须等启动的目录与工作区校验完成后初始化。共享目录由 `refreshOrganizationDirectory` 原子更新，并发调用共用一次请求；每次真实 API 响应及后端权限校验仍为权威。
- **客户列表与客户**：客户列表承载客户集合；普通列表默认个人私有，在组织工作区可选择组织内共享列表元数据，客户记录始终归属创建者。组织成员可查看共享列表的名称与统计，但不因此获得客户明细、导入、批量修改或发送权限；组织经理可以在当前组织检查成员资源，但不能代替所有者修改或发送。客户新建/编辑/普通导入只允许当前操作者拥有的列表，一级公海仍由独立授权路径处理。直接导出仍由 `customers:export` 控制并保持工作区、所有权和打码边界。
- **模板与活动**：模板和活动支持 `private`、`organization`、`global` 可见性；可见不等于可使用、修改或发送。
- **媒体与逻辑文件夹**：媒体二进制仍由 provider 平铺保存；`media_folders` 保存工作区目录树和个人/组织/全体权限，`media.folder_id = NULL` 表示根目录。目录内媒体按目录与全部祖先权限读取/使用，全体目录可跨工作区读取；目录改名/改权限/移动/删除需要创建者或所选工作区平台管理员及 `media:manage`。上传和嵌套创建仍限本工作区，媒体归属移动还必须由媒体所有者通过 `manage` 检查，空目录才允许删除。归档组织的共享目录不可继续公开。
- **用户与角色**：系统用户角色、客户列表角色、组织成员/经理角色和个人 API Key 是独立边界，权限只能收窄，不能扩大资源所有权。
- **一级公海与公海分配**：一级公海保存全局联系人主数据；公海分配只保存一级联系人到组织的分配关系，不复制邮箱。每个“一级公海 × 组织”只允许一个已绑定公海分配，公海分配的手动移除、回复退订和投诉均产生组织维度的逻辑剔除状态，并在一级公海中可见该组织的剔除标记。一级公海与公海分配的联系人在“客户”视图中随所选列表就地展示（仍是独立存储与安全 DTO，不伪装成普通客户），不再有单独的查看页面。
- **公海统一导入**：必须映射客户编号/客户编码、姓名、邮箱、分配部门列；客户编码与姓名内容允许为空或仅含空白，规范化后保存为空字符串，邮箱和分配部门内容仍必填。普通与黑名单导入一致，客户编码和姓名仍参与身份比较和去重，不同身份的空编码客户不产生编码冲突。另支持可选回信邮箱 `reply_to`；其他列忽略。`email` 单元格可包含多个地址，解析层按分号、逗号、换行、斜线、竖线及备注文本拆成多条联系人记录，每条复用源行的支持字段和行号；重复地址交由核心去重，无法解析的片段保留并按原行报告错误。扩展后的联系人数仍受 100000 上限约束。分配部门须匹配启用组织；非法回信地址拒绝整行，旧四列模板兼容。同身份重新导入更新回信邮箱而不增加联系人，空值清除。公海分配成员和黑名单保护沿用既有规则。来源：`cmd/pools.go::splitPoolImportEmails`、`parsePoolContactImportRows`、`internal/core/pools.go::ImportPoolContacts`。
- **私域客户编码导入**：订阅导入保留客户编码列映射要求，内容允许为空或仅含空白，CSV、ZIP 内 CSV 与 XLSX 使用同一行校验。新客户保存空编码，按工作区、所有者与邮箱匹配已有客户时，空值保留已有编码。来源：`internal/subimporter/importer.go::{LoadCSV,LoadXLSX,enqueueRow}`、`queries/customers.sql::upsert-workspace-customer`。
- **公海回信邮箱**：组织仍拥有唯一统一回信设置 `organizations.reply_mailbox_id`，公海分配不拥有邮箱凭据。活动配置比较“列表回信邮箱”和“组织回信邮箱”：前者仍取每条导入记录的 `reply_to`，v6.55.0 逐客户按 `pool_reply_priority` 解析，默认列表优先（`contact_first`），可选组织优先（`organization_first`）；空值回退。列表记录无地址时组织邮箱必须启用，AI 模式还需收件连接已验证，双方均缺失则阻止发送。2026-11-27 起单条 `reply_to` 可写多个地址（英文或全角逗号、分号分隔），入库前规范化为 `a@example.com, b@example.com` 并忽略大小写去重；整串写入发信的 `Reply-To`，回信同时送达全部地址。优先级仍只选择一个来源，不会把客户列表与组织地址合并。来源：`internal/core/pool_reply_routes.go::normalizePoolReplyTo`。
- **回信地址与 AI 收件**：普通 Reply-To 仅需地址，保存后可用；开启 AI 才要求收件凭据，先保存再以 ID 测试已保存连接，密码不返回前端。连接修改清除验证，AI 扫描要求全局开关、邮箱开关及验证通过。关闭 AI 保留旧收件配置但不自动代收普通地址；停用或离组保留状态不会因保存而恢复。`reply_ai.scan_interval` 统一控制 AI 检查及已验证保留邮箱的离组转发，默认 60s，可配置 10s–24h。

## 业务审计日志

- `audit_events` 只记录低频业务操作和自动化生命周期，不替代打开、点击、收件人状态或退信事实表。稳定动作名使用英文点号命名，例如 `campaign.status_changed`、`customer.import_started`、`reply.forward_failed`、`audit.exported`。
- 每条记录必须绑定当前工作区（个人空间用 `organization_id = 0`；组织历史保留组织 ID，即使组织删除也不转成个人记录）、操作者类型、结果和对象；浏览器用户/API Key 需要保留用户与 Key ID，后台处理使用 `system`，外部退信使用 `webhook`。查询接口只能读取当前工作区。
- 审计元数据只允许稳定 ID、状态、原因码、数量和诊断摘要；低频对象可附带截断后的 `object_details` 名称/文件名/主题/状态快照，认证操作者可附带 `actor_details` 的名称/用户名。查询在 `actor_user_id` 仍存在时关联用户表展示当前用户名/名称；登录成功在会话建立前绑定用户，失败登录只保存尝试的用户名，媒体移动保存文件名及源/目标目录摘要。不得写入密码、API Key 原文、SMTP 凭据、邮件正文、附件、客户完整收件人集合或可恢复的隐私导出内容。错误原因写固定 reason code，详细错误留在运行日志。
- 活动发送器记录启动、启动失败、完成、暂停、取消和延迟；`campaign_recipients.status = sent` 的含义仍是消息交给 messenger，不等同于服务商最终送达。打开/点击继续只写专用统计表。
- **活动历史快照（v6.72.0）**：删除客户、公海联系人或同时删除客户列表不得改变已完成/已取消活动的计划、已发送、未发送和失败客户统计。`campaign_recipients` / `campaign_pool_recipients` 保留历史快照，源 ID 不再级联删除；实时发送仍必须 JOIN 现存客户/联系人。`campaigns.planned_total` 首次启动后只增不减，`sent` 只增不减；无快照时报表用 `campaign_daily_usage`，失败客户用 `campaign_send_errors` 回退。来源：`internal/migrations/v6.72.0.go`、`internal/core/campaign_delivery_overview.go`、`queries/campaigns.sql`。
- 审计写入在业务处理后独立执行，失败不能回滚已完成业务；需要原子审计的事务必须使用 `internal/audit.Writer.RecordTx`，并在对应事务内补充测试。

## 请求与发送流程

- **直接导出**：私域/黑名单、公海单列表和汇总、客户资料、审计日志、活动发送失败报告以及用户/成员空模板统一为 Excel；订阅者自助导出发送 XLSX 附件。`lang` / `X-Listmonk-Language` 仅影响当前请求，缺译回退英语；权限和工作区筛选在生成前执行，现有敏感字段脱敏继续生效，自定义字段使用配置标签。标识符不可丢前导零，时间统一 UTC，超行数续表、超单元格限制报错，不静默截断。文件完整生成后下载，临时文件清理，不创建持久导出任务。来源：`cmd/excel_{exports,customer_exports,import_templates}.go`、各 `Export*` handler。
- **公海导出边界**：导出需要 `pools:export` 并保持组织分配和来源成员范围，除平台管理员之外邮箱始终脱敏，回信地址保留；勾选仅收窄已有授权和筛选结果，不因维护权限获得明文。转私域仍由操作者填写“转入私有”原因，恢复分配后不展示旧原因。

1. `internal/auth` 验证 session、Basic/token 或 Bearer API Key，并绑定身份与 Key scope。
2. `cmd/organizations.go` 解析选定工作区；服务端重新验证组织活动状态和成员资格。
3. `cmd/workspace_permissions.go` 与 `internal/core/workspace.go` 分别应用传统功能权限和资源 `read`/`use`/`copy`/`manage` 检查。
4. 写入在事务中锁定并重新验证组织、所有权和转移状态，避免检查后状态变化造成越权。
5. 活动通过 manager 生成消息，经 messenger 投递；跟踪、退订、归档和退信由对应后台模块处理。

## 媒体文件夹不变量

- 目录名称在同一工作区、同一父目录下大小写不敏感唯一；空字符串、`.`、`..`、路径分隔符及 Windows 保留标点拒绝。根目录由 `NULL` 表示，不创建虚拟数据库行。
- 创建子目录、移动目录和移动媒体都必须验证源/目标属于同一工作区；目录移动不得把节点放入自身或自身子孙节点。组织成员资格和组织活动状态在写事务中复核。
- 删除目录不会递归删除媒体或子目录，只允许媒体数和子目录数均为零；媒体移出目录或被组织生命周期迁移时归属会置为根目录，provider 对象不受影响。用户物理删除时只清理该用户的个人目录，组织目录保留并清空创建者引用，目录内媒体同样回到根目录。
- 文件上传的 `folder_id` 只能指向当前工作区可读目录；列表查询可浏览全体共享目录。不带该参数返回可读媒体（包含全体共享目录），根目录媒体仍受旧的工作区资源边界约束。目录内媒体直接 URL 不得绕过祖先权限；URL 文本不因目录操作改变。

## 公海投放与回件邮箱不变量

- 最高管理员向组织划分一级公海时，在公海管理窗口选择“目标组织”。该选择只决定公海分配和联系人分配的组织归属，不切换当前工作区、不要求管理员加入组织，也不产生 `organization_members` 记录；组织统一回件邮箱由组织经理在自己的工作区设置，或由具备 `organizations:platform_manage` 的平台组织操作员在管理组织页面选定目标组织后设置（管理组织 -> 组织回信邮箱，`PUT /api/organizations/:id/reply-mailbox`），公海分配本身不再携带回件邮箱，普通组织用户只能操作当前组织的公海分配。
- 公海主数据新增与导入需 `pools:master_manage`；分配部门必须匹配启用组织，不自动创建组织。合法联系人加入已有同组织分配，后建分配回填同部门联系人。创建分配需 `pools:manage`，普通成员在当前组织且已有投放授权，跨组织目标还需 `pools:delivery_manage`。Core 锁定组织并重验状态、成员与授权。
- 公海客户汇总按“一级公海 × 联系人”展示；同一联系人属于多个公海时保留多行和各自的所属列表、移除状态，不跨公海去重。搜索、计数、分页与导出必须使用同一工作区可见范围。组织空间所有账号只能读本组织分配成员，非最高管理员邮箱脱敏；平台管理员在个人空间可跨公海查看完整记录。
- 仪表盘的私域客户、公海客户和公海列表分别统计：`private_customers` 沿用当前工作区普通客户的所有者边界，`pool_customers` 按“一级公海 × 联系人”成员行统计总数、正常和已移除，`pool_lists.total` 只统计启用的一级公海列表，不把组织公海分配当作独立列表；平台管理员看全局，组织用户只看本组织分配及已授权列表，个人空间两项公海统计均为零。`customers` 字段作为旧客户端的私域兼容别名。
- 公海列表明细中的已绑定/未绑定之和等于一级公海总数；仅启用公海、启用分配列表和启用组织组成有效绑定，未关联一级公海的分配不计入。绑定组织数去重；普通组织工作区的绑定、分配和组织数只计算本组织，即使同一公海另有其它组织绑定也不跨界统计。来源：`internal/core/dashboard.go`、`internal/core/dashboard_counts_db_test.go`。
- 邮件打开地图的城市汇总按国家、地区、城市三者分组，同名异地城市不合并；没有城市名的定位行保持未知，不能用地区或国家冒充城市。国家切换和城市聚焦只展示当前活动报告接口已授权的聚合；空数据或失败清除旧热点并保留底图和国家选择。来源：`frontend/src/{components/CampaignGeoHeatmap.vue,utils/campaignGeo.js}`、`frontend/cypress/e2e/campaign-geo.cy.js`。
- 组织在公海分配手动移除联系人时，只写入 `(一级公海, 组织, 公海联系人)` 的剔除记录，不删除一级公海联系人，也不影响其他组织。该组织后续选择一级公海投放时，收件人解析必须过滤这条记录。客户视图的一级公海「已移除客户」汇总各组织尚未恢复的移除/剔除记录，按联系人 ID 去重；组织视图只看本组织。无分配的联系人仍在「公海客户」中，恢复分配后重新回到该栏。
- 一级公海活动和公海分配活动在生成投递快照时都必须保存一级公海联系人内部 ID、目标组织、实际来源公海分配和最终回件邮箱；同一活动内按联系人内部 ID 去重。
- 公海邮件中的打开像素和追踪链接使用该投递快照对应的公海联系人 UUID；公开端点只为活动内有效收件人记录个体事件，点击还需活动与目标链接关联。打开与点击按公海联系人 ID 计数，发送分母按实际成功投递时间计数；未启用个体追踪时只记录活动级事件。公海收件人明细受 `pools:get` 和本组织边界约束，非最高管理员的邮箱必须脱敏、UUID 不得回传。
- **附件区链接点击统计（2026-11-30）**：附件区在发送时才拼接进正文，晚于逐收件人的自动追踪，因此必须由发送 worker 在拼接后补做一次可幂等的自动追踪改写（`internal/manager/message.go::Manager.linkCampaignBody`）；正文已有的 `/link/` 地址不得二次包装。追踪遵循活动 `auto_track_links` 与 `privacy.disable_tracking`；纯文本活动不改写；图片附件保持远程 `<img src>`，不计点击。点击计入活动链接报表，独立点击人统计仍要求 `privacy.individual_tracking`。试发没有投递管道，保留直接 `/email-media/` 链接：试发地址可能不在活动收件人快照中，公开端点会拒绝其个体点击并污染统计。预览不签发追踪地址。来源：`internal/manager/{message,manager}.go`、`internal/manager/message_test.go`。
- **链接报表分类（2026-11-30，v6.76.0）**：`links.category` 在追踪链接首次注册时确定并持久化（网站 `link` / 附件 `attachment` / 退订 `unsubscribe`），URL 全局去重冲突时保留已有分类；迁移回填可重复执行，退订回填还要求链接关联到 URL 中的那个活动（Office 查看器要求 `src` 编码后指向同一根地址），夜间重跑不会改写已分类行，也不会把指向其它活动退订地址的普通链接改判。附件是与本站根地址一致的 `/email-media/` 目标（含 Office 查看器包装），退订必须同时匹配 `UnsubURL` 路径前缀和活动 UUID 的 `/subscription/<活动>/<收件人>` 形态；optin 等共享路由保持 `link`。报表按三类固定顺序返回，合计覆盖范围内全部点击，明细每类前 50；退订组不暴露逐收件人 URL，单活动一条 `link_id=0` 汇总行、跨活动每个活动一条；收件人明细可按 `link_category` 下钻（非法值 400）。退订确认统计仍以 `campaign_unsubscription_activity` 为准。来源：`internal/migrations/v6.76.0.go`、`internal/manager/manager.go`、`internal/core/workspace_analytics.go`、`queries/{links,campaigns}.sql`。
- 活动选择一级公海时，逐客户先按客户/组织优先级选定一个来源：选中客户来源时整串地址全部写入 Reply-To，选中组织来源时使用组织单一地址。配置页显示顺序，快照保存实际地址和来源，发送以快照为准；公海受众活动级回信邮箱仍为空，活动可调整两个公海来源的顺序。
- 客户真实邮箱只在服务端投递及回信处理链路可用；普通组织用户不得获得可复制的客户真实地址。组织统一回件邮箱是公司内部地址，组织用户和最高管理员可在活动配置、预览、发送快照及回信审计中直接查看；组织经理和具备 `organizations:platform_manage` 的平台组织操作员可在管理组织页面为选定组织配置，也不得将其当作客户联系方式导出。
- 回复、明确退订和投诉只能剔除实际投递来源所属组织的二级分配；不能通过重新选择一级公海绕过剔除，也不能影响其他组织。
- 剔除记录必须可审计并可恢复。恢复、重新分配、移除需 `pools:manage`，普通调用者限本组织分配。清邮属于主数据维护，需 `pools:master_manage`。查看与导出分别需 `pools:get`、`pools:export`；创建本组织分配先检查已有授权，只有投放授权管理者可授予/撤销授权。恢复不自动恢复历史活动快照。
- 数据库约束每个“一级公海 × 组织”只有一个已绑定公海分配，使该组织内的联系人归属唯一可解析，收件人快照无需在多个分配之间猜测；若未来允许多个归属，必须移除此约束并要求活动显式选择公海分配。
- 一级公海活动在草稿阶段可保存；目标组织没有有效公海分配，或有效客户既无导入回信地址也无可用组织回退地址时，预览和发送阻断。空分配保留组织邮箱配置检查。诊断逐条列出缺失项；配置组织回退或补全客户地址可解决回信路由缺口。
- 测试发送的受众校验与创建/保存一致：一级公海以组织投放授权或已绑定分配验证，不走普通列表所有权/主数据维护权限；私域仍限制当前工作区。以活动保存的不可变 `pool_scope` 决定校验范围，禁止请求改变范围，全组织模式拒绝私域和显式分配列表。测试只发送给当前工作区可管理的指定测试客户，不启动公海批量发送。来源：`cmd/campaigns.go::TestCampaign`、`cmd/campaign_test_audience_test.go`、`frontend/cypress/e2e/public-pool-test-send.cy.js`。
- 回件邮箱按工作区归属：个人邮箱在个人资料维护，组织邮箱在“管理组织 -> 组织回信邮箱”维护。停用只是暂停使用，不删除凭据或历史验证；重新启用时，历史验证仍在则恢复为 active，否则回到 pending 并要求重新测试。
- 组织统一回件邮箱由该组织经理或有平台管理权限的操作员维护，邮箱须属于同一组织。它是公海路由的组织来源，不覆盖默认客户优先选择；`org_pool_allocations` 不持有邮箱凭据。导入回信地址不自动开通收信，地址列表中任一地址匹配同组织 active 邮箱时关联邮箱 ID，AI 模式另需连接已验证；关联 ID 不代表普通地址会自动收信。多地址回信按列表成员归因原活动，回复落到其中任一已配置邮箱都能匹配。
- 组织回信邮箱可共享选用，维护仍归所有者：选用本组织 active 邮箱需 `mailboxes:use`，不要求邮箱所有权；编辑、测试与启停需 `mailboxes:manage` 且为所有者，组织经理可按既有清理规则删除遗留邮箱。个人邮箱仅本人选用与维护，跨工作区或他人个人邮箱拒绝。配置权限不包含活动发送。

## 平台级公海营销不变量（全量组织 + 组织 SMTP 池轮询）

- **SMTP 配置归属**：平台只保留一个用于系统通知的 SMTP；活动使用账号或组织 SMTP 池，事务邮件使用账号池。连接数、重试、超时、随机延迟、邮件头统一取 `settings.smtp_delivery`，对各 SMTP 分别应用；主机、认证、TLS、From 与每日额度取各 SMTP 自身配置。v6.53.0 将旧全局 TLS 生效值迁入各行，保留凭据和 UUID。
- **随机投递延迟**：`smtp_delivery.send_delay_min/max` 为整数毫秒，范围 `0 ≤ 下限 ≤ 上限 ≤ 3600000`，两者为 0 时关闭；旧时长字符串兼容读取并按原时长升级。每封邮件抽取均匀整数毫秒等待，同一进程同 SMTP UUID 跨缓存池共用并发容量与延迟队列；开启延迟时依次等待并发送，不同 SMTP 独立。暂停/取消和关闭中断等待、释放每日额度预占；连接测试跳过随机等待，网络重试不重新抽样。来源：`models/settings.go`、`internal/messenger/email/send_delay.go`、`internal/manager/{manager,pipe}.go`。
- **连接测试诊断**：个人/组织 SMTP 测试的隐式 TLS 建连 deadline 表示 TCP/TLS 尚未完成、未进入认证；API 返回本地化目标地址和实际单次时限（遵循 smtppool 小于 1 秒时回退 2 秒），仍为 HTTP 500，不添加密码、用户名、收件人，不改变 TLS 校验或平台超时。认证/证书/其他错误保留原文，重试总时间不等于单次限时。来源：`cmd/{personal_smtp,smtp_errors,smtp_errors_test}.go`。
- **SMTP 配置保存不等待在途投递**：个人/组织 SMTP 保存、删除及池失效先在 `personalSMTPMut` 下摘除相关缓存并清空公海单发件池，再执行配置事务；事务返回即响应前端，新消息只解析新配置。已取得旧池的在途投递继续完成（不因保存中止），旧池由 `retireSMTP` 在发送读锁排空后后台并行关闭，`Emailer.Close` 的同步清扫不占用保存请求；排空期间新投递会短暂等待发送读锁（上限为在途单封的限速/网络耗时），保存请求本身不等待。来源：`internal/manager/manager.go::{WithPersonalSMTPUpdate,InvalidatePersonalSMTP,InvalidatePoolSMTP,InvalidateAllPoolSMTP,retireSMTP}`、`cmd/personal_smtp.go`。
- **三级投递限制**：活动 `smtp_rate_limit` 为所有发件 SMTP 的合计封/分钟，1–1000000，个人来源默认 5、组织来源默认 200；活动 UUID 共用平滑发送间隔。平台 `app.message_rate` 与滑动窗口为所有 SMTP 合计硬上限，`app.concurrency` 限制实际总投递并发，工作线程数不放大发送频率；各 SMTP 再受统一投递参数独立限制。每个活动由独立 producer 领取批次，活动发送间隔在消息进入共享队列前由 `WaitCampaign` 预占（`CampaignRateReserved` 阻止发送前二次等待），并按速率限制已准入未回执的在途消息数（约 4 秒额度、至少 1、不超过 `app.concurrency`），队列拥塞恢复后不会把预准入消息按平台速率突发；慢速活动的等待不占工作线程、SMTP 连接或队头，不阻塞其他活动。平台频率与并发仍在实际 SMTP Send 前取得，连接容量只在真正发送时占用。达到任一上限就等待，等待不算投递错误或已发送；系统通知与连接测试也受平台总限速。完成或失败释放平台并发许可与活动在途名额，暂停/关闭中断排队。状态仅在单进程内共享，重启重置。来源：`internal/messenger/email/{delivery_limiter,email}.go`、`internal/manager/{manager,pipe}.go`、`cmd/send_limits.go`、`internal/migrations/v6.53.0.go`。

- **受众范围**：`campaigns.pool_scope = 'all_organizations'` 的活动只能选择一级公海列表（不接受显式公海分配列表、不允许混入普通客户列表），受众为全部选中公海下所有活跃组织的公海分配并集。创建全组织活动需专用权限 `campaigns:public_pool_send`；组织工作区默认本组织并提供显式范围选择，已有范围不可改。普通查看者只能预览已保存公海及其子集，跨公海扩大 SMTP 概览需专用权限。来源：`frontend/src/views/Campaign.vue`、`cmd/organization_smtp.go`。
- **去重与归属**：同一公海联系人属于多个组织时，本活动只发送一次，归属为活动持久化组织顺序中的第一个组织；该邮件的 Reply-To 取该组织，发件 SMTP 取活动所有者或所选组织池。投递历史行（`queued`/`sent`/`cancelled`）的目标组织、回件邮箱与发件人不因后续重排或配置变更被改写，只有 `pending`/`deferred` 行参与刷新。
- **组织顺序**：组织顺序在活动首次可发送时随机生成并写入 `campaign_pool_org_orders`，暂停、服务重启、次日续发不重排。缺失或新增目标组织追加到顺序尾部，已有组织保持相对顺序；组织不再拥有任一选中公海的分配时清理其顺序行。`campaigns.pool_next_org_index` 记录轮转位置。来源：`cmd/manager_store.go::ensurePoolOrgOrders`。
- **组织 SMTP 池**：公海、私域及全组织范围统一使用活动所属组织所选池；个人来源只使用活动所有者。收件组织的成员/池不进入发件候选。全组织活动保存 `smtp_pool_id`，计入发送条件状态键；所选池归属不符、未配置或停用时拒绝/暂停，不回退。个人 SMTP 额度跨目标组织只统计一次。来源：`queries/campaigns.sql`、`cmd/{organization_smtp,organization_smtp_pools,manager_store}.go`。
- **持久化轮询游标**：组织级游标 `org_pool_smtp_cursors.next_smtp_uuid` 在该组织的所有公海活动之间共享，并在数据库行锁（`FOR UPDATE`）下推进；多个 worker 或多实例并发领取时不会重复或跳号。游标只保存稳定 UUID，成员增删不影响其含义。
- **额度**：不新增平台级或组织级固定总额度。每个活动仍受 `daily_send_limit` 限制，每个 SMTP 行仍受自身 `daily_limit` 限制，且该额度在所有使用它的公海活动之间共享。额度预检（组织聚合剩余）只用于决定批量大小，最终上限由发送时的原子额度预占（`smtpQuotaTracker.ReserveServer`）保证。
- **失败语义**：某 SMTP 额度耗尽时跳过并继续使用所选配置内其他可用 SMTP；该配置全部 SMTP 额度耗尽则按 `daily_resume_time` 延迟。活动所选发件配置**没有任何**可用 SMTP 时（结构性缺失）整个活动暂停并提示修复，不回退活动所有者或平台 SMTP。发送结果不确定（超时/连接中断）时，重试保持原发件人分配，不跨账号重发，以免同一客户重复收到邮件；系统整体仍为 at-least-once。
- **启动阻断**：预览/发送前校验每个目标组织：组织活跃、每个有效客户有回信地址或 active 的组织回退（AI 模式需已验证）、所选 SMTP 来源有可用账号；任一组织不满足即阻止整个活动，错误逐条列出组织与缺失项。空分配保留组织邮箱配置检查；全组织活动运行中变为不满足时暂停并提示修复。
- **发送条件显示**：多公海就绪响应按组织去重，并要求该组织每个选中公海分配的回信条件均满足；未绑定组织的选中公海不能被其他公海掩盖。前端状态绑定已保存的来源、发件池、受众和回信优先级，编辑后旧状态不启用发送，保存后重查；异步旧响应不能覆盖新状态。来源：`cmd/campaigns.go::GetCampaignPoolSendStatus`、`internal/core/pools.go::validateAllOrgPoolCampaignAudience`、`queries/campaigns.sql::get-campaign-pool-org-status`。
- **权限与凭据**：成员 SMTP 凭据只在服务端投递链路使用；任何 API、前端或审计输出都不得返回其他成员的主机、用户名或密码，`GET /api/campaigns/:id/pool-send-status` 只返回组织名、回件邮箱地址与 SMTP 数量。持有 `campaigns:public_pool_send` 的账号可以启动/排期他人创建的全量公海活动，但该权限不扩大普通活动、客户明细或组织管理能力。
- **回件路由**：平台级公海邮件 From 取分配的 SMTP；Reply-To 取逐客户按活动优先级解析的 `reply_to_snapshot`（客户地址可含多个收件人，整串写入头部）。客户地址为空时回退组织地址，组织来源不可用时可回退客户地址；无可用地址阻止发送。排队/成功/取消的历史路由不重写。

## AI 入站回信不变量

- 只有全局 AI 设置和回信邮箱的逐邮箱开关均启用时，后台 worker 才能将该邮箱的回信正文送往 OpenAI 兼容接口；正文是非信任数据，模型只能返回固定意图，不能下达任意动作。
- Worker 必须从回信邮箱的 `organization_id`、`user_id` 约束客户匹配；地址不存在、在该边界内不唯一、成员已离组、组织已归档、自动回复、低置信度或非明确意图时，只记录审计结果而不改变客户。产品/服务类回信可记录为 `product_complaint`，同样不触发自动动作。
- 只有明确 `unsubscribe` 和明确垃圾/滥用 `complaint` 可自动执行；二者都将该工作区内的匹配客户设为 `blocklisted` 并将其全部客户列表成员关系设为 `unsubscribed`。垃圾/滥用投诉额外创建 `source=reply_ai` 的退信记录，不能伪装为邮件服务商反馈。
- 对公海投放产生的回复，处理器必须使用投递快照中的一级公海联系人、目标组织、来源公海分配和回件邮箱定位分配关系；自动处理只更新该组织公海分配的剔除状态，不得把一级公海联系人全局拉黑或从其他组织移除。
- 每封回信以邮箱与稳定消息键去重；租约、失败重试和投诉事件唯一键保证崩溃恢复不会重复拉黑或重复写入投诉。终态审计记录不保留用于模型调用的正文。
- 聚合网关下的模型可用性必须先验证后启用：设置页能取得的模型清单、连通性和分类往返结果都属于操作者可见的诊断信息，不得把「清单里存在」当成「可用于分类」；模型测试必须用真实提示词与真实端点，且探测与生产分类共用同一根地址，避免出现测试通过但生产调用失败的状态。

任何新业务流程都必须说明：所属工作区、资源所有者、可见性、可执行动作、事务边界和失败回滚行为，并补充相应测试。

## 退信邮箱只读检测（2026-09-08）

- 来源：用户确认的“读取最新一封、解析发件人/主题/退信地址、只读检测”需求。
- 检测只读取当前 POP 会话最高序号邮件，不扫描寻找退信，不保存表单、不发送邮件、不调用 DELE、不生成退信事件、不执行客户退订/拉黑。后台既有轮询不受此保证约束，仍可能独立处理邮箱；邮箱被占用时报错供重试。
- 普通邮件属于读取成功但未识别退信，空邮箱单独提示；不会把通知发件人或普通 To 字段当成失败收件人。
- DSN 各收件人块优先 Final-Recipient，再 Original-Recipient，再 X-Failed-Recipients；正文推断明确标记 body_inferred。摘要取外层邮件，日期优先 Received，缺失则以 Date 标记回退，未知不补当前时间。
- `starttls` 与 `tls_enabled` 互斥；旧配置缺失 `starttls` 时视为 false，不需要迁移。检测和保存后的后台收信使用同一连接模式。

## 角色动作细分权限（v6.38.0）

- 角色权限只决定功能动作是否可调用，不能跨越当前工作区、资源所有者、组织成员资格、归档状态、客户列表角色或个人 API Key scope。
- 客户删除、客户黑名单、客户列表归属分别由 `customers:delete`、`customers:blocklist`、`customers:membership_manage` 控制；这些动作不再由 `customers:manage` 隐式放行。所有批量/SQL 查询入口必须使用同一动作权限，并先收敛到当前用户可管理的客户集合。`customers:export` 控制客户/黑名单导出，`customers:sensitive_read` 只解除客户记录的邮箱/属性脱敏，不扩大工作区或所有权边界。
- 活动测试、排期、立即启动/恢复、暂停/取消/取消排期/归档分别由 `campaigns:test`、`campaigns:schedule`、`campaigns:send`、`campaigns:control` 控制；活动管理、所有者、SMTP、API scope 和客户列表权限仍不可省略。收件人身份明细必须有 `campaigns:recipients`、客户读取权限、个人数据追踪开关和活动隐私边界。
- 退信删除和退信客户拉黑分别由 `bounces:delete`、`bounces:blocklist` 控制；客户详情页的退信清理同样属于退信删除；选中行批量操作必须逐行通过工作区资源边界。
- 直接客户/黑名单/客户资料导出由 `customers:export` 控制；客户敏感字段由 `customers:sensitive_read` 控制。导出直接返回 HTTP 响应，不保留任务或文件，仍遵守账号、组织成员资格、归档状态、所有权、客户列表权限和脱敏边界。
- `organizations:platform_manage` 只授予平台组织管理接口；它不自动把操作者变为组织成员，也不授予客户、活动或其它资源权限。平台管理员直接创建组织时必须指定至少一名 `manager`，初始成员和批量导入成员都复用 `organization_members` 的 `member/manager` 角色；批量导入按已注册用户名/邮箱解析，任何行无效则整批不落库，且不能移除组织最后一名经理。`users:tokens` 只控制 API 用户集成令牌路由。
- `v6.36.0` 与 `v6.38.0` 为历史宽权限角色补齐对应细分权限以维持兼容；新角色的高风险细分权限默认关闭。平台管理员和用户/角色/设置/组织等平台权限不在本轮继续拆分。任何新增动作必须同步 `permissions.json`、认证常量、角色 UI 文案、服务端处理器、迁移（如需兼容）和边界测试。


## 称呼兜底

- 模板称呼规则仅修改渲染副本；不修改客户资料、真实收件人或邮件信封。
- 未启用规则保持原值；启用后空白及指定无效值使用备选称呼，其他姓名优先保留。规则不猜测真实人名。
- HTML 活动按已授权模板解析规则；可视化导入、模板/活动复制保留独立规则，旧 API 更新未传规则时不得清空。
- 来源：`models/name_fallback.go`、`internal/manager/message.go`、`internal/core/workspace_actions.go`、`internal/core/templates.go`。

## 独立组织营销 SMTP

- `user_smtp_servers.user_id` / `organization_id` 必须且只能存在一个，组织 SMTP 不是成员个人 SMTP 的汇总；使用量按独立 UUID 记录，不跨 owner。
- 每个组织可拥有多个 `organization_smtp_pools`；SMTP 行和组织来源活动必须引用同组织的 `smtp_pool_id`。池删除前必须为空且无活动引用，旧组织行由 v6.52.0 迁移到默认发件池；活动概览、额度与实际投递只使用所选池。
- 组织经理/平台组织操作员可编辑、删除和测试，普通成员仅通过活动权限读取安全发件概览；跨组织/个人 SMTP ID 不能替换、删除或借用密码。
- `campaigns.smtp_source` 默认 personal，organization 来源只用于所属组织或全组织公海目标组织；没有 SMTP 不回退，配额耗尽延迟。系统通知和事务邮件所有权不变。两种来源都应用统一投递和随机延迟。
- 已有活动概览取活动 owner/组织，不取查看者；概览永不读取密码/用户名/主机字段。全组织公海准备状态、分配器、额度查询和概览遵循同一个活动所有者/所选组织池来源。
- 实现：`cmd/organization_smtp.go`、`cmd/personal_smtp.go`（可信正/负 owner key）、`cmd/manager_store.go`、`internal/manager/manager.go`、`queries/misc.sql`、`queries/campaigns.sql`、`internal/migrations/v6.50.0.go`。


## 回信邮箱链路修复不变量（2026-10-08，v6.57.0）

- 地址模式只提供 Reply-To；AI 模式以保存的 IMAP 主机、端口、TLS 和文件夹测试与扫描。入库 UID 进度持久化，旧邮件分批补齐，读取或数据库失败不跳过；超大及无法解析邮件明确记录忽略后继续，忽略记录入库失败仍重试原 UID。
- 回信同时解析收件邮箱内私域/公海 sent 来源；优先按回复引用定位，无引用须来源唯一。组织共享邮箱按实际客户归属处理，公海只排除实际投递组织；不接受 pending/queued、另一邮箱或歧义来源。
- AI 提交事务重验全局和逐邮箱开关、组织/成员、邮箱验证、客户可写状态、投递来源和事件租约。分类期间关闭 AI、停用邮箱或归档组织不允许副作用提交。
- 停用保留 AI 意图；测试连接不重新启用停用或保留邮箱，恢复运行必须显式启用；混选活动保留私域活动邮箱与公海独立路由；私域启动/排期、调度、发送校验邮箱，失效暂停，sent 快照不覆写。
- 来源：`cmd/{reply_ai,reply_imap,campaign_reply_route}.go`、`internal/core/{reply_ai,reply_ai_delivery}.go`、`internal/manager/{manager,pipe}.go`、`queries/{replies,campaigns}.sql`、`internal/migrations/v6.57.0.go`。
