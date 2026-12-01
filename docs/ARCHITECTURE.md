# Listmonk 工程架构与运行指南

## 公海重复邮箱处置（2026-12-01）

`GET /api/pools/checks/duplicate-emails/group`、`POST .../duplicate-emails/resolve` 与 `POST /api/pools/checks/email-matches` 提供组详情、合并/删除和导入预览批量查询。处置只在个人空间由平台管理员或主数据管理者执行；有活动、追踪、退信/回信或退订历史的记录拒绝自动处理。合并转移池与组织分配成员、有效剔除，状态取最严格；删除不转移成员。事务按 ID 锁联系人并与公海活动快照写入共用 advisory lock；`pool_members(contact_id)` 在 v6.77.0 加索引支撑重复标记。列表 `duplicate_email_count` 只对有效个人空间全局范围返回；导入结果提示只对个人空间全局管理者生成。来源：`internal/core/{pool_duplicate_resolve,pools,pools_tx}.go`、`internal/migrations/v6.77.0.go`、`cmd/{pools,import,handlers,audit,upgrade}.go`、`frontend/src/components/PoolChecks.vue`、`frontend/src/views/{Customers,Import}.vue`。

## 公海重复邮箱检查与导入提示（2026-12-01）

`GET /api/pools/checks/duplicate-emails` 是只读分组查询：先按联系人 ID 去重再按小写邮箱分组，只返回组内至少两条联系人记录的地址；`organization` 可重复并定义比较集合，`pool_id` 跟随页面，非平台管理员脱敏并限制在本组织分配范围。`GET /api/pools/contact-email-matches` 只返回数量与组织名，供新增/编辑提示。导入预载同邮箱记录，命中其他联系人时写入 `email_duplicates` 与 `email_duplicate` 提示（携带 `existing_departments`，不含邮箱），不改变导入计数、事务或黑名单行为。前端 `PoolChecks.vue` 挂在 `/pool` 汇总视图，`PoolContactForm.vue` 与 `Import.vue` 只展示提示。来源：`internal/core/pools.go`、`cmd/{pools,handlers,import}.go`、`frontend/src/components/PoolChecks.vue`、`frontend/src/views/{Customers,PoolContactForm,Import}.vue`。

## 公海回信地址支持多地址与多收信人 Reply-To（2026-11-27）

公海联系人的回信邮箱（导入列 `reply_to`、联系人编辑与 API）接受一个或多个邮箱地址，用英文逗号/分号或全角逗号/分号分隔。`internal/core/pool_reply_routes.go::normalizePoolReplyTo` 逐段校验裸地址、忽略大小写去重并规范化为 `a@example.com, b@example.com`，单地址保持原大小写；CR/LF 注入、显示名形式、非 ASCII 地址与非法片段仍被拒绝：联系人 API 返回 400（消息 `invalid reply_to email address`），导入行则标记原因 `invalid_reply_to`；整串受 988 字节上限约束以容纳 `Reply-To: ` 字段名。仅改名（name-only）编辑不校验或改写既有回信地址，历史值保持可编辑。发信时 `internal/manager/manager.go` 把整串写入 `Reply-To`，客户端回信会同时投递到全部地址。活动级与组织统一回信邮箱仍是单值；快照按 `pool_reply_priority` 在客户地址列表与组织地址之间取一个来源，不混合两个来源。`campaign_pool_recipients.reply_to_snapshot` 保存完整列表，列表任一地址属于同组织 active 回信邮箱时仍关联 `reply_mailbox_id`；回信 AI 归因（`internal/core/reply_ai_delivery.go`）按列表成员匹配收信邮箱，因此回复落在其中任一已配置邮箱都能归属到原活动。`contact_first`/`organization_first` 优先级、快照不可重写与单地址行为不变。来源：`internal/core/{pool_reply_routes,pools,reply_ai_delivery}.go`、`internal/manager/manager.go`、`frontend/src/views/PoolContactForm.vue`、`i18n/{zh-CN,zh-TW,en}.json`。

## 创建活动即选模板、未保存预览与渲染校验（2026-11-20）

新建营销活动表单在“基本信息”中直接展示“邮件模板”选择器（仅非可视化格式）。选项过滤与默认模板沿用内容编辑器规则（`campaign` 类型、`is_default` 优先，其次第一个），切换格式或模板列表加载后自动联动，所选 `template_id` 随创建请求落库；可视化格式不提交包裹模板。页头新增“预览”按钮：未保存活动通过新增 `POST /api/campaigns/preview` 以表单中的 `template_id/content_type/body/auto_track_links` 渲染，复用 `dummyCustomer`、模板工作区读取权限、CSP sandbox 与已保存预览相同的编译/渲染路径；模板错误在创建阶段即可见。`CampaignPreview.vue` 在 `id=0` 时改走该端点，已保存活动仍走 `/api/campaigns/{id}/preview`。

`cmd/campaigns.go` 新增 `validateCampaignRender`：仅对 `email` messenger，以样例联系人编译并渲染活动（校验时关闭 `AutoTrackLinks`，不写链接记录）。`CreateCampaign`/`UpdateCampaign` 在落库前经 `GetWorkspaceTemplate` 加载模板体后校验；`UpdateCampaignStatus` 切换 `scheduled`/`running` 前与 `RetryCampaignFailedRecipients` 重试前用 `core.GetCampaign` 读取活动，与发送器一致地回退默认模板再校验。失败返回 400 `templates.errorCompiling`/`templates.errorRendering`，前端经统一错误 toast 展示，坏模板不再等发送时逐收件人失败。

前端 `Campaign.vue` 增加选择器、默认模板联动、创建请求 `template_id` 与预览入口；`constants.js` 增加 `previewCampaignDraft`；i18n 新增 `campaigns.templateHelp`（en/zh-CN）。回归入口：`cmd/campaign_template_validation_test.go`；API 契约见 `docs/docs/content/apis/campaigns.md`。

## 回信自动检测总开关（v6.73.0，2026-11-05）

回信邮箱的 `scan_enabled` 是独立的检测总开关，AI 与退信是其下两个处理选择。`ReplyMailboxSettings.vue` 先显示地址和总开关，开启后展示两项处理和共用收件连接；允许先保存/测试连接再选处理方式。关闭只停止检测与处理，不清空连接、密码或子选项，不改变邮箱停用/保留生命周期。总开关与子选项分别持久化，界面草稿在保存前不影响 worker。

`queries/replies.sql` 扫描候选、AI 单邮箱加载、`internal/core/reply_ai_delivery.go` 提交前锁以及 `reply_bounce.go` 事务锁均校验总开关，避免暂停期间在途分类产生拉黑/剔除副作用。回信路由按有效 AI 状态判断收件验证要求，暂停时仍可作为普通 Reply-To 地址。默认总开关关闭；v6.73.0 仅首次增列时按既有 `ai_enabled OR bounce_enabled` 回填，重跑不恢复已暂停邮箱。API 省略字段的旧客户端继续按两个子开关推断，显式 false 保留处理选择。测试与证据见 `docs/harness/designs/2026-11-05-reply-detection/README.md`。

管理端 `Utils.confirm` 将可选取消回调的非函数值归一为缺省值，避免显式 `null` 覆盖 Buefy 默认回调并中断关闭；函数回调按原样传递。退信开关与草稿双向同步，取消按钮或 Escape 取消确认时恢复关闭，再次开启需重新确认。回归入口为 `frontend/cypress/e2e/reply-mailbox-confirmation.cy.js`。

`Utils.prompt` 同样归一可选取消回调。设置页未保存离开确认的取消分支明确 `next(false)`，结束导航并保留草稿。公海分配工作台的手机组织选择器在取消放弃草稿时递增组件 key，恢复 Buefy 内部选值，避免下拉显示的组织与标题、草稿和请求范围分离。组织邮箱与 SMTP/发件池取消路径不写请求；跨入口回归见 `frontend/cypress/e2e/confirmation-cancel-audit.cy.js`，独立审查记录见 `docs/harness/designs/2026-11-06-confirmation-cancel-audit/README.md`。

## 部门公海目录读取边界（2026-11-05）

组织空间的公海目录以当前组织实际绑定的 `org_pool_allocations` 为准：只返回本组织未解除的分配行和对应一级公海，不因投放授权、主数据权限、跨组织分配权限或最高管理员身份扩展目录。停用但未解除的分配仍可查看；已解除、无绑定、待转移列表不进入目录。个人空间的显式平台管理目录和专用跨组织分配工作台保留独立授权。

`internal/core/pool_workspace_lists.go` 统一查询列表、直接详情与本部门客户数量；`cmd/workspace_permissions.go::queryReadableWorkspaceLists` 在搜索、类型过滤、角色权限和分页前替换宽范围公海结果，minimal 选择器采用同一边界。`cmd/pools.go` 对组织空间的客户详情/导出/分配目录校验实际绑定，`internal/core/pools.go` 的单池与汇总客户、筛选候选均按当前组织过滤，不以平台功能权限扩大范围；邮箱是否明文仍使用原有最高管理员判断。退订人数按同一组织计算。组织空间隐藏跨组织目录筛选器，切换组织重新加载。验收入口：`cmd/pool_list_workspace_test.go`、`frontend/cypress/e2e/pool-workspace-permissions.cy.js`。

独立 QA 后统一使用 `poolAllocationReadPredicate` 检查未解除绑定、来源/分配列表真实类型及两侧待转移标记，目录/详情/计数、直接联系人授权、汇总/筛选与分配目录共享。明文客户的附加 `exclusions` 也以同一组织限定，个人平台来源概览例外保留；元数据角色无 `pools:get` 时详情与目录均清零客户统计。`pools:allocation_platform_manage` 可读取其目录内已授权元数据，个人空间不再出现目录可见而详情 403，但仍不隐含联系人或导出权限。

## 管理端提示浮层（2026-11-03）

`components/AppTooltip.js` 在 Buefy 安装后统一扩展 `BTooltip`，保留调用方的文案、插槽和触发方式，默认把气泡挂载到 body，使用 1000 层级，并在视口边缘翻转、平移和换行。键盘焦点因自动滚动移动时重新定位；指针提示在滚动/缩放时关闭，触发器离开视口、Escape、组件销毁时清理。`IconTip.vue` 的固定气泡也挂到 body，避免 `contain: paint` 或 transform 再次裁切。

ECharts 的两个入口 `DashboardChart.vue`、`CampaignGeoHeatmap.vue` 共用 `utils/chartTooltip.js`：HTML 提示用 `appendTo` 脱离图表裁切，坐标转换后限制在视口内；保留图表的 `overflow`/`contain` 和原 formatter。旧统计与发件服务使用的 `Chart.vue`、`BarChart.vue` 通过 `utils/canvasTooltip.js` 使用 Chart.js external tooltip，保留格式化后的标题、正文、百分比和颜色标记，以文本节点创建 body 浮层；销毁图表时删除浮层及监听器。共享外观位于 `assets/style.scss`。无 API、权限、统计口径或数据库变化。回归入口：`frontend/cypress/e2e/tooltip-layers.cy.js`；审查记录见 `docs/harness/designs/2026-11-03-tooltip-layers/README.md`。

## 操作预览与可视化编辑器语言（2026-10-31）

新增 `GET /api/organizations/resources/pending?page=1`，复用执行转移的组织管理员/平台管理授权及组织选择头。`internal/core/organization_resources_preview.go` 用只读 repeatable-read 事务返回五类资源的总数、分类计数与固定每页20项的清单；与实际转移共用 `pendingOrganizationResourcePredicate`，只包含所选活动组织内无所有者、已标记待转移的资源。列表展示资源名称/ID、原所有者和待转移时间，不返回客户邮箱/属性、正文、媒体地址。归档组织走原独立流程，不使用此预览。平台组织操作白名单增加这个只读路径，不扩展资源的一般读取/使用权限。

新增 `GET /api/maintenance/:dataset/:type/preview`，与原清理接口同为 `settings:maintain`，继续按全平台统计。`internal/core/maintenance_preview.go` 精确匹配原有删除条件：无列表客户、黑名单客户、双重确认列表中早于截止时间的未确认订阅关系，以及早于截止时间的浏览/点击记录。统计单位是主要记录，不把级联删除数量混入客户数；分析结果另返回 views/clicks。此计数不使用物化视图缓存。确认前前端重新查询，但预览不锁定后续写入；确认说明执行时按原条件再次匹配，数量可能变化。没有新增迁移或修改删除/合并语义。

`MaintenancePreview.vue`、`PendingResourcesPanel.vue` 分别管理加载/失败/零结果/重试，按请求序号丢弃切条件、组织或卸载后的旧响应。取消不发送写请求；转移后重新获取预览，清理后刷新三个计数。

维护的日期控件仅选择日历日期，前端将浏览器日期字段映射为部署时区的00:00，输入展示、预览和执行使用同一边界；不包含所选日期当天。确认框通过 `Utils.confirm` 的可选 `title/confirmText` 提供具体动作标题，其他调用的行为不变。

React 编辑器的 `src/i18n.ts` 提供界面语言目录与独立 locale store；`VisualEditor.vue` 初次传入平台语言，并在语言变化时调用导出的 `setLocale`。语言 store 不写入文档 store，不触发重新加载/清空内容。类型名、JSON键、模板表达式和已有正文保持原值，新插入块的初始文字使用当前语言。窄屏属性面板全宽覆盖画布，提供“返回画布”和始终可用的工具栏开关；桌面继续保留并列面板。空图片编辑占位采用本地SVG界面文字，不写入文档。编辑器UMD必须先构建并复制到 `frontend/public/static/email-builder`，再构建管理端资产并重启本地后端。

契约及验收：`docs/docs/content/apis/organizations.md`、`docs/docs/content/maintenance/performance.md`、`cmd/{organization_resources_preview,maintenance_preview}_test.go`、`frontend/cypress/e2e/resource-previews-editor.cy.js`；页面证据见 [第二批整改](harness/designs/2026-10-31-platform-ui-review/second-batch/BRIEF.md)。

## 管理端页面与文案整理（2026-10-31）

本轮沿用现有 Vue 2/Buefy 结构，从共享选择器宽度、日期单元格、零结果分页和代码主题修正阅读与布局。`Campaign.vue` 对未保存新建活动记录可编辑输入基线，自动载入的默认列表/SMTP组在尚未编辑时更新基线，用户改动后路由离开与浏览器卸载使用现有确认机制；创建成功清除基线后进入内容编辑。没有新增草稿存储、API或权限。

公海客户表单的组织建议复用既有授权 `getPoolOrganizations`，继续提交组织名称供原有服务端匹配；组织取值不扩大授权范围。自定义字段页面明确系统邮箱/姓名来自收件客户，自定义账号字段来自活动所有者，解释与 `internal/manager/message.go::NewCampaignMessage` 的同名账号值优先规则一致。公开页只调整订阅术语和列表样式，未改变订阅与退订动作。

实施、剩余范围及内置浏览器证据见 [页面整改验收](harness/designs/2026-10-31-platform-ui-review/IMPLEMENTATION.md)。

## 营销活动分组统计（v6.69.0，2026-10-30）

采用 B 方案，将列表分为营销活动、发送情况、客户互动、发送错误、退订相关人数；归属、受众及状态集中在活动信息，日期位于进度下方。错误列仅显示「有发送错误 / 无发送错误」，沿用原明细权限及历史诊断，不展示累计尝试数。退订区域分别展示点击人数和确认人数，两项分别按收件人去重，允许同一客户同时计入两项；零值显示 0，不改变订阅状态。

只读 `campaign_delivery_counts` 视图按当前工作区有效快照汇总 `delivery_total/delivery_sent/delivery_pending/delivery_unavailable`，列表、详情、运行轮询共用，页面不逐活动调用概览。sent=已发送，pending/queued/deferred=待发送，failed/cancelled=无法发送（含重试耗尽、退订和失效取消）；暂时失败仍可重试者在待发送内。三类之和等于有效快照目标，不使用 `send_errors` 或目标减法猜失败人数。无快照时沿用持久目标/成功数，无法发送为 0；删除、转移或工作区失效的历史快照不推断补齐，因此当前范围目标可能与旧 `to_send` 不同。旧发送器视图 `campaign_send_counts`、调度、重试和所有状态均不变，迁移只安装视图。仍在运行的另一活动不会阻止已结束活动刷新持久统计。原型仅保留在 `codex/prototype-campaign-stats`（`d08a1093`），正式分支从 master 独立实现。

回归：`cmd/campaign_delivery_counts_test.go`（真实 PostgreSQL、混合受众、全组织、重试成功、无快照、工作区有效性、新装升级幂等）及 `frontend/cypress/e2e/campaign-stats-grouped.cy.js`（布局、运行刷新、错误/退订明细、手机边界）。

## 退订点击与确认统一统计（v6.68.0，2026-10-30）

`campaign_unsubscription_activity` 将可验证的退订链接点击与 `campaign_unsubscriptions` 确认事实合并，按活动、私域/公海类型、收件人 ID 去重。链接必须属于当前站点根地址，路径里的活动及收件人 UUID（含私域旧 UUID 别名）必须与点击事件一致，公海必须有该活动快照；普通链接、外站同路径、错配令牌、无身份的聚合点击均不推断为退订人数。视图只读，不改变订阅或黑名单，仍使用既有追踪隐私设置和保留策略；删除原点击或对应身份可能移除可识别点击，已确认事实不随客户删除消失。根地址变更后的旧域名点击不自动认领。

列表、详情和运行统计提供 `unsubscribe_clicks`（退订点击去重人数）、`unsubscribes`（确认退订人数）及 `unsubscribe_activity`（有点击或确认事实的收件人去重并集）。管理端列表的「退订相关人数」分别显示「点击人数 / 确认人数」，不再显示并集数和「去重人数」副文案；两项均使用运行统计刷新。点击人数打开统一报告的 `status=visited`，包含有点击记录且已确认的客户；确认人数打开 `status=confirmed`。明细 API 支持 `status=all|visited|clicked|confirmed`，clicked 继续只表示点击未确认，缺省仍为 confirmed；报告可切换筛选，展示首次点击、确认时间和「已点击，未确认 / 已确认退订」。`created_at` 为首次点击，未记录点击则为确认时间，另有 `clicked_at/confirmed_at/click_count/status`。工作区、归属、来源权限、脱敏和搜索边界沿用原规则。

v6.68.0 同事务安装视图并保守补齐历史确认：必须同时有成功自助 POST 退订审计、匹配活动与收件人、同一分钟内对应列表退订或公海 unsubscribe 排除变更。只凭点击、当前黑名单或退订状态不回填确认；保留首次审计时间，重复迁移不覆盖既有事实。新装与升级视图一致。回归：`cmd/campaign_unsubscribe_activity_test.go`、`frontend/cypress/e2e/campaign-unsubscribes.cy.js`。

## 客户状态列与筛选（2026-10-30）

`Customers.vue` 在公海与私域表格统一提供独立状态列，以红色标记黑名单、黄色标记已退订；同一客户可以同时具备两种状态。私域退订来源为当前可见 `customer_list_memberships.status='unsubscribed'`，具体列表页只判断该列表，汇总页表示至少一个可见列表已退订，不等同于营销退订点击事件。公海新增只读 `unsubscribed` DTO 字段，来自仍有效的 `org_pool_allocation_exclusions.source='unsubscribe'`；分配页与组织成员只看目标组织，平台总表可汇总该公海中的组织退订，普通人工移除不冒充退订。恢复排除后退订标记消失，历史点击计数继续保留。

公海 `status` 参数新增 `all/blocklisted/unsubscribed/archived`，保留 `active/removed`；active 仅返回未被当前范围排除的正常 active 联系人。私域查询、导出及按筛选批量操作统一增加 `contact_status`（all/enabled/blocklisted/unsubscribed/disabled），enabled 排除当前列表范围内已退订客户。`internal/core/customer_status.go` 的白名单 SQL 谓词在分页前应用，并复用于导出与批量 ID 解析；原工作区、归属、个人 Key 和敏感字段边界不变。页面默认全部状态，状态条件存入 URL，修改条件从第一页重新查询并清空选择。无需数据库迁移。回归：`cmd/customer_status_filters_test.go`、`frontend/cypress/e2e/customer-status-filters.cy.js`。

## 营销投递按轮重试（v6.67.0，2026-10-30）

`campaign_retry_queue` 把私域与公海当前可投递、未完成的快照合并，并从持久 `campaign_send_errors` 计算各收件人的失败次数。普通 SMTP 活动每次只领取全活动最低失败次数的轮次：先完成首次投递，再处理一次失败的收件人，随后处理两次失败的收件人。私域、公海及不同目标组织共享轮次；组织轮询游标和 SMTP 分配规则保持原语义。暂停、恢复、重启、定向补发不清除失败历史；已退订、已转移、分配失效或重试耗尽的收件人不阻塞下一轮。定向补发的轮次只包含选中快照。

尚在 queued 的低轮次收件人也构成屏障；更高轮次不能抢在其 SMTP 结果之前领取。队列因该屏障暂时为空时，`cmd/manager_store.go` 返回已有 `ErrCampaignBatchPending`，活动 producer 本地等待投递进度通知（短暂兜底回查）后再领取，不能误判活动结束，也不占用其他活动的调度。全组织公海在目标组织额度耗尽时按原日历规则延期。每封失败记录与累计上限仍原子保存，原全局错误阈值和 SMTP 结构故障暂停保护继续生效。

`internal/messenger/email/email.go` 为普通营销投递使用只尝试一次的 SMTP 池，失败立即交还活动队列，不在一封邮件内部重复尝试；非营销、事务、系统和 opt-in 仍采用 `max_msg_retries`。两个连接池共用既有 SMTP 并发门、随机等待和每日额度跟踪。迁移仅安装派生视图，不改写历史或复活 failed/sent。回归：`cmd/campaign_retry_order_test.go`（暂停/在途屏障/混合受众/跨组织轮询/升级一致性）、`internal/messenger/email/campaign_retry_test.go`（真实 TCP 失败尝试数）。

## 活动退订人数与明细（v6.66.0，2026-10-30）

`campaign_unsubscriptions` 保存邮件公开退订入口确认的事实，以 `(campaign_id, recipient_type, recipient_id)` 唯一约束实现并发去重，记录首次确认时间与来源归属，不保存姓名、邮箱或公开 bearer UUID。私域普通退订与列表偏好退订由 `queries/customers.sql` 的数据修改 CTE 将退订和事件同语句提交；偏好页仅移除本活动关联的有效订阅才归因。公海由 `internal/core/campaigns.go::UnsubscribePoolByCampaign` 在事务内写来源组织排除与事件，待发送快照取消，已发送快照保留 sent/sent_at；重复确认仍返回成功。

GET 退订落地页、资料修改、管理端批量退订、退信和回信 AI 状态变更不产生确认事实。v6.66.0 不回填历史；v6.68.0 仅按上节双重证据补齐确认，同时单独展示可验证点击。删除客户不删除去标识化确认，删除活动级联清理。`models.CampaignMeta.Unsubscribes` 与运行统计使用相同确认口径，原退信事件/API 保留。

`GET /api/campaigns/:id/unsubscribes` 提供分页搜索明细；`cmd/campaign_unsubscriptions.go` 和 `internal/core/campaign_unsubscriptions.go` 沿用活动所有者/管理员、工作区、列表、分析、收件人及对应来源读取权限，个人 Key 另需收件人和客户/列表 scope。身份字段从当前客户读取，私域邮箱遵守敏感字段权限、公海非平台管理员始终脱敏；脱敏邮箱不能被原文搜索。转移后的旧归属明细对普通用户隐藏，不影响活动聚合人数。前端 `CampaignUnsubscribes.vue` 隔离失败/空态，切工作区或关闭后丢弃在途响应。接口契约见 [Campaigns API](docs/docs/content/apis/campaigns.md)。回归入口：`cmd/campaign_unsubscriptions_test.go`、`internal/migrations/v6.66.0_test.go`、`frontend/cypress/e2e/campaign-unsubscribes.cy.js`。

## 营销邮件图片依赖校验（2026-10-23）

`internal/media/references.go` 为保存、全量审计和发送边界提供同一 HTML 引用扫描器，覆盖 `src`、`srcset`、背景 CSS、`background` 与 Outlook 条件注释。活动/模板保存时，Core 在原资源所有者的使用权限下解析正文，按精确媒体 ID 和文件名补齐遗漏的关联；相对旧上传地址只在无歧义时匹配。启动/排期在同一事务中重查正文和生效模板，克隆先对来源所有者的素材依赖做同样检查，再复制独立快照。管理员巡查权限不授予活动所有者使用外来私有素材的能力，目录、转移、归档与共享模板的例外继续受既有权限控制。

Manager 在创建发送管道前校验静态依赖，且在每封客户邮件渲染、替换收件人链接后再次校验。受保护媒体 URL、相对图片地址、blob/data 图片和没有对应 MIME 部件的 CID 不得进入 SMTP；发送 worker 发现后立即暂停并归还待发送收件人，错误归类 `media`，不等待普通错误阈值。动态模板 URL 在客户渲染后检查。外部 HTTP(S) URL 的语法可检查，但第三方站点可用性与客户端是否允许加载远程图片不能由本地校验保证。

`dev/media-audit` 读取离线生产清单，输出全部活动的缺失依赖与需匿名验证的外部图片 URL，可生成保守回填 SQL；脚本不联网、不发信、不直接连接数据库。回填仅接受相同所有者/工作区且无目录的现存素材，锁内复核完整正文、文件名与转移状态，并要求活动 110 仍为暂停，不改变状态、收件人或历史发送计数。生产执行与上线结果须另行验证；离线审计通过不表示已经修复生产。

`CampaignPreview.vue` 的沙箱预览只物化明确关联且当前身份可读的素材。活动列表把已保存的模板 ID 与内容类型传入预览；预览读取该模板自己的已授权媒体，再与活动素材合并，避免包装模板图片在列表弹窗中遗漏。此读取不使用全平台图库范围，不把管理员巡查范围转成活动的发送权限。

## 超级管理员代管他人营销活动（2026-10-22）

超级管理员仍通过普通 `/api/campaigns` 列表读取跨工作区活动；他人活动的保存、归档、暂停/取消/恢复、排期/发送、测试发送、补发、克隆和删除在管理端以活动名称与所有者明确弹窗确认，取消不发起写请求。批量删除也警示可能包含他人活动。后端 `campaignAdminOperationAccess` 仅在非个人 Key 的超级管理员对现有活动操作时按活动保存的组织归属校验公海、回信邮箱和受众；普通列表受众必须与活动的所有者和组织完全一致，不能借管理员身份从另一所有者拼接收件人。事务锁和归档工作区限制保持不变。

发送依旧使用活动所有者已有的个人/组织 SMTP 配置和回信邮箱，不转移活动所有权或暴露凭据；`requireCampaignSendOwnership` 允许非个人 Key 的超级管理员代为启动/测试/选中补发，但个人 API Key 不获得跨所有者发送能力。实际可发送性、额度、组织投放和生命周期仍由原有服务端校验决定。浏览器确认是防误触交互，不代替服务端的角色、工作区、受众和 API Key 校验。来源：`cmd/{campaigns,workspace_permissions,reply_mailbox_campaigns,campaign_failed_recipients}.go`、`frontend/src/views/{Campaign,Campaigns}.vue`。

## 超级管理员全平台媒体分类（2026-10-22）

管理端独立媒体页不再提供工作区/全平台切换：超级管理员进入即看到只读全平台图库，普通用户进入即看到当前个人或组织工作区的可写文件夹图库；活动/模板内的媒体选择弹窗仍始终使用工作区范围。管理员图库采用组织→所有者两列渐进筛选，由 `GET /api/media/categories?scope=all_owners` 生成虚拟分类与计数。选中组织/所有者后，`GET /api/media?scope=all_owners&organization_id=...&owner_user_id=...` 在服务端过滤和分页，文件卡片显示原组织、所有者及直接文件夹名；此分类不创建、移动或修改真实 `media_folders` 和对象文件。工作区图库的上传表单仅在点击上传后以弹窗呈现，不在页面默认展开；图库仅在底部保留一处分页。详情和精确 ID 的受保护文件 URL 只在显式 `scope=all_owners` 且会话身份为超级管理员时走独立只读授权；非管理员、个人 API Key 和默认媒体选择器仍按原工作区/目录权限过滤。全平台视图不提供上传、拖放、删除或作为活动/模板素材选择的能力。来源：`cmd/media.go`、`internal/core/workspace_queries.go::QueryPlatformMedia*`、`frontend/src/views/Media.vue`。


## 最高管理员私域列表总览（2026-10-22）

`/admin/customer-lists` 对最高管理员单独调用 `GET /api/customer-lists?type_group=private&scope=all_owners`，跨个人与组织工作区显示所有人的普通 `private`/`public` 列表、归属与客户数量，不混入一级公海或组织分配。普通/最小列表选择器默认仍限定当前工作区，非最高管理员及个人 API Key 不能使用该范围。点击人数或直接重载客户页时，非个人 Key 的最高管理员可按明确列表 ID 跨归属读取 `GET /api/customer-lists/:id` 和 `GET /api/customers?customer_list_id=...`；仅这两个处理器在鉴权后派生内部 `WorkspaceAccess.InspectPrivateLists`，Core 继续验证真实私域列表成员及相同 owner/org 关系。此能力不来自用户参数，也不扩展导出、导入、活动受众、批量写入或按条件删除。来源：`cmd/{customer_lists,customers,customer_list_inspection_test}.go`、`internal/core/workspace_queries.go::{GetWorkspaceList,QueryWorkspaceCustomers}`、`frontend/cypress/e2e/customer-list-inspection.cy.js`。

## 活动失败客户定向补发（2026-10-21）

活动编辑页增加可用 `#overview` 重载定位的「营销概览」标签，由 `frontend/src/components/CampaignDeliveryOverview.vue` 读取聚合概览与当前失败客户接口。私域展示进度/受众，公海按目标组织展示进度，组织操作和下拉筛选共用服务端 `organization_id` 条件（分页与导出一致）。聚合查看权限不等于失败客户读取权限；后者继续单独使用 `$canReadCampaignSendErrors` 与服务端权限判定。表头全选仅选中本页当前可补发客户，不包含延期或已排队客户；筛选/翻页清空本页勾选，导出使用已应用条件，补发二次确认后仅提交勾选身份。运行中每 10 秒刷新，离开标签或切换工作区后丢弃旧请求；状态回写不覆盖邮件编辑草稿。界面不虚构接口尚未提供的组织发件就绪状态或来源分配说明。

`campaign_send_errors` 仍是不可改写的失败尝试历史，`send_errors` 仍为累计尝试次数。`internal/core/campaign_failed_recipients.go` 从授权后的历史事件按收件人取最近一次，再与当前 `campaign_recipients` / `campaign_pool_recipients` 快照关联，仅把尚未发送的去重收件人作为「失败客户」；成功重试自动从当前名单退出，历史报告仍可查。`internal/core/campaign_delivery_overview.go` 以 `campaign_send_counts` 与当前失败客户统计给私域、公海（含组织维度）提供聚合概览。接口、字段和权限见 [活动 API](docs/docs/content/apis/campaigns.md)。

## 活动收件人快照与历史统计（v6.72.0）

`campaign_recipients` 与 `campaign_pool_recipients` 是不可变的历史快照：客户或公海联系人被删除时不再级联删除快照，源 ID 只作为历史引用保留（不设外键）。所有实时发送、可投递计数和跟踪解析仍显式 JOIN `customers` / `pool_contacts`，因此已删除/转移的收件人不会被再次发送。`campaign_send_counts` 对运行中、暂停、排期和草稿活动只统计当前可投递快照，对 `finished` / `cancelled` 活动统计全部历史快照；同一视图在无快照时回退到 `campaigns.planned_total`、`to_send`、`sent`。`campaigns.planned_total` 是首次启动后只增不减的历史受众数，`sync-campaign-progress` 只让 `sent` 增长，`to_send` 继续作为调度器可完成的实时剩余数。

`campaign_delivery_counts` 和 `CampaignDeliveryOverview` 使用同一历史口径，活动结束后删除客户或列表不会把计划/已发送/未发送清零。报表 `sent` 优先使用快照 `sent_at`，快照缺失时回退到按日期汇总的 `campaign_daily_usage`；失败客户在快照完全缺失时从不可变的 `campaign_send_errors` 取去重历史，并限制不超过历史未发送数。打开/点击仍按原有 `campaign_views` / `link_clicks` 计数，客户删除后逐人唯一数无法恢复，但总量保留。删除列表时的 `delete_customers=true` 只删除客户，不再影响活动历史。来源：`internal/migrations/v6.72.0.go`、`schema.sql`、`queries/campaigns.sql::{sync-campaign-progress,get-campaign-report-summary,get-campaigns-report-summary}`、`internal/core/{campaign_delivery_overview,campaign_failed_recipients}.go`。

v6.63.0 为活动增加 `retry_mode`，为两类收件人快照增加 `retry_selected`。`POST /api/campaigns/:id/failed-recipients/retry` 在工作区与活动锁事务内验证已暂停状态、全部选中身份及当前投放资格，然后原子写入选择并启动；`queries/campaigns.sql` 与全组织公海分配器仅领取选中快照。发送管道仍使用原有 SMTP、额度、暂停/延期及失败记录逻辑。定向补发自然耗尽后，存储层按剩余未发送数决定回到暂停或完成，并清除选择；普通手动继续/排期/取消时清除选择。导出沿用现有 Excel 和敏感字段边界；补发审计只记录活动和人数。

## BestEDM 发件服务账号与报表（2026-10-20）

`internal/bestedm` 是固定 HTTPS 上游的只读适配器，使用 HTTP Basic Auth 查询账号、服务、统计、失败地址 XML 和日志 JSON；20 秒超时、4 MB 响应上限、禁用重定向、识别 HTTP 200 的 XML 业务错误。失败地址仅通过 `failure_xml.go::escapeFailureEmailAmpersands` 转义纯文本 `<email>` 字段中未转义的 `&`，保留已有 XML 实体、CDATA、原始邮箱、重复记录及分类说明，再执行严格 XML 解析；不修补其它字段、属性或结构错误，也不丢弃解析失败记录。账号、统计和日志不应用此兼容。`cmd/delivery_provider.go` 负责独立 `delivery_provider:get` 读取权限与平台管理员配置边界、参数组合校验、安全配置 DTO、直接 Excel 导出；报表只有真实数据源，`mode` 等样例参数会被参数校验拒绝，失败即返回错误，不用空数据或零值兜底。个人 Key 的独立前缀 allowlist 不包含这些路由。

配置使用现有 `settings` 的保留行 `integration.bestedm`，不加入 `models.Settings`，避免通用设置读取暴露账号密码。通用按键写入拒绝该行，专用保存以数据库事务锁和 `expected_updated_at` 校验并发；测试读取已保存凭据，结果以原 JSON 比较更新，避免旧请求覆盖新配置，失败安全文本也持久化。凭据沿用既有 SMTP 设置的数据库机密保护，不回传密码；新增账号配置无需 schema 迁移或应用重启。更新、测试及导出登记业务审计，失败测试覆盖审计结果，不记录邮箱/凭据。

`frontend/src/views/DeliveryProvider.vue` 提供总览、发送分析、投递日志、账号设置；发送分析把批次统计与失败地址左右联动展示；`frontend/src/utils/providerBatches.js` 按批次分组，以组内最新统计日期倒序排列，组内记录也按日期倒序，分页按整组计数，分组标题和记录均可触发右侧筛选；批次下拉从日期查询结果去重生成，不将统计记录 ID 当发送任务 ID。页签写入 URL，`App.vue::routeViewKey` 排除 `tab`，切换页签保留草稿并使在途响应失效。页面、菜单、账号资料/安全配置状态、统计/失败地址/日志查询与 Excel 导出均由独立业务权限 `delivery_provider:get` 控制；最高管理员默认可用，普通角色须显式授予，普通设置/邮箱/组织管理权限不隐含授权。账号配置写入与连接测试仍仅限平台管理员，委派查看者不显示连接表单。所有服务商报表数据是平台范围，不随组织切换，也不自动关联或改写 Listmonk 活动统计；失败地址的客户编码匹配是例外，按调用者可见范围（平台管理员覆盖全部私域客户和一级公海，组织成员按本组织/本人及有效公海分配）。查询日期使用上次成功应用的范围，批次选择同步指标和失败明细；日期刷新失效旧明细，快速切换批次用请求序号屏蔽过期响应。全部批次下选具体错误类型时，后端以 `type=-1` 按日期获取全部失败记录，再按 `error_type` 筛选后聚合或导出，无需批次、不逐批次遍历；已选 `task_ident` / `task_id` 时保留上游类型查询。邮箱/客户编码本地搜索与后端 Excel 的 `search` 条件一致（大小写不敏感），不透传上游；分组失败地址在邮箱后展示调用者可见范围内命中的去重客户编码，导出包含同名列，以及本地化“可删除/Deletable”列（任一原因为 1/8/9 时为是，绿色；否则为否，灰色，逐条导出按该行类型判断）；原始 API 默认保留重复记录，页面与导出通过 `group_by=email` 调用 `cmd/delivery_provider_failures.go::summarizeProviderFailures` 合并邮箱，返回总次数及全部分类/说明的分项次数，不将返回记录数推断成 SMTP 尝试次数；点击“查日志”会携带邮箱与当前批次，以该批次最早的统计日期发起一次日志查询；未选批次时取全部已加载统计的最早日期，无有效统计日期时回退已应用查询的开始日期，不读取未提交的日期草稿。日志不自动轮询或跨日期重试，用户仍可改日期后显式查询；统计日期不等于已确认的实际发送日期。旧 `tab=failures` 链接兼容打开发送分析。API 查询连接与实际 SMTP 投递状态分开；SMTP 无效地址的日期级局限在页面和文档明确展示。

失败地址支持“关联客户并入黑名单”（2026-10-21，单行与批量）：分组查询按 `LOWER(TRIM(email))` 精确匹配调用者可见的私域客户（平台管理员全部；组织经理本组织；普通成员本人）与公海联系人（平台管理员/公海主数据持有者看全部一级公海，组织成员只看本组织 active 分配），返回不含邮箱的 `matches: [{kind,id,pool_id,pool_name,customer_code,name,status,blocked,can_block}]`；匹配失败只隐藏关联信息，不影响报表本身。分组表格在邮箱右侧展示去重后的命中 `customer_code`（无命中或空编码留空），页面、`search` 与 Excel 导出共用同一匹配与过滤结果。失败地址表新增行复选框与当前筛选全选，批量条提供“批量加入/移出黑名单”；单行与批量都先进入二级范围选择（两者/私域/公海，按命中数量启用），确认框按所选范围逐条显示“将处理/全部跳过”。写操作是独立的 `PUT /api/delivery-provider/failures/blocklist`（`delivery_provider:blocklist`，接受 `emails` 数组、`action` 与 `scope`），服务端按邮箱重新解析目标（私域与公海各一条 `= ANY(...)` 批量查询）并复核 `customers:blocklist` / `pools:master_manage`，无权限目标记为 skipped，不整单失败；私域复用工作区事务拉黑/恢复，公海新增联系人口径的 blocklist/unblocklist（archived 不复活）。公海侧对应入口为 `PUT /api/pools/contacts/blocklist`（`pools:master_manage`），公海客户表格行内与批量条均提供加入/移出，补上此前只能通过导入设置黑名单、无法撤销的缺口。操作区改为“查日志/加入黑名单”两个纯图标按钮（tooltip + aria-label），未匹配地址只跳过、不创建客户或导入列表。来源：`internal/core/provider_blocklist.go`、`cmd/delivery_provider_blocklist.go`、`frontend/src/views/{DeliveryProvider,Customers}.vue`。 批量权限过滤使用单条 `id = ANY(...)` 查询与一次列表成员校验，不逐地址查询。

契约：[发件服务](docs/content/delivery-provider.md)、[API](docs/content/apis/delivery-provider.md)。验证：`internal/bestedm/client_test.go`、`cmd/delivery_provider_test.go`、`internal/core/provider_blocklist_test.go`、`cmd/delivery_provider_blocklist_test.go`、`frontend/cypress/e2e/delivery-provider.cy.js`。

### 平台自动拉黑（v6.70.0，2026-11-03）

`internal/providerautomation` 持有规则校验、调度计算、失败证据筛选、匹配及事务执行；`cmd/delivery_provider_automation.go` 负责平台管理员专用 API、上游凭据注入和后台一分钟检查器。`cmd/main.go` 启动 worker，在关闭数据库前取消并等待退出。规则固定为 `private` / `pool` 两条：分别覆盖全平台个人/组织私域和全部共享公海联系人，独立开关、类型、每日时间/小时间隔、1–31 天回查和排除邮箱；默认关闭，默认类型为 1/3/6/8/9。时区沿用 `internal/tz`，不随浏览器或工作区切换。

新装 schema 与幂等迁移 `v6.70.0` 创建 `provider_blocklist_rules`、`provider_blocklist_runs`、`provider_blocklist_items`。保存用版本号与 scope advisory transaction lock；执行用同 scope 的 PostgreSQL session lock，阻止跨进程并发与执行中编辑。启用保存、手动执行均校验最近15分钟内、同 scope/version/config 的成功预览；保存后旧预览作废。启用只安排下次执行，不立即处理。worker 启动及每分钟检查到期任务，逾期只补一次、按当前时间重算下一次；失败也等下个计划，不密集重试。手动执行不要求定时启用；新界面将当前条件作为可选config提交给run，由Execute在scope锁内校验同version/config的检查后执行，不保存规则、不更新版本、开关或last/next_run_at。省略config的旧API仍使用已保存规则并重算下一次计划。前端自动串联检查与确认，定时保存自动检查后PUT，不将预览/版本管理交给用户；取消只留下检查记录，不改客户或定时规则。`ProviderAutomation.vue`在deactivated/beforeDestroy递增页面代次并关闭持有的确认框，检查响应与确认回调均验证同一代次，返回后旧响应不能发起run。手动config只从草稿取类型/回查/排除，调度字段沿用已保存规则；定时草稿独立保留。失败分支重新读取历史，只更新runs，不覆盖输入或原始错误；历史读取失败支持单独重试，序号保护避免旧历史覆盖新记录。共享`Utils.confirm`返回Buefy实例供调用方关闭，原调用参数及回调行为不变。中断的 running 记录在下一次拿到 scope 锁时标为 interrupted。

每次按日期以 `type=-1` 获取完整失败记录，沿用严格 XML 和邮箱 `&` 兼容、20秒上游超时/4 MB 上限，不逐批次遍历、不使用页面分页或记录次数阈值。规范化邮箱只做 trim/lower，保留错误邮箱原字符，匹配已有客户、不创建记录。匹配时重新检查转移中客户/归档组织/归档公海联系人，不可处理者跳过；排除名单按规范化邮箱匹配，私域与公海互不影响。私域复用既有黑名单语义，同时把客户列表关系置为 unsubscribed；公海设置共享联系人 blocklisted，影响使用该联系人的全部组织。已拉黑者幂等跳过，不自动恢复订阅或解除黑名单。人工恢复前可先把邮箱加入该规则排除名单。

run 在请求前持久化，客户状态、订阅关系、全部分页明细及成功状态在一个事务内提交；报表或持久化失败不提交部分客户变更。明细保留目标 ID/名称/邮箱、命中类型/记录数与结果，只有平台管理员可读取。页面展示最近20次预览/执行；明细API保持每页50条，界面默认每页20条并复用AppPagination选择10/20/50/100条，按持久化结果计数计算总条数，将界面页映射到一个或多个固定API页后按位置切片，不丢弃跨页记录。明细窗仅正文滚动，标题/关闭和通栏分页保持可见，关闭后焦点回到触发按钮；数据库保留历史，不自动清理。审计记录配置/手动操作及系统执行的 scope、数量和结果，不记录邮箱、原始响应或凭据。`ProviderAutomation.vue` 是“投递日志”之后、“账号设置”之前的管理员专用页签内容，沿用现有 Buefy 交互、手机单列与原位失败恢复。验证入口：`internal/providerautomation/rules_test.go`、`cmd/delivery_provider_automation_test.go`（`ADMIN_AUTH_TEST_DSN` 临时库）、`frontend/cypress/e2e/provider-automation.cy.js`。

## 全链路统一时区（2026-10-20）

全系统只有一个时钟，来源是部署：容器/主机的 `TZ`（Compose 默认 `Asia/Shanghai`，可用 `TZ=Etc/UTC` 覆盖）。`app.timezone`（`LISTMONK_app__timezone`）只在同一镜像需要按实例区分时覆盖；两者都缺失时回退 `Asia/Shanghai`，不再默认 UTC。`internal/tz` 是唯一解析入口：`Init` 在读取配置后、连接数据库前执行，设置 `time.Local`、写入 `TZ`，并提供 `Now/In/Location/Name/OffsetLabel`；`cmd/main.go` 匿名导入 `time/tzdata`，精简镜像无需安装 tzdata 也能解析时区名。

- 数据库会话：`cmd/init.go::initDB` 在 DSN 追加 `timezone=<apptz.Name()>`（`db.params` 已显式指定 `timezone=` 时不覆盖），使 `NOW()`、`created_at::DATE`、仪表盘物化视图与活动/供应商每日额度使用同一日历日。
- 后端：日志、模板 `Date` 函数（`cmd/init.go`、`internal/manager/manager.go`）、审计导出文件名改用 `apptz.Now()`。
- Excel 导出：单元格时间按部署时区写入（`exportSheet.addRow`、`exportTimestamp`），表头由 `exports.createdAt/updatedAt/occurredAt/firstError/lastError` 的 `%s` 占位符填入时区名；`i18n/{en,zh-CN,zh-TW}.json` 的 `*UTC` 键已更名。
- 接口：`/api/config` 返回 `timezone` 与 `timezone_offset`，前端 `frontend/src/time.js` 据此对 dayjs 设置 `tz.setDefault`，`utils.js` 的 `niceDate/parseDateTime/duration`、活动发送时间/每日恢复时间选择器、分析报表与维护页日期范围、邀请到期时间（`wallClockISO`）、审计下载文件名和 API Key 到期月份全部按部署时区解析与展示，浏览器时区不再产生影响。

- 部署单元：Jenkins 流水线的 systemd unit 显式写入 `Environment=TZ=$app_timezone`（参数 `APP_TIMEZONE`，默认 `Asia/Shanghai`）。此前 unit 只有 `LISTMONK_app__address`，进程会继承宿主机时区；宿主机为 UTC 时，写入数据库的 `next_resume_at` 按 UTC 墙钟计算，管理端按上海时区回显成 `daily_resume_time` 加 8 小时（09:00 显示为 17:00）。

**每日续发时间不变量**：`next_resume_at` 是绝对时刻，其在部署时区下的墙钟必须等于活动自身的 `daily_resume_time`。`internal/manager/pipe.go::deferCampaign` 在落库前用 `schedule.ResumeTimeMatchesWallClock` 校验，不一致时拒绝延期并记录日志，避免进程时区再次静默改写续发时间；`daily_resume_time` 为空或无法解析时视为无期望值，保留原有行为。`internal/schedule/daily.go::NextDailyResumeAt` 在夏令时空档会顺延一天，而不是写入与配置不同的小时。

**历史数据修复**：`next_resume_at` 只在延期时写一次，修复代码无法改写已落库的行。`internal/migrations/v6.62.0.go` 把所有 `status='deferred'` 且墙钟与 `daily_resume_time` 不一致的活动重锚到部署时区下下一个该时刻；判定按墙钟比较，已正确的行（包括迁移自身刚修好的行）不会被再次移动，重复执行是幂等的。上线后无需再手工改库，升级即自动修复。

回归入口：`internal/tz/tz_test.go`、`internal/schedule/daily_test.go`、`internal/migrations/v6.62.0_test.go`、`cmd/deploy_timezone_test.go`、`go test ./internal/schedule/... ./internal/manager/...`、`frontend/cypress/e2e/excel-exports.cy.js`。

## 事务模板共享页脚（2026-10-20）

事务模板与归档模板复用活动页脚的 `{{ RootURL }}`、`{{ SiteName }}`、`{{ LogoURL }}`，但这些函数原先只注册在 `Manager.TemplateFuncs`（按活动编译）。已改由 `Manager.makeGnericFuncMap`（`GenericTemplateFuncs`，事务模板编译/渲染路径）提供，`manager.Config` 增加 `SiteName`/`LogoURL`，`cmd/init.go` 从 `UrlConfig` 注入。新增 `internal/manager/template_funcs_test.go` 直接编译/渲染 `sample-tx.tpl` 与 `default-archive.tpl`，防止函数再次被移回活动专用映射。

## 活动编辑器占位符插入（2026-10-20）

活动内容页通过 `Campaign.vue` 将客户占位符渲染为可聚焦按钮，点击时调用共享 `Editor.vue::insertText`，不把内容追加到正文末尾。CodeMirror 通过 `EditorState.replaceSelection` 写入 HTML/Markdown 并进入自己的历史栈；TinyMCE 在保存的选区上使用 `insertContent`，按当前行内祖先复制 `strong`、链接、颜色等标签；纯文本及可视化编辑器分别保留最近的原生文本字段选区。按钮的 `mousedown` 阻止焦点丢失，插入后各编辑器恢复焦点，备用纯文本正文也由同一插入辅助函数处理。只读活动由 `canEdit` 禁用按钮。回归入口：`frontend/cypress/e2e/campaign-placeholders.cy.js`。

## 组织公海分配工作台（v6.61.0）

公海列表状态列复用私域的客户状态人数标签，不显示列表启用/归档或分配状态；有客户查看权限且无退订时显示中性的“退订 0”，有退订时保留红色提示。点击退订人数以 `pool_status=unsubscribed` 进入对应一级公海或组织分配的客户页。`cmd/customer_lists.go::GetLists` 仅为非 minimal 且有 `pools:get` 的响应调用 `internal/core/pool_list_stats.go::EnrichPoolListUnsubscribeCounts`，批量填充已授权列表的 `customer_statuses.unsubscribed`。统计按联系人去重，仅计未恢复的 `source=unsubscribe` 排除，成员与组织边界对齐 `QueryPoolContacts`；个人空间一级池的平台管理员/主数据维护者可汇总所有组织；组织空间所有账号限定当前组织，分配行始终限定目标组织。人工移除和已恢复退订不计入；不新增权限或迁移。

公海子行的“管理分配”和父行的分配入口打开 `PoolAllocationWorkbench.vue`，采用用户选定图三的居中双栏布局。左侧目标组织不切换当前工作区，右侧有客户分配、分配信息和操作记录；查询参数 `manage_pool`（一级公海列表 ID）、`manage_org`、`manage_tab` 支持刷新恢复。保留原公海父子树、筛选与分组分页。普通列表更新/归档/删除路径拒绝分配类型。

页签 URL 同步不重建外层页面或工作台。各页签在当前目标内保存筛选、页码/条数、选择和内容滚动位置；已加载数据直接恢复，首次/失败加载仅显示页签内 loading。重复点击当前页签不发请求，切换使旧页签未完成响应失效；CRUD 成功后使缓存失效并在当前/下次访问时局部重查，不删除未保存表单。切换组织清理页签缓存，避免跨目标数据复用。工作台使用稳定视口高度、正文独立滚动，切页签不使外框上下跳动。

`cmd/pool_allocation_management.go` 和 `internal/core/pool_allocation_management.go` 独立派生/验证分配能力。最高管理员或显式 `pools:allocation_platform_manage` 可跨组织操作，不复用组织管理、主数据或投放权限；普通 `pools:manage` 限当前组织及有效成员。无 `pools:get` 只提供管理元数据，不返回成员行和数量；成员专用 DTO 始终脱敏，候选范围按目标组织分配部门收敛，最高管理员可选整个来源池。记录另需 `audit:get`，仅查询目标分配相关事件。个人 API Key 的独立前缀 allowlist 未开放 `/api/pools/*`，新接口不可凭角色绕过此限制。

迁移 `v6.61.0` 为分配加入 `active/disabled/detached`、备注、乐观版本及更新时间，旧数据默认 active，不自动授予新权限。改名/启停/解除/恢复使用 `expected_version`；解除要求原因、精确组织名且无未结束活动引用，逻辑解除保留成员、排除、投递和审计历史。恢复绑定沿用 ID 并返回 disabled，需再次显式启用。成员批量操作上限 100、事务全成全败，移除/恢复只改变目标组织关系，不修改联系人邮箱、部门或黑名单，不改变投放授权。新管理写入和审计 `RecordTx` 同事务。

所有变更在组织、来源/分配列表、分配锁内重验状态、转移和成员范围。活动保存与分配变更共用来源列表锁，解除引用检查不允许并发新建引用穿透；已排队公海收件人在 claim 和 SMTP 前再次检查分配/组织/来源/成员/黑名单/排除与普通组织投放授权。独立的 `campaigns:public_pool_send` 全组织策略仍不借用普通组织授权，但同样不能绕过分配停用或成员移除；已经进入 SMTP 的投递不可撤回。

兼容性：原 `pools:manage` + `pools:delivery_manage` 组合不再推导跨组织分配能力，管理员需明确授予新权限。投放-only 入口保留原授权面板。接口契约见 [Public pools](docs/content/apis/pools.md)，交互和验收记录见 [设计规范](harness/designs/2026-10-19-org-pool-allocation/INTERACTION_SPEC.md)。

## 管理端统一分页与运行时资源（2026-10-19）

`frontend/src/components/AppPagination.vue` 提供每页 10/20/50/100 条、页码按钮和输入页码跳转；保留页面已有默认条数（如城市 8、客户活动 10、审计 50）。切换条数通过 `per-page-change` 交给页面处理，回到第一页并保留筛选与排序；服务端列表发送 `per_page`，本地列表调整切片。有结果的单页仍可调整条数，零结果隐藏分页（内部页数下限仍为 1）；无效页码不发请求。

`PaginatedTable.js` 继承 Buefy 0.9 的表格，只替换内部 `BTablePagination` 为 `TablePagination.vue`，保留列注册、顶部工具栏、选中和分页事件。Buefy 0.9 根入口仅导出插件，`BTable` 必须从 `buefy/dist/esm/table` 导入；升级 Buefy 时需复核这一适配边界。公海列表继续独立按完整父子分组分页，不能对展开行二次切片。

`frontend/vite.config.js` 的 `listmonk-backend-assets` 在 `transformIndexHtml` 的 `post` 阶段注入 `/admin/custom.css`、`/admin/custom.js` 和 favicon，避免开发 HTML 再次添加 `/admin` 前缀。生产仍由 Go 提供这些资源，并替换 `asset_version`。回归入口：`frontend/cypress/e2e/{pagination,pool-list-tree}.cy.js`。

## 管理端样式编译（2026-10-20）

`frontend/vite.config.js` 的 SCSS 使用 `api: 'modern-compiler'`（Dart Sass 现代编译器 API），并用 `quietDeps: true`、`silenceDeprecations: ['import']` 静音依赖包噪声。Bulma 0.9 与 Buefy 0.9 仍是 `@import` 式源码，迁移到 `@use` 需要破坏性升级，因此这两项无法在本层消除。`src/assets/style.scss` 与 `src/assets/styles/_variables.scss` 自身改用 `@use "sass:color"` / `@use "sass:map"`，不再使用 `darken()`、`lighten()`、`map-merge()` 等全局函数；新增或修改样式时应继续使用模块化函数。

Bulma 入口改用显式路径 `bulma/sass/utilities/all` 与 `bulma/bulma.sass`，不再依赖 `resolve.alias` 的 `bulma` 前缀别名（该别名会错误重写 `bulma/sass/...` 子路径）。迁移前后生产 CSS 逐文件比对一致，属纯构建行为变更。回归：`yarn build` 无 Sass 弃用告警，`yarn lint`。

## 活动克隆与模板引用（2026-10-12）

`internal/core/workspace_actions.go::CloneCampaignForWorkspaceWithSource` 在事务锁内重验活动、模板、素材与组织权限。同空间克隆时，若新活动所有者按普通发送权限可以使用原模板，则保留原 `template_id`，不新增模板或仅属于模板的素材副本；活动自己的素材仍独立复制并重写正文引用。个人空间还要求原活动与新活动所有者一致，平台管理员的巡查权限不作为模板复用的发送授权。

跨空间克隆、组织经理或平台管理员复制其他所有者的私有模板依赖时，保留原独立快照路径：新模板与模板素材归属目标所有者/空间，保持私有并重写引用。可视化活动没有持久 `template_id`，继续复制活动正文与素材。复用模板意味着之后修改模板会同时影响引用它的活动，与普通新建活动选用同一模板一致；已有 `(copy)` 模板不自动合并或删除。回归：`cmd/campaign_clone_test.go::TestCampaignCloneTemplateReference`、`internal/core/workspace_actions_test.go::TestCanReuseCampaignTemplate`、`frontend/cypress/e2e/campaign-clone-template.cy.js`。

## 活动发送错误统计（v6.59.0）

### 营销收件人累计重试上限（v6.65.0）

统一投递设置新增 `smtp_delivery.max_recipient_retries`，默认 3，允许 0–1000，表示首次投递之外最多重试的次数；0 为失败后不再重试。仅 regular 的 `email` / `email-*` 活动受限，覆盖私域、单组织公海及全组织公海；系统通知、事务邮件和 opt-in 不采用此累计策略。自 v6.67.0 起普通营销不在单封邮件内部重试，`max_msg_retries` 仅约束非营销/opt-in 的单次 SMTP 网络尝试；营销改由持久队列按轮安排，累计上限仍独立生效。

`campaign_recipient_retry_exhausted(campaign_id,recipient_type,recipient_id)` 统一从不可改写的 `campaign_send_errors` 判断累计失败是否超过重试上限，借现有 recipient 索引读取至上限所需的记录；它不受报告搜索、分类筛选或旧归属可见性影响，且不向调用方暴露旧诊断。普通与两类公海领取、Core 定向补发资格共用此判定。`RecordCampaignSendFailure` 按活动→收件人锁序，在同一事务写失败历史、累计错误数和收件人 `failed` 终态；随后 pending 回写不得覆盖 failed/sent。失败历史持久化失败时发送器立即暂停，避免丢失计数后无限重试。主动停止、额度延期和关闭不生成失败事件，也不消耗次数。

暂停、恢复、调度重载、重启、受众刷新与定向补发均保留累计记录及终态。重新加载活动会按历史和当前上限收敛未终止收件人；已 failed 不自动复活，即使后来调大上限。失败列表和 Excel 保留这些人，显示「已达累计重试上限」、`retryable=false`；概览仍计入失败人数，从可继续发送的 unsent/waiting 中排除，且不混淆不同归属的可见失败。schema 与 v6.65.0 同步新增 failed 枚举和判定函数，升级只补缺失的默认配置并依据已有明细收敛终态，不猜测早期仅有活动总数的个人失败次数。来源：`cmd/{manager_store,campaign_recipient_retries_test}.go`、`internal/core/{campaign_failed_recipients,campaign_delivery_overview}.go`、`internal/manager/{manager,pipe,recipient_retries_test}.go`、`internal/migrations/v6.65.0{,_test}.go`、`frontend/src/views/settings/smtp.vue`。

`campaigns.send_errors` 保存活动累计失败次数，发送 worker 与收件人渲染失败通过 `CampaignSendErrorStore` 调用 `cmd/manager_store.go::RecordCampaignSendError`，数据库原子递增，普通与公海收件人共用同一活动统计。每日额度耗尽、主动停止和服务关闭不计入；SMTP/回信路由不可用及普通发送失败计入。重试失败重复计数，成功重试、暂停续发及重启不清零；不是当前失败收件人数，也不是退信数。渲染失败归还 pending 并参与单次运行的错误暂停阈值。列表、详情及运行统计 API 返回 `send_errors`；`Campaigns.vue` 使用运行统计轮询展示，暂停后重新读取持久化总数。迁移 `internal/migrations/v6.59.0.go` 为旧活动置零，不从日志或 pending 状态猜测历史错误；新建/克隆活动从零开始。

活动每日上限只按部署时区当天成功发送的邮件计数；queued 收件人仅预占容量，预占满额返回 `ErrCampaignBatchPending`，活动 producer 本地等待 worker 持久化结果后重新领取，不据此延期，也不阻塞其他活动。失败归还 pending 并释放容量，成功才消耗每日额度；达到成功上限且仍有未发送收件人，或 SMTP 每日额度耗尽，才延至次日 `daily_resume_time`；最后一封恰好达到上限时直接完成。普通与公海收件人的 sent 状态、`campaign_daily_usage` 和累计成功数在同一事务内更新，按活动→收件人锁顺序且已 sent 不重复累计。结果写入或失败归还出错时暂停，避免留下无人处理的 queued 预占。停止/关闭会中断 producer 的等待与投递进度等待；暂停时未发送的 queued 预占仍由收件人重置释放；无需迁移或重算历史每日使用量。SMTP 额度耗尽只输出延期日志，不打印 `error sending`。普通发送错误达到 `MaxSendErrors` 时暂停，阈值只计算本轮运行。来源：`cmd/{send_limits,manager_store,campaign_daily_limit_test}.go`、`internal/manager/{manager,pipe,daily_limit_test,send_errors_test}.go`、`queries/campaigns.sql`。

### 错误原因与客户汇总（v6.60.0）

生产 Store 实现 `CampaignSendErrorDetailStore`，`RecordCampaignSendFailure` 在同一 SQL 语句中新增 `campaign_send_errors` 失败事件与递增 `send_errors`；旧 count-only Store 仍有兼容回退。事件保存发送时的客户编码、姓名、邮箱、私域/公海 ID、目标组织、阶段、错误分类、SMTP 状态码、错误原文与时间；凭据模式、NUL/control 字符过滤，原文限 4000 字符。事件绑定当时活动所有者与工作区，普通用户不得通过活动转移读取前所有者快照，私域客户转移也隐藏旧明细；删除客户后保留原活动历史，删除活动级联清理错误事件。

`GET /api/campaigns/:id/send-errors` 按客户快照、错误原文、阶段和分类汇总重复失败，提供分类次数、分页和姓名/客户编码搜索；私域详细诊断的显示、搜索和导出由独立 `campaigns:private_send_error_details` 控制，缺少该权限仍可见分类、状态码与次数。该权限不解锁邮箱，按私域邮箱字段搜索仍需 `customers:sensitive_read`。`/send-errors/export` 按相同筛选导出全部汇总行的 Excel，附错误原因汇总工作表与历史缺明细次数；表头/分类跟随当前语言，原文与客户字符串作为文本写入。两端要求活动所有者/平台管理边界、原列表授权、`campaigns:get_analytics`、`campaigns:recipients` 和对应私域/公海查看权限；导出另需匹配源类型的客户导出权限。个人 Key 需 `campaigns:recipients`，私域明细另需 `customers:read`，公海另需 `customer_lists:read`。无诊断权限时私域详细原文置空，非平台公海邮箱脱敏且错误原文置空，保留分类/状态码；不依赖个体追踪开关。Core 查询再次验证当前活动范围、归档/转移状态与私域客户范围。

管理端从活动错误次数打开 `CampaignSendErrors.vue`，支持分类/搜索、跨页统计与 Excel 导出；关闭或工作区切换使旧请求失效。历史 `send_errors` 未保存的明细以缺失计数提示，不从日志推测。来源：`cmd/{campaign_send_errors,campaign_send_error_report_test,manager_store}.go`、`internal/core/campaign_send_errors.go`、`internal/manager/{send_failure,send_failure_test}.go`、`internal/migrations/v6.60.0{,_test}.go`。

## 业务权限分组与独立动作门（v6.56.0）

列表删除支持可选 `delete_customers=true`，管理端先确认列表，再选择仅删列表或同时删除对应客户。默认保留客户；同时删除仅作用于本次所选列表独占、当前操作者可维护且非待转移的客户，其他列表（包括归档及已退订成员）仍在使用的客户与无关孤立客户保留。私域另需 `customers:delete`；公海沿用 `pools:master_manage`，共享其他一级公海或存续组织分配的主数据保留，分配删除不得清除主数据；个人 API Key 另需 `customers:write`。Core 在组织锁后先锁客户再锁列表，与成员写入顺序一致；锁内重查关联和共享关系，客户/列表同事务删除，有新关联竞态返回冲突而不倒序加锁。审计记录选择及实际客户删除数。来源：`cmd/customer_lists.go`、`internal/core/{list_customer_deletion,workspace_mutations}.go`、`frontend/src/views/CustomerLists.vue`。

角色配置以私域客户与列表、公海客户与列表、营销活动、模板与素材、发信与回信邮箱五组呈现业务权限，不设计预设角色。`frontend/src/utils/businessPermissions.js` 只负责显示分组，服务端仍持久化原权限 ID；旧角色的部分授权不会因打开、保存而扩展。名称、映射、依赖和升级语义见 [业务权限说明](docs/content/business-permissions.md)。

新增 `customer_lists:delete`、`pools:master_manage`、`pools:delivery_manage`、`assets:share`、`mailboxes:use`、`mailboxes:manage`。组织身份和所有权决定数据范围，不能绕过查看、导出、统计或私域敏感信息权限；列表、明细、写入响应、Excel、API JSON 和收件人报告一致脱敏，省略的编辑字段保留原值。全局模板也要求查看/维护权限，改变共享范围另需共享权限。发信与回信邮箱使用和配置分别授权，配置仍保留所有者/组织边界。

公海主数据授权以 `WorkspaceAccess.PoolMaster` 表达，只为平台归属、非待转移的一级 `pool` 扩大范围；工作区解析、查询、单行检查和事务锁统一传递，不能提升私域或其它资源能力，委派维护者的联系人 DTO 仍脱敏。组织分配的本组织管理需 `pools:manage`，跨组织管理独立使用 `pools:allocation_platform_manage`；本组织创建先检查已有投放授权，跨组织管理者可预建未授权分配，但任何创建都不自动写入投放授权。`GET /api/pools/organizations?purpose=allocations` 供跨组织分配管理者使用；默认目录仍需 `pools:delivery_manage`。两种目录只含活动组织 ID/名称，不授予组织管理或成员身份。

迁移 `v6.56.0` 保留旧角色的列表删除、模板/素材共享、邮箱自助能力及已有组织管理员的分配能力；重复执行不增加重复授权，不自动授予公海平台级权限。回归：`cmd/business_permissions_test.go`、`cmd/org_pool_allocation_permissions_test.go`、`internal/migrations/v6.56.0_test.go`、`frontend/cypress/e2e/business-permissions.cy.js`。

## 公海客户回信地址与活动优先级（v6.55.0）

公海 CSV/XLSX 导入仍需映射客户编码与姓名列，但两列内容允许为空或仅含空白，规范化后保存为空字符串。普通导入与黑名单导入遵守同一规则；邮箱、分配部门内容仍必填，客户编码和姓名仍参与身份比较和重复记录判定。不同身份的空编码客户不产生编码冲突记录。同步返回所有逐行校验失败、文件内重复行及客户编码冲突；异常 DTO 只含源行号、客户编号、分配部门和原因，不返回邮箱。管理端按类型过滤/搜索、分页查看明细并导出 Excel 错误报告。来源：`cmd/pools.go::parsePoolContactImportRows`、`internal/core/pools.go::ImportPoolContacts`、`internal/core/pools_import_test.go`、`frontend/src/views/Import.vue`。

统一导入支持可选 `reply_to`/“回信邮箱”，该字段可填一个或多个邮箱地址，用逗号或分号分隔（发信时全部写入 Reply-To）；公海导入的 `email` 单元格可以包含多个地址，解析器会提取地址并为每个地址复用同一行的客户编号、姓名、分配部门和回信邮箱。四列旧模板仍可导入。同身份重导入更新或清空地址而不重复创建。组织邮箱配置需 `mailboxes:manage` 与组织管理边界，联系人导入需 `pools:master_manage`。导入地址只控制 Reply-To，不创建邮箱、不保存凭据、不授予收信能力。

迁移 `internal/migrations/v6.55.0.go` 保留历史路由地址，重复运行不覆盖已有来源；`schema.sql`、安装示例、创建/更新/克隆及前端请求同步支持优先级。来源：`models/{pools,campaigns}.go`、`internal/core/{pools,pool_reply_routes,pools_tx}.go`、`queries/campaigns.sql`、`cmd/{pools,campaigns,manager_store,install}.go`、`internal/manager/manager.go`、`frontend/src/views/{Import,Customers,PoolContactForm,Campaign}.vue`。


本文档描述当前仓库的实现边界、运行方式和安全约束，是贡献者理解代码的工程入口。用户使用说明位于 `docs/docs/content/`；当实现、命令、部署方式或权限规则变化时，必须在同一变更中同步更新本文及受影响的用户文档。

## 系统全景

```text
浏览器 / API 客户端
        │  HTTPS、会话 / Basic / Bearer 认证
        ▼
Vue 2 管理端 ──────── REST `/api/*` ───────► Go + Echo 服务 (`cmd/`)
  Vite 开发服务器                                │
                                                  ├─ Core：业务、工作区与事务锁
                                                  ├─ Manager：活动批次与 SMTP/Postback 发送
                                                  ├─ Importer、Cron、Bounce（Webhook / POP3）
                                                  ▼
                                           PostgreSQL（数据、会话、迁移）
                                                  │
                                   静态资源、邮件模板、i18n、文件/S3 媒体
```

生产构建把 Go 二进制、`frontend/dist`、SQL、静态文件和语言包用 `stuffbin` 打包为单一 `listmonk` 可执行文件。开发模式则让 Go 服务从磁盘读取 `frontend/dist`，并可由 Vite 独立提供前端热更新。

本仓库的默认本地开发拓扑是“Docker 中间件 + 主机应用”：开发 Make 目标从
`dev/docker-compose.yml` 只启动 PostgreSQL、MailHog 和 Adminer；Go 使用
`dev/config.local.toml` 连接宿主机发布的 PostgreSQL 端口，由 Air 监听
Go/SQL/TOML 文件并重启进程；Node.js 运行
Vite，前端开发服务器把 API、登录、工作区选择、找回密码和 OIDC 请求代理到本机 Go 服务；
这些服务端渲染页面必须继续走 Go，不能被 Vite 的 SPA fallback 接管。需要隔离环境时，
`make dev-docker` 仍可同时运行 Compose 中的 backend 和 front 服务。

## 目录与职责

| 路径 | 职责 |
| --- | --- |
| `cmd/` | 程序入口、Echo 路由、HTTP 处理器、初始化与配置加载。 |
| `internal/core/` | 领域操作、工作区查询、资源授权及带锁的事务写入。 |
| `internal/manager/`、`internal/messenger/`、`internal/bounce/`、`internal/replyai/`、`internal/subimporter/` | 邮件调度/投递、退信、AI 回信分类、批量导入等后台能力。 |
| `models/`、`queries/`、`schema.sql`、`internal/migrations/` | Go 数据模型、具名 SQL、初始结构和版本迁移。 |
| `frontend/` | Vue 2 管理端；`src/views/` 为页面，`src/components/` 为共享组件，`src/assets/styles/` 为设计令牌与分层样式，`cypress/` 为端到端测试。设计约束见 `docs/harness/UI_DESIGN_SYSTEM.md`。 |
| `frontend/email-builder/` | 独立的 React 18 + TypeScript 邮件编辑器。 |
| `static/`、`i18n/` | 公开页面、邮件模板、媒体静态资产和语言包。 |
| `dev/`、`deploy/`、`.github/`、`Jenkinsfile` | 本地容器、离线部署包、GitHub Actions 与 Jenkins 流水线。 |

## 技术栈

- 后端：Go 1.26.1、Echo v4、`sqlx`/`goyesql`、Koanf、PostgreSQL。
- 认证：PostgreSQL 持久化会话、传统 API 用户令牌、个人 Bearer API Key，以及可选 OIDC/OAuth2 与 2FA。
- 前端：Vue 2、Vue Router、Vuex、Axios、Buefy/Bulma、Vite；依赖由 Yarn 1 锁定。邮件编辑器采用 React 18、MUI、TypeScript 和 Vite。
- 运维：Docker Compose、systemd、GoReleaser；测试使用 Go `testing`、ESLint 和 Cypress。

## 权限控制算法

### 首次管理员引导与 OIDC 身份绑定

- 首次安装的管理员引导在数据库事务内串行化：`Core.FirstTimeSetup`（`internal/core/first_time_setup.go`）在同一事务中先取 `pg_advisory_xact_lock`，再检查是否已有用户并创建 Super Admin 角色、首个管理员及其资源归属，因此只有一个调用方能成功。并发失败方返回 `ErrFirstTimeSetupDone`，`cmd/auth.go` 的 `LoginSetupPage` 清除 `needsUserSetup` 后回退到普通登录流程（等价于“已完成设置”的行为），不会产生第二个 `role_id=1` 用户。`App.needsUserSetup` 只是内存提示，不承担互斥职责。
- OIDC 登录只在 provider 明确断言 `email_verified: true` 时才绑定账号：`auth.VerifyOIDCEmailClaims`（`internal/auth/auth.go`）是纯函数，ID token 与 userinfo fallback 合并后的 claims 都必须通过它；`false` 和缺失（provider 未提供该 claim）一律拒绝，`cmd/auth.go` 的 OIDC 回调在登录与自动建号前再次校验。部署侧配置见 `docs/docs/content/oidc.md`。

### 认证兼容边界（v6.27.0+）

v3→v4 浏览器 BasicAuth/session Cookie 升级兼容窗口已结束。请求携带 `Authorization` 时，`internal/auth` 始终按显式 API 凭据认证；即使同时存在有效 `session` Cookie，也不会静默回退至 Cookie 会话。浏览器客户端必须移除缓存的旧 BasicAuth 凭据；失效凭据按 API 认证规则拒绝。Cookie 会话继续仅用于不携带 `Authorization` 的浏览器请求，`Basic`/`token` 和 Bearer 继续是 API 认证方式。

每个受保护请求必须同时通过下列边界，前一层通过不代表后一层自动通过：

1. **认证与令牌约束**：`internal/auth` 验证会话、Basic/`token` API 凭据或 Bearer Key。个人 Key 仅可使用创建者身份、绑定的个人/组织工作区和显式 scopes；它只能缩小能力，不能扩大角色、成员资格或资源所有权。密码/2FA/OIDC 认证成功后，浏览器流程先进入 `/admin/select-workspace`（`cmd/select_workspace.go`）：服务端为普通用户计算个人空间与活跃组织成员空间，为最高管理员列出全部活跃组织；仅一个空间时页面自动进入，多个时由用户选择，选择结果写入 localStorage 与工作区 Cookie 后再进入管理端。该选择仅设置当前工作区；最高管理员向组织分配公海时在公海管理窗口另行选择目标组织，不需进入或加入该组织。登录、2FA、重置密码等服务端页面保持经典布局不变；仅选择页使用浅色全屏外壳（`header-app`/`footer-app`，`static/public/templates/index.html`），整屏只呈现空间选择。
2. **传统角色授权**：`permissions.json` 定义功能权限；用户角色提供全局功能权限，客户列表角色提供单个客户列表的 `get`/`manage` 权限。内置 Super Admin 可绕过此层，但仍受归档工作区的常规写入限制。`workspaces:personal` 是个人空间入口权限：无此权限的用户（Super Admin 豁免）在个人工作区（`organization_id=0`、缺失工作区头或绑定个人空间的 Key）的写入/明细/导出请求一律 403，个人数据保留但常规 UI 隐藏；唯一例外是迁移 UI 依赖的四个客户列表 GET 端点（`/api/customer-lists`、`/api/templates`、`/api/campaigns`、`/api/media`，个人空间只含本人资源）与个人资源迁移端点（`MigratePersonal*` 经 `workspaceAccessForOrganizationWithPersonal(..., false)` 豁免），仅用于把留存数据搬入组织。
3. **工作区解析**：`cmd/organizations.go` 从 `X-Listmonk-Organization-ID`（浏览器可使用查询参数/受控 Cookie 回退）解析工作区，重新验证组织仍活动且用户仍是成员，并构建不可跨请求共享的 `WorkspaceAccess`。
4. **资源边界**：每行带有 `organization_id`、`owner_user_id`、原始所有者、可见性和转移状态。`internal/core/workspace.go` 分别判断 `read`、`use`、`copy`、`manage` 和敏感数据访问，不能以“可读”推导出“可发送、导出或修改”。
5. **事务重验**：写入在事务内按稳定顺序锁定组织与资源，重验组织状态、成员资格、所有权和待转移状态，消除“检查后状态变化”的越权窗口。

可见性为 `private`、`organization`、`global`。普通客户列表可在组织工作区内以 `organization` 共享列表元数据（包括名称和统计），个人工作区只允许 `private`；客户记录始终是所有者私有，普通列表不能全局共享，媒体不能全局公开。组织成员可以读取组织共享列表，组织经理可审查同组织成员资源及待转移资源，但只能写自己的资源，不能使用他人的私有发送资源。共享列表的可读性不赋予客户明细、导入、批量修改或活动发送权限：这些操作仍按列表权限、当前工作区和客户/列表所有者重新校验，一级公海走独立的跨工作区投放/导入授权。客户 Excel、单客户资料和审计日志均为直接 HTTP 导出，仍执行工作区、所有权和脱敏边界，不建立持久化导出任务。归档组织禁止普通写入及导出；仅平台管理员可执行受限的清理/转移流程。前端的 `$can*` 仅隐藏不允许的操作，Go 服务是唯一权威。

管理端路由自 2026-09-27 起用 `meta.permission` 显式声明页面所需权限（`frontend/src/router/index.js`：`/settings*` 需要 `settings:get`/`settings:maintain`、`/settings/audit` 需要 `audit:get`、`/users*` 需要 `users:get`/`roles:get`），`frontend/src/main.js` 的全局守卫在 `profile` 就绪后统一判定（`profileReady` 承诺消除“首次导航早于 profile 请求”的竞态，管理员管理页沿用同一机制），未授权直达会进入 `/admin/403` 说明页而不是渲染只能产生 403 的空壳；该守卫与 `$can*` 一样只属于体验层，服务端依旧逐请求校验（见本条与 `docs/harness/UI_UX_AUDIT.md`）。

组织目录由 `frontend/src/api/index.js` 的 `refreshOrganizationDirectory` 统一刷新：Vuex 的 `organizations` 是可进入的活跃组织（最高管理员取全部活跃组织，普通用户取自己的成员组织），`organizationMemberships` 仅是实际加入的组织。顶部工作区切换读取前者，公海投放授权管理另取最小组织目录，已加入组织/迁移目标及组织经理判断读取后者；页面不能用成员接口结果覆盖可进入组织。并发刷新共用一个请求承诺，两份列表成功后原子提交；失败保留上一份完整快照并显示重试入口，成功空列表正常替换旧值。完整目录不保存到浏览器，只持久化选中的组织 ID；后端持续校验权限。启动时先挂载加载/重试外壳，等待 profile、目录和工作区都校验后才挂载业务视图，避免新建表单从半初始化状态选错默认值。工作区请求仅在明确的 403/404 下回退，网络或 5xx 错误保留选择并允许重试；登录失效仍回到登录页。

平台可观测性出口与业务聚合数据的边界：`GET /api/logs` 与 `GET /api/events`（SSE 实时错误流）都是进程日志的出口，统一由 `settings:get` 控制，与 `/api/settings` 共用同一平台权限；管理端也只为持有该权限的账号建立 `EventSource`，无权限账号不会打开连接（否则浏览器会对 403 无限重试）。这两个接口不属于工作区数据面。相对地，仪表板的 `GET /api/dashboard/counts` 与 `GET /api/dashboard/charts` 不设角色权限门：任何登录用户在其当前工作区都可读取，但结果由工作区、所有权和可见性谓词收敛（只有平台管理员读取全局物化视图）。统计响应明确分为 `private_customers`（兼容别名 `customers`）、`pool_customers` 与 `pool_lists`；公海客户按一级公海成员行统计，公海列表按启用的一级公海列表统计，组织空间只计本组织可见列表和分配，个人空间两项公海统计均为零。图表没有数据只表示该工作区内没有可统计的浏览/点击行（或数据落在 30 天窗口之外），不是权限拒绝。

仪表板公海列表卡片提供 `pool_lists.bound`/`unbound`/`allocations`/`organizations` 四项明细。总数保持启用的一级公海列表口径；有启用分配列表且所属组织启用才算绑定，已绑定与未绑定之和等于总数。分配数仅计绑定当前可见一级公海的启用分配，组织数去重；普通组织工作区仅计本组织的绑定，不能推断同一公海在其它组织的使用情况，普通个人工作区全为零。授权但未建立有效分配的公海计未绑定。实现：`internal/core/dashboard.go` 的 `getWorkspacePoolListDashboardCounts`；契约与归档/跨组织边界：`internal/core/dashboard_counts_db_test.go`，UI：`frontend/src/views/Dashboard.vue`。

仪表盘活动分析直接复用受同一工作区边界约束的 `GET /api/campaigns`（最近100条），不新增全局统计接口。浏览/点击时序保留原30天窗口；活动排行取其中前五，投递、退信、退订点击和确认退订分析仅取最新五条，汇总与明细保持同一范围。ECharts 仅作为只读可视化层，活动链接沿用原详情路由，失败请求保留旧数据并在页面内提供重试。

### 角色动作细分权限（v6.38.0）

“管理组织”的下拉候选只来自 `/api/organizations/me` 返回的本人活动成员组织；普通用户还须是该组织经理，平台组织操作员也不能把未加入的组织放入此下拉框。首次进入优先选中当前活动工作区（须在候选范围内），否则选第一个可管理的成员组织，无候选则不显示下拉框。页面刷新保留仍有效的手动选择。平台管理页签的全平台组织列表及行内“管理”入口继续使用独立的平台授权；通过行内入口选中的非成员组织单独标明，不进入成员下拉候选，也不改变当前活动工作区。来源：`frontend/src/views/organizations/ManageOrganizations.vue`、`frontend/cypress/e2e/workspace-directory.cy.js`。

用户角色中的权限是全局功能门，不替代工作区、资源所有者、组织成员或 API Key scope 校验。业务动作按以下独立权限管理：`customers:delete`、`customers:blocklist`、`customers:membership_manage`、`customers:export`、`customers:sensitive_read`；`pools:get`、`pools:manage`、`pools:export`（2026-09-17 起，v6.45.0 回填最高管理员，见“一级公海与组织公海分配”一节）；`campaigns:send`、`campaigns:test`、`campaigns:schedule`、`campaigns:control`、`campaigns:recipients`；`bounces:delete`、`bounces:blocklist`；`users:tokens`；以及 `organizations:platform_manage`。`tx:send` 仍使用原权限 ID，但在角色界面归入事务消息组。

私域客户高级 SQL 查询已下线：`GET /api/customers` 和导出仅接受参数化的普通 `search`（匹配客户编码、姓名、邮箱）、列表和订阅状态过滤；传旧 `query` 参数返回 400。原 `/api/customers/query/*` 路由撤销，普通“选择全部结果”操作改走 `/api/customers/bulk/*`，仍执行工作区、资源管理和对应的删除、拉黑或列表成员权限校验。`customers:sql_query` 不再出现在权限清单或授权判断中；角色编辑会过滤历史保存的失效权限。服务端入口在 `cmd/customers.go`，导出实现位于 `internal/core/workspace_customer_export.go`。

`v6.36.0` 和 `v6.38.0` 通过幂等迁移为既有非 Super Admin 角色补齐细分权限，避免升级后改变原有业务能力。之后管理员可以从角色中去掉某个独立动作；创建新角色时这些高风险动作默认不勾选。平台管理员、用户/角色/设置/组织管理权限保持现有的宽平台控制，不为管理员场景继续拆分；业务细分权限不能跨越资源边界，也不能把“有某个动作”解释为获得其它动作。

组织平台管理权限只覆盖组织申请、组织生命周期、成员/邀请、组织回信邮箱、回复转发和受限资源转移；平台操作员通过明确的管理接口选择组织，不会因此获得该组织客户、活动、模板或媒体的普通工作区数据访问。平台管理员可通过 `POST /api/organizations` 在一个事务中直接创建组织并指定首位组织管理员/初始成员，也可通过 `POST /api/organizations/:id/members/bulk` 按用户名或邮箱批量加入已注册账号；批量校验失败时不写入，且组织始终至少保留一名 manager。客户导出仍执行工作区、成员、所有权、邮箱脱敏和一级公海明文限制，不因直接下载而放宽边界。个人 SMTP、个人工作区回信邮箱、API Key 自助设置、公海导入和其它自助流程仍按各自的系统边界处理；组织工作区回信邮箱从“管理组织”页面配置。

客户回信邮箱是工作区资源，选用与配置分别要求 `mailboxes:use`、`mailboxes:manage`。个人空间只列出本人邮箱，组织空间可列出全部邮箱；使用者只取得安全选择字段，配置者仍受所有权限制。`manageable` 要求所有者与配置权限，`deletable` 要求配置权限且为所有者或当前组织经理。编辑、测试与启停非本人邮箱返回 404；组织经理可清理遗留邮箱，仍在统一回信设置或活动转发规则中使用的邮箱返回 409。组织统一回信选择保留组织管理边界，个人邮箱不能由他人选用。配置权限不授予发送，使用权限不暴露连接凭据。v6.71.0 起每个邮箱还可启用 `bounce_enabled`：IMAP 扫描在 `cmd/reply_ai.go` 分流 DSN，由 `internal/core/reply_bounce.go` 在事务内按全局 `bounce.enabled` / `bounce.actions.hard` 处理，硬退信拉黑私域或写公海来源组织剔除，软退信只记录；现有 POP 退信邮箱链路不参与。台账为 `reply_bounce_events`，只读检测和最近处理记录均要求 `mailboxes:manage` 与所有者/组织经理边界。来源：`cmd/{reply_mailboxes,reply_ai}.go`、`internal/core/{reply_bounce,reply_ai_delivery}.go`、`internal/bounce/mailbox/dsn.go`、`internal/migrations/v6.71.0.go`。

### 媒体逻辑文件夹（v6.37.0）

活动富文本编辑器的本地图片（图片对话框上传、粘贴、拖入及图片编辑产生的 Blob）通过现有 `POST /api/media` 上传到当前工作区根目录，复用媒体维护权限及默认可见性。`RichtextEditor.vue` 在上传成功后返回带媒体 ID 的保护 URL，并经 `Editor.vue` 的 `media-selected` 事件关联活动媒体；预览、保存、测试发送、启动/排期及格式转换先调用 `prepareContent` 等待上传完成并同步正文，失败时保留图片、阻止后续动作。

`frontend/src/utils/clipboardImages.js` 补齐 TinyMCE 5 的混合图文粘贴：从 HTML 内嵌图片、剪贴板文件或 Word/WPS RTF 的 PNG/JPEG pict 数据匹配图片位置，通过临时标记跨过 Word 图片标签过滤后恢复图片，再进入现有上传器。多个未知本地图片仅在数量匹配时按顺序映射，避免错误套用单张剪贴板预览；无 HTML 位置的文字加文件在文字后插图。网页图片由浏览器无凭据、无 Referrer、受 CORS 约束下载（每图 15 秒、32 MiB），不增加服务端 URL 代理；同源媒体复制使用原鉴权文件 API 读取后入库并关联。保存等待粘贴解析及上传，无法读取的图片保留失败标记并阻止保存，删除或重新上传后可继续；卸载编辑器中止下载。纯文本粘贴继续沿用原生逻辑。

`EmlImport.vue` 提供非可视化正文的“导入邮件”入口，接受 `.eml` 和 `.msg`。`msgParser.worker.js` 使用 MsgReader 在独立 Worker 内解析 Outlook MSG，`msgParser.js` 将 Unicode/ANSI 正文、二进制 HTML、Internet/消息代码页与 CID 图片附件规范化为公共邮件结构；支持 UTF-8、GB18030 等编码，HTML 优先、纯文本回退，不展开附加邮件，最多 200 个附件并限制累计附件 32 MiB。仅有压缩 RTF 或加密内容且无 HTML/纯文本正文的 MSG 会提示无可导入正文，不以原始 RTF 代替正文。Vite 的 Buffer/StringDecoder 浏览器别名用于 MsgReader 的字符解码，MSG 解析代码只在选用 MSG 时加载。两种格式共用原文件大小与 30 秒 Worker 超时，以及后续净化、上传和草稿保护流程。`emlParser.worker.js` 使用 Postal MIME 在浏览器 Worker 内解析原始字节，处理 multipart/alternative、related、Base64、quoted-printable 和字符集。限制原文件 32 MiB、嵌套 20 层、200 个 MIME part、累计头部 256 KiB 和 30 秒解析时间；附加的 message/rfc822 不合并为正文。`importEml.js` 在上传前验证全部内嵌图片引用，按 CID 或唯一附件文件名匹配，重复引用共用一份上传，data URL 同样入库；普通附件不上传，远程 HTTP(S) 图片保留链接。DOMPurify 去除脚本、事件、表单、嵌入对象和样式表，行内 CSS 仅保留排版白名单，图片地址替换后再次净化。不新增后端接口，图片复用 `POST /api/media` 的工作区与权限检查。仅全部图片上传成功才替换正文并关联媒体；过程中禁用编辑、保存和预览，失败保留原正文，已经上传的素材留在媒体库。导入不改变主题、收件人或活动状态，不自动保存。回归入口：`frontend/cypress/e2e/campaign-eml-import.cy.js`。

自 v6.58.0 起，实际邮件投递通过 `internal/manager/linked_media.go::LinkMediaAttachments` 将关联图片的 `src`、背景图及文件 `href` 转换为 `app.root_url` 下的收件人链接，不发送媒体库文件的 CID 或附件 MIME。正文图片保留原位置自动远程加载，未引用的图片以正文图片补充；未在正文引用的普通文件按媒体 ID 排序，集中显示在一个附件区；第一份文件用浅纸色封面呈现，显示类型、完整文件名和蓝色下载按钮，其余文件用紧凑行，不重复说明。PDF、Word、表格、演示文稿、压缩包和文本文件沿用原类型识别，未知类型显示通用文件标识。Word/Excel/PowerPoint 的查看入口把收件人能力链接 URL 编码后交给微软 Office Web Viewer；PDF 直接查看，其他类型只下载。下载入口仍走同一个 `/email-media/` 文件路由，`download=1` 强制按原文件名下载，媒体库受保护 URL 不外泄。微软预览需要其服务器能访问 `app.root_url`，会向微软提供该收件人链接及文件。整个资料区使用邮件兼容的表格与行内样式，不依赖远程图标；纯文本和已有替代正文仍补充文件 URL。正文已引用的文件链接只替换目标 URL，不再重复追加卡片。新发、测试、暂停恢复、延迟续发与事务模板媒体共用此处理；系统客户数据导出与事务 API 的临时原始附件仍遵守原消息契约。外部图片 URL 保留，历史本机 `/uploads/` 与 ID/文件名保护 URL 在已授权的媒体集合内匹配，带 ID 的引用不回退到同名克隆。

自 2026-11-30 起，附件区链接也纳入活动点击统计。附件区只在发送时拼接，晚于 `NewCampaignMessage` 的逐收件人自动追踪，因此发送 worker 通过 `Manager.linkCampaignBody` 拼接后再对正文执行一次可幂等的追踪改写：封面、文件名、查看与下载链接都变成 `/link/` 追踪地址，点击计入活动链接报表，启用个体追踪（`privacy.individual_tracking`）时同时计入独立点击人统计；图片附件仍是远程 `<img src>`，不计点击；纯文本活动不做链接改写。该改写遵循活动 `auto_track_links` 与全局 `privacy.disable_tracking`；试发没有投递管道，保留直接的 `/email-media/` 链接，避免未进入活动收件人快照的地址点击被拒绝并污染统计；预览中的附件区继续使用站点相对的素材库链接，不签发追踪地址。

自 2026-11-30 起，活动链接报表按网站链接、附件链接、退订链接三类分组（`links.category`，v6.76.0）。分类在追踪链接首次注册时确定：本站 `/email-media/` 目标（含 Office 查看器包装）为 `attachment`，与 `UnsubURL` 前缀及活动 UUID 完全一致的 `/subscription/<活动>/<收件人>` 目标为 `unsubscribe`（含 `?manage=true`，optin 等共享路由仍算 `link`），其余为 `link`；URL 全局去重冲突时保留已有分类。迁移回填历史链接时可重复执行：退订回填还要求链接关联到 URL 中的那个活动（Office 查看器要求 `src` 编码后指向同一根地址），因此夜间重跑既不会改写已分类行，也不会把指向其它活动退订地址的普通链接改判。`GET /api/campaigns/:id/report/links` 与跨活动版本返回 `{categories:[...]}`：三类固定顺序返回（无点击时为零合计和空明细），类别合计覆盖时间范围内全部点击，明细按类别各取前 50（跨活动按每类排名，不会被其它类别挤掉）；退订组不暴露逐收件人 URL：单活动返回一条 `link_id=0`、`url` 为空的汇总行，跨活动为每个活动各返回一条。收件人明细新增 `link_category` 过滤，按点击过的链接分类下钻；原有 `link_id` 过滤不变。

`Manager.CompileCampaignTemplate` 在已解析的正文模板末尾加入本次编译专用的纯文本标记，不改变模板转义上下文，不写回模板。渲染后移除标题、属性等位置的标记，只在有效的正文位置留下一个内部插入点。独立 HTML 使用可辨认的正文栏（唯一可见的 `main` 或可视化编辑器的内容单元格），优先在显式页脚或末尾退订块之前插入；没有独立正文栏时用 HTML 正文作为边界。`CampaignMessage` 的预览与发送共享位置和样式：隐藏区域与表格结构中不能容纳正文块的位置不作为插槽，定位成功后只插入一份并清除内部标记。试发在加载已选模板及媒体后只编译一次，所有收件人共用同一份只读活动；请求未指定模板时，沿用所存模板及其附件。自动补入的图片在内容栏内按比例缩小，正文已有图片的样式不改。附件区用行内样式隔离包裹模板的通用表格边框、间距和对齐规则，不影响正文原有的表格。已有正文引用、纯文本、归档、匿名媒体能力链接和工作区授权不改。

已开始且部分投递的历史活动暂停后恢复时，调度器重新加载活动与已关联素材，剩余收件人走上述链接转换，包含旧 `/uploads/`、保护 URL 与 CID 图片引用；无需重新创建活动、修改正文或重置进度。已发送的收件人不重复投递，原始 `started_at` 与已发送记录保留，旧队列中的未发送收件人可继续领取。真实数据库与 SMTP MIME 的完整恢复回归见 `cmd/email_media_resume_test.go::TestStartedCampaignResumesWithRemoteMedia`。

自 2026-11-26 起，附件资料区文案内置 en、zh-CN、zh-TW、es、fr、de、pt、it、ru、ja、ko 十一种语言（`internal/manager/attachment_lang.go`）。语言由活动 `campaigns.attachment_lang`（v6.75.0，默认 `en`，API/UI 只接受规范化后的代码）统一决定，对活动内所有收件人一致，不读取客户属性；常规发送、试发、暂停恢复和预览按活动语言渲染；事务模板走同一媒体渲染流程，没有活动语言时使用英文。不支持的语言在预览和保存、试发中均拒绝，编辑时未传语言则保留已选值。邮件正文无法按收件设备语言自动切换（邮件客户端不执行 JS、不向发件方传递语言），所以语言只能在发送前由运营手动选择。

活动控制 API 的数据库状态变更和 `StopCampaign` 信号通过 `Manager.WithCampaignStatusChange` 与本进程后台完成/自动暂停/延迟互斥；锁不覆盖 SMTP 投递或通知发送。显式暂停/取消优先于旧管道尚未清理的 SMTP/错误停止原因；旧管道在最终读取活动后重验停止状态，快速暂停再继续时先清理旧队列，再由调度器重新加载活动，不误标为完成。后台完成和错误暂停仅通过 `store.UpdateRunningCampaignStatus` 改动仍为 running、归属有效的记录；额度延迟也要求 running，活动状态、次日时间及普通/公海 pending 收件人变更在同一事务内完成，拒绝过期工作覆盖手动状态。暂停不强行中断已进入 SMTP 网络投递的消息，投递成功仍记为 sent；未投递 queued 恢复 pending，继续只领取 pending/deferred，且重新验证当前 SMTP、回信路由和受众，保留历史额度与进度。回归：`cmd/campaign_pause_test.go`、`cmd/email_media_resume_test.go`、`internal/manager/pause_test.go`。

自 v6.74.0 起，活动生命周期邮件通知的收件人为全局 `app.notify_emails` 加活动 owner（仅启用账号且有邮箱）；系统名单与 owner 分别单独发送，双方互不可见。自然完成、错误阈值自动暂停和个人 SMTP 不可用通知由 `internal/manager/pipe.go::cleanup` 发出；手动暂停/取消由 `cmd/campaigns.go::UpdateCampaignStatus` 在状态提交成功后异步发送（原因包含操作人，未注入 notifier 的测试不发送）；每日额度延期由 `pipe.notifyDeferred` 发送并携带部署时区的恢复时间。`withErrors` 分支优先于延期分支，同一轮只发暂停通知。独立的发送错误窗口告警由非 passive 实例的 `cmd/send_error_alerts.go` 周期执行：按 `campaign_send_errors.created_at` 统计运行中活动的窗口失败数，达到 `app.send_error_alert_threshold` 后向 owner 和系统名单发 `send-error-alert` 模板邮件，通过 `campaign_send_error_alerts` 的 `ON CONFLICT` 抢占冷却（`app.send_error_alert_window` / `app.send_error_alert_cooldown`），只告警不暂停，零成功发送时精确释放本次 claim 以便重试。`internal/notifs` 对未初始化/nil 模板返回错误，`NotifySystemAnd` 渲染一次并按收件人隔离发送；原因文案走 i18n，模板标签沿用部署语言并回退 en。迁移 v6.74.0 新增告警表与默认设置，重复升级不覆盖已有值。回归：`cmd/send_error_alerts_test.go`、`internal/manager/notification_test.go`、`internal/notifs/notifs_test.go`、`frontend/cypress/e2e/settings.cy.js`。

`cmd/email_media.go` 在现有活动/模板/工作区使用授权后生成独立随机 UUID 能力链接；`email_media_links` 持久化媒体 ID、文件名、媒体 UUID 与归属快照，安装 schema 与 `internal/migrations/v6.58.0.go` 一致。`GET /email-media/:token/:filename` 无需登录且独立于公开归档开关，仅访问该精确文件，不开放媒体列表或其它文件。重启/暂停保留已寄出链接；删除、替换、待转移、归属变化或组织归档阻止读取，重新授权后发信可轮换失效链接。链接持有者可访问和转发该文件，文件夹可见性控制新发送授权，不追溯撤销已经寄出的文件能力。沿用媒体 MIME 嗅探、安全响应头和短缓存。部署需保证 `app.root_url` 是收件人可访问的 HTTPS 域名、反向代理转发 `/email-media/`、媒体文件持久保存；邮件客户端屏蔽远程图片时仍需用户允许加载。

`CampaignPreview.vue` 通过带工作区的登录请求获取渲染结果，只对当前活动/所选模板已关联或表单明确选择的媒体读取二进制，将图片转换为预览专用 data URL 后放入 `sandbox="allow-scripts"` 的 `srcdoc`。ID 与文件名同时匹配媒体元数据，旧文件名链接也解析为已关联的精确 ID；未关联图片与外域 URL 不触发父页面的鉴权读取。文件接口继续执行媒体角色、工作区和派生关联校验，隔离窗口不取得登录 Cookie，保存正文仍保留保护 URL，纯文本预览保留转义显示。活动列表、编辑器、归档与模板预览共用此路径。

活动预览同时展示附件投递效果：`cmd/campaigns.go::attachPreviewMedia` 解析附件元数据（仅 POST 预览的 `media` JSON 数组优先，含空数组且最多 200 个，用于反映编辑器内未保存的附件增删；缺省或 GET 时使用已保存的 `campaign_media`，并始终并入所选模板的 `template_media`）。候选 ID 按来源分级：已保存关联按活动读取范围；模板附件走发送侧同一 `CanUseTemplateMedia` 规则；未保存且未关联的 ID 额外要求 `media:get`，避免活动只读者探测媒体库；不可读或跨工作区媒体跳过并记日志。`renderCampaignPreview` 调用 `CampaignMessage.PreviewBodyWithAttachments`，与发送共享 `internal/manager/linked_media.go` 的拼接和封面渲染：附件文件按媒体 ID 排序，标题、数量及动作由活动 `attachment_lang` 决定（默认英文）。预览不读取二进制、不签发 `/email-media` 投递令牌，链接保持站点相对路径，使 `app.root_url` 与后台域名不同时仍能由上述 data URL 步骤内嵌；收件人侧“未关联媒体”校验只在发送路径执行。

媒体文件夹是工作区内的数据库逻辑容器，不改变 filesystem 或 S3 provider 中的对象名。这样历史邮件正文中的媒体 URL、缩略图和跨 provider 行为不受影响。`media.folder_id` 指向 `media_folders`；`NULL` 表示根目录，`parent_id` 只形成同一工作区的树。v6.51.0 增加独立 `visibility`：`private`（个人）只对当前工作区的创建者可见，`organization`（组织）对当前组织成员可见，`global`（全体）对所有登录用户跨工作区可见；平台管理员可在所选工作区审查个人目录。个人工作区不能选择组织权限。迁移将既有个人目录回填为 `private`、组织目录回填为 `organization`，重复执行保留显式权限。

`internal/core/media_folder_permissions.go` 与 `media_folders.go` 对每个目录递归检查全部祖先的可见性及组织活动状态，目录内媒体的库查询、明细、保护 URL 和发送关联使用目录权限；根目录媒体保留原资源策略，不能直接设为全局。媒体 API 返回目录对应的有效 `visibility`，但不改变媒体所有权。目录改名、权限编辑、移动和删除只允许创建者或所选工作区的平台管理员，并继续要求 `media:manage`；目录上传和嵌套创建可由本工作区的可读目录成员执行，全体共享不会赋予其它工作区写入权。发送关联在锁定媒体行后以 `FOR SHARE` 锁定祖先目录并重验权限，权限修改和移动使用 `FOR UPDATE`。模板/活动的历史派生保护 URL 仅对根目录媒体生效，目录内媒体不能借关联绕过目录权限。

`GET /api/media/folders` 返回当前工作区可见目录与全体共享目录及文件/可见子目录计数，另含 `manageable`（是否可维护目录）和 `writable`（是否可上传/新建子目录）；创建、改名、移动和删除目录沿用 `media:manage`，删除只允许空目录，移动会拒绝自身或子孙目录。`PUT /api/media/:id/folder` 将媒体移入目录或根目录，但仍执行媒体资源原所有者的 `manage` 边界，组织经理不能借文件夹权限修改他人媒体。上传与 `GET /api/media` 支持 `folder_id`，旧请求不带该参数时返回全部可读媒体（包含全体目录），媒体和目录写入仍严格限定源/目标工作区一致；归档工作区保留平台清理读取能力，但不开放普通写入。

目录写入在 `internal/core/media_folders.go` 与工作区事务中重验活动组织、成员资格、所有权和目录边界；归档工作区禁止普通目录/媒体写入。用户物理删除在同一事务中清理其个人目录，目录中的媒体通过外键回到根目录；组织目录保留，仅将已删除创建者引用置空。初始结构和 `v6.37.0` 幂等迁移同步创建目录表、媒体外键、根目录级大小写不敏感唯一约束和索引。管理端 `Media.vue` 提供面包屑、嵌套目录、新建/改名/空目录删除，以及媒体/目录和本地文件拖放上传。

#### 策略镜像的维护规则（强制）

工作区资源授权目前**同时**存在于三处：`cmd/workspace_permissions.go`（HTTP 边界的 `workspaceReadException`/`workspaceCopyException`/`canCopyWorkspaceResource`/`canCopyWorkspaceCampaign`）、`internal/core/workspace.go`（Core 的 `read`/`use`/`copy`/`manage` 判定）以及 `internal/core/workspace_queries.go` 的 SQL 谓词（`workspaceReadPredicate`、`campaignLegacyReadPredicate`、`campaignAnalyticsPredicate`）。活动列表与报表的可见集合在 SQL 内按 `CampaignReadScope` 完成，`cmd` 侧只把 legacy 角色/客户列表授权收敛为 scope，不再逐行过滤；其中 `cmd` 侧的活动复制策略刻意与 Core 的 `CanCopyCampaign` 互为镜像。三处重复是已知技术债，因此：

- 任何接触工作区资源的新接口必须先取 `WorkspaceAccess`，再按需叠加传统角色/客户列表权限；不得只做其中一处。
- 修改任一处的工作区规则时，必须同时检查另外两处的对应函数，并在 `cmd/campaign_copy_policy_test.go`（记录了三处当前已知差异）、`cmd/workspace_permissions_test.go` 或 `cmd/workspace_campaign_read_test.go` 中补边界测试。
- 不要在已有门之后追加“若上一层不通过则回退到传统角色”的兜底分支：这类分支在硬门存在时恒不可达（`cmd/campaigns.go` 的 `CloneCampaign` 曾因此留下一段死代码，2026-09-10 删除），而且复活它只会**放宽**权限。若确实需要更宽的行为，应修改唯一一处策略函数并补测试。

### 直接数据导出

所有业务下载统一返回 Excel `.xlsx`：私域/黑名单、公海单列表及汇总、单客户资料、审计日志和活动发送失败明细；公开订阅者自助资料通过邮件发送同格式附件。`cmd/excel_exports.go` 负责请求级语言、样式、流式工作表、Excel 行数续表和直接响应，`cmd/excel_customer_exports.go` 拆分客户资料及自定义属性。管理端传 `lang`；API 可用 `X-Listmonk-Language`，省略时使用应用语言，缺译回退英语，绝不修改全局 translator。标识符按文本、时间按 Excel 日期并标明 UTC，冻结表头、列宽、换行、隔行底色及筛选统一处理。生成完成后才提交 HTTP 头，临时文件随请求清理，不建立持久任务或导出 worker。客户导出仍由 `customers:export` 和现有工作区/所有权/脱敏边界约束；普通 API JSON、媒体及导入格式不受影响。用户/成员模板由已认证的 `GET /api/import-templates/:kind` 返回空表和填写说明，不读取资源数据、不授予导入权限。完整契约与字段见 [Excel 导出说明](docs/content/exports.md)。

### 业务审计日志（v6.32.0）

`audit_events` 是低频、可检索的业务操作日志，与 `campaign_recipients`、`campaign_views`、`link_clicks`、`bounces` 和回信队列表中的业务事实分工：打开/点击等高频事实继续写专用表，不复制到审计表；活动发送器只记录开始、结束、暂停、取消、延迟和启动失败等生命周期事件。`cmd/audit.go` 的认证 API 中间件按稳定动作名记录活动、客户/名单、导入、退信、模板、SMTP、回复邮箱/转发、事务邮件及导出等操作，并保存工作区、用户/API Key、结果、原因码、请求 ID、IP、User-Agent 和小型非敏感元数据。模板、活动、媒体、客户列表、用户和角色等低频写操作会额外保存截断后的 `object_details` 摘要，认证操作者保存可读的 `actor_details`；审计查询在保留 `actor_user_id` 的历史记录上关联 `users` 返回当前用户名/名称。登录成功在建立会话前绑定用户，失败登录只保存尝试的用户名；媒体移动记录保存文件名及源/目标目录摘要。这些快照和关联字段用于审计页面展示，不替代稳定 ID。密码、令牌、邮件正文、附件和完整收件人集合不得进入元数据。

`audit:get` 只允许查看当前工作区的审计记录；`organization_id = 0` 明确表示个人空间，组织历史保留原组织 ID，不能因组织删除而落入个人查询。`GET /api/audit-events` 支持动作、结果、对象和服务端分页筛选，单页最多 100 条；`GET /api/audit-events/:id` 同样执行工作区边界。`GET /api/audit-events/export` 复用相同的工作区和筛选边界，支持当前页勾选 ID 的选择导出，以及忽略分页限制的全量 Excel 导出；选择导出最多接受 1000 个 ID，导出动作本身也写入审计日志。后台活动发送器、退信 webhook、回信转发器和回信 AI 处理器使用 `system`/`webhook` 操作者类型补写自动动作，失败结果使用固定原因码而不记录底层错误正文。审计写入是业务提交后的独立 best-effort 写入，写入失败只进入运行日志，不改变原业务请求结果；后续需要强一致的核心事务可复用 `internal/audit.Writer.RecordTx`。

第二阶段将同一模型扩展到三组业务边界：公共订阅/退订/Opt-in 与客户自助导出/擦除使用 `customer` 操作者并在可解析时绑定客户 UUID 和所属工作区；公海联系人、媒体、自定义字段记录安全对象 ID 和批量结果摘要；用户、角色、组织、API Key、2FA、登录/登出、密码重置和 OIDC 记录成功、失败或拒绝结果。业务函数通过 Echo context 提供对象、组织、动作、原因码和白名单元数据，避免把请求体、邮箱、凭据或 token 原文交给通用中间件；公共未认证路由也挂载审计中间件，但只有明确登记的低频写操作才产生事件。

公海转私域保留手动流程，不提供独立导出或自动匹配统计。移除时由操作者填写“转入私有”，公海页面展示实际记录；恢复分配后不展示旧原因。

### 订阅者客户编码与邮箱打码（v6.21.0+）

- 普通客户批量导入仅支持邮箱、姓名、客户编码映射；CSV（包括 ZIP 内 CSV）固定逗号分隔，XLSX 保持支持。导入 API 不再接受属性映射，也不再读取 `delim` 参数。覆盖用户信息仅更新姓名与客户编码，保留已有属性。选择一级公海列表时，同一入口切换到公海专用导入分支，不走普通客户写入流程。

- `customers.customer_code`（v6.21.0 迁移新增）：客户编码，不唯一。管理端新增/编辑（`cmd/customers.go`）校验必填；批量订阅导入（`internal/subimporter`）要求映射客户编码列，但内容允许为空，新客户保存空串，重导入空值保留已有编码。公开订阅入口可选。列允许空串并带普通索引。
- `customer_lists.mask_emails`（v6.21.0 迁移新增）：客户列表级“打码邮箱”开关。无敏感数据访问权的查看者，在当前查看客户列表开启打码时看到打码邮箱；客户列表未开启或无上下文时维持原置空行为。打码覆盖客户列表/详情、API 响应及范围 Excel 导出，搜索仍按完整邮箱匹配。Excel 导出输出 `customer_code` 列。

### 一级公海与组织公海分配（已实施）

- 一级公海是独立的客户池类型，不等同于允许匿名订阅的 `public` 列表。公海联系人保存导入的客户编码（允许重复）、公司名称和真实邮箱；编码不承担唯一键职责。
- 一级公海列表本身固定为平台级 `global` 资源，组织投放权限单独保存在授权表；组织公海分配的业务归属由 `organization_id`/`organization_name` 表示，创建人字段仅用于审计和所有权校验。
- 公海导入统一使用 `POST /api/import/customers`：`customer_list_ids` 必须只包含一个一级 `pool` 列表，首个 CSV/XLSX 工作表必须能映射 `customer_code`、`name`、`email`、`allocation_department` 四列；兼容模板中的 `客户编号`/`客户编码`、`姓名`、`邮箱`、`分配部门`，其他列（例如注册名称、品牌、客户等级、`分表1`）只作为模板信息忽略。`email` 单元格支持多个地址，解析器从分号、逗号、换行、斜线、竖线分隔或附带备注的文本中提取地址，每个地址生成一条联系人记录并复用该源行的其他字段；重复地址仍由统一去重逻辑处理，无法解析的片段按原行号报告；统计与 100000 上限按展开后记录数计算。模板同时含“部门”和“分配部门”时，自动映射优先“分配部门”。`分配部门` 必须匹配一个启用中的 `organizations.name`；不存在或已归档的部门按行拒绝，不创建组织、不写入公海。若该组织已绑定该一级公海的公海分配，导入会自动写入该公海分配；若公海分配后创建，创建事务会回填已有的同部门联系人。
- 管理端 `/admin/customers/import` 用私域/公海两个页签明确区分导入路径；公海页签只对具备 `pools:master_manage` 的用户显示并只允许选择一个一级公海列表，选中后在同页复用 `PoolManager.vue` 为组织查看或创建绑定的公海分配。绑定界面为左侧可搜索组织及已绑定/未绑定状态、右侧当前组织的分配详情或创建表单；自动选择当前组织（个人工作区选择首个组织），分配名称按组织预填，切换组织保留各自名称草稿，创建后刷新左右状态。绑定加载失败时只提供重试，不展示创建表单。普通分配管理者只显示当前工作区组织，投放授权管理者可选择跨组织目标（创建还需分配管理权限），选择不会切换工作区。两种页签都可直接打开客户列表创建弹窗；保存后回到导入表单并自动选中新列表。带 `customer_list_id` 的导入深链在列表加载后自动切到对应页签，服务端权限和导入接口规则保持权威。
- 公海统一导入支持 `subscribe` 与 `blocklist` 两种模式，均使用四个必填列和可选回信邮箱列的模板及启用组织校验；黑名单按所选一级公海中的邮箱匹配（忽略大小写），匹配联系人及新联系人保存 `pool_contacts.status='blocklisted'`。v6.54.0 扩展状态约束且保留旧数据。联系人状态影响其所有组织分配和共享同一联系人记录的其他池，其他池独立记录不受影响。普通导入保留黑名单，并将所选池同邮箱的新身份记录标黑；组织移除/恢复不解除该状态。既有收件人解析、快照与投递领取均要求联系人 active，自动排除黑名单。导入结果与审计保存模式及去重后的黑名单联系人数量；页面显示黑名单状态。
- 一级公海文件导入、联系人创建/删除与清除邮箱由 `pools:master_manage` 控制，包括统一导入与普通列表导入一级公海。组织分配成员导入、分配、移除和恢复由 `pools:manage` 控制，不能更改主数据或投放授权。公海管理窗口只负责目标组织、投放授权和分配创建/绑定；主数据在独立客户页面维护。
- 公海分配仅保存一级公海联系人到组织的分配关系（不再保存回件邮箱），不复制联系人主数据。组织在公海分配手动移除联系人时，一级公海保留该联系人并显示该组织的逻辑剔除标记；该组织后续选择一级公海投放时也必须过滤该标记，其他组织不受影响。
- 公海和公海分配的客户计数及查看入口使用 `pool_members`/`org_pool_allocation_members` 专用查询；管理端不会把 `pool_contacts` 伪装成普通 `customers`，也不会让普通客户批量操作或导出路径接触公海数据。一级列表对组织用户只返回本组织已分配的安全 DTO，最高管理员可查看一级/二级完整记录；组织公海分配显示本组织的逻辑移除状态和原因，一级公海总表汇总各组织的移除记录，并向最高管理员展示对应组织、原因和可恢复的分配 ID。
- 公海联系人复用 `frontend/src/views/Customers.vue`，旧的 `PoolContacts.vue` 已删除。`/admin/pool` 展示所有可见一级公海的联系人并显示所属列表；`/admin/pool-lists/:id/contacts` 展示单个公海或组织公海分配的联系人。两种视图复用客户表格布局、服务端分页与排序、搜索、状态筛选和独立 Excel 导出；汇总页支持按来源公海执行已授权的跨公海批量操作，单列表按权限提供管理操作。数据仍保存在独立的 `pool_contacts` 中，普通客户批量操作与导出不接触公海数据。“归档无效联系人”只清除邮箱并标记 archived；一级公海联系人的永久删除要求 `pools:master_manage`，经 `DELETE /api/pools/:id/contacts/:contact_id` 执行，分配列表 ID 被拒绝。
- 公海客户编辑沿用上述表格和 `PoolContactForm.vue`。具备 `pools:master_manage` 或 `pools:contacts_edit` 的用户可通过 `PUT /api/customer-lists/:id/pool-contacts/:contact_id` 或等价的 `/api/pools/:id/contacts/:contact_id` 修改全部共享主数据；仅具备 `pools:contacts_name_edit` 的用户只能修改名称，服务端忽略其他字段。服务端把分配列表 ID 解析为一级公海，在同一事务重验成员关系、组织分配范围、邮箱/回信地址及启用组织部门，并对新部门补建已有分配成员。非平台响应继续返回脱敏 DTO，编辑回传的脱敏邮箱视为未修改，分配历史不因编辑被删除。
- 当前管理端导航以“客户”为一级折叠菜单，二级顺序为“公海客户”、“公海客户列表”、“私域客户”、“私域客户列表”、“导入”、“退信”，表单保留在其后。`/admin/pool-lists` 仅展示一级 `pool` 与 `org_pool_allocation`，一级公海创建及公海分配管理入口均在此页；`/admin/customer-lists` 仅展示普通 `private`/`public` 列表，创建表单不提供 `pool` 类型。前端用 `GET /api/customer-lists?type_group=pool|private` 分组；`cmd/customer_list_filters.go` 统一解析分组，`queryReadableWorkspaceLists` 对跨工作区追加的已授权公海应用同一组搜索、类型、状态、订阅方式及标签条件，并在权限过滤后统一排序、分页，保证总数与列表一致。查询式批量删除复用该可见结果，再与可管理 ID 取交集；前端同时传递 `type_group` 与 `status`，防止跨页面或跨归档状态删除。不带参数的既有 API 行为不变。公海汇总页 `/admin/pool` 与公海单列表页 `/admin/pool-lists/:id/contacts` 都高亮“公海客户”；私域客户和私域列表使用各自路由。旧 `/admin/pool/:id` 重定向至汇总页，旧 `/admin/customers/pool-lists/:id` 重定向至公海单列表页。
- 列表类型是资源边界：`private` 与 `public` 可互相转换；一级 `pool` 和 `org_pool_allocation` 必须保留创建时的类型。`internal/core/workspace_resource_writes.go` 在持有列表行锁的更新事务内核验旧类型和请求类型，禁止通用 `PUT /api/customer-lists/:id` 将普通列表转成公海或公海分配，也禁止反向转换；公海分配只能走专用拆分事务。
- 一级公海和组织公海分配的客户视图使用下拉筛选「正常客户」与「已移除客户」，分别按 `status=active` 和 `status=removed` 请求；一级公海的已移除客户按联系人 ID 汇总所有组织未恢复的移除/剔除记录，未分配客户仍属正常，组织用户的一级公海视图只在本组织范围内分类。移除成员不会混入正常客户列表，已移除客户保留恢复分配入口；不带 `status` 的旧 API 请求仍返回全部联系人。
- 历史二级成员导入 API 仍保留兼容路由，但不再是管理端主入口，且其写操作与联系人维护都由服务端限制为最高管理员；统一客户导入接口是新增公海数据的唯一产品入口。组织统一回件邮箱由组织经理在组织工作区设置，或由具备 `organizations:platform_manage` 的平台组织操作员在管理组织页面选定目标组织后设置（`PUT /api/organizations/:id/reply-mailbox`）。
- 每个“一级公海 × 组织”至多绑定一个分配。`CreateOrgPoolAllocation` 要求本组织 `pools:manage` 或跨组织 `pools:allocation_platform_manage`；普通成员可在当前组织已有投放授权下创建分配，组织身份不自动授予动作权限。跨组织管理者可预建未授权分配，任何路径都不在创建事务中新增或恢复投放授权。Core 锁定目标组织后重验活动状态、成员与授权。创建分配不携带回信邮箱。
- 公海权限自 v6.56.0 分为查看 `pools:get`、组织分配 `pools:manage`、主数据维护 `pools:master_manage`、联系人全部编辑 `pools:contacts_edit`、联系人名称编辑 `pools:contacts_name_edit`、投放授权 `pools:delivery_manage` 和导出 `pools:export`，互不隐含。普通查看/导出/联系人编辑限本组织分配；主数据权限只扩大平台一级池范围，委派者仍使用脱敏 DTO。授权管理不授予客户数据或组织成员身份。最高管理员保留功能豁免，迁移不向普通角色授予主数据或投放授权。
- 分配与主数据维护独立：恢复、分配、移除和分配成员导入要求 `pools:manage`，普通调用者只操作本组织分配；联系人新增、清邮、删除与统一导入要求 `pools:master_manage`。组织经理也需明确授权。统一回信邮箱配置要求 `mailboxes:manage` 与组织经理/平台组织管理范围，分配级配置端点已删除。历史脚本断言须按功能授权解释，不能由 manager 身份推导写权限。
- 公海客户导航固定进入 `/admin/pool` 汇总页；`GET /api/pools/contacts` 与导出接口在服务端按一级公海成员关系跨列表搜索、状态、来源 `pool_id` 和精确分配部门过滤，再统一排序和分页，每行返回来源 `pool_id`/`pool_name`。`GET /api/pools/contacts/filters` 按同一组织边界返回可选公海/部门组合，不依赖当前页数据。同一联系人属于两个公海时显示两行，不合并来源；平台管理员可看全部公海，组织用户只看本组织分配内的成员且邮箱继续脱敏。点击“所属公海列表”进入 `/admin/pool-lists/:id/contacts` 单列表管理页，并保持“公海客户”导航高亮；公海客户列表计数和导入结果也指向该路由。旧 `/admin/pool/:id` 入口重定向汇总页，旧 `/admin/customers/pool-lists/:id` 和指向公海列表的通用客户列表路由重定向至单列表管理页。
- 投放授权管理者使用独立组织目录选择跨组织目标，查看分配并授予/撤销投放授权；普通分配管理者固定当前组织。创建请求不切换工作区、不新增成员关系。分配不能经通用列表表单创建，也不存在二级合并一级流程。弹窗不配置邮箱；组织经理或平台组织操作员配置邮箱时另需 `mailboxes:manage`。
- 活动只允许选择一级公海作为受众，服务端按活动范围解析组织公海分配。创建、保存与测试发送均通过 `splitCampaignAudienceIDs` 区分公海和私域列表：公海走投放授权/组织分配，不能按普通列表要求属于当前工作区或拥有主数据维护权限；私域仍执行工作区与列表权限校验。测试发送取已保存的不可变 `pool_scope`，请求不能扩大或缩小范围；全组织活动仍拒绝私域及显式分配列表。测试收件人仍由 `GetManagedWorkspaceCustomersByEmails` 限制为当前工作区可管理的客户，不启动公海批量投递。v6.55.0 新增 `pool_contacts.reply_to` 与 `campaigns.pool_reply_priority`：默认 `contact_first`（客户回信邮箱 → 组织统一回信邮箱），可选 `organization_first`（组织 → 客户），逐客户先按优先级在客户地址与组织地址之间选定一个来源，选中来源的地址整串使用（客户列表可含多个收信人）；组织地址必须 active，AI 模式还需通过收件连接验证，普通地址无需收件凭据。公海受众不使用活动级或个人回信邮箱。回信地址是内部路由地址，在公海、分配和 Excel 中展示；客户收件地址继续脱敏。
- 公海受众在预览/发送被阻断时，错误信息必须可自查：`ValidatePoolCampaignAudience`（`internal/core/pools.go`）先按当前配置刷新路由，再逐条列出未解析受众的完整解析链 `pool list "<公海列表>" -> organization allocation "<组织公海分配>" (organization "<组织>")` 与首个失败条件（无目标组织 / 该组织未绑定公海分配 / 组织未配置统一回件邮箱 / 该邮箱已停用或 AI 收件连接未验证），并以 `Fix: ` 给出可照做步骤（先在“客户列表 → 公海管理”绑定该组织的公海分配（如需要），再由该组织经理在“管理组织 → 组织回信邮箱”保存一个可用回信地址作为组织统一回件邮箱，AI 收件连接须验证，最后重试预览/发送）；活动编辑页对未解析受众只读展示同一结论，不提供任何回信配置操作。该诊断只报告，不改变解析规则：公海收件人的 Reply-To 始终取投递快照中按活动优先级解析的客户回信邮箱或组织回退地址（`internal/manager/manager.go` 仅对公海收件人使用 `campaign_pool_recipients.reply_mailbox_id`），仅公海受众隐藏活动级邮箱；混选公海与私域时保留该字段，私域逐收件人保存实际回信地址，公海仍使用独立快照。
- 公海投递快照使用 `campaign_pool_recipients` 与联系人内部 ID 去重；公海退订、退信和回复 AI 事件写入 `org_pool_allocation_exclusions` 的组织维度逻辑状态，并在 `bounces`/`reply_ai_events` 保留来源池、公海分配和组织字段，禁止改变一级主数据或其他组织分配。收件人判定（活跃公海联系人 × 有效二级分配 × 本组织未剔除）只在 `internal/core/pools.go` 的 `poolRecipientMembershipSQL` 定义一次，一级解析、二级解析与快照写入共用同一片段，因此三条路径不可能给出不同收件人集合。快照刷新采用 `DO UPDATE` 并清理本组织范围内、已不再可投递且尚未交给投递的 `pending`/`deferred` 行；已 `queued`/`sent`/`cancelled` 的行属于投递历史，不重写也不删除，退队路径另按 `org_pool_allocation_exclusions` 重查剔除。
- 邮件打开像素与点击链接的公开 URL 可以携带普通客户或公海联系人的 UUID；`resolve_campaign_tracking_recipient` 必须先验证活动收件人快照，点击还要验证链接属于活动。`campaign_views`/`link_clicks` 用互斥的 `customer_id`、`pool_contact_id` 保存事件，匿名聚合模式继续写两者均为空的事件。公海成功投递写 `campaign_pool_recipients.sent_at`，迁移 v6.46.0 将旧 `sent` 行的 `updated_at` 作为近似历史时间回填。活动和工作区报表的发送分母、唯一打开与点击人数均纳入公海；收件人明细还要求 `campaigns:recipients`、普通客户查看权限及公海行的 `pools:get`，非平台管理员只能看到本组织公海行，邮箱必须脱敏且不得返回公海 UUID。
- 打开像素在启用跟踪时由 `cmd/geoip.go` 使用本地 GeoIP2 City 数据库对请求 IP 做一次近似定位，`campaign_views` 只保存国家代码、国家、地区、城市和近似经纬度，不保存原始 IP；数据库未配置或查无结果时地理字段为空。迁移 v6.47.0 为旧库增加这些字段，历史事件无法补定位。`GET /api/campaigns/:id/report/geo` 与 `/api/campaigns/report/geo` 在工作区可读活动范围内按日期汇总，`located_opens` 为有坐标的打开数，`unknown_opens` 为其余打开数。管理端以本地全球边界数据及 ECharts 绘制城市热力图；邮件服务商或代理代取像素时，位置可能指向代理而非收件人。
- `CampaignGeoHeatmap.vue` 的世界底图与定位数据独立显示：加载、没有定位点、未配置 GeoIP 或请求失败时仍保留地图和相应状态提示；只有有效定位点才显示热力色标。刷新为空或失败会清除旧热力点，跨活动统计与单活动报告共用这一组件。
- 地理报告支持全球/国家切换、城市标记及明细、点击城市聚焦和重置视图。`frontend/src/utils/campaignGeo.js` 将 ISO 国家码与本地世界边界对应，按国家、地区、城市聚合次数；同名异地城市不合并，没有城市名明确显示未知。国家图聚焦主要陆地及当前定位点，跨日期变更线的坐标展开到同一范围；没有独立边界的国家/地区使用世界底图上的坐标范围。跨活动报告刷新时以 `country` URL 参数保留选择，条件未变也重新请求报告。筛选仅消费当前报告已授权的聚合，不发起外部地图请求、不扩展 API 或数据权限。缺少定位的历史打开不能补出城市，城市坐标仍是 GeoIP 近似值。
- 客户回复、退订和投诉只能对实际投递来源组织的二级分配执行逻辑剔除，保留一级主数据和历史快照；最高管理员可跨组织审计，组织用户只能看本组织安全字段。

### 独立组织营销 SMTP 与活动发件来源

2026-11-05 起，受众与发件归属独立：新建活动默认个人 SMTP，切换公海/私域、混合受众或公海发送范围不会改写已选来源、发件池及自定义速率。个人来源始终轮询活动所有者在个人邮件配置中启用的 SMTP，包括全组织公海活动；组织来源始终轮询活动所属组织选定的 `smtp_pool_id`。个人空间可选择组织来源查看切换组织空间提示，但不显示发件邮箱、不请求组织池并阻止提交；API 保存/测试/启动也拒绝个人活动使用组织来源。已有活动以保存的归属解析，管理员代管不借用查看者邮箱。回归：`cmd/campaign_smtp_scope_test.go`、`cmd/public_pool_smtp_test.go`、`frontend/cypress/e2e/{campaign-smtp-defaults,public-pool-smtp}.cy.js`。

管理端入口 `frontend/index.html` 的 favicon、custom.css 和 custom.js 使用 `/admin/` 绝对路径，避免嵌套组织页刷新时将回退 HTML 当脚本加载。组织营销配置位于 `frontend/src/views/organizations/ManageOrganizations.vue` 的独立 SMTP 标签，复用带组织 owner 参数的 `PersonalSMTPSettings.vue`。

组织管理页使用 `tab=members|invites|pending|reply-mailboxes|reply-forwarding|smtp|platform` URL 查询参数保存页签，刷新、直达及浏览器前进/后退恢复选中；未知或无权限的页签回退到首个可见页签。`App.vue::routeViewKey` 在组织管理页排除 `tab`，在公海列表/详情页排除内部 `manage_pool`、`manage_org`、`manage_tab`（其他查询、路径和工作区变化仍保持原重建边界），切换页签不重建页面、不丢失管理目标与未保存草稿。切换页签主动读取对应数据，成员/邀请码/转发及平台 CRUD 成功后刷新列表；邮箱子组件的 `changed` 事件刷新统一邮箱选项，SMTP 子组件事件刷新池数量。干净的邮箱/SMTP 编辑器同步读取，未保存编辑保留；组织切换清空旧列表并校验异步响应目标。来源：`frontend/src/views/organizations/ManageOrganizations.vue`、`frontend/src/components/{ReplyMailboxSettings,PersonalSMTPSettings}.vue`、`frontend/cypress/e2e/organization-management-tabs.cy.js`。

个人/组织 SMTP 与系统设置共用 `frontend/src/components/SMTPPresets.vue` 的 10 个服务商快速配置按钮。选择仅更新目标卡片的主机、端口、认证及 TLS，清空用户名、密码和 HELO 并聚焦用户名；名称、发件人及额度保留，个人/组织卡片同时清除旧测试结果。配置由原保存流程提交，预设本身不发请求。回归：`frontend/cypress/e2e/smtp-presets.cy.js`、`frontend/cypress/e2e/settings.cy.js`。

个人/组织 SMTP 测试由 `PersonalSMTPSettings.vue::testServer` 接收 API 的成功或失败：发送期间显示 loading 并禁用重复测试，完成后在对应 SMTP 卡片内持续显示结果并弹出提示；SMTP 服务端错误原文优先，断网等无响应错误使用请求错误信息。两类测试 API 均关闭全局 toast，由组件统一反馈，避免个人测试失败无提示及组织测试重复提示。测试仍使用当前配置且不保存，结果字段不计入待保存配置。回归：`frontend/cypress/e2e/personal-smtp-test.cy.js`。

自 v6.50.0 起，“管理组织”可配置一个或多个组织自有营销 SMTP，与个人 SMTP、系统通知 SMTP 独立。`user_smtp_servers` 复用连接字段与额度存储，但 `user_id` / `organization_id` 必须且只能存在一个；组织行不附着任何成员账号。迁移保留所有个人行、UUID、密码与使用量，旧活动的 `campaigns.smtp_source` 默认 `personal`。

自 v6.52.0 起，组织 SMTP 再按组织划分为多个发件池（`organization_smtp_pools`）。每个组织可创建、重命名和删除空池；SMTP 行通过 `smtp_pool_id` 严格归属一个同组织池，旧组织 SMTP 和组织来源活动迁移到“默认发件池”。活动保存 `campaigns.smtp_pool_id`，组织轮询只读取该池；删除有 SMTP 或活动引用的池会被拒绝。

全组织公海活动同样保存单个发件池：目标组织仅决定收件人分配、去重与回信路由，不参与 SMTP 所有权解析。发送概览、就绪、校验、分配器、额度及测试使用同一个活动所有者/组织池。个人 SMTP 每日额度只汇总一次，不按目标组织重复累加。旧组织来源活动若缺失发件池，必须在组织空间选择池并保存后才能继续发送；个人空间的旧组织来源活动须切回个人来源，或在组织空间创建新活动。已发送的发件快照保持原值。

- `cmd/organization_smtp.go` 的 `/api/organizations/smtp` GET/PUT、`/:id` DELETE、`/test` POST 由组织经理或平台组织管理权限授权，归档组织不可编辑。内部将正账号 ID / 负组织 ID 作为可信 owner key 复用经过校验的保存、删除、连接测试与使用量查询；数据库以独占 owner CHECK 和各 owner 名称唯一索引约束隔离。批量保存同时锁住 owner 行与 SMTP 行，防止空池并发覆盖；密码空值或掩码保留旧值，客户端不能改变 UUID 或归属。
- 活动保存 `smtp_source=personal|organization`，个人工作区不能保存组织来源。个人来源轮询活动所有者的启用 SMTP，组织来源轮询活动所属组织选定发件池的独立 SMTP。组织缓存以负池 ID 与账号缓存分开；配置变更在事务前摘除对应池及所有公海单发件池，事务提交后立即返回并按新配置重新解析，在途投递沿用已取得的旧池完成，旧池只在发送侧排空后于后台关闭；排空期间新投递可能短暂等待发送读锁，保存请求本身不等待。没有可用池时暂停/回草稿，额度用尽时延迟；不回退到其他来源或系统 SMTP。移出已归档组织到个人工作区的活动重置个人来源；克隆至组织保留来源、克隆至个人重置个人来源。
- `GET /api/campaigns/smtp-overview?source=...`（新建）与 `GET /api/campaigns/:id/smtp-overview?source=...`（已有活动）返回启用的发件邮箱、名称、今日使用量、每日额度，绝不查询/返回 host、用户名、密码或连接设置。普通组织成员可按活动权限读取；已有活动使用活动 owner/组织，而不是查看者的 SMTP。新建全组织公海预览还传 `pool_scope=all_organizations` 和逗号分隔的 `customer_list_ids`，服务端验证专用发送权限及受众可用范围。
- 全组织公海活动的准备检查、分配器、剩余容量和概览均取活动所属组织选定池或活动所有者的个人 SMTP。组织发件快照的 `sender_user_id` 为空，`sender_smtp_uuid`/from 快照仍保留。系统通知与事务邮件路由保持原有所有权；两种营销来源都应用 `smtp_delivery` 的单 SMTP 性能、随机延迟及邮件头，TLS 取各 SMTP 自身配置。

### 平台级公海营销（全量组织受众 + 组织 SMTP 池轮询，已实施）

个人 SMTP 轮询自 v6.64.0 默认 5 封/分钟，组织来源自 2026-11-11 起默认 200。新建表单、切换发件来源、零值旧数据兜底、API 省略频率及发送器使用相同来源默认值；新建活动的每日上限默认值为个人来源启用发件邮箱数 × 50、组织来源 2000，手动修改后不再随发件邮箱数变化，切换发件来源会重新应用该来源默认值；打开已有活动保留保存值。个人 SMTP 账号新建时每日额度默认 50，组织 SMTP 账号仍默认不限。v6.64.0 只将数据库列默认值改为 5，不覆盖已有活动保存的频率。来源：`models/campaigns.go`、`cmd/send_limits.go`、`frontend/src/views/Campaign.vue`、`frontend/src/components/PersonalSMTPSettings.vue`、`internal/migrations/v6.64.0.go`。

平台设置自 v6.49.0 起只保留一个用于系统通知的 SMTP；营销活动使用账号或组织发件池，事务邮件仍使用账号 SMTP。`settings.smtp_delivery` 统一定义每个 SMTP 的连接数、重试、超时、随机延迟和邮件头：`cmd/manager_store.go` 每次解析时应用它，系统通知 SMTP 保存时同步这些字段。TLS 协议和证书校验属于各 SMTP 的连接配置。v6.53.0 将旧全局 TLS 的实际生效值复制到各 SMTP，转换延迟单位，并回填活动频率；后续迁移重跑不覆盖单 SMTP TLS 或活动频率修改。设置保存后需重启，运行中的活动按既有规则延迟重启。

统一投递配置的 `send_delay_min` / `send_delay_max` 是整数毫秒，满足 `0 ≤ 下限 ≤ 上限 ≤ 3600000`；两者为 0 时关闭，兼容读取旧 `2s` 等时长字符串并按原时长转换。每封 SMTP 邮件（包括首封）发送前按整数毫秒均匀抽样。`internal/messenger/email/send_delay.go` 在进程内按 SMTP UUID 共享可取消的发送门与连接容量，避免同一 SMTP 被多个缓存池重复放大并发；开启随机延迟时同 SMTP 依次等待并投递，不同 SMTP 可并行。网络重试属于同一发送尝试，不重新抽样。暂停/取消或关闭可中断等待，释放 SMTP 每日额度预占；连接测试跳过随机延迟。

个人/组织 SMTP 测试共用 `cmd/personal_smtp.go::testOwnedSMTP` 和 `cmd/smtp_errors.go::smtpTestError`。当前 smtppool v2.0.2 将 `wait_timeout` 同时用于连接池等待与新连接创建；隐式 TLS 的 `context deadline exceeded` 表示 TCP 连接/SSL/TLS 握手尚未完成，未进入 SMTP 认证。测试 API 保持 HTTP 500，使用本地化诊断说明目标地址和单次连接时限，并保留内部原始错误；不更改凭据、TLS 校验或全局超时。重试可使请求总时间超过单次时限，本机连接成功不能证明部署服务器的出站网络正常。

投递限速分三层：`campaigns.smtp_rate_limit` 先约束单活动所有 SMTP 的合计发送频率（封/分钟），个人来源默认 5、组织来源默认 200，用户可设 1–1000000；以活动 UUID 共享平滑间隔，全组织公海也共用该活动额度。平台 `app.message_rate` 是所有 SMTP 合计的每秒硬上限，滑动窗口同样为平台总量；`app.concurrency` 同时控制工作线程数和所有 SMTP 的实际投递总并发。超限等待、不丢弃，线程数不乘大发送频率。每个活动由独立的 producer goroutine 领取自己的批次，并在消息进入共享投递队列**之前**用 `DeliveryLimiter.WaitCampaign` 预占活动发送间隔（消息携带 `CampaignRateReserved`，发送前不再二次等待）；同时按活动速率限制“已准入未回执”的在途消息数（约 4 秒额度、至少 1、不超过 `app.concurrency`），使队列拥塞恢复后最多释放约一个短窗口的预准入消息，保持原有平滑语义而不至于突发；慢速活动的等待只阻塞它自己的 producer，不占用工作线程、不阻塞其他活动的批次领取，也不会因为占着队头而让别的活动等待。平台频率与并发许可仍在实际 SMTP Send 前统一取得，`internal/messenger/email/email.go` 依次在发送前才取得活动随机延迟门、平台 limiter 与 SMTP 连接容量，等待限速时不再占住连接。完成或失败时释放并发许可并唤醒队列；`internal/manager/manager.go` 给系统通知、个人/组织缓存池、公海单发件池及临时连接测试挂同一 limiter，因此直接发送的系统通知也受平台限制。单 SMTP 连接、重试、超时和随机延迟仍独立生效。所有限速与发送门为进程内状态，重启重置，多个活动工作进程之间不共享；需要平台合计上限时采用一个活动发送进程。

- 营销活动勾选一级公海时，默认仍是单组织范围（`campaigns.pool_scope = 'organization'`，按当前工作区组织的公海分配解析）。持有专用权限 `campaigns:public_pool_send` 的账号可以把活动创建为 `all_organizations`：受众是该一级公海下**所有活跃组织**的公海分配并集，只接受一级公海列表（显式公海分配列表与普通客户列表都会被拒绝），权限常量在 `internal/auth/models.go`、清单在 `permissions.json`（`campaigns` 组），前端以 `$can('campaigns:public_pool_send')` 控制入口。
- 组织工作区的新活动通过“公海发送范围”显式选择本组织或全部目标组织，默认本组织；选择全部目标组织后禁止混选私域列表。个人工作区仅允许纯公海受众进入全组织路径。已有活动范围不可修改。发送条件状态绑定已保存活动的发件来源、受众 ID 集合及回信优先级；编辑后隐藏旧状态并提示保存，成功保存后重新检查，异步旧响应不能覆盖新状态。已有全组织活动的 SMTP 概览会验证表单传入的 `customer_list_ids` 授权，但不因受众改变发件归属。
- 多公海活动的组织集合取全部选中公海分配的并集。就绪接口按组织去重、对同组织每个分配的回信条件取逻辑与；发送校验逐公海/组织报告问题，任何未绑定组织的选中公海均阻止发送。组织轮询保留既有顺序并追加新目标组织（包括旧活动此前漏掉的目标组织），不重排已有组织；收件校验与调度使用同一受众范围；发件概览与剩余额度使用活动所选发件配置。
- 收件人解析在 `internal/core/pools.go` 的全组织规则中保持活跃成员、联系人和剔除边界，并按持久化组织顺序去重。单组织和全组织快照共用 `poolReplySnapshotRouteSQL`：写入实际 `reply_to_snapshot`、`reply_to_source`，仅当实际地址匹配目标组织启用的邮箱时记录该 `reply_mailbox_id`，AI 模式还需收件连接已验证，外部地址不得归到回退或其他组织邮箱。关联普通地址 ID 不会自动开启收信。`pending`/`deferred` 允许刷新，`queued`/`sent`/`cancelled` 路由保持投递历史；发送队列与分配器只读取地址快照。
- 组织顺序持久化在 `campaign_pool_org_orders`：活动首次被调度（`cmd/manager_store.go` 的分配器）时按活跃分配组织随机打散写入，不因暂停/重启/次日续发而重排；不再持有该公海分配的组织其顺序行会被清理。`campaigns.pool_next_org_index` 保存轮转位置，分配器每领取一封就推进一次，因此并发批次、多 worker 与恢复后的活动继续轮转。
- 发件侧使用活动所有者个人 SMTP 或活动所属组织所选池：分配器在同一个数据库事务里按收件组织轮转领取收件人，并用组织级持久化游标 `org_pool_smtp_cursors.next_smtp_uuid`（`FOR UPDATE` 行锁）选择发件 SMTP，同时把 `sender_smtp_uuid`/`sender_user_id`/`sender_from_snapshot`/`sender_assigned_at` 写入投递快照。发件侧动态验证活动所有者账号 enabled、所选发件组织 active、SMTP enabled 及池归属，不读取收件组织成员的个人 SMTP。已分配且仍可用（在池中且有剩余额度）的发件人会被复用，使失败重试不跨账号。
- 发送链路按已分配的 SMTP UUID 解析：`manager.Config.PoolSMTP`（`cmd/init.go` 注入，`cmd/manager_store.go` 的 `GetPoolSMTPServerByUUID` 在每次缓存未命中时重新校验发件账号/组织状态）返回**单服务器** `email.Emailer`，`resolveMessenger` 优先于 owner 路径按 UUID 解析，缓存与失效复用 `personalSMTPSendMut`/`personalSMTPMut` 锁；SMTP 配置变更（`WithPersonalSMTPUpdate`）、成员移除、账号启停都会失效组织池缓存。发送失败仍按既有语义把收件人置回 `pending` 并保留发件人分配；`ErrPoolSMTPUnavailable`（所选发件配置缺少可用 SMTP）暂停活动，`ErrSMTPQuotaExceeded` 按既有 `daily_resume_time` 延迟。
- 额度语义保持不变并叠加：活动 `daily_send_limit` 仍是硬上限，每个 SMTP 行的 `daily_limit` 在所有公海活动之间共享；`get-campaign-pool-smtp-remaining` 对活动所选发件配置只汇总一次并提供批量大小的建议值，最终上限由 `smtpQuotaTracker.ReserveServer` 在发送时原子预占。
- 校验与状态：`ValidatePoolCampaignAudience` 与全组织发送状态逐组织检查活跃分配、完整回信路由以及 SMTP。客户都有导入地址时可以不配置组织邮箱；无客户地址的有效收件人必须有组织回退，否则阻止预览/发送；空分配保留组织邮箱配置检查。`GetCampaignPoolSendStatus` 复用相同路由就绪规则，不返回凭据。
- 与发送快照相关的既有投影同步放宽：`campaign_send_counts`、`has-campaign-recipients`、`queue-campaign-pool-customers` 对 `all_organizations` 活动不再要求池行所属组织等于活动组织，因此未发送计数、完成判定与调度器读取的收件人集合在两条部署路径下一致。
- 迁移 `internal/migrations/v6.44.0.go`（`cmd/upgrade.go` 注册）幂等新增 `campaigns.pool_scope`/`pool_next_org_index`、`campaign_pool_recipients` 的四个发件快照列、`campaign_pool_org_orders`、`org_pool_smtp_cursors`，并以新谓词重建 `campaign_send_counts`；对全新 `schema.sql` 库为 no-op。

公海客户汇总页与单公海列表共用 `frontend/src/views/Customers.vue` 的勾选和批量操作：跨公海分配按来源公海分别选择目标分配，组织移除/恢复按当前组织的公海分配解析，归档请求携带各行来源公海 ID；永久删除仅对平台管理员开放，并按联系人 ID 去重（同一联系人可以属于多个公海）。公海 Excel 的重复 `contact` 参数只缩小已授权查询结果，汇总导出按 `(pool_id, contact_id)` 匹配，单列表导出使用 `0:<contact_id>`；省略参数保持全量筛选导出，非平台管理员仍返回脱敏 DTO。私域与公海的工具栏、弹窗和确认文案使用语言键。

营销活动配置页 `frontend/src/views/Campaign.vue` 按基本信息、收件客户、发件与回信、发送安排分组，桌面双栏、窄屏顺序堆叠。详细规则和标签/发送渠道/邮件头使用可展开区域，测试发送只在活动保存后出现。公海回信优先级的界面名称为“列表回信邮箱 → 组织回信邮箱”及其反向顺序；列表来源仍逐条读取导入记录的 `reply_to`，`contact_first` / `organization_first` 和后端路由契约保持兼容。条件回信控件使用独立组件 key，防止受众切换时沿用旧邮箱值。

## AI 入站回信处理

活动设置使用组织邮箱账号 SMTP 轮询、受众含私域且未选择活动回信邮箱时，在回信选择框及紧邻提示中显示红色风险警告；只读/已完成活动同样显示，已有可选邮箱但未选中也不例外。选中回信邮箱或切换为个人来源后警告消失；纯公海仍按独立的逐客户/组织回信路由展示，不由活动回信邮箱误报。该提示不新增保存、启动或排期限制。来源：`frontend/src/views/Campaign.vue::organizationReplyMailboxMissing`、`frontend/src/assets/styles/views/_campaign.scss`；回归：`frontend/cypress/e2e/campaign-reply-mailbox-warning.cy.js`。

回信邮箱配置分为“回信地址”和“AI 收件连接”。`ai_enabled=false` 时只需邮箱地址，保存即为 `active`、`verified_at` 保持空值，不要求收件账号和密码；营销活动与公海统一回信路由认可该普通地址。开启 AI 时才要求收件配置与已保存或新输入的密码，未验证的连接为 `pending`；后台查询另要求 `verified_at IS NOT NULL`。关闭 AI 保留已有收件配置，恢复普通地址使用；停用和离组保留状态不能通过保存隐式重启。读取仅返回 `has_password`，不会返回密码。

`POST /api/profile/reply-mailboxes/test` 只接受已保存邮箱 ID，按所有者和工作区加载凭据并测试，拒绝地址模式；页面有未保存修改时禁用测试按钮。成功写入验证状态前比较数据库连接快照，遇到并发修改返回 409，避免旧连接测试验证新配置。测试成功保留 `disabled`/`retained` 生命周期，停用邮箱仍需显式启用，前端保持相同状态。来源：`cmd/reply_mailboxes.go`、`queries/replies.sql`、`frontend/src/components/ReplyMailboxSettings.vue`。

`reply_ai.scan_interval` 同时控制 AI 扫描和离组邮箱转发，默认 `60s`，范围 `10s`–`24h`；`models.ReplyScanInterval` 统一解析，设置保存与启动均校验，旧设置缺失字段自动兜底，不需要迁移。设置页“回信邮箱检查间隔”可在 AI 关闭时编辑，生效沿用自动 reload/发送活动延迟重启流程。离组转发仅扫描保留且具备已验证连接和密码的邮箱，纯地址邮箱无法由系统代收或转发。

退信设置的 `POST /api/settings/bounce/mailbox/test` 复用 `settings:manage`，对未保存表单执行连接/登录/读取/解析四步只读检测，最多读取当前 POP 会话最高序号的一封邮件（30 秒、5 MiB 上限），不调用 `Scan`、不删除邮件、不入队或改变客户状态。`internal/bounce/mailbox/test.go` 负责连接诊断，`preview.go` 负责外层摘要与 DSN 失败收件人解析。`bounce.mailboxes[].starttls` 默认 false，与 `tls_enabled` 互斥；后台扫描也支持 STLS，旧配置保持原行为，无数据库迁移。接口和日期/识别语义见 `docs/docs/content/bounces.md`。

全局 `reply_ai` 设置保存 OpenAI 兼容接口的端点、模型、密钥、超时和最低置信度；密钥在读取设置时打码，更新时空值表示保留。每个客户回信邮箱还必须显式启用 AI 处理，避免将未选择的邮箱内容发送到第三方模型。

对接聚合网关（new-api、one-api、LiteLLM 等）时模型清单由网关决定，因此设置页提供两个只读探测端点：`POST /api/settings/reply-ai/models`（`GET {root}/models`，根地址未带 `/v1` 时回退尝试 `/v1/models`，返回模型清单、是否可对话的提示和实际生效的根地址）与 `POST /api/settings/reply-ai/test`（依次执行配置校验、网关连通、模型是否在清单中、真实分类往返四步，返回 `success`/`warning`/`failed` 与每步原因码）。两者都接受未保存的表单值，`api_key` 为空或全掩码时复用已保存密钥，密钥只出现在出站 `Authorization` 头中，不落库、不回显、不入日志；探测始终使用已配置的根地址发起分类调用，网关只在 `/v1` 上响应时通过 `suggested_base_url` 提示操作者改正地址，而不是静默替换。实现见 `internal/replyai/gateway.go` 与 `cmd/reply_ai_settings.go`，两者共用 `internal/replyai/client.go` 的提示词与响应校验。

后台 worker 使用真实 IMAP 非破坏性轮询，连接原始主机/端口及 TLS 设置，以 EXAMINE 选择配置文件夹，以 BODY.PEEK 读取正文，不标已读、不删除消息。`reply_mailbox_scan_cursors` 按邮箱和消费者保存连接配置摘要、UIDVALIDITY 和最后入库 UID，AI 从最旧未处理 UID 每轮推进最多 200 封，重启延续进度；UIDVALIDITY 或连接配置变化重置进度，持久队列继续去重。单封读取或入库失败不推进该消息；超过 5 MiB 的邮件保存 `message_too_large` 忽略记录并报告扫描异常，再推进后续消息。固定 4 个邮箱 worker、30 秒空闲读写超时、2 分钟整轮超时与 socket 强制关闭保持隔离；`cmd/reply_imap.go` 的连接测试和扫描共用同一实现。

格式损坏且无法解析的邮件先持久化 `malformed_message` 忽略事件，再推进 UID，不让单封永久坏信阻塞后续回信；该记录入库失败仍重试原 UID，不保存原文。回归同时验证后续正常消息和重复扫描去重。

回复来源由 `internal/core/reply_ai_delivery.go` 在实际收件邮箱内同时查私域与公海的 sent 投递记录，以投递邮箱快照匹配发件人。组织共享邮箱可解析其他成员的真实投递，不能把邮箱创建者当作客户所有者。新发邮件设置由活动 UUID 和私域/公海收件人 ID 组成的 Message-ID；入库保存 In-Reply-To 与 References，优先解析实际引用，无引用的历史邮件仅在来源唯一时处理。任何未发送、错误邮箱、跨组织或歧义来源均忽略。私域保存实际 Reply-To 快照；历史 NULL 快照仅以已有活动邮箱关联作保守回退，迁移不伪造旧地址。

AI 调用前重验全局开关；副作用事务按组织、设置、事件、邮箱和资源边界重验全局与逐邮箱 AI 开关、邮箱验证状态、所有者启用状态、组织/成员资格、sent 来源及租约。私域使用实际客户当前所有者的工作区事务；公海锁定组织和来源后只写实际组织排除。平台管理员配置的组织邮箱不要求管理员额外加入组织，但组织仍须活动。停用保留 AI 配置意图；启用只恢复运行状态。私域活动启动/排期、调度和实际发送均检查邮箱当前可用性，发送期间失效立即暂停并保留待发送记录。

模型返回 `unsubscribe`、`complaint`、`product_complaint` 或 `other`，仅明确退订/营销投诉且达到置信度时动作。自动邮件、低置信度和其余意图只保留审计；正文视作不可信数据，终态清除正文。迁移 `v6.57.0` 增加私域地址快照、邮件引用字段和 IMAP 进度表，幂等且不覆写历史/扫描进度。回归：`cmd/{reply_chain_regression,reply_imap,reply_mailbox_test_connection}_test.go`、`internal/core/reply_ai_lease_test.go`、`internal/manager/pool_reply_test.go`、`internal/migrations/v6.57.0_test.go`。

明确退订和明确垃圾/滥用投诉均在同一工作区将匹配客户设为 `blocklisted` 并退订其全部名单；垃圾/滥用投诉另外以 `source=reply_ai` 写入 `bounces`，保留事件 ID、模型、置信度和原因代码。产品/服务投诉只作为非动作分类留存。处理事务会再次锁定并验证工作区、成员资格和客户所有权；队列租约与唯一事件键保证重试不会重复投诉计数或跨工作区操作。

## 客户回信转发

`cmd/reply_forwarder.go` 以相同 IMAP 连接和只读文件夹设置非破坏性轮询保留（`retained`）回信邮箱，把客户回信转发到规则目标地址，源邮件永不删除；转发每轮重访源消息以保留持久化重试/退避语义，不使用 AI 的增量消费进度。去重键 `reply_forward_messages(rule_id, message_key)`（Message-ID + 原文哈希）保证同一封回信只转发一次：每轮扫描先用单条 `INSERT ... ON CONFLICT DO UPDATE` 抢占该行（置 `pending`、递增 `attempts`），抢占提交后才投递，投递返回后才写终态，因此 `forwarded` 行永不会被再次抢占，而抢占行本身就是租约。

投递失败（队列积压、管理器关闭或重启）记为 `failed`，下一轮按 `replyForwardRetryBackoff` 起的指数退避重试，直到 `replyForwardMaxAttempts`（默认 5 次）；到达上限后保持 `failed` 且不再重试，成为可查询的终态（`status = 'failed' AND attempts >= 上限`）并写日志，避免永久不可达的回信被无限重试或被静默吞掉。抢占后进程退出的行仍是 `pending`，只有超过 `replyForwardClaimLease`（默认 5 分钟）才会被下一轮接管；租约远长于单次投递（`PushMessage` 3 秒超时），所以租约过期只可能意味着持有者已死，从而在不重复投递的前提下恢复中断的转发。状态机与终态查询同时写在 `schema.sql` 的表注释里，未新增列、不需要迁移；回归测试见 `cmd/reply_forwarder_test.go`。

## 构建、测试与开发

### OpenClaw 营销技能

`skills/listmonk-marketing/` 是外部自动化工具集，不进入产品前后端构建。
`SKILL.md` 提供任务路由与工作流，`references/api-reference.md` 按实际
`cmd/handlers.go`、`cmd/api_keys.go` 和处理器维护参数、scope、返回结构与工作区边界；
`references/rest-workflow.md` 维护 CLI 参数和操作示例。个人 Key 可读跨活动报表，
但仍不能使用 dashboard、邮箱配置、pools 或 org-pool-allocations 路径。
Python 草稿创建支持显式 SMTP 来源/组织池/频率与回信邮箱，内容蓝本不继承这些发送配置；
报表支持单活动、多个 ID 或工作区授权集合、可选 geo 及指定收件人页。
测试运行 `python -m pytest skills/listmonk-marketing/tests -q`；不需要真实 Key 或发送邮件。

在 Bash 兼容终端运行以下命令：

| 命令 | 用途 |
| --- | --- |
| `make build` | 编译后端为 `./listmonk`。 |
| `make build-frontend` | 构建 Vue 管理端与邮件编辑器。 |
| `make dist` | 构建前后端并将运行资源嵌入单一二进制。 |
| `make run` / `make run-frontend` | 通用的 Go 后端与端口 8080 Vite 前端入口。 |
| `make test` | 运行全部 Go 单元测试（`go test ./...`）。 |
| `cd frontend && yarn lint` | 执行 Vue/JavaScript ESLint。 |
| `node dev/run-cypress.js --spec cypress/e2e/customer-lists.cy.js` | 在独立的 `listmonk-cypress` Compose 项目运行端到端测试；临时 PostgreSQL 与开发数据库隔离，重置任务只接受 9273 测试服务。 |
| `make init-dev-local`、`make dev-middleware` | 启动 Docker 中的 PostgreSQL、MailHog、Adminer，并用 `dev/config.local.toml` 初始化本机开发库。 |
| `make run-backend-local`、`make run-frontend-local` | 分别用 Air 在主机热更新 Go（`http://localhost:9173`）和用 Vite 在主机热更新 Vue（`http://localhost:8181/admin/`）。 |
| `dev/start-middleware.ps1`、`dev/start-backend.ps1`、`dev/start-frontend.ps1` | Windows 下分别启动 Docker 中间件、本机 Go/Air 与本机 Node.js/Vite；后两者在各自终端持续运行。 |
| `make init-dev-docker`、`make dev-docker` | 运行兼容的全 Docker 开发套件；默认本机热更新流程不调用这些目标。 |
| `make rm-dev-docker` | 删除开发容器及其数据库卷，数据不可恢复。 |

Go 测试放在实现附近的 `*_test.go`；修改工作区、权限、导入、发送或迁移行为时，必须补充对应的边界测试。前端可见行为变化应更新 `frontend/cypress/e2e/` 测试。

## 发布与部署脚本

- v6.23.0 术语迁移在重命名统计物化视图后同步重命名输出列，再创建索引；兼容旧 `list_id/subscriber_count` 并保留数据。迁移回归测试使用 `MIGRATION_TEST_DSN` 指向测试 PostgreSQL，创建并清理独立测试 schema，覆盖重复执行。

- 根目录 `docker-compose.yml` 是常规 Compose 部署：应用启动时幂等安装、执行迁移，再开始服务；所有密钥使用运行环境变量或 `LISTMONK_*_FILE`，不可提交真实配置。
- `deploy/package_bundle.sh` 先执行 `make dist`，打包官方镜像、本地镜像、PostgreSQL 镜像与 Compose 脚本。将生成包复制到目标机后，依次运行包内 `scripts/load-images.sh`，配置 `env/runtime.env`，再运行 `start-online.sh` 或 `start-local.sh`；`stop.sh` 用于停止。
- `Jenkinsfile` 执行 `make test` 和 `make dist`，归档二进制、前端压缩包及 SHA-256，再通过 SSH 和 systemd 进行可回滚部署。部署使用 agent 上的 `/var/lib/jenkins/.ssh/listmonk_deploy_ed25519` 私钥，并将 Jenkinsfile 固定的 ED25519 主机公钥写入临时 `known_hosts`，保持严格主机校验；服务器重装或主机密钥轮换须先从服务商控制台独立核对新指纹，再更新固定公钥。Jenkins 发布将 filesystem 媒体固定保存在 `<DEPLOY_DIR>/uploads`（版本目录之外），每个版本的 `uploads` 都链接到该目录；首次修复发布会从旧 `current/uploads` 迁移历史文件。`listmonk@.service` 是强化隔离的模板，`listmonk-simple.service` 兼容旧系统。
- GitHub Actions 的 PR build-sanity 执行 `make dist`；`docs-sanity` 在 PR 的每次 push（`docs/**` 或 `scripts/check_docs.py` 变化时触发）执行 `python scripts/check_docs.py`（校验 nav 可达性、页内锚点与相对链接）和 `mkdocs build --strict --clean`；标签 `v*` 使用 GoReleaser 发布多架构二进制与 Docker 镜像，nightly 工作流发布每日快照。

## 文档同步规则（强制）

提交前逐项检查：目录职责或模块移动更新本文；路由、数据模型、工作区/权限语义变化更新本文及 `docs/docs/content/roles-and-permissions.md` 或相关 API 文档；构建、测试、CI、Docker、Jenkins 或部署脚本变化更新本文、`docs/docs/content/developer-setup.md` 和/或 `deploy/README.md`。不得保留与代码、`Makefile`、Compose 或流水线不一致的命令、端口、服务名、权限描述或示例。

提交文档改动前运行 `python scripts/check_docs.py`：它校验 nav 可达性、页内锚点和相对链接——这三类漂移 `mkdocs build --strict` 不会报告（nav 未引用的页面只提示 INFO，失效锚点与失效相对链接不检查）。


## 模板称呼兜底（v6.29.0）

`templates.name_fallback` 是模板所属工作区内的 JSON 配置（enabled/value/invalid_values）；`models.NameFallback` 负责校验及完整值匹配。模板更新在原工作区事务内写入，API 未传字段保留已有配置。`internal/manager/message.go` 和 `models/messages.go` 在渲染用的客户副本上应用规则，不改变数据库、投递信封或追踪对象。活动查询按与 template_body 相同的授权条件读取 template_name_fallback；HTML 活动随模板加载，visual 活动使用 `campaigns.name_fallback` 导入快照。模板/活动复制、工作区迁移复制保留配置。初始 schema 与 v6.29.0 幂等迁移均默认 `{}`，保持旧行为。入口为 `TemplateForm.vue` / `NameFallbackSettings.vue`，预览接受未保存规则和空姓名样本。
