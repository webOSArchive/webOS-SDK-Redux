#!/bin/bash
#
# Master installation script for webOS SDK Redux
# Builds and installs novacomd, novacom, the SDK and the PDK
#

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_step() { echo -e "${CYAN}${BOLD}[STEP]${NC} $1"; }

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Detect OS
OS="$(uname -s)"
case "$OS" in
    Darwin)
        PLATFORM="macos"
        PLATFORM_NAME="macOS"
        ;;
    Linux)
        PLATFORM="linux"
        PLATFORM_NAME="Linux"
        ;;
    *)
        log_error "Unsupported operating system: $OS"
        log_info "This installer supports macOS and Linux only"
        exit 1
        ;;
esac

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    log_error "Please run with sudo: sudo ./install.sh"
    exit 1
fi

# Determine which user to run brew/package managers as (if running via sudo)
if [ -n "$SUDO_USER" ]; then
    PKG_USER="$SUDO_USER"
    if [ "$PLATFORM" = "macos" ]; then
        BREW_CMD="sudo -u $SUDO_USER brew"
    fi
else
    PKG_USER="$USER"
    if [ "$PLATFORM" = "macos" ]; then
        BREW_CMD="brew"
    fi
fi

echo ""
echo "=========================================="
echo "  webOS SDK Redux - Master Installer"
echo "=========================================="
echo ""
log_info "Platform: $PLATFORM_NAME"
log_info "Installation directory: $SCRIPT_DIR"
echo ""

# Check Java requirement
log_step "1/5 - Checking prerequisites..."
echo ""
log_info "Checking Java requirement..."
if ! command -v java >/dev/null 2>&1; then
    echo ""
    log_error "Java not found - SDK tools require Java 8 or greater"
    echo ""
    log_info "Please install Java before continuing:"
    if [ "$PLATFORM" = "macos" ]; then
        echo "  - Download from: https://www.oracle.com/java/technologies/downloads/"
        echo "  - Or install via Homebrew: brew install openjdk"
    else
        echo "  - Ubuntu/Debian: sudo apt-get install default-jdk"
        echo "  - Fedora/RHEL:   sudo dnf install java-latest-openjdk"
        echo "  - Arch:          sudo pacman -S jdk-openjdk"
        echo "  - Void:          sudo xbps-install -S openjdk"
    fi
    echo ""
    exit 1
fi

# Parse Java version
JAVA_VERSION_OUTPUT=$(java -version 2>&1 | head -n 1)
log_info "Found: $JAVA_VERSION_OUTPUT"

# Extract major version number (handles both old "1.8" and new "11", "17" format)
JAVA_VERSION=$(java -version 2>&1 | head -n 1 | sed -E 's/.*version "([0-9]+)\.?([0-9]*).*/\1/')
if [ "$JAVA_VERSION" = "1" ]; then
    # Old versioning scheme (1.6, 1.7, 1.8, etc.)
    JAVA_VERSION=$(java -version 2>&1 | head -n 1 | sed -E 's/.*version "1\.([0-9]+).*/\1/')
fi

# On macOS an "empty" java is present if no java is installed and answers with a string
#   Check if the java version is numeric
if test "$JAVA_VERSION" -eq "$JAVA_VERSION" 2>/dev/null; then
    echo "Checking version number"
else
    log_error "Java version number not found - SDK tools require Java 8 or greater"
    log_info "Please install Java before continuing:"
    if [ "$PLATFORM" = "macos" ]; then
        echo "  - Download from: https://www.oracle.com/java/technologies/downloads/"
        echo "  - Or install via Homebrew: brew install openjdk"
    else
        echo "  - Ubuntu/Debian: sudo apt-get install default-jdk"
        echo "  - Fedora/RHEL:   sudo dnf install java-latest-openjdk"
        echo "  - Arch:          sudo pacman -S jdk-openjdk"
        echo "  - Void:          sudo xbps-install -S openjdk"
    fi
    echo ""
    exit 1
fi

if [ -z "$JAVA_VERSION" ] || [ "$JAVA_VERSION" -lt 8 ]; then
    echo ""
    log_error "Java version 8 or greater is required (found version $JAVA_VERSION)"
    echo ""
    log_info "Please upgrade Java before continuing"
    exit 1
fi

log_success "Java version $JAVA_VERSION detected (meets requirement of Java 8+)"

# Check for existing SDK installations
echo ""
log_info "Checking for existing SDK installations..."
FOUND_OLD_SDK=false
OLD_SDK_COMMANDS=()

if command -v palm-log >/dev/null 2>&1; then
    PALM_LOG_PATH=$(which palm-log)
    OLD_SDK_COMMANDS+=("palm-log at $PALM_LOG_PATH")
    FOUND_OLD_SDK=true
fi

if command -v novacom >/dev/null 2>&1; then
    NOVACOM_PATH=$(which novacom)
    OLD_SDK_COMMANDS+=("novacom at $NOVACOM_PATH")
    FOUND_OLD_SDK=true
fi

if [ "$FOUND_OLD_SDK" = true ]; then
    log_info "Found existing webOS SDK installation(s) - will be updated:"
    for cmd in "${OLD_SDK_COMMANDS[@]}"; do
        echo "  - $cmd"
    done
else
    log_success "No existing SDK installations detected"
fi

# On a Mac, the signed driver package (build-driver-installer-mac.sh) may already be installed.
# If its novacomd is the one this checkout ships (stamped novacomd-<PKG_VERSION>), building from
# source would only replace a signed, notarized build with an unsigned one of the same code:
# offer to keep it, the default. A source build's novacomd carries a local stamp instead.
BUILD_DRIVERS=true
DRIVER_PKG=""
if [ "$PLATFORM" = "macos" ]; then
    PKG_CURRENT=$(sed -n 's/^PKG_VERSION="\(.*\)"/\1/p' "$SCRIPT_DIR/build-driver-installer-mac.sh")
    if [ -n "$PKG_CURRENT" ] && [ -x /usr/local/bin/novacomd ] && [ -x /usr/local/bin/novacom ] &&
        strings /usr/local/bin/novacomd 2>/dev/null | grep -qE "novacomd-${PKG_CURRENT//./\\.}([^0-9.]|$)"; then
        echo ""
        log_success "novacomd and novacom from the signed driver package $PKG_CURRENT are installed: this release's drivers"
        read -p "Keep them, and skip building novacomd and novacom? [Y/n]: " keep_drivers || true
        if [[ ! $keep_drivers =~ ^[Nn]$ ]]; then
            BUILD_DRIVERS=false
            DRIVER_PKG=$PKG_CURRENT
        fi
    fi
fi

if [ "$BUILD_DRIVERS" = true ]; then
    # Check for required tools
    echo ""
    log_info "Checking for required build tools..."
    if [ "$PLATFORM" = "macos" ]; then
        if ! command -v make >/dev/null 2>&1; then
            log_error "make not found - required for building"
            log_info "Install Xcode Command Line Tools: xcode-select --install"
            exit 1
        fi
        log_success "make is available"

        # Check for libusb-compat (non-fatal warning)
        # Use $BREW_CMD to run as the original user when running via sudo
        if ! $BREW_CMD list --versions libusb-compat >/dev/null 2>&1; then
            log_error "libusb-compat not found - required for building"
            log_info "Install libusb-compat via Homebrew (install Homebrew if needed first!)"
            exit 1
        else
            log_success "libusb-compat is installed ($($BREW_CMD list --versions libusb-compat))"
        fi
    else
        if ! command -v make >/dev/null 2>&1; then
            log_error "make not found - required for building"
            exit 1
        fi
        log_success "Build tools available"

        # Check for the libusb headers novacomd builds against. On Linux it uses the
        # libusb-0.1 API (<usb.h>, -lusb), which modern distros ship as
        # "libusb-compat" next to libusb-1.0. libusb-1.0 on its own is not enough:
        # Arch, for one, installs it by default, and the build would fail later with
        # a bare compiler error instead of this message.
        HAVE_USB_HEADERS=false
        if [ -f /usr/include/usb.h ] || [ -f /usr/local/include/usb.h ]; then
            HAVE_USB_HEADERS=true
        elif command -v pkg-config >/dev/null 2>&1 && pkg-config --exists libusb 2>/dev/null; then
            HAVE_USB_HEADERS=true
        fi

        if [ "$HAVE_USB_HEADERS" != true ]; then
            log_error "libusb-0.1 (libusb-compat) development headers not found - required for building novacomd"
            log_info "novacomd needs <usb.h>; libusb-1.0 alone is not enough."
            if command -v xbps-install >/dev/null 2>&1; then
                log_info "Void: sudo xbps-install -S libusb-devel libusb-compat-devel"
            elif command -v apt-get >/dev/null 2>&1; then
                log_info "Ubuntu/Debian: sudo apt-get install libusb-dev"
            elif command -v dnf >/dev/null 2>&1; then
                log_info "Fedora/RHEL: sudo dnf install libusb-compat-0.1-devel"
            elif command -v pacman >/dev/null 2>&1; then
                log_info "Arch: sudo pacman -S --needed base-devel libusb-compat"
            else
                log_info "Install your distro's libusb-compat (libusb-0.1) development package and retry"
            fi
            log_info "Nothing has been installed yet."
            exit 1
        fi
    fi
fi

if [ "$BUILD_DRIVERS" = true ]; then
    # Build novacomd
    echo ""
    log_step "2/5 - Building components..."
    echo ""
    log_info "Building novacomd..."
    log_info "(Some warnings are normal and safe to ignore if the build succeeds)"
    cd "$SCRIPT_DIR/novacomd"
    # Always build from clean.
    #
    # The compiler writes .d dependency files recording ABSOLUTE paths to system
    # headers. If the build directory came from another machine -- or from before a
    # toolchain upgrade on this one -- those paths no longer exist and make dies
    # with "No rule to make target '/.../stdlib.h'" before compiling anything. The
    # build directories are gitignored, so this only bites when the tree is copied
    # rather than cloned, which is exactly what people do across dev machines.
    # A full rebuild takes seconds, so there is no reason to be clever here.
    make spotless >/dev/null 2>&1 || make clean >/dev/null 2>&1 || true
    if ! make host; then
        log_error "Failed to build novacomd"
        exit 1
    fi
    log_success "novacomd built successfully"

    # Build novacom
    echo ""
    log_info "Building novacom..."
    log_info "(Some warnings are normal and safe to ignore if the build succeeds)"
    cd "$SCRIPT_DIR/novacom"
    # See the note above novacomd's "make clean" -- same reasoning.
    make spotless >/dev/null 2>&1 || make clean >/dev/null 2>&1 || true
    if ! make; then
        log_error "Failed to build novacom"
        exit 1
    fi
    log_success "novacom built successfully"

    # Install novacomd
    echo ""
    log_step "3/5 - Installing novacomd..."
    echo ""
    cd "$SCRIPT_DIR/novacomd"
    if [ ! -f "install-$PLATFORM.sh" ]; then
        log_error "Installer not found: novacomd/install-$PLATFORM.sh"
        exit 1
    fi

    if ! ./install-$PLATFORM.sh; then
        log_error "Failed to install novacomd"
        exit 1
    fi
    log_success "novacomd installed"

    # Install novacom
    echo ""
    log_step "Installing novacom..."
    echo ""
    cd "$SCRIPT_DIR/novacom"
    if [ ! -f "install-$PLATFORM.sh" ]; then
        log_error "Installer not found: novacom/install-$PLATFORM.sh"
        exit 1
    fi

    if ! ./install-$PLATFORM.sh; then
        log_error "Failed to install novacom"
        exit 1
    fi
    log_success "novacom installed"
else
    echo ""
    log_step "2/5 - Building components... skipped"
    log_step "3/5 - Installing novacomd and novacom... skipped: keeping the driver package $DRIVER_PKG"
fi

# Install SDK
echo ""
log_step "4/5 - Installing SDK..."
echo ""

# Find the highest numeric version folder (e.g., 0.3, 0.4, etc.)
SDK_VERSION_DIR=""
SDK_VERSION_NUM=""
for dir in "$SCRIPT_DIR"/[0-9]*; do
    if [ -d "$dir" ]; then
        VERSION=$(basename "$dir")
        # Use version comparison (works for major.minor format)
        if [ -z "$SDK_VERSION_NUM" ] || [ "$VERSION" \> "$SDK_VERSION_NUM" ]; then
            SDK_VERSION_NUM="$VERSION"
            SDK_VERSION_DIR="$dir"
        fi
    fi
done

if [ -z "$SDK_VERSION_DIR" ]; then
    log_error "No SDK version directory found (looking for numeric directories like 0.3)"
    exit 1
fi

log_info "Found SDK version: $SDK_VERSION_NUM at $SDK_VERSION_DIR"

cd "$SDK_VERSION_DIR"
if [ ! -f "install-sdk-$PLATFORM.sh" ]; then
    log_error "Installer not found: $SDK_VERSION_NUM/install-sdk-$PLATFORM.sh"
    exit 1
fi

if ! ./install-sdk-$PLATFORM.sh; then
    log_error "Failed to install SDK"
    exit 1
fi
log_success "SDK installed"

# Install PDK
#
# Optional: the PDK is only needed for native (C/C++) plug-in development, so a
# failure here is a warning rather than a fatal error -- the SDK above is
# already installed and usable for JavaScript apps.
echo ""
log_step "5/5 - Installing PDK..."
echo ""

if [ ! -f "$SCRIPT_DIR/pdk/install-pdk.sh" ]; then
    log_warning "PDK installer not found: pdk/install-pdk.sh"
    log_info "Skipping PDK installation"
    PDK_INSTALLED=false
else
    cd "$SCRIPT_DIR/pdk"
    if ./install-pdk.sh; then
        log_success "PDK installed"
        PDK_INSTALLED=true
    else
        log_warning "PDK installation failed - continuing without it"
        log_info "Native plug-in development will be unavailable"
        PDK_INSTALLED=false
    fi
fi

# Installation complete
echo ""
echo "=========================================="
log_success "Installation Complete!"
echo "=========================================="
echo ""
log_info "All components have been installed:"
if [ "$BUILD_DRIVERS" = true ]; then
    echo "  ✓ novacomd - Device communication daemon"
    echo "  ✓ novacom  - Device communication client"
else
    echo "  ✓ novacomd - Device communication daemon (kept: driver package $DRIVER_PKG)"
    echo "  ✓ novacom  - Device communication client (kept: driver package $DRIVER_PKG)"
fi
echo "  ✓ SDK      - webOS development tools"
if [ "$PDK_INSTALLED" = true ]; then
    echo "  ✓ PDK      - Native plug-in headers and device libraries (/opt/PalmPDK)"
else
    echo "  ✗ PDK      - Not installed (native plug-in development unavailable)"
fi
echo ""
log_info "Next steps:"
echo ""
echo "  1. Start novacomd (if not already running):"
if [ "$PLATFORM" = "macos" ]; then
    echo "     sudo novacomd -d"
else
    echo "     sudo systemctl start novacomd  (if using systemd)"
    echo "     or: sudo novacomd -d"
fi
echo ""
echo "  2. Connect your webOS device via USB"
echo ""
echo "  3. Verify connection:"
echo "     novacom -l"
echo ""
echo "  4. Start developing:"
echo "     palm-help"
echo ""

log_success "Done!"
