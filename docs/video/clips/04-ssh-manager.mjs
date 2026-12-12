// ssh-manager in a minute: saved servers, connect from a menu or by name, browse over SSHFS.
// Stage: docs/video/prepare.sh 04-ssh-manager  (three throw-away SSH servers in containers)
export const title = { en: "ssh-manager · your servers, one name away",
                       it: "ssh-manager · i tuoi server, a un nome di distanza" };

export const cues = [
  { id: "list", en: "ssh-manager keeps your servers in one list: name, user, host and port",
    it: "ssh-manager tiene i tuoi server in un elenco: nome, utente, host e porta" },
  { id: "menu", en: "From the menu, pick a server with a few keys and you are connected",
    it: "Dal menu scegli un server con pochi tasti e sei collegato" },
  { id: "direct", en: "Or skip the menu: a piece of the name is enough",
    it: "Oppure salta il menu: basta un pezzo del nome" },
  { id: "mc", en: "It also mounts a server over SSHFS and opens its files in Midnight Commander",
    it: "Monta anche un server via SSHFS e apre i suoi file in Midnight Commander" },
  { id: "unmount", en: "When you quit, the remote filesystem is unmounted for you",
    it: "Quando esci, il filesystem remoto viene smontato da solo" },
  { id: "more", en: "Tunnels and key copy are in the same menu. ssh-manager is part of BashCollection, on GitHub",
    it: "Tunnel e copia delle chiavi stanno nello stesso menu. ssh-manager fa parte di BashCollection, su GitHub" },
];

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// keys for a program that is not the demo shell (no prompt stamp to wait for)
async function send(d, text, ms = 1500) { await d.type(text, 70); await sleep(300); await d.key("Return"); await sleep(ms); }

export async function setup(d) {
  await d.openTerminal(17);
  await d.run("sudo -iu demo bash --rcfile /home/demo/demo.bashrc -i", { record: false });
  await d.run("export LC_ALL=C.UTF-8; clear", { record: false });
}

// waits until a process of the demo user is running (or gone): the menus and ssh have no prompt stamp
async function proc(d, name, up = true, timeout = 30000) {
  const until = Date.now() + timeout;
  while (Date.now() < until) {
    const n = d.vm(`pgrep -u demo -x ${name} | wc -l`).trim();
    if ((n !== "0") === up) { await sleep(700); return; }
    await sleep(250);
  }
  throw new Error(`${name} ${up ? "did not start" : "did not end"}`);
}

export async function run(d) {
  await d.cue("list");
  await d.run("ssh-manager list");
  await sleep(8000);                             // the line is long: finish.py trims what is not needed

  await d.cue("menu");
  await d.run("ssh-manager", { wait: false });
  await proc(d, "dialog");
  await sleep(2000);
  await d.key("Return");                         // 1 Connect via SSH
  await proc(d, "fzf");
  await sleep(1200);
  await d.type("web", 160);                      // filter the list
  await sleep(1200);
  await d.key("Return");
  await proc(d, "ssh");
  await sleep(2000);
  await send(d, "hostname; ls", 2200);
  await send(d, "exit", 800);
  await proc(d, "ssh", false);
  await sleep(1200);
  await d.key("Return");                         // "press any key": back to the server list
  await proc(d, "fzf");
  await d.key("Escape");                         // and from there to the main menu
  await proc(d, "dialog");
  await sleep(800);
  await d.key("0");                              // 0 = Exit
  await sleep(400);
  await d.key("Return");
  await proc(d, "dialog", false);

  await d.cue("direct");
  await d.run("clear", { record: false });
  await d.run("ssh-manager db", { wait: false });
  await proc(d, "ssh");
  await sleep(2000);
  await send(d, "hostname", 1800);
  await send(d, "exit", 800);
  await proc(d, "ssh", false);
  await sleep(1000);
  await d.run("", { record: false });            // "press any key", back at the prompt

  await d.cue("mc");
  await d.run("clear", { record: false });
  await d.run("ssh-manager sshfs web", { wait: false });
  await proc(d, "mc");
  await sleep(2500);
  await send(d, "cd srv/www/site", 3500);

  await d.cue("unmount");
  await d.key("F10");
  await proc(d, "mc", false);
  await sleep(6000);

  await d.cue("more");
  await d.run("clear", { record: false });
  await d.run("ssh-manager", { wait: false });
  await proc(d, "dialog");
  await sleep(2500);
  await d.key("5");                              // Port Forwarding
  await sleep(600);
  await d.key("Return");
  await sleep(10000);
}
