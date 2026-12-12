// pi-emulate in a minute: a Raspberry Pi OS instance created, booted in QEMU and powered off.
// Stage: docs/video/prepare.sh 07-pi-emulate  (Raspbian Buster Lite and its kernel already downloaded)
import { sleep, openTerm, dialog, keys, send } from "./lib.mjs";

export const title = { en: "pi-emulate · Raspberry Pi OS without the Raspberry Pi",
                       it: "pi-emulate · Raspberry Pi OS senza il Raspberry Pi" };

export const cues = [
  { id: "open", en: "pi-emulate runs Raspberry Pi OS on your PC, inside QEMU: no board on the desk",
    it: "pi-emulate fa girare Raspberry Pi OS sul tuo PC, dentro QEMU: senza la scheda sul tavolo" },
  { id: "images", en: "It downloads the official images, lite or full, together with a kernel that boots them",
    it: "Scarica le immagini ufficiali, lite o complete, insieme a un kernel che le avvia" },
  { id: "create", en: "A new instance takes a name and an image: it picks the kernel, memory and SSH port for you",
    it: "Per una nuova istanza bastano un nome e un'immagine: kernel, memoria e porta SSH li propone lui" },
  { id: "boot", en: "Then it boots: the real system, on an emulated ARM processor",
    it: "Poi si avvia: il sistema vero, su un processore ARM emulato" },
  { id: "inside", en: "Log in and it is Raspbian: try packages, services and scripts before touching a real SD card",
    it: "Fai il login ed è Raspbian: prova pacchetti, servizi e script prima di toccare una vera scheda SD" },
  { id: "more", en: "Each instance can be cloned, saved in a snapshot, or reached over SSH",
    it: "Ogni istanza si può clonare, salvare in uno snapshot, o raggiungere via SSH" },
  { id: "end", en: "pi-emulate is part of BashCollection, on GitHub",
    it: "pi-emulate fa parte di BashCollection, su GitHub" },
];

export async function setup(d) { await openTerm(d); }

// Until the emulated Pi stops working hard: at a login or shell prompt QEMU's CPU use drops.
async function guestIdle(d, timeout = 180000) {
  const until = Date.now() + timeout;
  let calm = 0;
  while (Date.now() < until) {
    const cpu = parseFloat(d.vm("top -bn2 -d1 -p $(pgrep -x qemu-system-arm | head -1) | tail -1 | awk '{print $9}' | tr , .") || "100");
    calm = cpu < 25 ? calm + 1 : 0;
    if (calm >= 3) return;
    await sleep(500);
  }
  throw new Error("the emulated Pi never went idle");
}

export async function run(d) {
  await d.cue("open");
  await d.run("pi-emulate", { wait: false });
  await dialog(d, "Main Menu");
  await sleep(6500);

  await d.cue("images");
  await keys(d, "4");
  await sleep(900);
  await keys(d, "Return");
  await dialog(d, "Download OS Image");
  await sleep(3000);
  await keys(d, "Down", "Down", "Down", "Down", "Down", "Down");
  await sleep(2500);
  await keys(d, "Escape");
  await dialog(d, "Main Menu");
  await sleep(800);

  await d.cue("create");
  await keys(d, "2");
  await sleep(900);
  await keys(d, "Return");
  await dialog(d, "Instance name");
  for (let i = 0; i < 20; i++) await d.key("BackSpace");
  await d.type("lab-pi", 110);
  await sleep(1200);
  await keys(d, "Return");
  await dialog(d, "Select Image");
  await sleep(2000);
  await keys(d, "Return");
  await dialog(d, "Kernel Selection");
  await sleep(2500);
  await keys(d, "Return");
  await dialog(d, "Memory (MB)");
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "SSH Port");
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "VNC Port");
  await sleep(1200);
  await keys(d, "Return");
  await dialog(d, "Enable audio");
  await sleep(1200);
  await keys(d, "Return");                         // yes: the tool then finds no audio in this VM and says so
  await dialog(d, "audio backends");
  await sleep(1800);
  await keys(d, "Return");
  await dialog(d, "created!");
  await sleep(3500);
  await keys(d, "Return");
  await dialog(d, "Start instance now");
  await sleep(1000);

  await d.cue("boot");
  await keys(d, "Return");
  for (let i = 0; i < 60; i++) {                   // QEMU's own window: out of the way, the console is in the terminal
    await sleep(500);
    if (d.vm("pgrep -x qemu-system-arm | wc -l").trim() !== "0") break;
  }
  await sleep(4000);
  d.vm("DISPLAY=:0 sh -c 'for w in $(xdotool search --class qemu); do xdotool windowminimize $w; done; " +
       "xdotool windowactivate --sync $(xdotool search --class xfce4-terminal | tail -1)' || true");
  await sleep(5000);
  d.ff(8);
  await guestIdle(d);
  d.ffEnd();
  await sleep(2500);

  await d.cue("inside");
  await send(d, "pi", 2500);
  await send(d, "raspberry", 1000);                // the image's public default, not echoed
  await guestIdle(d);
  await sleep(1000);
  await send(d, "uname -m", 2500);
  await send(d, "head -2 /etc/os-release", 3500);
  await send(d, "sudo poweroff", 1500);
  d.ff(8);                                         // the board cannot power itself off: its shutdown ends in a panic that QEMU turns into an exit
  for (let i = 0; i < 120; i++) {
    await sleep(500);
    if (d.vm("pgrep -x qemu-system-arm | wc -l").trim() === "0") break;
  }
  await sleep(300);
  await keys(d, "Return");                         // "Press ENTER to return to menu"
  await dialog(d, "Main Menu");
  d.ffEnd();

  await d.cue("more");
  await keys(d, "3");
  await sleep(900);
  await keys(d, "Return");
  await dialog(d, "Instances");
  await sleep(2000);
  await keys(d, "Return");
  await dialog(d, "Select action");
  await sleep(7000);

  await d.cue("end");
  await sleep(5500);
  await keys(d, "Escape");
  await sleep(800);
}
