# hypervisor CPUID ビットを隠したまま FPS を出す

対象ホスト: Ryzen 9 9950X (Zen5, SVM), Arch, QEMU 11.1.3 / libvirt 12.9.0, kernel 7.3.6-arch1-1
対象ゲスト: win11 (RTX 4060 Ti パススルー + Looking Glass)

## 0. 結論

`<feature policy='disable' name='hypervisor'/>` を **起動時から** 効かせると、
Windows は CPUID 0x40000000 系 (Hyper-V enlightenment) を一切使わなくなり、
stimer / synic / relaxed / tlbflush / ipi / ReferenceTSC を全部失って
HPET/LAPIC タイマー主体の激遅動作になります。これが「重すぎて FPS が出ない」の正体です。

対策は 3 つ。**A はパッチ不要ですぐ効く**、**B が本命 (stealth と速度の両取り)**。

| | hypervisor ビット | 速度 | 手間 |
|---|---|---|---|
| A. ビットは立てたまま「VBS 有効な実機」に偽装 | 立っている (=検知されうる) | 最高 | なし |
| B. 起動後に実行時フリップ (QEMU 1 パッチ + カーネル 1 パッチ) | 起動中に消える | 最高 | パッチ 2 つをビルド |
| C. save/restore で CPU モデル差し替え (パッチ不要) | 消える | 最高 | ただし GPU パススルー + ivshmem が migration を塞ぐのでこの構成では不可 (実測) |

## 1. 実測した事実

* `hypervisor=off` でも KVM は 0x40000000..0x40000006 を出し続ける
  (sig="Microsoft Hv", 0x40000003 EAX=0x0a7f)。消えるのは CPUID.1:ECX[31] の 1 ビットだけ。
* Windows はその 1 ビットを **起動時にしか見ない**。よって起動後に消せば、
  enlightenment は有効なまま、後から起動したソフトには実機に見える。
* 現行カーネル (6.15+) は vCPU が一度 KVM_RUN した後の `KVM_SET_CPUID2` を
  `EINVAL` で拒否する (`kvm_can_set_cpuid_and_feature_msrs()` → `kvm_cpuid_check_equal()`)。
  よって B にはカーネル側の 1 行パッチが要る。
  * 未パッチ kernel 7.3.6 では runtime SET が `Invalid argument` で失敗
  * パッチ後は成功し、`KVM_GET_CPUID2` で bit31=0 が返り、戻すことも可能 (A/B 検証済み)
* `hv-vendor-id` を指定しない場合の既定は `Microsoft Hv`。ところが現行 XML は
  `value='Unknown'` (7 文字 + NUL 詰め) にしており、既定の識別子を壊している。
* `migratable='on'` は invtsc (invariant TSC) を落とす。`migratable='off'` で invtsc=1 になる
  (実測: 0 → 1)。Windows の QPC は invariant TSC 前提なので FPS に直結。
* `virsh save` はこのドメインでは失敗する:
  `VFIO migration init failed ... ivshmem peer mode` で migration blocker が立つため。
  `migratable='off'` でも `invtsc flag` で止まる (`virsh save` に --unsafe が無い)。

## 2. A: パッチ不要・即効 (まずこれをやる)

`win11-stealth.xml` は以下を織り込んだ実機寄せ構成:

* `<cpu ... migratable='off'>` + `<feature policy='require' name='topoext'/>`
  → invtsc が入る。`hypervisor` ビットは **立てたまま**
* `<hyperv><vendor_id value='Microsoft Hv'/>` → Hyper-V そのものに見える
* `<kvm><hidden state='on'/></kvm>` は維持 → KVMKVMKVM も 0x40000100 も出ない (実測)
* TPM 2.0、NIC の MAC を実 OUI (04:d4:c4 = ASUSTeK) に、SMBIOS は host
* ゲストには Hyper-V ホスト = Core Isolation/VBS 有効な実機と同じ見え方になる

ホスト側の追加チューニング:

```
# 1 GiB ページを 24 個予約して <memoryBacking> で使う (32 GiB ゲストなら 32 個)
sudo sysctl -w vm.nr_hugepages=32            # 恒久化は /etc/sysctl.d/
# vCPU を載せるコア (8-15,24-31) の governor を performance に
for c in 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31; do
  echo performance | sudo tee /sys/devices/system/cpu/cpu$c/cpufreq/scaling_governor
done
```

## 3. B: 実行時フリップ (本命)

### 3.1 QEMU

`qemu-runtime-hypervisor-bit.patch` を QEMU 11.1.3 に当ててビルド:

```
asp update qemu && asp export qemu && cd qemu
cp ~/vm-stealth-bits/qemu-runtime-hypervisor-bit.patch .
# PKGBUILD の source=() に当該 patch を追加して makepkg -si
```

内容: realized 後の `qom-set <cpu> hypervisor` を許可し、
`KVM_GET_CPUID2` → bit31 反転 → `KVM_SET_CPUID2` するだけ。

### 3.2 カーネル

`linux-allow-runtime-hypervisor-bit.patch` (1 箇所だけ):

```
asp update linux && asp export linux && cd linux
cp ~/vm-stealth-bits/linux-allow-runtime-hypervisor-bit.patch .
# 同様に PKGBUILD に追加してビルド・インストール
```

内容: `kvm_cpuid_check_equal()` で **leaf 1 の bit31 差だけは許す**。
MAXPHYADDR 等の「戻せない」状態には触らないので安全側。

### 3.3 使い方

```
virsh start win11-stealth
# ... Windows がデスクトップまで上がるのを待つ (この間は高速) ...
~/vm-stealth-bits/stealth-on.sh win11-stealth      # ビットを消す
looking-glass-client                               # そのあとゲーム起動
```

戻すとき / ゲスト内で再起動した後:

```
~/vm-stealth-bits/stealth-off.sh win11-stealth
```

確認:

```
~/vm-stealth-bits/check-bit.sh win11-stealth       # 全部 false なら OK
```

### 3.4 注意

* フリップは `virsh suspend` → `qom-set` → `virsh resume` で行う。
  実行中に叩くと KVM_RUN 中の vcpu mutex 待ちで一瞬固まる。
* ゲスト内リブートでは CPUID は再構築されないので、ビットは消えたまま。
  速度重視なら再起動後に `stealth-off.sh`。
* コールドブートすればビットは戻る (=既定は実機偽装なしの高速側)。
* 消したあとも 0x40000000 系は残る。ビットだけ見る検知には効くが、
  leaf を舐める本気の検知には「Hyper-V ホスト」と見える (それは A と同じ)。
* `migratable='off'` のため `virsh managedsave`/`save` は使えない
  (使いたい場合は `migratable='on'` + `<timer name='tsc' frequency='4292174' mode='native'/>`)。

## 4. この XML 固有の注意

* **BitLocker**: TPM を 1.2 → 2.0 に変えている。BitLocker 有効なら回復キーを控えるか、
  先に `manage-bde -protectors -disable C:` 相当で保護を外しておくこと。
* **MAC 変更**: Windows のネットワークプロファイルが作り直される (実害は小さい)。
* 不要なら `win11-stealth` は `virsh undefine --nvram win11-stealth` で消してよい。

## 現状 (2026-12-05 時点)

EAC EOS は依然として VM を検知して拒否する(`Launcher finished with: 206`)。詳細と検証ログは
`REPORT.md` を参照。ハイパーバイザビットは「効かない」ことが確定したので、現在は
**hv enlightenment 無効 + ビット off 起動**(必要なら `stealth-off.sh` で戻せる)。

* qemu-guest-agent を COM1 (isa-serial) に移設したので、`virsh qemu-agent-command` ではなく
  `./ga.py exec <exe> <args...>` / `./ga.py read <path>` を使う
* ivshmem は 1022:14e8 に偽装済み(ドライバは再署名して導入)。
* ゲストは AutoAdminLogon 有効(registry に保存済み)
* パッチ済み kernel で稼働中: `7.3.7-arch1-1.1`
