# manzolo-dialog

The menus of the tools of this collection. It takes the command lines of `dialog`
and `whiptail`, draws them in one style (one frame, a bar as wide as it on the
chosen entry, the keys at the bottom) and answers as they do: same status, same
text on the same descriptor. What it does not know, it hands to the real program.

```sh
manzolo-dialog dialog --title "Disks" --menu "Which one?" 15 60 5 sda "SSD" sdb "USB"
```

In a script, one line, and the calls to `dialog` and `whiptail` stay as they are:

```sh
eval "$(manzolo-dialog --functions 2>/dev/null || true)"
```

Without the package that line does nothing, and the script has the menus of before.
`MANZOLO_DIALOG=off` gives them back to who prefers them.

- **Boxes**: `menu`, `msgbox`, `yesno`, `inputbox`, `passwordbox`, `checklist`,
  `radiolist`, `form`, `gauge`, `textbox`, `infobox`.
- **A screen of its own**: when a box closes, the terminal is as it was.
- The size asked is not used: a box is as large as what is in it.
- **Emoji** have a place of their own, so the frame is straight in terminals that
  give them different widths. On the text console, whose font has none, they go.
- **Tables**: entries with `│` between their columns, and the names of the columns
  in the last line of the text, are lined up.
- An Enter pressed before a question is on the screen does not answer it.
- The keys are in Italian or English, as `LANG` says.

Test: `bash tests/manzolo-dialog/test.sh` runs each case with the real program and
with this one, with the same keys, and compares what comes back.
