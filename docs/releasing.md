# ScreenBridge releases · 发布指南

A release is a tag on an audited commit. GitHub hosts the downloads. Cloudflare Pages serves the website and a static version file. No update server or Worker is required.

每次发布使用一个经过验证的 Git 标签。GitHub Releases 托管通用安装包，源码由 GitHub 根据标签自动打包，Cloudflare Pages 提供静态网页和版本文件，无需部署更新服务器或 Worker。

## Local checks · 本地检查

On a Mac with full Xcode and Homebrew OpenSSL 3, run `bash scripts/preflight.sh` while developing. The privacy scan covers the Git index. Stage new files before relying on it. For a release, update both lines of `VERSION` (version and increasing build number), the changelog and both READMEs. Commit the changes and run `bash scripts/preflight.sh --release`. It tests a temporary local clone and discards its build output. Neither command installs the app or publishes a release.

开发时选用完整 Xcode，安装 Homebrew 的 OpenSSL 3，运行 `bash scripts/preflight.sh`。隐私扫描检查 Git 暂存区，新增文件需先暂存才能被检查。发布前更新 `VERSION` 的版本号和递增构建号、更新记录和双语 README。提交后在干净的工作区运行 `bash scripts/preflight.sh --release`。脚本在临时本地副本里演练，退出时清理产物。两种模式均不会安装应用或发版。

To keep the output for inspection, run these steps in a clean checkout. 如需保留构建产物，在干净的工作区分步运行以下命令。

```sh
python3 scripts/check-privacy.py
python3 .github/tests/test-retry.py
python3 scripts/check-crossing.py
swift test
python3 scripts/test-appcast.py --tool "${SWIFTPM_BUILD_DIR:-.build}/artifacts/swift-app-services-sparkle/Sparkle/bin/sign_update"
python3 scripts/test-site.py
python3 scripts/test-appcast.py --verify-only
python3 .github/tests/test-release.py
SCREENBRIDGE_SIGN_IDENTITY=- bash scripts/build-app.sh --universal
SCREENBRIDGE_SIGN_IDENTITY=- bash scripts/build-app.sh --dev --universal
bash scripts/test-install.sh --dev
bash scripts/package-release.sh "v$(head -1 VERSION)"
python3 -I scripts/test-release-signing.py --directory dist/release
```

- `dist/site/` is a local preview with offline downloads and no indexing. Open both languages and test the two ZIPs. Use a fresh directory when testing an archive.
- Only the universal ZIP in `dist/release/` goes into GitHub Release assets. Keep the local source ZIP for offline previews and `SHA256SUMS` for pipeline checks. GitHub provides its own source archives for each tag.
- A build without Git history or with uncommitted changes cannot be packaged by the release script. Rebuild after changing commits.
- Verify first launch on a separate Mac, Accessibility approval, upgrades from the previous version, calibration, undo, unplugging and reconnecting displays. The test installer simulates opening the app. It cannot establish that a downloaded app will pass Gatekeeper.

本地预览在 `dist/site/`，其中两个下载链接均指向本地文件。GitHub Release 只上传 `dist/release/` 里的通用安装包。自制源码包用于离线预览，`SHA256SUMS` 用于内部校验。官网的源码下载指向 GitHub 按标签自动生成的压缩包。制作正式发布包需要干净的 Git 检出，切换提交后要重新构建。另用一台 Mac 检查浏览器下载后的首次启动、辅助功能授权、旧版升级、校准、撤销和热插拔。安装脚本的模拟测试不能代替 Gatekeeper 检查。

On macOS 14 or later, run `syspolicy_check distribution dist/ScreenBridge.app` on the release build. Local ad hoc builds and self-signed releases do not pass distribution assessment. Keep the warning visible. For standard distribution, follow [Apple’s signing and notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) and retest the downloaded ZIP.

在 macOS 14 或更高版本运行 `syspolicy_check distribution dist/ScreenBridge.app` 检查发布包。本地临时签名版本和正式自签名版本都无法通过分发检查，请保留下载警告。面向普通用户分发前，按 [Apple 的说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) 完成签名和公证，再测试实际下载的 ZIP。

## Update checks · 更新检查

Use a higher stable `X.Y.Z` for every published fix. The app compares those three numbers, ignoring the build number. Only a matching `--release` with `--base-url` generates `appcast.json`. The app fetches this file from `https://screenbridge.nicelittle.app/appcast.json` without redirects. The feed only supplies a version. The app only checks for updates when the build’s repository (`GITHUB_REPOSITORY`, locally `fangbinwei/ScreenBridge`) matches the release source in `UpdateChecker.swift`. For a fork, change both the endpoint and repository in that file and set `GITHUB_REPOSITORY` when building locally. Pages checks both values before upload and verifies a direct HTTP 200 with the exact feed after upload. A failed post-deployment check does not roll back the deployment.

每次发布修复都要提高正式版本号 `X.Y.Z`。应用比较这三个数字，只改构建号不会触发提醒。只有同时提供匹配的 `--release` 和 `--base-url` 才生成 `appcast.json`。应用从官网根目录直接读取版本文件，不跟随重定向。文件只提供版本号。构建时写入的仓库名（CI 使用 `GITHUB_REPOSITORY`，本地默认为 `fangbinwei/ScreenBridge`）必须与 `UpdateChecker.swift` 中的仓库一致，应用才会检查更新。分发自己的分支时，请同时修改该文件内的版本文件地址与仓库名，本地构建也需设置 `GITHUB_REPOSITORY`。Pages 上传前会核对两项配置，上传后会检查官网是否直接返回 HTTP 200 和本次生成的版本文件。上线后检查失败不会自动回退部署。

**v0.6.6 and later** — Both manual and automatic checks query `GET /repos/fangbinwei/ScreenBridge/releases/latest` anonymously on `api.github.com`. Test both paths with fixtures. A stable tag ends the lookup unless it predates a newer cached offer. Stale responses must not clear an update notification. On failure, try the website’s `appcast.json` once unless offline, cancelled or asked to authenticate, including by a proxy. Either source can offer an update for review. Automatic checks remain opt-in and run every 24 hours, with a one-hour retry after a failed check.

**v0.6.6 及以上版本**　手动和自动检查都先匿名请求上面的 GitHub 最新正式版接口。用模拟响应分别验证两个渠道。如果正式版标签早于已缓存的可用版本，改查官网，保留已有的更新提醒。其余有效正式版标签可直接使用。请求失败时改查一次官网的 `appcast.json`，断网、取消或需要身份验证（包括代理认证）时跳过。两个渠道查到新版后，用户都可点「查看更新…」。自动检查仍默认关闭，开启后每 24 小时检查一次，失败后约一小时重试。

Keep both website feeds available for older clients. In v0.6.5, automatic checks only use the website. A manual check can fall back to a GitHub link, but in-app updates still require the website.

请保留官网的两份更新文件，供旧客户端使用。v0.6.5 自动检查只访问官网。手动检查失败时可通过 GitHub 提供发布页链接，应用内更新仍需访问官网。

### Signed updates · 更新签名

Local signature tests use Homebrew’s `openssl@3` on macOS. Pages verification runs with OpenSSL 3 on Ubuntu. Run `python3 scripts/test-appcast.py --verify-only` to test the verifier without Sparkle.

macOS 本地验签测试需要通过 Homebrew 安装的 `openssl@3`，Pages 工作流使用 Ubuntu 自带的 OpenSSL 3。上面的独立验签命令无需安装 Sparkle。

Starting with 0.6.0, also increment the build number on every release. The opt-in smoke test `python3 scripts/test-upgrade.py --sparkle-dir "${SWIFTPM_BUILD_DIR:-.build}/artifacts/swift-app-services-sparkle/Sparkle"` runs on a logged-in Mac. It updates a disposable app against a signed loopback feed. It cannot test an actual user's Accessibility grant.

从 0.6.0 开始，每次发版还需增加构建号。登录 Mac 桌面后，可运行上面的升级测试命令。测试通过本机临时服务和一次性密钥升级测试应用，不会验证真实用户的辅助功能权限。

Keep the Sparkle private key in Keychain with a secure backup. Only the public key belongs in `Resources/SparklePublicKey.txt`. Restrict the GitHub environment `release-signing` to protected release tags matching `v*.*.*`. Store the matching base64 seed as its `SPARKLE_PRIVATE_KEY` environment secret. Never expose it to branch or pull request builds. If the key is lost, plan a manual upgrade. Do not silently replace the public key.

用钥匙串保管 Sparkle 私钥并安全备份。仓库仅保存公钥。GitHub 的 `release-signing` 环境只允许受保护的 `v*.*.*` 标签使用，私钥以 Base64 格式保存在该环境的 `SPARKLE_PRIVATE_KEY` 中，普通分支和 PR 均不使用它。密钥丢失时需要安排手动升级。

The tag workflow signs the universal ZIP and `appcast.xml` with the pinned Sparkle tool. The release notes include the Base64-encoded XML in an HTML comment. No separate XML asset is needed. **Preserve the `screenbridge-appcast-v1` comment when editing release notes.** Pages verifies the feed and the downloaded ZIP against the pinned public key before deploying the XML unchanged alongside the JSON file. Missing, duplicate or invalid metadata stops deployment. Releases v0.6.0 through v0.6.2 still use their original XML attachment. Keep those assets available.

标签工作流用固定版本的 Sparkle 工具签署安装包和 `appcast.xml`。发布说明中的 HTML 注释保存一份 Base64 编码的签名清单，无需额外上传 XML 附件。**编辑发布说明时请保留 `screenbridge-appcast-v1` 注释。** Pages 先用固定公钥校验清单和下载的安装包，再将原始 XML 和 JSON 一起部署。清单缺失、重复或无效时，部署会中止。v0.6.0 至 v0.6.2 仍从原有附件读取清单，请保留旧版文件。

For v0.6.6 and later, test **Review Update…** with the website unreachable. ScreenBridge serves the signed XML from the release notes to Sparkle temporarily on `127.0.0.1`. Check that the listener closes after the update session. Test the website fallback with the GitHub API unavailable. Both paths require a signed feed matching the expected version, a higher build number and the exact GitHub Releases URL for the universal ZIP. Confirm that Sparkle waits for approval before downloading and verifies the ZIP before extraction.

验收 v0.6.6 及以上版本时，先在官网不可达的情况下点「查看更新…」。应用会通过 `127.0.0.1` 临时将发布说明中的签名清单提供给 Sparkle。确认更新会话结束后不再监听。再模拟 GitHub API 不可用，验证官网备用渠道。两个渠道都要求清单签名有效、版本匹配、构建号递增，且通用 ZIP 的下载地址与 GitHub Releases 的固定地址完全一致。确认 Sparkle 在用户同意后才下载，并在解压前验证安装包签名。

## App signing · 应用签名

From 0.6.2 onward the public ZIP uses a dedicated, long-lived self-signed identity. Keep the app identifier and certificate stable. A change from ad hoc signing, a new certificate or a macOS policy change can require users to grant Accessibility access again. Self-signing does not provide Developer ID trust or Apple notarization. Users should never install or trust the certificate.

从 0.6.2 起，正式安装包使用专用的长期自签名证书。请保持应用标识和证书稳定。首次从临时签名迁移、换证或 macOS 策略变化时，用户可能需要重新授权辅助功能。自签名无法获得 Developer ID 信任或 Apple 公证，用户无需安装或信任证书。

- Keep a recoverable backup outside the repository. Pin the SHA-256 fingerprint of the DER leaf in `Resources/ReleaseSigning.sha256`. Never reuse the Dev identity.
- In `release-signing`, store the single-line Base64 encoding of the password-protected PKCS#12 as `SCREENBRIDGE_SIGNING_P12` and its password as `SCREENBRIDGE_SIGNING_PASSWORD`. Use a code-signing certificate compatible with macOS system OpenSSL and a single-line password. Restrict creation of release tags to the owner, prevent tag changes and deletions, and restrict the environment to tags matching `v*.*.*`.
- Branch and PR checks use disposable credentials on a copy. On an owner-pushed tag, the signing job verifies the commit and archives, signs the outer app in a temporary keychain, repacks it, then checks both architectures and the designated requirement. Only then does a separate step sign the ZIP and feed with Sparkle. A missing or mismatched identity blocks release.
- For public verification, check out the published tag and put the universal ZIP and its matching signed feed in a fresh directory. For the current version, fetch the feed from the site. Use the two commands below on macOS. In CI the stricter `--verify` mode of `sign-release.py` also requires the internal source ZIP and checksums.

在仓库外安全备份签名身份，只将证书 DER 的 SHA-256 指纹写入上述文件。正式版与 Dev 使用不同的签名身份。请在受保护的 `release-signing` 环境中分别保存带密码的 PKCS#12 文件的单行 Base64 编码和单行密码，只允许仓库所有者创建正式标签，禁止改写和删除标签。普通分支和 PR 仅用一次性证书验证副本。正式任务先校验提交和压缩包，在临时钥匙串中为应用签名，重新打包并核验两种架构的证书和身份要求。下一步才用独立的 Sparkle 密钥给最终 ZIP 和更新清单签名。证书缺失或不匹配会中止发布。验收时检出对应的发布标签，把通用安装包和同版本的签名清单放入新目录。官网提供当前版本的清单。在 macOS 上运行以下命令。CI 仍用 `sign-release.py --verify` 额外检查内部源码包和校验和。

```sh
python3 -I scripts/sign-release.py --verify-download --directory dist/download
python3 -I scripts/sign-appcast.py --verify --directory dist/download
```

## GitHub

Enable private vulnerability reporting and protect release tags. Check the repository's visibility, default branch and workflow permissions. Branch pushes, pull requests and manual **Build and release** runs only verify. **Pushing a matching vX.Y.Z tag triggers a real release** after tests pass. Tag the intended main commit. The dedicated publish job needs contents write permission. State the lack of notarization in the release notes and keep the website warning until the signing process changes.

开启私密漏洞报告，保护发布标签，核对仓库可见性、默认分支和工作流权限。推送分支、提交 PR 或手动运行 Build and release 仅执行验证。**推送与 VERSION 一致的 vX.Y.Z 标签会在测试通过后正式发版。** 请对计划发布的 main 提交打标签。仅发布任务需要写入内容权限。正式版使用自签名证书，未经 Apple 公证，需保留发版及官网提示。

### CI checks and macOS availability · CI 检查与构建机分配

| Trigger · 触发条件 | What runs · 检查内容 |
| --- | --- |
| Branch push, including `main` · 分支推送 | Linux checks for privacy, the website, update verification and workflow behavior · 在 Linux 检查隐私、官网、更新验签和 CI 规则 |
| Pull request · 拉取请求 | The same checks, plus Mac mapping and Swift tests for changes outside docs and the website · 涉及应用等改动时，额外在 Mac 上检查指针映射并运行 Swift 测试 |
| Manual **Build and release** · 手动运行 | Full Mac rehearsal on the selected host, with disposable keys · 在指定机型上用临时密钥演练完整构建 |
| Version tag push · 正式标签推送 | Full checks, then isolated signing, publication and website deployment in the official repository · 正式仓库完整检查通过后，独立签名、发布并部署官网 |

If a Mac job cannot finish, a read-only check inspects its job record and annotations. A job with no runner, no steps and GitHub’s explicit capacity error gets one backup in the same run. Automatic builds switch to Apple silicon. Manual runs keep the selected host. Verification and signing can each use one backup. A started job, a failed test, a signing error or a deployment failure requires investigation. Publishing requires the signing job’s explicit completion signal.

若 Mac 任务未完成，只读检查会核对该次任务及错误记录。仅当未分配机器、未执行任何步骤，且 GitHub 明确报告未能分配托管构建机时，才在同一次运行中启用备用任务。自动构建改用 Apple 芯片，手动演练保留指定机型。构建和签名各最多重试一次。已经开始运行的任务、测试或签名错误以及部署失败均不自动重试。发布必须收到签名成功的明确标记。

Check the original job and the final result in Actions if you receive a failure notification. The workflow does not change email preferences. 收到失败通知时，请在 Actions 中查看原任务的报错和整次运行的最终结果。此流程不更改邮件偏好。

## Cloudflare Pages

Use one [Direct Upload project](https://developers.cloudflare.com/pages/get-started/direct-upload/) with production branch `main`. The workflow supplies prebuilt output. Do not enable a second Git-based deploy. Configure the following only on the publishing repository.

在 Cloudflare Pages 新建一个 Direct Upload 项目，生产分支选 `main`。工作流会上传已构建的网站，无需另外接入 Git 自动部署。以下配置仅用于发布仓库。

| Location · 位置 | Name | Value · 内容 |
| --- | --- | --- |
| GitHub repository variable | `CLOUDFLARE_PAGES_PROJECT` | Exact Pages project name. Leave unset to skip deployment. 留空则跳过部署。 |
| GitHub environment `cloudflare-pages` variable | `PUBLIC_SITE_URL` | `https://screenbridge.nicelittle.app/` |
| Same environment variables | `GOOGLE_SITE_VERIFICATION`, `BING_SITE_VERIFICATION` | Optional public verification codes from the HTML tag's content attribute. 可选，填写站点验证元标记中公开的 content 值。 |
| Same environment variable | `INDEXNOW_KEY` | Optional public IndexNow proof. Keep `/verify-indexnow.txt` available after submitting URLs with that key location. 可选，发布时保留 IndexNow 用于验证站点归属的公开文件。 |
| Same environment secret | `CLOUDFLARE_ACCOUNT_ID` | Cloudflare account ID · 账户 ID |
| Same environment secret | `CLOUDFLARE_API_TOKEN` | Pages Edit for that account only. No DNS permission. 仅限该账户的 Pages 编辑权限，无需 DNS 权限。 |

Allow only release tags (`v*`) and the `main` branch in the Pages environment. Keep credentials in environment secrets. Restrict tag creation to the owner and block tag updates and deletions. A push to `main` runs checks only.

For a website-only update, the repository owner can run **Actions → Cloudflare Pages → Run workflow** on `main`. The workflow uses the latest published release for downloads and the update feed, even if `main` has a newer `VERSION`. It checks the release assets and rejects stale runs. To retry an app release deployment, select its tag while it is still the latest release.

Pages 环境只允许发布标签（`v*`）和 `main` 分支使用。凭据保存在环境 Secrets 中。仅允许仓库所有者创建发布标签，并禁止修改和删除。推送到 `main` 只会运行检查。

单独更新官网时，仓库所有者在 **Actions → Cloudflare Pages → Run workflow** 中选择 `main`。即使主分支已提高 `VERSION`，下载链接和更新提示仍使用 GitHub 最新正式版。工作流会核对发布文件，并拒绝过期的部署。要重试应用发版时的部署，请在该版本仍是最新正式版时选择对应标签。

For local previews, replace the example repository and URL. Omit `--release` for a source-only site before the first release. Use the production domain once the [custom domain](https://developers.cloudflare.com/pages/configuration/custom-domains/) has been associated in Pages. Check existing DNS before making changes.

本地演练时替换示例仓库和地址。去掉 `--release` 即可预览只提供源码的页面。绑定前先核对 DNS，通过 Pages 自定义域名入口添加地址，确认生效后再使用正式域名。

```sh
python3 scripts/render-site.py --repository fangbinwei/ScreenBridge \
  --base-url https://screenbridge.nicelittle.app/ --release "v$(head -1 VERSION)" --output dist/pages
```

Verify the language and canonical links, the universal ZIP, the source link and both feeds after deployment. Compare the live feed with the generated one using `curl -fsS -A ScreenBridge https://screenbridge.nicelittle.app/appcast.json | cmp - dist/pages/appcast.json`. Confirm that the JSON version, signed XML item and latest stable GitHub tag agree. Check for updates from an older build. If needed, revert the Pages deployment and publish a corrected release with a higher version and build number. Keep previous release assets available.

部署后核对规范网址、语言切换、通用安装包、源码链接和两份更新清单。用上面的命令核对线上版本文件，确认 JSON 版本号、签名 XML 中的版本及 GitHub 最新正式版标签一致，再从旧版应用手动检查更新。如有问题，回退 Pages 部署，使用更高版本号和构建号发布修复版，并保留旧版下载。

## Site metrics · 官网数据

Enable Web Analytics once in the Pages project's Metrics tab. Pages adds the script on deployment. Check the live HTML for exactly one beacon. Keep the template and the app free of tracking code. Use Search Console for queries, clicks and indexing. The sitemap contains only the two localized homepages.

在 Pages 项目的「指标」中启用 Web Analytics，下次部署时会自动插入脚本。核对线上 HTML 中只有一份统计脚本，模板和应用无需添加埋点。在 Google Search Console 查看搜索词、点击和收录状态。站点地图只列出两个语言版本的主页。

Compare views of `/en/install` and `/zh-Hans/install` with views of `/` and `/zh-Hans/` over the same period. Direct visits, reloads and blocked scripts affect this estimate. Check GitHub's cumulative `universal.zip` download count separately. It covers all sources, including repeat downloads. Neither metric counts completed installs.

在同一时间段内，对照两个安装说明页和中英文首页的浏览量，估算下载意向。直接访问、刷新、拦截统计脚本都会影响结果。GitHub 的 `universal.zip` 累计下载次数另计，包含其他渠道和重复下载。两项数据都无法确认实际安装量。
