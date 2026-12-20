### AnyKernel3 Ramdisk Mod Script
## OnePlus Universal Kernel with NMS
## OSMOSIS @ XDA-Developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=OnePlus Universal Kernel
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.check_boot_version=1
do.cleanuponabort=1
device.name1=
device.name2=
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
keycheck.timeout=25
'; } # end properties

### AnyKernel install
## boot shell variables
block=boot
is_slot_device=auto
ramdisk_compression=auto
patch_vbmeta_flag=auto
no_magisk_check=1

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh

# Universal 6.12 guard. AK3's own check compares only X.Y.Z-androidNN, so it cannot
# tell 6.12 GEN5 from GEN6, and nothing stops CPUs these Oryon-built kernels cannot run.
# The zip's generation comes from its own Image. The phone's comes from the first source
# that has it: the target boot partition, then the target vendor_boot's stock modules
# (for kernels that drop it from their version, e.g. "-android16-OP-WILD"; a raw
# partition, so it reads the same in Android and recovery), then mounted modules.
uni_gen_of() { strings "$1" 2>/dev/null | grep -m1 -oE "$2" | sed -n 's/.*-android[0-9]*-\([0-9][0-9]*\).*/\1/p'; }
uni_ver='Linux version 6\.12\.[0-9]+-android[0-9]+-[0-9]+'
uni_mod='vermagic=6\.12\.[0-9]+-android[0-9]+-[0-9]+'
uni_img_gen=$(uni_gen_of "$AKHOME/Image" "$uni_ver")
if [ -n "$uni_img_gen" ]; then
  uni_dev_gen=$(uni_gen_of "$BLOCK" "$uni_ver")
  if [ -z "$uni_dev_gen" ]; then
    magiskboot decompress "$BLOCK" "$AKHOME/uni_kernel" >/dev/null 2>&1
    uni_dev_gen=$(uni_gen_of "$AKHOME/uni_kernel" "$uni_ver")
    rm -f "$AKHOME/uni_kernel"
  fi
  uni_src=boot
  if [ -z "$uni_dev_gen" ]; then
    uni_src=vendor_boot
    for uni_vb in /dev/block/by-name/vendor_boot$SLOT /dev/block/bootdevice/by-name/vendor_boot$SLOT; do
      [ -e "$uni_vb" ] || continue
      rm -rf "$AKHOME/uni_vb"; mkdir -p "$AKHOME/uni_vb"
      # magiskboot unpack exits 3 for a vendor_boot image and writes its ramdisk already decompressed.
      uni_dev_gen=$(cd "$AKHOME/uni_vb" && dd if="$uni_vb" of=vb.img bs=1048576 2>/dev/null || exit 0
        magiskboot unpack vb.img >/dev/null 2>&1
        for r in $(find . -name '*.cpio'); do
          magiskboot decompress "$r" "$r.raw" >/dev/null 2>&1 && r="$r.raw"
          g=$(uni_gen_of "$r" "$uni_mod")
          [ -n "$g" ] && { echo "$g"; break; }
        done)
      rm -rf "$AKHOME/uni_vb"
      [ -n "$uni_dev_gen" ] && break
    done
  fi
  if [ -z "$uni_dev_gen" ]; then
    uni_src=vendor_dlkm
    for uni_ko in /vendor_dlkm/lib/modules/*.ko /vendor/lib/modules/*.ko; do
      [ -f "$uni_ko" ] || continue
      uni_dev_gen=$(uni_gen_of "$uni_ko" "$uni_mod")
      break
    done
  fi
  [ -n "$uni_dev_gen" ] || abort "  -> ERROR: cannot read this phone's 6.12 KMI generation (boot, vendor_boot, modules). Abort."
  ui_print "  -> KMI generation: Image=$uni_img_gen | Device=$uni_dev_gen (from $uni_src)"
  [ "$uni_dev_gen" = "$uni_img_gen" ] || abort "  -> MISMATCH KMI generation: this zip is GEN$uni_img_gen, the phone is GEN$uni_dev_gen. Use the GEN$uni_dev_gen kernel. Abort."
  grep -qw paca /proc/cpuinfo || abort "  -> This CPU lacks pointer authentication (paca); this kernel is built for Oryon-class cores and would not boot (e.g. Pad Lite). Abort."
fi

kernel_version=$(cat /proc/version | awk -F '-' '{print $1}' | awk '{print $3}')
case $kernel_version in
    4.1*) ksu_supported=true ;;
    5.1*) ksu_supported=true ;;
    6.12*) ksu_supported=true ;;
    6.1*) ksu_supported=true ;;
    6.6*) ksu_supported=true ;;
    *) ksu_supported=false ;;
esac

ui_print "KSU Supported: $ksu_supported"
$ksu_supported || abort "Non-GKI Device, Abort"

# =============
# Root detection method (Magisk detection)
# =============
if [ -d /data/adb/magisk ] || [ -f /sbin/.magisk ]; then
    ui_print "-----------------"
    ui_print " "
    ui_print "Magisk Has Been Detected (Residual Files)"
    ui_print "Flashing the Kernel May Brick Your Device"
    ui_print "Do You Want To Continue?"
    ui_print "-----------------"
    ui_print " "
    ui_print " "
    ui_print "Volume Up: Exit script (Recommended)"
    ui_print "Volume Down: Continue Installation (At Your Own Risk)"
    ui_print "============="

    handle_input
    key_click="$KEY_RESULT"

    case "$key_click" in
        "KEY_VOLUMEUP")
            ui_print "You Have Selected To Exit The Script, The Installation Has Been Safely Terminated"
            ui_print " You Chose To Exit, Installation Aborted Safely"
            exit 0
            ;;
        "KEY_VOLUMEDOWN")
            ui_print "You Have Chosen To Continue The Installation. Please Be Aware Of The Risks"
            ui_print " You Chose To Continue Installation, Proceed With Caution"
            ;;
        *)
            ui_print "Unknown Key Input, Script Has Exited"
            ui_print " Unknown Key Input, Exiting Script"
            exit 1
            ;;
    esac
fi

ui_print "Start Installing The Kernel..."

split_boot

if [ -f "split_img/ramdisk.cpio" ]; then
    unpack_ramdisk
    write_boot
else
    flash_boot
fi

# The susfs module built against THIS kernel travels inside this zip, so it can never be
# paired with a kernel it was not compiled for. AK3 unpacks to a tmpfs that do.cleanup=1
# removes, so hand it to storage on the way past.
#
# Best-effort by design. In recovery without decryption /data/media/0 is unreadable and
# every target below fails; the kernel must still flash, so nothing here is allowed to
# matter. update-binary runs without `set -e`, so a failing test or cp cannot abort it.
# When this does fail, the zip itself is still on the device and the loader reads the
# module straight out of it.
if [ -f "$AKHOME/susfs_guard_lkm.ko" ]; then
  susfs_placed=
  for susfs_dir in /sdcard/Download /storage/emulated/0/Download /data/local/tmp; do
    if [ -d "$susfs_dir" ] && cp -f "$AKHOME/susfs_guard_lkm.ko" "$susfs_dir/" 2>/dev/null; then
      susfs_placed=$susfs_dir
      break
    fi
  done
  if [ -n "$susfs_placed" ]; then
    ui_print " " "susfs module placed in $susfs_placed"
  else
    ui_print " " "susfs module left in the zip (/data not writable here)"
  fi
fi
