# NetBar — Mac 菜单栏网络出口监听

<p align="center">
  <a href="https://github.com/Jarrott/NetBar/releases/latest"><img src="https://img.shields.io/badge/%E4%B8%8B%E8%BD%BD-NetBar%20for%20macOS-2ea44f?style=for-the-badge&logo=apple&logoColor=white" alt="下载 NetBar"></a>
</p>

<p align="center">
  <a href="https://github.com/Jarrott/NetBar/releases/latest"><img src="https://img.shields.io/github/v/release/Jarrott/NetBar?label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC&color=2ea44f" alt="最新版本"></a>
  <a href="https://github.com/Jarrott/NetBar/releases"><img src="https://img.shields.io/github/downloads/Jarrott/NetBar/total?label=%E4%B8%8B%E8%BD%BD%E6%AC%A1%E6%95%B0&color=blue" alt="下载次数"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-lightgrey?logo=apple" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-%E9%80%9A%E7%94%A8-lightgrey" alt="Apple Silicon + Intel">
</p>

菜单栏常驻显示当前出口 IP 的「国家-线路类型」，例如 `韩国-家宽`、`日本-机房`、`美国-移动`。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
    <img src="docs/screenshot-light.png" width="760" alt="NetBar 菜单栏与下拉信息卡片">
  </picture>
</p>

<p align="center"><img src="docs/badges.png" width="720" alt="四种线路类型标签：家宽、移动、机房、未知"></p>

<sub>截图使用示例数据（文档保留 IP 段），会随 GitHub 浅色 / 深色主题自动切换。</sub>

## 下载安装

1. 到 [Releases](https://github.com/Jarrott/NetBar/releases/latest) 下载 `NetBar-x.y.z.zip`，解压后把 `NetBar.app` 拖进「应用程序」。
2. 应用没有经过 Apple 公证，第一次打开会被拦截。在终端执行下面这条命令去掉隔离标记，再打开即可：

   ```bash
   xattr -dr com.apple.quarantine /Applications/NetBar.app
   ```

   或者先双击一次，再到「系统设置 → 隐私与安全性」底部点「仍要打开」。
3. 在菜单「设置 → 开机启动」里勾选，以后开机自动运行。

支持 macOS 13 及以上，Apple Silicon 和 Intel 通用。

## 应用内升级

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/update-dark.png">
    <img src="docs/update-light.png" width="760" alt="NetBar 1.2.0 发现新版本时的升级横幅，以及设置菜单里的自动检查更新和版本号">
  </picture>
</p>

<sub>图中的新版本号只是示例，用来演示有新版本时的样子。</sub>

NetBar 启动 5 秒后会检查一次 GitHub 上的最新版本，之后每 6 小时检查一次。有新版本时，卡片顶部会出现蓝色横幅「发现新版本 x.y.z」，点「立即升级」即可：

1. 下载新版本安装包，核对 GitHub 提供的 SHA-256；
2. 解压后检查应用标识、版本号和签名；
3. 退出并替换当前的 NetBar.app，然后自动重新打开。替换失败会还原旧版本。

也可以在菜单里点「检查更新…」手动检查，在「设置 → 自动检查更新」里关闭自动检查。断网期间不会检查。如果 NetBar 所在的位置当前账户写不进去（例如标准用户账户），升级时会弹出系统管理员授权框，输入密码后照常替换并重新打开。

> 1.2.1 及更早版本如果没有先执行上面的 `xattr` 命令就打开了 NetBar，升级时会提示「没有权限替换 …/AppTranslocation/…/NetBar.app」：macOS 让它从一个只读的临时副本运行，旧版本找不到原来的位置。退出 NetBar，对 NetBar.app 执行一次「下载安装」里的 `xattr` 命令，重新打开后就能升级。1.2.2 起会自动处理这种情况。

> 应用内升级从 1.2.0 开始提供。1.1.0 及更早版本需要手动下载一次新版本，之后就可以在软件里直接升级了。

## 从源码构建

```bash
./build.sh
open build/NetBar.app
```

会生成 `build/NetBar.app`（通用二进制）和发布用的 `build/NetBar-<版本>.zip`。版本号取自 `Info.plist` 的 `CFBundleShortVersionString`。

## 什么时候会刷新

- **快速检测出口变化**（默认开，每 3 秒）：只向 Cloudflare 取一次出口 IP（几百字节，没有次数限制），IP 一变立即完整检测。代理软件切换节点、节点自动故障转移都不会改动本机网络设置，系统不会通知，靠它几秒内发现。连续变化时完整检测至少间隔 6 秒，避免被查询接口限流。可在「设置」里关闭
- 定时完整检测（默认 30 秒，可选 10 秒 / 30 秒 / 1 分钟 / 5 分钟）——刷新运营商、ASN 等详细信息；关掉快速检测时，切换节点要靠它发现
- 网络接口变化（Wi-Fi 切换、网线、VPN/TUN 上线下线）——NWPathMonitor
- 系统代理 / 全局 IPv4 / DNS 设置变化——SCDynamicStore
- 菜单「立即刷新」（⌘R）

请求走系统代理，所以开了 Clash / Surge 等代理时显示的是**代理出口**。每次检测都新建连接：代理切换节点后，已经建立的连接还会走旧节点，复用连接会查到旧的出口。

## 线路类型怎么判断

| 显示 | 依据 |
|---|---|
| 家宽 | 运营商被 bgp.tools 认定为家庭宽带（或卫星、商业宽带），并且没有命中下面机房的条件 |
| 机房 | ip-api.com `hosting=true`；或 ASN 名称命中云厂商关键字、含 IDC（数据中心）；或运营商是 IP 租赁网络（见下）；或 bgp.tools 认定为服务器托管 / VPN 网络；或**不是已知的家庭宽带、移动运营商** |
| 移动 | ip-api.com `mobile=true`，或运营商被 bgp.tools 认定为移动网络 |
| 未知 | 主接口失败，改用备用接口 ipwho.is（没有类型字段，只能按 ASN 名称猜机房） |

ip-api.com 免费版限 45 次/分钟，默认间隔远低于这个值。

**看 ASN，不看地址登记**：一个 IP 有两种「归属」。地址登记（whois）写的是这段地址登记在谁名下，ASN 是现在实际在用、对外宣告这段地址的运营商。地址可以出租，登记公司说明不了现在是谁在用，所以关键字只看 ASN 名称（来自 ip-api 和 ip.guide，ip.guide 的名称更全，例如 `JASTEL-NETWORK-IDC`）。

**IP 租赁网络**：NetBar 会查一次运营商（ASN）宣告的全部地址段（ip.guide，每个 ASN 缓存 24 小时）。如果至少 8 段、九成以上是 /24 这样的小段，而且分散在 4 个以上毫不相干的地址大段（美国、欧洲、非洲、亚洲租来的地址混在一起），就判为机房。这是卖「原生 IP」、VPS、代理的网络的典型特征；正常的宽带运营商用的是自己申请的整块地址。例如 AS133524：41 个零散 /24，来自 6 个不同大段。

**要有证据才算家宽（和 ping0.cc 的标准一致）**：只看 IP 属于哪家公司的网站，会把「运营商名下、但放在运营商机房里」的 IP 显示成家宽；ping0.cc 这类严格的网站看的是 IP 所在网络的性质，只有确认是家庭宽带网络才算家宽。NetBar 用 [bgp.tools](https://bgp.tools/tags/) 对运营商（ASN）的分类做同样的判断：

- 运营商被标记为家庭宽带 → 家宽；标记为移动网络 → 移动
- 标记为服务器托管、VPN、CDN，或者根本不是已知的接入网络 → 机房

全球主流的宽带、移动运营商都有标记（泰国 3BB / True / AIS / JasTel 宽带、香港 HKBN / HKT、日本 NTT / SoftBank / KDDI、台湾 HiNet、韩国 KT / SK / LG、美国 Comcast / Verizon / AT&T、新加坡 Singtel、中国三大运营商等）。分类列表约 300 KB，每周下载一次保存在本地，查询时不会把你的 IP 发给 bgp.tools；下载失败时保留其他规则的判断。

同一个运营商既做宽带又做机房时（比如 KT、HiNet），只能按 ip-api 对单个 IP 的机房标记来区分，个别 IP 可能和 ping0.cc 的结论不同。

鼠标停在类型标签上可以看到判断依据。

**位置交叉校验**：出租地址的地理位置也经常出错（登记在美国、实际在泰国）。每遇到一个新的出口 IP，NetBar 会再问 ipwho.is 和 ip.guide，三家按多数决定国家（每个 IP 只查一次，缓存 12 小时，大约多花 0.4 秒）：

- 主数据源和多数不一致：按多数校正，国家旁边显示灰色「已校正」
- 三家各说各的、没有多数：保留主数据源的结果，显示橙色「位置存疑」
- 鼠标停在标签上可以看到每家的判断；断网的「危险地区」按校正后的国家判断

## IP 详情：纯净度与线路追踪

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/detail-dark.png">
    <img src="docs/detail-light.png" width="760" alt="IP 详情页：纯净度评分、风险标记、IP 属性，以及按网络分段的线路追踪">
  </picture>
</p>

点卡片右上角的类型标签（家宽 / 机房 / 移动，带小箭头），卡片会翻到背面的 IP 详情，点「返回」翻回来。关掉菜单后会自动回到正面。

**纯净度**

- 0–100 分，分为纯净 / 良好 / 一般 / 较差四档，下面列出每一项扣分的原因
- 风险标记：机房 IP、代理标记、VPN、广播 IP、高风险
- IP 属性：原生 IP 还是广播 IP（IP 所属 ASN 的注册国家和定位国家是否一致）、网络类型（住宅宽带 / 移动网络 / 数据中心…）、风险值、近期使用这个 IP 的设备数、IP 段、反向解析、时区

评分由 NetBar 根据 ip-api.com、proxycheck.io、ip2location.io、ip.guide 的标记估算，只用作参考。这几个接口都不需要注册，只在打开详情页时查询当前出口 IP，同一个 IP 10 分钟内不会重复查询。

**线路追踪**

用系统自带的 `traceroute` 探测本机直连到出口 IP 的路径，再批量查出每一跳的归属，按网络合并成一条时间线：局域网 → 运营商内部网络 → 各运营商 / 骨干网 → 终点，每段显示国家、城市、ASN、跳数和延迟。

能认出常见骨干网：中国电信 163 / CN2 / CTGNet、中国联通 169 / 9929 / CUG、中国移动 CMNET / CMI / CMIN2，以及 NTT、Lumen、Telia、Cogent、HE、PCCW、TATA 等。CN2、9929、CMIN2 等标为「精品线路」。

- 路由追踪不经过系统代理，看到的是从你这里到出口 IP 所在网络的直连路径
- 开着代理软件的 TUN 模式时，探测包会被它接管，路径可能不完整，页面上会提示
- 很多服务器不回应探测，最后几跳显示为未响应是正常的

## 安全防护：危险出口自动断网

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/killswitch-dark.png">
    <img src="docs/killswitch-light.png" width="760" alt="检测到机房 IP 后自动断网，可一键恢复放行">
  </picture>
</p>

出口 IP 一旦命中下面的条件，NetBar 会立刻断开本机所有出站网络，菜单栏变成红色「已断网」，并弹出系统通知。在代理里切换到安全的节点后，点卡片上的「检测并恢复」：NetBar 短暂放行、检测当前出口，安全才恢复网络，否则立即重新断网（见下文）。

| 触发条件 | 默认 |
|---|---|
| 机房 IP | 开 |
| 危险地区（可勾选常见地区，或自定义国家 / 地区代码） | 中国大陆（CN）、朝鲜（KP）、缅甸（MM） |
| 危险地区也按运营商注册地判断：地址在泰国、运营商（ASN）注册在缅甸，也算缅甸 | 开 |
| 被标记为代理 / VPN 的 IP | 关 |
| 类型未知的 IP | 关 |

在「设置 → 安全防护」里调整；总开关是「危险出口时自动断网」，也可以「立即断网」手动断开。

**可信出口与锁定**：数据库对类型、国家的判断不可能百分之百准确。如果你知道自己正常的出口是哪个网络，把它设为可信，比依赖判断可靠得多：

- **可信出口**：列表里的网络（按 ASN）不会触发断网，也不检查其他条件。断网时卡片上点「信任这个出口网络并恢复」，或者在「设置 → 安全防护 → 信任当前出口」添加；点列表里的网络可以移除。
- **菜单栏显示**：当前出口是可信出口时，菜单栏用一个绿点代替类型标签（例如「🇹🇭 泰国 ●」）。卡片里仍显示真实的线路类型，标签下注明「可信出口」。
- **锁定：只允许可信出口**：打开后，出口只要变成可信列表以外的网络就立即断网，不管它被判成什么类型、哪个国家，其他触发条件不再生效。第一次打开时会自动把当前出口加进可信列表。

例如平时用泰国 JasTel 的出口：信任 JasTel 并打开锁定，代理一旦切到其他任何网络（比如 AS133524 这种 IP 租赁网络）都会立即断网。

**断网组件**：第一次打开 NetBar 时会自动弹出管理员授权框安装（App 更新后组件有变化也会自动提示更新），输入一次密码即可。装好后卡片下方的「断网防护」状态卡显示绿色「已就绪」，下面一行是当前的触发条件。如果当时点了取消，之后启动不会再自动弹出，可以点卡片里的「安装」按钮，或者「设置 → 安全防护 → 安装断网组件…」。它会安装：

- `/Library/PrivilegedHelperTools/local.netbar.pf`：只会执行几个固定 pf 防火墙操作的脚本（断网的 `block` / `unblock` / `status`，WebRTC 的 `webrtc-allow` / `webrtc-bind` / `webrtc-block` / `webrtc-status`），root 所有，普通用户改不了
- `/etc/sudoers.d/netbar`：只允许当前用户免密码执行上面这几个命令

之后断网、恢复都不再需要密码。不用了可以在同一个菜单里「卸载断网组件…」，两个文件都会删除（WebRTC 拦截规则也会一起清掉，模式回到「允许」），之后启动也不会再自动安装。关闭「危险出口时自动断网」并且 WebRTC 是「允许」时同样不会自动安装。

**断网是怎么做的**：在 macOS 自带的 pf 防火墙里加载一组规则（锚点 `com.apple/250.NetBarKillSwitch`），拦截所有出站连接并断开已有连接，只放行本机回环、DHCP 和局域网地址（10/8、172.16/12、192.168/16、链路本地、组播）。代理软件的 TUN 模式和它自己的上游连接也会一起被拦住。

**需要知道的限制**

- 从出口变危险到被发现有几秒的间隔：网络切换、代理设置变化 1–3 秒；代理里切换节点靠「快速检测出口变化」，3–5 秒（关掉快速检测则最多要等一个刷新间隔）。这段时间里的流量拦不住。
- 断网期间所有出站连接都被拦住，包括代理连到新节点的连接，所以 NetBar 不知道新节点是否已经连上，也不会自动恢复。
- **检测并恢复**：短暂放行，先用快速检测看出口有没有变（通常不到 1 秒），变了再做完整判断（1–3 秒）。新出口安全就保持恢复；出口没变、仍不安全或检测不到，就立即重新断网，横幅上写明检测结果和放行了多久。检测到的新出口会显示在卡片里。放行的这一两秒里其他程序的连接也能发出去，和平时发现出口变化的间隔相当。
- **自动检测恢复**（「设置 → 安全防护 → 断网后自动检测，安全就恢复」，默认打开）：自动断网后 1 分钟检测一次，之后隔 2 分钟，再之后每 5 分钟一次，过程和「检测并恢复」一样，出口安全就自动恢复并弹出通知。人不在电脑前时，比如 VPN / TUN 掉线后又恢复，或代理换回了安全节点，网络也能自己恢复。横幅上显示下一次检测的时间。手动「立即断网」不会自动恢复。
  - 断网期间代理连不上节点，自己的测速、自动选择节点也做不了，所以如果代理一直停在不安全的节点上，自动检测只会反复确认后重新断网。
- **强制恢复**（横幅右下角，或「设置 → 安全防护」）：不检测直接恢复，被拦截的这个 IP 也会放行，直到出口 IP 变化后才重新检查。
- 退出 NetBar 不会解除断网；重启电脑会清掉 pf 规则，断网随之解除。
- 没装断网组件时，命中条件只会提醒，不会断网。

## WebRTC：允许 / 跟随出口 IP / 禁用

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/webrtc-dark.png">
    <img src="docs/webrtc-light.png" width="760" alt="WebRTC 菜单：允许、跟随出口 IP、禁用，以及网页通过 WebRTC 能看到的 IP">
  </picture>
</p>

网页可以通过 WebRTC 向 STUN 服务器询问「我的公网 IP 是多少」。这类请求走 UDP，代理软件开的是**系统代理**（不是 TUN）时，它们会绕过代理直接从 Wi-Fi / 有线网卡发出去，网页就能看到你的真实 IP，即使出口 IP 显示的是代理。

菜单里的「WebRTC」可以切换三种模式：

| 模式 | 效果 |
|---|---|
| 允许（默认） | 不做限制 |
| 跟随出口 IP | 拦截从物理网卡直接发出的 STUN / TURN 请求；走 TUN / VPN 隧道的不受影响。网页通过 WebRTC 看到的只会是出口 IP（或者什么都拿不到），不会是真实 IP |
| 禁用 | 拦截所有网卡上的 STUN / TURN 请求，网页拿不到任何公网 IP。依赖 WebRTC 的视频通话、屏幕共享类网站可能连不上 |

**检测**：NetBar 会用和浏览器相同的 STUN 请求检查「网页通过 WebRTC 能看到的 IP」，结果显示在卡片下方的「WebRTC」状态卡和菜单顶部：

- 绿色「无泄露」：网页看到的和出口 IP 一致，或者拿不到公网 IP
- 绿色「已拦截」：选了「跟随出口 IP」或「禁用」，网页拿不到公网 IP
- 橙色「IP 不一致」：网页能看到另一个 IP（通常是真实 IP，状态卡里会显示），同时会弹一次系统通知。改成「跟随出口 IP」即可

出口 IP 变化、网络或代理设置变化时会重新检测，也可以在菜单里点「重新检测」。

**怎么做的**：和断网一样用 pf 防火墙，规则放在单独的锚点 `com.apple/251.NetBarWebRTC`，和断网互不影响。拦截的是 STUN / TURN 的标准端口（3478、3479、5349、5350）和 Google 的 STUN 端口（19302–19309），局域网地址不拦截。第一次选「跟随出口 IP」或「禁用」时如果还没装组件，会弹一次管理员授权框安装（和断网用的是同一个组件）。重启电脑后 pf 规则会清空，NetBar 启动时会按你选的模式重新加载。

**需要知道的限制**

- 拦截按端口判断，覆盖绝大多数网站和检测工具；个别网站把 STUN 放在其他端口上时拦不住。想要彻底让 WebRTC 走代理，最稳的办法是代理软件开 TUN 模式，再配合「跟随出口 IP」。
- 只影响新的连接，已经在进行中的通话不会被打断。
- 浏览器里的 WebRTC 接口本身还在，只是拿不到 IP；局域网 IP 现在的浏览器默认已经用 mDNS 隐藏了。

## 界面

- 菜单栏：`韩国` + 彩色类型标签（家宽绿 / 移动蓝 / 机房橙 / 未知灰），断网、检测失败时显示对应图标
- 下拉卡片：国旗与地区、类型标签（点击翻到 IP 详情）、大号 IP（一键复制）、运营商、ASN、网络接口、内网 IP（点击复制）、检测耗时（绿 / 橙 / 红）、更新时间、最近 5 次 IP 变化（点击复制）
- 状态卡：信息下方并排两张卡片。「断网防护」显示已就绪（绿）/ 未安装（橙，带安装按钮）/ 已关闭（灰）/ 已断网（红），下面一行是触发条件；「WebRTC」显示无泄露 / 已拦截（绿）/ IP 不一致（橙），下面一行是当前模式和检测结果
- 断网时：卡片顶部红色横幅显示原因、「检测并恢复」按钮和上一次检测的结果；命中条件但没装断网组件时显示橙色提醒
- 有新版本时：卡片顶部蓝色横幅「发现新版本」和「立即升级」按钮，菜单里多出「升级到 x.y.z」
- 菜单：立即刷新 ⌘R、复制出口 IP ⌘C、WebRTC（三种模式和检测结果）、设置（刷新间隔、菜单栏显示国旗 / 城市 / IP、安全防护、IP 变化时通知、开机启动、自动检查更新，底部显示当前版本号）、检查更新…、退出 ⌘Q

## 代码结构

- `Sources/Lookup.swift`：数据模型、IP 查询、线路类型判断、偏好设置
- `Sources/UI.swift`：菜单栏彩色徽章、下拉信息卡片（SwiftUI）
- `Sources/KillSwitch.swift`：安全防护规则、断网组件调用与安装、内网 IP 读取
- `Sources/WebRTC.swift`：WebRTC 三种模式、组件调用、STUN 检测
- `Sources/Updater.swift`：应用内升级（检查 GitHub Releases、下载校验、替换重启）
- `Sources/Detail.swift`：IP 详情数据（纯净度评分、IP 属性、路由追踪与逐跳归属）
- `Sources/DetailView.swift`：卡片翻转动画和 IP 详情页
- `Sources/main.swift`：菜单栏入口、网络 / 代理变化监听、定时刷新、自动断网、菜单
- `Resources/netbar-pf.sh`：断网组件（断网和 WebRTC 的 pf 规则），`Resources/install-helper.sh`：安装 / 卸载脚本
- `tools/make_icon.swift`：生成应用图标（第一次构建时自动执行，删掉 `build/AppIcon.icns` 会重新生成）
- `tools/screenshots.sh`：用示例数据重新生成 `docs/` 下的 README 截图

## 调试

- `NETBAR_DEBUG=1 build/NetBar.app/Contents/MacOS/NetBar`：把标题变化和防护触发打印到终端
