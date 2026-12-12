// vm-disk-manager, the long tour: what the one-minute clip (02) leaves out - file browser,
// detailed info, NBD mount with a chroot, GParted Live downloaded and booted, UEFI boot.
// Stage: docs/video/prepare.sh 08-vm-disk-manager-tour  (Debian image, no GParted ISO cached)
import { sleep, openTerm, dialog, keys, send } from "./lib.mjs";

export const title = { en: "vm-disk-manager · the full tour", it: "vm-disk-manager · il giro completo" };

export const cues = [
  { id: "open", en: "vm-disk-manager does much more than resize and boot an image: here is the rest",
    it: "vm-disk-manager fa molto più che ridimensionare e avviare un'immagine: ecco il resto" },
  { id: "browse", en: "The file browser knows where disk images usually live, and jumps there",
    it: "Il browser dei file sa dove stanno di solito le immagini disco, e ci salta" },
  { id: "info", en: "Detailed information: format, real and virtual size, snapshots, backing file",
    it: "Le informazioni dettagliate: formato, dimensione reale e virtuale, snapshot, file di base" },
  { id: "nbd", en: "The advanced mount connects the image as a block device, and asks which partition you want",
    it: "Il mount avanzato collega l'immagine come un dispositivo a blocchi, e chiede quale partizione vuoi" },
  { id: "chroot", en: "Open a shell in it, or go straight into a chroot: you are root inside the image",
    it: "Aprici una shell, oppure entra direttamente in chroot: sei root dentro l'immagine" },
  { id: "clean", en: "On exit everything is released. And a cleaner frees what a crash may have left connected",
    it: "All'uscita tutto viene rilasciato. E un pulitore libera quello che un crash può aver lasciato collegato" },
  { id: "ops", en: "Among the disk operations: compress an image, or open it in GParted",
    it: "Fra le operazioni sul disco: comprimere un'immagine, oppure aprirla con GParted, l'editor delle partizioni" },
  { id: "download", en: "It downloads GParted Live by itself, the current release, and verifies its checksum",
    it: "Scarica da solo GParted Live, la versione corrente, e ne verifica la somma di controllo" },
  { id: "gpboot", en: "Then it boots it in QEMU, with your image attached as its disk",
    it: "Poi lo avvia in QEMU: il disco che vede è la tua immagine" },
  { id: "gparted", en: "Move and resize partitions with the mouse, on every filesystem GParted knows",
    it: "Sposta e ridimensiona le partizioni col mouse, su ogni filesystem che GParted conosce" },
  { id: "modes", en: "To test an image there are five boot modes: legacy BIOS, UEFI, headless with SSH, custom, and debug",
    it: "Per provare un'immagine ci sono cinque modi di avvio: BIOS tradizionale, UEFI, senza schermo con SSH, personalizzato e debug" },
  { id: "uefi", en: "Choose memory, network and audio, and this time in UEFI the virtual machine starts",
    it: "Scegli memoria, rete e audio, e questa volta in UEFI la macchina virtuale parte" },
  { id: "end", en: "vm-disk-manager is part of BashCollection, on GitHub",
    it: "vm-disk-manager fa parte di BashCollection, su GitHub" },
];

const QEMU = "pgrep -f '^qemu-system-x86_64' | head -1";
const down = (n) => Array(n).fill("Down");

export async function setup(d) { await openTerm(d); }

// The QEMU window, once it exists: to the front, and where the camera reads it best.
async function qemuWindow(d, { zoom = 0, x = 250, y = 40 } = {}) {
  for (let i = 0; i < 80; i++) {
    if (d.vm("DISPLAY=:0 xdotool search --name '^QEMU' | tail -1 || true").trim()) break;
    await sleep(300);
  }
  await sleep(800);
  d.vm("DISPLAY=:0 sh -c 'w=$(xdotool search --name \"^QEMU\" | tail -1); xdotool windowactivate --sync $w; " +
       "for i in $(seq " + zoom + "); do xdotool key ctrl+alt+plus; sleep 0.4; done; sleep 0.4; xdotool windowmove $w " + x + " " + y + "'");
}

// Until the guest stops working hard (a prompt, a dialog, an idle desktop): QEMU's CPU use drops.
async function guestIdle(d, timeout = 150000) {
  const until = Date.now() + timeout;
  let calm = 0;
  while (Date.now() < until) {
    const cpu = parseFloat(d.vm(`top -bn2 -d1 -p $(${QEMU}) | tail -1 | awk '{print $9}' | tr , .`) || "100");
    calm = cpu < 20 ? calm + 1 : 0;
    if (calm >= 3) return;
    await sleep(300);
  }
  throw new Error("the guest never went idle");
}

async function closeQemu(d) {
  d.vm(`sudo kill $(${QEMU}) || true`);
  for (let i = 0; i < 40; i++) {
    await sleep(300);
    if (!d.vm(`${QEMU} || true`).trim()) break;
  }
  d.vm("DISPLAY=:0 xdotool windowactivate --sync $(DISPLAY=:0 xdotool search --class xfce4-terminal | tail -1)");
  await sleep(800);
}

export async function run(d) {
  await d.cue("open");
  await d.run("sudo vm-disk-manager", { wait: false });
  await dialog(d, "ALWAYS BACK UP");
  await sleep(5000);
  await keys(d, "Return");
  await dialog(d, "Select an item");

  await d.cue("browse");
  await sleep(1500);
  await keys(d, ...down(4));                       // Quick locations
  await sleep(600);
  await keys(d, "Return");
  await dialog(d, "Go to:");
  await sleep(4500);
  await keys(d, "Escape");
  await dialog(d, "Select an item");
  await keys(d, ...down(6));                       // debian.qcow2
  await sleep(600);
  await keys(d, "Return");
  await dialog(d, "Disk Image Manager");

  await d.cue("info");
  await keys(d, ...down(4), "Return");             // Analysis and Info
  await dialog(d, "Select an analysis option");
  await keys(d, "Down");
  await sleep(600);
  await keys(d, "Return");                         // Detailed File Information
  await dialog(d, "Detailed File Information");
  await sleep(6500);
  await keys(d, "Return");
  await dialog(d, "Select an analysis option");
  await keys(d, ...down(3), "Return");
  await dialog(d, "Disk Image Manager");

  await d.cue("nbd");
  await keys(d, "Down", "Return");                 // Mount/Unmount Options
  await dialog(d, "Select a mounting option");
  await keys(d, "Down");                           // Advanced Mount (NBD)
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "Select the partition to mount");
  await sleep(5500);
  await keys(d, "Return");                         // the ext4 root partition
  await dialog(d, "Mount Action");

  await d.cue("chroot");
  await sleep(2500);
  await keys(d, "Down");                           // Chroot into filesystem
  await sleep(1200);
  await keys(d, "Return");
  await dialog(d, "isolated chroot");
  await sleep(2500);
  await keys(d, "Return");
  await sleep(3500);
  await send(d, " head -1 /etc/os-release", 2500);
  await send(d, " ls /", 3000);

  await d.cue("clean");
  await send(d, " exit", 500);
  await dialog(d, "cleaned up successfully");
  await sleep(2500);
  await keys(d, "Return");
  await dialog(d, "Select a mounting option");
  await keys(d, ...down(3));                       // NBD Cleaner
  await sleep(4000);
  await keys(d, "Down", "Return");                 // Back to Main Menu
  await dialog(d, "Disk Image Manager");

  await d.cue("ops");
  await keys(d, ...down(2), "Return");             // Disk Operations
  await dialog(d, "Select a disk operation");
  await sleep(1500);
  await keys(d, ...down(2));                       // Compress Image
  await sleep(2500);
  await keys(d, "Up");                             // Launch GParted Live
  await sleep(2000);

  await d.cue("download");
  await keys(d, "Return");
  await dialog(d, "Downloading GParted Live");
  await sleep(5000);
  d.ff(8);
  for (let i = 0; i < 1000; i++) {                 // download, checksum, then QEMU starts
    await sleep(300);
    if (d.vm(`${QEMU} || true`).trim()) break;
  }
  d.ffEnd();

  await d.cue("gpboot");
  await qemuWindow(d, { x: 160, y: 20 });
  await sleep(2500);
  await d.key("Return");                           // GParted Live's boot menu: default entry
  d.ff(6);
  for (let i = 0; i < 3; i++) {                    // keymap, language, video mode: the defaults
    await sleep(4000);
    await guestIdle(d);
    await d.key("Return");
  }
  await sleep(6000);
  await guestIdle(d);
  d.ffEnd();
  d.vm("DISPLAY=:0 sh -c 'xdotool windowmove $(xdotool search --name \"^QEMU\" | tail -1) 160 20'");

  await d.cue("gparted");
  await sleep(8500);
  await closeQemu(d);
  await dialog(d, "QEMU started with GParted");
  await keys(d, "Return");
  await dialog(d, "Select a disk operation");
  await keys(d, ...down(3), "Return");
  await dialog(d, "Disk Image Manager");

  await d.cue("modes");
  await keys(d, ...down(3), "Return");             // Test with QEMU
  await dialog(d, "Select boot mode");
  await sleep(8500);
  await keys(d, "Down");                           // UEFI/EFI Boot
  await sleep(1500);

  await d.cue("uefi");
  await keys(d, "Return");
  await dialog(d, "Select RAM amount");
  await sleep(1800);
  await keys(d, "Return");
  await dialog(d, "Select networking");
  await sleep(1800);
  await keys(d, "Return");
  await dialog(d, "Select audio option");
  await sleep(1200);
  await keys(d, "Down", "Return");                 // no audio
  await qemuWindow(d, { x: 200, y: 30 });
  await sleep(2500);
  d.ff(6);
  await sleep(6000);
  await guestIdle(d);                              // firmware, GRUB, Debian up to its login prompt
  d.ffEnd();
  await qemuWindow(d, { zoom: 1, x: 200, y: 30 });
  await sleep(2500);

  await d.cue("end");
  await sleep(5500);
}
