# postBaby

精简版 Postman：Flutter 多端客户端（lib/）+ Go 独立服务端（server/，独立 go.mod）。
工作空间 → 集合 → 请求（HTTP + gRPC），环境变量，WebDAV / OSS / 服务端三通道增量同步，Postman v2.1 导入导出，密码口令文档发布，服务端 manage API 供插件自动写接口。

## 命令（都要先 export 镜像）

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
dart analyze lib test          # 必须 0 issue
flutter test                   # 全部单测（含双设备内存同步集成测试）
flutter build macos --release
dart run build_runner build --delete-conflicting-outputs   # 改 app_db.dart 表结构后必须跑
cd server && go build ./... && go vet ./...
go run . -addr :8090 -backend sqlite -dsn postbaby.db -admin-user admin -admin-pass <pw>
go run . -migrate-from sqlite -migrate-from-dsn a.db -migrate-to mysql -migrate-to-dsn '<user:pass@tcp(host:3306)/postbaby>'
```

服务端 backend：`sqlite|mongodb|mysql`；mongodb DSN 库名从 connstring 解析（缺省 postbaby）。manage/sync/docs API 全部 Bearer token（POST /api/login），token 30 天。

## 服务端部署（test-ecs，2026-11-28）

- 公网入口 `https://api-doc.kekeyuyin.com` → Caddy 反代 `172.19.0.1:8090` → 容器 `postbaby`（compose 项目 `/opt/postbaby`，镜像 `postbaby:latest`，端口只绑 docker 网桥 IP，沿用该机 dufs 先例，不暴露公网）。数据目录 `/opt/postbaby/data`：`config.json`（0600，含 admin 密码，**不入库**）+ `postbaby.db`（sqlite WAL）。
- Caddy 跑在 `couchdb-caddy-1` 容器里，Caddyfile 宿主机路径 `/opt/couchdb/Caddyfile`（多站点共用）。改完先 `docker exec couchdb-caddy-1 caddy validate --config /etc/caddy/Caddyfile` 再 `caddy reload --config` 同路径；证书自动 Let's Encrypt。
- 重新部署（本机 mac 与该 ECS 的 Docker Hub 直连都失败，别试 pull golang 基础镜像）：
  ```bash
  cd server && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o server .
  docker build --platform linux/amd64 -t postbaby:latest .   # FROM scratch；缺 --platform 会被 arm64 daemon 打标导致 ECS 警告
  docker save postbaby:latest | gzip -1 | ssh test-ecs.kekeyuyin.com 'gunzip | docker load'
  ssh test-ecs.kekeyuyin.com 'cd /opt/postbaby && docker compose up -d --force-recreate'
  ```
  scratch 可行的前提：docs.html 已 go:embed、服务端无出站 TLS 调用（改代码引入出站 https 时要补 CA）。
- compose 源文件在仓库 [server/docker-compose.yml](../server/docker-compose.yml)，机器上 `/opt/postbaby/docker-compose.yml` 是它的副本。空库 `GET /api/sync/manifest` 返回 404 属正常（未登录/token 错是 401）。
- 首页 `GET /` 按 Accept 协商：含 `text/html` 返回内嵌品牌落地页（[server/web/index.html](../server/web/index.html)），否则返回原 JSON `{"name","api","docs"}`（机器契约，勿改）。落地页与 docs.html 共用同一套 CSS token；`server/web/logo.png` 是 `assets/logo.png` 的副本（go:embed 不能跨目录），换 logo 后必须重拷再重新部署。

## 存储与同步契约（改动前必读，双端共享）

- 客户端 drift 库 [lib/data/app_db.dart](../lib/data/app_db.dart)。**drift 命名坑**：表 `Publishes` 生成的数据类是 `Publishe`（去尾 s）。测试用 `AppDb(NativeDatabase.memory(), clock: () => fakeNow)` 注入时钟。**迁移必须幂等**：多会话/worktree 构建共用同一个本机库，会出现结构超前于 `user_version` 的库（真实黑屏事故：`ALTER TABLE requests ADD examples` 撞 duplicate column，启动炸在 runApp 前）；onUpgrade 每步先用 `PRAGMA table_info` / `sqlite_master` 判存在再执行，`test/db_migration_test.dart` 锁定。
- **testWidgets + drift 挂坑**：drift 的 DB Future 是真异步，在 testWidgets 的 FakeAsync  zone 里永不完成 → 泵 DB 的 widget 测试挂死到 pumpAndSettle 超时（tester 0% CPU 空等）；DB 操作必须包 `tester.runAsync(() async {...})`（先例 test/editor_focus_test.dart）。纯 widget 测试不碰 DB 才可直跑（先例 test/url_bar_align_test.dart）。
- 同步文件布局：`manifest.json`（workspaces/collections/requests 元数据/environments 与 globals 的 vars 内联/tombstones）+ 每请求一个 `requests/<id>.json`（headers/params/bodyMode/body/description/examples）。服务端 store 直接读写同一布局，manage API 写入即出现在 manifest。
- 响应示例（2026-11-28 用户确认）：`Requests.examples` TEXT 列存 JSON 数组（schema 4 加列，默认 `'[]'`），模型 `RequestExample`（id/name/status/statusText?/headers/body/createAt/updateAt），**每请求上限 20 条**（客户端保存飘字拦截、manage API 400 `at most 20 examples per request`、Postman 导入截断保留前 20）。命名默认请求名可改；管理=重命名/删除/编辑 body（[lib/ui/examples_dialog.dart](../lib/ui/examples_dialog.dart)）。**toJson 键序必须与 Go exampleItem 结构体一致**（id,name,status,statusText 空省略,headers,body,createAt,updateAt；headers 恒 `[]` 非 null），否则同步比对恒不等。同步跟 headers/params 同路：整列表按 updateAt 二选一，不进 body diff3。gRPC 示例 code/codeName 映射 status/statusText，body=messagesText，trailers 不存；仅成功结果可保存。manage API upsert 整请求时省略 examples 即清空（与其它 payload 字段同语义），支持手写模拟 response（normalizeExamples 补 id/name/时间戳）。Postman v2.1 `response[]` 双向映射；docs.html `responsesSection` 全量列出（2xx/OK 绿、≥400 红徽章、Headers 折叠、pretty+高亮）。test/postman_codec_test、sync_engine_test、history_test + server/manage_example_test.go 锁定。
- 文件夹（2026-11-28，分组树方案，用户确认）：**无独立文件夹实体**，`Requests.folderPath` 存 JSON 字符串数组（如 `'["internal","sub"]'`，默认 `'[]'`=集合根），schema 3 加列。属请求 **meta**（进 manifest 请求元数据，`'[]'` 时省略保持老 manifest 兼容；服务端 mRequest.FolderPath 透传），冲突时跟 name/sortKey 一样整体按 updateAt 裁决，不参与 body diff3。UI [lib/ui/folder_tree.dart](../lib/ui/folder_tree.dart) `buildFolderTree` 按路径首现序建树（children 是 FolderNode|Request 混合列表，根请求与文件夹交错保序），home_page 递归渲染（**缩进基准坑**：`_flatList` 调 `_emitFolderChildren` 初始 depth 必须 1，集合头是 0 级；传 0 会整棵树与集合同级、子文件夹视觉「冒出」到顶层，真实 bug 2026-11-28，test/folder_indent_test 锁定各级 indent）；折叠状态 settings `folderCollapsed:<collectionId>/<path>`（仅本机，删集合时 like 前缀清理）。Postman 导入保层级、导出按路径重建嵌套 item（test/postman_codec_test + folder_tree_test 锁定）。**历史坑**：旧展平版 `_walkItems` 递归后父层 order 不同步导致 sortKey 重复，已改为 add 时取 `requests.length`。
- `KvEntry.toJson` 的 `enabled`/`secret` 是 **bool**，禁止写成字符串（曾因此导入即崩，postman_codec 已修复并有测试锁定）。
- 时间戳一律 Unix 毫秒；sync 设置值是字符串 `'true'/'false'`（不是 '1'/'0'），`reloadConfig` 按 `!= 'false'` 判定。
- 冲突语义：请求 body 走 diff3 按块裁决，环境/globals 整体二选一；**resolveConflict 裁决后必须把 sync base 重置为远端快照**，否则下一轮 pull 会再次 diff3 出同一冲突（真实 bug，勿回退）。diff3 自动合并后 base 同样写 fullRemote（远端快照）而非合并结果——base 的不变量是「base payload == 远端文件 payload」，push 的「仅元数据变化跳过文件重传」快速路径依赖它。
- 请求比对必须走 `_canonicalRequestJson`（2026-11-28 全量重传风暴根因修复）：固定键序重建 + payload 缺失键补默认（headers/params/examples `'[]'`、bodyMode `'none'`、body/description `''`）+ folderPath 恒在 + sortKey null 省略。**新增 payload 字段时旧 base 缺键会让裸 jsonEncode 比对恒不等 → 每轮全量重传所有请求文件**（examples 上线当天 926 条串行上传 70-90s，频繁重装打断 → 用户看到永久「同步中…」；pull 快速路径因补默认而放行、永不修复 base，风暴不自愈）。`_samePayload` 是 jsonEncode 相等、**键序敏感**，规范化必须固定键序重建而不是 Map.from 补键。push 请求文件用滑动窗口并发上传（`_pushConcurrency = 8`，sqlite DSN 带 busy_timeout(5000)+WAL 可并发写）。test/sync_engine_test「旧版 base」三条回归锁定。
- 墓碑语义：本地 updateAt 晚于 base 的编辑会**复活**被删记录（新编辑赢删除）；墓碑保留 90 天。
- 同步引擎测试注入：`SyncEngine(db, storeOverride: fakeStore)`，先 `init()` 再 `requestSync('manual')`；autoSync=false 只拦非 manual。**init()→reloadConfig 会从 db 重置 autoSync 字段**，测试要关自动同步必须在 init 前 `db.setSetting(AppDb.syncAutoKey, 'false')`（直接改字段会被覆盖；AppState.init 还会发 requestSync('startup')）。
- 服务端地址自动补 scheme（2026-11-28 用户改口「只给 ip:port 你自己补」，推翻同日早先的严格校验）：[lib/sync/server_store.dart](../lib/sync/server_store.dart) `normalizeBaseUrl` trim+去尾斜杠后缺 scheme 自动补——host 是 localhost/`.local`/IPv4/IPv6 或带非 443 端口 → `http://`，否则 `https://`（裸域名按公网 TLS 惯例）；`ServerStore`/`ServerAuthClient` 构造时即归一化，`DocsClient.normalizeUrl` 委托同一函数（发布通道不再一律补 http://）。设置窗保存/登录不再飘字拦截缺 scheme。`_send` 仍一律 `followRedirects: false`，收到 301/302/303/307/308 抛 `server redirects to <Location>, change server url`，不自动升级重发（Caddy http→https 308 是真实触发场景；dart GET 跟重定向会丢 Authorization、PUT/POST 不跟；**补 http:// 的裸域名若被 308 到 https，报错文案里带最终地址，用户照抄即可**）。同步按钮区必须 `ListenableBuilder(listenable: sync)` 实时刷新（曾无监听导致「同步中…」永久卡死）；手动同步结束弹结果弹窗 `_showSyncResult`（上传/下载/冲突数/耗时/完成时间，失败文案 SelectableText 可复制，2026-11-28 用户要求替代 toast）。test/server_store_test + settings_sync_label_test 锁定。
- 手动排序（2026-11-28）：workspaces/collections/requests/environments 都有可空 `sortKey`，查询按 `sortKey ASC（SQLite NULL 排最前）, createAt ASC`；sortKey 本就在 manifest 里，排序改动自动跨设备同步，**不需要改服务端**。`reorderCollection/reorderRequest(id, target)` 语义：target 是移动后的最终下标（右键菜单传 index±1，拖动传解析出的落点），把全部兄弟归一化为 0..n-1（沿用 postman_codec 导入的先例），只写位置变化的行（bump updateAt + 记历史），越界/同位/不存在返回 false 不写库。`AppState.moveRequestTo` 必须先 `flushPendingSave()` 再排序，排序后**无条件**用重载列表刷新 openRequest——防抖落库与排序可能同毫秒，按 updateAt 差异判断会漏刷新导致旧 sortKey 回滚（真实 bug，test/reorder_collapse_test.dart 锁定）。
- 历史版本（仅本机，2026-11-28）：`HistoryEntries` 表（drift 坑：表名 `Histories` 会生成 `Historie`，故命名 `HistoryEntries`）；**每条=改动后的全量内容快照（后像），delete 条目存删除前内容**；内容比对排除 updateAt（jsonEncode 相等不记录），全部写入口与 applyRemote* 都收口在 `_recordHistory`/`_recordSave`；wipeForRebuild 不记（内部重建）。不进 manifest、不参与同步。清理在启动 + 每次写入顺带跑 `purgeHistory`：默认 90 天 / 200 MB（settings `historyRetentionDays`/`historyMaxMb`，设置页可改，上限 3650 天 / 2048 MB），超限全局最旧优先淘汰。回滚 `restoreHistory`：先自动恢复缺失上级（用其最新历史）→ 当前内容与最新条目不同则先补记当前 → 写回并刷新 updateAt（作为新编辑同步、清墓碑，沿用「新编辑赢删除」）→ 追加新版本条目。`test/history_test.dart` 锁定以上语义。

## gRPC 架构（lib/grpc/，全部手写、无 protoc 依赖）

- 方法选择两条路：工作空间上传 .proto（proto_parser.dart）或服务器反射（reflection_client.dart，v1alpha 失败自动退 v1）。反射得到的**方法列表**缓存在 settings（grpcReflectMethodsKey），**schema 不持久化**——每次发送重新反射。
- **descriptor 合并后才解析引用**：decodeFileDescriptor 只注册，跨文件类型与 map_entry 转换必须在全量合并后调 `resolveSchemaReferences(schema)`。
- 请求存储契约：method='GRPC'，url=目标 host:port，body=JSON 序列化的 GrpcCallConfig（target/service/method/inputType/outputType/body 或 rawMessage/clientStreaming/serverStreaming/schemaSource）。rawMessage 保留非法 JSON 原文。
- 动态编解码（dynamic_message.dart）：64 位整数一律字符串（含 sint64）；bytes 用 base64；enum 用名字；proto3 零值不上线。负 int64 varint 是 10 字节，readVarint 守卫是 `shift > 63`。
- 只支持 unary + server streaming；client/bidi streaming 显式报错。
- 真机冒烟先例：`grpc.NewServer()` + `health.NewServer()` + `reflection.Register`，Dart 侧 `dart run` 直接调 GrpcRunner（grpc 包纯 Dart，不依赖 Flutter）。

## 文档发布与自动更新（2026-11-28）

- 发布记录 `Publishes` 表**仅本机不同步**；手动发布/取消在 [lib/ui/publish_dialog.dart](../lib/ui/publish_dialog.dart)。
- 自动更新 [lib/publish/docs_auto_sync.dart](../lib/publish/docs_auto_sync.dart)（DocsAutoSync，AppState 持单例）：本地改动 5s 防抖、同步落定（syncSettled）立即触发；**先查 allPublishes() 为空就不 arm timer**（否则 widget 测试报 pending timer）。指纹 = sha256(导出 json + '\n' + 文档名 + '\n' + 密码)，存 settings `docsPublish:<collectionId>`；手动发布成功要播种指纹、取消发布要清空（否则下一轮重复推）。指纹不变跳过；推送失败**不存指纹**留待下次触发重试；401 清 docsServerToken 静默停（无存储密码可重登，需用户回发布弹窗重新登录）；孤儿发布行（集合已删）顺手 removePublish，deleteCollection 同时清指纹 key。全程静默无 toast。`test/docs_auto_sync_test.dart` 锁定。
- 文档页 [server/web/docs.html](../server/web/docs.html)：三栏 Postman 式（左导航树+搜索+scroll-spy，中详情，右每请求代码示例卡）；语言下拉全局联动，localStorage `pbDocsLang`。23 语言生成器是 [lib/snippet/snippet_gen.dart](../lib/snippet/snippet_gen.dart) 的 **JS 手工镜像** [server/web/docs_snippets.js](../server/web/docs_snippets.js)（`GET /assets/docs_snippets.js`，node 可 require 做双端 parity 对拍）——**改 Dart 生成器必须同步改 JS 版**，输入归一化（enabled 过滤/json pretty 2 空格/自动 Content-Type/formdata 不补）两边一致。gRPC 请求渲染 GrpcCallConfig 字段+流模式徽章，不出代码示例。`{{var}}` 高亮、JSON 语法高亮、密码门/404/空态齐全；改页面必须重新部署服务端（go:embed），且模板同时是 Flutter asset，app 内离线预览生效需重新构建安装。代码示例卡**默认收起**、可单请求展开/收起（2026-11-28 用户确认）：栏头 `»` 收起成 36px 细条（竖排「代码示例」，点击恢复，沿用客户端 rail 先例），≤1024 断点变横条；记住的是**展开**列表，localStorage `pbDocsSnipOpen:<docId>`（req-N 的 JSON 数组，无记录/空数组=全部收起；离线预览 docId 行被删，键落 `:preview`，模板 JS 引用 docId 必须 `typeof` 守卫；加载时顺带清掉首版旧键 `pbDocsSnipHidden:*`）。浏览器标签 favicon 走 `/logo.png`。布局可拖动调宽：侧栏右缘与每请求示例列间隙有 col-resize 手柄（pointer capture），宽度存 localStorage `pbDocsSidebarW`（clamp 200~480）/`pbDocsSnipW`（clamp 240~560，沿用客户端 snippet 栏先例），≤1024/≤960 断点隐藏手柄。正文按文件夹深度依次插 h1~h6 `.folder-heading`（顶层文件夹 h1、子文件夹 h2…，路径变化处插入，带 `folder-<n>` 锚点）；intro 标题是 `.intro-title` div 不占 h1。
- 本地预览（2026-11-28，不依赖服务端）[lib/publish/docs_preview.dart](../lib/publish/docs_preview.dart)：发布对话框「预览文档」按钮，pubspec assets **直接引用** `server/web/docs.html` + `docs_snippets.js`（Flutter assets 可跨目录，无需 go:embed 式拷贝），logo 转 data URI。生成 = 5 个精确锚点替换（snippets script 标签内联 / logo src / docId 行删除 / gate 密码门整块删除 / 尾部 bootstrap IIFE → `restoreSizes(); render(<json>)`）+ 注入数据前对模板骨架做 `/api/` 残留断言（业务 URL 本身可含 `/api/`，payload 最后经 `__PB_VIEW__` 占位符注入）；**改 docs.html 的启动块/gate/脚本/logo 引用必须同步改锚点**，锚点缺失显式报错，`test/docs_preview_test.dart` 用真实模板锁定。payload JSON 的 `<`/U+2028/U+2029 转义防 `</script>` 逃逸。产物覆盖写系统临时目录 `postbaby_preview_<collectionId>.html`，桌面三端 `open`/`cmd start`/`xdg-open` 开浏览器（web/移动端不支持），预览不做密码门。

## 交付流程（项目级授权，2026-11-28 用户明确）

每次任务完成后自动安装并重启运行，无需逐次询问：`flutter build macos --release` → 若有旧进程先 `pgrep -x postbaby` 找到 PID 精确 kill → `rm -rf /Applications/postbaby.app && cp -R build/macos/Build/Products/Release/postbaby.app /Applications/` → `open /Applications/postbaby.app` → `pgrep -x postbaby` 验证存活。

任务完成且验证通过后**自动 commit + push，无需逐次确认**（2026-11-28 用户明确的项目级授权，优先于全局「commit 逐次确认」规矩，只在本仓库生效）：只提交本轮范围内的改动（含本 instructions 的更新），显式列路径 add，不 `git add .`；message 沿用 `<版本号>: <中文描述>`（版本号取 pubspec.yaml）+ `Co-authored-by: Copilot <223556219+Copilot@users.noreply.github.com>` trailer。验证或构建失败不提交不 push；push 失败（远程领先需 rebase、冲突、hooks 拦截）停下报告，不 force push、不 amend。

## macOS 沙盒网络

macOS 两份 entitlements 必须含 `com.apple.security.network.client`（出站网络）：缺它时 release 包 Dart HTTP 全被沙盒拒（`SocketConnection failed, errno=1`，连本机代理都连不上），debug 因 Flutter 工具链临时注入 entitlement 而联网正常，**不能用 debug 验证联网功能**。2026-11-28 已修复（模板默认值曾缺失）。

## UI

两栏布局（集合列表 + 编辑器/响应，2026-11-28 应用户要求移除工作空间侧栏）+ 可关闭的最右代码示例栏：工作空间切换/新建/重命名/删除全部在顶栏 `_workspaceSwitcher` 的 PopupMenuButton 里（重命名/删除只作用于当前空间），导入 Postman 在集合栏标题旁图标按钮。编辑器（URL/名称/Body/Description/KV/gRPC message）只以请求 id 作 key，**禁止把 updateAt 放进 key**——防抖 500ms 落库会 bump updateAt，曾因此整棵 TextField 重建导致输入中途失焦（2026-11-28 修复，`test/editor_focus_test.dart` 锁定）。外部改动靠 `didUpdateWidget` 在**未聚焦**时刷新文本（`PbUrlField`/`_MonoArea` 比对 text、KvEditor 比对 entries JSON）；聚焦期间外部改动不覆盖输入框，本地继续编辑即本地赢。非法 JSON 期间靠 rawMessage/原文保真。URL 栏垂直居中（2026-11-28 修复）：`isCollapsed` 装饰器在 stretch 紧高度下**不居中**内容（顶对齐/溢出补偿上移），`textAlignVertical` 无效；`PbUrlField`（原 `_UrlField`，公开供测试）内部 `Center` 包裹 + 对称 vertical contentPadding 保证文本与方法按钮同水平中线，hint 度量须与输入 style 一致（mono+height 1.4）防空态跳动；`test/url_bar_align_test.dart` 锁定中心差 <1px。

环境切换与编辑分离（2026-11-28 用户确认）：顶栏 `{} 环境名 ▾ | ✎` 是**同一边框的分裂按钮**——左段 PopupMenuButton **只切换激活环境**（环境列表 + 「无环境」，当前项橙色高亮；child 走 InkWell 需外包 MouseRegion click），右段 30×30 InkWell 铅笔（tooltip 编辑环境变量）开 env_manager，中间 1px hairline 竖线；编辑不得拆成与右侧全局图标同级的独立按钮（用户明确分级要求）。弹窗内激活是**名称旁大号文字按钮**（未激活=outlined「激活」，已激活=tonal accentSoft「已激活」+ tooltip 点击取消激活，最小 88×32），与右侧删除图标物理分离——不得合并回右侧小图标与删除相邻（用户老误点删除）。名称字段固定 260 宽。变量搜索（2026-11-28 用户确认 KEY+VALUE）：表格上方 240 宽搜索框（沿用接口搜索先例：trim+小写包含、带清除钮），KvEditor `filterQuery` 只过滤**渲染行**，`_rows`/onChanged 始终全量（编辑语义不被搜索破坏）；过滤中隐藏尾随空行、框旁「匹配 N 条」；**0 匹配显示「添加「query」」按钮**（key 预填查询词、插入尾随空行前、搜索保留因新行命中）；切环境清空搜索。KvEditor 的 onChanged 在弹窗侧必须 setState（否则匹配计数不刷新）。环境名编辑**防抖 500ms 自动保存**（沿用编辑器先例，无需回车；名称控制器是 State 字段、仅切换选中时 `_syncNameField` 重置——每 build 新建控制器会被搜索等重建冲掉输入）；`_persist` 条件是 vars/name 任一 draft 非空（**旧版 vars==null 早退导致仅改名不落库，真实 bug 已修**）。`test/env_ui_test.dart` 锁定下拉纯切换、分裂按钮同容器、激活位置与 toggle、搜索过滤/清除/重置/0 匹配添加落库、改名防抖与重建不丢输入。

Header 预设（2026-11-28 用户确认：按工作空间各一份、同名覆盖·无则新增、只 Headers）：Headers 表右上 `Presets ▾`（`_presetsButton`，Postman 式），菜单首项 Manage Presets 开管理弹窗 [lib/ui/header_preset_dialog.dart](../lib/ui/header_preset_dialog.dart)，其余项为预设 KV（值可空，允许同 key 多条）。存储 settings `headerPresets:<ws>`（JSON `[{key,value}]`，仅本机不同步），编解码+应用纯函数 `HeaderPresets`（app_db.dart，KvEntry 旁）；**同名=键文本精确相等（区分大小写），多行同名只覆盖第一行**，覆盖时保留 description/secret 并强制 enabled=true，新增行默认启用；管理弹窗保存时丢弃空 key 行、key trim、value 原样。`deleteWorkspace` 清理该键；`test/header_presets_test.dart` 锁定以上语义。

集合折叠与右键菜单（2026-11-28）：集合头**整行**（chevron+文件夹+名称+计数+上下内边距）InkWell 点击折叠/展开，「+」「…」按钮放在 InkWell 内但各自吸收点击不触发折叠；头高 32+上 4/下 2，与请求行（36+2）节奏一致，不可再放大行距。状态存 settings `collectionCollapsed:<id>`（'true'/'false'，仅本机不同步），`_loadWorkspace` 恢复、`deleteCollection` 清理该键；wipeForRebuild 不清 settings 所以重建后折叠状态保留；搜索中强制展开。集合右键=「…」同款菜单+上移/下移（共享 `_collectionMenuItems`/`_onCollectionMenuAction`），接口行右键=上移/下移/复制/历史/删除；边界项菜单置灰，排序始终作用于完整兄弟序（搜索过滤不影响判定）。「…」用 `PbIconButton`+`_showCollectionMenu`（**不可用 PopupMenuButton**：其内部 IconButton 吃主题 minimumSize 44 会把整行撑高、加大集合间距，真实 bug）。`test/collection_row_test.dart` 锁定整行可点（含计数与内边距）与按钮不触发折叠。

拖动排序（2026-11-28）：集合栏是扁平 `ReorderableListView`（`_flatList` 把集合头/文件夹头/请求行展平成带 key 的 children，`buildDefaultDragHandles: false`），集合头与请求行包 `_reorderHandle`（桌面/Web 用 `ReorderableDragStartListener` 按住即拖，触屏用 Delayed 长按拖，避免与滚动冲突）；文件夹头不可拖；搜索中不挂拖拽监听。落点解析是纯函数 [lib/ui/list_reorder.dart](../lib/ui/list_reorder.dart) 的 `resolveListReorder`：gap 语义用可见 entries，目标下标用**完整**兄弟序（折叠隐藏的请求也占位，否则落点算错）；接口只允许同集合+同 folderPath 内排序，跨集合/跨文件夹落点返回 null 回弹；集合拖进别集合区块按方向落在其前/后。**Flutter 3.47 起 `onReorder` 已废弃，用 `onReorderItem`（newIndex 已扣除移除项，不要再 -1）**。已知局限：文件夹位置由其首个请求的 sortKey 派生，根级请求拖过文件夹区块会连带移动文件夹位置（路径派生模型的固有行为）。`test/list_reorder_test.dart` 锁定解析规则。

顶栏接口搜索（2026-11-28 用户确认口径：仅当前空间、名称+URL 不区分大小写包含匹配、过滤左侧列表）：搜索框在 `_workspaceSwitcher` 旁（`Expanded`+`Align(centerLeft)`+`ConstrainedBox` maxWidth 240），纯过滤函数 [lib/ui/request_search.dart](../lib/ui/request_search.dart)（`{{var}}` 保留原文可搜，查询 trim+toLowerCase）；过滤态无命中的集合整段隐藏，全部无命中显示「无匹配接口」；删除集合确认文案必须用全量条数（不能用过滤后的 items.length，曾差点引入）。不持久化、重启即清空。`test/request_search_test.dart` 锁定匹配语义。**顶栏布局坑**：搜索框不可用 `Flexible`(loose)+`Spacer`——loose flex 分到的份额被 maxWidth 240 截断后，未用完的份额不会回流给 Spacer，变成设置图标右侧的一大片留白（真实 bug）；改用单一 `Expanded` 包 `Align` 左对齐搜索框，右侧图标簇才能贴右。`test/topbar_layout_test.dart` 锁定宽/窄屏设置按钮贴右边缘。

代码示例栏（2026-11-28）：UI [lib/ui/code_snippet.dart](../lib/ui/code_snippet.dart)，纯生成器 [lib/snippet/snippet_gen.dart](../lib/snippet/snippet_gen.dart)（23 种语言注册表 `snippetLanguages`；`{{var}}` 保留原文不替换；json body pretty；json/raw/urlencoded 自动补 Content-Type、formdata 不补）。开关/语言持久化 settings `snippetOpen`/`snippetLang`（'true'/'false' 惯例，默认开 + curl，未知语言回退 curl）；关闭后顶栏设置旁 `</>` 按钮重开；窗宽 <760 不渲染；gRPC 请求显示不支持提示。**折叠**（2026-11-28 用户确认「收成右缘窄竖条」）：头部 `chevron_right` 按钮收成 36px 右缘窄竖条（竖排「代码示例」+ `chevron_left`，整条 InkWell 点击展开），展开恢复原拖宽；折叠态独立持久化 settings `snippetCollapsed`（默认 false），与 `snippetOpen` 正交（关闭=整面板含窄条隐藏）。栏宽默认窗宽 30%（240–340），左缘拖柄可调 240–560 并持久化 `paneWidth:snippet`；代码区长行**软换行**（每逻辑行独立 Row：行号列 + Expanded 文本，行号不随折行错位），无横向滚动。`test/snippet_gen_test.dart` 锁定 curl 输出形状（首行 `curl --location` 同行）与关闭持久化语义；`test/snippet_wrap_resize_test.dart` 锁定软换行/拖宽持久化/折叠展开（widget 测试拖柄要用 startGesture+两段 moveBy：首段过 touch slop 不计入 delta，`tester.drag` 会整体缩掉 slop 距离）。**widget 测试重建坑**：HomePage 自身不监听 state，靠 main.dart 的 PbApp 根组件 addListener→setState 重建；测试若只 pump `MaterialApp(home: HomePage)`，state.notifyListeners 不会触发重建（折叠/开关类断言必挂），必须 pump `PbApp(state: state)`；setState 驱动的拖宽不受影响。

视觉方案 A（2026-11-28 用户确认「中性底 + 橙信号」）：主色 Postman 橙 `#FF6C37` 只做信号（选中条、tab 下划线、发送按钮、变量高亮），大面积用中性底。列表栏 `paper` 底，主区是 `surface` 圆角卡（radiusMd + hairline 边框 + clip）；选中行 accentSoft 底 + 左 3px 橙条。集合树缩进竖线（VS Code 式，2026-11-28 用户要求）：`_indentGuides` 给 depth≥1 的行叠 1px `hairline` 竖线，x = 各级祖先箭头中心（`_indentOf(level)+7`，level 0 集合头基准 spaceSm），IgnorePointer 不挡点击、贯通整行含行距使跨行连续；行缩进统一走 `_indentOf`，`test/folder_indent_test.dart` 锁定缩进与竖线位置。全部颜色走 [lib/ui/theme.dart](../lib/ui/theme.dart) PbTokens，字号走常量（textMicro 10.5 / textCaption 11 / textSmall 12 / textBody 13 / textTitle 14 / textName 15 / textMono 12.5，monoLineHeight 1.75），不再散写裸字号。`MethodColors.of(method, brightness)` / `inkOn(method, background, brightness)` 双主题分色，`readableOn` 二分保证 4.5:1 —— `test/theme_contrast_test.dart` 锁定两主题全部文本/语法色对比度，改 token 必跑。`{{var}}` 高亮统一用 widgets.dart 的 `PbVarEditingController`（URL 栏与 KvEditor value 共用）；悬停变量 600ms 显示解析后的值走同文件 `PbVarHover`（URL 栏+全部 KvEditor 值格，含环境管理；值按发送语义 VarResolver 递归解析，未定义显示「name」未定义，secret 变量显示真实值——2026-11-28 用户拍板；obscure 的 secret 格不挂悬停；`test/var_hover_test.dart` 锁定）。响应代码区：`_codePane` 行号（SelectionContainer.disabled 不可选）+ JSON 高亮（[lib/ui/json_highlight.dart](../lib/ui/json_highlight.dart)，pretty 才可高亮，raw 纯文本），Pretty/Raw 是真实二态段控。

背景主题（2026-11-28 用户确认，移植 onenote 柔光几何图案）：六套主题（薰衣草紫/黛蓝/青瓷绿/暮橙/绯樱粉/墨灰）+「不使用」，**默认暮橙**（贴品牌橙）。数据 [lib/data/bg_theme.dart](../lib/data/bg_theme.dart)（`ShellBgTheme` 色相/饱和/亮度/seed + 12 种形状目录 + `sanitizeShellBgShapes` 保目录序去重），绘制 [lib/ui/shell_background.dart](../lib/ui/shell_background.dart)（`_Lcg` 确定性构图，暗色向 `#111113`、亮色向白按权重混色，`enabled` 过滤形状），状态 [lib/state/bg_state.dart](../lib/state/bg_state.dart)（`BgState` 独立 ChangeNotifier，**不塞进 AppState**，main.dart 构造 + PbApp 监听，HomePage/settings 接 `bg`）。三 settings 键 `bgTheme`/`bgScope`/`bgShapes`（仅本机不同步，非法值回退默认：theme→暮橙、scope→full、shapes→全部）。**scope 三档**：`full`（默认，含卡片全透出）/`pane`（集合栏+卡片间隙透出，卡片实色）/`empty`（仅未打开请求的空态卡片透出）；`BgState.listOpaque`/`detailOpaque`/`cardOpaque(requestOpen)` 三判定驱动 home_page 的 `_requestList` 底色、`_paneFill` 纸底包裹、`_panelCard` 卡片实色/透明。**Scaffold 底色恒 paper**（不可设透明，否则图案下露黑底——真实坑），图案 `Stack` 叠在 paper 之上、`IgnorePointer`+`RepaintBoundary` 点击穿透。设置页外观区（主题行下方）三行「背景主题/背景范围/图案形状」→ 选择弹窗，主题选项带 64×40 实景缩略图；形状全不选=素纸底。文字/图形对底对比度由 `test/shell_bg_test.dart` 锁定（≥4.5，改色板必跑），`test/bg_state_test.dart` 锁定落库/回退/透出判定，`test/settings_bg_test.dart` 锁定三档纸底包裹数（full 0 / pane 2 / empty 3）与设置交互。改混色权重/色相/seed 必须重跑对比度测试。

窗口记忆（2026-11-28 用户拍板「尺寸+位置+最大化；完全离屏回默认居中」）：[lib/state/window_prefs.dart](../lib/state/window_prefs.dart) —— `WindowPrefs` 纯函数（decode/encode/restoreBounds/defaultBounds，不碰 FFI 可单测）+ `WindowSession.init(db)` 启动恢复、监听 move/resize/最大化等事件防抖 500ms 写 settings `window:bounds`（JSON x/y/width/height）与 `window:maximized`（'true'/'false'），仅本机不同步（settings 本就不进 manifest）。最大化/全屏/最小化期间**不写 bounds**（保最后一次正常帧），最大化旗标照写；脏值/宽高≤0/与全部屏幕 workArea 零相交 → 默认 1280×820 居中（小屏工作区 90%），部分出屏原样保留。main.dart 先开 db 再初始化窗口；Window 句柄由顶层 `activeWindowSession` 持有，**不能像旧代码那样用完即 dispose**（事件监听依赖句柄存活）。`test/window_prefs_test.dart` 锁定解码/恢复判定；真实窗口路径 flutter test 测不到（FFI），改动后真机冒烟。

## Postman 迁移（2026-11-28 一次性完成）

用户 Postman 账号数据已全量迁入本机 mac 库（3 空间 guoguo/uki/waterfowl、57 集合、926 请求、9 环境；My Workspace 后被用户删除）。2026-11-28 第二轮重迁补上文件夹层级（552 条请求带 folderPath，同 id 幂等覆盖，顺带修复旧展平 sortKey 重复）。工具与原始导出留在会话 `90669f1d-434f-4cad-87ff-acbebc14189b/files/`（fetch_postman.py + postman_export/ + migrate_postman.dart + url_prefix_fix.dart + postbaby_backup*.sqlite）。可复用事实：
- URL 前缀批处理（2026-11-28，用户确认 http/https 都替换）：926 条请求 url 统一 `{{http://}}` 前缀（842 无前缀直加、78 http:// 与 5 https:// 硬编码替换、1 已带跳过）；**https 硬编码替换后实际 scheme 跟随 globals `http://` 变量值**（globals 已有 key `http://` value `http://`）。走 `db.saveRequest` 收口记 925 条历史（可回滚），备份 postbaby_backup_pre_urlfix.sqlite。

- Postman API key 在 `~/Downloads/postman-key`（PMAK-，别回显）；`GET /globals` 是 404（公开 API 无 globals 端点）；空间列表可能含已删集合（拉取按 404 跳过）。
- 迁移 id 用 uuidv5(URL ns, 'postbaby-migrate:<kind>:<postmanId>')，重跑幂等；写入走 applyRemote*（与 UI 导入同链路）。
- **`flutter test <仓库外路径.dart>` 可直接跑纯 Dart main()**（import package:postbaby/* 正常解析，"No tests ran" 属正常退出 0），一次性工具不用进仓库；flutter 命令必须带镜像 env。
- 应用库真实路径 `~/Library/Containers/com.afret0.postbaby/Data/Documents/postbaby.sqlite`（sandbox 容器）；**SQL 列名是 snake_case**（workspace_id/collection_id/body_mode），drift Dart 侧才是 camelCase。直写库前先 `.backup`、pgrep -x postbaby 精确 kill、写完 open 重开。
- 源数据本身有 2 条非法 JSON body（GetWhiteBlackList 尾部 ¢、guild 移除成员 {"uid":}），按原文保真迁移，勿"修复"。

## ⌘, 打开设置（2026-11-28，全局规矩 flutter-keyboard-shortcuts 标配）

`lib/main.dart` MaterialApp.builder 外层 `CallbackShortcuts` + 专用 FocusNode（仅原生桌面注册，mac=meta / win·linux=control，`includeRepeats: false`）→ `_openSettingsShortcut`：根导航 `pbNavigatorKey` 用 **`popUntil((r){top ??= r; return true;})` 只读探最上层路由**（`overlay.context` 在 Overlay 层、`ModalRoute.of` 拿不到页面路由，别用），最上层非 PageRoute（弹窗/设置已开）跳过不叠开；设置入口统一 `routeSettings: RouteSettings(name: 'settings')`（`showSettings` 带可选参）。**模板 MainMenu.xib 的 Preferences… 必须删掉 `keyEquivalent=","`（2026-11-28 真机实测纠正旧结论）**：即使无 action（禁用态），AppKit 主菜单仍在 `performKeyEquivalent` 阶段先于 Flutter 吞掉 ⌘,，框架层 CallbackShortcuts 收不到——移除 keyEquivalent 后真机 ⌘, 才打开设置窗；别接 action。回归 `test/settings_shortcut_test.dart`（6 例：首启即按/不叠加/Ctrl 不触发/按钮打开后互斥/关后重开/其它弹窗盖着不开）。

## mac 注入式编辑键（Raycast 剪贴板，2026-11-28，默认六键）

Raycast 等剪贴板管理器 CGEvent 注入的 ⌘V/⌘A/⌘C/⌘X/⌘Z/⇧⌘Z 只把 Command 挂在 keyDown flags、前面没有 flagsChanged（engine #184571），Flutter 丢修饰键后打进裸字母（密码框粘不进）。修复沿用 onenote 先例并扩到六键（全局规矩 flutter-clipboard-paste-copy：新 mac 项目默认装）：`macos/Runner/MainFlutterWindow.swift` 的 flags-only local monitor（flagsChanged 维护 commandSeen；注入形状 down+up 两半都吞，⇧⌘Z=redo）→ MethodChannel `postbaby/synthetic_paste` → `lib/synthetic_paste.dart` 对 `focusManager.primaryFocus` 派发 Paste/SelectAll/CopySelectionTextIntent（cut 用 `.cut` 构造，SDK 无独立 Cut 意图）/Undo/RedoTextIntent；物理按键原路放行。`test/synthetic_paste_test.dart` 锁定六键（含 obscureText 密码框；undo/redo 测试要 600ms pump 跨过 UndoHistory 节流）。真机验证坑：**NSLog 不落 unified log（log show 查不到）**，要直接跑 `Contents/MacOS/postbaby` 重定向 stderr 抓取；CGEvent postToPid 复现注入形状时 app 必须前台（先 `open -a` 再发，脚本里核对 frontmostApplication）。

## logo 与图标

像素风 L1「纸飞机+闪电」（2026-11-28 用户确认）。唯一真源 `assets/logo_source.png`（1254×1254，入 git、**不进 bundle**）；`assets/logo.png`（512 圆角透明）是应用内品牌图，pubspec assets 已收录。换图后跑 `~/.copilot/tools/mongoenv/bin/python tool/gen_icons.py` 一次重生成五端图标（mac appiconset / web favicon+icons / android mipmap / windows ico），全程 NEAREST 重采样，mac 用 Big Sur 824/r185 网格；脚本自检「artwork bbox 覆盖 ≥0.77」（是轮廓外接框占画布比例，**不是亮像素占比**）+ 四角透明 + maskable 不透明。换 logo 时 web/index.html 的 `favicon.png?v=` 版本号要同步 +1，否则浏览器缓存旧图标。