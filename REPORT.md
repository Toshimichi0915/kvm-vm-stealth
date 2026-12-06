# ROB RUN (steam://rungameid/4262460) / EAC EOS 検証レポート

作業日: 2026-12-05 / ホスト: Arch, Ryzen 9 9950X, RTX 4060 Ti パススルー + Looking Glass

## 結論

ゲームは起動しない。EAC(Easy Anti-Cheat EOS)が **VM を検知して拒否**している。
ランチャはスプラッシュを出したまま固まるが、実体は次のログで確定:

```
C:\Users\toshimichi\AppData\Roaming\EasyAntiCheat\<productid>\<deploymentid>\anticheatlauncher.log
[05:27:26:251] Launcher finished with: 206, '仮想マシン上では稼働できません'
```

CPUID ハイパーバイザビットの有無は**無関係**だった(on/off どちらでも 206)。

## 検証したこと(すべて 206 で不発)

| 条件 | 結果 |
|---|---|
| 元の設定(ビット on, hv-vendor="Unknown", 偽装なし) | 206 |
| ハイパーバイザビット off(起動時から) | 206 |
| bit on + `Microsoft Hv` + SMBIOS/ACPI/TPM2/SecureBoot 偽装 | 206 |
| 実行時フリップ(カーネル/QEMU パッチ)でデスクトップ到達後にビット off | 206 |
| HV enlightenment を全部剥がす(0x40000000 系も出さない) | 206 |
| ivshmem(Looking Glass)を外す | 206 |
| EAC の qa-factory-reset + install / verify-installation / repair | 206 |
| ゲスト再起動 | 206 |

検知は**起動から 1.4〜2.5 秒**で決まる = タイマ/ベンチマーク系ではなく指紋チェック。

ETW(Kernel-Registry)でランチャが読むキーを採取した結果:

```
EasyAnti...       116 件(当然)
PCI\VEN_1AF4...   182 件  ← virtio デバイス
PCI\VEN_1B36...    80 件  ← QEMU/Red Hat の PCI デバイス
vioser             12 件  ← virtio シリアルドライバ
QEMU0002 / hyperv  0 件   ← ACPI デバイス名や "hyperv" 文字列は見ていない
```

→ 残る本命は **PCI デバイス ID の指紋**(1af4:*, 1b36:*)。SMBIOS/ACPI/CPUID 偽装だけでは足りない。

## いま有効な構成 (win11-stealth.xml)

* `qemu` 11.1.3-1.1: zhaodice/qemu-anti-detection 11.1.3 パッチ + 実行時ハイパーバイザビット
  トグル(qom-set)+ ACPI OEM ID を実機値(ALASKA / "A M I")に変更してビルド・インストール済み
* kernel 7.3.7-arch1-1.1: 実行時 CPUID 変更を許可する 1 行パッチ適用済み(再起動済み)
* SMBIOS 全偽装(sysinfo: ASUS ProArt B650-CREATOR / AMI 3902)、TPM 2.0、Secure Boot 有効(MS 鍵登録済み)
* hv enlightenment 無効 + ハイパーバイザビット off で起動(必要なら `stealth-off.sh` で on に戻せる)
* virtio 入力と virtio-serial を撤去し、qemu-guest-agent を **COM1 (isa-serial)** に移設
  → 自動化は `ga.py`(QGA over unix socket)を使用
* Looking Glass 用 ivshmem は再追加済み

### 操作

```
~/vm-stealth-bits/stealth-off.sh   # ビットを立てる(高速側)
~/vm-stealth-bits/stealth-on.sh    # ビットを消す(ステルス側)
~/vm-stealth-bits/check-bit.sh     # 現在値
~/vm-stealth-bits/ga.py exec ...   # ゲスト内実行(COM1 経由)
```

## 次にやるべきこと(未実施)

1. **PCI ID 偽装パッチ**(本命): q35 の pcie-root-port(1b36:000c)、xHCI(1b36:000d)、
   PIIX3(8086:7000)、q35 host bridge(8086:29c0)、virtio(1af4:****)を実機の ID
   (例: ASUS/AMD の実在 ID)に差し替える。`pci_config_set_vendor_id()` 等の定数置換で足りる。
   ゲスト側の `Enum\PCI` 残骸も消すには、変更後にクリーンインストール相当の再列挙が要る。
2. **Windows 側の残骸削除**: 過去に作られた `PCI\VEN_1AF4*` / `VEN_1B36*` の Enum キーを削除。
3. **RDTSC 補正**(時間ベース検知用): WCharacter/RDTSC-KVM-Handler。
4. Smart App Control が有効で pafish 等の未署名 exe が動かないため、検証時は一時無効化を検討。

## 参照

* zhaodice/qemu-anti-detection (EAC ☑️ 表記あり、11.1.3 パッチあり)
* dsecuma/qemu-anti-detection(オリジナル)
* hurrian/qemu-patched + PiMaker gist(実行時ビット非表示の元実装)
* WCharacter/RDTSC-KVM-Handler

---

# 追記: PCI / ACPI 指紋の偽装を実施(2026-12-05 夜)

## 実施内容

EAC が `Enum\PCI\VEN_1AF4*` / `VEN_1B36*` / `vioser` を読んでいるという ETW 証拠に基づき、
QEMU 本体のデバイス ID を実機風に差し替えた(`qemu-hw-fingerprint-ids.patch`)。

* root port 1b36:000c → 8086:2940、PCIe-PCI ブリッジ 1b36:0009 → 8086:244e、
  xHCI 1b36:000d → 8086:a12f、ivshmem 1af4:1110 → 1022:14e8、VGA 1234:1111 は据え置き
* 全デバイスの SUBSYS を 1043(ASUSTeK)に偽装(bridge は仕様上不可なので除外)
* ACPI: `QEMU0002` → `PNP0C02`、`DRAC` → `DRAM`、`GPE0` → `GPEA`、`SMI resources` → `SMRM resources`、
  `CPU/PCI/Memory Hotplug resources` → `... Hotadd ...`
* virtio-serial コントローラ撤去(ゲストエージェントは COM1 へ移設済み)
* ゲストの古い Enum キー(QEMU 由来)を削除

**注意(ハマりどころ)**: Q35 ホストブリッジの device id(29c0)を変更すると Windows が起動途中で
固まる。vendor のみ Intel のまま device id を変えても同様。ホストブリッジは 8086:29c0 のまま。
また bridge は `subsystem_vendor_id` を設定すると QEMU が assert する。

## 結果(測定可能になった)

VMAware を JSON モード(`--json`, 非対話)で回せるようにした(`vmaware-check.sh`)。
**PCI vendor/device ID と ACPI device signatures の検出は解消**(13 → 12 件)。

残る検出: GPU_CAPABILITIES, POWER_CAPABILITIES, NVRAM, CPU_HEURISTIC, CLOCK,
KVM_INTERCEPTION, SVM_EXCEPTIONS, MEASURED_BOOT, FIRMWARE, THREAD_MISMATCH, TIMER, CPUID_SIGNATURE

## しかし EAC はまだ 206

`Launcher finished with: 206, '仮想マシン上では稼働できません'` は変わらず。
残りの候補はタイマ/CPUID/MSR 系(TIMER, CLOCK, KVM_INTERCEPTION, SVM_EXCEPTIONS, CPUID_SIGNATURE)と
FIRMWARE(ACPI テーブル内の "WAET" 等)・MEASURED_BOOT(TPM イベントログ)。

## 付記

* ivshmem の ID を変えたため LG のドライバ INF を VEN_1022&DEV_14E8 に書き換え、
  自己署名カタログで再署名して導入した(Secure Boot 有効時は testsigning を有効化できないため)。
  再署名用スクリプト: `C:\Windows\Temp\resign.ps1`(ゲスト内)
* `bcdedit /set testsigning on` は Secure Boot 有効だと失敗する

## 2026-12-06 (夜): EAC 突破と「ゲームが入力を受け付けない」問題の原因

- EAC 206 を回避できた (VMAware 13→7 検出)。効果があったのは主に ACPI ファームウェア指紋の除去
  (PNP0A06→PNP0C02, DBG ポート削除, LNK/GSI→LQA/GQA, IQST/IQCR→IQSQ/IQCQ, _S5 SLP_TYP=2 (+core.c),
  WAET テーブル削除, TPP2/TPP3/TPFN リネーム, MSFT0101→PNP0C31, FADT C2/C3 レイテンシ, ISO フラグ/IRQ7 追加)
  とカーネル側 CPUID leaf 7.EDX bit 26/27/31 のクリア (AMD ホスト), xHCI の SUBSYS を ASUS 化。
  これらは `qemu-acpi-fingerprint.patch` として PKGBUILD に取り込み、パッケージを再ビルドして
  インストール済み (2026-12-06 23:36)。プロジェクト一式は ~/Desktop/projects/kvm-vm-stealth/。
- **入力できない原因 = RDTSC 偽装 (rdtsc_fake_enable=Y)**。ゲスト全体のクロックが実時間の ~67% に
  遅れ、RDTSC/QPC を多用する Unity ゲームはほぼ停止 (応答なしゴーストウィンドウ)。無効化すると入力可。
  カーネルモジュールの既定値を false に変更し、/lib/modules に再インストール済み (次回ロードから有効)。
- 運用メモ: QGA (isa-serial) は 4KB 超の guest-file-write や長い引数で応答不能になるので使わない。
  ゲストのセッション1でスクリプトを走らせるには RR タスクの xml を複製する (LogonType=Password になると
  セッション0で動く)。PrintScreen は Snipping Tool のオーバーレイを前面に出すので入力テストの邪魔になる。
