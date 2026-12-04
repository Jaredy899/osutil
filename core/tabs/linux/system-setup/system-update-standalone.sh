#!/bin/sh -e
#
# Standalone system update script — safe to run via:
#   curl -fsSL https://raw.githubusercontent.com/Jaredy899/osutil/main/core/tabs/linux/system-setup/system-update-standalone.sh | sh
#
# Inlines the minimal common-script.sh bits needed so there are no file dependencies.
# The update logic itself is shared with system-update.sh (see the marked block below).
#

# --- Inlined from common-script.sh (minimal set for this script) ---
RC='\033[0m'
RED='\033[31m'
YELLOW='\033[33m'
GREEN='\033[32m'
CYAN='\033[36m'
MAGENTA='\033[35m'

command_exists() {
    for cmd in "$@"; do
        export PATH="$HOME/.local/share/flatpak/exports/bin:/var/lib/flatpak/exports/bin:$PATH"
        command -v "$cmd" >/dev/null 2>&1 || return 1
    done
    return 0
}

checkEscalationTool() {
    if [ -z "$ESCALATION_TOOL_CHECKED" ]; then
        if [ "$(id -u)" = "0" ]; then
            ESCALATION_TOOL="eval"
            ESCALATION_TOOL_CHECKED=true
            printf "%b\n" "${CYAN}Running as ${MAGENTA}root${RC}${CYAN}, no escalation needed${RC}"
            return 0
        fi
        ESCALATION_TOOLS='sudo-rs sudo doas'
        for tool in ${ESCALATION_TOOLS}; do
            if command_exists "${tool}"; then
                ESCALATION_TOOL=${tool}
                printf "%b\n" "${CYAN}Using ${MAGENTA}${tool}${RC}${CYAN} for privilege escalation${RC}"
                ESCALATION_TOOL_CHECKED=true
                return 0
            fi
        done
        printf "%b\n" "${RED}Can't find a supported escalation tool${RC}"
        exit 1
    fi
}

checkCommandRequirements() {
    REQUIREMENTS=$1
    MISSING_REQS=""
    for req in ${REQUIREMENTS}; do
        if ! command_exists "${req}"; then
            MISSING_REQS="$MISSING_REQS $req"
        fi
    done
    if [ -n "$MISSING_REQS" ]; then
        printf "%b\n" "${YELLOW}Missing requirements:${MISSING_REQS}${RC}"
        return 1
    fi
    return 0
}

checkPackageManager() {
    if [ -f /run/ostree-booted ] && command_exists "rpm-ostree"; then
        PACKAGER="rpm-ostree"
        printf "%b\n" "${CYAN}Using ${MAGENTA}rpm-ostree${RC}${CYAN} (OSTree/Atomic system)${RC}"
    else
        PACKAGEMANAGER=$1
        for pgm in ${PACKAGEMANAGER}; do
            if command_exists "${pgm}"; then
                PACKAGER=${pgm}
                printf "%b\n" "${CYAN}Using ${MAGENTA}${pgm}${RC}${CYAN} as package manager${RC}"
                break
            fi
        done
        if [ "$PACKAGER" = "apk" ] && grep -qE '^#.*community' /etc/apk/repositories 2>/dev/null; then
            "$ESCALATION_TOOL" sed -i '/community/s/^#//' /etc/apk/repositories
            "$ESCALATION_TOOL" "$PACKAGER" update
        fi
        if [ "$PACKAGER" = "pkg" ]; then
            "$ESCALATION_TOOL" "$PACKAGER" update
        fi
    fi
    if [ -z "$PACKAGER" ]; then
        printf "%b\n" "${RED}Can't find a supported package manager${RC}"
        exit 1
    fi
}

checkSuperUser() {
    SUPERUSERGROUP='wheel sudo root'
    for sug in ${SUPERUSERGROUP}; do
        if id -Gn | grep -q "${sug}"; then
            SUGROUP=${sug}
            printf "%b\n" "${CYAN}Super user group ${MAGENTA}${SUGROUP}${RC}"
            break
        fi
    done
    if ! id -Gn | grep -q "${SUGROUP}"; then
        printf "%b\n" "${RED}You need to be a member of the sudo group to run me!${RC}"
        exit 1
    fi
}

checkDistro() {
    DTYPE="unknown"
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        DTYPE=$ID
    fi
}

checkAURHelper() {
    # Use an existing AUR helper if there is one; never install one here.
    # Without a helper, updateSystem falls back to plain pacman.
    if [ "$PACKAGER" = "pacman" ] && [ -z "$SKIP_AUR_CHECK" ]; then
        for helper in yay paru; do
            if command_exists "${helper}"; then
                AUR_HELPER=${helper}
                printf "%b\n" "${CYAN}Using ${helper} as AUR helper${RC}"
                return 0
            fi
        done
        printf "%b\n" "${YELLOW}No AUR helper found; updating with pacman only${RC}"
    fi
}

checkEnv() {
    checkEscalationTool
    checkCommandRequirements "id $ESCALATION_TOOL"
    checkPackageManager 'moss nala apt-get dnf pacman zypper apk xbps-install eopkg pkg'
    checkSuperUser
    checkDistro
    checkAURHelper
}
# --- End inlined common-script.sh ---

# --- BEGIN shared update logic ---
# Keep this block identical in system-update.sh and system-update-standalone.sh
# (CI diffs the two).

updateSystem() {
    printf "%b\n" "${YELLOW}Updating system packages.${RC}"
    case "$PACKAGER" in
        pacman)
            # Refresh the databases and keyring first so new signing keys are trusted
            "$ESCALATION_TOOL" "$PACKAGER" -Sy --needed --noconfirm archlinux-keyring
            if [ -n "$AUR_HELPER" ] && command_exists "$AUR_HELPER"; then
                "$AUR_HELPER" -Su --noconfirm
            else
                "$ESCALATION_TOOL" "$PACKAGER" -Su --noconfirm
            fi
            ;;
        apt-get|nala)
            "$ESCALATION_TOOL" "$PACKAGER" update
            "$ESCALATION_TOOL" "$PACKAGER" upgrade -y
            ;;
        dnf)
            "$ESCALATION_TOOL" "$PACKAGER" upgrade -y --refresh
            ;;
        eopkg)
            "$ESCALATION_TOOL" "$PACKAGER" upgrade -y
            ;;
        rpm-ostree)
            "$ESCALATION_TOOL" "$PACKAGER" upgrade
            ;;
        zypper)
            "$ESCALATION_TOOL" "$PACKAGER" --non-interactive refresh
            case "$DTYPE" in
                # Leap is a point release: dist-upgrade is only for moving between versions
                opensuse-leap|sles|sled)
                    "$ESCALATION_TOOL" "$PACKAGER" --non-interactive update
                    ;;
                # Tumbleweed, Slowroll, MicroOS and anything else rolling
                *)
                    "$ESCALATION_TOOL" "$PACKAGER" --non-interactive dup
                    ;;
            esac
            ;;
        apk)
            "$ESCALATION_TOOL" "$PACKAGER" update
            "$ESCALATION_TOOL" "$PACKAGER" upgrade
            ;;
        xbps-install)
            # xbps must be updated on its own before the rest of the system
            "$ESCALATION_TOOL" "$PACKAGER" -Syu xbps
            "$ESCALATION_TOOL" "$PACKAGER" -Syu
            ;;
        moss)
            "$ESCALATION_TOOL" "$PACKAGER" -y repo update
            "$ESCALATION_TOOL" "$PACKAGER" -y sync
            ;;
        pkg)
            "$ESCALATION_TOOL" "$PACKAGER" upgrade -y
            ;;
        *)
            printf "%b\n" "${RED}Unsupported package manager: ${PACKAGER}${RC}"
            exit 1
            ;;
    esac
}

updateFlatpaks() {
    if command_exists flatpak; then
        printf "%b\n" "${YELLOW}Updating flatpak packages.${RC}"
        "$ESCALATION_TOOL" flatpak update -y --noninteractive
        if [ -d "$HOME/.local/share/flatpak" ]; then
            flatpak update --user -y --noninteractive
        fi
    fi
}

updateSnaps() {
    if command_exists snap; then
        printf "%b\n" "${YELLOW}Updating snap packages.${RC}"
        "$ESCALATION_TOOL" snap refresh
    fi
}

enableParallelDownloads() {
    if [ -f /etc/pacman.conf ] && grep -q '^#ParallelDownloads' /etc/pacman.conf; then
        "$ESCALATION_TOOL" sed -i 's/^#ParallelDownloads/ParallelDownloads/' /etc/pacman.conf || printf "%b\n" "${YELLOW}Failed to enable ParallelDownloads for Pacman. Continuing...${RC}"
    elif [ -f /etc/dnf/dnf.conf ] && ! grep -q '^max_parallel_downloads' /etc/dnf/dnf.conf; then
        echo 'max_parallel_downloads=10' | "$ESCALATION_TOOL" tee -a /etc/dnf/dnf.conf >/dev/null || printf "%b\n" "${YELLOW}Failed to enable max_parallel_downloads for DNF. Continuing...${RC}"
    fi
}

runUpdate() {
    enableParallelDownloads
    updateSystem
    updateFlatpaks
    updateSnaps
    printf "%b\n" "${GREEN}System update complete.${RC}"
}
# --- END shared update logic ---

checkEnv
runUpdate
