<div align="center">

<img src="immagini/copertina.png" alt="Export Final Cut" width="100%">

# 🎬 Export Final Cut

**L'avanzamento degli export di Final Cut Pro nella barra dei menu del Mac: percentuale, tempo che manca, coda ed errori.**

![Versione](https://img.shields.io/badge/versione-1.6-0D8C9E)
![macOS](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-AppKit-F05138?logo=swift&logoColor=white)
![Final Cut Pro](https://img.shields.io/badge/Final%20Cut%20Pro-in%20italiano-8A2BE2)
![Dipendenze](https://img.shields.io/badge/dipendenze-nessuna-2ea44f)
![Lingua](https://img.shields.io/badge/lingua-italiano-009246)

[Cosa fa](#-cosa-fa) · [Come si legge](#-come-si-legge) · [Installazione](#-installazione) · [Come funziona](#%EF%B8%8F-come-funziona) · [Novità](#-novità) · [I prompt usati](#-i-prompt-che-lhanno-creato)

</div>

---

## ✨ Cosa fa

| | |
|---|---|
| 🎬 **Export in corso** | Percentuale e tempo che manca. L'icona c'è solo quando Final Cut esporta, e per un minuto dopo la fine. |
| 🪟 **Sempre visibile** | Se chiudi la finestra delle attività, l'app la riapre e la tiene nel Dock. Se non può, continua con una stima. |
| 📚 **Coda** | Con più export mostra sopra quello in corso (`1/2 · 90%`) e sotto il totale (`45% · ~8 min`). |
| ⚠️ **Errori** | Triangolo rosso se un export non riesce, giallo se è fermo da 5 minuti o interrotto. Il motivo è nel menu. |
| 👁️ **Guardia** | Avvisa se un export si blocca o se lo spazio sul disco non basta per finire la coda. Con tanti errori di fila manda tre avvisi e un riepilogo. |
| 📱 **Avvisi sull'iPhone** | Se li attivi dal menu, arrivano con un promemoria di iCloud (macOS 14+). |
| 📂 **Apri la cartella** | Un clic sul nome dell'export apre la cartella del video. |
| 🪶 **Leggero** | A riposo un controllo ogni 5 secondi. |
| 🔁 **Sempre pronto** | Si riapre da solo all'accensione del Mac; si spegne dal menu. |

> [!NOTE]
> Funziona con **Final Cut Pro in italiano**: legge i testi della sua finestra. Non modifica niente in Final Cut né nei progetti.

---

## 👀 Come si legge

<img src="immagini/stati.png" alt="Tutti gli stati dell'icona" width="100%">

| Nella barra | Significato |
|---|---|
| `38%` e sotto `~6 min` | Un solo export: percentuale e tempo che manca |
| `1/2 · 35%` e sotto `17% · ~14 min` | Il primo di due export, e sotto il totale della coda |
| ✓ verde | Finito; con più export c'è anche il numero |
| ⚠️ giallo | Fermo da 5 minuti, o interrotto senza creare il video |
| ⚠️ rosso | Un export non è riuscito: resta finché apri il menu |
| `permesso` e i GB scritti | Manca il permesso di **Apri Attività**: clicca l'icona e scegli **Dai il permesso**. Serve una volta sola |
| `…` e i GB scritti | L'export è appena partito e la percentuale non si legge ancora |

> [!TIP]
> Percentuale e tempo arrivano dalla finestra **Attività in background** di Final Cut: durante gli export la trovi ridotta nel Dock. Lasciala lì.

---

## 📦 Installazione

**Serve:** macOS 13 o più recente e gli strumenti per sviluppatori di Apple.

```bash
xcode-select --install          # solo la prima volta, se non li hai
git clone https://github.com/fabiopatimo02/export-final-cut.git
cd export-final-cut
./installa.sh
```

L'installazione crea in `~/Applications` quattro app:
1. **Export Final Cut**, l'icona nella barra dei menu;
2. **Lettore Export**, che legge la finestra di Final Cut;
3. **Apri Attività**, che riapre quella finestra se è chiusa;
4. **Avviso Telefono**, che manda gli avvisi sull'iPhone.

> [!TIP]
> Al primo export consenti **Lettore Export** e **Apri Attività** in *Impostazioni di Sistema → Privacy e sicurezza → Accessibilità*: senza, la percentuale non si vede.

**Toglierlo:** `./disinstalla.sh` (sposta tutto nel Cestino).

---

## ⚙️ Come funziona

```mermaid
flowchart LR
    A[Final Cut Pro] -- file video in scrittura --> B[Export Final Cut<br>barra dei menu]
    B -- solo durante un export --> C[Lettore Export]
    C -- Accessibilità --> D[finestra Attività in background]
    D -- percentuali e coda --> B
    B -- se la finestra è chiusa --> H[Apri Attività] -- Accessibilità --> D
    B -- fine, errori, blocchi --> E[Notifiche del Mac]
    B -- se attivo --> F[Avviso Telefono] -- promemoria iCloud --> G[iPhone]
```

| File | Cosa fa |
|---|---|
| [`sorgenti/app/main.swift`](sorgenti/app/main.swift) | L'app nella barra dei menu: riconosce gli export, calcola il tempo, disegna l'icona e controlla errori e spazio. |
| [`sorgenti/lettore/main.swift`](sorgenti/lettore/main.swift) | Legge la finestra di Final Cut e si chiude. È separata perché il permesso Accessibilità resti valido quando l'app viene aggiornata. |
| [`sorgenti/apri/main.swift`](sorgenti/apri/main.swift) | Riapre la finestra delle attività e la riduce nel Dock. |
| [`sorgenti/avviso/main.swift`](sorgenti/avviso/main.swift) | Crea il promemoria che suona sull'iPhone. |

**Prove senza Final Cut:**

```bash
APP="$HOME/Applications/Export Final Cut.app/Contents/MacOS/ExportFC"
"$APP" --demo                          # fa vedere tutti i casi nella barra
"$APP" --prova-errori "$(mktemp -d)"   # simula errori, blocchi e coda
```

Se c'è anche il [Semaforo di Claude](https://github.com/fabiopatimo02/semaforo-claude), gli avvisi li mostra lui.

---

## 🆕 Novità

| Versione | Data | Cosa è arrivato |
|---|---|---|
| **1.6** | 23/12/2026 | Quando lo spazio accanto alla tacca sta per finire restano solo ciak, triangolo e percentuale |
| **1.5** | 22/12/2026 | Mai più icona vuota: se manca il permesso lo dice, con un tasto che apre la pagina giusta, e intanto mostra quanto video è già scritto |
| **1.4** | 22/12/2026 | Percentuale e tempo sempre visibili: se la finestra di Final Cut è chiusa si riapre da sola nel Dock, senza portarti via da quello che fai |
| **1.3** | 22/12/2026 | Riconosce anche gli export scritti direttamente nel file finale; segnala i file rimasti incompleti; notifiche del Mac anche senza il Semaforo |
| **1.2** | 20/12/2026 | Guardia: export bloccati, spazio insufficiente per la coda, errori in serie |
| **1.1** | 19/12/2026 | Triangolo di pericolo per errori e interruzioni, avvisi sull'iPhone, tutto su due righe |
| **1.0** | 19/12/2026 | Percentuale, tempo che manca e coda degli export |

---

## 💬 I prompt che l'hanno creato

Il progetto è nato chiedendo le cose a Claude, una alla volta. Questi sono i messaggi principali, in ordine:

<details>
<summary><b>Mostra i 10 prompt</b></summary>

1. riesci a creare una status bar per final cut pro quando esporto un video? che indica percentuale e quanto tempo ci mette?
2. mettici accanto l'icona stilizzata di final cut così so che è per final cut. Quando sono più export messi insieme alterna tra percentuale totale e avanzamento per elemento con accanto la percentuale (per es. 4 su 10 - 66%)
3. mostrami sia il processo in corso (se ci sono più cose in fase di export) sia il processo totale con il tempo rimanente
4. usa l'icona di final cut pro stilizzata senza colori
5. per salvare spazio, nell'icona dell'export usa "1/2" anzichè mettere su
6. quando c'è un errore in fase di export creami un simbolo di pericolo
7. fammi una demo dell'export di final cut
8. fai in modo che la guardia controlli anche gli export pesanti e molteplici perché potrebbe succedere che magari o si impalli o che ci siano errori
9. L'icona di final cut non funziona sempre
10. quando esporto un video, perché poi mi scompare la percentuale, il tempo rimanente accanto all'icona di Final Cut? Io vorrei vedere questi dati sempre

</details>

> [!IMPORTANT]
> Legge la finestra di Final Cut Pro, che può cambiare con gli aggiornamenti: se qualcosa smette di funzionare, chiedi a Claude di sistemarlo. Progetto indipendente, non collegato ad Apple.

---

<div align="center">
<sub>Fatto su un Mac, in italiano, con Claude Code. Licenza MIT.</sub>
</div>
