// manzolo-chroot in under a minute: a root shell inside a VM disk image, cleaned up on exit.
// Stage: docs/video/prepare.sh 03-manzolo-chroot  (a Debian cloud image in /home/demo/lab/demo)
export const title = { en: "manzolo-chroot · a root shell inside a disk image",
                       it: "manzolo-chroot · una shell di root dentro un'immagine disco" };

export const cues = [
  { id: "why", en: "A virtual machine that no longer boots, and you need to get inside its disk",
    it: "Una macchina virtuale che non parte più, e devi entrare nel suo disco" },
  { id: "run", en: "manzolo-chroot connects the image, finds the root and EFI partitions, and mounts everything a chroot needs",
    it: "manzolo-chroot collega l'immagine, trova le partizioni di root e EFI, e monta tutto quello che serve a un chroot" },
  { id: "inside", en: "One key, and you are root inside the image: this is its Debian, not your system",
    it: "Un tasto, e sei root dentro l'immagine: questa è la sua Debian, non il tuo sistema" },
  { id: "fix", en: "Read its files, fix a configuration, reinstall the boot loader",
    it: "Leggi i suoi file, correggi una configurazione, reinstalla il boot loader" },
  { id: "exit", en: "On exit it unmounts everything and disconnects the image, leaving nothing behind",
    it: "All'uscita smonta tutto e scollega l'immagine, senza lasciare niente in giro" },
  { id: "end", en: "manzolo-chroot is part of BashCollection, on GitHub",
    it: "manzolo-chroot fa parte di BashCollection, su GitHub" },
];

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// inside the chroot the recorder's prompt stamp does not exist: type, Enter, and give it time
async function inside(d, cmd, ms = 1800) { await d.type(" " + cmd, 60); await sleep(300); await d.key("Return"); await sleep(ms); }

export async function setup(d) {
  await d.openTerminal(17);
  await d.run("sudo -iu demo bash --rcfile /home/demo/demo.bashrc -i", { record: false });
  await d.run("export LC_ALL=C.UTF-8; clear", { record: false });
}

export async function run(d) {
  await d.cue("why");
  await d.run("qemu-img info debian.qcow2 | head -3");
  await sleep(1500);

  await d.cue("run");
  await d.run("sudo manzolo-chroot -v debian.qcow2", { wait: false });
  for (let i = 0; i < 100; i++) {                       // until the chroot is fully mounted
    if (d.vm("mount | grep -c /mnt/chroot/proc || true").trim() !== "0") break;
    await sleep(300);
  }
  await sleep(4500);

  await d.cue("inside");
  await d.key("Return");
  await sleep(1500);
  await inside(d, "head -2 /etc/os-release", 2500);

  await d.cue("fix");
  await inside(d, "ls /");
  await inside(d, "cat /etc/fstab; ls /boot", 2500);

  await d.cue("exit");
  await d.run("exit", { timeout: 60000 });
  await sleep(1500);

  await d.cue("end");
  await d.run("clear", { record: false });
  await d.run("findmnt /mnt/chroot || echo 'nothing left mounted'");
  await sleep(3000);
}
