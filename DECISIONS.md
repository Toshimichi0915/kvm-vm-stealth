# DECISIONS.md

人間の判断が必要な未承認の事項。決定した項目は削除すること。

## 1. Smart App Control の一時無効化 (検証時)

- 現状: ゲストで Smart App Control が有効なため、pafish 等の未署名 exe が動かない。署名済み、または VS でビルドしたツールで回避中。
- 判断すること: 検証時に一時的に無効化するか。

## 2. hugepages

- 提案: 1 GiB ページをゲストメモリ分だけ `vm.nr_hugepages` で予約し (`/etc/sysctl.d/` で恒久化)、XML に `<memoryBacking>` で hugepages を指定する。
- 現状: 未実施 (ホスト `vm.nr_hugepages = 0`、テンプレートに `memoryBacking` なし)。ゲストメモリは `gen-domain.sh` がホストの 1/4 (このホストでは 30 GiB) を既定で割り当てる。

## 3. vCPU 用コアの governor

- 提案: vCPU を載せるダイ (このホストでは cpu 8-15, 24-31) の `scaling_governor` を `performance` にする。
- 現状: 未実施 (すべて `powersave`、恒久化設定なし)。

## 4. BitLocker と TPM

- 現状: TPM を 1.2 → 2.0 に変更済み。BitLocker が有効な場合、回復キーを控えるか先に保護を外しておく必要がある。
- 判断すること: ゲストの BitLocker の状態を確認し、対応を決める。

## 5. `virsh save` / `managedsave` の可否

- 現状: `migratable='off'` のため使用不可。代替構成は `migratable='on'` + `<timer name='tsc' frequency='4292174' mode='native'/>`。ただし VFIO + ivshmem が migration をブロックするため、この構成では save は元々失敗する。
- 判断すること: 代替構成を試すか、save の使用を諦めるか。

## 6. `win11.xml` の NIC MAC

- 現状: `win11` は QEMU 既定の OUI `52:54:00` のまま。`win11-stealth` は実 OUI `04:d4:c4` (ASUSTeK) に変更済み。`gen-domain.sh` は既存の定義から MAC を引き継ぐため、新しいドメインでのみ `host.conf` の `MAC_PREFIX` が効く。
- 判断すること: `win11` も実 OUI に変えるか (変更すると Windows のネットワークプロファイルが作り直される)。

## 7. RDTSC 偽装パッチの扱い

- 現状: `linux-svm-rdtsc-intercept.patch` は実験用で既定無効。有効にするとゲストの時計が実時間の約 67% に遅れ、ゲームが入力を受け付けなくなる。無効のまま EAC は通過している。
- 判断すること: パッチを残すか削除するか。

## 8. 残る VMAWare 検出 7 件の扱い

- 現状: 残る検出 7 件のうち EAC が参照しているものは不明。現状プレイ可能のため放置中。
- 判断すること: 引き続き放置するか、さらに潰すか。

## 9. 変更できない PCI デバイス ID

- 現状: Q35 ホストブリッジ (8086:29c0) のデバイス ID を変更すると Windows が起動しなくなる。PCI ブリッジ (ヘッダタイプ 1) は `subsystem_vendor_id` を持てず、設定すると QEMU が assert で落ちる。
- 判断すること: この制約を受け入れるか、回避策を検討するか。

## 10. `gen-domain.sh` の既定値

- 現状: ゲストメモリはホストの 1/4 (GiB 単位に切り捨て)、QGA ソケットは `/var/lib/libvirt/qemu/<ドメイン名>.agent`。マシンタイプ、追加デバイス (XML 断片)、vCPU 数、メモリは `libvirt/host.conf` (gitignore 済み、初回実行時に `host.conf.example` からコピー) で指定し、例の既定は追加デバイスなし。エージェントが決めた値で、人の承認はまだ。
- 判断すること: これらを承認するか。

## 11. 既存ドメインの再定義

- 現状: 登録済みの `win11` / `win11-stealth` は旧定義のまま (メモリ 32 GiB、QGA ソケット `f16x86_64.agent`)。`gen-domain.sh NAME --define` で再定義すれば UUID / MAC / NVRAM は引き継いだまま新しい構成になるが、起動中のドメインには次回起動時から反映される。
- 判断すること: いつ再定義するか。

## 12. SMBIOS のシリアル

- 現状: `gen-domain.sh` は `/sys/class/dmi/id/` のシリアル (system / baseBoard / chassis) を root でなければ読めないため、通常ユーザーで実行するとそのエントリを省略する。
- 判断すること: 省略したままにするか、`sudo` で実行して実物のシリアルを入れるか。
