# kvm-vm-stealth — Windows 11 KVM ゲストで EAC (Easy Anti-Cheat EOS) を回避する

## 構成 (ディレクトリ)

| パス | 内容 |
|---|---|
| `qemu/PKGBUILD`, `qemu/patches/` | パッチ済み QEMU 11.1.3 (Arch の ABS)。5 つのパッチを順に適用 (下記)。 |
| `qemu/build.sh`, `qemu/install.sh` | ビルド (systemd ユーザユニット `qemubuild` で実行) とインストール。 |
| `qemu/packages/` | ビルド済みパッケージ (qemu-common, qemu-system-x86, qemu-system-x86-firmware)。 |
| `kernel/PKGBUILD`, `kernel/config.x86_64` | カスタムカーネル `7.3.7-arch1-1.1` (ABS + `linux-allow-runtime-hypervisor-bit.patch`)。 |
| `kernel/patches/` | KVM 側の 3 パッチ (`make M=arch/x86/kvm` でモジュールだけ再ビルド可能)。 |
| `kernel/build-modules.sh` | KVM モジュールの再ビルド/インストール手順 (`kvm-amd` / `kvm-intel` は CPU から判定)。 |
| `kernel/modules/` | 現在インストール済みの `kvm.ko.zst`, `kvm-amd.ko.zst`。 |
| `libvirt/templates/win11.xml.in`, `libvirt/gen-domain.sh`, `libvirt/host.conf.example` | VM 定義のテンプレートと生成スクリプト。ホスト固有の値 (パススルーデバイス、CPU ピン留め、SMBIOS、QEMU 実行ユーザーの UID など) は実行時に検出する。人によって変わる選択肢 (追加デバイス、メモリ、vCPU など) は `host.conf` に書く。このファイルは gitignore されており、初回実行時に `host.conf.example` からコピーされる。 |
| `libvirt/variants/` | 統廃合前の旧定義 (win11, win11-avic, win11-hidevm, win11-hidevm-avic) の NVRAM バックアップ。 |
| `libvirt/win11-stealth_VARS.fd`, `VARS.fd.bak` | OVMF の NVRAM 変数ストアのバックアップ。 |
| `guest-tools/` | ホストからゲストを操作するスクリプト (`ga.py` = QGA over COM1 isa-serial ソケット、`vmaware-check.sh`、`setbit.sh`/`stealth-on.sh`/`stealth-off.sh` = CPUID hypervisor bit のトグル、`postboot.sh` と `install-autotest.sh` = 起動時自動検証、他)。 |
| `guest-tests/` | ゲスト内でコンパイルする CPUID プローブ、VMAWare デバッグビルドのバッチ。 |

## VM 定義の運用 (2026-12-07 時点)

- `win11` … stealth + Enlightenment + AVIC (メイン, EAC 対応)。**推奨構成**: `hyperv` (`relaxed/vapic/spinlocks/vpindex/runtime/synic/stimer/frequencies/tlbflush/ipi/avic`), `hypervclock`, `pit tickpolicy=discard`, `-overcommit cpu-pm=on`。EAC 通過を確認済み (2026-12-07)。
- `win11-stealth` … Enlightenment なし (保险)。EAC が Hyper-V インターフェースを検出するようになった場合の代替。
- 旧 `win11` / `win11-avic` / `win11-hidevm` / `win11-hidevm-avic` は削除 (同一ディスクを共有する XML のバリエーションだった)。NVRAM のバックアップは `libvirt/variants/`。
- どちらの定義も同じ GPU / NVMe / USB コントローラをパススルーするため同時起動は不可。

### VM 定義の生成

```bash
cd libvirt
./gen-domain.sh win11 --print                                  # 現在のホストの値で生成して表示
./gen-domain.sh win11 --define                                 # virsh define
./gen-domain.sh win11-stealth --no-enlightenment --define     # win11-stealth 相当
```

`gen-domain.sh` が行うこと:

- パススルー: `vfio-pci` に割り当て済みの全デバイスを `/sys/bus/pci/drivers/vfio-pci/` から列挙し、クラス別に固定のゲストスロットへ (GPU → `06:00.0`, HD Audio → `07:00.0`, ブートドライブ → `09:00.0`, USB コントローラ → `0a:00.0`)。既存ゲストの構成を変えないため。
- CPU: vCPU は cpu0 と別のダイ (CCD) の全論理 CPU に、エミュレータは cpu0 のダイの先頭 2 コアにピン留め。ダイが 1 つなら先頭 2 コアをエミュレータに、残りを vCPU にする。
- SMBIOS: `/sys/class/dmi/id/` の値をそのまま写す。シリアルは root しか読めないため、含めるには `sudo` で実行する。
- QEMU 実行ユーザー (`/etc/libvirt/qemu.conf` の `user`) の UID から `<audio runtimeDir>` を生成。
- 既存の定義がある場合、UUID / MAC / NVRAM のパスはそれを引き継ぐ。無い場合は libvirt に自動生成させる (MAC の OUI は `host.conf` の `MAC_PREFIX` で指定可)。
- テンプレートにないデバイスは追加しない。追加する場合は `host.conf` の `EXTRA_DEVICES` / `EXTRA_COMMANDLINE` に書く (下記「追加デバイス」)。
- QGA のソケットは `/var/lib/libvirt/qemu/<ドメイン名>.agent`。`ga.py` は `virsh dumpxml` からこのパスを読む。

選択肢 (マシンタイプ、vCPU 数とダイ、メモリ、追加デバイスなど) は `libvirt/host.conf` で設定する。このファイルは gitignore されており、`host.conf.example` の各項目にコメントがある。同じ名前の環境変数で一時的に上書きできる (例: `MEM_GIB=32 ./gen-domain.sh win11`)。

### 追加デバイス

テンプレートにないデバイスは、`host.conf` の `EXTRA_DEVICES` (ドメイン XML の `<devices>` 内) または `EXTRA_COMMANDLINE` (`<qemu:commandline>` 内) に XML の断片として書く。Looking Glass なら次の通り。

```bash
EXTRA_COMMANDLINE=$(cat <<'XML'
    <qemu:arg value='-device'/>
    <qemu:arg value='{"driver":"ivshmem-plain","id":"shmem0","memdev":"looking-glass"}'/>
    <qemu:arg value='-object'/>
    <qemu:arg value='{"qom-type":"memory-backend-file","id":"looking-glass","mem-path":"/dev/kvmfr0","size":67108864,"share":true}'/>
XML
)
```

`size` はバイト単位で、`kvmfr` モジュールの `static_size_mb` と一致させること (上の例は 64 MiB)。

## 検証環境と前提条件

検証した環境 (2026-12-07):

- Arch Linux, カーネル `7.3.7-arch1-1.1` (カスタム, `kernel/` 参照), libvirt/QEMU 11.1.3 (パッチ済み)
- `CONFIG_KVM=m` → `kvm` / `kvm_amd` はモジュール。カーネル変更は `make M=arch/x86/kvm` + モジュール再ロードで済む
- Looking Glass B7 (`looking-glass-client`, ivshmem `/dev/kvmfr0`), ゲスト側 `Looking Glass (host)` サービス
- ゲスト: Windows 11 (日本語), ユーザ `toshimichi` (自動ログオン), VS2022 Community, Steam, ROB RUN, QEMU guest agent を **COM1 (isa-serial)** で動かす (`virtio-serial` と `virtio-input` は検出されるため削除済み)

他のホストで使う場合の前提:

- Arch Linux (パッケージのパスが Arch 準拠)、AMD (SVM) または Intel (VMX) の CPU、`vfio-pci` に割り当てたパススルー対象デバイス
- ユーザーが `libvirt` グループに属し、`virsh -c qemu:///system` を sudo なしで使えること (スクリプトはこの接続を使う)
- Looking Glass の `kvmfr` モジュール (`/dev/kvmfr0`)。追加方法は「追加デバイス」を参照
- QEMU を一般ユーザーで動かす場合は `/etc/libvirt/qemu.conf` の `user` を設定すること (PipeWire 音声と QGA ソケットの書き込みに必要)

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

### VM 定義

「VM 定義の生成」を参照。既存のゲストに別の UUID / MAC / NVRAM を与えると Windows からは別マシンに見えるため、定義済みのドメインでは `gen-domain.sh` が既存の値を引き継ぐ。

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

- QEMU guest agent を COM1 (`isa-serial`, ホスト側は `/var/lib/libvirt/qemu/<ドメイン名>.agent` ソケット) に移動。`ga.py exec <exe> <args>` / `ga.py read <path>` / `ga.py ping` (対象ドメインは `DOM` 環境変数、ソケットは `GA_SOCKET` で上書き可)。**4 KB 超の `guest-file-write` や長い引数 (32 KB 級) はシリアル経由の QGA を応答不能にするので使わない**
- レジストリ `Enum\PCI` の `VEN_1AF4/1B36/1234/QEMU` キーと `VIOSerialPort` を削除 (削除後は VM のフルパワーサイクルが必要)
- ivshmem (Looking Glass) のドライバ INF を `VEN_1022&DEV_14E8&SUBSYS_8A141043` に書き換え、自己署名して `pnputil` でインストール
- タスクスケジューラ `RR` (対話セッション, `rr.bat` = `steam://rungameid/4262460`)。`schtasks /change /ru ... /it` を実行すると `LogonType=Password` (セッション 0) に変わるので、セッション 1 でスクリプトを走らせるときは `RR` の XML を複製して使う
- `TdrDelay` を 30 に設定 (BSOD 0x116 TDR 対策)
- デスクトップのスクリーンショットは GDI (`CopyFromScreen`) では撮れない (排他的フルスクリーン)。`PrintScreen` → クリップボードは可能だが Snipping Tool のオーバーレイが前面に出て入力を妨げるので注意

## 参照

- VMAWare: https://github.com/kernelwernel/VMAware (commit d1e4415 で検証)
- Looking Glass: https://looking-glass.hostfission.com
- ゲーム: https://store.steampowered.com/app/4262460/ROB_RUN/
