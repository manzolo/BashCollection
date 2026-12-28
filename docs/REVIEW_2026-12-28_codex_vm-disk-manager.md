# vm-disk-manager: revisione critica di Codex, 2026-12-28

> Chiesta in sola lettura (`codex exec -s read-only`) sulla 4.3.0 non ancora committata, con la scelta
> dell'immagine e il menu principale riscritti. Il testo è quello di Codex, com'è arrivato.
>
> **Stato al 2026-12-28.** I 21 rilievi sono chiusi, e il testo sotto non viene aggiornato: percorsi e
> numeri di riga sono quelli di allora. Nella 4.3.0: 2, 3, 4, 6, 7, 8, 9, 10, 13, 14, 15, 16, 17, 18, 20, 21.
> Nella 4.5.0: 1, 5, 11, 12, 19. Ognuno ha la sua prova in `tests/vm-disk-manager/` (`safety-test.sh`,
> `browse-test.sh`, `test.sh`) o in `tests/lab/guest/vm-disk-manager.sh`. Sul 13 Codex esagerava: il
> controllo fallito dopo il ridimensionamento dava «completed with warnings», non «riuscito»; ora è un errore.
> Dei miglioramenti «at the margin» sono fatte le due funzioni doppie tolte e le prove estese; restano
> aperti il codice morto `handle_lvm`/`resize_lvm`, lo smontaggio da «Active mounts» e la finestra della
> dimensione che non mostra quella attuale.

Read-only review completed. `bash -n` passed; ShellCheck reported warnings. I did not run the tool or tests, or modify files. Links below identify the reviewed code.

1. **Critical — “Unlocking” an image can destroy an active mount.** [utils/file_operations.sh:13](../vm/vm-disk-manager/utils/file_operations.sh:13), [disk/resize.sh:150](../vm/vm-disk-manager/disk/resize.sh:150). Mount an image, leave it mounted, choose Resize, and accept “terminate these processes”: the tool kills its backing `qemu-nbd`, without first unmounting the filesystem, potentially losing pending writes. Remove kill-to-unlock; release owned resources through `release_nbd_session`, and refuse operations while another owner uses the image.

2. **Critical — Mounted images can grant host root privileges.** [mount/nbd.sh:326](../vm/vm-disk-manager/mount/nbd.sh:326). The fallback mounts use ordinary mount defaults, allowing an image containing root-owned setuid executables or device nodes to expose those privileges through `/mnt/nbd_mount_*`. Apply `nosuid,nodev` consistently to every host-facing mount attempt, including the filesystem probes used during resizing.

3. **Critical — Headless QEMU exposes a privileged, unauthenticated monitor.** [qemu/qemu_utils.sh:315](../vm/vm-disk-manager/qemu/qemu_utils.sh:315). Any local user can connect to port 4444 and control QEMU running as root, including issuing monitor commands that write host files. Replace the TCP monitor with a Unix socket inside a root-only directory, or disable it.

4. **Critical — Foreign-device cleanup can disconnect underneath mounted LUKS/LVM filesystems.** [utils/cleanup.sh:197](../vm/vm-disk-manager/utils/cleanup.sh:197). After accepting “Clean NBD” for another session, cleanup only finds mounts directly sourced from `nbdNpN`; mapper-backed mounts are missed, yet it proceeds to kill processes and disconnect the underlying NBD. Traverse and release the entire holder stack safely, or refuse to disconnect devices with remaining holders; the confirmation does not make this teardown correct.

5. **Important — Predictable temporary paths remain root write targets.** [vm-disk-manager.sh:99](../vm/vm-disk-manager.sh:99), [mount/nbd.sh:315](../vm/vm-disk-manager/mount/nbd.sh:315), [qemu/qemu_utils.sh:83](../vm/vm-disk-manager/qemu/qemu_utils.sh:83). Logs, mount results and temporary NVRAM use predictable names with ordinary writes; precreated symlinks can redirect writes where kernel protections do not block them, and the NVRAM fallback accepts an existing attacker-owned directory. Create one private `mktemp -d` directory and keep all per-run files inside it.

6. **Important — The rewritten state directory is not necessarily root-controlled.** [vm-disk-manager.sh:102](../vm/vm-disk-manager.sh:102), [menu/file_browse.sh:70](../vm/vm-disk-manager/menu/file_browse.sh:70). If invoked with a preserved, non-root `$HOME`, root reads and truncates `recent` and `last-dir` in a user-controlled directory; planted symlinks can redirect those writes to privileged files. Use a root-owned state location and reject unsafe ownership or symlinks before opening state files.

7. **Important — Guestmount forgets failed unmounts and announces success.** [mount/guestmount.sh:60](../vm/vm-disk-manager/mount/guestmount.sh:60). If a shell holds the mount busy, both unmount commands can fail, but the path is removed from tracking and “Unmounting completed” still appears. Preserve tracking until unmount succeeds, and track/wait for the guestmount worker to finish flushing before allowing another image operation.

8. **Important — The main menu replaces the complete EXIT cleanup.** [menu/menu.sh:108](../vm/vm-disk-manager/menu/menu.sh:108). A gauge failure after NBD connection can leave only `NBD_PENDING` recorded; exiting through the menu invokes `cleanup_all_state`, which lacks `cleanup`’s pending-connection recovery and temporary-NVRAM removal. Keep one authoritative EXIT handler; the cleanup test currently calls `cleanup` directly and misses this replacement.

9. **Important — INT and TERM clean up but do not terminate execution.** [vm-disk-manager.sh:129](../vm/vm-disk-manager.sh:129). A signal runs `cleanup` and then allows shell execution to resume, potentially continuing an operation after its devices have been detached. Make signal handlers exit with the appropriate status and let the single EXIT handler perform cleanup.

10. **Important — “Other image” changes identity even when cleanup failed.** [menu/menu.sh:9](../vm/vm-disk-manager/menu/menu.sh:9), [menu/menu.sh:51](../vm/vm-disk-manager/menu/menu.sh:51). When image A remains busy, choosing image B still replaces `current_file`; the menu now identifies B while tracked mounts and NBD state still belong to A. Propagate cleanup failure and retain A until its session is released successfully.

11. **Important — Leaving the menu abruptly stops a running guest.** [menu/menu.sh:43](../vm/vm-disk-manager/menu/menu.sh:43). Exit, Escape, or selecting another image sends QEMU SIGTERM without guest shutdown, then immediately forgets its PID; unsaved guest data can be lost, and process termination is not verified. Offer guest shutdown or leaving QEMU running, and retain process tracking until termination is confirmed.

12. **Important — Partially activated LVM groups are not tracked.** [disk/luks.sh:116](../vm/vm-disk-manager/disk/luks.sh:116). If `vgchange -ay` activates some LVs but fails on another, the function returns before recording the group, so cleanup never attempts to deactivate the successful activations. Record pre-operation state and reconcile actual activations on both success and failure.

13. **Important — A failed post-resize filesystem check becomes success.** [disk/resize.sh:112](../vm/vm-disk-manager/disk/resize.sh:112), [disk/resize.sh:133](../vm/vm-disk-manager/disk/resize.sh:133). If the final `e2fsck -n` reports uncorrected errors, the worker exits 2, but its caller returns 0 and eventually displays “Resizing completed.” Propagate failure and explicitly say that resizing occurred but filesystem verification failed; the tests cover the preliminary check, not this case.

14. **Important — Missing dependencies silently disable safeguards.** [utils/dependencies.sh:9](../vm/vm-disk-manager/utils/dependencies.sh:9), [utils/file_operations.sh:8](../vm/vm-disk-manager/utils/file_operations.sh:8). Neither `lsof` nor `jq` is declared in the package dependencies or checked here: absent `lsof` is interpreted as “not in use,” while absent `jq` breaks information and partition inspection. Declare/check both, and distinguish inspection failure from a genuinely unused file.

15. **Important — “No Network” still enables QEMU’s default networking.** [qemu/qemu_utils.sh:163](../vm/vm-disk-manager/qemu/qemu_utils.sh:163). Selecting `none` produces no networking arguments, which enables QEMU’s default NIC and user networking rather than disabling networking. Emit `-nic none` explicitly.

16. **Important — Missing UEFI firmware bypasses its intended error branch.** [qemu/qemu_utils.sh:229](../vm/vm-disk-manager/qemu/qemu_utils.sh:229). `local ovmf_info=$(find_ovmf_firmware)` masks lookup failure, so a machine without OVMF continues toward an empty `-bios` argument instead of showing the installation instructions. Declare the variable separately and test the assignment’s status directly.

17. **Important — Cancel can still launch a VM.** [qemu/qemu_utils.sh:374](../vm/vm-disk-manager/qemu/qemu_utils.sh:374), [qemu/qemu_utils.sh:398](../vm/vm-disk-manager/qemu/qemu_utils.sh:398). The effective `get_user_preferences` masks every dialog status with `local`; cancelling Audio still returns a nonempty preferences string and proceeds to launch, while earlier cancellations continue into subsequent questions. Separate declarations from assignments and immediately propagate cancellation.

18. **Important — Different images share NVRAM when their basenames match.** [qemu/qemu_utils.sh:89](../vm/vm-disk-manager/qemu/qemu_utils.sh:89). `/production/disk.qcow2` and `/testing/disk.qcow2` use the same persistent firmware state, and resetting either deletes the shared file; the new picker explicitly supports selecting identically named images from different directories. Key NVRAM by canonical image identity, and use that same key for creation and reset.

19. **Important — Interrupted LUKS unlock can leave the plaintext password behind.** [disk/luks.sh:50](../vm/vm-disk-manager/disk/luks.sh:50). The password file is removed only after `cryptsetup` returns through the normal branches; interrupting the command-substitution worker can leave the secret in `/tmp`, outside any cleanup tracking. Avoid a disk-backed password file, or register it in private temporary storage with a worker-local cleanup trap.

20. **Minor — “Show hidden” omits valid hidden names.** [menu/file_browse.sh:110](../vm/vm-disk-manager/menu/file_browse.sh:110). Files or directories such as `..archive` remain invisible because `.[!.]*` excludes every name beginning with two dots. Include `..?*` as well, while continuing to exclude `.` and `..`.

21. **Minor — Recovery instructions reference deleted menus and an unsafe shortcut.** [utils/cleanup.sh:101](../vm/vm-disk-manager/utils/cleanup.sh:101), [mount/nbd.sh:33](../vm/vm-disk-manager/mount/nbd.sh:33). After an unsuccessful unmount, users are directed to the nonexistent “Mount/Unmount > NBD Cleaner” and offered direct `qemu-nbd --disconnect` despite the device still being busy. Name the new “Clean NBD” action and instruct users to close holders and retry safe cleanup.

**Would improve at the margin**

- Remove the overwritten `get_size` in [utils/file_info.sh:90](../vm/vm-disk-manager/utils/file_info.sh:90) and `get_user_preferences` in [qemu/qemu.sh:2](../vm/vm-disk-manager/qemu/qemu.sh:2). Also remove the uncalled `handle_lvm`/`resize_lvm` path and obsolete browser helpers; they obscure which implementation actually runs.
- Give [Active mounts](../vm/vm-disk-manager/mount/utils.sh:4) a real, session-scoped unmount action. The mount-completion message promises management, but this screen only displays information.
- Make the [size dialog](../vm/vm-disk-manager/utils/file_operations.sh:106) show the current virtual size and describe this implementation as growth; validate the target before asking about backup.
- Extend the existing tests around actual EXIT-handler selection, failed guestunmount, final filesystem verification, and cancellation—not merely successful helper calls.

I would block release on the destructive teardown and host-root exposure findings.  
The picker rewrite improves navigation, but image switching still breaks the session’s resource-ownership model.  
The existing tests protect several repaired paths; they do not establish safe lifecycle handling for this tool.