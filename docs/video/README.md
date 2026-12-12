# The demo clips

The clips linked from the main README are recorded from the scripts in this folder, in a
disposable Lubuntu virtual machine: every command on screen is typed and run for real. Nothing
here is needed to use the tools.

| File | What it is |
|---|---|
| `clips/NN-name.mjs` | One clip: its lines (English and Italian) and the moves on screen |
| `clips/lib.mjs` | Shared moves: the terminal, waiting for a menu or a process, sending keys |
| `studio-install.sh` | Sets up the VM once: packages, the `demo` user, the collection, a Debian image |
| `prepare.sh CLIP` | Puts the VM back to the starting state of one clip; run it before **every** take |
| `stage/ssh-servers.sh` | Three throwaway SSH servers in Docker (`web-01`, `db-01`, `backup`) for ssh-manager |
| `stage/walk.sh` | Helpers to explore a menu-driven tool in tmux before writing its clip |
| `finish.py TAKE` | Voices, cut of the frozen stretches, subtitles, dubbing and music: `out/NN-name.{en,it}.mp4` |
| `spoken.json` | How the voice must pronounce the project's names |
| `MUSIC-CREDITS.md` | The background music and its licence |

The recorder (`rec.mjs`) and the voice (XTTS-v2) come from the author's lab and are not in this
repository; the commands below show the order, not a turnkey setup.

```bash
TOUR_VM=user@vm docs/video/studio-install.sh                        # once
TOUR_VM=user@vm docs/video/prepare.sh 07-pi-emulate                  # before every take
node tools/tour/rec.mjs docs/video/clips/07-pi-emulate.mjs --dry     # rehearsal: one screenshot per line
node tools/tour/rec.mjs docs/video/clips/07-pi-emulate.mjs           # the take
python3 docs/video/finish.py artifacts/tour/out/07-pi-emulate        # the two videos
```

Everything needed to record a clip again is text, in this folder: a clip is re-recorded, not
restored. The finished videos are the assets of the `videos-1` release.

While the take is still on disk, a wrong line is fixed without recording again: change it in the take's `cues.json` (and in the
clip), delete the take's `.voice` and `.tight` folders, run `finish.py` again on that take folder.
