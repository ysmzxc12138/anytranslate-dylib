# ☀ 太阳汉化 — iOS 17+ 证书注入版翻译 dylib

面向**非越狱**设备的动态库插件：编译产出 `太阳汉化.dylib`，通过 `LC_LOAD_DYLIB` 注入到目标 App 并用你的开发者证书重签名安装。无需 Theos / PreferenceLoader / 越狱环境。

## 它怎么运行

1. 启动时 dylib 的 constructor 执行 `ATInjector install`：**默认不安装任何 Method Swizzling**，只创建常驻悬浮球「🌞」、按需抓屏 Hook 与崩溃/运行日志器。所有新增类与 selector 均使用 `TYH` / `tyh_` 前缀，避免与其他插件类名或 Hook 撞名。
2. 悬浮球与面板直接挂载在宿主 keyWindow 上（不新增 UIWindow、不覆写 `hitTest`、不 Swizzle 系统 UI），每秒自检并在宿主重建窗口时自动重新挂载。**打开 App 就能看到悬浮球，即表示 dylib 已成功加载**。
   - **单击悬浮球**：按需抓取当前游戏画面一帧（Metal / OpenGL ES）→ Vision OCR → 翻译 → 在原位置叠中文；**再单击一次**：清除覆盖、恢复原始界面。抓不到画面时自动回退到「剪贴板截图」。
   - **长按悬浮球（0.45 秒）**：打开设置面板，可切换引擎、目标语言、开关、翻译剪贴板内容、测试翻译与详细设置。
3. **长按菜单 Hook 为可选增强**：在面板或详细设置中打开「长按菜单翻译」后才会安装 Swizzle（用 `tyh_` 前缀）；随时可关，关闭后 Swizzle 自动直通原实现。若同时装了其他会 Hook 菜单的修改插件，建议保持关闭，用「翻译剪贴板内容」即可正常翻译。
4. **游戏画面通用汉化**：
   - **单击悬浮球一键翻译**：Hook Metal `presentDrawable:` / OpenGL ES `presentRenderbuffer:`，仅在点击时抓取一帧，转为图像后由 Apple Vision 离线识别英文与坐标 → 用当前引擎翻译 → 在原位置叠中文浮层（触摸穿透，不挡操作）；再单击还原。抓帧失败时回退到「剪贴板截图」或 UIKit 快照。
   - **Unity 实时 Hook（可选，默认关闭）**：对 Unity IL2CPP 游戏，Hook `UnityEngine.UI.Text.set_text` / `TMPro.TMP_Text.set_text`，从译文缓存自动替换字符串，无需截屏；游戏自带字体若不含中文字形会显示 □□□，此时请关闭并改用单击抓屏翻译。
5. 日志写入宿主 App `Documents/tyh_crash.log` 与 `Documents/tyh_trace.log`（同时备份 `/tmp/tyh_crash.log`）；发生崩溃后下次启动会自动把堆栈复制到剪贴板，也可在面板「查看 / 复制崩溃与运行日志」中查看。

## 支持范围（重要）

| 项目 | 支持 |
| --- | --- |
| iOS 版本 | iOS 15–18（针对 iOS 17+ 验证设计，最低部署目标 15.0） |
| 架构 | arm64 |
| 安装方式 | 个人开发者免费证书 / 企业证书重签名（AltStore、Sideloadly、ESign、iOS App Signer 或 `codesign`） |
| 可注入目标 | 你拥有或已获授权的第三方 App IPA（需已解密） |
| 不支持 | 系统 App（SpringBoard / Safari / 设置）、App Store 未解密 IPA、全局注入 |

> 本工程仅供你对自己拥有或已获授权的 App 做本地化/功能扩展使用，请遵守 Apple 开发者协议与适用法律。

## 快速开始

### 方式 A：GitHub Actions 云端编译（无需 Mac，推荐）

压缩包本身是源码，必须编译才能变成 Mach-O 格式的 `.dylib`，不能直接改扩展名。用 GitHub Actions 的 `macos-latest` Runner（自带 Xcode / iOS SDK）即可云端产出：

1. 新建 GitHub 仓库（公开仓库免费）
2. 把本目录下**所有内容**（含 `.github/`）上传到仓库根目录：
   ```bash
   git init && git add . && git commit -m "太阳汉化"
   git branch -M main && git remote add origin https://github.com/<你>/<仓库>.git
   git push -u origin main
   ```
3. 打开仓库 **Actions → Build 太阳汉化 dylib → Run workflow**（push 也会自动触发）
4. 等待约 1–2 分钟，在 **Artifacts → `太阳汉化.dylib`** 下载

该 dylib 是**未签名**的，注入时由 `inject.py --sign` 或 Sideloadly / AltStore 用同一证书统一重签即可，无需在 GitHub 配置证书。

> 进阶：`.github/workflows/build-signed-ipa.yml` 可在云端直接完成「编译 → 注入 → 证书重签 → 输出可安装 IPA」。需在仓库 Secrets 中配置 `SIGN_P12_BASE64`、`SIGN_P12_PASSWORD`、`SIGN_MOBILEPROVISION_BASE64`（生成命令：`base64 -i cert.p12 | tr -d '\n'`），然后 Run workflow 填入已解密 IPA 的 HTTPS 直链。

### 方式 B：本地 macOS 编译

#### 1. 编译 dylib（macOS + Xcode）

```bash
cd AnyTranslateSideload
# 查看证书 Common Name: security find-identity -v -p codesigning
./build.sh "iPhone Developer: Your Name (TEAMID)"
# 产物: 太阳汉化.dylib
```

#### 2. 注入 IPA 并重签

```bash
pip3 install lief
python3 inject.py \
  --ipa /path/to/App.ipa \
  --dylib ./太阳汉化.dylib \
  --out /path/to/App-injected.ipa \
  --sign "iPhone Developer: Your Name (TEAMID)"
```

`inject.py` 会自动：
1. 检查 FairPlay 加密（已加密的 IPA 会提示先解密）
2. 向主程序 Mach-O 添加 `LC_LOAD_DYLIB = @executable_path/Frameworks/太阳汉化.dylib` 与 `LC_RPATH = @executable_path/Frameworks`
3. 把 dylib 放进 `Frameworks/` 并保留原 entitlements
4. 用同一证书重签 dylib 与主 App（同 Team ID 可通过 Library Validation）

**也可以不传 `--sign`**，把生成的 IPA 和 `太阳汉化.dylib` 交给 Sideloadly / AltStore / ESign 的「注入 dylib」功能重签安装。

> 若某个注入工具不兼容中文文件名，可把 `太阳汉化.dylib` 改为任意英文名（如 `libAnyTranslate.dylib`），`inject.py` 会按传入文件名自动写入加载路径。

#### 3. 使用

1. 打开注入后的 App，右上角附近出现 🌞 emoji 悬浮球（可拖动、自动吸附边缘）
2. **单击悬浮球 = 一键翻译当前画面**；画面叠上中文后**再单击 = 恢复原始界面**；**长按悬浮球 = 打开设置面板**。若自动抓帧失败，会提示并回退到剪贴板截图（先截屏并点「复制」）
3. **长按悬浮球展开面板**：
   - 直接点选 6 个翻译引擎，即时切换并记住选择
   - 选择目标语言、切换总开关 / 悬浮球 / 显示原文 / 长按菜单翻译（默认关）
   - **复制任意文本 → 点「翻译剪贴板内容」**，无需 Hook 即可翻译，结果可一键复制
   - 用「测试翻译」验证当前引擎是否正常，失败会显示具体原因
   - 「查看 / 复制崩溃与运行日志」用于排查与其他插件的冲突
   - 「详细设置」可配置各引擎密钥、菜单文字、复制/导入配置
4. 如需长按选词翻译：在面板打开「长按菜单翻译」，然后长按选中文本 → 点「翻译」弹出结果卡片，顶部也可即时换引擎
5. **游戏画面汉化补充**：
   - 面板里「识别剪贴板截图」可手动识别一张截图；「清除 OCR 中文覆盖」等同再单击悬浮球
   - Unity 游戏可选：打开「Unity 实时 Hook」开关，重启游戏后自动预热译文缓存；若中文显示为 □□□ 说明游戏字体缺中文字形，请关闭该开关改用单击抓屏翻译
   - 建议把引擎切到「Apple 离线翻译」，抓屏 OCR / Unity 场景无需网络与密钥

## 翻译引擎

| 引擎 | 密钥 | 说明 |
| --- | --- | --- |
| Google 翻译 | 不需要 | 默认引擎，开箱即用，可自定义端点 |
| Apple 离线翻译 | 不需要 | iOS 14+ `Translation.framework`，需设备已下载离线语言包 |
| DeepL | Auth Key | 支持 Free / Pro 接口 |
| 有道翻译 | appKey + 密钥 | v3 SHA256 签名 |
| 百度翻译 | appid + 密钥 | MD5 签名 |
| OpenAI 兼容接口 | API Key + Endpoint + Model | 可填 OpenAI / DeepSeek / 本地 Ollama 的 `chat/completions` |

## 排查「没看到效果」

| 现象 | 原因与处理 |
| --- | --- |
| 打开 App 完全没有悬浮球 | dylib 未被加载：确认 IPA 已解密、已添加 `LC_LOAD_DYLIB`、dylib 与主 App 同证书/Team ID 重签、未违反 Library Validation |
| 有悬浮球但长按菜单没有「翻译」 | 「长按菜单翻译」默认关闭（为保证与其他插件共存）；在面板打开该开关，或用「翻译剪贴板内容」直接翻译 |
| 和其他修改插件一起装会闪退 | 保持「长按菜单翻译」关闭（默认即为关闭），用「翻译剪贴板内容」；若仍崩溃，下次启动会把 `tyh_crash.log` 堆栈自动复制到剪贴板，把堆栈发来即可精确定位 |
| 翻译测试提示网络/HTTP 错误 | 检查所选引擎是否需要密钥、设备联网与 ATS 限制；Google 端点可在详细设置里替换 |
| 悬浮球挡住界面 | 拖到屏幕边缘，或在面板里关闭「显示悬浮球」；关闭后可通过长按菜单「太阳汉化设置」重新打开 |
| 游戏页面没有任何翻译 | 游戏文字是引擎画进画面的像素，不是系统文本控件；**单击悬浮球**自动抓帧 OCR，或 Unity 游戏开启「Unity 实时 Hook」 |
| 单击悬浮球后提示抓不到画面 | 游戏渲染路径未使用 Metal `presentDrawable:` / OpenGL ES `presentRenderbuffer:`；先截屏并点「复制」，再点「识别剪贴板截图」 |
| OCR 显示未识别到文字 | 确认复制的是截图而非文字；艺术字/描边字识别率会下降，可放大截图清晰度后重试 |
| Unity Hook 开启后中文变 □□□ | 游戏自带字体不含中文字形；关闭「Unity 实时 Hook」，改用截屏 OCR |

## iOS 17+ 注意事项

- **免费个人证书 7 天过期**，需用 AltStore 等工具自动续签，或改用企业证书；dylib 与主 App 必须用同一证书/Team ID 重签，否则启动会因 Library Validation 失败。
- **只能注入已解密 IPA**：App Store 下载的加密 IPA 需先获得解密版本（如自己开发的 App 导出包、或已授权的解密包）。
- **文本覆盖**：可选 Hook 旧版 `UIMenuController` 与 iOS 16+ 的 `UIEditMenuInteraction`（`editMenuForTextInRange:suggestedActions:`），覆盖原生 `UITextView` / `UITextField` / `WKWebView`；默认关闭以保证与其他插件共存，可改用剪贴板翻译。
- **设置入口**：非越狱无法写入系统「设置」，所有配置都在悬浮球面板与详细设置中，且按 App 独立保存（NSUserDefaults），用配置复制/导入可快速同步密钥。
- **网络权限**：Google / DeepL / 有道 / 百度 / OpenAI 均需联网；若目标 App 限制了 ATS，可改用允许外链的服务或在设置里替换端点。

## 目录结构

```
src/ATSwizzle.m                   # dylib 入口（默认零 Swizzle）+ 可选菜单 Hook
src/TYHFloatingPanel.m            # 悬浮球 + 展开面板（引擎切换/语言/开关/剪贴板翻译）
src/TYHCrashLog.m                 # 崩溃堆栈与运行心跳日志（纯 ASCII 路径）
src/TYHScreenCapture.m            # Metal/OpenGLES 按需抓一帧 + UIKit 兜底
src/TYHOCR.m                      # 通用截屏 OCR（Vision）+ 中文浮层覆盖
src/TYHUnityHook.m                # Unity IL2CPP set_text 实时替换（可选）
src/ATTextExtractor.m             # 选中文本提取（TextView / TextField / WKWebView）
src/ATCommon.m                    # 偏好存储、语言映射、HTTP 客户端、配置导入导出
src/ATTranslator.h / ATEngines.m  # 6 个翻译引擎实现与工厂
src/ATTranslateManager.m          # 调度与缓存
src/ATResultViewController.m      # 翻译结果浮层（即时切换引擎）
src/ATSettingsViewController.m    # 应用内详细设置面板
build.sh                          # 编译并签名 dylib
inject.py                         # IPA 注入 + 重签名
.github/workflows/build-dylib.yml # GitHub Actions 云端编译 dylib
.github/workflows/build-signed-ipa.yml # 可选：云端注入并签名 IPA
```
