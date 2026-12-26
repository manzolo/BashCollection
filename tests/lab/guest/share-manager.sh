#!/bin/bash
# share-manager with servers that are really there, in the same machine: Samba, NFS and SSH.
#
# disks:
#
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
TOOL=${TOOL:-$SRC/network/share-manager.sh}; [ -f "$TOOL" ] || TOOL=$SRC/network/share-manager/share-manager.sh
CONF=/home/lab/.config/manzolo/share-manager/shares.conf
UI_USER=lab
sm() { as_lab bash "$TOOL" "$@" < /dev/null; }
section "the servers"
mkdir -p /srv/smb /srv/nfs; fill /srv/smb; fill /srv/nfs; chown -R lab /srv/smb /srv/nfs
PASS='p,a ss=w%\"o$rd'
printf '[global]\n map to guest = Bad User\n[docs]\n path=/srv/smb\n read only=no\n valid users=lab\n[my files]\n path=/srv/smb\n read only=no\n guest ok=yes\n' > /etc/samba/smb.conf
printf '%s\n%s\n' "$PASS" "$PASS" | smbpasswd -s -a lab >/dev/null; systemctl start smbd
echo '/srv/nfs 127.0.0.1(rw,no_subtree_check,insecure)' > /etc/exports; systemctl start nfs-server; exportfs -ra
runuser -l lab -c 'mkdir -p -m 700 ~/.ssh; ssh-keygen -q -t ed25519 -N "" -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys; ssh-keyscan 127.0.0.1 localhost 2>/dev/null > ~/.ssh/known_hosts'
printf 'user=lab\npassword=%s\n' "$PASS" > /root/c; mkdir -p /mnt/x; mount -t cifs //127.0.0.1/docs /mnt/x -o credentials=/root/c; result "(Samba answers, with that password)" $?; umount /mnt/x; mount -t nfs 127.0.0.1:/srv/nfs /mnt/x; result "(NFS answers)" $?; umount /mnt/x

section "the menu: adding"
menu() { ui share "bash $TOOL"; see "Share Manager" 20; }
out() { see "Share Manager" && pick "Exit"; is "$1: it ends well" "$(ended)" 0; }
# form FIELD...: writes the fields one below the other
form() { local f; for f; do tmux -L lab send-keys -t "$UI" C-u; [ -n "$f" ] && text "$f"; keys Down; done; keys Enter; }
menu; pick "Manage bookmarks" && see "Manage Bookmarks" && pick "Add new" && see "Share type" && pick "Windows/Samba" && see "Add share [cifs]"; form docs "Le carte" 127.0.0.1 docs lab "uid=lab" /mnt/shares/docs
see "Password for 'docs'" && line "$PASS"; see "added successfully" && keys Enter
see "Manage Bookmarks" && pick "Add new" && see "Share type" && pick "Network File" && see "Add share [nfs]"; form exp "" 127.0.0.1 /srv/nfs "" ""; see "added successfully" && keys Enter
see "Manage Bookmarks" && pick "Add new" && see "Share type" && pick "SSH Filesystem" && see "Add share [sshfs]"; form remote "" 127.0.0.1 /srv/smb lab "" /home/lab/remote; see "added successfully" && keys Enter
see "Manage Bookmarks" && pick "Add new" && see "Share type" && pick "Windows/Samba" && see "Add share [cifs]"; form guest "" 127.0.0.1 "my files" "" "" ""; see "Password for" && keys Enter; see "added successfully" && keys Enter
see "Manage Bookmarks" && pick "Add new" && see "Share type" && pick "Network File" && see "Add share"; form docs "" h /x "" ""; see "already exists"; result "a name that is taken is refused" $?; keys Enter
see "Manage Bookmarks" && pick "Add new" && see "Share type" && pick "Network File" && see "Add share"; form "with spaces" "" h /x "" ""; sleep 1; screen > "$SCREENS/spaces.txt"; keys Enter
see "Manage Bookmarks" && pick "Back"; out add
sm list > /tmp/l; if grep -q "added successfully" "$SCREENS/spaces.txt"; then grep -q "with spaces" /tmp/l; result "what is said to be added is in the list" $?; else ok "a name it cannot keep is refused"; fi
is "the configuration is only of its owner" "$(stat -c '%U %a' $CONF)" "lab 600"
for s in docs exp remote guest; do grep -q "^$s " /tmp/l; result "list: $s" $?; done; grep -q "Le carte" /tmp/l; result "list: the description" $?

section "from the command line"
for s in docs:/mnt/shares/docs exp:/mnt/shares/exp remote:/home/lab/remote; do
    n=${s%%:*} m=${s#*:}; sm mount "$n" > /tmp/o 2>&1; is "mount $n: status" $? 0
    see_as() { sudo -u lab cat "$m/readme" 2>/dev/null | sha256sum; }; is "mount $n: the files" "$(see_as)" "$(sha256sum < /srv/smb/readme)"
    sudo -u lab touch "$m/written" 2>/dev/null; result "mount $n: the user can write" $?; sudo -u lab rm -f "$m/written"
    sm status "$n" > /tmp/o 2>&1; grep -q "is mounted at $m" /tmp/o; result "status $n" $? "$(head -n 2 /tmp/o | tr '\n' ' ')"; sm mount "$n" > /tmp/o 2>&1; grep -q already /tmp/o; result "mount $n twice: it says so" $?
    ps -eo args | grep -v grep | grep -qF "$PASS"; [ $? = 1 ]; result "mount $n: the password is not among the processes" $?
    sm umount "$n" > /tmp/o 2>&1; is "umount $n: status" $? 0; ! mountpoint -q "$m"; result "umount $n: it is gone" $?
done
script -qec "runuser -l lab --session-command 'bash $TOOL mount guest'" /dev/null <<< "" > /tmp/o 2>&1; mountpoint -q /mnt/shares/guest; result "a guest share, whose name has a space" $? "$(tr -d '\r' < /tmp/o | tail -2 | tr '\n' ' ')"; umount /mnt/shares/guest 2>/dev/null
grep -rl -F "$PASS" /tmp /run/user /home/lab 2>/dev/null | grep -vE 'shares.conf|/tmp/o$'; [ -z "$(grep -rl -F "$PASS" /tmp /home/lab 2>/dev/null | grep -v shares.conf)" ]; result "the password is only in the configuration" $?
sm mount nothing > /dev/null 2>&1; is "mount of a name that is not there" $? 1; sm mount doc > /dev/null 2>&1; is "mount of half a name" $? 1
systemctl stop smbd; sm mount docs >/dev/null 2>&1; [ $? != 0 ]; result "a server that does not answer: it fails" $?; systemctl start smbd

section "a folder that is taken"
script -qec "runuser -l lab --session-command 'bash $TOOL mount guest'" /dev/null <<< "" > /dev/null 2>&1; sm status guest > /tmp/o; grep -q "is mounted at" /tmp/o; result "a share with a space in its name is recognized" $?; sm umount guest > /dev/null 2>&1; ! mountpoint -q /mnt/shares/guest; result "and unmounted" $?
mount -t tmpfs theirs /mnt/shares/docs; echo x > /mnt/shares/docs/precious
sm mount docs > /tmp/o 2>&1; [ $? != 0 ] && grep -q "taken by something else" /tmp/o; result "mounting there is refused" $? "$(tail -n 1 /tmp/o)"; sm status docs > /tmp/o; grep -q "is not mounted" /tmp/o; result "the share is not said to be mounted" $?
sm umount docs > /tmp/o 2>&1; [ $? != 0 ] && [ -f /mnt/shares/docs/precious ]; result "unmounting does not touch what is of others" $?; umount /mnt/shares/docs

section "the menu: mount, edit, rename, delete"
menu; pick "Mount share" && see "Select share to mount" && pick "docs [cifs]"; see "Mount successful" 20; result "mount" $?; sleep 2; screen | grep -q Nautilus && no
see "Share Manager" && pick "Share status" && see "[✓] docs"; result "status" $?; keys Enter
see "Share Manager" && pick "Manage book" && see "Manage Bookmarks" && pick "Delete share" && see "Select share to delete" && pick "docs [cifs]"; see "currently mounted"; result "a mounted share is not deleted" $?; keys Enter; see "Manage Bookmarks" && pick "Back"
see "Share Manager" && pick "Unmount share" && see "Select share to unmount" && pick "docs [cifs]" && see "Unmount share:" && yes; see "unmounted successfully"; result "unmount" $?
see "Share Manager" && pick "Manage book" && see "Manage Bookmarks" && pick "Edit existing" && see "Select share to edit" && pick "docs [cifs]" && see "Share type" && pick "Windows/Samba" && see "Edit share"; form papers; see "keep current password" && keys Enter; see "updated successfully" && keys Enter
see "Manage Bookmarks" && pick "Delete share" && see "Select share to delete" && pick "exp [nfs]" && see "Delete share 'exp'" && yes; see "deleted successfully" && keys Enter; see "Manage Bookmarks" && pick "Back"; out edit
sm list > /tmp/l; grep -q '^papers ' /tmp/l && ! grep -qE '^(docs|exp) ' /tmp/l; result "renamed and deleted" $? "$(tr '\n' '|' < /tmp/l)"
sm mount papers >/dev/null 2>&1; mountpoint -q /mnt/shares/docs; result "the renamed share still mounts, with its password" $?; sm umount papers >/dev/null 2>&1
grep -q 'Requires: cifs-utils' $CONF; result "the notes of the file are still there" $?; ls $CONF.1 >/dev/null; result "there is a copy of the file as it was" $?
finish
