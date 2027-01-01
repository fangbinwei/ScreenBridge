# ScreenBridge change history · 更新记录

[English README](README.md) · [中文说明](README.zh-CN.md)

## 0.6.7 (50) · More reliable update reminders · 修复更新提醒

- If an older update reappears while a newer version is available, skipping the older one now leaves the newer reminder in place.
- 如果旧版的更新窗口再次出现，跳过它后，新版本的更新提醒会保留。
- If a release you skipped is withdrawn, **Check for Updates** can show another version newer than the one you have installed when GitHub and the website agree. Your skip preference stays intact.
- 如果你跳过的版本被撤回，点「检查更新」时，只要 GitHub 和官网提供的版本一致，且比已安装的版本新，你仍能看到这次更新。之前的跳过设置会保留。

## 0.6.6 (49) · Check GitHub first · 优先从 GitHub 检查更新

- ScreenBridge checks GitHub first and falls back to the website. If the website is blocked, you can still review and install signed updates from GitHub.
- ScreenBridge 优先从 GitHub 检查更新，查询失败时会尝试官网。即使官网被拦截，也能通过 GitHub 查看并安装签名更新。
- Diagnostic recordings now show which source failed during a manual check, even if the other source succeeded.
- 手动检查时，即使备用查询成功，诊断摘要也会标明哪个渠道查询失败。

## 0.6.5 (48) · Update checks and diagnostics · 更新检查与诊断

- When a manual update check fails, General explains why. If GitHub lists a newer stable version, you may also see a link to its release notes. In-app installation still requires the signed update feed.
- 手动检查更新失败时，「通用」会显示具体原因。如果在 GitHub 查到更新的正式版，还会提供发布页链接。应用内安装仍需通过官网的签名验证。
- Start a diagnostic recording before checking for updates to save the website failure category locally. The summary leaves out URLs, proxy settings and raw error messages.
- 先开始采集，再手动检查更新，就能在本地诊断摘要中看到官网检查失败的类别。摘要不包含网址、代理设置或原始报错。
- You can check again after cancelling a request. Automatic retries stay scheduled if your Mac’s clock moves back during a check.
- 取消检查后可立即重试。检查期间即使系统时间回拨，开启自动检查后仍会按计划重试。

## 0.6.4 (47) · A steadier Settings window · 设置窗口不再跳动

- Settings stays the same size and in the same place when you switch tabs or expand Display Sizes. On smaller screens, scroll within each tab.
- 切换「通用」「跨屏」「触发角」或展开「屏幕尺寸」时，窗口大小和位置保持不变。小屏幕上可在页面内滚动。
- The display diagram now uses blue for the main display and orange for its neighbors. Undo, restore, display sizes and the calibration demo are above the diagram.
- 示意图用蓝色标出主屏，橙色标出邻屏。撤销、恢复排列、屏幕尺寸和校准演示集中在图上方。
- With stacked displays, names and fine-tuning controls move to the side when space is tight. Guide numbers stay readable in compact layouts.
- 上下摆放屏幕时，如果两屏之间空间不足，屏幕名称和微调框会移到侧边。小窗口里的校准线编号也更容易看清。

## 0.6.3 (46) · Easier setup · 简化授权与下载

- If ScreenBridge needs permission to control the pointer, open System Settings directly from General or the menu bar. ScreenBridge starts once you grant access.
- 未授权时，点「通用」首行的「打开系统设置…」或菜单栏的「授权并启用…」。允许控制指针后，ScreenBridge 会自动启用。
- The release page now links directly to one Mac download for Apple silicon and Intel.
- 发布页提供一个通用安装包，Apple 芯片和 Intel Mac 都能用。

## 0.6.2 (45) · Release signing · 正式版签名

- Releases now use the same self-signed certificate to help preserve Accessibility access across updates. Upgrading from v0.6.1 or earlier may require granting access again. Apple hasn’t notarized the app.
- 正式版改用固定的自签名证书，有助于在后续更新时保留「辅助功能」权限。从 v0.6.1 或更早版本升级时，macOS 可能要求重新授权。应用仍未经 Apple 公证。

## 0.6.1 (44) · Uninstall · 卸载

- Choose **Uninstall ScreenBridge…** at the bottom of General and confirm **Clear Data and Quit**. ScreenBridge clears its data and selects the app in Finder so you can move it to the Trash.
- 点「通用」底部的「卸载 ScreenBridge…」，再点「清除数据并退出」。访达会选中当前应用，把它拖到废纸篓即可完成卸载。

## 0.6.0 (43) · In-app updates · 应用内更新

- Upgrade from v0.5.0 manually. For later updates, choose **Review Update…** in General and confirm in Sparkle. Sparkle verifies the signed feed and ZIP. Automatic checks remain optional and never install updates silently.
- 从 v0.5.0 升级需要手动安装。后续更新可在「通用」点「查看更新…」，确认后由 Sparkle 下载安装。Sparkle 会验证更新清单和安装包的签名。自动检查仍默认关闭，开启后也不会静默安装。

- Start Debug Mode in General to collect a local diagnostic summary. Stop and save it from Settings or the menu bar. Logging is off by default.
- 「通用」新增默认关闭的调试模式。复现问题后，可从设置或菜单栏停止采集并保存本地诊断摘要。
- Clear this edition’s preferences, calibration and logs before uninstalling. Practice layouts and automated tests now keep preferences in memory.
- 卸载前可以清除当前版本的偏好设置、校准和日志。模拟摆放和自动化测试改用内存保存偏好设置。

## 0.5.0 · First public release · 首次公开发布

- Move the pointer across displays with different sizes and scaling, adjust their positions in the diagram, and protect hot corners next to another display.
- 鼠标在尺寸或缩放比例不同的屏幕之间移动时，可以沿着原来的方向跨屏。在示意图里拖动屏幕即可调整排列，也可以保护被邻屏挡住的触发角。

- Check for updates from the menu bar or General. Optional daily checks show a dot when a release is available. You can skip individual versions. Downloads stay in your browser.
- 在菜单栏或「通用」中检查更新。开启每日自动检查后，发现新版时菜单栏会出现圆点。可以跳过某一版，也可以在浏览器中查看和下载。

- The app follows your Mac’s preferred languages. English and Simplified Chinese are available in the app, on the website and in the README.
- 应用跟随 Mac 的语言偏好。设置、菜单栏、对齐提示、官网与 README 均已支持简体中文和英文。

- Watch a three-step calibration demo, and get tips when you first open Displays for a new setup.
- 新接入的显示器首次打开「跨屏」时会提示如何拖动。可随时观看分步校准演示。
- Build for the current Mac with Command Line Tools or for both architectures with full Xcode. Installation now keeps the previous copy until macOS accepts the launch request.
- 命令行工具可构建本机版本，完整 Xcode 可构建通用版。安装时保留旧版，直到系统接受启动请求。

## Release highlights

- **0.4.0** — Drag displays or enter positions in millimeters. Release to update the macOS arrangement. Undo changes or restore the layout you had when you opened Settings. Closing Settings clears the history.
- **0.3.1** — macOS handles exposed corners that have a system action. Display sizes stay out of the way when the reported values are reliable.
- **0.3.0** — Preview pointer paths in a diagram drawn to scale and check them with numbered guides.
- **0.2.x** — Added multi-display alignment, protected hot corners, display size detection and controls for crossing beyond the edge of a shorter screen.

## Original release notes in Chinese · 中文历史记录

### 0.4.0 在示意图中摆放显示器

在「跨屏」页拖动旁边的屏幕，松手后会更改 macOS 的显示器排列。主屏固定，邻屏只能沿共享边滑动。拖动时，两块屏幕会显示对齐线，靠近顶边、中心或底边时会吸附。也可以选中屏幕用方向键微调，或点一下邻屏，在屏幕名称下方直接输入毫米数。数字输入完成后，按回车或移开输入焦点提交，按 Esc 取消。暂停保护或关闭校正时仍能摆放屏幕。

- 「撤销上一步」可以逐步撤销本次调整。「恢复到打开设置时」会在确认后还原本次打开设置时的位置和校准。关闭窗口后保留当前排列，清空撤销记录。
- 当接缝过短时，macOS 可能把两块屏幕移到仅角点相接的位置。拖动时会保留至少 8 个逻辑点的接缝。已有更窄的接缝仍可往回调。围成环的屏幕继续使用偏移校准。
- 想先试拖动效果，可以完全退出应用后运行 `open /Applications/ScreenBridge.app --args --dry-arrange`。模拟模式下，松手后屏幕回到原位。模拟时的设置单独保存，不会覆盖正常模式的偏好。退出再正常启动即可恢复真实摆放。

在一横一竖的双屏布局上，已验证拖动、方向键、步进器、中心对齐、边界限制、自动回滚、撤销、重启后保留位置。在三屏布局下，用模拟模式验证了左右屏拖动预览、数字输入和松手复位。在模拟显示器上验证了关闭设置后保留排列、重新打开后恢复到本次起点，以及演示指针的提示出现或消失时下方控件保持原位。179 项核心检查和 35 项应用层测试全部通过。尚未在实机验证三屏排列写入、镜像和环形布局、写入中断和睡眠唤醒，以及实体鼠标跨屏的实际手感。

0.3.1：没被邻屏挡住的角如果系统设置里也设了触发角，改由系统触发，本程序在这个角的设置暂不生效（之前两边各触发一次，调度中心打开又立刻关上，单屏时尤其明显）；被邻屏挡住的角系统不会触发，仍由本程序触发。「触发角」页和屏幕角落的区域显示写明哪个角交给了系统。实机确认：单屏时右上角只触发一次。「跨屏」页不再常驻「屏幕尺寸」：读数可靠时不显示，只有读不准的屏、已手动填过的屏才列出一行英寸数，「如何校准…」里另有「手动填写屏幕尺寸…」入口；去掉「高级：直接填宽高（mm）」（已保存的手动尺寸照常生效）。只有一块显示器时，「跨屏」页只画这块屏，不再显示「已校正」标记、基准点图例和演示箭头。「触发角」页的说明文字靠左对齐，交给系统的角在它的下拉框下方标「现由系统触发」。交给系统的角被用力推进角尖时，不再被「超出邻屏范围也能跨屏」带到邻屏（系统设了、这里没设的角同样）；这个角交给系统后，「停用屏幕保护程序」的保持随之释放；设置里写明系统那边的修饰键（例如「按住 ⌘ 调度中心」）和怎样改回用这里的设置；另一个角变化或插拔显示器时，指针正停着的角不再重复触发，正在用的护栏不再消失；系统读数超出合理范围、或系统根本没给尺寸而用了默认值的显示器，现在算作「读不准」并列出来让你填；从「如何校准…」调出的尺寸栏可以「收起」，关掉页面后也自动收起；两块屏只有角碰角时不再提示「接上另一台显示器」；单屏时示意图不再占用键盘焦点；读系统触发角设置时只读那 8 项，不再每 2 秒复制整份程序坞设置。程序运行中插上显示器时，它自带的尺寸信息可能晚一步才能读到：原先只在插上那一刻读一次，读不到就一直用系统的粗略读数（落点随之不准，还会提示「尺寸读不准」），要重启程序才恢复；现在显示器变化后的十秒内会重读几次。打开位置校正时，邻屏在物理上高过主屏的角，用力推进角尖会被当成普通跨屏送到邻屏，现在和「超出邻屏范围」一样先算这个角被使用；正在用的护栏只在它那个角的动作和修饰键都没变时才保留；系统那边的修饰键只写认得的四个键；主屏变化时「停用屏幕保护程序」的保持随之释放；关闭设置窗口时尺寸栏一定收起，已经全部列出时不再显示「收起」；几块屏没有挨着的边时，状态写「显示器没有挨着的边」而不是「单屏」。「超出邻屏范围时也能跨屏」开关移到「跨屏」页顶部，紧跟「跨屏位置校正」。示意图里的演示箭头不再只能待在主屏：点哪块屏就放到哪块屏，拖过屏缝会落到邻屏上实际的落点，再拖回来落在回程的落点；超出邻屏范围时，从主屏出去要继续往外拖约 36 pt 才过去，从别的屏回来一碰就过，和实际指针用的是同一套计算。落点齐平时不再标「0 mm」（打开校正后它在哪都是 0），只在有偏差时标出高低多少。从邻屏回到主屏时，即使指针落在角落附近，位置校正也会生效，下一次移动不会误触发角落动作。读不准的屏，只是点一下尺寸框又离开，不再把显示的默认值存成手动尺寸；显示器自带信息晚到、数值又恰好和默认值相同时，「读不准」的提示也会消失。拖动演示箭头时，如果窗口被关掉、切到别的程序或最后一块邻屏被拔掉时，真实指针保证恢复显示，下一次拖动不会带着上一次的位置跳一下；没推够的那一段不会留到下一次拖动；箭头所在的屏被拔掉或不再和别的屏挨着时回到主屏起点，重新插上也不会跳回去；拖动被打断后，同一次按住不再继续拖（原先再动一下会重新开始、箭头跳回起点），显示器变化但箭头还在原处时拖动不中断。127 项核心检查通过。实机确认（三块屏）：箭头从主屏拖到右屏、从右屏高出主屏的部分拖回主屏顶端；：「跨屏」页不用滚动，「手动填写屏幕尺寸…」调出三块屏的尺寸、「收起」后消失，被挡住的右上角重新由本程序触发并显示「有护栏」；运行中拔掉再插上外接屏，尺寸读数正确（首次读取成功，模拟延迟返回时也能在十秒内自动更新）。未实机验证：把指针推进交给系统的角尖；插拔时停着的角不重复触发。

0.3.0：「跨屏」页改为示意图加校准：按真实毫米尺寸画出各块屏和五条编号线，未校正时线在屏缝处折开并标出偏差，打开校正后是直的；可拖动的演示指针显示从主屏某处出去的落点；每条屏缝一行偏移，去掉「调整哪两块屏」和「对齐方式」（只保留跟随系统排列，旧的对齐方式自动换算成偏移）；屏幕尺寸改填英寸数；新安装默认打开校正；只剩一块显示器时四个触发角继续工作。同时修复以下问题：在区域输入框填超大数会崩溃；没被邻屏挡住的角也拦截旁边的正常跨屏；「从主屏出去要推一下」的阻力可以靠沿边缘滑动或两次轻推凑够（现在只计同一条边上向外的推力，往回移就重来）；「停用屏幕保护程序」在暂停或改掉该角后仍然生效；一项设置损坏会清空全部设置（现在逐项读取，读不懂的整份数据另存备份）；序列号不同的同型号显示器被当成同一台；从系统导入的组合修饰键显示不出来；同一条边接两块屏时对齐线可能画到指针不会进入的那块屏。没被挡住的触发角被直接斜推到角尖时照常触发（之前会被当成「超出邻屏范围」而漏掉）；会让两块屏失去物理交集的偏移在输入时就被拒绝，不再暂停整个程序；无法识别的设置数据（未来格式、损坏的最旧格式）先备份再处理；阻力按邻屏所在的边计算，拖动、排列变化、监听恢复时清零；只剩一块屏且尺寸读数无效时四个角照常工作；只剩很窄一段能跨的屏缝也有对齐线；显示的一位小数不会被当成修改；演示指针可用方向键（macOS 14 起）和旁白操作移动；两个角都设「停用屏幕保护程序」时改掉正在生效的那个会立即释放。界面随后精简：校正开关和示意图放在一起，图下只留一句话，其余说明收进「如何校准…」；直线不再逐条标 0 mm；偏移行写明是哪块屏相对哪块屏，统一为正数表示更低（上下排列时更靠右），偏移为 0 时不写说明，会让两屏失去交集的输入在原处提示；「屏幕尺寸」和「高级」点整行即可展开；窗口高度随内容变化；打开页面时不再自动进入数字框的编辑状态。应用图标改为自己绘制的「一前一后两块显示器」（原来用的系统符号不能用于公开发布的应用图标），由 scripts/make-icon.swift 生成；菜单栏图标不变。116 项核心检查通过。实机确认：示意图在校正开、关、带偏移三种状态下显示正确，屏幕上的对齐线与图一致，无交集的偏移输入被拒绝；未实机验证：单屏状态、深色外观、偏移行悬停高亮、触发角和阻力的实际手感。

0.2.30：屏幕尺寸自动读取显示器 EDID 里精确到毫米的尺寸，按像素比例核对后使用，竖屏自动转向；尺寸旁注明来源（显示器自带信息／系统读数／手动填写），输入框加边框。对齐线改为以主屏为准：五条编号线同时延续到所有相邻屏幕，不再一次只看一对；「调整哪两块屏」只决定偏移调的是哪一对。93 项核心检查通过。

0.2.29：屏幕尺寸输入框只是点一下、没改数值时不再存成手动尺寸（原先失去焦点会把显示的一位小数写回去，「自动」按钮随之变亮）；输入回系统读数时自动恢复为「自动」。三块屏时「跨屏」页加高，不用滚动。

0.2.28：关闭设置窗口时先把焦点交还给打开设置前的应用，再去掉程序坞图标，菜单栏不再闪一下（原先在仍是当前应用时直接去掉图标，菜单栏会先清空再切换）。屏幕上的区域显示：没有邻屏的角（如左上）本来就不需要保护区域，现在会注明「边缘外没有屏幕，不需要保护区域」；几 pt 的触发区域加白边，在菜单栏上也看得清。「触发角」页去掉底部空白。

0.2.27：修复 0.2.26 改版遗漏——设置里的任何修改都没有保存、也没有应用到运行中的程序（对齐线不随校正开关和偏移变化，重启后设置丢失）。现在由数据模型统一保存并应用，不再依赖某个界面。上下偏移改为可直接输入毫米数的数值框，旁边保留步进器做 1 mm 微调。

0.2.26：按 Apple HIG（设置、开关、菜单栏、滑块等页面）重做设置窗口：顶部工具栏分为「通用」「跨屏」「触发角」三页，窗口标题随分页变化并记住上次的分页；去掉最小化/缩放和窗口底部的按钮，总开关改为顶部的拨动开关；分组表单，每项一句说明；上下偏移改为步进器；触发角页仿系统「触发角」的屏幕示意图布局，区域滑块配数值输入框。新增「在菜单栏显示图标」开关。

0.2.25：设置窗口打开时在程序坞显示图标（可 ⌘Tab 切换，菜单栏出现 ScreenBridge / 编辑 / 窗口菜单），关闭后回到只在菜单栏。新增 App 图标（`scripts/make-icon.swift` 生成 `Resources/AppIcon.icns`）。`scripts/build-app.sh --install` 会把 App 安装到「应用程序」文件夹并打开；签名证书不变，辅助功能授权保留。

0.2.24：「超出邻屏范围时也能跨屏」改为可开关（默认开启，已有设置保持开启）；关闭后与 macOS 一致，在旁边没有屏幕的边缘停住。与位置校正互相独立。真机：关闭时从右屏 y=−200 向左停在 (2048, −200)，开启后回到主屏 y=5。89 项核心检查通过。

0.2.23：修复主屏左下角一碰就跳到笔记本屏的问题。笔记本屏比主屏矮时，主屏左边缘下段旁边没有屏幕，此前一碰边缘就被送到笔记本屏底端。现在从主屏往外、越过邻屏范围的跨屏要持续外推约 36 pt（停顿 0.4 秒清零）才过去，轻碰停在边缘；从其他屏回主屏不需要用力。配置了动作的角落在保护范围内始终停住。真机：主屏左边 y=1050 轻碰停在 (0, 1050)，持续推后到笔记本屏 (−25, 976)；从右屏 y=−200 直接回到主屏 y=5。88 项核心检查通过。

0.2.22：触发角改为在 ScreenBridge 里配置。设置窗口新增「触发角」：四个角各选动作和修饰键，被邻屏挡住的角自动加护栏，没被挡住的角只负责触发；排列变化时配置不变。首次启动从系统的触发角设置导入一次，之后不再读取系统配置来决定动作，修复了在系统设置里改了动作、ScreenBridge 仍执行旧动作的问题。没被挡住的角如果系统也设了动作，界面和屏幕上提示会触发两次，并可一键打开系统设置去关闭；ScreenBridge 不修改系统设置。保护区域设为 0 只去掉护栏，触发照常。真机：导入得到右上（调度中心）；没被挡住的左下角设为「桌面」后推到角落即显示桌面。

0.2.21：接管所有被邻屏挡住的触发角，不再只限调度中心。系统设置里给角落设了什么动作，就执行什么动作：调度中心、启动台（macOS 26 起打开「应用程序」）、屏幕保护程序、显示器睡眠用公开方式；桌面、应用程序窗口通过 Dock 的通知接口；锁定屏幕通过系统登录框架；通知中心通过辅助功能点按菜单栏时钟；快速备忘录模拟 🌐+Q；停用屏幕保护程序在指针停留角落期间阻止屏保。未公开的接口在运行时查找，系统移除后该动作不执行而不会崩溃。真机：笔记本屏挡住的左上角（启动台）在边缘被挡在 (0, 40)，沿边缘滑到 (0, 0) 打开「应用程序」；桌面、应用程序窗口单独验证可用；通知中心、快速备忘录、屏幕保护、显示器睡眠、锁屏尚未实测。

0.2.20：触发角区域显示改为标出主屏四个角：被接管的角画出保护区域和触发区域，其他角标明「系统原生 · 动作」「被邻屏挡住，系统已失效」或「未设置」。保护区域和触发区域新增「恢复默认」（48 pt / 4 pt）。

0.2.19：对齐线始终画当前实际的落点：未启用或关闭位置校正时画系统原生落点，微调不会影响它；启用后画校正后的落点。微调按钮旁显示当前偏移（如「已微调 往上 2 mm」）。点击折叠区标题文字即可展开。真机：暂停时右屏对齐线在 y≈287/575/863（与主屏同行），启用并往上微调 2 mm 后为 299/569/839。

0.2.18：高级设置新增「触发区域」滑块（默认 4 pt），「保护区域」改为滑块；拖动时在主屏被接管的角落画出两块区域（半透明为保护区域、实心为触发区域），也可设为常显。对齐线两端标注编号 1/2/3，不再只靠颜色区分。保护已自动恢复时，启动不再弹出设置窗口。真机：触发区域 16 pt 时自由移到离角点 9 pt 处打开调度中心，4 pt 时不打开。86 项核心检查通过。

0.2.17：「自动」对齐改为跟随系统排列（物理尺寸换算照常），新增「显示对齐线」；微调步长改为 1 mm。触发调度中心与原生一致，只在角点触发，防穿越范围只负责挡住。关闭位置校正时也能从较高屏幕超出的部分移回。真机：y=24 外推 40 次被挡在边缘且未打开调度中心，沿边缘上滑到 (2047, 0) 才打开；关闭校正时从右屏 y=−200、1400 移回主屏 y=5、1146，y=400 保持原生落点。84 项核心检查通过。

0.2.16：记住手动选择的启用状态，下次启动（包括登录时）自动恢复；出错、撤销权限、等待显示器等自动暂停不会改变这个选择，权限授予后自动启用。构建脚本优先使用本机签名证书（`scripts/make-signing-identity.sh` 创建），重新构建不再让辅助功能授权失效；已实测改版本重新构建后授权保留、启动即启用。

0.2.15：从较高的屏幕超出物理范围的部分移回时，不再停在边缘。此前竖屏顶部和底部各约 430 px 在物理上没有对应的主屏，向左移动会停在竖屏左边缘；现在落到主屏右边缘最近的一端，离触发角留 5 pt。移除只用于这一情况的边缘停止（Crossing.stop）。修复触发调度中心后一直向右推时整条右边缘都被拦住的问题：保护只在角落范围内生效，沿边缘滑出范围后正常跨屏。81 项核心检查通过。

0.2.14：修复触发调度中心后从右屏移不回来的问题。此前解除保护（向内移动或按住 Shift）后越过角落是原生跨屏、不做位置校正，指针落在右屏物理上高出主屏的部分，那里向左没有物理相邻的主屏，于是停在右屏左边缘。现在解除后的跨屏同样按位置校正落点。保护时指针停在主屏边缘，不再停在内侧 24 pt：此前每次外推都会把指针拉回 24 pt，形成一道不断抖动的墙；释放所需的向内移动相应改为 24 pt，保留原有防误越的余量。真机：相对输入探针 460 次采样 0 次越界、400 次外推期间指针只移动 2 次；绝对坐标探针（合成的绝对定位事件）有 1–3 个采样短暂读到未校正位置，计数显示每次外推都已拦下，记录为已知差异。80 项核心检查通过。

0.2.13：触发角保护：显示器变化后自动继续（等待期间可点「暂停」取消）；偶发监听超时自动恢复；漏收鼠标松开不再让保护静默失效；Shift 只在保护生效时用于越过，Shift 修饰的触发角可以使用；保护后带外推分量的斜向移动（包括被拆成单方向事件的斜向移动）不再解除保护，松开触发角自身的修饰键也不会解除；离开角落到邻屏后不再一直跳过跨屏处理；同一边多块邻屏时，经过角落的斜向跨屏也受保护；镜像组的源显示器不再被排除。位置校正：无物理重叠处停在边缘而不是弹回 24 pt；L 形排列以系统实际落点为准；左、上边缘的小数坐标可以跨屏；修改尺寸时不再自动互换宽高。修改设置不再重建事件监听。80 项核心检查通过。

0.2.12：缩小自由移动时的触发范围。此前在主屏内移动，只要进入角落 48 pt 范围（例如点击窗口标题栏右上角的按钮）就会打开调度中心并启用防穿越。现在自由移动必须到达角点 4 pt 以内才触发，与系统原生触发角一致；向被遮挡角落外推、被保护拦下时，仍在整个防穿越范围内触发。68 项核心检查通过。

0.2.10：修复未配置的右下角也被拦截的问题。跨屏路由与触发动作共用同一份主屏触发角配置，并检查修饰键；只有已接管的角落才启用防穿越。未配置角落、其他屏幕的角落和未满足修饰键的移动沿用正常跨屏规则。新增单角选择及横向、纵向反向边缘回归，67 项核心检查通过。

0.2.9：实体鼠标观察发现 CGEvent 时间戳与程序纳秒时钟不一致，0.2.8 在两次校正后误丢了 1303 个事件。现在将标准纳秒与 Mach tick 两种时间表示归一化，再判断事件先后；无法识别的时间基准放行。对照引擎只移除这项修复后，硬件时间戳格式的输入重现了 74 次停顿和反向校正失败；修复引擎及已安装应用均通过同类往返检查，正式应用记录 2 次校正、79 次时间转换、0 次旧事件丢弃。65 项核心检查通过。自动测试覆盖已复现的缺陷，不代表所有实体鼠标的加速度、手感或亚帧闪烁都已验证。结果见 `Tests/LiveChecks/correction-0.2.9-results.json`。当前设置保持只保护触发角。

0.2.8（自动桌面测试通过，但实体鼠标反馈仍有跳动）：跨屏校正改为同步更新指针位置与相对输入起点，移除等待第二个定位事件的状态。以定位完成时间过滤旧事件，新的移动立即放行；整数落点限制在目标屏内部。原生基线与校正模式的测试会分别核对落点、往返高度、停顿、倒退和引擎存活，校正未启用不能冒充修复成功。详见 `Tests/LiveChecks/README.md`。

0.2.7 修复保护后反向移动不能立即释放的问题：保护时同步可见指针与相对输入起点，并识别自身定位事件，避免将其误判为用户反向移动。48 pt 保护范围下，指针停在主屏内侧 24 pt；第一次向内移动即释放，按住 Shift 可随时越过保护。关闭跨屏校正时普通移动直接放行。底层采用 macOS 的旧版 IOHID 定位接口，后续系统兼容性需要验证；接口失败会暂停保护。新版相对输入测试覆盖向左、向下首次移动响应，旧测试通过绝对定位离开角落，未覆盖这一缺陷。

### 历史版本

0.2.5 在保护区域的边界限制中同时更新真实光标位置（`CGWarpMouseCursorPosition`）和事件坐标；关闭跨屏校正时，普通跨屏不会调用该定位接口。仍使用 48 pt 范围。新增 `Tests/LiveChecks` 中的真实桌面指针自动测试，需明确授权后手动运行。400 次相对移动测试无采样越界、离开角落后跨屏正常，但已知有问题的 0.2.4 也通过了模拟测试，因此尚不能确认实体鼠标的调度中心穿屏问题已解决；自动测试不测量实体鼠标卡顿。

0.2.4 将触发和防穿越范围统一为默认 48 pt，可在高级设置中调整；已有配置保留原数值。进入被接管的角落区域即可触发，不再要求精确碰到角点。触发后向外或斜向邻屏移动不会解除保护，回到源屏内部并离开区域才解除。防穿越改为在 HID 事件入口直接修改当前事件的位置，不再另外发送返回角落的移动事件或等待确认；普通跨屏校正仍可独立关闭。此机制依据 [Apple 的事件过滤回调接口](https://developer.apple.com/documentation/coregraphics/cgeventtapcallback)；实际调度中心行为仍需实体鼠标验证。

0.2.3 为已触发的主屏角落增加持续防穿越：向外推动不会解除保护，向屏幕内部移开或沿边离开角落区域后解除。先完成角落定位，再打开调度中心。方向优先使用实际坐标变化，避免系统事件的零或反向设备位移绕过保护；持续顶住边缘也不再误计为反复跨屏。针对调度中心展开后的实际效果仍需本机验证。

0.2.2 改用专用事件源发送跨屏移动，移除了 `CGWarpMouseCursorPosition`。根据 [Apple 对事件抑制间隔的说明](https://developer.apple.com/documentation/coregraphics/cgeventsource/localeventssuppressioninterval)，显式将所发事件的抑制间隔设为 0，并允许硬件事件继续通过。事件带有自身标记，不会再次参与跨屏计算；定位前排队的旧事件不会把跨屏起点重置回旧屏幕。监听在独立线程上运行，不再每次移动都查询系统鼠标按键状态。

0.2.1 的恢复关联调用未解决用户实测卡顿。0.2.2 已通过事件顺序与坐标回归检查，但实体鼠标流畅度和调度中心实际触发仍需本机实测。
