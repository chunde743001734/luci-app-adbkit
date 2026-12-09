# 构建脚本说明

## 快速开始

```sh
chmod +x scripts/*.sh

# 单个架构（推荐先跑这个验证环境）
./scripts/build-for-arch.sh mipsel_24kc 24.10

# 全部常见架构
./scripts/build-all.sh 24.10

# 只下载现成 adb ipk（最快，不编译）
./scripts/fetch-adb.sh aarch64_cortex-a53 24.10
```

## 产物

```
output/<arch>/
├── adb_5.0.2~6fe92d1a-r3_<arch>.ipk        # 该架构的 adb
└── luci-app-adbkit_2.0.0-r1_all.ipk          # 通用插件（所有架构同一份）
```

## 环境变量

- `WORKDIR`：SDK 工作目录，默认 `/tmp/adbkit-sdk-<arch>`
- `OUTDIR`：产物目录，默认 `./output/<arch>`
- `ADBKIT_HOST`：路由器地址，默认 `192.168.100.1`（部署与测试脚本共用）
- `ADBKIT_PASSWORD`：`deploy-test.py` / `test-all.sh` 必填，路由器 root 密码，不再硬编码
- `ADBKIT_USER` / `ADBKIT_SSH_PORT`：SSH 用户名与端口，默认 `root` / `22`
- `ADBKIT_SERIAL`：`test-all.sh` 测试用设备序列号

## GitHub Actions

推送到 `main`/`master` 会自动触发 `.github/workflows/build.yml`，
为 4 个主流架构编译并在 Artifacts 提供 ipk 下载。

## 说明

- 插件是 `all` 架构，`build-all.sh` 产出的 `luci-app-adbkit_*_all.ipk` 各架构通用，只需一份。
- adb 用 OpenWrt 核心树 `package/utils/adb` 源码（项目内 `package/adb/Makefile`），
  由对应架构 SDK 交叉编译，确保二进制与目标匹配。
- `fetch-adb.sh` 走官/download 源，速度最快，但要求 OpenWrt 版本与源一致。
