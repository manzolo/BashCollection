// vm-create-disk in under a minute: a partitioned virtual disk from a few lines of config.
// Stage: docs/video/prepare.sh 01-vm-create-disk  (demo.conf in ~/lab/demo, no demo.qcow2)
export const title = { en: "vm-create-disk · a virtual disk from a config file",
                       it: "vm-create-disk · un disco virtuale da un file di configurazione" };

export const cues = [
  { id: "conf", en: "A virtual disk and its partitions, described in a few lines of text",
    it: "Un disco virtuale e le sue partizioni, descritti in poche righe di testo" },
  { id: "create", en: "One command creates the disk, partitions it and formats every partition",
    it: "Un comando crea il disco, lo partiziona e formatta ogni partizione" },
  { id: "table", en: "At the end it prints the partition table it has written",
    it: "Alla fine stampa la tabella delle partizioni che ha scritto" },
  { id: "info", en: "It also reads existing disks: info shows what is inside an image",
    it: "Legge anche i dischi che esistono già: info mostra cosa c'è dentro un'immagine" },
  { id: "reverse", en: "And reverse writes the config file back from the disk",
    it: "E reverse riscrive il file di configurazione a partire dal disco" },
  { id: "end", en: "Ready to make another disk just like it. vm-create-disk is part of BashCollection, on GitHub",
    it: "Pronto per farne un altro uguale. vm-create-disk fa parte di BashCollection, su GitHub" },
];

export async function setup(d) {
  await d.openTerminal(17);
  await d.run("export LC_ALL=C.UTF-8; cd ~/lab/demo; clear", { record: false });
}

export async function run(d) {
  await d.cue("conf");
  await d.run("cat demo.conf");
  await d.sleep(2500);

  await d.cue("create");
  await d.run("sudo vm-create-disk demo.conf", { timeout: 120000 });

  await d.cue("table");
  await d.sleep(3000);

  await d.cue("info");
  await d.run("clear", { record: false });
  await d.run("sudo vm-create-disk --info demo.qcow2", { timeout: 60000 });
  await d.sleep(2500);

  await d.cue("reverse");
  await d.run("clear", { record: false });
  await d.run("sudo vm-create-disk --reverse demo.qcow2", { timeout: 60000 });
  await d.cue("end");
  await d.run("cat demo_config.sh");
  await d.sleep(2500);
}
