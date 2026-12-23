# 真机验证

脚本和 WebUI 的改动都要在真机上验证（AGENTS.md "技术栈"）。本文记录做法和已踩过的坑；结论来自作者的设备：OnePlus CPH2723（Android 16，arm64），管理器 KernelSU Next（`com.rifsxd.ksunext`），WebView Chrome 153。

## 隐私（先读）

设备上的 `override.yaml`、`config.yaml`、`providers/` 缓存与 `secret` 含订阅链接（带 token）与 API 密钥，不能进入对话、日志或仓库：

- 不输出编辑页表单的值、`override.yaml` 原文、订阅缓存内容；需要时只输出统计（数量、类型分布）或测试数据。
- 不用 `ps` 查看 mihomo 的完整命令行；调用 API 时 secret 只在设备 shell 内展开（`printf 'Authorization: Bearer %s' "$(cat secret)" | curl -H @- ...`）。
- 测试只用 `test-` 开头的假订阅 / 假规则；需要验证真实订阅时，只检查节点数等结果。

## 构建与安装

- `./build.sh` 生成 `dist/mihomo-ksu-v0.0.0-dev.zip`。作者的 Mac 直连 `release-assets.githubusercontent.com` 不稳定，失败时临时走本机代理：`https_proxy=http://127.0.0.1:6152 ./build.sh`（不改 `build.sh`）。
- `adb push dist/*.zip /sdcard/Download/`，在管理器中安装后**重启**。WebUI（`webroot/`）和脚本在重启前不会更新。
- 开发版不带 `updateJson`，管理器不会提示更新、装回正式版（decisions #8）。
- 重启后要在手机上输入密码解锁，adb 才能用；脚本里用 `adb wait-for-device` 加轮询 `sys.boot_completed` 等待。
- 验证 `customize.sh` 的输出时，可以不经管理器：`su -c '/data/adb/ksud module install <zip>'`，输出与管理器中相同（管理器调用的就是它），额外多出安装器 `unzip` 的 `inflating` 行。安装前在一个安装周期内再次安装时，"旧版本"显示的是上次待生效的版本：安装器会把新 `module.prop` 先拷进模块目录。
- 模拟首次安装：先 `ctl.sh stop`，把数据目录与模块目录的 `module.prop` 临时改名，安装、检查后删除新建的数据目录、改回原名，再 `ctl.sh start`。
- 同时只能有一个 Tun 代理模块在运行（decisions #2），旧的 `Clash` 模块已卸载。

## 开发时同步（不重装）

`tools/sync-webroot.sh` 把 `webui/` 复制到已安装模块的 `webroot/`，保持安装器设置的属主 `root:root`、权限 644 与 SELinux 上下文 `u:object_r:system_file:s0`；加 `--module` 同时同步 `service.sh`、`action.sh`、`scripts/*.sh`（755）。之后在 WebUI 里刷新即可。

- 这会让设备上的模块与已安装的 zip 不一致；发布前的验证要重新构建并安装 zip。
- **当前状态（2026-12-23）**：设备上安装的是 GitHub Release 的 `v0.4.0` 正式版（带 `updateJson`，管理器会提示更新），没有开发同步。

## 模拟残留路由规则

用于验证 decisions #12。表 1999 对应的接口不存在，规则排在所有同类规则之前：

```sh
ip -4 rule add pref 28000 fwmark 0x0/0xffff iif lo table 1999
# 任何路由变化都会让运行中的 mihomo 重新检测出口；用一条不影响流量的测试路由触发
ip route add unreachable 203.0.113.0/24 table 1998; ip route del unreachable 203.0.113.0/24 table 1998
```

- 日志出现 `default interface lost by monitor` 即已复现断网。不要用重启来触发：`ctl.sh start` 会先清理规则。
- 手动撤销：`ip -4 rule del pref 28000`，再触发一次重新检测。
- 管理器中的"操作"按钮：KernelSU Next 模块列表里，卡片底部左侧的终端图标；上方的"执行"只是标签，**同一行右侧是卸载按钮**，点击前先截图核对坐标。
- 测试结束（包括中途失败）必须撤销模拟规则、关闭飞行模式，并确认能联网。

## WebView 调试（在页面里执行 JS）

1. KernelSU Next：设置中同时打开"开发者选项"和"WebView 调试"（两者都要开，管理器源码中为 `developerOptionsEnabled && enableWebDebugging`）。
2. 打开模块 WebUI，**保持在前台且屏幕亮着**；WebView 在后台或熄屏时会接受连接但不响应。
3. `node tools/cdp.mjs [--reload] <file.js>`：自动找到 `webview_devtools_remote_*` 并 `adb forward`，在页面中执行文件里的表达式，输出结果和页面报错（忽略 `/favicon.ico` 的 404，WebView 总会请求它）。
   - 文件中用 `(async () => { ... })()` 包裹；每次执行共享同一个全局作用域，顶层 `const` 第二次执行会因重复声明报错。
   - 页面的 ES module 可以动态导入并直接调用，例如 `const m = await import('./draft.js')`。

## 真实触摸

导航、返回键、输入法相关的验证必须用真实触摸：

- `adb shell input tap X Y`：`X = cssX × devicePixelRatio`，`Y = cssY × devicePixelRatio + 状态栏高度`。WebView 从状态栏下方开始；该设备状态栏 135 设备像素（`adb shell dumpsys window | grep statusBars`），`devicePixelRatio` 约 2.975。不加偏移会点到上方的元素。
- **不要用 JS 的 `click()` 去打开视图再测返回键**：没有用户手势时 `history.pushState` 加的记录会被 Chromium 的历史记录干预机制跳过，返回键因 `canGoBack()` 为 false 直接关闭 WebUI。用真实触摸打开时正常。
- **不要用 `adb shell input text`**：中文输入法会把字符转成全角。先真实点击输入框（弹出键盘），再用 JS 设置 `value` 并派发 `input` 事件。
- 输入法：KernelSU Next 消费了窗口 insets，键盘弹出时 WebView 不缩小，页面拿不到键盘高度（`innerHeight`、`visualViewport`、VirtualKeyboard API、`interactive-widget` 均无效）。因此带输入的表单用全屏页（`plans/c5-webui.md` 已定事项）。
- 截图：`adb exec-out screencap -p > shot.png`；截图会包含屏幕上的真实数据，测试真实配置时注意隐私。
- 系统文件选择器（`<input type=file>` 打开的 DocumentsUI）：测试文件 `adb push` 到 `/sdcard/Download/`（最新的排在最前），用 `adb exec-out uiautomator dump /dev/tty` 找到 `text="<文件名>"` 的 `bounds` 再点击；文件不在屏幕内时找不到，不要盲点。
- 清理 `/sdcard` 上的测试文件用非 root 的 `adb shell rm`：root 删除不会同步媒体库，选择器里会留下已不存在的条目（可用 `content query --uri content://media/external/file` 查看）。

## 用真实配置测试保存

1. 备份：`for f in override.yaml config.yaml config.base.sha256; do cp -p $D/$f $D/$f.pretest; done`（`D=/data/adb/mihomo-ksu`，root）。
2. 测试（在 WebUI 中保存会写入真实配置并热重载）。
3. 恢复：`for f in ...; do mv $D/$f.pretest $D/$f; done`，然后 `scripts/ctl.sh restart`；确认没有 `*.pretest` / `*.tmp` 残留，并检查节点数（`GET /providers/proxies`）。

不要用 `*.tmp` 命名备份：保存流程使用 `override.yaml.tmp` / `config.yaml.tmp`。

## 脚本的沙盒测试

模块脚本先在 `/data/local/tmp` 的沙盒里测：复制脚本，把 `scripts/env.sh` 的 `MODDIR`、`DATA` 指向沙盒，用桩替换 `ctl.sh` 或 `iptables`。

- `adb push` 不会推送空目录，沙盒里需要的空目录在设备上 `mkdir -p`。
- 清理 `inotifyd` 时按 `/proc/<pid>/cmdline` 匹配沙盒路径，不要用 `pkill -f <路径>`：它会匹配到 adb 命令行本身。
- `mihomo -t` 可在 PC 上用 macOS 版 mihomo 校验配置（关掉 `tun`）；Android 上的行为以真机为准。

## PC 上的端到端合并检查

单元测试用手写的对象，覆盖不到 YAML 解析与 mihomo 的实际校验（C5.1 曾因此漏掉 js-yaml 5 默认不支持合并键）。改动合并规则或 `base.yaml` 后，在 PC 上用真实文件走一遍：

1. 从已校验的 tarball 取出 js-yaml：`tar xzf .cache/js-yaml-<ver>.tgz package/dist/browser/js-yaml.esm.min.mjs`（`.cache/` 由 `build.sh` 生成）。
2. 写一个临时的 Node 脚本：`import { merge } from '<repo>/webui/merge.js'`，用 `loadAll(text, undefined, { schema: CORE_SCHEMA.withTags(mergeTag) })` 解析 `module/base.yaml` 和测试用 override，`dump(merge(...), { noRefs: true, lineWidth: -1 })` 写出 `config.yaml`。
3. 把 `config.yaml` 里的 `tun.enable` 改为 `false`，用 macOS 版 mihomo 校验：`mihomo -t -d <dir> -f config.yaml`（`<dir>` 中放 `GeoIP.dat`、`GeoSite.dat`，可从 `.cache/latest/` 复制；macOS 版从 MetaCubeX/mihomo 的 release 下载 `mihomo-darwin-arm64-<ver>.gz`）。

临时脚本和下载的二进制放在仓库之外，不提交。

## 设备上的有用命令

- 内核状态：`su -c /data/adb/modules/mihomo-ksu/scripts/ctl.sh status`。
- fake-ip 是否生效：`ping -c1 www.google.com` 解析到 `198.18.x.x`。
- 私人 DNS：`settings get global private_dns_mode`（`null` 表示未设置，按自动模式）；实际模式看 `su -c "dumpsys dnsresolver"`。
- 规则顺序：`GET /rules`；订阅节点数：`GET /providers/proxies`。
- 以其他 uid 发请求（验证排除应用等按 uid 分流的功能）：`su -G 3003 <uid> -c 'curl ...'`。不加 inet 组（3003）连 DNS 都查不了；普通应用的 uid 在后台常被系统限制联网，连接超时，可改用 shell（uid 2000，包名 `com.android.shell`）。看是否经过 mihomo：用独特的域名请求后在 `log/mihomo.log` 中计数。
