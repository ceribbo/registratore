import Foundation
import AVFoundation
import WhisperKit

/// Trascrizione con Whisper in locale (WhisperKit, Core ML).
/// Internet serve solo per scaricare il modello la prima volta: poi tutto avviene sul Mac.
enum Transcriber {
    struct Word {
        let time: Double
        let text: String
        let speaker: String
    }

    /// Trascrive separatamente microfono ("Io") e audio di sistema ("Altri"),
    /// poi unisce le parole per tempo in un dialogo.
    static func transcribeConversation(tracks: [Track],
                                       locale: String,
                                       model: String,
                                       onStatus: @escaping @Sendable (String) -> Void) async throws -> String {
        try await run(tracks: tracks, title: "Trascrizione del \(dateText(locale))",
                      locale: locale, model: model, onStatus: onStatus)
    }

    /// Trascrive un file audio o video già esistente. Essendo un'unica traccia,
    /// le voci non vengono separate: il testo è diviso in paragrafi sulle pause.
    static func transcribeFile(_ url: URL,
                               locale: String,
                               model: String,
                               onStatus: @escaping @Sendable (String) -> Void) async throws -> String {
        onStatus("Leggo il file...")
        let (audio, temporary) = try await readableAudio(url)
        defer { if temporary { try? FileManager.default.removeItem(at: audio) } }
        return try await run(tracks: [Track(url: audio, offset: 0, speaker: "")],
                             title: "Trascrizione di \"\(url.lastPathComponent)\" (\(dateText(locale)))",
                             locale: locale, model: model, onStatus: onStatus)
    }

    /// I file che AVAudioFile non apre (es. video mp4/mov di Zoom o Teams) vengono
    /// convertiti in un m4a temporaneo con la sola traccia audio.
    private static func readableAudio(_ url: URL) async throws -> (URL, Bool) {
        if (try? AVAudioFile(forReading: url)) != nil { return (url, false) }

        let asset = AVURLAsset(url: url)
        guard (try? await asset.loadTracks(withMediaType: .audio).first) != nil,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw TranscriberError.unreadable
        }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("registratore-\(UUID().uuidString).m4a")
        export.outputURL = output
        export.outputFileType = .m4a
        await export.export()
        guard export.status == .completed else { throw export.error ?? TranscriberError.unreadable }
        return (output, true)
    }

    private static func run(tracks: [Track],
                            title: String,
                            locale: String,
                            model: String,
                            onStatus: @escaping @Sendable (String) -> Void) async throws -> String {
        let kit = try await WhisperModel.shared.load(model, onStatus: onStatus)
        do {
            let text = try await transcribe(tracks: tracks, title: title, locale: locale,
                                            kit: kit, onStatus: onStatus)
            await WhisperModel.shared.unload()
            return text
        } catch {
            await WhisperModel.shared.unload()
            throw error
        }
    }

    private static func transcribe(tracks: [Track],
                                   title: String,
                                   locale: String,
                                   kit: WhisperKit,
                                   onStatus: @escaping @Sendable (String) -> Void) async throws -> String {
        let language = String(locale.prefix(2))
        // Niente chunkingStrategy .vad di WhisperKit: con pause lunghe scarta interi blocchi.
        // I silenzi li togliamo noi con speechRegions().
        let options = DecodingOptions(language: language,
                                      usePrefillPrompt: true,
                                      detectLanguage: false,
                                      skipSpecialTokens: true,
                                      wordTimestamps: true)

        var words: [Word] = []
        var notes: [String] = []
        for (index, track) in tracks.enumerated() {
            let label = tracks.count > 1
                ? "Trascrivo \"\(track.speaker)\" (\(index + 1) di \(tracks.count))"
                : "Trascrivo"
            onStatus(label + "...")
            do {
                let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: track.url.path)
                let regions = speechRegions(samples)
                for (n, region) in regions.enumerated() {
                    if regions.count > 1 {
                        onStatus("\(label): \(n * 100 / regions.count)%")
                    }
                    let chunk = Array(samples[region])
                    let results = try await kit.transcribe(audioArray: chunk, decodeOptions: options)
                    let offset = track.offset + Double(region.lowerBound) / Double(WhisperKit.sampleRate)
                    words += extractWords(results, samples: chunk).map {
                        Word(time: $0.time + offset, text: $0.text, speaker: track.speaker)
                    }
                }
            } catch {
                notes.append("Traccia \"\(track.speaker)\" non trascritta: \(error.localizedDescription)")
            }
        }
        if words.isEmpty, notes.count == tracks.count, let first = notes.first {
            throw TranscriberError.failed(first)
        }

        var output = title + "\n"
        for note in notes { output += "Nota: \(note)\n" }
        output += "\n"
        output += words.isEmpty ? "(nessun parlato riconosciuto)\n" : format(words) + "\n"
        return output
    }

    static func dateText(_ locale: String) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        formatter.locale = Locale(identifier: locale)
        return formatter.string(from: Date())
    }

    /// Parole con il loro orario; scarta i segmenti che Whisper "inventa" sul silenzio.
    /// Il testo mantiene lo spazio iniziale di Whisper, così "l'invito" ed "e-mail" restano attaccati.
    static func extractWords(_ results: [TranscriptionResult], samples: [Float]) -> [(time: Double, text: String)] {
        var out: [(time: Double, text: String)] = []
        for segment in results.flatMap(\.segments) {
            if isHallucination(segment.text) || isSilent(samples, from: segment.start, to: segment.end) {
                continue
            }
            if let timed = segment.words, !timed.isEmpty {
                for word in timed {
                    let trimmed = word.word.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, !trimmed.hasPrefix("<|") {
                        out.append((Double(word.start), word.word))
                    }
                }
            } else {
                let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { out.append((Double(segment.start), " " + text)) }
            }
        }
        return out
    }

    /// Volume (RMS) sotto il quale c'è solo rumore di fondo: circa -46 dBFS.
    static let silenceThreshold: Float = 0.005

    /// Tratti in cui qualcuno parla, separati dai silenzi lunghi (indici dei campioni).
    /// Whisper legge l'audio a finestre di 30 secondi: se una finestra contiene un lungo
    /// silenzio tende a inventare frasi ("Grazie a tutti.") e a saltare il parlato che segue.
    /// Le pause brevi restano dentro lo stesso tratto, così le frasi non vengono spezzate.
    static func speechRegions(_ samples: [Float]) -> [Range<Int>] {
        let frame = WhisperKit.sampleRate / 10           // 100 ms
        let maxGap = 40                                  // pause fino a 4 s restano nel tratto
        let padding = 5                                  // 0,5 s di margine prima e dopo
        let frames = (samples.count + frame - 1) / frame
        guard frames > 0 else { return [] }

        var regions: [(start: Int, end: Int)] = []       // in frame, end escluso
        for f in 0..<frames {
            let lower = f * frame
            let upper = min(samples.count, lower + frame)
            var sum: Float = 0
            for i in lower..<upper { sum += samples[i] * samples[i] }
            guard (sum / Float(upper - lower)).squareRoot() > silenceThreshold else { continue }
            if let last = regions.last, f - last.end <= maxGap {
                regions[regions.count - 1].end = f + 1
            } else {
                regions.append((f, f + 1))
            }
        }
        return regions
            .filter { $0.end - $0.start >= 3 }            // scarta clic e rumori < 0,3 s
            .map { region in
                let lower = max(0, (region.start - padding) * frame)
                let upper = min(samples.count, (region.end + padding) * frame)
                return lower..<upper
            }
    }

    /// Vero se nel tratto non c'è audio udibile: Whisper a volte "sente" frasi
    /// (es. "Grazie.") nel silenzio, con alta confidenza, quindi serve misurare il volume reale.
    static func isSilent(_ samples: [Float], from start: Float, to end: Float) -> Bool {
        let rate = Float(WhisperKit.sampleRate)
        let lower = max(0, Int(start * rate))
        let upper = min(samples.count, Int(end * rate))
        guard upper > lower else { return true }
        let window = Int(rate / 10)          // finestre da 100 ms
        var index = lower
        while index < upper {
            let next = min(upper, index + window)
            var sum: Float = 0
            for i in index..<next { sum += samples[i] * samples[i] }
            if (sum / Float(next - index)).squareRoot() > silenceThreshold { return false }
            index = next
        }
        return true
    }

    /// Frasi tipiche che Whisper genera su tracce mute (es. microfono silenzioso durante la call).
    static func isHallucination(_ text: String) -> Bool {
        let t = text.lowercased()
        let markers = ["amara.org", "qtss", "sottotitoli creati", "sottotitoli a cura",
                       "sottotitoli e revisione", "subtitles by", "thanks for watching"]
        return markers.contains { t.contains($0) }
    }

    static func format(_ words: [Word]) -> String {
        let sorted = words.sorted { $0.time < $1.time }
        var lines: [String] = []
        var speaker: String?
        var start = 0.0
        var last = 0.0
        var buffer: [String] = []

        func flush() {
            let text = buffer.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if let speaker, !text.isEmpty {
                let label = speaker.isEmpty ? "" : "\(speaker): "
                lines.append("[\(timestamp(start))] \(label)\(text)")
            }
            buffer = []
        }

        for word in sorted {
            if word.speaker != speaker || word.time - last > 2.5 {
                flush()
                speaker = word.speaker
                start = word.time
            }
            buffer.append(word.text)
            last = word.time
        }
        flush()
        return lines.joined(separator: "\n\n")
    }

    static func timestamp(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
}

enum TranscriberError: LocalizedError {
    case download(String)
    case failed(String)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .download(let detail):
            return "Download del modello di trascrizione non riuscito. Serve internet solo la prima volta: controlla la connessione e riprova. (\(detail))"
        case .failed(let detail):
            return detail
        case .unreadable:
            return "Il file non contiene audio leggibile. Prova con m4a, mp3, wav, aiff o un video mp4/mov."
        }
    }
}

/// Un modello Whisper tra cui scegliere.
struct WhisperModelOption: Identifiable, Hashable {
    let id: String      // nome della variante su argmaxinc/whisperkit-coreml
    let title: String
    let size: String
    let note: String
}

/// Gestisce download, caricamento, rilascio ed eliminazione dei modelli Whisper.
/// È un actor così il pulsante "Scarica" e la fine di una registrazione non scaricano lo stesso modello due volte.
actor WhisperModel {
    static let shared = WhisperModel()

    /// Tutti supportati dai Mac con chip Apple, M1 compreso.
    nonisolated static let options: [WhisperModelOption] = [
        WhisperModelOption(id: "openai_whisper-small",
                           title: "Leggero", size: "490 MB",
                           note: "Più veloce e leggero, ma sbaglia più spesso nomi e parole difficili."),
        WhisperModelOption(id: "openai_whisper-large-v3-v20240930_626MB",
                           title: "Consigliato", size: "630 MB",
                           note: "Whisper large-v3 turbo: ottima precisione in italiano, veloce."),
        WhisperModelOption(id: "openai_whisper-large-v3",
                           title: "Massima precisione", size: "3,1 GB",
                           note: "Whisper large-v3 completo: il più preciso, ma più lento e usa più memoria."),
    ]
    nonisolated static let defaultID = "openai_whisper-large-v3-v20240930_626MB"

    nonisolated static func option(_ id: String) -> WhisperModelOption {
        options.first { $0.id == id } ?? options.first { $0.id == defaultID }!
    }

    /// Application Support/Registratore/Modelli: modelli e tokenizer, fuori da Documenti.
    nonisolated static let folder: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Registratore/Modelli", isDirectory: true)

    private static func pathKey(_ id: String) -> String { "whisperModelPath.\(id)" }

    private var installing: [String: Task<URL, Error>] = [:]
    private var kit: WhisperKit?
    private var kitModel: String?

    /// Cartella del modello già scaricato e preparato, se presente e completo.
    nonisolated static func installedFolder(_ id: String) -> URL? {
        guard let path = UserDefaults.standard.string(forKey: pathKey(id)) else { return nil }
        let url = URL(fileURLWithPath: path)
        let required = ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
        let fm = FileManager.default
        return required.allSatisfy { fm.fileExists(atPath: url.appendingPathComponent($0).path) } ? url : nil
    }

    nonisolated static func isInstalled(_ id: String) -> Bool { installedFolder(id) != nil }

    /// Scarica il modello (una sola volta) e lo prepara per questo Mac.
    @discardableResult
    func install(_ id: String, onStatus: @escaping @Sendable (String) -> Void) async throws -> URL {
        if let folder = Self.installedFolder(id) { return folder }
        let task: Task<URL, Error>
        if let running = installing[id] {
            task = running
        } else {
            task = Task { try await Self.downloadAndPrepare(id, onStatus: onStatus) }
            installing[id] = task
        }
        do {
            let folder = try await task.value
            if installing[id] == task { installing[id] = nil }
            return folder
        } catch {
            if installing[id] == task { installing[id] = nil }
            throw error
        }
    }

    /// Carica il modello in memoria (scaricandolo prima, se manca).
    func load(_ id: String, onStatus: @escaping @Sendable (String) -> Void) async throws -> WhisperKit {
        if let kit, kitModel == id { return kit }
        await unload()
        let folder = try await install(id, onStatus: onStatus)
        onStatus("Carico il modello di trascrizione...")
        let loaded = try await WhisperKit(Self.config(folder: folder))
        kit = loaded
        kitModel = id
        return loaded
    }

    /// Libera la memoria dopo la trascrizione.
    func unload() async {
        await kit?.unloadModels()
        kit = nil
        kitModel = nil
    }

    /// Cancella dal disco un modello scaricato (non se è in uso o in download).
    func delete(_ id: String) throws {
        guard installing[id] == nil, kitModel != id else { return }
        if let folder = Self.installedFolder(id) {
            try FileManager.default.removeItem(at: folder)
        }
        UserDefaults.standard.removeObject(forKey: Self.pathKey(id))
    }

    private static func config(folder: URL) -> WhisperKitConfig {
        WhisperKitConfig(modelFolder: folder.path,
                         tokenizerFolder: Self.folder,
                         verbose: false,
                         logLevel: .error,
                         prewarm: true,
                         load: true,
                         download: false)
    }

    private static func downloadAndPrepare(_ id: String,
                                           onStatus: @escaping @Sendable (String) -> Void) async throws -> URL {
        let size = option(id).size
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        onStatus("Scarico il modello di trascrizione (\(size), solo la prima volta)...")
        let modelFolder: URL
        do {
            modelFolder = try await WhisperKit.download(variant: id, downloadBase: folder) { progress in
                let percent = Int(progress.fractionCompleted * 100)
                onStatus("Scarico il modello di trascrizione: \(percent)% di \(size) (solo la prima volta)")
            }
        } catch {
            throw TranscriberError.download(error.localizedDescription)
        }

        // Primo caricamento: scarica il tokenizer e fa adattare il modello al chip da Core ML.
        // Può richiedere qualche minuto, ma solo questa volta.
        onStatus("Preparo il modello per questo Mac (solo la prima volta, qualche minuto)...")
        do {
            let kit = try await WhisperKit(config(folder: modelFolder))
            await kit.unloadModels()
        } catch {
            throw TranscriberError.download(error.localizedDescription)
        }

        UserDefaults.standard.set(modelFolder.path, forKey: pathKey(id))
        return modelFolder
    }
}
