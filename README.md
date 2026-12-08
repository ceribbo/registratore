# Registratore

App open source per macOS che registra le tue call: cattura insieme il microfono e l'audio del Mac (Zoom, Teams, Meet, WhatsApp, ecc.), crea un unico file audio e, se vuoi, trascrive la conversazione separando "Io" e "Altri".

- Gratuita, nessun account.
- Tutto resta sul tuo Mac: niente server, niente statistiche d'uso. Anche la trascrizione avviene in locale, con [Whisper](https://github.com/openai/whisper).
- Nel Dock e nella barra dei menu.

> **Prima di usarla leggi [Uso responsabile](#uso-responsabile).**

## Requisiti

- macOS 14 (Sonoma) o successivo
- Xcode Command Line Tools: `xcode-select --install`
- Per la trascrizione: un Mac con chip Apple (M1 o successivo) e da 490 MB a 3,1 GB liberi, secondo il modello scelto. Su un Mac Intel funziona, ma è molto più lenta.

## Installazione

L'app si installa compilandola dal codice sorgente: non è distribuita già pronta perché non è firmata con un certificato Apple Developer.

```bash
git clone https://github.com/ceribbo/registratore.git
cd registratore
./crea-certificato.sh   # una volta sola, vedi sotto
./build.sh
cp -R "Registratore.app" /Applications/
open "/Applications/Registratore.app"
```

`crea-certificato.sh` crea nel tuo portachiavi un certificato personale ("Registratore Firma Locale") usato per firmare l'app. Senza, l'app viene firmata in modo provvisorio e macOS richiede di nuovo i permessi a ogni ricompilazione. Puoi rimuoverlo quando vuoi da Accesso Portachiavi.

Per aggiornare: `git pull`, poi di nuovo `./build.sh` e la copia in Applicazioni.

## Primo avvio: permessi

Al primo avvio l'app mostra un avviso sull'uso responsabile. Al primo "Avvia registrazione" macOS chiede:

1. **Microfono**: consenti.
2. **Registrazione schermo e audio di sistema**: abilita "Registratore" in Impostazioni di Sistema > Privacy e sicurezza, poi chiudi e riapri l'app. Serve solo per l'audio: il video non viene registrato.
3. **Cartella Documenti**: consenti.

Se dopo una ricompilazione i permessi sembrano già dati ma l'app continua a chiederli, azzerali e concedili di nuovo:

```bash
tccutil reset All studio.micelio.registratore
```

## Uso

Dalla finestra o dall'icona nella barra dei menu: "Avvia registrazione" e "Ferma". Durante la registrazione l'icona nel Dock mostra "REC".

In `Documenti/Registratore/<data ora>/` trovi:

| File | Contenuto |
|---|---|
| `registrazione.m4a` | mix di microfono e audio del Mac |
| `trascrizione.txt` | dialogo con orari, "Io" e "Altri" (se la trascrizione è attiva) |

Prima del mix voce e call vengono portate automaticamente allo stesso volume, così la tua voce non risulta più bassa degli altri.

Le tracce separate servono solo durante l'elaborazione e vengono eliminate. Restano (`voce.m4a`, `call.m4a`) solo se il mix non riesce, per non perdere l'audio.

### Trascrivere un file già registrato

Con "Trascrivi un file..." scegli un audio o un video che hai già (m4a, mp3, wav, aiff, mp4, mov...): per esempio la registrazione di una riunione Zoom o Teams, o un memo vocale. La trascrizione viene salvata accanto al file come `<nome file> - trascrizione.txt`. Se quella cartella non è scrivibile, finisce in `Documenti/Registratore`.

Un file è un'unica traccia, quindi le voci non vengono separate in "Io" e "Altri": il testo è diviso in paragrafi con gli orari, a ogni pausa.

### Fonti

- **Microfono**: attivalo o disattivalo e scegli il dispositivo (predefinito, microfono del Mac, AirPods, USB, ecc.).
- **Migliora la voce** (attivo di default): applica al microfono l'elaborazione vocale di macOS, la stessa delle app di videochiamata (volume automatico, riduzione del rumore e dell'eco). Funziona con il microfono predefinito di sistema.
- **Audio del Mac**: attivalo o disattivalo e scegli se registrare tutte le app o solo quella della call, così notifiche e musica restano fuori.

### Trascrizione

La trascrizione usa Whisper (tramite [WhisperKit](https://github.com/argmaxinc/WhisperKit)) e avviene interamente sul Mac. Microfono e audio del Mac vengono trascritti separatamente, poi uniti in un dialogo con orari.

Puoi scegliere il modello dal menu "Modello":

| Modello | Spazio | Quando sceglierlo |
|---|---|---|
| Leggero (Whisper small) | 490 MB | Mac con poca memoria o poco spazio; sbaglia più spesso nomi e parole difficili |
| **Consigliato** (Whisper large-v3 turbo) | 630 MB | ottima precisione in italiano, veloce |
| Massima precisione (Whisper large-v3) | 3,1 GB | quando conta ogni parola; più lento e usa più memoria |

I modelli già scaricati hanno il segno ✓.

- **Primo uso**: ogni modello va scaricato una volta sola. Puoi farlo subito con "Scarica modello"; altrimenti viene scaricato alla prima trascrizione. Dopo il download il modello viene adattato al tuo Mac: la prima volta servono alcuni minuti.
- **Poi funziona offline**: internet non serve più.
- I modelli si trovano in `~/Library/Application Support/Registratore/Modelli`. Per liberare spazio scegli il modello e premi "Elimina": verrà riscaricato se ti servirà di nuovo.
- Durante la trascrizione l'app usa più memoria (circa 1 GB con il modello consigliato, di più con "Massima precisione"), che viene liberata alla fine.

### Lingue

L'interfaccia è in italiano. La trascrizione supporta italiano e inglese.

### Consigli

- Usa le cuffie: con le casse il microfono riprende anche la voce degli altri, che compare due volte.
- Con "Tutte le app" viene registrato tutto l'audio del Mac: per evitarlo scegli solo l'app della call.
- La trascrizione di una call lunga può richiedere alcuni minuti.
- Il download del modello pesa: avvialo prima di una call, non durante, per non rallentare la connessione.

## Uso responsabile

Registrare conversazioni è soggetto a regole che cambiano da Paese a Paese. In alcuni ordinamenti si può registrare una conversazione a cui si partecipa; in altri (per esempio diversi Stati degli USA) serve il consenso di tutti i partecipanti. Anche dove la registrazione è permessa, diffonderla o usarla oltre i propri scopi legittimi può violare la privacy altrui (per esempio il GDPR nell'Unione Europea).

Usando questo software:

- sei l'unico responsabile delle registrazioni che fai e di come le usi;
- ti impegni a rispettare le leggi applicabili, a informare gli altri partecipanti e a ottenerne il consenso quando richiesto;
- non registri conversazioni a cui non partecipi.

Gli autori non forniscono consulenza legale e non sono responsabili dell'uso che viene fatto del software.

## Privacy

- Registrazioni e trascrizioni vengono salvate solo sul tuo Mac, in `Documenti/Registratore`.
- L'app non invia dati agli autori né a terzi e non raccoglie statistiche d'uso.
- La trascrizione avviene in locale con Whisper: l'audio non lascia mai il Mac. L'unica connessione è il download del modello da [Hugging Face](https://huggingface.co/argmaxinc/whisperkit-coreml), la prima volta.

## Licenza

[MIT](LICENSE): il software è fornito "così com'è", senza garanzie di alcun tipo.

Usa [WhisperKit](https://github.com/argmaxinc/WhisperKit) (MIT) e i modelli [Whisper](https://github.com/openai/whisper) di OpenAI (MIT).
