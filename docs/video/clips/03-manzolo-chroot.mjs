// manzolo-chroot in a minute: a root shell inside a disk, physical or virtual, cleaned up on exit.
// Stage: docs/video/prepare.sh 03-manzolo-chroot  (a Debian cloud image in /home/demo/lab/demo)
import { sleep, openTerm, dialog, keys, send } from "./lib.mjs";

export const title = { en: "manzolo-chroot · a root shell inside a disk",
                       it: "manzolo-chroot · una shell di root dentro un disco" };

export const cues = [
  { id: "why", en: "A system that no longer boots, and you need to get inside its disk",
    it: "Un sistema che non parte più, e devi entrare nel suo disco" },
  { id: "type", en: "manzolo-chroot asks first where that system lives: on a physical disk or partition, or inside a virtual disk image",
    it: "manzolo-chroot chiede per prima cosa dove sta quel sistema: su un disco o una partizione fisica, oppure dentro un'immagine disco virtuale" },
  { id: "pick", en: "Here it is an image: pick the file from the browser, and confirm the mount point",
    it: "Qui è un'immagine: scegli il file dal browser, e conferma il punto di mount" },
  { id: "mount", en: "It connects the image, finds the root and EFI partitions, and mounts everything needed to get in",
    it: "Collega l'immagine, trova le partizioni di root e EFI, e monta tutto quello che serve per entrarci" },
  { id: "inside", en: "One key, and you are root inside: this is its Debian, not your system",
    it: "Un tasto, e sei root lì dentro: questa è la sua Debian, non il tuo sistema" },
  { id: "fix", en: "Read its files, fix a configuration, reinstall the boot loader",
    it: "Leggi i suoi file, correggi una configurazione, reinstalla il boot loader" },
  { id: "exit", en: "On exit it unmounts everything and disconnects the image, leaving nothing behind",
    it: "All'uscita smonta tutto e scollega l'immagine, senza lasciare niente in giro" },
  { id: "end", en: "manzolo-chroot is part of BashCollection, on GitHub",
    it: "manzolo-chroot fa parte di BashCollection, su GitHub" },
];

export async function setup(d) { await openTerm(d); }

export async function run(d) {
  await d.cue("why");
  await d.run("sudo manzolo-chroot", { wait: false });
  await dialog(d, "Chroot Type Selection");
  await sleep(1500);

  await d.cue("type");
  await sleep(3500);
  await keys(d, "Down");                           // from "physical" to "image"
  await sleep(4500);
  await keys(d, "Return");

  await d.cue("pick");
  await dialog(d, "Select image file");
  await sleep(2500);
  await keys(d, "Down");                           // past "..", onto debian.qcow2
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "Graphical Support");
  await sleep(1500);
  await keys(d, "Return");                         // default: no
  await dialog(d, "Root Mount Point");
  await sleep(1800);
  await keys(d, "Return");

  await d.cue("mount");
  for (let i = 0; i < 100; i++) {                  // until the chroot is fully mounted
    if (d.vm("mount | grep -c /mnt/chroot/proc || true").trim() !== "0") break;
    await sleep(300);
  }
  await sleep(6000);

  await d.cue("inside");
  await d.key("Return");
  await sleep(1500);
  await send(d, " head -2 /etc/os-release", 3500);

  await d.cue("fix");
  await send(d, " ls /", 1800);
  await send(d, " cat /etc/fstab; ls /boot", 3000);

  await d.cue("exit");
  await d.run("exit", { timeout: 60000 });
  await sleep(2500);

  await d.cue("end");
  await d.run("clear", { record: false });
  await d.run("findmnt /mnt/chroot || echo 'nothing left mounted'");
  await sleep(4000);
}
