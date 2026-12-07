# uboot-an758x-ct

FiberHome HG5585F-CT（Airoha AN7581，并口 NAND 256 MiB）的 bootloader 构建仓库。

源码不镜像进来，构建时按**固定 commit**拉取 [pbs05/uboot-an758x](https://github.com/pbs05/uboot-an758x)，再叠加本仓库 `patches/` 下的补丁。这样上游更新不会悄悄改掉我们的产物。

## 产物

| 文件 | 作用 | 写到 flash 的位置 |
|---|---|---|
| `an7581-fiberhome-hg5585f-ct-preloader.bin` | BL2 | `0x0`（4 个擦除块） |
| `an7581-fiberhome-hg5585f-ct-firstblock.bin` | 前 0x800 保留区 + preloader，从 `0x800` 起写 | `0x800` |
| `an7581-fiberhome-hg5585f-ct-bl31-u-boot.fip` | BL31 + BL33(U-Boot) | UBI 的 `fip` 卷 |

## 体积红线（CI 会卡）

| 项 | 上限 | 原因 |
|---|---|---|
| `u-boot.lzma` | 0x7C000 | 塞进 BL2 的 0x80000 解压缓冲，还要留约 16 KiB 解码器状态 |
| `-bl31-u-boot.fip` | 0x80000 以下 | FIP 预读窗口最大 0x1FF800，但解压缓冲从 `FIP_BASE+0x80000` 起，超了会压到自己身上 |
| `u-boot.bin`（解压后） | 0x100000 | `BL33_LIMIT - BL33_BASE` |
| `-preloader.bin` | 0x20000 | bl2 分区 4 个擦除块 |

## 当前补丁

- `0001-bl2-enlarge-bl33-unpack-buffer.patch`：并口 NAND 下把 `EN7523_IMAGE_BUF_SIZE` 从 `0x58000` 提到 `0x80000`。不加这个，带网页恢复的 U-Boot 会报 `BL2: Failed to load image id 5 (-27)`。

## 怎么跑

Push 到 `main` 自动构建，或在 Actions 页手动 `Run workflow`。构建在 `ubuntu-24.04` 上跑，工具链 `aarch64-linux-gnu-` + `arm-none-eabi-`，Mbed TLS 用 3.4.1。

本地跑等价于：

```sh
MBEDTLS_DIR=/path/to/mbedtls-3.4.1 sh ./build.sh hg5585f-ct
```

## 签名

默认不签名（`sign-an758x-fip.sh` 在没有密钥时跳过）。如果设备校验 secure boot，需要配置仓库 secret `AIROHA_SIGN_KEY`（RSA-4096 PEM 私钥）——脚本会用它签 preloader 和 fip。

## 路线图

1. ✅ 用 pbs05 原版跑通 HG5585F-CT 的 preloader + fip（本仓库当前状态）
2. ⬜ BL33 换成 Airoha Web U-Boot（Loong 0.4.0）的页面，保留 pbs05 的 BL2/BL31
3. ⬜ 给网页补 pbs05 独有的四项：清坏块标记、执行命令、回串口、取消传输
4. ⬜ 合并默认 env（bootmenu 标题、UBI 策略），去重键名

详见本地 `boot-merge/双boot功能并集方案.md`。