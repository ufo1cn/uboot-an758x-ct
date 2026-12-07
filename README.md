# uboot-an758x-ct

FiberHome HG5585F-CT（Airoha AN7581，并口 NAND 256 MiB）的 bootloader 构建仓库。

源码不镜像进来，构建时按**固定 commit**拉取 [pbs05/uboot-an758x](https://github.com/pbs05/uboot-an758x)，再叠加本仓库 `patches/` 下的补丁和 `files/` 下的原样覆盖文件。这样上游更新不会悄悄改掉我们的产物。

目标是**两套 boot 的功能并集**：BL2/BL31 用 pbs05 的（并口 NAND、`firstblock.bin`、XMODEM 恢复、RSA 签名脚本都在），BL33 用 Loong1996 的 Airoha Web U-Boot 网页（19 个端点、串口日志、诊断包、整片备份、原厂格式恢复、foreign UBI 保护）。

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

| 补丁 | 内容 |
|---|---|
| `0001-bl2-enlarge-bl33-unpack-buffer.patch` | 并口 NAND 下把 `EN7523_IMAGE_BUF_SIZE` 从 `0x58000` 提到 `0x80000`。不加这个，带网页的 U-Boot 会报 `BL2: Failed to load image id 5 (-27)` |
| `0002-loong-net-httpd-stack.patch` | `CMD_HTTPD` / `PROT_TCP` 的 Kconfig、`net/Makefile`、`net/net.c` 的 `HTTPD` 协议入口、`net/tcp.c` 按窗口发送（Loong 204） |
| `0003-loong-console-record.patch` | 控制台录制保留 relocation 之前的输出（Loong 203），`/log` 端点要它 |
| `0004-loong-ubi-patches.patch` | 不擦外来数据（205）、首个写才做后台任务（208）、ECC 报错一行化（209） |
| `0005-loong-airoha-eth-tx-descriptor.patch` | 等 TX 描述符久一点（207） |
| `0006-kconfig-split-lwip-httpd-symbol.patch` | 把 pbs05 的 lwIP 版 `CMD_HTTPD` 改名 `CMD_HTTPD_LWIP`，让两套实现不抢同一个符号 |
| `0007-board-enable-web-recovery.patch` | 5585F-CT 的 defconfig 切到原生 TCP 栈 + 网页恢复、DTS 加 `httpd-chase-leds`、`boot_recovery` 改成 `httpd` |
| `0008-board-recovery-button-and-mach-makefile.patch` | 复位键长按进网页改成调 `httpd` 命令，`arch/arm/mach-airoha/Makefile` 挂上 `bootmenu-refresh.o` / `ramboot.o` |

`files/` 里是原样覆盖的文件：`net/httpd.c`（Loong 的网页服务器，含内嵌页面）、`arch/arm/mach-airoha/{bootmenu-refresh,ramboot}.c`、`drivers/mtd/nand/raw/airoha_en7581_nand.{c,h}`（Loong 的并口 NAND 驱动，比 pbs05 的多 `airoha_nand_*_phys` 和格式表，网页的整片备份/原厂恢复要用）。

### Loong 那 12 个补丁的取舍

| Loong 补丁 | 处理 |
|---|---|
| 200 自定义 bootmenu 标题 | **跳过**，pbs05 上游已经有一模一样的实现（`include/menu.h` 的 `mtitle`） |
| 201 `env readmem` | **跳过**，pbs05 上游已有 |
| 202 httpd | **采用**（0002） |
| 203 控制台录制 | 采用（0003） |
| 204 TCP 按窗口发送 | 采用（0002） |
| 205 / 208 / 209 UBI | 采用（0004） |
| 206 DRAM 容量探测 | **跳过**，pbs05 的做法更硬：BL2 把 `dramc_main()` 的结果写进 `SCREG_WR1[29:20]`（16 MiB 单位），U-Boot 直接读寄存器；Loong 那套是靠地址别名探测猜 |
| 207 TX 描述符 | 采用（0005） |
| 210 共享 bootmenu env 刷新 | 只取 `Makefile` 一行 + `files/` 里的源文件，env 侧没启用（pbs05 的 env 里没有 `web_uboot_envver`，这个 spy 自己会提前返回） |
| 211 ramboot 识别 | 同上 |

## 引导流程与救砖路径

正常上电走的是 **UBI 的 `fip` 卷**，不是 raw `0x800` 偏移的 memmap 预读。判据在 `tf-a/plat/ecnt/en7523/ecnt_io_storage.c` 的 `plat_ecnt_io_setup()`：并口 NAND、非 eMMC、且不处于厂商升级模式时，`policies[FIP_IMAGE_ID]` 从 `fip_memmap_policy` 换成 `fip_ubi_policy`，串口会打一行 `FIP source: UBI volume`。

BL33 的落点链条：

- FIP loader 把压缩的 U-Boot 读进 `EN7523_IMAGE_BUF_OFFSET = 0x82000000`（补丁 0001 把这段抬到 `0x80000`）；
- `image_decompress()` 解到 `image_base = BL33_BASE = 0x81E00000`，解压器工作区是"压缩数据尾部 → 缓冲末尾"，这就是 `0x80000` 一个字节都不能少的原因；
- BL2 交 BL31，`bl31_plat_setup.c` 设 `bl33_ep_info.pc = BL33_BASE`，`jumparch64(BL33_BASE, ...)` 直接进 U-Boot，中间没有二次跳板。

### XMODEM 只有三处入口，且都不带超时

| 入口 | 触发条件 |
|---|---|
| `ecnt_bl1_setup.c` `bl1_plat_handle_pre_image_load()` | BL1，厂商升级模式且 FIP 预读失败 |
| `ecnt_bl2_setup.c` `bl2_plat_preload_setup()` 升级分支 | BL2，升级模式且预读失败或 ToC 未带 BYPASS |
| `ecnt_bl2_setup.c` `fip_preload_xmodem_recover()` | BL2，memmap 预读失败 / ToC 非法 / eMMC 的 BL31 FIP 读失败 |

三处都是 `while (getc != 'x')` 死等，没有计时窗口，也不理会 `bootmenu_delay`。串口打出 `Press x to load BL31 + U-Boot FIP` 之后，不敲 `x` 就一直停在那里。

真正的 3 秒是 U-Boot 里 `bootmenu_delay=3` 的菜单倒计时，属于 BL33 阶段，跟 BL2 的 XMODEM 无关，两者别混。

### 救砖只有网页一条路

正常启动走 UBI 卷，`plat_ecnt_fip_uses_ubi()` 为真时 BL2 直接跳过预读和 ToC 校验，**不会**走到 XMODEM。fip 卷读不出来（典型原因是 ECC 口径与 BL2 不一致）时表现为 `Failed to load image` 级失败，而不是提示按 x。所以能救回来的只有 BL33 里那套网页（`httpd`，复位键长按进入），这也是 `boot_recovery=httpd` 的意义。

`ramboot` 的判据同理成立：闪存启动不会在 `0x81800000`（`PLAT_ECNT_FIP_BASE`）留下带 BL33 的 FIP，只有 XMODEM 送进来的才会，所以它敢"检测完就把首字清零"。

### env 钩子

网页用的 `web_uboot_write_bl2` / `web_uboot_format_ubi` / `web_uboot_write_fip` 在本板默认 env 里没有，这是有意的：`net/httpd.c` 每一项都带内置等价实现（`DEF_WRITE_BL2` 等），因为它必须能在一块"带着旧 ubootenv 卷"的板子上工作。`ubi_write_production` / `ubi_remove_rootfs` 本来就有。

`web_uboot_envver` 同样**故意不设**：一旦设了，`files/arch/arm/mach-airoha/bootmenu-refresh.c` 那个 spy 就会开始按版本重新导入菜单变量。想让 `/check` 里那条 `envver` 提示变绿再考虑打开，打开前先确认编译进镜像的默认菜单就是你要的那份。

## 怎么跑

Push 到 `main` 自动构建，或在 Actions 页手动 `Run workflow`。构建在 `ubuntu-24.04` 上跑，工具链 `aarch64-linux-gnu-` + `arm-none-eabi-`，Mbed TLS 用 3.4.1。

本地跑等价于：

```sh
MBEDTLS_DIR=/path/to/mbedtls-3.4.1 sh ./build.sh hg5585f-ct
```

## 签名

默认不签名（`sign-an758x-fip.sh` 在没有密钥时跳过）。如果设备校验 secure boot，需要配置仓库 secret `AIROHA_SIGN_KEY`（RSA-4096 PEM 私钥）——脚本会用它签 preloader 和 fip。

## 路线图

1. ✅ 用 pbs05 原版跑通 HG5585F-CT 的 preloader + fip
2. ✅ BL33 换成 Airoha Web U-Boot 的网页，BL2/BL31 仍是 pbs05 的（本仓库当前状态）
3. ⬜ 给网页补 pbs05 独有的四项：清坏块标记、执行命令、回串口、取消传输
4. ⬜ 上机验证：串口看 BL2 是否接受这个 FIP、网页 `/info` `/check` 是否读到正确的 MTD/UBI；重点验一次"网页写 fip → 重启能起"，这是 BL2 那套 NAND 读与 BL33 的 Loong 驱动 ECC 口径唯一的实证点

详见本地 `boot-merge/双boot功能并集方案.md`。