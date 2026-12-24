# MAuth patch kit（与上游同步的安全带）

MAuth 是 [ente/ente](https://github.com/ente/ente) 的安卓 arm64 重打包版：
包名 `cn.mabey.mauth`、显示名 `MAuth`、独立自签名，并且**只在本机跑**——
除了用户自己填的 WebDAV 服务器，App 不向任何地址发请求。

为了在 `Sync fork` / 合并上游时不丢功能，所有改动都不写成 `.patch`，而是写成
**锚点规则**，放在 `mauth_edits.py` 里。

## 四条命令

```bash
python3 mauth/mauth_edits.py --verify     # 逐条体检；缺一条就报规则 id，退出码 1
python3 mauth/mauth_edits.py --apply      # 把缺的补上（幂等，跑两遍没变化）
python3 mauth/mauth_edits.py --diff       # 只看会改什么
python3 mauth/check_local_only.py         # 断言“改动真的生效”，并列出残留 URL 字面量
```

`build-android-mauth.yml` 在编译前依次跑 `--verify` 和 `check_local_only.py`：
前者证明改动在，后者证明改动**有效**。上游把锚点挪走了、或把链接打开挪进另一个
helper 里，构建都会当场失败，不会产出一个“功能静默消失”的包。

## 规则覆盖了什么

共 **48 条规则 / 17 个上游文件**（`import-*` 是插入 import 的独立规则，按字母序插，避免 `directives_ordering`）。

| 组 | 规则 | 作用 |
|---|---|---|
| 启动 | `bootstrap-step` | 在 `Network.init` 之后插 `mauthBootstrap()`（自动进入离线模式 + 装出站守卫） |
| 出站 | `sentry-off`、`update-off`、`icons-cache-off`、`icons-pref-off`、`general-icons-toggle` | 关崩溃上报、关更新检查、关远程图标（连设置里的开关一起藏） |
| 路由 | `route-home` | 离线密钥就绪就直接进首页，登录引导页不可达（文件保留） |
| 设置 | `settings-account-item`、`settings-signin-banner`、`search-account`、`search-signin` | 摘掉账号 / 退出 / 登录横幅 / 搜索里的登录项 |
| 外链 | `settings-engagement`、`settings-more-from-ente`、`settings-developer`、`settings-support`、`search-merchandise`、`search-rateus`、`search-support` | 摘掉评价、推广、开发者端点、帮助、商店条目 |
| 版本 | `settings-about-version` | 「关于」整块换成只读版本行 `MauthVersionItem`（无点击、无箭头、不检查更新） |
| 备份 | `html-csp`、`html-footer-images`、`html-footer-address` | 导出的 HTML 不再引用 `email-assets.ente.com`（CSP 的 `img-src` 一起收） |
| 分享 | `share-link-off` | 关掉整个分享弹窗（链接会经 `auth.ente.com` 把码交给官方站点） |
| 入口 | `data-webdav-entry` | 设置 → 数据 增加 WebDAV 备份（不带副标题） |
| 备份流程 | `export-sink-hook`、`decrypt-public` | 扫脸之后先问 queue 里有没有 sink：有就交给 WebDAV，没有才走分享；恢复要用的解密函数由 private 改 public 复用 |
| 安装身份 | `gradle-app-id`、`gradle-flavor-suffix`、`gradle-abi-filters`、`manifest-label` | 包名 `cn.mabey.mauth`、去掉 `.independent` 后缀、去掉手写 `abiFilters`（否则 `--split-per-abi` 不生效）、两处显示名 |
| API 身份 | `network-normalize` | 启动自检前把 `cn.mabey.*` 归一化回 `io.ente.auth`（r2 崩溃修复，必须留在这条断言之前） |
| 外链总闸 | `platform-util-import`、`platform-util-noop` | `PlatformUtil.openUrlInBrowser` 在本地版直接 return，一处掐死所有残留链接 |

新增文件（不需要补丁，永远不冲突）：

```
mobile/apps/auth/lib/plugins/mauth_plugin.dart            # 开关 + 离线引导 + 出站守卫
mobile/apps/auth/lib/plugins/mauth_version_item.dart      # 只读版本行（FutureBuilder<PackageInfo>）
mobile/apps/auth/lib/plugins/webdav_backup/
    strings.dart          # 中英文案（不碰 ARB）
    webdav_config.dart    # 配置存储（密码进 Keystore）
    webdav_client.dart    # OPTIONS/PROPFIND/MKCOL/PUT/GET/DELETE
    backup_payload.dart    # 上传载体 + MIME 映射（不再自建 payload）
    export_sink.dart       # 导出接管点：扫脸之后把内容交给 WebDAV
    restore_service.dart   # 内容嗅探 → 复用上游导入流程
    webdav_backup.dart     # 服务层
    webdav_backup_page.dart
```

## 上游同步流程

`.github/workflows/mauth-sync.yml`（手动触发）：

1. fetch `ente/ente`，merge 进 `main`；
2. 冲突只允许出现在 `MAUTH_OWNED` 列的那 17 个文件上 —— 直接取上游版本；
3. `mauth_edits.py --apply` 把 MAuth 改动贴回去，`--verify` 必须全绿；
4. 有变化才提交推送；`--verify` 挂了就停在那里，仓库保持同步前状态。

真遇到“锚点没了但脚本没报”的情况（比如上游把整段逻辑重写），按 `--verify` 报的
规则 id 到对应文件里手工找等价位置，改 `mauth_edits.py` 的锚点即可，不用碰 APK 代码。

## 安装身份与 API 身份（两条不同的线）

| 用途 | 值 | 位置 |
|---|---|---|
| 装到手机上的身份（applicationId / 显示名） | `cn.mabey.mauth` / `MAuth` | `build.gradle`、`AndroidManifest.xml` |
| 请求里上报的客户端身份（`X-Client-Package`） | `io.ente.auth`（取自 `EnteAppIdentity.clientPackageName`） | `network.dart` 归一化 |
| JNI / Kotlin 包名（`namespace`） | 保持 `io.ente.auth`，不动 | `build.gradle` |

三条以前要靠人工重贴的改动（`applicationId`、两处 `label`、包名归一化）现在都在规则集里。
`build.gradle` → `build.gradle.kts` 的迁移是已知的未覆盖项：上游若换文件，
`--verify` 会报 `gradle-*` 规则锚点缺失并停止构建，按新语法补一条 `Replace` 即可。

## 出站清单（为什么要这些门禁）

| 来源 | 行为 | 现在 |
|---|---|---|
| `core/constants.dart` 的 `sentryDSN` | 崩溃上报 `sentry.ente.io` | Dsn 传 null，链路不初始化 |
| `update_service.dart` | 启动查 `ente.com/release-info/...` | `shouldUpdate()` 直接 false |
| `remote_icon_service.dart` | 按域名下载网站图标 | getter 恒 false + `open()` 早退 |
| 账号 / 同步 / passkey | 需登录态 | 无账号，且不能登录 |
| `PlatformUtil.openUrlInBrowser`（评价 / FAQ / 更新日志 / GitHub / 商店 / releases） | 起系统 Intent 打开浏览器 | 本地版首行 return，一个入口全掐 |
| `Network` 上任何漏网请求 | — | `MauthEgressGuard` 拦下并写日志 `blocked egress <host>` |
| WebDAV 备份（用户自填服务器） | 唯一的合法出站 | 自己持有独立 `Dio`，不挂守卫、不带任何业务头 |

排查方法：`adb logcat` 或 App 日志里搜 `blocked egress`，一次正常使用应当为 0 条。
