// manzolo-disk-clone in a minute: a disk cloned onto another with the same UUIDs, and the
// system disk refused as a target.
// Stage: docs/video/prepare.sh 06-manzolo-disk-clone  (two 1 GiB RAM disks: /dev/sda full, /dev/sdb empty)
import { sleep, openTerm, dialog, keys } from "./lib.mjs";

export const title = { en: "manzolo-disk-clone · clone a disk, keep its identity",
                       it: "manzolo-disk-clone · clona un disco e ne conserva l'identità" };

export const cues = [
  { id: "open", en: "Two disks: the first holds a system, the second is empty",
    it: "Due dischi: il primo contiene un sistema, il secondo è vuoto" },
  { id: "modes", en: "manzolo-disk-clone copies between physical disks and virtual images, in every direction",
    it: "manzolo-disk-clone copia fra dischi fisici e immagini virtuali, in tutte le direzioni" },
  { id: "guard", en: "Pick by mistake the disk your system runs on, and it refuses: no confirmation can override that",
    it: "Se per errore scegli il disco su cui gira il tuo sistema, si rifiuta: nessuna conferma può scavalcarlo" },
  { id: "pick", en: "With the right disks it lists what it will clone, and asks you to type a word before wiping the target",
    it: "Con i dischi giusti elenca cosa clonerà, e ti fa scrivere una parola prima di cancellare la destinazione" },
  { id: "clone", en: "It copies the partition table as it is, then the partitions one by one",
    it: "Copia la tabella delle partizioni così com'è, poi le partizioni una per una" },
  { id: "done", en: "At the end it checks every identifier against the original",
    it: "Alla fine confronta ogni identificativo con l'originale" },
  { id: "end", en: "Same partitions, same UUIDs: the copy boots like the original. manzolo-disk-clone is part of BashCollection, on GitHub",
    it: "Stesse partizioni, stesse UUID: la copia si avvia come l'originale. manzolo-disk-clone fa parte di BashCollection, su GitHub" },
];

const LSBLK = "lsblk -o NAME,SIZE,FSTYPE,UUID /dev/sda /dev/sdb";

export async function setup(d) { await openTerm(d, { font: 15 }); }   // the device list is 120 columns wide

// Menu entry 5 (disk to disk, UUIDs kept), then the first disk of the list as the source.
async function chooseSource(d) {
  await keys(d, "5");
  await sleep(1200);
  await keys(d, "Return");
  await dialog(d, "Select SOURCE device");
  await sleep(2200);
  await keys(d, "Return");                         // /dev/sda
  await dialog(d, "Select DESTINATION device");
  await sleep(1800);
}

export async function run(d) {
  await d.cue("open");
  await d.run(LSBLK);
  await sleep(3500);

  await d.cue("modes");
  await d.run("sudo manzolo-disk-clone", { wait: false });
  await dialog(d, "Select cloning type");
  await sleep(6500);

  await d.cue("guard");
  await chooseSource(d);
  await keys(d, "Down");                           // /dev/vda, the VM's own disk
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "carries the running system");
  await sleep(6500);
  await keys(d, "Return");
  await dialog(d, "Operation not completed");      // the refusal is reported, then the menu is back
  await sleep(2500);
  await keys(d, "Return");
  await dialog(d, "Select cloning type");
  await sleep(1000);

  await d.cue("pick");
  await chooseSource(d);
  await keys(d, "Return");                         // /dev/sdb
  await dialog(d, "DESTRUCTIVE OPERATION");
  await sleep(5000);
  await keys(d, "Return");
  await dialog(d, "Final Safety Check");
  await sleep(1200);
  await d.type("CLONE", 140);
  await sleep(1500);

  await d.cue("clone");
  await keys(d, "Return");
  await dialog(d, "Cloning Complete", 180000);

  await d.cue("done");
  await sleep(6000);
  await keys(d, "Return");
  await dialog(d, "Select cloning type");
  await sleep(800);
  await keys(d, "0");
  await keys(d, "Return");
  await sleep(2500);

  await d.cue("end");
  await d.run("clear", { record: false });
  await d.run(LSBLK);
  await sleep(9000);
}
