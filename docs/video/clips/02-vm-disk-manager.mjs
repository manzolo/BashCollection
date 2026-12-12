// vm-disk-manager in a minute: analyze, mount, resize and boot a VM disk image from one menu.
// Stage: docs/video/prepare.sh 02-vm-disk-manager  (a Debian cloud image in /home/demo/lab/demo)
export const title = { en: "vm-disk-manager · VM disk images from one menu",
                       it: "vm-disk-manager · le immagini disco delle VM da un solo menu" };

export const cues = [
  { id: "open", en: "vm-disk-manager works on the disk images of virtual machines, all from one menu",
    it: "vm-disk-manager lavora sulle immagini disco delle macchine virtuali, tutto da un solo menu" },
  { id: "analyze", en: "Analyze shows the partition table and the filesystems inside the image",
    it: "L'analisi mostra la tabella delle partizioni e i filesystem dentro l'immagine" },
  { id: "mount", en: "Mount makes the files of the image reachable from the host, and unmounts cleanly when you are done",
    it: "Il mount rende raggiungibili dall'host i file dell'immagine, e smonta tutto quando hai finito" },
  { id: "resize", en: "Resize grows the image: here from three to five gigabytes",
    it: "Il ridimensionamento allarga l'immagine: qui da tre a cinque gigabyte" },
  { id: "resize2", en: "Then it asks which partition takes the new space, and grows that partition and its filesystem for you",
    it: "Poi chiede quale partizione deve prendere lo spazio nuovo, e allarga da solo la partizione e il suo filesystem" },
  { id: "boot", en: "And to check the result, it boots the image right away with QEMU",
    it: "E per controllare il risultato, avvia subito l'immagine con QEMU" },
  { id: "boot2", en: "Debian starts from the resized disk, up to its login prompt",
    it: "Debian parte dal disco ridimensionato, fino alla richiesta di login" },
  { id: "end", en: "vm-disk-manager is part of BashCollection, on GitHub",
    it: "vm-disk-manager fa parte di BashCollection, su GitHub" },
];

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Waits until a whiptail dialog whose command line contains `text` is on screen.
async function dialog(d, text, timeout = 90000) {
  const until = Date.now() + timeout;
  while (Date.now() < until) {
    if (d.vm(`pgrep -af '^whiptail' | grep -c -- '${text}' || true`).trim() !== "0") { await sleep(600); return; }
    await sleep(300);
  }
  throw new Error(`no dialog with: ${text}`);
}
async function keys(d, ...ks) { for (const k of ks) { await d.key(k); await sleep(450); } }

export async function setup(d) {
  await d.openTerminal(17);
  // the demo user's own shell, same prompt and same stamp file
  await d.run("sudo -iu demo bash --rcfile /home/demo/demo.bashrc -i", { record: false });
  await d.run("export LC_ALL=C.UTF-8 DISPLAY=:0; clear", { record: false });
}

export async function run(d) {
  await d.cue("open");
  await d.run("sudo vm-disk-manager", { wait: false });
  await dialog(d, "ALWAYS BACK UP");
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "File Browser");
  await keys(d, "Down", "Down", "Down", "Down", "Down", "Down");
  await sleep(800);
  await keys(d, "Return");
  await dialog(d, "Disk Image Manager");
  await sleep(1500);

  await d.cue("analyze");
  await keys(d, "Down", "Down", "Down", "Down", "Return");
  await dialog(d, "Analyze Structure");
  await keys(d, "Return");
  await dialog(d, "Structure Analysis");
  await sleep(4500);
  await keys(d, "Return");
  await dialog(d, "Analyze Structure");
  await keys(d, "Down", "Down", "Down", "Return");
  await dialog(d, "Disk Image Manager");

  await d.cue("mount");
  await keys(d, "Down", "Return");
  await dialog(d, "Safe Mount");
  await keys(d, "Return");
  await dialog(d, "mounted successfully");
  await sleep(5000);
  await keys(d, "Return");
  await dialog(d, "Unmounting completed");
  await sleep(1200);
  await keys(d, "Return");
  await dialog(d, "Safe Mount");
  await keys(d, "Down", "Down", "Down", "Down", "Return");
  await dialog(d, "Disk Image Manager");

  await d.cue("resize");
  await keys(d, "Down", "Down", "Return");
  await dialog(d, "Resize Image");
  await keys(d, "Return");
  await dialog(d, "5 Gigabyte");
  await keys(d, "Down");
  await sleep(800);
  await keys(d, "Return");
  await dialog(d, "Resize to 5G");
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "create a backup");
  await keys(d, "Tab", "Return");               // no backup: the stage copy is disposable
  await d.cue("resize2");
  await dialog(d, "Select Partition");
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "resized successfully");
  await sleep(1200);
  await keys(d, "Return");
  await dialog(d, "Resizing completed");
  await sleep(3000);
  await keys(d, "Return");
  await dialog(d, "Resize Image");
  await keys(d, "Down", "Down", "Down", "Return");
  await dialog(d, "Disk Image Manager");

  await d.cue("boot");
  await keys(d, "Down", "Down", "Down", "Return");
  await dialog(d, "Select boot mode");
  await sleep(1200);
  await keys(d, "Return");
  await dialog(d, "Select RAM amount");
  await keys(d, "Return");
  await dialog(d, "Select networking");
  await keys(d, "Return");
  await dialog(d, "Select audio option");
  await keys(d, "Return");
  // the QEMU window opens small in a corner: bring it to the middle and zoom it (Ctrl+Alt++)
  for (let i = 0; i < 60; i++) {
    if (d.vm("DISPLAY=:0 xdotool search --name '^QEMU' | tail -1 || true").trim()) break;
    await sleep(300);
  }
  await sleep(700);
  d.vm("DISPLAY=:0 sh -c 'w=$(xdotool search --name \"^QEMU\" | tail -1); xdotool windowactivate --sync $w; " +
       "xdotool key ctrl+alt+plus; sleep 0.4; xdotool key ctrl+alt+plus; sleep 0.6; xdotool windowmove $w 250 40'");
  await d.cue("boot2");
  await sleep(11000);                            // Debian boots to its login prompt

  await d.cue("end");
  await sleep(5000);
}
