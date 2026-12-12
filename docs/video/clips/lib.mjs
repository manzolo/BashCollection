// Shared moves of the clips. The recorder's own openTerminal() starts qterminal, which draws the
// colour emoji of the whiptail/dialog menus as empty boxes: the clips use xfce4-terminal (VTE).
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// A full-screen terminal with the demo prompt. demo: true = the shell of the VM's `demo` user
// (tools print the invoking user and its home in their dialogs), false = the recording user.
export async function openTerm(d, { demo = true, font = 17 } = {}) {
  const shell = demo ? "sudo -iu demo env DISPLAY=:0 LC_ALL=C.UTF-8 bash --rcfile /home/demo/demo.bashrc -i"
                     : "env LC_ALL=C.UTF-8 bash --rcfile ~/lab/video/demo.bashrc -i";
  d.vm("pkill -x qterminal; pkill -x xfce4-terminal; sleep 1; " +
       // F10 and Alt+letter belong to the programs in the terminal (mc quits with F10), not to its menu bar
       "for k in menukey mnemonics; do DISPLAY=:0 xfconf-query -c xfce4-terminal -p /shortcuts-no-$k -n -t bool -s true; done; " +
       `DISPLAY=:0 setsid -f xfce4-terminal --disable-server --hide-menubar --hide-scrollbar --hide-borders --hide-toolbar ` +
       `--title=demo --font='DejaVu Sans Mono ${font}' --color-bg='#2b2f33' --color-text='#e6e6e6' -x ${shell} </dev/null >/dev/null 2>&1`);
  for (let i = 0; i < 40; i++) {
    await sleep(250);
    try { d.vm("DISPLAY=:0 xdotool search --class xfce4-terminal >/dev/null"); break; } catch {}
  }
  await sleep(800);
  d.vm("DISPLAY=:0 sh -c 'w=$(xdotool search --class xfce4-terminal | tail -1); xdotool windowactivate --sync $w; " +
       "wmctrl -i -r $w -b add,maximized_vert,maximized_horz 2>/dev/null || xdotool windowsize $w 1600 860 windowmove $w 0 0'");
  await sleep(1200);
  await d.run("clear", { record: false });
}

// Waits until a whiptail/dialog box whose command line contains `text` is on screen.
export async function dialog(d, text, timeout = 90000) {
  const until = Date.now() + timeout;
  while (Date.now() < until) {
    if (d.vm(`pgrep -af '^(whiptail|dialog)' | grep -c -- '${text}' || true`).trim() !== "0") { await sleep(600); return; }
    await sleep(300);
  }
  throw new Error(`no dialog with: ${text}`);
}

// Waits until a process of the demo user is running (up) or gone.
export async function proc(d, name, up = true, timeout = 30000) {
  const until = Date.now() + timeout;
  while (Date.now() < until) {
    if ((d.vm(`pgrep -u demo -x ${name} | wc -l`).trim() !== "0") === up) { await sleep(700); return; }
    await sleep(250);
  }
  throw new Error(`${name} ${up ? "did not start" : "did not end"}`);
}

export async function keys(d, ...ks) { for (const k of ks) { await d.key(k); await sleep(450); } }

// Text + Enter for a program that is not the demo shell (no prompt stamp to wait for).
export async function send(d, text, ms = 1500) { await d.type(text, 70); await sleep(300); await d.key("Return"); await sleep(ms); }
