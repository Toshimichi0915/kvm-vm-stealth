#!/usr/bin/env bash
set -euo pipefail
shopt -u patsub_replacement 2>/dev/null || true
cd "$(dirname "$0")"
die() { echo "$0: $*" >&2; exit 1; }
if [[ ! -f host.conf ]]; then
    cp host.conf.example host.conf
    die "created host.conf from host.conf.example: edit it (extra devices, vCPUs, memory, ...) and re-run"
fi
. ./host.conf

usage() {
    cat >&2 <<EOF
usage: $0 NAME [--no-enlightenment] [--print | --output FILE | --define]
  NAME                 ドメイン名。定義済みなら UUID / MAC / NVRAM のパスを引き継ぐ
  --no-enlightenment   Hyper-V Enlightenment と -overcommit cpu-pm=on を外す (win11-stealth 相当)
  --print              標準出力へ出力 (既定)
  --output FILE        ファイルへ出力
  --define             virsh define で登録 (起動中のドメインには次回起動時から反映)
EOF
    exit 2
}

NAME="${1:-}"
[[ -n $NAME ]] || usage
shift
ENLIGHTENMENT=1
MODE=print
while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-enlightenment) ENLIGHTENMENT=0 ;;
        --print) MODE=print ;;
        --output) MODE=file; OUT="${2:?}"; shift ;;
        --define) MODE=define ;;
        *) usage ;;
    esac
    shift
done

URI="${LIBVIRT_URI:-qemu:///system}"
V=(virsh -c "$URI")

expand_list() {
    local out=() r
    IFS=, read -ra parts <<<"$1"
    for r in "${parts[@]}"; do
        if [[ $r == *-* ]]; then out+=($(seq "${r%-*}" "${r#*-}")); else out+=("$r"); fi
    done
    echo "${out[*]}"
}

xml_escape() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
compress() {
    local -a c=($(printf '%s\n' "$@" | sort -n))
    local out="" s=${c[0]} p=${c[0]} x
    for x in "${c[@]:1}" ""; do
        if [[ -n $x && $x -eq $((p + 1)) ]]; then p=$x; continue; fi
        if [[ $p -eq $s ]]; then out+="${out:+,}$s"; else out+="${out:+,}$s-$p"; fi
        s=$x; p=$x
    done
    echo "$out"
}

# 既存の定義から、ゲストから見える識別子を引き継ぐ
EXISTING=""
if xml=$("${V[@]}" dumpxml "$NAME" --inactive 2>/dev/null); then EXISTING=$xml; fi
xpath() { printf '%s' "$EXISTING" | xmllint --xpath "$1" - 2>/dev/null || true; }

UUID_LINE=""
if [[ -n $EXISTING ]]; then
    u=$(xpath 'string(/domain/uuid)')
    [[ -n $u ]] && UUID_LINE="  <uuid>$u</uuid>"
fi

# CPU ピン留め: vCPU は cpu0 と別のダイ (CCD) に、エミュレータは cpu0 のダイの先頭コアに載せる
CPU_TOPO=/sys/devices/system/cpu
die_id() { cat "$CPU_TOPO/cpu$1/topology/die_id"; }
core_list() { expand_list "$(cat "$CPU_TOPO/cpu$1/topology/core_cpus_list")"; }
cores_of() {
    local c key seen=" "
    for c in $1; do
        key=$(cat "$CPU_TOPO/cpu$c/topology/core_cpus_list")
        [[ $seen == *" $key "* ]] || { seen+="$key "; echo "$c"; }
    done
}

declare -A DIE_CPUS
for c in $(expand_list "$(cat "$CPU_TOPO/present")"); do DIE_CPUS["$(die_id "$c")"]+="$c "; done
dies=($(printf '%s\n' "${!DIE_CPUS[@]}" | sort -n))
HOST_DIE=$(die_id 0)
GUEST_DIE="${VCPU_DIE:-$HOST_DIE}"
if [[ -z "${VCPU_DIE:-}" ]]; then
    for d in "${dies[@]}"; do [[ $d != "$HOST_DIE" ]] && { GUEST_DIE=$d; break; }; done
fi
[[ -n "${DIE_CPUS[$GUEST_DIE]:-}" ]] || die "die $GUEST_DIE not found (available: ${dies[*]})"

EMULATOR_CORES=2
mapfile -t hcores < <(cores_of "${DIE_CPUS[$HOST_DIE]}")
[[ ${#hcores[@]} -ge $EMULATOR_CORES ]] || die "die $HOST_DIE has only ${#hcores[@]} cores"
mapfile -t gcores < <(cores_of "${DIE_CPUS[$GUEST_DIE]}")
if [[ $GUEST_DIE == "$HOST_DIE" ]]; then gcores=("${gcores[@]:$EMULATOR_CORES}"); fi
[[ ${#gcores[@]} -gt 0 ]] || die "no cores left for vCPUs on die $GUEST_DIE"

emulator_cpus=()
for c in "${hcores[@]:0:$EMULATOR_CORES}"; do emulator_cpus+=($(core_list "$c")); done
EMULATOR_CPUS=$(compress "${emulator_cpus[@]}")

gcpus=()
for c in "${gcores[@]}"; do gcpus+=($(core_list "$c")); done
THREADS=$(core_list "${gcpus[0]}" | wc -w)
if [[ -n "$VCPU" ]]; then
    [[ $VCPU -ge $THREADS && $((VCPU % THREADS)) -eq 0 ]] || die "VCPU must be a positive multiple of $THREADS"
    gcpus=("${gcpus[@]:0:$VCPU}")
fi
VCPUS=${#gcpus[@]}
CORES=$((VCPUS / THREADS))
VCPUPIN=""
for i in "${!gcpus[@]}"; do VCPUPIN+="    <vcpupin vcpu='$i' cpuset='${gcpus[$i]}'/>"$'\n'; done
VCPUPIN=${VCPUPIN%$'\n'}

if [[ -n "$MEM_GIB" ]]; then
    MEMORY_KIB=$((MEM_GIB * 1048576))
else
    MEMORY_KIB=$(awk '/^MemTotal:/{print int($2 / 4 / 1048576) * 1048576}' /proc/meminfo)
fi
[[ $MEMORY_KIB -gt 0 ]] || die "could not determine guest memory"

# SMBIOS はホストの DMI をそのまま写す (シリアルは root しか読めない)
DMI=/sys/class/dmi/id
dmi() { cat "$DMI/$1" 2>/dev/null || true; }
entry() { [[ -n $2 ]] && printf "      <entry name='%s'>%s</entry>\n" "$1" "$(xml_escape "$2")"; }
SYSINFO=$(
cat <<EOF
    <bios>
$(entry vendor "$(dmi bios_vendor)")
$(entry version "$(dmi bios_version)")
$(entry date "$(dmi bios_date)")
    </bios>
    <system>
$(entry manufacturer "$(dmi sys_vendor)")
$(entry product "$(dmi product_name)")
$(entry version "$(dmi product_version)")
$(entry serial "$(dmi product_serial)")
$(entry sku "$(dmi product_sku)")
$(entry family "$(dmi product_family)")
    </system>
    <baseBoard>
$(entry manufacturer "$(dmi board_vendor)")
$(entry product "$(dmi board_name)")
$(entry version "$(dmi board_version)")
$(entry serial "${BOARD_SERIAL:-$(dmi board_serial)}")
$(entry asset "$(dmi board_asset)")
    </baseBoard>
    <chassis>
$(entry manufacturer "$(dmi chassis_vendor)")
$(entry version "$(dmi chassis_version)")
$(entry serial "$(dmi chassis_serial)")
$(entry asset "$(dmi chassis_asset)")
    </chassis>
EOF
)
SYSINFO=$(grep -v '^$' <<<"$SYSINFO")

NVRAM_TEMPLATE=/usr/share/edk2/x64/OVMF_VARS.4m.fd
nvram_path=""
[[ -n $EXISTING ]] && nvram_path=$(xpath 'string(/domain/os/nvram)')
if [[ -n $nvram_path ]]; then
    NVRAM="    <nvram template='$NVRAM_TEMPLATE' templateFormat='raw' format='raw'>$nvram_path</nvram>"
else
    NVRAM="    <nvram template='$NVRAM_TEMPLATE'/>"
fi

HYPERV=""; HYPERVCLOCK=""; OVERCOMMIT_ARGS=""
if [[ $ENLIGHTENMENT -eq 1 ]]; then
    HYPERV=$(cat <<'EOF'
    <hyperv mode='custom'>
      <relaxed state='on'/>
      <vapic state='on'/>
      <spinlocks state='on' retries='8191'/>
      <vpindex state='on'/>
      <runtime state='on'/>
      <synic state='on'/>
      <stimer state='on'/>
      <vendor_id state='on' value='Microsoft Hv'/>
      <frequencies state='on'/>
      <tlbflush state='on'/>
      <ipi state='on'/>
      <avic state='on'/>
    </hyperv>
EOF
)
    HYPERVCLOCK="    <timer name='hypervclock' present='yes'/>"
    OVERCOMMIT_ARGS="    <qemu:arg value='-overcommit'/>
    <qemu:arg value='cpu-pm=on'/>"
fi

case "$(sed -n 's/^vendor_id[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo | head -1)" in
    AuthenticAMD|HygonGenuine) TOPOEXT="    <feature policy='require' name='topoext'/>" ;;
    *) TOPOEXT="" ;;
esac

mac=""
[[ -n $EXISTING ]] && mac=$(xpath 'string(/domain/devices/interface/mac/@address)')
if [[ -z $mac && -n "$MAC_PREFIX" ]]; then
    mac=$(printf '%s:%02x:%02x:%02x' "$MAC_PREFIX" $((RANDOM % 256)) $((RANDOM % 256)) $((RANDOM % 256)))
fi
MAC_LINE=""
[[ -n $mac ]] && MAC_LINE="      <mac address='$mac'/>"

QGA_SOCKET="${QGA_SOCKET_DIR:-/var/lib/libvirt/qemu}/$NAME.agent"

# PipeWire のソケットを探すディレクトリは、QEMU を動かすユーザー (qemu.conf の user) に合わせる
qemu_uid() {
    local u
    u=$(sed -n 's/^[[:space:]]*user[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${QEMU_CONF:-/etc/libvirt/qemu.conf}" | tail -1)
    case "$u" in
        '') id -u qemu ;;
        +*) echo "${u#+}" ;;
        *) id -u "$u" ;;
    esac
}
RUNTIME_DIR="${RUNTIME_DIR:-/run/user/$(qemu_uid)}"

# vfio-pci に割り当て済みのデバイスを、クラス別の固定スロットに割り当てる (既存ゲストの構成を維持するため)
mapfile -t BDFS < <(for p in /sys/bus/pci/drivers/vfio-pci/*/; do b=$(basename "$p"); [[ $b == *:*:*.* ]] && echo "$b"; done | sort)
[[ ${#BDFS[@]} -gt 0 ]] || die "no devices bound to vfio-pci"

declare -A GUEST_BUS=([03]=0x06 [0403]=0x07 [01]=0x09 [0c03]=0x0a)
declare -A used=()
take_bus() {
    local b=$1
    while [[ -n "${used[$b]:-}" ]]; do b=$(printf '0x%02x' $((b + 1))); done
    used[$b]=1
    echo "$b"
}
hostdev() {
    local d=${1%%:*} rest=${1#*:}
    local bus=${rest%%:*} slot_func=${rest#*:}
    local slot=${slot_func%.*} func=${slot_func#*.}
    local boot=""
    [[ -n $3 ]] && boot="
      <boot order='$3'/>"
    printf "    <hostdev mode='subsystem' type='pci' managed='yes'>
      <driver name='vfio'/>
      <source>
        <address domain='0x%04x' bus='0x%02x' slot='0x%02x' function='0x%x'/>
      </source>%s
      <address type='pci' domain='0x0000' bus='%s' slot='0x00' function='0x0'/>
    </hostdev>" \
        "$((16#$d))" "$((16#$bus))" "$((16#$slot))" "$((16#$func))" "$boot" "$2"
}
HOSTDEVS=""
boot_seen=0
for bdf in "${BDFS[@]}"; do
    c=$(cat "/sys/bus/pci/devices/$bdf/class"); c=${c#0x}
    role=${c:0:4}
    [[ -n "${GUEST_BUS[$role]:-}" ]] || role=${c:0:2}
    bus=$(take_bus "${GUEST_BUS[$role]:-0x0b}")
    boot=""
    if [[ $role == 01 && $boot_seen -eq 0 ]]; then boot_seen=1; boot=1; fi
    HOSTDEVS+=$(hostdev "$bdf" "$bus" "$boot")$'\n'
done
HOSTDEVS=${HOSTDEVS%$'\n'}

declare -A VALS=(
    [NAME]=$NAME [UUID]=$UUID_LINE [MEMORY_KIB]=$MEMORY_KIB [VCPUS]=$VCPUS [VCPUPIN]=$VCPUPIN
    [EMULATOR_CPUS]=$EMULATOR_CPUS [SYSINFO]=$SYSINFO [MACHINE]="${MACHINE:-q35}" [NVRAM]=$NVRAM
    [HYPERV]=$HYPERV [TOPOEXT]=$TOPOEXT [CORES]=$CORES [THREADS]=$THREADS [HYPERVCLOCK]=$HYPERVCLOCK
    [MAC]=$MAC_LINE [QGA_SOCKET]=$QGA_SOCKET [RUNTIME_DIR]=$RUNTIME_DIR [HOSTDEVS]=$HOSTDEVS
    [EXTRA_DEVICES]="${EXTRA_DEVICES:-}" [EXTRA_COMMANDLINE]="${EXTRA_COMMANDLINE:-}"
    [OVERCOMMIT_ARGS]=$OVERCOMMIT_ARGS
)

# 行全体が @KEY@ の行は VALS[KEY] のブロックで置き換え (空なら行ごと削除)、それ以外は行内置換
render() {
    local line k out
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ ^@([A-Z_]+)@$ ]]; then
            k=${BASH_REMATCH[1]}
            [[ -n "${VALS[$k]:-}" ]] && printf '%s\n' "${VALS[$k]}"
            continue
        fi
        out=$line
        for k in "${!VALS[@]}"; do out=${out//@$k@/${VALS[$k]}}; done
        printf '%s\n' "$out"
    done < templates/win11.xml.in
}

xml=$(render)
case "$MODE" in
    print) printf '%s\n' "$xml" ;;
    file) printf '%s\n' "$xml" > "$OUT"; echo "wrote $OUT" ;;
    define)
        tmp=$(mktemp)
        printf '%s\n' "$xml" > "$tmp"
        virt-xml-validate "$tmp" domain || { rm -f "$tmp"; die "invalid domain XML"; }
        "${V[@]}" define "$tmp"
        rm -f "$tmp"
        ;;
esac
