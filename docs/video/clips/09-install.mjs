// Installing BashCollection: clone, install, list, use.
// Stage: docs/video/prepare.sh 09-install  (nothing installed, no checkout in the demo home)
import { sleep, openTerm } from "./lib.mjs";

export const title = { en: "BashCollection · install it in three commands", it: "BashCollection · si installa con tre comandi" };

export const cues = [
  { id: "clone", en: "BashCollection installs with three commands. The first one clones the repository",
    it: "BashCollection si installa con tre comandi. Il primo clona il repository" },
  { id: "install", en: "The second one installs the tools: it copies them into the system, and creates a command for each",
    it: "Il secondo installa gli strumenti: li copia nel sistema, e crea un comando per ognuno" },
  { id: "list", en: "The third one tells you what you have: every command, and whether it is installed",
    it: "Il terzo ti dice che cosa hai: ogni comando, e se è installato" },
  { id: "use", en: "From now on every tool is a command, from any directory",
    it: "Da questo momento ogni strumento è un comando, da qualunque cartella" },
  { id: "end", en: "And update keeps them current. BashCollection is on GitHub",
    it: "E con update li tieni aggiornati. BashCollection è su GitHub" },
];

export async function setup(d) {
  await openTerm(d, { font: 16 });
  await d.run("cd ~; clear", { record: false });
}

export async function run(d) {
  await d.cue("clone");
  await d.run("git clone https://github.com/manzolo/BashCollection.git", { timeout: 60000 });
  await sleep(1500);
  await d.run("cd BashCollection");

  await d.cue("install");
  await d.run("sudo ./manage_scripts.sh install", { timeout: 60000 });
  await sleep(3500);

  await d.cue("list");
  await d.run("clear", { record: false });
  await d.run("./manage_scripts.sh list | tail -12", { timeout: 60000 });
  await sleep(4000);

  await d.cue("use");
  await d.run("clear", { record: false });
  await d.run("cd ~ && ssh-manager --help | head -12", { timeout: 30000 });
  await sleep(3500);

  await d.cue("end");
  await d.run("clear", { record: false });
  await d.run("manage_scripts help | head -22", { timeout: 30000 });
  await sleep(5000);
}
