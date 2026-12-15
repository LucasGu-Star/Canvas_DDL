<div align="center">
  <img src="docs/logo.png" width="128" alt="Canvas_DDL 图标">

  <h1>Canvas_DDL</h1>

  <p>香港城市大学（CityU）Canvas 的 macOS 菜单栏 DDL 提醒工具<br>本地构建 · 本地运行 · 只读权限</p>

  <p>
    <a href="https://www.apple.com/macos/"><img src="https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white" alt="macOS 13+"></a>
    <a href="https://www.swift.org/"><img src="https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white" alt="Swift 5"></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-3DA639" alt="MIT License"></a>
    <a href="#配置订阅链接"><img src="https://img.shields.io/badge/Canvas-Calendar%20Feed-00A8E8" alt="Canvas Calendar Feed"></a>
  </p>

  <p>
    <a href="#项目介绍">项目介绍</a> ·
    <a href="#界面演示">界面演示</a> ·
    <a href="#功能">功能</a> ·
    <a href="#设计思路">设计思路</a> ·
    <a href="#安装">安装</a> ·
    <a href="#配置订阅链接">配置订阅链接</a> ·
    <a href="#已知限制">已知限制</a>
  </p>
</div>

---

## 项目介绍

**Canvas_DDL** 是一个常驻 macOS 菜单栏的 CityU Canvas DDL 提醒工具：状态栏显示最近一个截止时间还剩多久（`2d` / `5h` / `30m`），点开就是按截止时间平铺的全部未提交清单，点条目直达 Canvas 对应作业。

**三个「一键」搞定日常 DDL：**

- **一键同步**：粘贴一次 Canvas 日历订阅链接，每 30 分钟自动同步全部作业截止时间
- **一键添加**：菜单 →「添加任务…」几秒补录一条 DDL（带今晚 / 明天 / 3 天后 / 7 天后快捷预设）
- **一键导入提醒事项**：菜单 →「导入到提醒事项…」把当前清单写进系统「提醒事项」，带截止时间与同刻提醒，标记已提交时自动清理自己导入的条目

它只使用 Canvas 的**日历订阅链接**（`.ics`）这一个只读入口：不需要账号密码，不保存 API token，不发起任何写操作；订阅链接存在本机钥匙串，设置与任务都留在你的 Mac 上。

---

## 界面演示

<table>
  <tr>
    <td width="330" valign="top" align="center">
      <img src="docs/screenshots/01-menu.png" width="330" alt="菜单栏 DDL 清单与操作">
    </td>
    <td width="30"><br></td>
    <td width="420" valign="top" align="center">
      <img src="docs/screenshots/02-overdue.png" width="420" alt="已过期分栏与子菜单">
    </td>
  </tr>
  <tr>
    <td valign="top" align="center">
      <b>① 菜单栏清单</b><br>
      状态栏常驻显示最近截止的倒计时（图中为 <code>1h</code>）；点开按截止时间平铺全部未提交 DDL，今天 / 明天 / 已过期同时用文字和颜色圆点标出。条目右侧子菜单可直接「标记为已提交」「复制标题」「删除任务」。
    </td>
    <td></td>
    <td valign="top" align="center">
      <b>② 已过期折叠</b><br>
      超过截止时间的任务收进「已过期」子菜单，不挤占当前待办；悬停子项仍能看清具体日期。图中右侧正展开这条过期任务，可直接标记或删除。
    </td>
  </tr>
</table>

<table>
  <tr>
    <td width="420" valign="top" align="center">
      <img src="docs/screenshots/03-reminders.png" width="420" alt="导入到系统提醒事项">
    </td>
    <td width="30"><br></td>
    <td width="300" valign="top" align="center">
      <img src="docs/screenshots/04-settings.png" width="300" alt="设置窗口与三步新手引导">
    </td>
  </tr>
  <tr>
    <td valign="top" align="center">
      <b>③ 同步到系统「提醒事项」</b><br>
      点菜单「导入到提醒事项…」，把当前清单写进系统提醒事项：标题为「课程 · 任务」，截止时间同步并带同刻提醒，按紧急度设优先级；备注保留课程、截止时间、Canvas 链接和归属标记，重复导入只更新原条目，不会越导越多。
    </td>
    <td></td>
    <td valign="top" align="center">
      <b>④ 设置与新手引导</b><br>
      首次启动自动弹出设置窗口，顶部用「三步同步 Canvas 日历」+ 两张截图指路（左：页面右下角 Calendar Feed；右：复制弹窗里的订阅链接）。下方可配置每日汇总时间、提前提醒档位、显示范围与登录时自动启动。
    </td>
  </tr>
</table>

---

## 项目反馈

<p align="center">
  <img src="docs/feedback-qr.png" width="260" alt="Canvas_DDL 项目反馈群二维码">
</p>

<p align="center">
  微信扫码加入「Canvas_DDL 项目反馈」群，欢迎反馈问题或提出建议。<br>
  群二维码 7 天内有效（本图至 12 月 23 日前）；若已过期，欢迎在 <a href="https://github.com/LucasGu-Star/Canvas_DDL/issues">Issues</a> 留言提醒我更新。
</p>

---

## 设计思路

这个工具按最小权限原则实现，只依赖 Canvas 日历订阅，不接触账号密码，也不发起任何写操作：

| 做法 | 效果 |
|---|---|
| 只用 Canvas **日历订阅链接**（`.ics`）认证 | 不需要密码、不需要 API token。订阅链接只能读日历，**不能提交作业、不能改成绩**，且你能在 Canvas 里随时重置作废它 |
| 代码里没有任何写请求 | 只有 `GET`，连 `req.httpMethod` 都显式钉成 `"GET"` |
| 没有自动更新 | 更新只能你自己重新构建，不存在被别人替换的通道 |
| 订阅链接存 macOS 钥匙串 | 不落明文文件 |
| 无遥测、无第三方域名 | 只连你填的那一个 Canvas 域名 |
| 「已提交」只在本机标记 | 永不回写 Canvas |

代码全部在 `Sources/`（ICSParser / App / Settings / Tasks），约 1800 行，可自行审计。

---

## 安装

需要 macOS 13+ 与 Xcode Command Line Tools（`xcode-select --install`）。

```bash
bash test.sh     # 解析器单元测试，48 项，不需要账号
bash build.sh    # 编译 → .build/Canvas_DDL.app
```

安装到用户目录：

```bash
mkdir -p ~/Applications
ditto .build/Canvas_DDL.app ~/Applications/Canvas_DDL.app
open ~/Applications/Canvas_DDL.app
```

启动后菜单栏会出现倒计时文字。首次启动若显示「设置」，说明还没配置订阅链接。

---

## 配置订阅链接

1. 浏览器登录 <https://canvas.cityu.edu.hk>
2. 左侧菜单点 **日历 / Calendar**
3. 页面右下角找到 **日历订阅 / Calendar Feed**，复制里面的链接（以 `webcal://` 开头，结尾是 `.ics`）
4. 点菜单栏图标 → **设置…** → 粘贴到输入框 → **保存并同步**

程序会自动把 `webcal://` 换成 `https://` 再请求。

> 这个链接等同于一串只读密码。不要贴到聊天群、issue 或截图里。万一泄露，回 Canvas 那个对话框点重置，再在本程序里重新粘贴。

不想用订阅链接时，也可以在设置里选「选择文件…」导入一个下载下来的 `.ics`——代价是它只是快照，之后老师改日期不会自动更新。

---

## 功能

- **菜单栏倒计时**：最近一个未提交 DDL 的剩余时间，每分钟刷新
- **平铺清单**：菜单里直接按截止时间列出所有 DDL，不按课程折叠（悬停可见课程名）
- **紧急度标色**：🔴 今天 · 🟠 明天 · 🟡 3 天内 · 🟢 7 天内 · ⚪️ 以后（提醒通知标题也带同色圆点）
- **添加任务**：菜单 →「添加任务…」填标题、课程、截止日期与时间（带「今晚 23:59 / 明天 23:59 / 3 天后 / 7 天后」快捷预设），存 `tasks.json`
- **导入到提醒事项**：菜单 →「导入到提醒事项…」把当前显示的未提交 DDL 写进系统「提醒事项」的默认列表——标题带课程、`dueDateComponents` 设为截止时间并加同刻提醒、按紧急度设优先级、备注含课程/截止时间/链接。备注首行带 `Canvas_DDL-ID`，重复导入只更新原条目；同一条目多出来的副本会顺手清掉
- **点击直达**：点条目在浏览器打开对应的 Canvas 作业页
- **标记已提交**：仅记在本机，点「已提交」可撤回；完成时会自动把这条 DDL 此前由本程序导入到系统「提醒事项」的条目一并移除（只认备注里 `Canvas_DDL-ID` 标记，绝不碰你自己建的提醒），并弹窗告知清理结果；本地任务被删除时也会静默清理
- **新手引导**：首次启动自动弹出设置窗口，顶部是「三步同步 Canvas 日历」教程与两张截图（Canvas → Calendar → 页面右下角 Calendar Feed → 复制弹窗里的链接），之后可从菜单「设置…」随时再看
- **每日汇总**：默认每天 09:00 推送当天与次日的待交清单（时间可改）
- **提前提醒**：默认提前 1 天 / 2 小时 / 30 分钟各一次，不重复轰炸
- **自动同步**：每 30 分钟一次，睡眠唤醒后补同步
- **显示范围**：未来 7 / 14 / 30 天可选

---

## 图标

两个图标由同一个 `Assets/make-icon.py` 用 Pillow 本地绘制（不联网、不用任何外部素材），改完跑一次即可重新生成：

```bash
python3 Assets/make-icon.py    # → AppIcon.icns + MenuBarIcon.png/@2x + Assets/tuner/ 素材
python3 Assets/bake-tuner.py   # → tune.html（对位调校页）
bash build.sh                  # 打包时自动带上
```

**App 大图标**：深海军蓝渐变底 + 白色作业卡（薄荷色标题条 + 三行条目）+ 右下角薄荷色 10:10 时钟圆盘。

构图由 `fit_and_center()` 按**肉眼可见的亮部**（白卡 + 薄荷）包围盒对齐画布中心，而不是按 alpha 包围盒——圆盘外圈有一道与背景近色的深色描边，用 alpha 包围盒居中会让整体看起来偏左上。`ICON_ART_SCALE` 调整体大小（默认 `1.12`），`ICON_DX` / `ICON_DY` 是按 1024 坐标系的手工位移。

**当前定稿位移**：`ICON_DX=71` / `ICON_DY=64`（已写进脚本默认值），效果是内容中心落在 **(583, 576)**、白卡中心落在 **(504, 572)**。实测安装包内的 icns：可见亮部 bbox `(278, 256, 887, 896)` → 中心 `(582.5, 576.0)`，误差 0.5px 是像素取整。

位移值怎么定？先运行 `python3 Assets/bake-tuner.py` 生成 `tune.html`，双击打开：拖图标或按方向键，右下角会实时给出偏移量与内容中心像素坐标，同时用 128/64/32/16 四档预览小尺寸观感。定好后把 `dx/dy` 填进上面两个默认值。

```bash
ICON_DX=0 ICON_DY=0 python3 Assets/make-icon.py   # 回到脚本自算的居中位置
```

**菜单栏图标**：18pt 日历——圆角机身 + 实心顶栏 + 两个挂环 + 3×2 日期点。**模板图**（纯黑 + alpha），`isTemplate = true`，浅色/深色菜单栏由系统自动着色。

日期点用 `grid_centers()` 把顶栏以下的「内框」均分成 3 列 × 2 行，点落在每格中心——间距完全相等，到四条边的留白都等于半个格距。旧版按 0.32/0.70 拍比例，上边距 2.98pt、下边距 1.44pt，肉眼就觉得挤在下面。实测 144px 版：列距 31.24px、行距 31.83px，三列横坐标 `40.26 / 71.50 / 102.74`，左右留白与上下留白各自相等。

另有两种候选，`MENUBAR_STYLE` 切换：

```bash
MENUBAR_STYLE=calendar python3 Assets/make-icon.py   # 默认：实心顶栏（模板）
MENUBAR_STYLE=outline  python3 Assets/make-icon.py   # 只描边（模板，更轻）
MENUBAR_STYLE=plate    python3 Assets/make-icon.py   # 彩色三层（薄荷顶栏 + 白点，非模板）
```

选彩色版时要把 `Sources/App.swift` 里 `icon.isTemplate = true` 改成 `false`，否则系统会把它染成单色。

**一个 macOS 26 上的坑**：App 图标必须**画满整幅、四角切直角**，让系统自己裁成原生圆角 squircle 并加玻璃描边。若自己先画圆角、四周留白，系统会把它当成插画塞进浅色底板里，缩成一张「白底小卡片」。脚本里 `ICON_MARGIN_UNITS` / `ICON_RADIUS_UNITS` 默认都是 `0`，就是为这个。

---

## 数据位置

| 内容 | 路径 |
|---|---|
| 订阅链接 | 系统钥匙串（服务名 `local.canvas.ddl.ics`） |
| 设置、提交标记、提醒记录 | `~/Library/Application Support/Canvas_DDL/` |
| 手动添加的任务 | 同上 `tasks.json`（仅本机，不联网） |
| 日志（自动截断，上限 256KB） | 同上 `log.txt` |

程序不向任何其他目录写入，不删除任何文件。

---

## 已知限制

**系统通知走的是降级通道。** 本地 ad-hoc 签名的 App 会被系统拒绝授予通知权限（`Notifications are not allowed for this application`），所以程序会自动改用 `osascript display notification`。副作用是通知发送者显示为「脚本编辑器 / Script Editor」而不是本程序，且**需要你在系统设置里允许「脚本编辑器」发送通知**。如果觉得别扭，可以在通知设置里关掉它，靠菜单栏倒计时和每日汇总弹窗（如果你允许）来提醒。

想彻底解决，需要用一张自签名代码签名证书重签本 App（会改动钥匙串信任设置），需要的话另行处理。

**日历订阅拿不到提交状态。** Canvas 的 `.ics` 只含截止时间，所以交完的作业仍需你手动点「标记已提交」。这是不用 API token 换来的代价——token 有权限提交作业、读成绩，风险高得多。

**电脑关机或程序退出时不发通知。** 唤醒后只补发当天汇总，不追补多天历史。

**老师临时改期会出现在下一次同步里**，最多延迟 30 分钟。

**提醒事项相关权限**：首次导入/清理会请求「提醒事项」权限（系统设置 → 隐私与安全性 → 提醒事项）。本程序是本地 ad-hoc 签名，每次重新编译签名后系统会重新询问一次。

---

## 卸载

```bash
killall Canvas_DDL
trash ~/Applications/Canvas_DDL.app
trash ~/Library/Application\ Support/Canvas_DDL
security delete-generic-password -s local.canvas.ddl.ics
```

如有开机自启，再删 `~/Library/LaunchAgents/local.canvas.ddl.plist`，并在「系统设置 → 通用 → 登录项」里移除。

---

## 许可证

[MIT](LICENSE) © 2026 LucasGu-Star
