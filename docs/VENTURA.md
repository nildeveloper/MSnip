# Ventura 分支维护与分发

本仓库的 `main` 保持跟踪上游；`feat/ventura-support` 是长期兼容分支。兼容代码和 Apple 原有公证发布流程分别维护。

## 一次性 GitHub 设置

1. 将 Fork 的默认分支设置为 `feat/ventura-support`（Settings → General → Default branch）；无需改动 `main`。默认分支上必须存在定时同步 workflow，否则 GitHub 不执行 schedule。
2. 在 Actions 启用 **Track upstream stable Release**。任务每日 UTC 03:17（北京时间 11:17）检查一次，也可手动 Run workflow。
3. 确认 Actions 的仓库策略允许该 workflow 声明的 `contents: write` 和 `actions: write` 权限。无需个人 PAT，也不上传签名证书或公证密钥。

## 工作流

- `main` 仅快进到上游 `main`（workflow 变化时人工同步）；兼容分支只跟踪上游 `xy-tuoren/MSnip` 最新正式 Release；检查版本标签和实际构建版本，自动合并标签指向的提交。合并冲突、上游 workflow 变更或版本不一致时停止，人工审查并处理。
- 通过 `GITHUB_TOKEN` 非强制推送兼容分支后，显式调度 `Ventura CI`，并绑定确切候选 SHA。已存在同名 Release（含草稿）或同一提交/标签已调度过时跳过，失败后手动重试，不重复消耗 macOS 构建额度。
- 兼容分支 push 不自动启动 CI；从 Actions 显式调度 Ventura CI，留空 release_tag 只生成测试制品，填写 release_tag 则同一次构建生成草稿。两个架构分别上传至 `MSnip-macOS-arm64` 和 `MSnip-macOS-x86_64` Artifact，包含 ZIP 和对应 SHA-256。
- 若 CI 是带 `release_tag` 的手动/自动调度，则双架构和各项测试全部成功后，由轻量 Linux Job 创建 **草稿** Release，不运行 Apple 公证，也不创建 Cask PR。公开包保持 ad-hoc 签名。发布资产包括两份独立的 ZIP 和 `SHA256SUMS.txt`。
- 草稿和正式 Release 均不覆盖；同上游版本重新打包，使用 `ventura-v1.5.3-r1`、`-r2` 等不同标签。自动同步默认仅草稿；真机验证后可在 GitHub 发布。若用户明确授权 CI 成功后直接发布，手动调度勾选 `publish_release` 并填写准确的 `expected_sha`，两个架构校验通过后标记为 Latest。已发布的下载链接及校验值不替换。

首次发版或手动重试：Actions → Ventura CI → Run workflow → 选择 `feat/ventura-support`，填写与 `scripts/bundle.sh` 的 VERSION 一致的 `release_tag`（例：`ventura-v1.5.3`），`expected_sha` 留空即可使用当前分支 SHA 创建草稿。直接发布必须同时填写具体 SHA 并启用 `publish_release`。上游 `ci.yml`、`release-tests.yml`、`release.yml` 保持原样；Fork 只新增 `ventura-ci.yml` 和 `upstream-sync.yml`。

## 本机固定签名安装

一次性在钥匙串访问中导入你已有的 P12（不要把证书或密码上传仓库），执行：

```bash
security find-identity -v -p codesigning
export MSNIP_SIGN_IDENTITY="你的证书指纹"
```

将上面的 `export` 一次性加入 `~/.zshrc` 并执行 `source ~/.zshrc`；以后直接使用更新命令，无需每次选择证书。若没有显式指定，仅在存在唯一有效的 `MSnip Local Signer` 时使用它；身份不存在或不唯一则终止，不回退 ad-hoc。确保 P12 包含可用于 macOS 代码签名的私钥。

日常一键更新（仅执行自己信任的仓库脚本）：

```bash
curl -fsSL https://raw.githubusercontent.com/nildeveloper/MSnip/feat/ventura-support/scripts/install.sh | bash
```

不需要 Clone 仓库、GitHub CLI、Token 或 GitHub REST API。无参数默认安装最新正式 Ventura Release；如需先审阅脚本，可下载后再执行 `bash install.sh --latest`。

```bash
bash scripts/install.sh --latest
bash scripts/install.sh --from-zip /path/to/MSnip-v1.5.3-macOS-arm64.zip
bash scripts/install.sh --from-zip /path/to/MSnip-v1.5.3-macOS-arm64.zip /path/to/SHA256SUMS.txt
bash scripts/install.sh --rebuild
```

- `--latest`（默认）通过本 Fork 公开的 `/releases/latest` 网页重定向获取正式标签，按实际 CPU 架构下载 ZIP 与清单；若没有正式发布、重定向并非本仓库或标签并非 `ventura-v*`，立即拒绝。草稿未发布时使用下载后的本地安装包。
- `--from-zip` 校验同目录的 `SHA256SUMS.txt` 或 ZIP 对应的 `.sha256` 制品，亦可显式提供从可信来源获得的清单。禁止安装没有可信 SHA-256 的 ZIP。
- 不重编源码的模式仍使用 macOS 系统工具及已有 Command Line Tools（`lipo`、`vtool`），无需完整 Xcode。校验文件路径、签名、Bundle ID、版本、真实 Mach-O 架构及部署目标，再用固定身份和包自带的 entitlements 签名并验证。
- 签名和准备新应用成功之前不会停止或覆盖旧版。覆盖及 `open` 失败时尽力恢复旧版，不自动修改应用数据、TCC 权限或系统安全策略。系统可能在首次更换签名身份时要求重新授权；后续保持一致签名身份及 designated requirement。启动命令返回成功不代表所有功能均已通过真机测试。

本地脚本测试：`bash scripts/test-install.sh`。测试只使用临时目录与模拟证书列表，不安装应用或访问实际 P12。