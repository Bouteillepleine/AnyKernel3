### AnyKernel methods (DO NOT CHANGE)
## osm0sis @ xda-developers

[ "$OUTFD" ] || OUTFD=$1;

# set up working directory variables
[ "$AKHOME" ] || AKHOME=$PWD;
BOOTIMG=$AKHOME/boot.img;
BIN=$AKHOME/tools;
PATCH=$AKHOME/patch;
RAMDISK=$AKHOME/ramdisk;
SPLITIMG=$AKHOME/split_img;

### output/testing functions:
# ui_print "<text>" [...]
ui_print() {
  until [ ! "$1" ]; do
    echo "ui_print $1
      ui_print" >> /proc/self/fd/$OUTFD;
    shift;
  done;
}

# abort ["<text>" [...]]
abort() {
  ui_print " " "$@";
  exit 1;
}

# contains <string> <substring>
contains() {
  [ "${1#*$2}" != "$1" ];
}

# file_getprop <file> <property>
file_getprop() {
  grep "^$2=" "$1" | tail -n1 | cut -d= -f2-;
}
###

### file/directory attributes functions:
# set_perm <owner> <group> <mode> <file> [<file2> ...]
set_perm() {
  local uid gid mod;
  uid=$1; gid=$2; mod=$3;
  shift 3;
  chown $uid:$gid "$@" || chown $uid.$gid "$@";
  chmod $mod "$@";
}

# set_perm_recursive <owner> <group> <dir_mode> <file_mode> <dir> [<dir2> ...]
set_perm_recursive() {
  local uid gid dmod fmod;
  uid=$1; gid=$2; dmod=$3; fmod=$4;
  shift 4;
  while [ "$1" ]; do
    chown -R $uid:$gid "$1" || chown -R $uid.$gid "$1";
    find "$1" -type d -exec chmod $dmod {} +;
    find "$1" -type f -exec chmod $fmod {} +;
    shift;
  done;
}
###

### dump_boot functions:
# split_boot (dump and split image only)
split_boot() {
  local splitfail;

  if [ ! -e "$(echo "$BLOCK" | cut -d\  -f1)" ]; then
    abort "Invalid partition. Aborting...";
  fi;
  if echo "$BLOCK" | grep -q ' '; then
    BLOCK=$(echo "$BLOCK" | cut -d\  -f1);
    CUSTOMDD=$(echo "$BLOCK" | cut -d\  -f2-);
  elif [ ! "$CUSTOMDD" ]; then
    CUSTOMDD="bs=1048576";
  fi;
  if [ -f "$BIN/nanddump" ]; then
    nanddump -f $BOOTIMG $BLOCK;
  else
    dd if=$BLOCK of=$BOOTIMG $CUSTOMDD;
  fi;
  if [ $? != 0 ]; then
    abort "Dumping image failed. Aborting...";
  fi;

  mkdir -p $SPLITIMG;
  cd $SPLITIMG;
  if [ -f "$BIN/unpackelf" ] && unpackelf -i $BOOTIMG -h -q 2>/dev/null; then
    if [ -f "$BIN/elftool" ]; then
      mkdir elftool_out;
      elftool unpack -i $BOOTIMG -o elftool_out;
    fi;
    unpackelf -i $BOOTIMG;
    [ $? != 0 ] && splitfail=1;
    mv -f boot.img-kernel kernel.gz;
    mv -f boot.img-ramdisk ramdisk.cpio.gz;
    mv -f boot.img-cmdline cmdline.txt 2>/dev/null;
    if [ -f boot.img-dt -a ! -f "$BIN/elftool" ]; then
      case $(od -ta -An -N4 boot.img-dt | sed -e 's/ del//' -e 's/   //g') in
        QCDT|ELF) mv -f boot.img-dt dt;;
        *)
          gzip -c kernel.gz > kernel.gz-dtb;
          cat boot.img-dt >> kernel.gz-dtb;
          rm -f boot.img-dt kernel.gz;
        ;;
      esac;
    fi;
  elif [ -f "$BIN/mboot" ]; then
    mboot -u -f $BOOTIMG;
  elif [ -f "$BIN/dumpimage" ]; then
    dd bs=$(($(printf '%d\n' 0x$(hexdump -n 4 -s 12 -e '16/1 "%02x""\n"' $BOOTIMG)) + 64)) count=1 conv=notrunc if=$BOOTIMG of=boot-trimmed.img;
    dumpimage -l boot-trimmed.img > header;
    grep "Name:" header | cut -c15- > boot.img-name;
    grep "Type:" header | cut -c15- | cut -d\  -f1 > boot.img-arch;
    grep "Type:" header | cut -c15- | cut -d\  -f2 > boot.img-os;
    grep "Type:" header | cut -c15- | cut -d\  -f3 | cut -d- -f1 > boot.img-type;
    grep "Type:" header | cut -d\( -f2 | cut -d\) -f1 | cut -d\  -f1 | cut -d- -f1 > boot.img-comp;
    grep "Address:" header | cut -c15- > boot.img-addr;
    grep "Point:" header | cut -c15- > boot.img-ep;
    dumpimage -p 0 -o kernel.gz boot-trimmed.img;
    [ $? != 0 ] && splitfail=1;
    case $(cat boot.img-type) in
      Multi) dumpimage -p 1 -o ramdisk.cpio.gz boot-trimmed.img;;
      RAMDisk) mv -f kernel.gz ramdisk.cpio.gz;;
    esac;
  elif [ -f "$BIN/rkcrc" ]; then
    dd bs=4096 skip=8 iflag=skip_bytes conv=notrunc if=$BOOTIMG of=ramdisk.cpio.gz;
  else
    (set -o pipefail; magiskboot unpack -h $BOOTIMG 2>&1 | tee infotmp >&2);
    case $? in
      1) splitfail=1;;
      2) touch chromeos;;
    esac;
  fi;

  if [ $? != 0 -o "$splitfail" ]; then
    abort "Splitting image failed. Aborting...";
  fi;
  cd $AKHOME;
}

# unpack_ramdisk (extract ramdisk only)
unpack_ramdisk() {
  local comp;

  cd $SPLITIMG;
  if [ -f ramdisk.cpio.gz ]; then
    if [ -f "$BIN/mkmtkhdr" ]; then
      mv -f ramdisk.cpio.gz ramdisk.cpio.gz-mtk;
      dd bs=512 skip=1 conv=notrunc if=ramdisk.cpio.gz-mtk of=ramdisk.cpio.gz;
    fi;
    mv -f ramdisk.cpio.gz ramdisk.cpio;
  fi;

  if [ -f ramdisk.cpio ]; then
    comp=$(magiskboot decompress ramdisk.cpio 2>&1 | grep -v 'raw' | sed -n 's;.*\[\(.*\)\];\1;p');
  else
    abort "No ramdisk found to unpack. Aborting...";
  fi;
  if [ "$comp" ]; then
    mv -f ramdisk.cpio ramdisk.cpio.$comp;
    magiskboot decompress ramdisk.cpio.$comp ramdisk.cpio;
    if [ $? != 0 ] && $comp --help 2>/dev/null; then
      echo "Attempting ramdisk unpack with busybox $comp..." >&2;
      $comp -dc ramdisk.cpio.$comp > ramdisk.cpio;
    fi;
  fi;

  [ -d $RAMDISK ] && mv -f $RAMDISK $AKHOME/rdtmp;
  mkdir -p $RAMDISK;
  chmod 755 $RAMDISK;

  cd $RAMDISK;
  EXTRACT_UNSAFE_SYMLINKS=1 cpio -d -F $SPLITIMG/ramdisk.cpio -i;
  if [ $? != 0 -o ! "$(ls)" ]; then
    abort "Unpacking ramdisk failed. Aborting...";
  fi;
  if [ -d "$AKHOME/rdtmp" ]; then
    cp -af $AKHOME/rdtmp/* .;
  fi;
}
### dump_boot (dump and split image, then extract ramdisk)
dump_boot() {
  split_boot;
  unpack_ramdisk;
}
###

### write_boot functions:
# repack_ramdisk (repack ramdisk only)
repack_ramdisk() {
  local comp packfail mtktype;

  cd $AKHOME;
  if [ "$RAMDISK_COMPRESSION" != "auto" ] && [ "$(grep HEADER_VER $SPLITIMG/infotmp | sed -n 's;.*\[\(.*\)\];\1;p')" -gt 3 ]; then
    ui_print " " "Warning: Only lz4-l ramdisk compression is allowed with hdr v4+ images. Resetting to auto...";
    RAMDISK_COMPRESSION=auto;
  fi;
  case $RAMDISK_COMPRESSION in
    auto|"") comp=$(ls $SPLITIMG/ramdisk.cpio.* 2>/dev/null | grep -v 'mtk' | rev | cut -d. -f1 | rev);;
    none|cpio) comp="";;
    gz) comp=gzip;;
    lzo) comp=lzop;;
    bz2) comp=bzip2;;
    lz4-l) comp=lz4_legacy;;
    *) comp=$RAMDISK_COMPRESSION;;
  esac;

  if [ -f "$BIN/mkbootfs" ]; then
    mkbootfs $RAMDISK > ramdisk-new.cpio;
  else
    cd $RAMDISK;
    find . | cpio -H newc -o > $AKHOME/ramdisk-new.cpio;
  fi;
  [ $? != 0 ] && packfail=1;

  cd $AKHOME;
  if [ ! "$NO_MAGISK_CHECK" ]; then
    magiskboot cpio ramdisk-new.cpio test;
    magisk_patched=$?;
  fi;
  [ "${magisk_patched:-0}" -eq 1 ] && magiskboot cpio ramdisk-new.cpio "extract .backup/.magisk $SPLITIMG/.magisk";
  if [ "$comp" ]; then
    magiskboot compress=$comp ramdisk-new.cpio;
    if [ $? != 0 ] && $comp --help 2>/dev/null; then
      echo "Attempting ramdisk repack with busybox $comp..." >&2;
      $comp -9c ramdisk-new.cpio > ramdisk-new.cpio.$comp;
      [ $? != 0 ] && packfail=1;
      rm -f ramdisk-new.cpio;
    fi;
  fi;
  if [ "$packfail" ]; then
    abort "Repacking ramdisk failed. Aborting...";
  fi;

  if [ -f "$BIN/mkmtkhdr" -a -f "$SPLITIMG/boot.img-base" ]; then
    mtktype=$(od -ta -An -N8 -j8 $SPLITIMG/ramdisk.cpio.gz-mtk | sed -e 's/ nul//g' -e 's/   //g' | tr '[:upper:]' '[:lower:]');
    case $mtktype in
      rootfs|recovery) mkmtkhdr --$mtktype ramdisk-new.cpio*;;
    esac;
  fi;
}

# flash_boot (build, sign and write image only)
flash_boot() {
  local varlist i kernel ramdisk fdt cmdline comp part0 part1 nocompflag signfail pk8 cert avbtype;

  cd $SPLITIMG;
  if [ -f "$BIN/mkimage" ]; then
    varlist="name arch os type comp addr ep";
  elif [ -f "$BIN/mk" -a -f "$BIN/unpackelf" -a -f boot.img-base ]; then
    mv -f cmdline.txt boot.img-cmdline 2>/dev/null;
    varlist="cmdline base pagesize kernel_offset ramdisk_offset tags_offset";
  fi;
  for i in $varlist; do
    if [ -f boot.img-$i ]; then
      eval local $i=\"$(cat boot.img-$i)\";
    fi;
  done;

  cd $AKHOME;
  for i in zImage zImage-dtb Image Image-dtb Image.gz Image.gz-dtb Image.bz2 Image.bz2-dtb Image.lzo Image.lzo-dtb Image.lzma Image.lzma-dtb Image.xz Image.xz-dtb Image.lz4 Image.lz4-dtb Image.fit; do
    if [ -f $i ]; then
      kernel=$AKHOME/$i;
      break;
    fi;
  done;
  if [ "$kernel" ]; then
    if [ -f "$BIN/mkmtkhdr" -a -f "$SPLITIMG/boot.img-base" ]; then
      mkmtkhdr --kernel $kernel;
      kernel=$kernel-mtk;
    fi;
  elif [ "$(ls $SPLITIMG/kernel* 2>/dev/null)" ]; then
    kernel=$(ls $SPLITIMG/kernel* | grep -v 'kernel_dtb' | tail -n1);
  fi;
  if [ "$(ls ramdisk-new.cpio* 2>/dev/null)" ]; then
    ramdisk=$AKHOME/$(ls ramdisk-new.cpio* | tail -n1);
  elif [ -f "$BIN/mkmtkhdr" -a -f "$SPLITIMG/boot.img-base" ]; then
    ramdisk=$SPLITIMG/ramdisk.cpio.gz-mtk;
  else
    ramdisk=$(ls $SPLITIMG/ramdisk.cpio* 2>/dev/null | tail -n1);
  fi;
  for fdt in dt recovery_dtbo dtb; do
    for i in $AKHOME/$fdt $AKHOME/$fdt.img $SPLITIMG/$fdt; do
      if [ -f $i ]; then
        eval local $fdt=$i;
        break;
      fi;
    done;
  done;

  cd $SPLITIMG;
  if [ -f "$BIN/mkimage" ]; then
    [ "$comp" == "uncompressed" ] && comp=none;
    part0=$kernel;
    case $type in
      Multi) part1=":$ramdisk";;
      RAMDisk) part0=$ramdisk;;
    esac;
    mkimage -A $arch -O $os -T $type -C $comp -a $addr -e $ep -n "$name" -d $part0$part1 $AKHOME/boot-new.img;
  elif [ -f "$BIN/elftool" ]; then
    [ "$dt" ] && dt="$dt,rpm";
    [ -f cmdline.txt ] && cmdline="cmdline.txt@cmdline";
    elftool pack -o $AKHOME/boot-new.img header=elftool_out/header $kernel $ramdisk,ramdisk $dt $cmdline;
  elif [ -f "$BIN/mboot" ]; then
    cp -f $kernel kernel;
    cp -f $ramdisk ramdisk.cpio.gz;
    mboot -d $SPLITIMG -f $AKHOME/boot-new.img;
  elif [ -f "$BIN/rkcrc" ]; then
    rkcrc -k $ramdisk $AKHOME/boot-new.img;
  elif [ -f "$BIN/mkbootimg" -a -f "$BIN/unpackelf" -a -f boot.img-base ]; then
    [ "$dt" ] && dt="--dt $dt";
    mkbootimg --kernel $kernel --ramdisk $ramdisk --cmdline "$cmdline" --base $base --pagesize $pagesize --kernel_offset $kernel_offset --ramdisk_offset $ramdisk_offset --tags_offset "$tags_offset" $dt --output $AKHOME/boot-new.img;
  else
    [ "$kernel" ] && cp -f $kernel kernel;
    [ "$ramdisk" ] && cp -f $ramdisk ramdisk.cpio;
    [ "$dt" -a -f extra ] && cp -f $dt extra;
    for i in dtb recovery_dtbo; do
      [ "$(eval echo \$$i)" -a -f $i ] && cp -f $(eval echo \$$i) $i;
    done;
    case $kernel in
      *Image*)
        if [ ! "$magisk_patched" -a ! "$NO_MAGISK_CHECK" ]; then
          magiskboot cpio ramdisk.cpio test;
          magisk_patched=$?;
        fi;
        if [ "${magisk_patched:-0}" -eq 1 ]; then
          ui_print " " "Magisk detected! Patching kernel so reflashing Magisk is not necessary...";
          comp=$(magiskboot decompress kernel 2>&1 | grep -vE 'raw|zimage' | sed -n 's;.*\[\(.*\)\];\1;p');
          (magiskboot split $kernel || magiskboot decompress $kernel kernel) 2>/dev/null;
          if [ $? != 0 -a "$comp" ] && $comp --help 2>/dev/null; then
            echo "Attempting kernel unpack with busybox $comp..." >&2;
            $comp -dc $kernel > kernel;
          fi;
          # legacy SAR kernel string skip_initramfs -> want_initramfs
          magiskboot hexpatch kernel 736B69705F696E697472616D6673 77616E745F696E697472616D6673;
          if [ "$(file_getprop $AKHOME/anykernel.sh do.modules)" == 1 ] && [ "$(file_getprop $AKHOME/anykernel.sh do.systemless)" == 1 ]; then
            strings kernel 2>/dev/null | grep -E -m1 'Linux version.*#' > $AKHOME/vertmp;
          fi;
          if [ "$comp" ]; then
            magiskboot compress=$comp kernel kernel.$comp;
            if [ $? != 0 ] && $comp --help 2>/dev/null; then
              echo "Attempting kernel repack with busybox $comp..." >&2;
              $comp -9c kernel > kernel.$comp;
            fi;
            mv -f kernel.$comp kernel;
          fi;
          [ ! -f .magisk ] && magiskboot cpio ramdisk.cpio "extract .backup/.magisk .magisk";
          export $(cat .magisk);
          for fdt in dtb extra kernel_dtb recovery_dtbo; do
            [ -f $fdt ] && magiskboot dtb $fdt patch; # remove dtb verity/avb
          done;
        elif [ -d /data/data/me.weishu.kernelsu ] && [ "$(file_getprop $AKHOME/anykernel.sh do.modules)" == 1 ] && [ "$(file_getprop $AKHOME/anykernel.sh do.systemless)" == 1 ]; then
          ui_print " " "KernelSU detected! Setting up for kernel helper module...";
          comp=$(magiskboot decompress kernel 2>&1 | grep -vE 'raw|zimage' | sed -n 's;.*\[\(.*\)\];\1;p');
          (magiskboot split $kernel || magiskboot decompress $kernel kernel) 2>/dev/null;
          if [ $? != 0 -a "$comp" ] && $comp --help 2>/dev/null; then
            echo "Attempting kernel unpack with busybox $comp..." >&2;
            $comp -dc $kernel > kernel;
          fi;
          strings kernel > stringstmp 2>/dev/null;
          if grep -q -E '^/data/adb/ksud$' stringstmp; then
            touch $AKHOME/kernelsu_patched;
            grep -E -m1 'Linux version.*#' stringstmp > $AKHOME/vertmp;
            [ -d $RAMDISK/overlay.d ] && ui_print " " "Warning: overlay.d detected in ramdisk but not currently supported by KernelSU!";
          else
            ui_print " " "Warning: No KernelSU support detected in kernel!";
          fi;
          rm -f stringstmp;
          if [ "$comp" ]; then
            magiskboot compress=$comp kernel kernel.$comp;
            if [ $? != 0 ] && $comp --help 2>/dev/null; then
              echo "Attempting kernel repack with busybox $comp..." >&2;
              $comp -9c kernel > kernel.$comp;
            fi;
            mv -f kernel.$comp kernel;
          fi;
        else
          case $kernel in
            *-dtb) rm -f kernel_dtb;;
          esac;
        fi;
        unset magisk_patched KEEPVERITY KEEPFORCEENCRYPT RECOVERYMODE PREINITDEVICE SHA1 RANDOMSEED; # leave PATCHVBMETAFLAG set for repack
      ;;
    esac;
    case $RAMDISK_COMPRESSION in
      none|cpio) nocompflag="-n";;
    esac;
    case $PATCH_VBMETA_FLAG in
      auto|"") [ "$PATCHVBMETAFLAG" ] || export PATCHVBMETAFLAG=false;;
      1) export PATCHVBMETAFLAG=true;;
      *) export PATCHVBMETAFLAG=false;;
    esac;
    magiskboot repack $nocompflag $BOOTIMG $AKHOME/boot-new.img;
  fi;
  if [ $? != 0 ]; then
    abort "Repacking image failed. Aborting...";
  fi;
  [ "$PATCHVBMETAFLAG" ] && unset PATCHVBMETAFLAG;
  [ -f .magisk ] && touch $AKHOME/magisk_patched;

  cd $AKHOME;
  if [ -f "$BIN/futility" -a -d "$BIN/chromeos" ]; then
    if [ -f "$SPLITIMG/chromeos" ]; then
      echo "Signing with CHROMEOS..." >&2;
      futility vbutil_kernel --pack boot-new-signed.img --keyblock $BIN/chromeos/kernel.keyblock --signprivate $BIN/chromeos/kernel_data_key.vbprivk --version 1 --vmlinuz boot-new.img --bootloader $BIN/chromeos/empty --config $BIN/chromeos/empty --arch arm --flags 0x1;
    fi;
    [ $? != 0 ] && signfail=1;
  fi;
  if [ -d "$BIN/avb" ]; then
    pk8=$(ls $BIN/avb/*.pk8);
    cert=$(ls $BIN/avb/*.x509.*);
    case $BLOCK in
      *recovery*|*RECOVERY*|*SOS*) avbtype=recovery;;
      *) avbtype=boot;;
    esac;
    if [ -f "$BIN/boot_signer-dexed.jar" ]; then
      if [ -f /system/bin/dalvikvm ] && [ "$(/system/bin/dalvikvm -Xnoimage-dex2oat -cp $BIN/boot_signer-dexed.jar com.android.verity.BootSignature -verify boot.img 2>&1 | grep VALID)" ]; then
        echo "Signing with AVBv1 /$avbtype..." >&2;
        /system/bin/dalvikvm -Xnoimage-dex2oat -cp $BIN/boot_signer-dexed.jar com.android.verity.BootSignature /$avbtype boot-new.img $pk8 $cert boot-new-signed.img;
      fi;
    else
      if magiskboot verify boot.img; then
        echo "Signing with AVBv1 /$avbtype..." >&2;
        magiskboot sign /$avbtype boot-new.img $cert $pk8;
      fi;
    fi;
  fi;
  if [ $? != 0 -o "$signfail" ]; then
    abort "Signing image failed. Aborting...";
  fi;
  mv -f boot-new-signed.img boot-new.img 2>/dev/null;

  if [ ! -f boot-new.img ]; then
    abort "No repacked image found to flash. Aborting...";
  elif [ "$(wc -c < boot-new.img)" -gt "$(wc -c < boot.img)" ]; then
    abort "New image larger than target partition. Aborting...";
  elif [ "$(tail -c 64 boot.img | head -c 4)" == "AVBf" ] && [ "$(wc -c < boot-new.img)" != "$(wc -c < boot.img)" ]; then
    abort "Repacked image is incomplete, nothing was flashed. Free up storage and try again. Aborting...";
  fi;
  blockdev --setrw $BLOCK 2>/dev/null;
  if [ -f "$BIN/flash_erase" -a -f "$BIN/nandwrite" ]; then
    flash_erase $BLOCK 0 0;
    nandwrite -p $BLOCK boot-new.img;
  elif [ "$CUSTOMDD" ]; then
    dd if=/dev/zero of=$BLOCK $CUSTOMDD 2>/dev/null;
    dd if=boot-new.img of=$BLOCK $CUSTOMDD;
  else
    cat boot-new.img /dev/zero > $BLOCK 2>/dev/null || true;
  fi;
  if [ $? != 0 ]; then
    abort "Flashing image failed. Aborting...";
  fi;
  # storage can report a write error after dd has finished, so read the image back
  if [ "$CUSTOMDD" == "bs=1048576" ]; then
    blockdev --flushbufs $BLOCK 2>/dev/null;
    if ! head -c $(wc -c < boot-new.img) $BLOCK | cmp -s - boot-new.img; then
      abort "Partition was not written correctly. Do not reboot, flash again. Aborting...";
    fi;
  fi;
}

# flash_generic <name>
flash_generic() {
  local avb avbblock avbpath file flags img imgblock imgsz isro isunmounted path;

  cd $AKHOME;
  for file in $1 $1.img; do
    if [ -f $file ]; then
      img=$file;
      break;
    fi;
  done;

  if [ "$img" -a ! -f ${1}_flashed ]; then
    for path in /dev/block/mapper /dev/block/by-name /dev/block/bootdevice/by-name; do
      for file in $1 $1$SLOT; do
        if [ -e $path/$file ]; then
          imgblock=$path/$file;
          break 2;
        fi;
      done;
    done;
    if [ ! "$imgblock" ]; then
      abort "$1 partition could not be found. Aborting...";
    fi;
    if [ ! "$NO_BLOCK_DISPLAY" ]; then
      ui_print " " "$imgblock";
    fi;
    if [ "$path" == "/dev/block/mapper" ]; then
      avb=$(httools_static avb $1);
      [ $? == 0 ] || abort "Failed to parse fstab entry for $1. Aborting...";
      if [ "$avb" ] && [ ! "$NO_VBMETA_PARTITION_PATCH" ]; then
        flags=$(httools_static disable-flags);
        [ $? == 0 ] || abort "Failed to parse top-level vbmeta. Aborting...";
        if [ "$flags" == "enabled" ]; then
          ui_print " " "dm-verity detected! Patching $avb...";
          for avbpath in /dev/block/mapper /dev/block/by-name /dev/block/bootdevice/by-name; do
            for file in $avb $avb$SLOT; do
              if [ -e $avbpath/$file ]; then
                avbblock=$avbpath/$file;
                break 2;
              fi;
            done;
          done;
          cd $BIN;
          httools_static patch $1 $AKHOME/$img $avbblock || abort "Failed to patch $1 on $avb. Aborting...";
          cd $AKHOME;
        fi
      fi
      imgsz=$(wc -c < $img);
      if [ "$imgsz" != "$(wc -c < $imgblock)" ]; then
        if [ -d /postinstall/tmp -a "$SLOT_SELECT" == "inactive" ]; then
          echo "Resizing $1$SLOT snapshot..." >&2;
          snapshotupdater_static update $1 $imgsz || abort "Resizing $1$SLOT snapshot failed. Aborting...";
        else
          echo "Removing any existing $1_ak3..." >&2;
          lptools_static remove $1_ak3;
          echo "Clearing any merged cow partitions..." >&2;
          lptools_static clear-cow;
          echo "Attempting to create $1_ak3..." >&2;
          if lptools_static create $1_ak3 $imgsz; then
            echo "Replacing $1$SLOT with $1_ak3..." >&2;
            lptools_static unmap $1_ak3 || abort "Unmapping $1_ak3 failed. Aborting...";
            lptools_static map $1_ak3 || abort "Mapping $1_ak3 failed. Aborting...";
            lptools_static replace $1_ak3 $1$SLOT || abort "Replacing $1$SLOT failed. Aborting...";
            imgblock=/dev/block/mapper/$1_ak3;
            ui_print " " "Warning: $1$SLOT replaced in super. Reboot before further logical partition operations.";
          else
            echo "Creating $1_ak3 failed. Attempting to resize $1$SLOT..." >&2;
            httools_static umount $1 || abort "Unmounting $1 failed. Aborting...";
            if [ -e $path/$1-verity ]; then
              lptools_static unmap $1-verity || abort "Unmapping $1-verity failed. Aborting...";
            fi
            lptools_static unmap $1$SLOT || abort "Unmapping $1$SLOT failed. Aborting...";
            lptools_static resize $1$SLOT $imgsz || abort "Resizing $1$SLOT failed. Aborting...";
            lptools_static map $1$SLOT || abort "Mapping $1$SLOT failed. Aborting...";
            isunmounted=1;
          fi
        fi
      fi
    elif [ "$(wc -c < $img)" -gt "$(wc -c < $imgblock)" ]; then
      abort "New $1 image larger than $1 partition. Aborting...";
    fi;
    isro=$(blockdev --getro $imgblock 2>/dev/null);
    blockdev --setrw $imgblock 2>/dev/null;
    if [ -f "$BIN/flash_erase" -a -f "$BIN/nandwrite" ]; then
      flash_erase $imgblock 0 0;
      nandwrite -p $imgblock $img;
    elif [ "$CUSTOMDD" ]; then
      dd if=/dev/zero of=$imgblock 2>/dev/null;
      dd if=$img of=$imgblock;
    else
      cat $img /dev/zero > $imgblock 2>/dev/null || true;
    fi;
    if [ $? != 0 ]; then
      abort "Flashing $1 failed. Aborting...";
    fi;
    if [ "$isro" != 0 ]; then
      blockdev --setro $imgblock 2>/dev/null;
    fi;
    if [ "$isunmounted" -a "$path" == "/dev/block/mapper" ]; then
      httools_static mount $1 || abort "Mounting $1 failed. Aborting...";
    fi
    touch ${1}_flashed;
  fi;
}

# flash_dtbo (backwards compatibility for flash_generic)
flash_dtbo() { flash_generic dtbo; }

### write_boot (repack ramdisk then build, sign and write image, vendor_dlkm and dtbo)
write_boot() {
  repack_ramdisk;
  flash_boot;
  flash_generic vendor_boot; # temporary until hdr v4 can be unpacked/repacked fully by magiskboot
  flash_generic vendor_kernel_boot; # temporary until hdr v4 can be unpacked/repacked fully by magiskboot
  flash_generic vendor_dlkm;
  flash_generic system_dlkm;
  flash_generic dtbo;
}
###

### file editing functions:
# backup_file <file>
backup_file() { [ ! -f $1~ ] && cp -fp $1 $1~; }

# restore_file <file>
restore_file() { [ -f $1~ ] && cp -fp $1~ $1; rm -f $1~; }

# replace_string <file> <if search string> <original string> <replacement string> <scope>
replace_string() {
  [ "$5" == "global" ] && local scope=g;
  if ! grep -q "$2" $1; then
    sed -i "s;${3};${4};${scope}" $1;
  fi;
}

# replace_section <file> <begin search string> <end search string> <replacement string>
replace_section() {
  local begin endstr last end;
  begin=$(grep -n -m1 "$2" $1 | cut -d: -f1);
  if [ "$begin" ]; then
    if [ "$3" == " " -o ! "$3" ]; then
      endstr='^[[:space:]]*$';
      last=$(wc -l $1 | cut -d\  -f1);
    else
      endstr="$3";
    fi;
    for end in $(grep -n "$endstr" $1 | cut -d: -f1) $last; do
      if [ "$end" ] && [ "$begin" -lt "$end" ]; then
        sed -i "${begin},${end}d" $1;
        [ "$end" == "$last" ] && echo >> $1;
        sed -i "${begin}s;^;${4}\n;" $1;
        break;
      fi;
    done;
  fi;
}

# remove_section <file> <begin search string> <end search string>
remove_section() {
  local begin endstr last end;
  begin=$(grep -n -m1 "$2" $1 | cut -d: -f1);
  if [ "$begin" ]; then
    if [ "$3" == " " -o ! "$3" ]; then
      endstr='^[[:space:]]*$';
      last=$(wc -l $1 | cut -d\  -f1);
    else
      endstr="$3";
    fi;
    for end in $(grep -n "$endstr" $1 | cut -d: -f1) $last; do
      if [ "$end" ] && [ "$begin" -lt "$end" ]; then
        sed -i "${begin},${end}d" $1;
        break;
      fi;
    done;
  fi;
}

# insert_line <file> <if search string> <before|after> <line match string> <inserted line>
insert_line() {
  local offset line;
  if ! grep -q "$2" $1; then
    case $3 in
      before) offset=0;;
      after) offset=1;;
    esac;
    line=$((`grep -n -m1 "$4" $1 | cut -d: -f1` + offset));
    if [ -f $1 -a "$line" ] && [ "$(wc -l $1 | cut -d\  -f1)" -lt "$line" ]; then
      echo "$5" >> $1;
    else
      sed -i "${line}s;^;${5}\n;" $1;
    fi;
  fi;
}

# replace_line <file> <line replace string> <replacement line> <scope>
replace_line() {
  local lines line;
  if grep -q "$2" $1; then
    lines=$(grep -n "$2" $1 | cut -d: -f1 | sort -nr);
    [ "$4" == "global" ] || lines=$(echo "$lines" | tail -n1);
    for line in $lines; do
      sed -i "${line}s;.*;${3};" $1;
    done;
  fi;
}

# remove_line <file> <line match string> <scope>
remove_line() {
  local lines line;
  if grep -q "$2" $1; then
    lines=$(grep -n "$2" $1 | cut -d: -f1 | sort -nr);
    [ "$3" == "global" ] || lines=$(echo "$lines" | tail -n1);
    for line in $lines; do
      sed -i "${line}d" $1;
    done;
  fi;
}

# prepend_file <file> <if search string> <patch file>
prepend_file() {
  if ! grep -q "$2" $1; then
    echo "$(cat $PATCH/$3 $1)" > $1;
  fi;
}

# insert_file <file> <if search string> <before|after> <line match string> <patch file>
insert_file() {
  local offset line;
  if ! grep -q "$2" $1; then
    case $3 in
      before) offset=0;;
      after) offset=1;;
    esac;
    line=$((`grep -n -m1 "$4" $1 | cut -d: -f1` + offset));
    sed -i "${line}s;^;\n;" $1;
    sed -i "$((line - 1))r $PATCH/$5" $1;
  fi;
}

# append_file <file> <if search string> <patch file>
append_file() {
  if ! grep -q "$2" $1; then
    echo -ne "\n" >> $1;
    cat $PATCH/$3 >> $1;
    echo -ne "\n" >> $1;
  fi;
}

# replace_file <file> <permissions> <patch file>
replace_file() {
  cp -pf $PATCH/$3 $1;
  chmod $2 $1;
}

# patch_fstab <fstab file> <mount match name> <fs match type> block|mount|fstype|options|flags <original string> <replacement string>
patch_fstab() {
  local entry part newpart newentry;
  entry=$(grep "$2[[:space:]]" $1 | grep "$3");
  if [ ! "$(echo "$entry" | grep "$6")" -o "$6" == " " -o ! "$6" ]; then
    case $4 in
      block) part=$(echo "$entry" | awk '{ print $1 }');;
      mount) part=$(echo "$entry" | awk '{ print $2 }');;
      fstype) part=$(echo "$entry" | awk '{ print $3 }');;
      options) part=$(echo "$entry" | awk '{ print $4 }');;
      flags) part=$(echo "$entry" | awk '{ print $5 }');;
    esac;
    newpart=$(echo "$part" | sed -e "s;${5};${6};" -e "s; ;;g" -e 's;,\{2,\};,;g' -e 's;,*$;;g' -e 's;^,;;g');
    newentry=$(echo "$entry" | sed "s;${part};${newpart};");
    sed -i "s;${entry};${newentry};" $1;
  fi;
}

# patch_cmdline <cmdline entry name> <replacement string>
patch_cmdline() {
  local cmdfile cmdtmp match;
  if [ -f "$SPLITIMG/cmdline.txt" ]; then
    cmdfile=$SPLITIMG/cmdline.txt;
  else
    cmdfile=$AKHOME/cmdtmp;
    grep "^cmdline=" $SPLITIMG/header | cut -d= -f2- > $cmdfile;
  fi;
  if ! grep -q "$1" $cmdfile; then
    cmdtmp=$(cat $cmdfile);
    echo "$cmdtmp $2" > $cmdfile;
    sed -i -e 's;^[ \t]*;;' -e 's;  *; ;g' -e 's;[ \t]*$;;' $cmdfile;
  else
    match=$(grep -o "$1.*$" $cmdfile | cut -d\  -f1);
    sed -i -e "s;${match};${2};" -e 's;^[ \t]*;;' -e 's;  *; ;g' -e 's;[ \t]*$;;' $cmdfile;
  fi;
  if [ -f "$AKHOME/cmdtmp" ]; then
    sed -i "s|^cmdline=.*|cmdline=$(cat $cmdfile)|" $SPLITIMG/header;
    rm -f $cmdfile;
  fi;
}

# patch_prop <prop file> <prop name> <new prop value>
patch_prop() {
  if ! grep -q "^$2=" $1; then
    echo -ne "\n$2=$3\n" >> $1;
  else
    local line=$(grep -n -m1 "^$2=" $1 | cut -d: -f1);
    sed -i "${line}s;.*;${2}=${3};" $1;
  fi;
}

# patch_ueventd <ueventd file> <device node> <permissions> <chown> <chgrp>
patch_ueventd() {
  local file dev perm user group newentry line;
  file=$1; dev=$2; perm=$3; user=$4;
  shift 4;
  group="$@";
  newentry=$(printf "%-23s   %-4s   %-8s   %s\n" "$dev" "$perm" "$user" "$group");
  line=$(grep -n -m1 "$dev" $file | cut -d: -f1);
  if [ "$line" ]; then
    sed -i "${line}s;.*;${newentry};" $file;
  else
    echo -ne "\n$newentry\n" >> $file;
  fi;
}
###

### configuration/setup functions:
# reset_ak [keep]
reset_ak() {
  local current i;

  # Backwards compatibility for old API
  [ "$no_block_display" ] && NO_BLOCK_DISPLAY="$no_block_display";
  unset no_block_display;

  current=$(dirname $AKHOME/*-files/current);
  if [ -d "$current" ]; then
    for i in $BOOTIMG $AKHOME/boot-new.img; do
      [ -e $i ] && cp -af $i $current;
    done;
    for i in $current/*; do
      [ -f $i ] && rm -f $AKHOME/$(basename $i);
    done;
  fi;
  [ -d $SPLITIMG ] && rm -rf $RAMDISK;
  rm -rf $BOOTIMG $SPLITIMG $AKHOME/*-new* $AKHOME/*-files/current;

  if [ "$1" == "keep" ]; then
    [ -d $AKHOME/rdtmp ] && mv -f $AKHOME/rdtmp $RAMDISK;
  else
    rm -rf $PATCH $AKHOME/rdtmp;
  fi;
  if [ ! "$NO_BLOCK_DISPLAY" ]; then
    ui_print " ";
  fi;
  setup_ak;
}

# setup_ak
setup_ak() {
  local blockfiles plistboot plistinit plistreco parttype name part mtdmount mtdpart mtdname target;

  # Backwards compatibility for old API
  [ "$block" ] && BLOCK="$block";
  [ "$is_slot_device" ] && IS_SLOT_DEVICE="$is_slot_device";
  [ "$ramdisk_compression" ] && RAMDISK_COMPRESSION="$ramdisk_compression";
  [ "$patch_vbmeta_flag" ] && PATCH_VBMETA_FLAG="$patch_vbmeta_flag";
  [ "$customdd" ] && CUSTOMDD="$customdd";
  [ "$slot_select" ] && SLOT_SELECT="$slot_select";
  [ "$no_block_display" ] && NO_BLOCK_DISPLAY="$no_block_display";
  [ "$no_magisk_check" ] && NO_MAGISK_CHECK="$no_magisk_check";
  unset block is_slot_device ramdisk_compression patch_vbmeta_flag customdd slot_select no_block_display no_magisk_check;

  # slot detection enabled by IS_SLOT_DEVICE=1 or auto (from anykernel.sh)
  case $IS_SLOT_DEVICE in
    1|auto)
      SLOT=$(getprop ro.boot.slot_suffix 2>/dev/null);
      [ "$SLOT" ] || SLOT=$(grep -o 'androidboot.slot_suffix=.*$' /proc/cmdline | cut -d\  -f1 | cut -d= -f2);
      [ "$SLOT" ] || SLOT=$(sed -n 's/^androidboot.slot_suffix = "\(.*\)"$/\1/p' /proc/bootconfig 2>/dev/null);
      if [ ! "$SLOT" ]; then
        SLOT=$(getprop ro.boot.slot 2>/dev/null);
        [ "$SLOT" ] || SLOT=$(grep -o 'androidboot.slot=.*$' /proc/cmdline | cut -d\  -f1 | cut -d= -f2);
        [ "$SLOT" ] && SLOT=_$SLOT;
      fi;
      [ "$SLOT" == "normal" ] && unset SLOT;
      if [ "$SLOT" ]; then
        if [ -d /postinstall/tmp -a ! "$SLOT_SELECT" ]; then
          SLOT_SELECT=inactive;
        fi;
        case $SLOT_SELECT in
          inactive)
            case $SLOT in
              _a) SLOT=_b;;
              _b) SLOT=_a;;
            esac;
          ;;
        esac;
      fi;
      if [ ! "$SLOT" -a "$IS_SLOT_DEVICE" == 1 ]; then
        abort "Unable to determine active slot. Aborting...";
      fi;
    ;;
  esac;

  # clean up any template placeholder files
  cd $AKHOME;
  rm -f modules/system/lib/modules/placeholder patch/placeholder ramdisk/placeholder;
  rmdir -p modules patch ramdisk 2>/dev/null;

  # automate simple multi-partition setup for hdr_v4 boot + init_boot + vendor_kernel_boot (for dtb only until magiskboot supports hdr v4 vendor_ramdisk unpack/repack)
  if [ -e "/dev/block/bootdevice/by-name/init_boot$SLOT" -a ! -f init_v4_setup ] && [ -f dtb -o -d vendor_ramdisk -o -d vendor_patch ]; then
    echo "Setting up for simple automatic init_boot flashing..." >&2;
    (mkdir boot-files;
    mv -f Image* boot-files;
    mkdir init_boot-files;
    mv -f ramdisk patch init_boot-files;
    mkdir vendor_kernel_boot-files;
    mv -f dtb vendor_kernel_boot-files;
    mv -f vendor_ramdisk vendor_kernel_boot-files/ramdisk;
    mv -f vendor_patch vendor_kernel_boot-files/patch) 2>/dev/null;
    touch init_v4_setup;
  # automate simple multi-partition setup for hdr_v3+ boot + vendor_boot with dtb/dlkm (for v3 only until magiskboot supports hdr v4 vendor_ramdisk unpack/repack)
  elif [ -e "/dev/block/bootdevice/by-name/vendor_boot$SLOT" -a ! -f vendor_v3_setup ] && [ -f dtb -o -d vendor_ramdisk -o -d vendor_patch ]; then
    echo "Setting up for simple automatic vendor_boot flashing..." >&2;
    (mkdir boot-files;
    mv -f Image* ramdisk patch boot-files;
    mkdir vendor_boot-files;
    mv -f dtb vendor_boot-files;
    mv -f vendor_ramdisk vendor_boot-files/ramdisk;
    mv -f vendor_patch vendor_boot-files/patch) 2>/dev/null;
    touch vendor_v3_setup;
  fi;

  # target block partition detection enabled by BLOCK=<partition filename> or auto (from anykernel.sh)
  case $BLOCK in
    /dev/*)
      if [ "$SLOT" ] && [ -e "$BLOCK$SLOT" ]; then
        target=$BLOCK$SLOT;
      elif [ -e "$BLOCK" ]; then
        target=$BLOCK;
      fi;
    ;;
    *)
      # maintain brief lists of historic matching partition type names for boot, recovery and init_boot/ramdisk
      plistboot="boot BOOT LNX android_boot bootimg KERN-A kernel KERNEL";
      plistreco="recovery RECOVERY SOS android_recovery recovery_ramdisk";
      plistinit="init_boot ramdisk";
      case $BLOCK in
        auto) parttype="$plistinit $plistboot";;
        boot|kernel) parttype=$plistboot;;
        recovery|recovery_ramdisk) parttype=$plistreco;;
        init_boot|ramdisk) parttype=$plistinit;;
        *) parttype=$BLOCK;;
      esac;
      for name in $parttype; do
        for part in $name$SLOT $name; do
          if [ "$(grep -w "$part" /proc/mtd 2>/dev/null)" ]; then
            mtdmount=$(grep -w "$part" /proc/mtd);
            mtdpart=$(echo "$mtdmount" | cut -d\" -f2);
            if [ "$mtdpart" == "$part" ]; then
              mtdname=$(echo "$mtdmount" | cut -d: -f1);
            else
              abort "Unable to determine mtd $BLOCK partition. Aborting...";
            fi;
            [ -e /dev/mtd/$mtdname ] && target=/dev/mtd/$mtdname;
          elif [ -e /dev/block/by-name/$part ]; then
            target=/dev/block/by-name/$part;
          elif [ -e /dev/block/bootdevice/by-name/$part ]; then
            target=/dev/block/bootdevice/by-name/$part;
          elif [ -e /dev/block/platform/*/by-name/$part ]; then
            target=/dev/block/platform/*/by-name/$part;
          elif [ -e /dev/block/platform/*/*/by-name/$part ]; then
            target=/dev/block/platform/*/*/by-name/$part;
          elif [ -e /dev/$part ]; then
            target=/dev/$part;
          fi;
          [ "$target" ] && break 2;
        done;
      done;
    ;;
  esac;
  if [ "$target" ]; then
    BLOCK=$(ls $target 2>/dev/null);
  else
    abort "Unable to determine $BLOCK partition. Aborting...";
  fi;
  if [ ! "$NO_BLOCK_DISPLAY" ]; then
    ui_print "$BLOCK";
  fi;
  
  # allow multi-partition ramdisk modifying configurations (using reset_ak)
  name=$(basename $BLOCK | sed -e 's/_a$//' -e 's/_b$//');
  if [ "$BLOCK" ] && [ ! -d "$RAMDISK" -a ! -d "$PATCH" ]; then
    blockfiles=$AKHOME/$name-files;
    if [ "$(ls $blockfiles 2>/dev/null)" ]; then
      cp -af $blockfiles/* $AKHOME;
    else
      mkdir $blockfiles;
    fi;
    touch $blockfiles/current;
  fi;

  # run attributes function for current block if it exists
  type attributes >/dev/null 2>&1 && attributes; # backwards compatibility
  type ${name}_attributes >/dev/null 2>&1 && ${name}_attributes;
}
###
# Unpacks the kernel of a boot image (or a bare compressed kernel) to $AKHOME/uni_kernel
uni_unpack_kernel() {
  local d="$AKHOME/uni_boot"
  rm -rf "$d" "$AKHOME/uni_kernel"; mkdir -p "$d"
  (cd "$d" && dd if="$1" of=b.img bs=1048576 && { magiskboot unpack b.img; [ -f kernel ] || magiskboot decompress b.img kernel; }) >/dev/null 2>&1
  [ -f "$d/kernel" ] && mv -f "$d/kernel" "$AKHOME/uni_kernel"
  rm -rf "$d"
}

# Kernel version extraction function from kernel files (raw or compressed)
# Returns only X.X.X-androidYY, discards everything else
extract_kernel_version() {
  local target="$1"
  local ver_str

  # Attempt 1: raw (direct strings) - single grep extracts X.X.X-androidYY directly
  ver_str=$(strings "$target" 2>/dev/null | grep -oE 'Linux version [0-9]+\.[0-9]+\.[0-9]+-android[0-9]+' -m1 | cut -d' ' -f3)

  # Attempt 2: compressed kernel (MediaTek), unpack it first
  if [ -z "$ver_str" ]; then
    uni_unpack_kernel "$target"
    ver_str=$(strings "$AKHOME/uni_kernel" 2>/dev/null | grep -oE 'Linux version [0-9]+\.[0-9]+\.[0-9]+-android[0-9]+' -m1 | cut -d' ' -f3)
    rm -f "$AKHOME/uni_kernel"
  fi

  # A custom ROM can name its kernel without the Android branch
  [ -n "$ver_str" ] || ver_str=$(strings "$target" 2>/dev/null | grep -oE 'Linux version [0-9]+\.[0-9]+\.[0-9]+' -m1 | cut -d' ' -f3)

  echo "$ver_str"
}

# Version comparison: returns 0 if a >= b, 1 if a < b
version_ge() {
  local new=$1 dev=$2
  local n1 n2 n3 d1 d2 d3
  
  # Fast-track for exact matches (5.15.180 == 5.15.180)
  [ "$new" = "$dev" ] && return 0

  # Split into segments
  n1=$(echo "$new" | cut -d. -f1); n2=$(echo "$new" | cut -d. -f2); n3=$(echo "$new" | cut -d. -f3)
  d1=$(echo "$dev" | cut -d. -f1); d2=$(echo "$dev" | cut -d. -f2); d3=$(echo "$dev" | cut -d. -f3)

  # Check Major & Minor equality
  if [ "$n1" != "$d1" ] || [ "$n2" != "$d2" ]; then
    ui_print "  -> ERROR: Base version mismatch ($n1.$n2 vs $d1.$d2)"
    return 1
  fi

  # Check Patch version (e.g., .185 >= .180)
  if [ "$n3" -ge "$d3" ] 2>/dev/null; then
    return 0
  else
    ui_print "  -> ERROR: Downgrade detected ($n3 < $d3)"
    return 1
  fi
}

# Kernel Version Check Function: Image vs. Kernel in Device
do_check_boot_version() {
  ui_print " " "  -> Check kernel version compatibility..."

  # BYPASS: do.check_boot_version=0 in anykernel.sh skips check
  if [ "$(file_getprop anykernel.sh do.check_boot_version)" != 1 ]; then
    ui_print "  -> [BYPASS] do.check_boot_version=0: version check SKIPPED."
    ui_print "  -> [BYPASS] Forced flash. Proceed with caution!"
    return 1
  fi

  local new_ver dev_ver new_kver new_abranch dev_kver dev_abranch

  # Version from Image file (new kernel to flash)
  new_ver=$(extract_kernel_version "$AKHOME/Image")
  if [ -z "$new_ver" ]; then
    abort "  -> ERROR: Unable to read version from Image. Abort."
  fi

  # Version from device boot partition (target slot, direct read via $BLOCK)
  dev_ver=$(extract_kernel_version "$BLOCK")
  if [ -z "$dev_ver" ]; then
    abort "  -> ERROR: Unable to read version from device boot partition. Abort."
  fi

  # Split X.X.X and androidYY
  new_kver=$(echo "$new_ver" | cut -d- -f1)
  new_abranch=$(echo "$new_ver" | cut -d- -f2)
  dev_kver=$(echo "$dev_ver" | cut -d- -f1)
  dev_abranch=$(echo "$dev_ver" | cut -d- -f2)

  ui_print "  -> Image  : $new_ver"
  ui_print "  -> Device : $dev_ver"

  # Without the Android branch it is a custom ROM's kernel with its own patch level: only the series has to match
  if [ "$dev_ver" = "$dev_kver" ]; then
    [ "${new_kver%.*}" = "${dev_kver%.*}" ] || abort "  -> MISMATCH Kernel version: Image=$new_kver | Device=$dev_kver. Abort."
    ui_print "  -> Kernel version: custom ROM kernel, both are ${new_kver%.*}"
    return 0
  fi

  # Check 1: android branch must be exactly equal
  if [ "$new_abranch" != "$dev_abranch" ]; then
    abort "  -> MISMATCH Android branch: Image=$new_abranch | Device=$dev_abranch. Abort."
  fi

  # Check 2: kernel version Image must be >= Device
  if [ -n "$uni_allow_dev_kver" ] && [ "$dev_kver" = "$uni_allow_dev_kver" ]; then
    ui_print "  -> Kernel version: $new_kver on $dev_kver firmware, allowed for this kernel"
    return 0
  fi
  if ! version_ge "$new_kver" "$dev_kver"; then
    abort "  -> MISMATCH Kernel version: Image=$new_kver < Device=$dev_kver. Abort."
  fi

  ui_print "  -> Kernel version: COMPATIBLE ($new_ver >= $dev_ver)"
}

KEY_RESULT=""
TIMEOUT_LIMIT=9999

TIMEOUT_LIMIT=$(file_getprop anykernel.sh keycheck.timeout)
TIMEOUT_LIMIT=${TIMEOUT_LIMIT:-10}

get_now() {
    read -r uptime _ < /proc/uptime
    echo "${uptime%.*}"
}

find_volume_nodes() {
    local active_nodes=""
    for dev in /dev/input/event*; do
        [ -e "$dev" ] || continue
        local caps=""
        caps=$(timeout 0.2 getevent -p "$dev" 2>/dev/null)
        [ $? -eq 124 ] && continue # Skip frozen nodes entirely
        if echo "$caps" | grep -qE "KEY_VOLUMEUP|KEY_VOLUMEDOWN|0072|0073"; then
            active_nodes="$active_nodes $dev"
        fi
    done
    echo "$active_nodes"
}

VOLUME_DEVS=$(find_volume_nodes)

handle_input() {
    ui_print "Waiting for key release... (Auto-timeout in $TIMEOUT_LIMIT seconds)"
    KEY_RESULT="TIMEOUT"

    rm -f $AKHOME/ak3_hit_*

    local pids=""
    for dev in $VOLUME_DEVS; do
        local node_num="${dev##*event}"
        (
            getevent "$dev" 2>/dev/null | while read -r r_type r_code r_val; do
                if [ "$r_type" = "0001" ] && [ "$r_val" = "00000000" ]; then
                    case "$r_code" in
                        0073|73) echo "up" > "$AKHOME/ak3_hit_${node_num}"; break ;;
                        0072|72) echo "down" > "$AKHOME/ak3_hit_${node_num}"; break ;;
                    esac
                fi
            done
        ) &
        pids="$pids $!"
    done

    local START_TIME=$(get_now)

    while true; do
        local CURRENT_TIME=$(get_now)
        local ELAPSED=$(( CURRENT_TIME - START_TIME ))

        for dev in $VOLUME_DEVS; do
            local node_num="${dev##*event}"
            local hit_file="$AKHOME/ak3_hit_${node_num}"

            if [ -f "$hit_file" ]; then
                local click_type=$(cat "$hit_file")
                case "$click_type" in
                    "up")   KEY_RESULT="KEY_VOLUMEUP" ;;
                    "down") KEY_RESULT="KEY_VOLUMEDOWN" ;;
                esac
                break 2
            fi
        done

        if [ $ELAPSED -ge $TIMEOUT_LIMIT ]; then
            ui_print "Timeout reached!"
            break
        fi

        sleep 0.05
    done

    echo "$KEY_RESULT" > $AKHOME/ak3_key_result
    {
        kill -9 $pids 2>/dev/null
        killall -9 getevent 2>/dev/null
        rm -f $AKHOME/ak3_hit_*
    } >/dev/null 2>&1
}

### end methods

setup_ak;

# SukiSU and APatch can add their KPM patch to the kernel of this zip. A kernel built for Oryon CPUs
# (it contains the retaa instruction) crashes with that patch at boot.
if strings "$AKHOME/Image" 2>/dev/null | grep -q '^KP1158' &&
  [ "$(LC_ALL=C grep -c "$(printf '\377\013\137\326')" "$AKHOME/Image" 2>/dev/null)" -gt 100 ]; then
  abort "  -> This kernel does not boot with the KPM patch. Flash the zip again without KPM. Abort.";
fi

# The target slot's vendor_boot: its ramdisks in $AKHOME/uni_vb, the strings the guards need in uni_vb.txt.
# It is a raw partition, so unlike the mounted modules it belongs to the right slot and is there in recovery.
rm -rf "$AKHOME/uni_vb"; mkdir -p "$AKHOME/uni_vb"; : > "$AKHOME/uni_vb.txt"
for uni_p in /dev/block/by-name/vendor_boot$SLOT /dev/block/bootdevice/by-name/vendor_boot$SLOT; do
  [ -e "$uni_p" ] || continue
  (cd "$AKHOME/uni_vb" && dd if="$uni_p" of=vb.img bs=1048576 2>/dev/null || exit
    # magiskboot unpack exits 3 for a vendor_boot image and writes its ramdisk already decompressed.
    magiskboot unpack vb.img; rm -f vb.img dtb
    for r in $(find . -name '*.cpio'); do
      if magiskboot decompress "$r" "$r.raw"; then mv -f "$r.raw" "$r"; else rm -f "$r.raw"; fi
      strings "$r" | grep -E 'vermagic=|\.ko$|^__(tracepoint|tpstrtab)_android_' >> "$AKHOME/uni_vb.txt"
    done) >/dev/null 2>&1
  [ -s "$AKHOME/uni_vb.txt" ] && break
done

# Universal 6.12 guard. Runs before do_check_boot_version, which compares only X.Y.Z-androidNN, so it cannot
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
    uni_unpack_kernel "$BLOCK"
    uni_dev_gen=$(uni_gen_of "$AKHOME/uni_kernel" "$uni_ver")
    rm -f "$AKHOME/uni_kernel"
  fi
  uni_src=boot
  if [ -z "$uni_dev_gen" ]; then
    uni_src=vendor_boot
    uni_dev_gen=$(uni_gen_of "$AKHOME/uni_vb.txt" "$uni_mod")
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

# Sublevel of the phone's firmware kernel (uni_fw_sub 6.1 -> 157), read from its vendor modules.
uni_fw_sub() {
  local v=$(echo "$1" | sed 's/\./\\./g') ko s
  s=$(grep -m1 -oE "vermagic=$v\.[0-9]+" "$AKHOME/uni_vb.txt" | cut -d. -f3)
  [ -n "$s" ] || for ko in /vendor_dlkm/lib/modules/*.ko /vendor/lib/modules/*.ko; do
    [ -f "$ko" ] || continue
    s=$(strings "$ko" 2>/dev/null | grep -m1 -oE "vermagic=$v\.[0-9]+" | cut -d. -f3)
    [ -n "$s" ] && break
  done
  [ -n "$s" ] || s=$(strings "$BLOCK" 2>/dev/null | grep -m1 -oE "Linux version $v\.[0-9]+" | cut -d. -f3)
  echo "$s"
}

# Universal 6.1 guard. The Qualcomm and MediaTek 6.1 kernels both report android14-6.1, but their
# page flags and scheduler structs differ, and the Qualcomm one does not fit the Nord CE4 Lite (sm6375).
# The zip's vendor comes from its model file, the phone's from its device tree.
if strings "$AKHOME/Image" 2>/dev/null | grep -qE 'Linux version 6\.1\.[0-9]+-android14'; then
  uni_compat=$(tr '\0' '\n' < /proc/device-tree/compatible 2>/dev/null)
  case "$uni_compat" in
    *mediatek,*) uni_dev_vendor=MTK ;;
    *qcom,*) uni_dev_vendor=QC ;;
    *) abort "  -> ERROR: cannot read this phone's SoC vendor (/proc/device-tree/compatible). Abort." ;;
  esac
  uni_zip_vendor=QC
  ls "$AKHOME"/*-MTK_A1*.txt >/dev/null 2>&1 && uni_zip_vendor=MTK
  ui_print "  -> 6.1 SoC vendor: zip=$uni_zip_vendor | phone=$uni_dev_vendor"
  [ "$uni_zip_vendor" = "$uni_dev_vendor" ] || abort "  -> MISMATCH SoC vendor: this is the $uni_zip_vendor 6.1 kernel, the phone is $uni_dev_vendor. Abort."
  if [ "$uni_zip_vendor" = QC ] && echo "$uni_compat" | grep -q '^qcom,blair'; then
    abort "  -> Nord CE4 Lite (sm6375) is not supported by this kernel. Abort."
  fi
  # The firmware's own modules give its sublevel even under a custom kernel.
  uni_sub=$(uni_fw_sub 6.1)
  [ -n "$uni_sub" ] || abort "  -> ERROR: cannot read this phone's 6.1 firmware version. Abort."
  # MediaTek firmware below 6.1.157 (e.g. Nord CE6 Lite on .134) orders the task_struct
  # scheduler slots differently.
  if [ "$uni_zip_vendor" = MTK ]; then
    ui_print "  -> 6.1 firmware: 6.1.$uni_sub (needs 6.1.157 or newer)"
    [ "$uni_sub" -ge 157 ] || abort "  -> This MediaTek firmware runs 6.1.$uni_sub; this kernel needs 6.1.157 or newer firmware (e.g. not Nord CE6 Lite). Abort."
    # Nord CE5 A17 IN runs 6.1.172; this kernel carries the .172 module exports it needs.
    if [ "$uni_sub" = 172 ]; then uni_allow_dev_kver=6.1.172; fi
    # Realme 16 Pro on 6.1.172: a first-stage module needs three workqueue exports. A name found once is only
    # in the debug info, found twice it is exported.
    if grep -qx 'oplus_wq_dynamic_priority\.ko' "$AKHOME/uni_vb.txt" &&
       [ "$(strings "$AKHOME/Image" | grep -cxE '(alloc|apply|free)_workqueue_attrs')" -lt 6 ]; then
      abort "  -> This phone does not start with this kernel on its current firmware (e.g. Realme 16 Pro on 6.1.172). Nothing was changed. Abort."
    fi
  fi
  # Qualcomm firmware below 6.1.118 (A14 and early A15) loads a first-stage binder module that
  # needs vendor hooks this kernel lacks, and some of it uses other page flags.
  if [ "$uni_zip_vendor" = QC ]; then
    ui_print "  -> 6.1 firmware: 6.1.$uni_sub (needs 6.1.118 or newer)"
    [ "$uni_sub" -ge 118 ] || abort "  -> This firmware runs 6.1.$uni_sub; this kernel needs 6.1.118 or newer firmware. Update the phone first. Abort."
  fi
fi

# Universal 5.15 guard. The 5.15 kernel is the Snapdragon build; MediaTek (Nord N6, OPPO A6 Pro) and Unisoc phones need their own.
if strings "$AKHOME/Image" 2>/dev/null | grep -qE 'Linux version 5\.15\.[0-9]+-android13'; then
  if ! tr '\0' '\n' < /proc/device-tree/compatible 2>/dev/null | grep -q '^qcom,'; then
    abort "  -> This is the Snapdragon 5.15 kernel and the phone does not report a Snapdragon chip. Abort."
  fi
  # Nord CE4 and OPPO K12 (crow) A14 firmware (5.15.123) places PG_protect at another page flag.
  if tr '\0' '\n' < /proc/device-tree/compatible 2>/dev/null | grep -q '^qcom,crow'; then
    uni_sub=$(uni_fw_sub 5.15)
    [ -n "$uni_sub" ] || abort "  -> ERROR: cannot read this phone's 5.15 firmware version. Abort."
    ui_print "  -> 5.15 firmware: 5.15.$uni_sub (needs 5.15.149 or newer)"
    [ "$uni_sub" -ge 149 ] || abort "  -> This firmware runs 5.15.$uni_sub; this kernel needs 5.15.149 or newer firmware. Update the phone first. Abort."
  fi
fi

uni_compat=$(tr '\0' '\n' < /proc/device-tree/compatible 2>/dev/null)
uni_oplus=
if grep -qE 'oplus_[^/]*\.ko$' "$AKHOME/uni_vb.txt" || ls /vendor_dlkm/lib/modules/oplus_*.ko /vendor/lib/modules/oplus_*.ko 2>/dev/null | grep -q .; then uni_oplus=1; fi
uni_raw=$(strings "$BLOCK" 2>/dev/null | grep -m1 -oE 'Linux version [0-9]+\.[0-9]+\.[0-9]+-android[0-9]+')

# Phones with a compressed kernel in boot: only our brands. Pixel, Samsung, Xiaomi and others stay refused.
[ -n "$uni_raw" ] || [ -n "$uni_oplus" ] || abort "  -> ERROR: cannot confirm that this is a OnePlus, OPPO or Realme phone. Abort."

# Universal 5.10 guard.
if strings "$AKHOME/Image" 2>/dev/null | grep -qE 'Linux version 5\.10\.[0-9]+-android12'; then
  # The stock MediaTek 5.10 kernels write /data with 48-byte f2fs inode extras; ours reads 36 at most.
  case "$uni_compat" in
    *mediatek,*) abort "  -> This kernel cannot read the data on MediaTek phones, Android would not start. Nothing was changed. Abort." ;;
    *qcom,*) ;;
    *) [ -n "$uni_raw" ] || abort "  -> ERROR: cannot read this phone's chip (/proc/device-tree/compatible). Abort." ;;
  esac
  # Android 12 firmware (10 Pro): the charger driver opens files without the namespace this kernel asks for.
  uni_sub=$(uni_fw_sub 5.10)
  [ "${uni_sub:-101}" -ge 101 ] || for uni_ko in /vendor_dlkm/lib/modules/oplus_chg.ko /vendor/lib/modules/oplus_chg.ko; do
    [ -f "$uni_ko" ] || continue
    if strings "$uni_ko" | grep -qx 'filp_open' && ! strings "$uni_ko" | grep -q '^import_ns=VFS_internal'; then
      abort "  -> The charger driver of this old firmware does not work with this kernel. Update the phone first. Nothing was changed. Abort."
    fi
    break
  done
fi

# New firmware can keep the kernel version and still need hooks an older zip lacks. A first-stage module that does
# not load stops the boot; one from the recovery list only stops recovery and fastbootd.
uni_check_hooks() {
  local miss l d f k n=0 all= normal=
  strings "$AKHOME/Image" | grep -xE '__tracepoint_android_[a-z0-9_]+' > "$AKHOME/uni_hooks"
  [ -s "$AKHOME/uni_hooks" ] || return 0
  sed -n 's/^__tpstrtab_android_/__tracepoint_android_/p' "$AKHOME/uni_vb.txt" >> "$AKHOME/uni_hooks"
  miss=$(grep -xE '__tracepoint_android_[a-z0-9_]+' "$AKHOME/uni_vb.txt" | sort -u | grep -vxFf "$AKHOME/uni_hooks")
  [ -n "$miss" ] || return 0
  echo "$miss" > "$AKHOME/uni_miss"
  cd "$AKHOME/uni_vb"
  for f in $(find . -name '*.cpio'); do
    n=$((n+1)); mkdir m$n; (cd m$n && cpio -idu '*.ko' '*modules.*' < "../$f") >/dev/null 2>&1; rm -f "$f"
  done
  for l in $(find . -name 'modules.load*'); do
    d=${l%/*}
    for k in $(sed 's|.*/||' "$l" | sort -u); do
      [ -f "$d/$k" ] && strings "$d/$k" | grep -qxFf "$AKHOME/uni_miss" || continue
      grep -qxE "blocklist +$(echo "${k%.ko}" | sed 's/[-_]/[-_]/g')" "$d/modules.blocklist" 2>/dev/null && continue
      all=1; [ "${l##*/}" = modules.load ] && normal=1
      echo "$l: $k needs a hook this kernel lacks" >&2
    done
  done
  cd "$AKHOME"
  [ -z "$normal" ] || abort "  -> This zip is older than the phone's firmware and the phone would not start. Use the newest zip. Nothing was changed. Abort."
  [ -z "$all" ] || ui_print "  -> WARNING: this zip is older than the phone's firmware. Recovery and fastbootd will not start. Use the newest zip."
}

if do_check_boot_version; then
  uni_check_hooks
  case "$uni_compat" in
    *mediatek,*)
      uni_chip=$(echo "$uni_compat" | grep -m1 -oiE 'mediatek,mt[0-9]+' | cut -d, -f2)
      ui_print "  -> WARNING: nobody has tested this kernel on this chip yet (${uni_chip:-MediaTek}). The phone may not start."
      ui_print "  -> If it does not: fastboot flash boot with your stock boot.img. Do not wipe data."
    ;;
    *) [ -n "$uni_oplus" ] || ui_print "  -> WARNING: this does not look like a OnePlus, OPPO or Realme phone. This kernel is not made for it and may not start." ;;
  esac
fi
rm -rf "$AKHOME/uni_vb" "$AKHOME/uni_vb.txt" "$AKHOME/uni_hooks" "$AKHOME/uni_miss"
