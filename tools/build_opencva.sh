#!/bin/bash
set -euo pipefail

# mmdebstrap customize-hook (also runnable standalone as root): builds
# OpenCVA (OpenCV 4.9.0 + Renesas meta-rz-opencva patches, DRP-accelerated)
# INSIDE the target rootfs, packs it as kakip-opencva_<ver>_arm64.deb under
# /opt/opencva and installs it. Ubuntu's own libopencv (4.10, /usr/lib) is
# left alone; apps opt in by building against /opt/opencva.
# A copy of the .deb is left in build/ for installing on a running board.

BSPDIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOTDIR=${1:?usage: build_opencva.sh <rootfs-dir>}
VER=${OPENCVA_VER:-4.9.0}
TARBALL="$BSPDIR/dl/opencv-$VER.tar.gz"
B="$ROOTDIR/opt/bsp-build"

apply_series() {
  local d=$1 pdir=$2
  grep -v '^\s*#' "$pdir/series" | grep -v '^\s*$' | while read -r pname; do
    echo "[PATCH $(basename "$pdir")] $pname"
    patch -d "$d" -p1 -N -s --no-backup-if-mismatch < "$pdir/$pname"
  done
}

[ -f "$TARBALL" ] || { echo "run 'make fetch' first ($TARBALL missing)"; exit 1; }
rm -rf "$B/opencva"; mkdir -p "$B/opencva"
tar -xzf "$TARBALL" -C "$B/opencva" --strip-components=1
apply_series "$B/opencva" "$BSPDIR/patch/opencva"
install -m 644 "$BSPDIR/patch/opencva/README.kakip" "$B/README.kakip"

CLEANUP=()
RESOLV_LINK=
cleanup() {
  for m in "${CLEANUP[@]}"; do umount "$m" 2>/dev/null || true; done
  if [ -n "$RESOLV_LINK" ]; then
    rm -f "$ROOTDIR/etc/resolv.conf"; ln -s "$RESOLV_LINK" "$ROOTDIR/etc/resolv.conf"
  fi
}
trap cleanup EXIT
# the image's resolv.conf is a symlink into /run, which is empty here: use the
# host's file for the build and put the symlink back afterwards
if [ ! -s "$ROOTDIR/etc/resolv.conf" ]; then
  if [ -L "$ROOTDIR/etc/resolv.conf" ]; then RESOLV_LINK=$(readlink "$ROOTDIR/etc/resolv.conf"); fi
  rm -f "$ROOTDIR/etc/resolv.conf"; cp /etc/resolv.conf "$ROOTDIR/etc/resolv.conf"
fi
mkdir -p "$ROOTDIR/dev" "$ROOTDIR/proc"
for f in null zero urandom random tty; do
  if [ ! -e "$ROOTDIR/dev/$f" ]; then
    touch "$ROOTDIR/dev/$f"
    mount --bind "/dev/$f" "$ROOTDIR/dev/$f" && CLEANUP+=("$ROOTDIR/dev/$f")
  fi
done
if ! mountpoint -q "$ROOTDIR/proc"; then
  mount -t proc proc "$ROOTDIR/proc" && CLEANUP+=("$ROOTDIR/proc")
fi

chroot "$ROOTDIR" /usr/bin/env VER="$VER" /bin/bash -e <<'EOF'
export DEBIAN_FRONTEND=noninteractive
BUILD_DEPS="cmake ninja-build pkg-config g++ python3-dev python3-numpy
  libjpeg-dev libpng-dev libtiff-dev libwebp-dev libopenjp2-7-dev
  libgtk-3-dev libv4l-dev
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev"
apt-get update
apt-get install -y --no-install-recommends $BUILD_DEPS

# CMake 4 rejects OpenCV 4.9's cmake_minimum_required(2.8) in the pkg-config
# generator, which runs as a separate "cmake -P": set it via the environment
export CMAKE_POLICY_VERSION_MINIMUM=3.5
P=/opt/opencva
S=/opt/bsp-build/opencva
D=/opt/bsp-build/pkg
cd $S
# Module set follows the Renesas recipe (meta-oe opencv, no dnn/gapi) minus
# what needs downloads at configure time. No FFmpeg: OpenCV 4.9 does not
# build against FFmpeg 8 (resolute); videoio uses GStreamer.
# OPENCV_SKIP_VISIBILITY_HIDDEN:
# the DRP code in imgproc is called from features2d/calib3d; with hidden
# visibility FAST_drp and the SGM path fail to link.
cmake -G Ninja -S . -B build \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$P \
  -DCMAKE_INSTALL_RPATH=$P/lib -DCMAKE_INSTALL_LIBDIR=lib \
  -DOPENCV_SKIP_VISIBILITY_HIDDEN=ON \
  -DOPENCV_GENERATE_PKGCONFIG=ON \
  -DBUILD_opencv_python3=ON -DOPENCV_PYTHON3_INSTALL_PATH=lib/python3/dist-packages \
  -DBUILD_opencv_dnn=OFF -DBUILD_opencv_gapi=OFF -DBUILD_opencv_java=OFF \
  -DBUILD_opencv_apps=OFF -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DBUILD_EXAMPLES=OFF \
  -DWITH_IPP=OFF -DWITH_OPENCL=OFF -DWITH_ITT=OFF -DWITH_PROTOBUF=OFF -DWITH_ADE=OFF \
  -DWITH_TBB=OFF -DWITH_EIGEN=OFF -DWITH_QT=OFF -DWITH_GTK=ON \
  -DWITH_GSTREAMER=ON -DWITH_FFMPEG=OFF -DWITH_V4L=ON -DWITH_OPENEXR=OFF
ninja -C build
rm -rf $D; DESTDIR=$D ninja -C build install
install -D -m 644 /opt/bsp-build/README.kakip $D$P/share/doc/kakip-opencva/README
install -m 644 $S/LICENSE $D$P/share/doc/kakip-opencva/LICENSE

# Depends: the Ubuntu packages providing every shared lib our binaries load
# (libs inside /opt/opencva excluded), plus numpy for cv2.
DEPS=$(find $D$P -type f \( -name '*.so*' \) | while read -r f; do
  LD_LIBRARY_PATH=$D$P/lib ldd "$f" 2>/dev/null | awk '/=> \//{print $3}'
done | grep -v "^$D" | sort -u | while read -r lib; do
  dpkg -S "$(readlink -f "$lib")" 2>/dev/null || dpkg -S "$lib" 2>/dev/null
done | grep -v '^diversion by' | sed 's#: /.*##' | tr ',' '\n' | tr -d ' ' | sed 's/:.*//' | sort -u | tr '\n' ',' | sed 's/,$//')

mkdir -p $D/DEBIAN
cat > $D/DEBIAN/control <<CTL
Package: kakip-opencva
Version: $VER-1
Architecture: arm64
Maintainer: Kakip BSP <onlywig@gmail.com>
Section: libs
Priority: optional
Depends: $DEPS, python3-numpy
Description: OpenCV $VER with Renesas OpenCVA (DRP acceleration) in /opt/opencva
 OpenCV $VER plus the Renesas AI SDK meta-rz-opencva patches. Installed under
 /opt/opencva next to Ubuntu's libopencv; only programs built against it use
 the DRP. Needs /dev/drp1 and OpenCV_Bin.bin loaded by U-Boot.
CTL
dpkg-deb --root-owner-group --build $D /opt/bsp-build/kakip-opencva_${VER}-1_arm64.deb
dpkg -i /opt/bsp-build/kakip-opencva_${VER}-1_arm64.deb

echo "== OpenCVA sanity =="
PKG_CONFIG_PATH=$P/lib/pkgconfig pkg-config --modversion opencv4
PYTHONPATH=$P/lib/python3/dist-packages python3 -c 'import cv2; print("cv2", cv2.__version__, cv2.__file__)' \
  || echo "[WARN] cv2 does not import"

# python3-numpy stays: kakip-opencva depends on it
apt-get purge -y $(echo $BUILD_DEPS | tr ' ' '\n' | grep -vx python3-numpy)
apt-get autoremove -y --purge
apt-get clean
rm -rf /var/lib/apt/lists/*
EOF

mkdir -p "$BSPDIR/build"
cp "$B/kakip-opencva_${VER}-1_arm64.deb" "$BSPDIR/build/"
rm -rf "$B"
rm -f "$ROOTDIR/etc/bsp-opencva-failed"
echo "[INFO] OpenCVA installed in rootfs; package: build/kakip-opencva_${VER}-1_arm64.deb"
