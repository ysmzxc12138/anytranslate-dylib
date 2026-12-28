# AnyTranslate — iOS 17+ 证书注入版翻译 dylib

面向**非越狱**设备的动态库插件：编译产出 `libAnyTranslate.dylib`，通过 `LC_LOAD_DYLIB` 注入到目标 App 并用你的开发者证书重签名安装。无需 Theos / PreferenceLoader / 越狱环境。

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

压缩包本身是源码，必须编译才能变成 Mach-O 格式的 `.dylib`，不能直接改扩展名。用 GitHub Actions 的 `macos-14` Runner（自带 Xcode / iOS 17 SDK）即可云端产出：

1. 新建 GitHub 仓库（公开仓库免费；私有仓库也有每月免费额度）
2. 把本目录下**所有内容**（含 `.github/`）上传到仓库根目录：
   ```bash
   git init && git add . && git commit -m "AnyTranslate"
   git branch -M main && git remote add origin https://github.com/<你>/<仓库>.git
   git push -u origin main
   ```
3. 打开仓库 **Actions → Build AnyTranslate dylib → Run workflow**（push 也会自动触发）
4. 等待约 1–2 分钟，在本次运行页面底部 **Artifacts → `libAnyTranslate.dylib`** 下载

该 dylib 是**未签名**的，注入时由 `inject.py --sign` 或 Sideloadly / AltStore 用同一证书统一重签即可，无需在 GitHub 配置证书。

> 进阶：`.github/workflows/build-signed-ipa.yml` 可在云端直接完成「编译 → 注入 → 证书重签 → 输出可安装 IPA」。需在仓库 Secrets 中配置 `SIGN_P12_BASE64`、`SIGN_P12_PASSWORD`、`SIGN_MOBILEPROVISION_BASE64`（生成命令：`base64 -i cert.p12 | tr -d '\n'`），然后 Run workflow 填入已解密 IPA 的 HTTPS 直链。

### 方式 B：本地 macOS 编译

#### 1. 编译 dylib（macOS + Xcode）

```bash
cd AnyTranslateSideload
# 查看证书 Common Name: security find-identity -v -p codesigning
./build.sh "iPhone Developer: Your Name (TEAMID)"
# 产物: libAnyTranslate.dylib
```

#### 2. 注入 IPA 并重签

```bash
pip3 install lief
python3 inject.py \
  --ipa /path/to/App.ipa \
  --dylib ./libAnyTranslate.dylib \
  --out /path/to/App-injected.ipa \
  --sign "iPhone Developer: Your Name (TEAMID)"
```

`inject.py` 会自动：
1. 检查 FairPlay 加密（已加密的 IPA 会提示先解密）
2. 向主程序 Mach-O 添加 `LC_LOAD_DYLIB = @executable_path/Frameworks/libAnyTranslate.dylib` 与 `LC_RPATH = @executable_path/Frameworks`
3. 把 dylib 放进 `Frameworks/` 并保留原 entitlements
4. 用同一证书重签 dylib 与主 App（同 Team ID 可通过 Library Validation）

**也可以不传 `--sign`**，把生成的 IPA 和 `libAnyTranslate.dylib` 交给 Sideloadly / AltStore / ESign 的「注入 dylib」功能重签安装。

#### 3. 使用

1. 打开注入后的 App，长按任意文本框或网页选中文字
2. 菜单中会出现「**翻译**」和「**翻译设置**」
3. 点击「翻译」弹出结果卡片：顶部横向按钮**即时切换引擎**，底部可切换目标语言、复制、重试或进入设置
4. 点击「翻译设置」：配置默认引擎、目标语言、菜单文字、各引擎密钥，以及「复制配置 / 从剪贴板导入配置」（方便多个 App 之间迁移密钥）

## 翻译引擎

| 引擎 | 密钥 | 说明 |
| --- | --- | --- |
| Google 翻译 | 不需要 | 默认引擎，开箱即用，可自定义端点 |
| Apple 离线翻译 | 不需要 | iOS 14+ `Translation.framework`，需设备已下载离线语言包 |
| DeepL | Auth Key | 支持 Free / Pro 接口 |
| 有道翻译 | appKey + 密钥 | v3 SHA256 签名 |
| 百度翻译 | appid + 密钥 | MD5 签名 |
| OpenAI 兼容接口 | API Key + Endpoint + Model | 可填 OpenAI / DeepSeek / 本地 Ollama 的 `chat/completions` |

## iOS 17+ 注意事项

- **免费个人证书 7 天过期**，需用 AltStore 等工具自动续签，或改用企业证书；dylib 与主 App 必须用同一证书/Team ID 重签，否则启动会因 Library Validation 失败。
- **只能注入已解密 IPA**：App Store 下载的加密 IPA 需先获得解密版本（如自己开发的 App 导出包、或已授权的解密包）。
- **文本覆盖**：同时 Hook 旧版 `UIMenuController` 与 iOS 16+ 的 `UIEditMenuInteraction`（`editMenuForTextInRange:suggestedActions:`），覆盖原生 `UITextView` / `UITextField` / `WKWebView`；完全自绘长按菜单的 App 覆盖率因实现而异。
- **设置入口**：非越狱无法写入系统「设置」，所以所有配置都在应用内「翻译设置」中，且按 App 独立保存（NSUserDefaults），用配置复制/导入可快速同步密钥。
- **网络权限**：Google / DeepL / 有道 / 百度 / OpenAI 均需联网；若目标 App 限制了ATS，可改用允许外链的服务或在设置里替换端点。

## 目录结构

```
src/ATSwizzle.m                   # dylib 入口 + Method Swizzling 菜单注入
src/ATTextExtractor.m             # 选中文本提取（TextView / TextField / WKWebView）
src/ATCommon.m                    # 偏好存储、语言映射、HTTP 客户端、配置导入导出
src/ATTranslator.h / ATEngines.m  # 6 个翻译引擎实现与工厂
src/ATTranslateManager.m          # 调度与缓存
src/ATResultViewController.m      # 翻译结果浮层（即时切换引擎）
src/ATSettingsViewController.m    # 应用内设置面板
build.sh                          # 编译并签名 dylib
inject.py                         # IPA 注入 + 重签名
.github/workflows/build-dylib.yml # GitHub Actions 云端编译 dylib
.github/workflows/build-signed-ipa.yml # 可选：云端注入并签名 IPA
```
