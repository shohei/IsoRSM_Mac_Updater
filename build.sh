#!/bin/sh
# build.sh — IsoRSM build script for macOS with gfortran (Homebrew)
#
# Usage:
#   ./build.sh [options]
#
# Options (all have defaults; override as needed):
#   ISORSM_DIR=<path>     Root of this IsoRSM tree        (default: directory of this script)
#   ISOGSM_MAC_DIR=<path> IsoGSM_Mac pre-built libs tree  (default: ../IsoGSM_Mac)
#   NICKNAME=<name>       Machine nickname in sysvars.defs (default: keimac)
#   INSTITUTION=<name>    Institution code                 (default: iis)
#   MPICH_DIR=<path>      OpenMPI installation directory   (default: autodetect via brew)
#   NETCDF_DIR=<path>     NetCDF installation directory    (default: autodetect via brew)
#   NPES=<n>              Number of MPI processes          (default: 8)
#
# Example:
#   NICKNAME=myhost NPES=4 ./build.sh
#   ISOGSM_MAC_DIR=/opt/IsoGSM_Mac ./build.sh

set -e

# ─── User-configurable variables ──────────────────────────────────────────────

ISORSM_DIR=${ISORSM_DIR:-$(cd "$(dirname "$0")" && pwd)}
ISOGSM_MAC_DIR=${ISOGSM_MAC_DIR:-$(cd "$ISORSM_DIR/.." && pwd)/IsoGSM_Mac}
NICKNAME=${NICKNAME:-keimac}
INSTITUTION=${INSTITUTION:-iis}
NPES=${NPES:-8}

# Auto-detect OpenMPI via Homebrew if not set
if [ -z "$MPICH_DIR" ]; then
    MPICH_DIR=$(brew --prefix open-mpi 2>/dev/null) || true
    if [ -z "$MPICH_DIR" ]; then
        echo "ERROR: Cannot find OpenMPI. Install with: brew install open-mpi" >&2
        echo "       Or set: MPICH_DIR=/path/to/openmpi ./build.sh" >&2
        exit 1
    fi
fi

# Auto-detect NetCDF via Homebrew if not set
if [ -z "$NETCDF_DIR" ]; then
    NETCDF_DIR=$(brew --prefix netcdf 2>/dev/null) || true
    if [ -z "$NETCDF_DIR" ]; then
        echo "ERROR: Cannot find NetCDF. Install with: brew install netcdf" >&2
        echo "       Or set: NETCDF_DIR=/path/to/netcdf ./build.sh" >&2
        exit 1
    fi
fi

# ─── Derived paths ────────────────────────────────────────────────────────────

PATCHES_DIR="$ISORSM_DIR/patches"
RSM_DIR="$ISORSM_DIR/rsm"
SYSVARS="$ISORSM_DIR/def/sysvars.defs"

# ─── Pre-flight checks ────────────────────────────────────────────────────────

echo "=== IsoRSM build configuration ==="
echo "  ISORSM_DIR    : $ISORSM_DIR"
echo "  ISOGSM_MAC_DIR: $ISOGSM_MAC_DIR"
echo "  NICKNAME      : $NICKNAME"
echo "  INSTITUTION   : $INSTITUTION"
echo "  MPICH_DIR     : $MPICH_DIR"
echo "  NETCDF_DIR    : $NETCDF_DIR"
echo "  NPES          : $NPES"
echo ""

if [ ! -d "$ISOGSM_MAC_DIR/libs" ]; then
    echo "ERROR: $ISOGSM_MAC_DIR/libs not found." >&2
    echo "       Set ISOGSM_MAC_DIR to the IsoGSM_Mac directory containing pre-built libs." >&2
    exit 1
fi

if [ ! -d "$RSM_DIR/src" ]; then
    echo "ERROR: $RSM_DIR/src not found." >&2
    echo "       Check out RSM sources first:" >&2
    echo "  cd $RSM_DIR" >&2
    echo "  CVSROOT=':pserver:anoncvs@elnino.coaps.fsu.edu:2401/usr/local/cvsuser/cpscvs'" >&2
    echo "  cvs co SRCS_RSM" >&2
    exit 1
fi

# ─── Step 1: Create libs symlink ──────────────────────────────────────────────

echo "--- Step 1: libs symlink"
LIBS_LINK="$ISORSM_DIR/libs"
if [ -L "$LIBS_LINK" ]; then
    echo "  $LIBS_LINK already exists, skipping"
elif [ -e "$LIBS_LINK" ]; then
    echo "ERROR: $LIBS_LINK exists but is not a symlink. Remove it and re-run." >&2
    exit 1
else
    ln -s "$ISOGSM_MAC_DIR/libs" "$LIBS_LINK"
    echo "  Created: $LIBS_LINK -> $ISOGSM_MAC_DIR/libs"
fi

# ─── Step 2: Apply patches ────────────────────────────────────────────────────

echo "--- Step 2: Apply patches"
cd "$ISORSM_DIR"

apply_patch() {
    patchfile="$1"
    desc="$2"
    # Test if already applied
    if patch --dry-run -p1 -R --silent < "$patchfile" 2>/dev/null; then
        echo "  [already applied] $desc"
    elif patch --dry-run -p1 --silent < "$patchfile" 2>/dev/null; then
        patch -p1 < "$patchfile"
        echo "  [applied] $desc"
    else
        echo "  [FAILED] $desc — patch does not apply cleanly" >&2
        exit 1
    fi
}

apply_patch "$PATCHES_DIR/01_getcompiler.patch"    "instscr/getcompiler: add gfort compiler"
apply_patch "$PATCHES_DIR/02_sysvars_gfort.patch"  "def/sysvars.defs: add gfortran entries"
apply_patch "$PATCHES_DIR/03_rmtn_makefile_in.patch" "rsm/src/rmtn/Makefile.in: fix .f → .for (macOS HFS+ workaround)"

# ─── Step 3: Add machine-specific entries to sysvars.defs ────────────────────

echo "--- Step 3: Machine-specific entries in sysvars.defs"

# Helper: add line after the last match of an anchor pattern (idempotent)
add_after() {
    anchor="$1"   # fixed string to search for (last occurrence)
    newline="$2"  # line to insert after it
    file="$3"
    # Skip if already present
    if grep -qF "$newline" "$file"; then
        echo "  [exists] $newline"
        return
    fi
    # Insert after last matching anchor line using awk
    awk -v anchor="$anchor" -v newline="$newline" '
        { lines[NR] = $0 }
        END {
            last = 0
            for (i = 1; i <= NR; i++) {
                if (index(lines[i], anchor) > 0) last = i
            }
            for (i = 1; i <= NR; i++) {
                print lines[i]
                if (i == last) print newline
            }
        }
    ' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
    echo "  [added] $newline"
}

# MPICH_DIR for this nickname
add_after "NICKNAME:isotope3:MPICH_DIR=" \
    "NICKNAME:${NICKNAME}:MPICH_DIR=${MPICH_DIR}/" \
    "$SYSVARS"

# NETCDF_INCDIR for this nickname+institution
add_after "NICKNAME-NETCDFVSN:shui-3:NETCDF_INCDIR=" \
    "NICKNAME-INSTITUTION-MACHINE-NETCDFVSN:${NICKNAME}-${INSTITUTION}-linux-4:NETCDF_INCDIR=${NETCDF_DIR}/include" \
    "$SYSVARS"

# NETCDF_LIBDIR for this nickname+institution
add_after "NICKNAME-NETCDFVSN:shui-3:NETCDF_LIBDIR=" \
    "NICKNAME-INSTITUTION-MACHINE-NETCDFVSN:${NICKNAME}-${INSTITUTION}-linux-4:NETCDF_LIBDIR=${NETCDF_DIR}/lib" \
    "$SYSVARS"

# ─── Step 4: Write configure-model ────────────────────────────────────────────

echo "--- Step 4: configure-model"
cat > "$RSM_DIR/configure-model" << EOF
#!/bin/sh 
set -a
#
#  default model library directory, model, model define and institution
#
MODEL=rsm
LIBS_DIR=${ISOGSM_MAC_DIR}/libs
MODEL_DEFINE=${ISORSM_DIR}/def/def_rsm/rsm128x85_g62k28_usa_60km_merc
NPES=${NPES}
MARCH=mpi
INSTITUTION=${INSTITUTION}
MACHINE=linux
NICKNAME=${NICKNAME}
COMPILER=gfort
MPIVSN=1
BIT64=no
LINUXVSN=0
LINUXDIST=0
NETCDFVSN=4
DEBUG=no
#
COUPLE_WITH=
#
currdir=\`pwd\`
cd \$LIBS_DIR
cpdir=\`pwd\`
cd \$currdir
#
echo \$MARCH >tmp.\$\$
#
if [ "\$currdir" != "\$cpdir" ] ; then
	cp \$LIBS_DIR/machine.h . || exit 8
fi
#
. \$LIBS_DIR/get_libvars
#
read MARCH <tmp.\$\$
rm tmp.\$\$
#
install_dir=../
. ../instscr/usage
#
../def/get_sysvars
. ./sysvars
#
if [ \$MARCH = mpi -o \$MARCH = hybrid ] ; then
	if [ -z "\$MPICH_DIR" ] ; then
			echo "\$MPICH_DIR=\$MPICH_DIR not defined"
			echo "Edit \$OPTIONS_FILE and add values to MPICH_DIR"
			exit 8
	else
		if [ ! -s "\$MPICH_DIR" ] ; then
			echo "\$MPICH_DIR=\$MPICH_DIR defined but does not exist"
			echo "Edit \$OPTIONS_FILE and change to correct directory"
			exit 8
		fi
	fi
fi
#
defdir=\`echo \$MODEL_DEFINE | sed 's%/[^/]*$%%g'\`
if [ ! -s \$defdir ] ; then
	echo "Directory \$defdir missing"
	exit 8
fi
#
MODEL_DIR=\`pwd\`
#
mkdir -p \$MODEL_DIR/bin 2>/dev/null
#
../def/makedefine
#
umodel=\`echo \$MODEL | tr "[a-z]" "[A-Z]"\`
SRC_DIRS=\\\$\${umodel}_PROGS
SRC_DIRS=\`eval echo \$SRC_DIRS\`
MARCH_SRC_DIRS=\\\$\${umodel}_MPI_PROGS
MARCH_SRC_DIRS=\`eval echo \$MARCH_SRC_DIRS\`
#
. ../def/get_mdlvars
. ./mdlvars
#
cat mdlvars.sed >sed.dat
sed '/@MARCH@/d' sysvars.sed >>sed.dat
#
echo "creating Makefiles"
sed -f sed.dat ../makefiles/Makefile.\$MODEL.in >Makefile
#
cp \$MODEL_DEFINE/*domainspec* . 2>/dev/null
#
../makefiles/sedit_files
EOF
chmod +x "$RSM_DIR/configure-model"
echo "  Written: $RSM_DIR/configure-model"

# ─── Step 5: Run configure-model ─────────────────────────────────────────────

echo "--- Step 5: configure-model"
cd "$RSM_DIR"
./configure-model

# ─── Step 6: Build ────────────────────────────────────────────────────────────

echo "--- Step 6: make"
make

echo ""
echo "=== Build complete ==="
echo "Executables in: $RSM_DIR/bin/"
ls "$RSM_DIR/bin/"*.x 2>/dev/null || true
