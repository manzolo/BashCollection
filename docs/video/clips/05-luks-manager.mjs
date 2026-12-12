// luks-manager in a minute: an encrypted container in a file, created, used and locked again.
// Stage: docs/video/prepare.sh 05-luks-manager  (an empty /home/demo/lab/demo with report.txt)
export const title = { en: "luks-manager · an encrypted container in a file",
                       it: "luks-manager · un contenitore cifrato dentro un file" };

export const cues = [
  { id: "open", en: "luks-manager keeps encrypted containers: files that open as a disk only with their passphrase",
    it: "luks-manager gestisce contenitori cifrati: file che si aprono come un disco solo con la loro passphrase" },
  { id: "create", en: "To create one it asks for a file name, a size and a passphrase",
    it: "Per crearne uno chiede un nome di file, una dimensione e una passphrase" },
  { id: "made", en: "It formats the container and mounts it in your home, ready to use",
    it: "Formatta il contenitore e lo monta nella tua home, pronto all'uso" },
  { id: "use", en: "While it is open it is a normal folder: copy your files in",
    it: "Finché è aperto è una cartella normale: copiaci dentro i tuoi file" },
  { id: "lock", en: "Unmount it from the same menu, and the folder is empty again",
    it: "Smontalo dallo stesso menu, e la cartella torna vuota" },
  { id: "end", en: "What is left is one encrypted file. luks-manager is part of BashCollection, on GitHub",
    it: "Quello che resta è un solo file cifrato. luks-manager fa parte di BashCollection, su GitHub" },
];

import { sleep, openTerm, dialog, keys } from "./lib.mjs";
const PASS = "demo-passphrase";                  // a stage passphrase for a throw-away container

async function field(d, text) {                  // replace the default value of an input box
  d.vm("DISPLAY=:0 xdotool key --repeat 50 --delay 8 BackSpace");
  await sleep(400);
  await d.type(text, 110);
  await sleep(900);
  await d.key("Return");
}
async function quit(d) {                         // 7 Exit, then the goodbye box, then the prompt
  await keys(d, "Down", "Down", "Down", "Down", "Down", "Down", "Return");
  await dialog(d, "Goodbye");
  await d.run("", { record: false });
}

export async function setup(d) { await openTerm(d); }

export async function run(d) {
  await d.cue("open");
  await d.run("sudo luks-manager", { wait: false });
  await dialog(d, "Welcome");
  await sleep(2500);
  await keys(d, "Return");
  await dialog(d, "Create new encrypted");
  await sleep(3000);

  await d.cue("create");
  await keys(d, "Return");
  await dialog(d, "Enter container file path");
  await field(d, "vault.luks");
  await dialog(d, "Enter container size");
  await field(d, "200M");
  await dialog(d, "Enter device mapper name");
  await sleep(1200);
  await keys(d, "Return");
  await dialog(d, "Enter passphrase");
  await d.type(PASS, 60); await sleep(500); await d.key("Return");
  await dialog(d, "Confirm passphrase");
  await d.type(PASS, 60); await sleep(500); await d.key("Return");

  await d.cue("made");
  await dialog(d, "created successfully");
  await sleep(4500);
  await keys(d, "Return");
  await dialog(d, "Create new encrypted");
  await quit(d);

  await d.cue("use");
  await d.run("clear", { record: false });
  await d.run("cp report.txt ~/luks_mounts/vault/");
  await d.run("ls ~/luks_mounts/vault");
  await sleep(2500);

  await d.cue("lock");
  await d.run("sudo luks-manager", { wait: false });
  await dialog(d, "Welcome");
  await keys(d, "Return");
  await dialog(d, "Create new encrypted");
  await keys(d, "Down", "Down", "Return");        // 3 Unmount container
  await dialog(d, "LUKS Containers");
  await sleep(1500);
  await keys(d, "Return");
  await dialog(d, "unmounted safely");
  await sleep(3500);
  await keys(d, "Return");
  await dialog(d, "Create new encrypted");
  await quit(d);

  await d.cue("end");
  await d.run("clear", { record: false });
  await d.run("ls ~/luks_mounts/vault");
  await d.run("file vault.luks");
  await sleep(4000);
}
