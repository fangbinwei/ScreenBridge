# ScreenBridge releases · 发布指南

A release is a tag on an audited commit. GitHub hosts the downloads. Cloudflare Pages serves the HTML, sitemap and robots.txt. The app itself stays offline.

每次发布使用一个经过验证的 Git 标签。安装包和源码压缩包由 GitHub Releases 托管，Cloudflare Pages 只提供静态网页、站点地图和 robots.txt。应用本身离线运行。

## Local checks · 本地检查

Use a clean Git checkout with full Xcode selected. The first line of `VERSION` is the three-part release version. The second is the increasing build number. Update both, the changelog and the two READMEs before committing. These commands do not install, tag, upload or publish anything.

请在干净的 Git 工作区中选用完整 Xcode。`VERSION` 第一行是三段式版本号，第二行是递增的构建号。发布前更新两项、更新日志及双语 README 并提交。下列命令不会安装、打标签、上传或发布。

```sh
python3 scripts/check-crossing.py
swift test
python3 scripts/test-site.py
SCREENBRIDGE_SIGN_IDENTITY=- bash scripts/build-app.sh --universal
bash scripts/test-install.sh
bash scripts/package-release.sh "v$(head -1 VERSION)"
```

- `dist/site/` is a local preview with offline downloads and no indexing. Open both languages and test the two ZIPs. Use a fresh directory when testing an archive.
- `dist/release/` contains the assets listed in `SHA256SUMS`. Use only the files for the current version. The GitHub source archives generated from the tag are distinct from the curated source ZIP.
- A build without Git history or with uncommitted changes cannot be packaged by the release script. Rebuild after changing commits.
- Verify first launch on a separate Mac, Accessibility approval, upgrades from the previous version, calibration, undo, unplugging and reconnecting displays. The test installer simulates opening the app. It cannot establish that a downloaded app will pass Gatekeeper.

本地预览在 `dist/site/`，其中两个下载链接均指向本地文件。发布产物在 `dist/release/`，以本版的 `SHA256SUMS` 为准。下载的源码包仍可编译应用。制作正式发布包需要干净的 Git 检出，切换提交后要重新构建。另用一台 Mac 检查浏览器下载后的首次启动、辅助功能授权、旧版升级、校准、撤销和热插拔。安装脚本的模拟测试不能代替 Gatekeeper 检查。

## GitHub

Enable private vulnerability reporting and protect release tags. Check the repository's visibility, default branch and workflow permissions. Branch pushes, pull requests and manual **Build and release** runs only verify. **Pushing a matching vX.Y.Z tag triggers a real release** after tests pass. Tag the intended main commit. The dedicated publish job needs contents write permission. CI uses an ad hoc signature. State the lack of notarization in the release notes and keep the website warning until the signing process changes.

开启私密漏洞报告，保护发布标签，核对仓库可见性、默认分支和工作流权限。推送分支、提交 PR 或手动运行 Build and release 仅执行验证。**推送与 VERSION 一致的 vX.Y.Z 标签会在测试通过后正式发版。** 请对计划发布的 main 提交打标签。仅发布任务需要写入内容权限。当前 CI 使用临时签名，未经 Apple 公证，需保留发版及官网提示。

## Cloudflare Pages

Use one [Direct Upload project](https://developers.cloudflare.com/pages/get-started/direct-upload/) with production branch `main`. The workflow supplies prebuilt output. Do not enable a second Git-based deploy. Configure the following only on the publishing repository.

在 Cloudflare Pages 新建一个 Direct Upload 项目，生产分支选 `main`。工作流会上传已构建的网站，无需另外接入 Git 自动部署。以下配置仅用于发布仓库。

| Location · 位置 | Name | Value · 内容 |
| --- | --- | --- |
| GitHub repository variable | `CLOUDFLARE_PAGES_PROJECT` | Exact Pages project name. Leave unset to skip deployment. 留空则跳过部署。 |
| GitHub environment `cloudflare-pages` variable | `PUBLIC_SITE_URL` | Actual HTTPS root, e.g. `https://screenbridge.example.org/`. 使用实际生效的官网地址。 |
| Same environment secret | `CLOUDFLARE_ACCOUNT_ID` | Cloudflare account ID · 账户 ID |
| Same environment secret | `CLOUDFLARE_API_TOKEN` | Pages Edit for that account only. No DNS permission. 仅限该账户的 Pages 编辑权限，无需 DNS 权限。 |

Restrict the environment to approved release tags. Never commit tokens. After publishing assets the workflow checks GitHub's latest release, renders the matching links and uploads only `dist/pages/`. To retry a failed upload, use **Cloudflare Pages → Run workflow** on that release tag. A push to main alone cannot replace a live download.

限制环境只接受获准的发布标签。不要将令牌提交到仓库。工作流确认 GitHub 最新正式版本和三个文件可用后，只上传 `dist/pages/`。重试部署时，可在 Cloudflare Pages 工作流中选择已发布的标签手动运行。仅推送 main 不会更改线上下载。

For local previews, replace the example repository and URL. Omit `--release` for a source-only site before the first release. Use the production domain once the [custom domain](https://developers.cloudflare.com/pages/configuration/custom-domains/) has been associated in Pages. Check existing DNS before making changes.

本地演练时替换示例仓库和地址。去掉 `--release` 即可预览只提供源码的页面。绑定前先核对 DNS，通过 Pages 自定义域名入口添加地址，确认生效后再使用正式域名。

```sh
python3 scripts/render-site.py --repository example/ScreenBridge \
  --base-url https://screenbridge.example.org/ --release "v$(head -1 VERSION)" --output dist/pages
```

Verify canonical and language links, both downloads and the checksum after deployment. If needed, revert the Pages deployment and publish a corrected release with a higher build number. Keep previous release assets available.

部署后核对规范网址、语言切换、两份下载和校验值。如有问题，回退 Pages 部署，使用更高构建号发布修复版，并保留旧版下载。
