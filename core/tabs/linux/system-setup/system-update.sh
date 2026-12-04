#!/bin/sh -e

. ../common-script.sh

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
