# guix-system-boot-once - ONE-TIME boot into a guix system generation
# (AGENTS.md [#A.1], grub-reboot equivalent).
#
# Sets the u-boot guix_once env var to <system>/boot and reboots.  The
# custom u-boot (syna_boot do_syna_boot) prepends gnu.load=<guix_once>
# to bootargs for THIS boot only, then clears guix_once (one-shot, no
# success check).  The guix initrd find-long-option takes the first
# gnu.load, so the candidate generation boots once; the next boot uses
# the default.  To KEEP the candidate, run a separate
# guix system reconfigure WITHOUT --no-bootloader.

if [ $# -lt 1 ]; then
    echo "usage: guix-system-boot-once <system-store-path>" >&2
    echo "e.g.   guix-system-boot-once /gnu/store/xxxxxxxx-system" >&2
    exit 2
fi

SYSTEM="$1"
BOOT="${SYSTEM%/}/boot"
echo "setting u-boot guix_once=$BOOT (one-time boot)..."

if command -v fw_setenv >/dev/null 2>&1; then
    FW=fw_setenv
elif [ -x /run/current-system/profile/bin/fw_setenv ]; then
    FW=/run/current-system/profile/bin/fw_setenv
else
    echo "error: fw_setenv not found (install sl26xx-fw-env-tools)" >&2
    exit 1
fi

"$FW" guix_once "$BOOT" || {
    echo "error: fw_setenv guix_once failed" >&2; exit 1; }

echo "guix_once set; rebooting into the candidate generation once..."
sync
reboot