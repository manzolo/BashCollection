# RECIPE_NAME: libvirt
# RECIPE_VERSION: 1
# RECIPE_DESCRIPTION: KVM virtual machines: QEMU, libvirt, virt-manager, UEFI firmware
# RECIPE_CATEGORY: virtualization
# RECIPE_DISTROS: ubuntu debian
# RECIPE_REQUIRES: -
# RECIPE_PURGES: /var/lib/libvirt /etc/libvirt
#
# For a PC (x86): the packages of the distribution, the daemon started, the user
# in the libvirt and kvm groups so that virt-manager needs no password.

LIBVIRT_PACKAGES=(qemu-system-x86 qemu-utils ovmf libvirt-daemon-system libvirt-clients virtinst virt-manager)
# QEMU and the firmware stay at the removal: other tools use them (qemu-utils for the disk images)
LIBVIRT_REMOVED=(libvirt-daemon-system libvirt-daemon libvirt-clients virtinst virt-manager)

recipe_check() {
    local version
    version="$(deb_version libvirt-daemon-system)"
    [ -n "$version" ] || return 1
    echo "$version"
}

recipe_install() {
    local user
    run apt-get update
    run apt-get install -y "${LIBVIRT_PACKAGES[@]}"
    run systemctl enable --now libvirtd
    user="$(target_user)"
    if [ -n "$user" ]; then
        run usermod -aG libvirt,kvm "$user"
        echo "$user is in the libvirt and kvm groups from the next login."
    fi
}

recipe_verify() {
    run virsh -c qemu:///system list --all
}

recipe_uninstall() {
    if [ "$PURGE" -eq 1 ]; then
        # the configuration, the definitions of the machines, the disks in /var/lib/libvirt/images
        run apt-get purge -y "${LIBVIRT_REMOVED[@]}"
        run rm -rf /var/lib/libvirt /etc/libvirt
    else
        run apt-get remove -y "${LIBVIRT_REMOVED[@]}"
        echo "The configuration (/etc/libvirt), the machines and their disks (/var/lib/libvirt) stay: --purge deletes them."
    fi
    echo "QEMU (qemu-system-x86, qemu-utils, ovmf) is left installed."
}
