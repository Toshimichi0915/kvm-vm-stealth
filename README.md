# kvm-vm-stealth — Windows 11 KVM ゲストで EAC (Easy Anti-Cheat EOS) を回避する

最終更新: 2026-12-06 (夜)

## 目的と結果

- Ryzen 9 9950X + RTX 4060 Ti パススルー + Looking Glass の Windows 11 ゲストで、
  Easy Anti-Cheat 保護の Steam ゲーム「ROB RUN」(appid 4262460) を起動できるようにする。
- **結果: 起動・入力・プレイ可能**。EAC の拒否コード `206` (仮想マシン上では稼働できません) は解消。
  VMAware の検出数は 13 → 7 / 84 (非 Enlightenment 構成)。**Enlightenment + AVIC を有効にしても EAC は通過** (検出数は 11 に増えるが
  EAC は Hyper-V インターフェースを VM の証拠として扱わない)。このため推奨構成は Enlightenment + AVIC 有効 (性能が良い)。
  旧定義との違いは性能面では Enlightenment の有無だけで、パッチ自体にランタイムコストはない。
- 「ゲームが起動するのに一切入力を受け付けない」問題の原因は、**RDTSC 偽装によりゲストの時計が
  実時間の約 67% に遅れる**ことだった (RDTSC/QPC を多用する Unity ゲームがほぼ停止)。
  `rdtsc_fake_enable` は既定で無効化した。

作業ログの詳細は [REPORT.md](REPORT.md)、旧メモは [notes-README-old.md](notes-README-old.md)。

## 構成 (ディレクトリ)

| パス | 内容 |
|---|---|
| `qemu/PKGBUILD`, `qemu/patches/` | パッチ済み QEMU 11.1.3 (Arch の ABS)。5 つのパッチを順に適用 (下記)。 |
| `qemu/build.sh`, `qemu/install.sh` | ビルド (systemd ユーザユニット `qemubuild` で実行) とインストール。 |
| `qemu/packages/` | ビルド済みパッケージ (qemu-common, qemu-system-x86, qemu-system-x86-firmware)。 |
| `kernel/PKGBUILD`, `kernel/config.x86_64` | カスタムカーネル `7.3.7-arch1-1.1` (ABS + `linux-allow-runtime-hypervisor-bit.patch`)。 |
| `kernel/patches/` | KVM 側の 3 パッチ (`make M=arch/x86/kvm` でモジュールだけ再ビルド可能)。 |
| `kernel/build-modules.sh` | KVM モジュールの再ビルド/インストール手順。 |
| `kernel/modules/` | 現在インストール済みの `kvm.ko.zst`, `kvm-amd.ko.zst`。 |
| `libvirt/win11.xml` | **推奨構成 (現在の `win11`)**: stealth 設定 + Hyper-V Enlightenment + AVIC (`relaxed/vapic/spinlocks/vpindex/runtime/synic/stimer/frequencies/tlbflush/ipi/avic`, `hypervclock`, `pit tickpolicy=discard`, `-overcommit cpu-pm=on`)。EAC 通過を確認済み (2026-12-07)。 |
| `libvirt/win11-stealth.xml` | 保险用の非 Enlightenment 構成 (現在の `win11-stealth`)。EAC が Hyper-V インターフェースを検出するようになった場合の代替。 |
| `libvirt/variants/` | 統廃合前の旧定義 (win11, win11-avic, win11-hidevm, win11-hidevm-avic) と各 NVRAM のバックアップ。 |
| `libvirt/win11-stealth_VARS.fd`, `VARS.fd.bak` | OVMF の NVRAM 変数ストアのバックアップ。 |
| `guest-tools/` | ホストからゲストを操作するスクリプト (`ga.py` = QGA over COM1 isa-serial ソケット、`vmaware-check.sh`、`setbit.sh`/`stealth-on.sh`/`stealth-off.sh` = CPUID hypervisor bit のトグル、他)。 |
| `guest-tests/` | ゲスト内でコンパイルする CPUID プローブ、VMAWare デバッグビルドのバッチ。 |
| `research/` | ゲストの PCI/Enum 一覧、VMAware の検出ログ、スクリーンショット。 |

## VM 定義の運用 (2026-12-07 時点)

- `win11` … stealth + Enlightenment + AVIC (メイン, EAC 対応)
- `win11-stealth` … Enlightenment なし (保险)
- 旧 `win11` / `win11-avic` / `win11-hidevm` / `win11-hidevm-avic` は削除 (同一ディスクを共有する XML のバリエーションだった)。バックアップは `libvirt/variants/`。
- どちらの定義も同じ GPU / NVMe / USB コントローラをパススルーするため同時起動は不可。

## ホスト環境

- Arch Linux, カーネル `7.3.7-arch1-1.1` (カスタム, `kernel/` 参照), libvirt/QEMU 11.1.3 (パッチ済み)
- `CONFIG_KVM=m` → `kvm` / `kvm_amd` はモジュール。カーネル変更は `make M=arch/x86/kvm` + モジュール再ロードで済む
- Looking Glass B7 (`looking-glass-client`, ivshmem `/dev/kvmfr0`), ゲスト側 `Looking Glass (host)` サービス
- ゲスト: Windows 11 (日本語), ユーザ `toshimichi` (自動ログオン), VS2022 Community, Steam, ROB RUN, QEMU guest agent を **COM1 (isa-serial)** で動かす (`virtio-serial` と `virtio-input` は検出されるため削除済み)

## 適用しているパッチ

### QEMU (`qemu/patches/`, PKGBUILD の prepare() でこの順に適用)

1. `qemu-anti-detection.patch` — QEMU/Bochs 文字列や既知の指紋の除去 (作成済みのものを流用)
2. `qemu-runtime-hypervisor-bit.patch` — 実行時に CPUID.1:ECX[31] (hypervisor bit) を QMP `qom-set` でトグル可能にする (`x86_cpu_set_bit_prop` → `kvm_x86_set_hypervisor_bit`)
3. `qemu-hw-fingerprint-ids.patch` — PCI デバイス ID の差し替え (ルートポート 1b36:000c→8086:2940, PCIe-PCI ブリッジ 1b36:0009→8086:244e, xHCI 1b36:000d→8086:a12f, VGA 1234:1111→8086:4680, ivshmem 1af4:1110→1022:14e8) と ASUS の SUBSYS (1043:8877)
4. `qemu-cpuid-strip-hv-leaves.patch` — hypervisor bit を隠すときに CPUID の 0x40000000 以上のリーフを全て取り除き、leaf 7.EDX の bit 26/27/31 (Intel 専用) をクリアして KVM に再設定する
5. `qemu-acpi-fingerprint.patch` — ACPI/AML の QEMU 指紋の除去 (2026-12-06 に追加, 96 hunk / 10 ファイル):
   - `PNP0A06` (汎用コンテナ) → `PNP0C02` (GPEA/PHPR/SMI0/CPUS/MEMORY)
   - DSDT の QEMU デバッグポート `DBG` (I/O 0x402) と `DBUG` メソッドを削除
   - PIRQ リンク名 `LNKA..H` / `GSIA..H` → `LQA..` / `GQA..`, `PIRQ` OperationRegion → `IRQM`, `IQST/IQCR` → `IQSQ/IQCQ`
   - `_S5` の `SLP_TYP` を 0→2 に (ハードコード 0 のパッケージが指紋) — `hw/acpi/core.c` 側で type 2 をソフトオフとして処理
   - `WAET` テーブルを出力しない
   - TPM: `MSFT0101` → `PNP0C31`, `_STR` を "TPM 2.0 Module" に, `TPP2/TPP3/TPFN` → `TQP2/TQP3/TQFN`
   - FADT の C2/C3 レイテンシ 0xfff → 0x400/0x800
   - MADT の割り込みソースオーバーライド: IRQ7 を追加し、フラグを 0xd (レベル) → 0x5 (エッジ) に
   - `_GPE` スコープの `_HID` `ACPI0006` → `PNP0C02`
   - PIRQ リンクの `_PRS` に IRQ7 を追加, xHCI の SUBSYS を ASUS (1043:8877) に

   さらに PKGBUILD 内の `sed` で既存の名前変更 (`QEMU0002`→`PNP0C02`, `DRAC`→`DRAM`, `GPE0`→`GPEA`, Hotplug リソース名, OEM ID `ALASKA` / `A M I`) を適用。

### カーネル (`kernel/patches/`)

1. `linux-allow-runtime-hypervisor-bit.patch` — カーネル本体に適用 (ABS の PKGBUILD 経由)。QEMU からの KVM_SET_CPUID2 で hypervisor bit を実行時に変更できるようにする
2. `linux-svm-rdtsc-intercept.patch` — `arch/x86/kvm/svm/svm.c`: `RDTSC` をインターセプトして偽の TSC を返す実験的機能。モジュールパラメータ `rdtsc_fake_enable` (**既定 false**), `rdtsc_fake_div`, `rdtsc_fake_mode`, `rdtsc_fake_overhead`。**有効にするとゲスト全体の時計が遅れるので無効のまま使うこと**
3. `linux-kvm-cpuid-amd-leaf7.patch` — `arch/x86/kvm/cpuid.c`: AMD/Hygon ホストで leaf 7.EDX の bit 26/27/31 (IBRS/STIBP/SSBD, Intel 専用) を KVM の機能一覧から外す (VMAware CPUID_SIGNATURE 対策)

## ビルドとインストール手順

### QEMU

```bash
cd qemu
./build.sh          # $HOME/build/qemu-stealth で makepkg (systemd ユーザユニット qemubuild)
journalctl --user -u qemubuild  # 進捗 (約 12 分)
./install.sh        # qemu-common / qemu-system-x86 / qemu-system-x86-firmware を pacman -U
sudo virsh destroy win11-stealth; sudo virsh start win11-stealth   # 新しいバイナリで起動
```

### カーネル (KVM モジュールのみ)

```bash
cd kernel
./build-modules.sh /path/to/linux-7.3.7-src --apply-patches   # make M=arch/x86/kvm + インストール
sudo virsh destroy win11-stealth
sudo modprobe -r kvm_amd kvm && sudo modprobe kvm_amd
```

カーネル本体を作り直す場合は `kernel/PKGBUILD` (ABS) に `linux-allow-runtime-hypervisor-bit.patch` を含めて `makepkg`。

## 運用手順 (ホスト再起動ごと)

1. `sudo virsh start win11-stealth`
2. ゲストが起動したら `guest-tools/stealth-on.sh` で hypervisor bit を隠す (起動時の `-cpu ...,hypervisor=off,kvm=off` でも隠れているが、確実にリーフも剥がす)
3. ゲスト内で Steam を起動 → ゲームを起動 (ゲスト内のタスク `RR` は `steam://rungameid/4262460` を対話セッションで起動する)
4. 確認: `guest-tools/vmaware-check.sh` (検出数), ゲスト内 `guest-tests/cpuid-probe.c` (CPUID)

### kvm_amd のモジュールパラメータ

| パラメータ | 既定 | 意味 |
|---|---|---|
| `rdtsc_fake_enable` | **N** | RDTSC 偽装。**有効にしない** (時計が遅れてゲームが止まる) |
| `rdtsc_fake_div` / `rdtsc_fake_mode` / `rdtsc_fake_overhead` | 16 / 1 / 2000 | 偽装時の調整値 |
| `vmmcall_ud`, `no_vmload_intercept` | (現在のビルドには無し) | 以前の実験。効果なし |

確認: `cat /sys/module/kvm_amd/parameters/rdtsc_fake_enable`

## ゲスト側で実施したこと (まとめ)

- QEMU guest agent を COM1 (`isa-serial`, ソケット `/var/lib/libvirt/qemu/f16x86_64.agent`) に移動。`ga.py exec <exe> <args>` / `ga.py read <path>` / `ga.py ping`。**4 KB 超の `guest-file-write` や長い引数 (32 KB 級) はシリアル経由の QGA を応答不能にするので使わない**
- レジストリ `Enum\PCI` の `VEN_1AF4/1B36/1234/QEMU` キーと `VIOSerialPort` を削除 (削除後は VM のフルパワーサイクルが必要)
- ivshmem (Looking Glass) のドライバ INF を `VEN_1022&DEV_14E8&SUBSYS_8A141043` に書き換え、自己署名して `pnputil` でインストール
- タスクスケジューラ `RR` (対話セッション, `rr.bat` = `steam://rungameid/4262460`)。`schtasks /change /ru ... /it` を実行すると `LogonType=Password` (セッション 0) に変わるので、セッション 1 でスクリプトを走らせるときは `RR` の XML を複製して使う
- `TdrDelay` を 30 に設定 (BSOD 0x116 TDR 対策)
- デスクトップのスクリーンショットは GDI (`CopyFromScreen`) では撮れない (排他的フルスクリーン)。`PrintScreen` → クリップボードは可能だが Snipping Tool のオーバーレイが前面に出て入力を妨げるので注意

## 分かっている問題 / 残課題

- 残る VMAWare 検出 7 件のうち EAC が参照しているものは不明 (現状プレイ可能なので放置)
- ゲストで Spotify, ffmpeg (virtcambridge), Logitech G HUB が常駐して CPU を消費
- Q35 ホストブリッジ (8086:29c0) のデバイス ID は変更できない (Windows が起動しなくなる)。PCI ブリッジ (ヘッダタイプ 1) は `subsystem_vendor_id` を持てない (QEMU の assert で落ちる)
- ホストが数回ハングしたことがある (VM 起動/リセット中、S3 復帰直後)。原因未特定
- セキュリティソフト (Smart App Control) が署名なしツールの実行を拒むため、ゲストでのテストツールは署名または VS でビルドしたものを使う
- EAC 仕様変更やゲーム側アップデートで再検出される可能性がある。その場合は `research/` と `guest-tests/` の VMAWare デバッグビルドで検出理由を特定し、`qemu-acpi-fingerprint.patch` と同様に指紋を潰す

## 参照

- VMAWare: https://github.com/kernelwernel/VMAware (commit d1e4415 で検証)
- Looking Glass: https://looking-glass.hostfission.com
- ゲーム: https://store.steampowered.com/app/4262460/ROB_RUN/
