> **Stato al 2026-12-15.** Questa revisione fotografa il checkout `21c9c31` e non viene aggiornata:
> percorsi e numeri di riga sono quelli di allora. Del piano in 14 tappe sono fatte la 1, la 2, la 8
> (catalogo unico, `catalog.tsv`), la 9 (contenuto dei pacchetti) e la 10 (build separata dalla
> pubblicazione); in più, ShellCheck copre tutti gli strumenti.
> **Al 2026-12-16** sono fatte anche la 3 (`ubuntu-usb-installer` si ferma al primo errore), la 4 (file
> temporanei privati) e la 5 (`one2code` confinato); la 7 è chiusa togliendo `backup-qemu-vms` dalla
> collezione; la 6 (`eval`) è fatta: 33 tolti su 37, i quattro rimasti (`pi-boot`, `mfirewall`, due in
> `manzolo-cleaner`) hanno accanto il perché. Restano aperte le 11–14.
> **Seconda revisione di Codex, 2026-12-16** (sul lavoro qui sopra, in sola lettura): le tappe 1, 2, 3, 6 e 10
> erano fatte solo in parte. Chiusi lo stesso giorno: copia fallita che proseguiva in `manzolo-disk-clone`,
> disco creduto libero e pulizia troppo larga in `ubuntu-usb-installer`, installazione cancellata prima della
> copia, NBD altrui e ridimensionamento fallito dato per riuscito in `vm-disk-manager`, apostrofo nei commenti
> di `mfirewall`, `publish` multiplo, nomi doppi in `code2one`, test che proseguivano senza cartella temporanea.
> Lasciati: lo script di configurazione del chroot dell'installer USB senza `set -e`, gli errori di
> `vm-create-disk` nella creazione e formattazione delle partizioni, `update-docker-compose` che dopo un
> `up -d` fallito fa il prune, ShellCheck sui moduli (tappa 11).

**Il progetto non è da buttare. È una raccolta utile che viene distribuita come una suite, senza avere ancora confini, contratti e verifiche da suite.** Il problema più grave non è l’albero delle cartelle: sono alcune operazioni distruttive e la distanza fra ciò che viene installato e ciò che viene verificato.

Revisione del checkout `21c9c31`, in sola lettura. Ho letto prima `CLAUDE.md` e `README.md`; non ho eseguito script, test funzionali, installazioni o build. Ho eseguito soltanto analisi dei file, `bash -n` e ShellCheck 0.11.0. Nessuna modifica al repository.

**1. Giudizio in dieci righe**

1. BashCollection contiene **228 file `.sh`, ma soltanto 45 entrypoint installabili**: molti “script” sono moduli.
2. I sette domini attuali sono comprensibili; riorganizzarli di nuovo non risolverebbe i problemi principali.
3. Tutti i 228 file passano `bash -n`: la base sintattica è buona.
4. Metadati di pacchetto, CI e alcuni test sostanziali dimostrano una manutenzione reale.
5. La qualità è però molto disomogenea: strumenti recenti e vecchie procedure amministrative convivono senza distinzione.
6. La modularizzazione spesso divide i file, ma conserva variabili globali, caricamento implicito e dipendenze nascoste.
7. L’installatore è diventato un programma da circa 2.000 righe che mescola catalogo, installazione, build e pubblicazione.
8. La CI verifica sistematicamente soltanto 19 dei 45 entrypoint; importanti strumenti distruttivi restano fuori.
9. Esistono difetti concreti capaci di interrompere altre VM, corrompere immagini o produrre backup incompleti.
10. Consiglio correzioni mirate, catalogo esplicito e test sui fallimenti; **sconsiglio una riscrittura generale**.

**2. Mappa del repository**

Le righe comprendono commenti, stringhe, template e ultima riga senza newline: **47.395 righe logiche**. Il conteggio equivalente a `wc -l` è **47.291**, perché diversi file non terminano con newline.

“Entrypoint” indica qui i file con intestazione `PKG_NAME`, coincidenti in questo checkout con i 45 candidati dell’installatore, ricostruiti staticamente dai permessi e dalle esclusioni.

| Cartella | File `.sh` | Righe logiche | Entrypoint | Forma effettiva |
|---|---:|---:|---:|---|
| `backup/` | 8 | 1.003 | 2 | Un monolite; `manzolo-backup-home.sh` con 6 moduli |
| `containers/` | 9 | 2.545 | 3 | Due monoliti; `compose-stack-manager.sh` con 6 moduli |
| `dev-tools/` | 27 | 6.369 | 11 | Prevalentemente monoliti; `pi-emulate.sh` con 16 moduli |
| `disk/` | 39 | 9.246 | 6 | Tre monoliti; tre strumenti modulari; un builder separato |
| `network/` | 23 | 5.788 | 5 | Due monoliti; `network-viewer`, `share-manager`, `ssh-manager` modulari |
| `system/` | 34 | 4.623 | 8 | Quattro monoliti e quattro strumenti modulari |
| `vm/` | 76 | 15.022 | 10 | Cinque strumenti modulari; cinque altri entrypoint, compreso un test |
| `tests/` | 7 | 463 | — | Sei suite, una delle quali richiama un secondo script |
| `.github/` | 4 | 313 | — | Helper CI; inoltre workflow, YAML e mock Python |
| Root | 1 | 2.023 | — | `menage_scripts.sh` |
| `docs/` | 0 | — | — | 8 documenti Markdown |
| `packages/` | 0 | — | — | 151 `.deb` locali, ignorati da Git; non è un dominio sorgente |

I sottosistemi più grandi sono:

| Sottosistema, inclusi moduli | File `.sh` | Righe |
|---|---:|---:|
| `disk/disk-cloner/` | 28 | 4.720 |
| `vm/vm-disk-manager/`, solo moduli | 17 | 3.916 |
| `dev-tools/raspbian/` | 18 | 2.924 |
| `vm/ventoy/` | 13 | 2.892 |
| `network/ssh-manager/` | 9 | 2.723 |
| `vm/vm-create-disk/`, solo moduli | 16 | 2.603 |

Le incoerenze strutturali sono precise:

- Coesistono `containers/docker-manager.sh`, `disk/crypt/luks-manager.sh` e `network/ssh-manager/ssh-manager.sh`: profondità diversa senza una regola evidente.
- I moduli stanno in directory omonime, non in `lib/`: **non ho trovato directory sorgenti `lib/` o `functions/`**, benché il builder cerchi proprio queste convenzioni in [menage_scripts.sh:1384](/home/manzolo/Workspaces/BashCollection/menage_scripts.sh:1384).
- Alcuni loader importano ricorsivamente qualsiasi `.sh`, come [vm-create-disk.sh:81](/home/manzolo/Workspaces/BashCollection/vm/vm-create-disk.sh:81); altri usano un elenco esplicito, come [network-viewer.sh:111](/home/manzolo/Workspaces/BashCollection/network/network-viewer.sh:111).
- `vm/test-vm-create-disk.sh` è trattato come prodotto installabile; gli altri test stanno sotto `tests/`.
- `disk/disk-usage/build-package.sh` duplica una responsabilità già presente nell’installatore.
- `docker-manager.sh` resta un file da 1.395 righe, mentre altri programmi molto più piccoli sono distribuiti fra numerosi moduli.

**La dimensione di un file non è, da sola, il problema.** Il problema è non poter distinguere automaticamente comando pubblico, modulo privato, test e strumento di sviluppo.

**3. Duplicazione: quantità, sedi e divergenze**

I conteggi seguenti distinguono **definizioni omonime o pattern ripetuti** da copie effettivamente uguali. Non sono una percentuale complessiva di codice duplicato.

| Famiglia | Quantità osservata | Sedi e divergenza |
|---|---:|---|
| Colori | 40 assegnazioni di `RED` in 36 file | 31 usano esattamente `'\033[0;31m'`; altre usano `$'…'`, `\e`, oppure disabilitano i colori. Esempi: `containers/docker-manager.sh:29`, `system/cleaner/manzolo-cleaner.sh:38`, `network/network-viewer.sh:32`, `dev-tools/ollama-tools/ollama-claude.sh:49`. |
| `log()` | 8 definizioni | Elenco sotto. API, destinazione e codici di ritorno divergono sensibilmente. |
| `confirm_action()` | 2 definizioni | `disk/crypt/luks-manager.sh:121` riceve titolo e messaggio; `system/ufw/mfirewall/utils.sh:41` riceve un messaggio e imposta `--defaultno`. |
| `check_root()` | 3 definizioni | `disk/crypt/luks-manager.sh:94`, `disk/disk-cloner/manzolo-disk-clone/setup.sh:36`, `disk/ubuntu-usb-installer/ubuntu-usb-installer.sh:69`. L’ultima **rifiuta root**, le prime due lo richiedono. |
| `check_dependencies()` | 16 definizioni | Tre copie identiche negli strumenti Ollama/OpenRouter; le altre differiscono per policy, output e installazione automatica. |
| `parse_args()` | 8 definizioni | Compose, tre wrapper Ollama/OpenRouter, `pi-boot`, disk-cloner, chroot, usb-boot-test. In altri file il parsing è direttamente nel corpo principale. |
| `cleanup()` | 10 definizioni | Una nell’helper CI Ollama, nove nei domini; non sono intercambiabili. |
| Registrazione `trap` | 30 righe in 20 file dei domini | Comprende registrazioni, sostituzioni e rimozioni: non equivale a 30 cleanup indipendenti. |

Le otto `log()` sono in:

- `backup/manzolo-backup-home/utils.sh:3`
- `dev-tools/raspbian/pi-emulate/log.sh:10`
- `disk/disk-cloner/manzolo-disk-clone/logs.sh:11`
- `system/nvidia/nvidia-manager/utils.sh:4`
- `vm/chroot/manzolo-chroot/log.sh:1`
- `vm/test-vm-create-disk.sh:71`
- `vm/vm-create-disk/log.sh:138`
- `vm/vm-disk-manager/utils/cleanup.sh:4`

Non basta sostituirle con una funzione comune: quella del backup richiede livello e messaggio; quella del chroot scrive anche su stderr; quella del cloner usa il descrittore 3; quella del disk-manager scrive soltanto nel log. Cambiarle indiscriminatamente può contaminare `$(…)` o cambiare il comportamento sotto `set -e`.

Le 16 `check_dependencies()` sono in:

```text
containers/docker-manager.sh:1378
dev-tools/email/dmarc-report.sh:91
dev-tools/firefox/firefox-session-recover.sh:64
dev-tools/ollama-tools/ollama-claude.sh:66
dev-tools/ollama-tools/ollama-codex.sh:63
dev-tools/ollama-tools/openrouter-claude.sh:67
disk/disk-cloner/manzolo-disk-clone/setup.sh:47
disk/ubuntu-usb-installer/ubuntu-usb-installer.sh:78
network/network-viewer.sh:65
network/share-manager/share-manager/utils.sh:22
system/cleaner/manzolo-cleaner/utils.sh:10
system/gnome/gnome-backup.sh:70
system/system-tools/mprocmon/core.sh:52
vm/ventoy/usb-boot-test/dependencies.sh:4
vm/vm-create-disk/dependencies.sh:2
vm/vm-iso-manager/dependencies.sh:11
```

La divergenza più importante non è stilistica: alcune si limitano a diagnosticare; l’USB installer chiama direttamente `sudo apt install -y` ([riga 88](/home/manzolo/Workspaces/BashCollection/disk/ubuntu-usb-installer/ubuntu-usb-installer.sh:88)); altri chiedono conferma. Una funzione chiamata “check” non dovrebbe nascondere tre comportamenti così diversi.

Le dieci `cleanup()` sono in:

```text
.github/scripts/run-ollama-backend-tests.sh:10
backup/manzolo-backup-home.sh:225
dev-tools/email/dmarc-report.sh:49
dev-tools/raspbian/pi-boot.sh:208
disk/disk-cloner/manzolo-disk-clone/cleanup.sh:1
disk/ubuntu-usb-installer/ubuntu-usb-installer.sh:923
system/system-tools/mprocmon/core.sh:16
vm/chroot/manzolo-chroot/cleanup.sh:1
vm/test-vm-create-disk.sh:419
vm/vm-disk-manager/utils/cleanup.sh:9
```

Qui la divergenza è giustificata dalle risorse possedute. È invece ingiustificato che alcune puliscano risorse globali anziché quelle create dall’istanza corrente.

**Copie effettive da estrarre per prime.** Fra `ollama-claude.sh` e `ollama-codex.sh`, ignorando commenti e indentazione, coincidono:

| Funzione | Prima copia | Seconda copia |
|---|---|---|
| `load_config` | `ollama-claude.sh:119` | `ollama-codex.sh:114` |
| `fetch_models` | `ollama-claude.sh:141` | `ollama-codex.sh:136` |
| `show_models` | `ollama-claude.sh:188` | `ollama-codex.sh:152` |
| `select_model_interactive` | `ollama-claude.sh:196` | `ollama-codex.sh:160` |
| `validate_model` | `ollama-claude.sh:247` | `ollama-codex.sh:211` |

Tutti questi percorsi sono sotto `dev-tools/ollama-tools/`. Anche `ensure_claude_installed` coincide fra `ollama-claude.sh:269` e `openrouter-claude.sh:300`, esclusi i commenti.

**Conviene una libreria comune? Sì, piccola e introdotta dopo i test.**

Estrarrei logging su stderr, colori condizionati al terminale, controllo delle dipendenze senza installazione, conferma con default negativo e directory temporanea privata. Per Ollama aggiungerei una libreria locale alla famiglia.

**Non estrarrei subito** un parser universale, un framework TUI o un cleanup universale per mount/LVM/NBD. Le differenze attuali sono troppo profonde: prima servono contratti e test. Non ho trovato file `.sh` interamente identici.

**4. Coerenza delle interfacce**

| Aspetto | Evidenza concreta | Giudizio |
|---|---|---|
| Nomi | File `menage_scripts.sh`, comando interno `manage_scripts` in [riga 28](/home/manzolo/Workspaces/BashCollection/menage_scripts.sh:28) | Refuso diventato interfaccia: correggere mantenendo compatibilità. |
| Alias | `.manzolomap:1–6` aggiunge `mchroot`, `mcleaner`, `mbackup`, `usb-boot-test`, `manzolo-firewall`, `manzolo-process-monitor` | Alias legittimi, ma devono appartenere al catalogo, non a convenzioni parallele. |
| Nome obsoleto | `vm/test-vm-create-disk.sh:26` cerca `vm_create_disk` | Non coincide con `vm-create-disk`, né compare nella mappa. |
| Lingua | Output prevalentemente inglese; installer con messaggi italiani, es. `menage_scripts.sh:1522`; commenti italiani in `vm/vm-disk-manager/disk/resize.sh:175` | Non serve tradurre tutto; serve una lingua dichiarata per l’interfaccia pubblica. |
| Help | [share-manager.sh:47](/home/manzolo/Workspaces/BashCollection/network/share-manager/share-manager.sh:47) non gestisce `--help` e `usage` esce 1 | Contraddice la convenzione richiesta dal README. La CI usa `info` per aggirarlo. |
| Help pericoloso | [vm-disk-manager.sh:35](/home/manzolo/Workspaces/BashCollection/vm/vm-disk-manager.sh:35) controlla root e avvia il percorso interattivo senza parser help | Aggiungere indiscriminatamente `--help` alla matrice sarebbe sbagliato. |
| Exit code | `containers/update-docker-compose.sh:56` manda un’opzione sconosciuta a `show_help`, che termina 0 a riga 44 | Un errore CLI risulta successo. |
| Versioni | Cleaner: metadata `2.6.2`, banner `2.5` a riga 92. Network-viewer: metadata `1.0.6`, help `1.0.1` a riga 90. Cloner: metadata `2.5.7`, help `2.4` in `setup.sh:13` | Più fonti della stessa informazione, già divergenti. |
| Opzioni inattive | [manzolo-backup-home.sh:144](/home/manzolo/Workspaces/BashCollection/backup/manzolo-backup-home.sh:144): `--name` accettato ma esplicitamente non collegato al comportamento | Peggio di un’opzione assente: promette un effetto che non produce. |
| Strict mode | 17 dei 45 entrypoint dichiarano `set -euo pipefail`; Compose usa `set -uo pipefail`; altri solo `-e`, solo `-u` o niente | Nessun contratto comune. Non correggere con una sostituzione globale. |
| Shebang | Fra gli entrypoint: 40 `#!/bin/bash`, 5 `#!/usr/bin/env bash` | Incoerenza minore. L’assenza di shebang nei moduli non è un difetto se sono dichiarati come Bash per il lint. |

`--version` compare nel sorgente principale di soli sette entrypoint; è un conteggio testuale, non una certificazione del comportamento.

`--dry-run` esiste, per esempio, nel backup, nel cloner e in usb-boot-test, ma non ha un contratto uniforme. Nel backup viene comunque creata una directory in [backup.sh:98](/home/manzolo/Workspaces/BashCollection/backup/manzolo-backup-home/backup.sh:98). Occorre specificare se significhi “nessuna copia” oppure “nessuna modifica”.

Non esiste un `--yes` coerente. Attenzione a non contare `whiptail --yesno` come supporto CLI: sono cose diverse. Il backup usa `--force`; l’updater Compose è automatico per impostazione predefinita.

**5. I dieci rischi prioritari**

Sono difetti individuati nel sorgente; non ho riprodotto operazioni distruttive.

**1. Cleanup NBD che interferisce con altre attività — critico.**  
[vm/vm-disk-manager/utils/cleanup.sh:155](/home/manzolo/Workspaces/BashCollection/vm/vm-disk-manager/utils/cleanup.sh:155) visita tutti gli NBD attivi, non soltanto quello registrato. `_detach_one_nbd` smonta e usa `fuser -km` alle righe 97–108. Anche i file `/tmp/OVMF_VARS_*.fd` vengono rimossi globalmente a riga 59.  
**Correzione:** registrare device, PID, mount e temporanei acquisiti da questa esecuzione; pulire soltanto quelli. Recupero degli “orfani” come comando separato ed esplicito.

**2. Resize GPT che ricrea la partizione senza preservarne la geometria — critico.**  
[vm/vm-disk-manager/disk/resize.sh:316](/home/manzolo/Workspaces/BashCollection/vm/vm-disk-manager/disk/resize.sh:316) usa `--delete`, `--new=…:0:0` e forza il tipo `0700`. Non conserva esplicitamente settore iniziale, GUID, tipo e attributi. Nello stesso file, a riga 191 viene controllato lo status di `echo 100`, non quello di `qemu-img`.  
**Correzione:** interrompere il percorso automatico finché non preserva e verifica i metadati; propagare gli errori reali, separando avanzamento TUI ed esecuzione.

**3. USB installer che prosegue dopo errori di partizionamento — critico.**  
[ubuntu-usb-installer.sh:314](/home/manzolo/Workspaces/BashCollection/disk/ubuntu-usb-installer/ubuntu-usb-installer.sh:314) ignora gli errori di smontaggio e non verifica `sgdisk`; seguono `mkfs` e mount. A riga 1117 c’è esplicitamente `set +e`. La conferma finale **esiste** a riga 1044: il difetto è la gestione degli errori, non l’assenza assoluta di conferma.  
**Correzione:** preflight del device, rifiuto se resta occupato, controllo esplicito di ogni passaggio e nessuna formattazione dopo un fallimento.

**4. Protezione del disco di sistema incompleta nel cloner — alto.**  
[checks.sh:159](/home/manzolo/Workspaces/BashCollection/disk/disk-cloner/manzolo-disk-clone/checks.sh:159) ricava il disco root eliminando cifre finali: non risolve correttamente NVMe, LVM e device-mapper. Il controllo successivo permette comunque di continuare su mount critici. [mount.sh:25](/home/manzolo/Workspaces/BashCollection/disk/disk-cloner/manzolo-disk-clone/mount.sh:25) ripiega su lazy unmount e restituisce 0 anche se lo smontaggio fallisce.  
**Correzione:** ricostruire gli antenati dei device di sistema; vietarli come destinazione; vietare scritture se restano mount, swap o holder attivi. Una conferma `DESTROY` non sostituisce queste verifiche.

**5. Temporanei prevedibili che diventano codice eseguito — alto.**  
Il cleaner usa `/tmp/manzolo_temp_command.sh`, lo scrive e poi lo importa con `source`: [configurazione:34](/home/manzolo/Workspaces/BashCollection/system/cleaner/manzolo-cleaner.sh:34), [esecuzione:65](/home/manzolo/Workspaces/BashCollection/system/cleaner/manzolo-cleaner/utils.sh:65). L’USB installer fa altrettanto con `/tmp/chroot_config.sh` e `/tmp/chroot_wrapper.sh`, poi li esegue nel chroot tramite sudo: [riga 844](/home/manzolo/Workspaces/BashCollection/disk/ubuntu-usb-installer/ubuntu-usb-installer.sh:844).  
**Correzione:** directory `mktemp -d` privata, permessi restrittivi e cleanup per istanza. Nel cleaner eliminare proprio il bisogno di generare codice temporaneo.

**6. `one2code` può scrivere fuori dalla directory di ripristino — alto.**  
[one2code.sh:56](/home/manzolo/Workspaces/BashCollection/dev-tools/code2one/one2code.sh:56) prende il percorso dal file di input; alle righe 73–74 lo usa senza confinamento. Un percorso con `../` può uscire da `restored_*`. Inoltre `.one2code_temp` è fisso e viene cancellato ricorsivamente.  
**Correzione:** rifiutare traversal e destinazioni che, dopo normalizzazione, escono dalla root; gestire i symlink; usare un temporaneo privato e una policy esplicita di sovrascrittura.

**7. Nomi e metadati reinterpretati come comandi tramite `eval` — alto.**  
Tre casi concreti:

- [vm-create-disk/format.sh:70](/home/manzolo/Workspaces/BashCollection/vm/vm-create-disk/format.sh:70): nome del disco concatenato senza quoting nella stringa eseguita.
- [manzolo-backup-home/backup.sh:116](/home/manzolo/Workspaces/BashCollection/backup/manzolo-backup-home/backup.sh:116): comando rsync ricostruito e passato a `eval`; `--link-dest` non è protetto come singolo argomento.
- [fs_btrfs.sh:131](/home/manzolo/Workspaces/BashCollection/disk/disk-cloner/manzolo-disk-clone/fs_btrfs.sh:131): label del filesystem inserita in una stringa shell.

**Correzione:** array di argomenti ed esecuzione diretta. Non basta aggiungere un altro livello di virgolette.

**8. Backup VM con collisioni e fallimenti non propagati — alto.**  
[backup-qemu-vms.sh:75](/home/manzolo/Workspaces/BashCollection/backup/backup-qemu-vms.sh:75) copia tutti i dischi nella stessa directory usando il basename: due VM con `disk.qcow2` si sovrascrivono. Gli errori e i checksum discordanti non producono un risultato finale affidabile; il riavvio è commentato alle righe 86–88.  
**Correzione:** directory per VM e identificatore del disco, staging prima della promozione, exit nonzero sui fallimenti; registrare quali VM erano accese e gestirne esplicitamente il ripristino.

**9. Updater Compose automatico con successo dichiarato anche dopo errori — alto operativo.**  
[update-docker-compose.sh:31](/home/manzolo/Workspaces/BashCollection/containers/update-docker-compose.sh:31) imposta la modalità automatica. Alle righe 144–151 esegue `down`, `rm`, `up`, prune e annuncia il completamento senza verificare ogni risultato.  
**Correzione:** controllo/piano come default, applicazione esplicita, propagazione degli errori, niente prune globale come effetto implicito dell’aggiornamento di uno stack.

**10. Download eseguito immediatamente — medio, concreto.**  
[ollama-claude.sh:278](/home/manzolo/Workspaces/BashCollection/dev-tools/ollama-tools/ollama-claude.sh:278) e [openrouter-claude.sh:309](/home/manzolo/Workspaces/BashCollection/dev-tools/ollama-tools/openrouter-claude.sh:309) fanno `curl … | bash`. Esiste una conferma: non è un’installazione silenziosa. Rimane l’esecuzione di contenuto remoto mutabile.  
**Correzione:** separare il provisioning dal launcher; se mantenuto, scaricare prima un artefatto identificato e verificato quando il fornitore offre un meccanismo adatto.

**6. Test e CI: cosa garantiscono davvero**

Risultati locali:

- **228/228** file superano `bash -n`.
- I **19 file mappati** superano `shellcheck -S warning -x`.
- Estendendo l’analisi a tutti i `.sh`, specificando Bash anche per i moduli: **775 diagnostiche in 94 file**. Non sono 775 bug distinti: 500 sono `SC2155`, 150 `SC2034`, e l’analisi isolata dei moduli genera anche segnalazioni contestuali.

La differenza nasce dal perimetro di [.github/workflows/ci.yml:31](/home/manzolo/Workspaces/BashCollection/.github/workflows/ci.yml:31), oltre che dai loader con `source=/dev/null` o import dinamici. Un entrypoint pulito non dimostra che siano puliti i suoi moduli.

| Suite | Copertura osservata | Limite |
|---|---|---|
| `tests/dmarc-report/test.sh:14` | Un XML sintetico; verifica organizzazione, IP e presenza di Pass/Fail | Non controlla approfonditamente conteggi, input malformati e formati compressi |
| `tests/email-domain-check/test.sh:11` | Interroga `example.com`; cerca titoli delle sezioni | Dipende dalla rete e non verifica la correttezza dell’interpretazione DNS |
| `tests/share-manager/test.sh:23` | `info` e `list`, controllando l’exit code | Nessuna asserzione sul contenuto; `status`, citato nel commento, non viene chiamato |
| `tests/firefox-session-recover/test.sh:12` | Help e due stringhe | Nessun ripristino |
| `tests/ssh-manager/test.sh:48` | Routing CLI, lookup, argomenti invalidi, propagazione dello status | Usa una copia del sorgente e override; non il wrapper installato |
| `tests/usb-boot-test/test.sh:69` | CLI, comando QEMU, immagini sintetiche, BIOS/UEFI/ISO, protezioni, errori | Non avvia QEMU |
| `tests/usb-boot-test/ui-test.sh:16` | Profili, configurazione, cancellazione dialoghi, preview | Usa moduli del repository |
| `.github/scripts/run-ollama-backend-tests.sh:51` | Mock backend e invocazioni di `ollama-claude`/`ollama-codex` | **Non esercita `openrouter-claude`**, nonostante il riferimento al “trio” in CLAUDE |

Sono fuori dalla matrice pacchetti, fra gli altri: disk-cloner, USB installer, vm-disk-manager, vm-create-disk, backup-qemu-vms, docker-manager, luks-manager e usb-inspector.

Il test VM da 1.019 righe non compensa questa lacuna: non è collegato alla CI e cerca un nome comando obsoleto.

Aggiungerei prima:

1. **Test negativi con comandi simulati:** se `umount`, `sgdisk`, `qemu-img` o rsync falliscono, nessuna operazione successiva e status nonzero.
2. **Proprietà delle risorse:** cleanup che lascia intatti NBD, mount e temporanei appartenenti ad altre istanze.
3. **Percorsi difficili:** spazi, apostrofi, metacaratteri, `../`, symlink; nessun dispositivo reale.
4. **Installazione manuale e `.deb`:** verifica dei file inclusi e caricamento dei moduli tramite entrambi i percorsi.
5. **Backup:** due dischi con stesso basename, errore di copia, verifica fallita, retention e stato precedente delle VM.

Solo successivamente test d’integrazione su immagini e device creati dentro una VM sacrificabile. Non su device dell’host di CI.

**7. Documentazione e installatore**

Il README principale è abbastanza aggiornato sui domini. La documentazione operativa e il packaging sono molto meno allineati.

**Script non documentati o poco visibili**

- `vm/test-vm-create-disk.sh`: nessuna menzione del basename nei Markdown esaminati, pur essendo installabile.
- Nel README principale mancano `dev-tools/raspbian/pi-boot.sh`, `vm/vm-helper.sh`, `vm/vm-try.sh` e il test precedente. I primi tre sono però menzionati altrove: non li classifico come totalmente privi di documentazione.
- `disk/disk-usage/build-package.sh` è un secondo percorso di build senza una collocazione chiara nel flusso principale.

**Documentazione di percorsi o comandi non più presenti**

| Documento | Riferimento problematico |
|---|---|
| [docs/DEPLOY_package.md:9](/home/manzolo/Workspaces/BashCollection/docs/DEPLOY_package.md:9) | Guida operativa a `./deploy-to-repo.sh`, assente |
| Stesso documento, riga 137 | Comando `mdeploy`, assente dalla mappa |
| [docs/SCRIPTS_METADATA.md:7](/home/manzolo/Workspaces/BashCollection/docs/SCRIPTS_METADATA.md:7) | Percorsi vecchi sotto `utils/`, `docker/`, `disk-cloner/` |
| [network/ssh-manager/README.md:26](/home/manzolo/Workspaces/BashCollection/network/ssh-manager/README.md:26) | Vecchio percorso `utils/ssh-manager/ssh-manager.sh` |
| [docs/PACKAGE_METADATA_QUICKSTART.md:108](/home/manzolo/Workspaces/BashCollection/docs/PACKAGE_METADATA_QUICKSTART.md:108) | Istruzione di entrare in `utils/ubuntu-repo`, assente |
| [docs/REMOVED_UBUNTU_REPO.md:25](/home/manzolo/Workspaces/BashCollection/docs/REMOVED_UBUNTU_REPO.md:25) | Dice che quella directory esiste ancora localmente; non in questo checkout |

I vecchi percorsi dei metadati riguardano disk-usage, server-monitor, docker-manager, systemd-manager, ssh-manager, update-docker-compose, usb-inspector, luks-manager, disk-cloner e Ventoy. Gli strumenti esistono ancora, **sono i percorsi a essere obsoleti**. I riferimenti nel changelog alla rimozione di ubuntu-repo, invece, possono essere legittimamente storici.

`docs/SCRIPTS_METADATA.md` contiene inoltre una sezione “To Be Added” per script che hanno già i metadati. Non è più un inventario affidabile.

**Difetti dell’installatore**

1. **Due cataloghi diversi.** L’installatore scopre file eseguibili ([riga 169](/home/manzolo/Workspaces/BashCollection/menage_scripts.sh:169)); la CI usa `.manzolomap`. Il risultato è 45 contro 19.
2. **Copia indiscriminata.** [Riga 653](/home/manzolo/Workspaces/BashCollection/menage_scripts.sh:653): copia tutte le directory di primo livello, incluse `.git`, `.github`, `tests`, `docs` e `packages`, poi applica `chmod -R 755`. Le esclusioni governano i link, non il payload copiato.
3. **Pacchetti troppo ampi.** [Riga 1402](/home/manzolo/Workspaces/BashCollection/menage_scripts.sh:1402): copia tutta la directory padre. Costruire `vm-create-disk` trascina il contenuto di `vm/`; costruire un comando in `containers/` include anche gli altri.
4. **Symlink manuali incompatibili con alcuni loader.** `share-manager.sh:14`, `ssh-manager.sh:30` e `network-viewer.sh:29` ricavano la directory da `BASH_SOURCE` senza risolvere il symlink. Installati in `/usr/local/bin`, cercano i moduli nel posto sbagliato. La CI prova wrapper `.deb`, quindi non intercetta questo percorso.
5. **Selezione ambigua in publish.** [Riga 988](/home/manzolo/Workspaces/BashCollection/menage_scripts.sh:988): una corrispondenza parziale nel percorso può vincere prima di quella esatta. `build`, invece, usa confronti esatti.
6. **Errore di build mascherato.** [Riga 1517](/home/manzolo/Workspaces/BashCollection/menage_scripts.sh:1517): `dpkg-deb | tee` viene controllato senza `pipefail`; quel ramo può leggere il successo di `tee`.
7. **Output macchina ricavato da output umano.** [.github/scripts/build-pkg.sh:34](/home/manzolo/Workspaces/BashCollection/.github/scripts/build-pkg.sh:34) deve togliere ANSI e riconoscere `✔ Built:`. Il manager non rispetta direttamente il contratto stdout descritto in CLAUDE.
8. **`list` non verifica l’installazione.** [Riga 804](/home/manzolo/Workspaces/BashCollection/menage_scripts.sh:804) elenca candidati del sorgente; il README a riga 60 lo descrive come elenco dei comandi installati.

**Morti, doppioni e candidati alla rimozione**

- **Builder obsoleto:** [disk/disk-usage/build-package.sh:89](/home/manzolo/Workspaces/BashCollection/disk/disk-usage/build-package.sh:89) copia soltanto il file principale, che oggi richiede moduli. Da eliminare dopo avere consolidato il builder centrale.
- **Test fuori posto e disallineato:** spostare e riparare `vm/test-vm-create-disk.sh`, non eliminarlo automaticamente.
- **Codice apparentemente scollegato:** `vm/vm-create-disk/validation.sh:3` definisce `validate_configuration`, ma non ho trovato chiamate nel repository; stesso problema per `check_privileges` a riga 147. Prima di cancellarli, collegare le validazioni utili al flusso reale.
- **Sovrapposizione funzionale:** `update-docker-compose` e `compose-stack-manager/update.sh` implementano entrambi aggiornamento e riavvio. Candidati a convergere, non equivalenti oggi.
- `code2one` e `one2code` sono complementari, non doppioni.
- `vm-helper` è un launcher, non automaticamente una copia di `vm-disk-manager`.

Non posso stabilire dal repository quali comandi siano inutilizzati dagli utenti. Non cancellerei prodotti sulla base della sola somiglianza del nome.

**8. Proposta di refactor**

Mantieni i sette domini. Rendi uniforme **l’unità distribuibile**, senza imporre moduli ai programmi piccoli.

```text
BashCollection/
├── catalog.tsv                  # comando, dominio, entrypoint, alias, payload
├── menage_scripts.sh            # shim compatibile
├── tools/
│   ├── manage-scripts.sh
│   ├── build-package.sh
│   └── publish-package.sh
├── lib/bashcollection/
│   ├── log.sh
│   ├── checks.sh
│   ├── confirm.sh
│   └── temp.sh
├── backup/
│   ├── backup-qemu-vms/
│   │   ├── main.sh
│   │   └── README.md
│   └── manzolo-backup-home/
│       ├── main.sh
│       ├── lib/
│       └── README.md
├── containers/                  # stessa convenzione
├── dev-tools/
├── disk/
├── network/
├── system/
├── vm/
├── tests/
│   ├── unit/
│   ├── cli/
│   ├── packaging/
│   └── integration/
├── docs/
│   ├── development.md
│   └── packaging.md
└── packages/                    # soli artefatti, ignorati
```

Non sposterei subito tutto nell’albero finale. Il catalogo deve prima saper descrivere i percorsi attuali: così separi la correzione del packaging dal trasloco.

**Convenzioni mirate ai difetti osservati**

- Un catalogo per installazione, build, documentazione e matrice CI; alias espliciti e lookup esatto.
- Moduli privati con import espliciti; niente scoperta ricorsiva di qualsiasi `.sh`.
- `--help` e `--version` prima di configurazione, root, dipendenze, log e TUI.
- Errori CLI con exit 2; errori operativi con exit nonzero; nessun successo dopo una verifica fallita.
- Logging su stderr; stdout riservato ai risultati consumabili.
- Comandi eseguiti tramite array, non stringhe da reinterpretare.
- `--yes` salta le domande, **non** i controlli di sicurezza.
- `--dry-run` con contratto documentato e verificato.
- I moduli non cambiano autonomamente shell options, trap e descrittori globali.
- Cleanup per risorse possedute, idempotente e in ordine inverso.
- Inglese per CLI e commenti nuovi; traduzione dei vecchi commenti solo quando si interviene sul codice.

Conserverei gli header `PKG_*`, già presenti in tutti i 45 entrypoint, invece di introdurre immediatamente un altro formato:

```bash
#!/usr/bin/env bash
# PKG_NAME: vm-create-disk
# PKG_VERSION: 2.0.1
# PKG_DESCRIPTION: Create partitioned virtual disk images
# PKG_DEPENDS: ...
#
# Usage: vm-create-disk [options] ...
# Privileges: sudo only for device attachment and formatting
# Writes: selected image and devices acquired by this invocation
# Exit: 0 success; 1 operation failed; 2 invalid arguments
```

La versione pubblica deve derivare da quell’unica fonte. L’header deve descrivere dipendenze e privilegi effettivi, non caratteristiche promesse.

**Installazione proposta**

Il catalogo determina esattamente il payload. La build produce un `.deb` senza root e stampa soltanto il percorso su stdout. Per i pacchetti userei wrapper in `/usr/bin` e codice privato in `/usr/lib/bashcollection/<tool>/`; l’installazione manuale usa il prefisso `/usr/local` e una directory di staging configurabile.

La piccola libreria comune può inizialmente essere inclusa nei singoli payload durante la build: una sola sorgente nel repository, senza imporre subito un nuovo pacchetto runtime condiviso. La pubblicazione resta un’azione separata dalla build.

**Piano a sessioni**

Ogni riga è una sessione circoscritta; le tappe “per comando” vanno ripetute separatamente.

| Ordine | Intervento | Verifica di completamento |
|---:|---|---|
| 1 | Correggere cleanup NBD di `vm-disk-manager` | Con comandi simulati, un secondo NBD attivo e i suoi processi non vengono mai toccati |
| 2 | Disabilitare temporaneamente il resize GPT insicuro e correggere propagazione errori | Nessuna modifica alla tabella dopo errore; niente falso successo della gauge |
| 3 | Rendere sequenziale e verificato l’USB installer | Fallimento simulato di smontaggio/partizionamento impedisce tutti i `mkfs` successivi |
| 4 | Sostituire temporanei del cleaner | Due istanze isolate; file preesistenti e symlink esterni intatti |
| 5 | Confinare `one2code` | Input con `../` e symlink non scrive fuori dalla destinazione; contenuti normali ripristinati |
| 6 | Rimuovere `eval`, un comando per sessione, iniziando da vm-create-disk | Argomenti con spazi/apostrofi restano singoli; nessun testo del percorso viene eseguito |
| 7 | Riparare backup-qemu-vms | Due VM con basename uguali conservano entrambi i dischi; errori producono exit nonzero |
| 8 | Introdurre catalogo completo sui percorsi attuali | I 45 candidati sono classificati; il test VM è escluso dai prodotti; alias senza collisioni |
| 9 | Correggere payload e wrapper usando un pacchetto pilota | Manifest del pacchetto contiene solo file autorizzati; esecuzione tramite wrapper e installazione manuale trova i moduli |
| 10 | Separare build da publish e rendere stdout stabile | Build fallita → exit nonzero; build riuscita → una sola riga con percorso; niente parsing di emoji |
| 11 | Estendere lint ai moduli e predisporre test CLI senza effetti | Baseline esplicita dei warning; nuovi warning bloccati; help non scrive né invoca sudo |
| 12 | Estrarre libreria locale Ollama | Test backend esistenti invariati; aggiunta copertura specifica OpenRouter |
| 13 | Migrare un piccolo strumento alla struttura finale | Stesso nome, stessi alias, stessi argomenti; confronto payload prima/dopo |
| 14 | Aggiornare documentazione e rimuovere percorsi obsoleti | Tutti i percorsi locali documentati risolvono; catalogo e indice README concordano |

La riattivazione del resize GPT richiede una sessione successiva dedicata a immagini sintetiche con layout diversi e verifica di settore iniziale, GUID, tipo e filesystem.

**Cosa non rifare**

- Non cambiare ancora i sette domini.
- Non riscrivere tutto in Python.
- Non spezzare ogni monolite per raggiungere una soglia arbitraria di righe.
- Non aggiungere `set -euo pipefail` ovunque senza verificare i flussi.
- Non sostituire tutti i dialoghi con un framework unico.
- Non uniformare banner, emoji e commenti prima delle garanzie operative.
- Non buttare i test di usb-boot-test: sono il modello interno più utile da estendere.

**Cosa cancellare, dopo la sostituzione**

Il builder standalone di disk-usage; la guida operativa a `deploy-to-repo.sh` oppure il suo contenuto ormai falso; l’inventario manuale obsoleto `SCRIPTS_METADATA.md`, sostituendolo con dati generati. Per le note sull’estrazione di ubuntu-repo basta una pagina storica chiaramente separata dalle istruzioni attuali. I 151 `.deb` sono artefatti locali: non li classifico come sorgenti morti né ne propongo la cancellazione indiscriminata.

**9. Le tre cose da fare domani mattina**

1. **Impedire al cleanup di toccare NBD altrui e sospendere il resize GPT insicuro.** Sono rischi immediati, non questioni estetiche.
2. **Mettere sotto test i fallimenti dell’USB installer e dei backup.** Un comando fallito deve fermare il flusso e arrivare fino all’exit code.
3. **Creare il catalogo esplicito dei comandi e dei relativi file.** È il punto di partenza per far coincidere installatore, pacchetti, CI e documentazione.

Non ho verificato esecuzioni reali, contenuto dei `.deb`, disponibilità del repository APT o risultati remoti della CI. Le conclusioni sul comportamento derivano dal codice e dai controlli statici; nessun test di sicurezza distruttivo è stato eseguito.