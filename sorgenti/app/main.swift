// Export Final Cut: barra dei menu con l'avanzamento degli export di Final Cut Pro.
// Come funziona, con impatto minimo:
// 1. ogni 5 s guarda se Final Cut sta scrivendo un video (file provvisorio "nome.mov.sb-xxxx", oppure direttamente "nome.mov"): costa quasi niente;
// 2. solo in quel caso chiede a "Lettore Export" (che ha il permesso Accessibilità) di leggere la finestra
//    "Attività in background": percentuale di ogni export e quali sono in attesa;
// 3. se la finestra è chiusa, "Apri Attività" la riapre e la tiene nel Dock; se non può, continuo con una stima.
// Senza export l'icona non c'è.
import Cocoa
import ServiceManagement
import UserNotifications

let casa = FileManager.default.homeDirectoryForCurrentUser
let cartella = casa.appendingPathComponent("Library/Application Support/Export Final Cut")
let lettura = cartella.appendingPathComponent("lettura.txt")
let apritore = casa.appendingPathComponent("Applications/Apri Attività.app"), esitoApri = cartella.appendingPathComponent("apri.txt")
let lettore = casa.appendingPathComponent("Applications/Lettore Export.app")
let idFinalCut = ["com.apple.FinalCutApp", "com.apple.FinalCut"]
let video: Set<String> = ["mov", "mp4", "m4v", "mxf", "m2t", "ts", "m4a", "wav", "aif", "aiff", "caf", "mp3", "aac", "hevc"]
var spostamento = 0.0, inProva = false      // servono solo a --prova-errori
func adesso() -> Double { Date().timeIntervalSince1970 + spostamento }
let motivo = cartella.appendingPathComponent("motivo.txt")
/// Le frasi con cui Final Cut avvisa che un export è andato male (prese dai suoi testi in italiano).
let frasiErrore = ["non riuscit", "si è verificato un errore", "non è stato possibile completare", "impossibile completare", "non può essere completata"]
func fraseErrore(_ testo: String) -> String? {
    for r in testo.components(separatedBy: "\n") {
        let c = r.components(separatedBy: "\t")
        guard c.count > 4 else { continue }
        for t in [c[4], c[2]] where frasiErrore.contains(where: { t.lowercased().contains($0) }) { return t }
    }
    return nil
}

// MARK: - Leggere

let interni = [".fcpbundle/", ".fcpcache/", "/Transcoded Media/", "/Original Media/", "/Render Files/", "/Final Cut Proxy Media/", "/Final Cut Optimized Media/", "/Motion Templates"]
/// I file che Final Cut sta esportando adesso: (cartella, nome finale).
func fileInScrittura(_ pid: Int32) -> [(cartella: String, nome: String, byte: Double, diretto: Bool, fermoDa: Double)] {
    let q = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard q > 0 else { return [] }
    let uno = MemoryLayout<proc_fdinfo>.stride
    var fd = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(q) / uno + 32)
    let n = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fd, Int32(fd.count * uno))
    var out: [(String, String, Double, Bool, Double)] = []
    for f in fd.prefix(max(0, Int(n) / uno)) where f.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
        var i = vnode_fdinfowithpath()
        let g = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, f.proc_fd, PROC_PIDFDVNODEPATHINFO, &i, g) == g else { continue }
        let p = withUnsafeBytes(of: &i.pvip.vip_path) { b in String(decoding: b.prefix { $0 != 0 }, as: UTF8.self) }
        let r = p.range(of: ".sb-", options: .backwards), finale = URL(fileURLWithPath: r.map { String(p[..<$0.lowerBound]) } ?? p)
        guard video.contains(finale.pathExtension.lowercased()) else { continue }
        // senza file provvisorio: conta solo se è aperto in scrittura e non è un file interno di Final Cut (librerie, proxy, ottimizzati)
        if r == nil, i.pfi.fi_openflags & UInt32(FWRITE) == 0 || finale.lastPathComponent.hasPrefix("._") || interni.contains(where: { p.contains($0) }) { continue }
        let dir = finale.deletingLastPathComponent().path, nome = finale.lastPathComponent, byte = Double(i.pvip.vip_vi.vi_stat.vst_size)
        if let k = out.firstIndex(where: { $0.0 == dir && $0.1 == nome }) { out[k].2 += byte } else { out.append((dir, nome, byte, r == nil, Date().timeIntervalSince1970 - Double(i.pvip.vip_vi.vi_stat.vst_mtime))) }
    }
    return out
}

struct Voce { var nome: String; var f: Double; var inAttesa: Bool; var testo = "" }
enum Lettura { case finestraChiusa, permesso, inattivo, dati(totale: Double, voci: [Voce]) }

func interpreta(_ testo: String) -> Lettura {
    if testo.hasPrefix("#permesso") { return .permesso }
    let righe = testo.components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }
    guard let k = righe.firstIndex(where: { $0.count > 4 && $0[1] == "AXStaticText" && $0[4] == "Condividi" }) else { return .finestraChiusa }
    let base = Int(righe[k][0]) ?? 4
    var totale: Double? = nil, voci: [Voce] = []
    for r in righe[(k + 1)...] where r.count > 4 {
        guard let d = Int(r[0]), d >= base else { break }
        if d == base {
            if r[1] == "AXProgressIndicator" { totale = Double(r[4]) }
        } else if r[1] == "AXStaticText", !r[4].hasSuffix("%"), !r[4].isEmpty {
            var nome = r[4]
            if let a = nome.firstIndex(of: "“"), let b = nome.lastIndex(of: "”"), a < b { nome = String(nome[nome.index(after: a)..<b]) }
            voci.append(Voce(nome: nome, f: 0, inAttesa: r[4].lowercased().hasPrefix("in sospeso") || r[4].lowercased().hasPrefix("in attesa"), testo: r[4]))
        } else if r[1] == "AXProgressIndicator", !voci.isEmpty { voci[voci.count - 1].f = Double(r[4]) ?? 0 }
    }
    guard let totale else { return .inattivo }
    return .dati(totale: totale, voci: voci)
}

// MARK: - Export

final class Export {
    let nome: String
    var cartella = ""
    var f = 0.0
    // attesa, corso, finito, tolto (annullato mentre era in coda),
    // verifica (sparito senza il video: cerco il motivo), errore, interrotto (nessun messaggio: forse annullato a mano)
    var stato = "attesa"
    let nato = adesso()
    var sparito = 0.0, nota = "", visto = false
    var ultimoCambio = adesso()
    // per la guardia: quanto è grande il video che sta scrivendo e quando è cresciuto l'ultima volta
    var diretto = false      // scritto senza file provvisorio: se Final Cut si chiude a metà il file c'è ma è monco
    var byte = 0.0, byteCambio = adesso(), fermoDetto = false, primo: (f: Double, b: Double)? = nil
    func cresce(_ b: Double) {
        if b != byte { byteCambio = adesso(); fermoDetto = false }
        byte = b
        if f > 0.02, primo == nil || f < primo!.f { primo = (f, b) }
    }
    /// Quanto peserà il video intero, da quanto cresce a ogni punto percentuale. Solo dopo il 10% di avanzamento misurato.
    var peso: Double? { primo.flatMap { f - $0.f >= 0.1 && byte > $0.b ? $0.b + (byte - $0.b) / (f - $0.f) * (1 - $0.f) : nil } }
    /// A finestra chiusa: avanzamento ricavato da quanto è cresciuto il video.
    var pesoNoto: Double?
    func stimaDaiByte() { if let p = pesoNoto, p > 0 { let v = min(0.99, byte / p); if v > f + 0.002 { aggiungi(v) } } }
    func fermoDa(leggibile: Bool) -> Double? {
        let s = adesso() - max(ultimoCambio, byteCambio)
        return stato == "corso" && s > (leggibile ? 300 : 600) ? s : nil
    }
    var campioni: [(t: Double, f: Double)] = []
    var durata: Double?                // secondi totali stimati (o veri, a lavoro finito)
    init(_ n: String) { nome = n }
    func aggiungi(_ v: Double) {
        let t = adesso()
        if v < f - 0.01 { campioni = [] }
        if v != f { ultimoCambio = t; fermoDetto = false }
        f = v
        if campioni.last?.f != v { campioni.append((t, v)) }
        campioni.removeAll { t - $0.t > 180 }            // velocità degli ultimi 3 minuti
        if let a = campioni.first, let b = campioni.last, b.t - a.t >= 8, b.f > a.f { durata = (b.t - a.t) / (b.f - a.f) }
    }
    /// Secondi che mancano, calcolati dall'ultima lettura.
    var mancano: Double? { durata.map { max(0, (1 - f) * $0 - (adesso() - (campioni.last?.t ?? adesso()))) } }
}

func stima(_ s: Double) -> String {
    if s < 60 { return "<1 min" }
    let m = Int((s / 60).rounded())
    if m < 60 { return "~\(m) min" }
    return m % 60 == 0 ? "~\(m / 60) h" : "~\(m / 60) h \(m % 60) min"
}
func pct(_ f: Double) -> String { "\(min(100, max(0, Int(f * 100))))%" }

// MARK: - Disegno

/// Ciak stilizzato a un solo colore: l'icona di Final Cut in piccolo.
func ciak(_ lato: CGFloat, _ colore: NSColor) -> NSImage {
    NSImage(size: NSSize(width: lato, height: lato), flipped: false) { _ in
        let u = lato / 16
        let corpo = NSBezierPath(roundedRect: NSRect(x: 1 * u, y: 1.2 * u, width: 14 * u, height: 8.6 * u), xRadius: 1.8 * u, yRadius: 1.8 * u)
        colore.setStroke(); corpo.lineWidth = 1.2 * u; corpo.stroke()
        NSGraphicsContext.current?.cgContext.saveGState()
        let c = NSGraphicsContext.current!.cgContext
        c.translateBy(x: 1 * u, y: 10.6 * u); c.rotate(by: 0.14)
        let stecca = NSBezierPath(roundedRect: NSRect(x: -0.4 * u, y: 0, width: 14.6 * u, height: 3.2 * u), xRadius: 0.8 * u, yRadius: 0.8 * u)
        // un solo colore, quello della barra: stecca piena con i tagli obliqui trasparenti
        stecca.addClip()
        for n in 0..<4 {
            let x = (-1.6 + CGFloat(n) * 4.2) * u
            let p = NSBezierPath(); p.move(to: NSPoint(x: x, y: -1 * u)); p.line(to: NSPoint(x: x + 2.6 * u, y: -1 * u))
            p.line(to: NSPoint(x: x + 4.4 * u, y: 4.2 * u)); p.line(to: NSPoint(x: x + 1.8 * u, y: 4.2 * u)); p.close()
            colore.setFill(); p.fill()
        }
        c.restoreGState()
        let tri = NSBezierPath(); tri.move(to: NSPoint(x: 6.4 * u, y: 3.3 * u)); tri.line(to: NSPoint(x: 6.4 * u, y: 7.7 * u)); tri.line(to: NSPoint(x: 10.3 * u, y: 5.5 * u)); tri.close()
        colore.setFill(); tri.fill()
        return true
    }
}
func carattere(_ corpo: CGFloat) -> NSFont {
    let f = NSFont.systemFont(ofSize: corpo, weight: .medium, width: .condensed)
    let d = f.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                                                                  NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]])
    return NSFont(descriptor: d, size: corpo) ?? f
}
/// Niente barretta, per salvare spazio: solo icona e scritta.
let conBarretta = false
/// Triangolo di pericolo con il punto esclamativo: rosso = errore, giallo = da controllare.
func triangolo(_ lato: CGFloat, _ tinta: NSColor) -> NSImage {
    NSImage(size: NSSize(width: lato, height: lato), flipped: false) { _ in
        let u = lato / 16, p = NSBezierPath()
        p.move(to: NSPoint(x: 8 * u, y: 13.6 * u)); p.line(to: NSPoint(x: 14.2 * u, y: 2.6 * u)); p.line(to: NSPoint(x: 1.8 * u, y: 2.6 * u)); p.close()
        p.lineJoinStyle = .round; p.lineWidth = 2.6 * u; tinta.setFill(); tinta.setStroke(); p.fill(); p.stroke()
        let c: NSColor = tinta == .systemYellow ? .black : .white; c.setFill()
        NSBezierPath(roundedRect: NSRect(x: 7.1 * u, y: 5.7 * u, width: 1.8 * u, height: 5.4 * u), xRadius: 0.9 * u, yRadius: 0.9 * u).fill()
        NSBezierPath(ovalIn: NSRect(x: 7 * u, y: 2.5 * u, width: 2 * u, height: 2 * u)).fill()
        return true
    }
}
/// Spazio vuoto a destra: stacca l'export dall'icona accanto.
let stacco: CGFloat = 6
/// E un po' di spazio a sinistra: stacca il ciak dall'icona accanto.
let staccoPrima: CGFloat = 6
/// Il ciak, con accanto il triangolo se qualcosa è andato storto.
func testa(_ colore: NSColor, _ pericolo: NSColor?) -> NSImage {
    let c = ciak(16, colore)
    guard let pericolo else { return c }
    return NSImage(size: NSSize(width: 35, height: 16), flipped: false) { _ in
        c.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16)); triangolo(16, pericolo).draw(in: NSRect(x: 19, y: 0, width: 16, height: 16)); return true
    }
}
/// [ciak] testo: la larghezza è quella del testo più lungo, così non si muove quando le scritte si alternano.
func disegna(_ testo: String, spazioPer: [String], f: Double?, tenue: Bool, colore: NSColor, tinta: NSColor? = nil, pericolo: NSColor? = nil) -> NSImage {
    let font = carattere(12)
    func largo(_ s: String) -> CGFloat { NSAttributedString(string: s, attributes: [.font: font]).size().width }
    let ic = testa(colore, pericolo), bw: CGFloat = f == nil || !conBarretta ? 0 : 24, bh: CGFloat = 8.8
    let tw = ceil((spazioPer + [testo]).map(largo).max() ?? 0)
    let x1 = staccoPrima + ic.size.width + (testo.isEmpty ? 0 : 5), x2 = x1 + (bw > 0 ? bw + 4 : 0)
    return NSImage(size: NSSize(width: x2 + tw + stacco, height: 22), flipped: false) { _ in
        ic.draw(in: NSRect(x: staccoPrima, y: 3, width: ic.size.width, height: 16))
        let c = tenue ? colore.withAlphaComponent(0.6) : colore
        if bw > 0, let f {
            let r = NSRect(x: x1 + 0.6, y: (22 - bh) / 2 + 0.6, width: bw - 1.2, height: bh - 1.2)
            let b = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2); b.lineWidth = 1; c.setStroke(); b.stroke()
            let d = r.insetBy(dx: 1.6, dy: 1.6), w = max(d.height, d.width * CGFloat(min(1, f)))
            c.setFill(); NSBezierPath(roundedRect: NSRect(x: d.minX, y: d.minY, width: w, height: d.height), xRadius: d.height / 2, yRadius: d.height / 2).fill()
        }
        let t = NSAttributedString(string: testo, attributes: [.font: font, .foregroundColor: tinta ?? c])
        t.draw(at: NSPoint(x: x2, y: (22 - t.size().height) / 2 + 0.3))
        return true
    }
}
/// [ciak] due righe piccole: sopra l'export in corso "1/2 · 31%", sotto il totale "15% · ~44 min". Niente alternanza.
func disegnaDue(_ sopra: String, _ sotto: String, colore: NSColor, pericolo: NSColor? = nil) -> NSImage {
    let font = carattere(9.5), ic = testa(colore, pericolo), x = staccoPrima + ic.size.width + 4
    let a = NSAttributedString(string: sopra, attributes: [.font: font, .foregroundColor: colore])
    let b = NSAttributedString(string: sotto, attributes: [.font: font, .foregroundColor: colore.withAlphaComponent(0.65)])
    return NSImage(size: NSSize(width: x + ceil(max(a.size().width, b.size().width)) + stacco, height: 22), flipped: false) { _ in
        ic.draw(in: NSRect(x: staccoPrima, y: 3, width: ic.size.width, height: 16))
        a.draw(at: NSPoint(x: x, y: 16.15 - a.size().height / 2)); b.draw(at: NSPoint(x: x, y: 5.15 - b.size().height / 2))
        return true
    }
}
/// Su questo macOS le immagini delle voci di menu non si vedono: l'icona va dentro il testo.
/// Quanto accorciare le icone vicino alla tacca: 0 = tutto intero, 1 = Export corto, 2 = corto anche il Semaforo.
/// spazio = dalla tacca al bordo destro delle due icone; macOS aggiunge 8 punti a ognuna. Per tornare larghe servono 12 punti in più, così non ballano.
func livelloSpazio(_ spazio: Double, export e: (piena: Double, corta: Double), semaforo s: (piena: Double, corta: Double), prima: Int) -> Int {
    func posto(_ w: Double) -> Double { w > 0 ? w + 8 : 0 }
    func cista(_ l: Int, _ w: Double) -> Bool { spazio - w >= (l < prima ? 16 : 4) }
    if cista(0, posto(e.piena) + posto(s.piena)) { return 0 }
    if e.piena > e.corta, cista(1, posto(e.corta) + posto(s.piena)) { return 1 }
    return 2
}
let canaleSpazio = Notification.Name("com.semaforo.barre.spazio")
func diSpazio(_ s: String) { DistributedNotificationCenter.default().postNotificationName(canaleSpazio, object: s, userInfo: nil, deliverImmediately: true) }

func voce(_ simbolo: String, _ titolo: String, _ sotto: String = "", azione: Selector? = nil, _ chi: AnyObject? = nil) -> NSMenuItem {
    let m = NSMenuItem(title: titolo, action: azione, keyEquivalent: ""); m.target = chi
    let t = NSMutableAttributedString()
    if let i = NSImage(systemSymbolName: simbolo, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular)) {
        let a = NSTextAttachment(); a.image = i; a.bounds = CGRect(x: 0, y: -2, width: i.size.width, height: i.size.height)
        t.append(NSAttributedString(attachment: a)); t.append(NSAttributedString(string: "  "))
    }
    t.append(NSAttributedString(string: titolo, attributes: [.font: NSFont.menuFont(ofSize: 13)]))
    if !sotto.isEmpty { t.append(NSAttributedString(string: "\n" + sotto, attributes: [.font: NSFont.menuFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])) }
    m.attributedTitle = t
    return m
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    var lista: [Export] = []
    var totaleFC: Double?
    var problema = ""                  // "finestra", "permesso", ""
    var chiusa = true                  // la freccetta di Condividi è chiusa: so solo il totale
    var ultimoSegno = 0.0              // ultima volta che Final Cut stava esportando
    var finitoAlle: Double?
    var inLettura = false, ultimaLettura = 0.0, chiave = "", scritto = ""
    var timer: Timer?
    var attivo: Bool { ultimoSegno > 0 }

    func applicationDidFinishLaunching(_ n: Notification) {
        menu.delegate = self; item.menu = menu; item.isVisible = false
        try? FileManager.default.createDirectory(at: cartella, withIntermediateDirectories: true)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        UserDefaults.standard.register(defaults: ["login": true, "telefono": false])
        if UserDefaults.standard.bool(forKey: "login"), SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
        // il Semaforo sa quanto spazio resta accanto alla tacca e dice quando accorciarsi
        DistributedNotificationCenter.default().addObserver(forName: canaleSpazio, object: nil, queue: .main) { [weak self] n in
            let t = n.object as? String ?? ""; guard let s = self else { return }
            if t == "chiedi" { s.diLarghezza() } else if t.hasPrefix("livello|"), let l = Int(t.dropFirst(8)), l != s.livello { s.livello = l; s.mostra() }
        }
        ritmo(5); giro()
    }
    /// 5 s a riposo, 3 s mentre esporta.
    func ritmo(_ s: Double) {
        if timer?.timeInterval == s { return }
        timer?.invalidate()
        let t = Timer(timeInterval: s, repeats: true) { [weak self] _ in self?.giro() }
        t.tolerance = s / 5; RunLoop.main.add(t, forMode: .common); timer = t
    }
    var pidFC: Int32? { idFinalCut.lazy.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier }.first }

    var visti: [String: Double] = [:]
    func giro() {
        let ora = adesso(), pid = pidFC
        if ora - giroAlle > 120 { for e in lista { e.ultimoCambio = ora; e.byteCambio = ora } }      // il Mac dormiva
        giroAlle = ora
        if !attivo || ora - ultimaLettura >= 4 {
            // un file diretto mai visto prima vale solo se è stato toccato da poco
            let file = (pid.map(fileInScrittura) ?? []).filter { x in
                let k = x.cartella + "/" + x.nome, cresce = visti[k].map { $0 != x.byte } ?? false; visti[k] = x.byte      // su alcuni dischi la data del file resta indietro
                return !x.diretto || cresce || x.fermoDa < 300 || (attivo && lista.contains { $0.nome == x.nome && $0.stato == "corso" }) }
            if !file.isEmpty {
                if !attivo { lista = lista.filter { $0.stato == "errore" && !$0.visto }; totaleFC = nil; finitoAlle = nil; problema = "" }
                ultimoSegno = ora
                for x in file {
                    let e = lista.first { $0.nome == x.nome } ?? { let e = Export(x.nome); lista.append(e); return e }()
                    e.cartella = x.cartella; e.diretto = x.diretto; e.cresce(x.byte)
                    if e.stato != "corso" { e.stato = "corso" }
                }
            }
            if attivo, let pid, !inLettura { leggi(pid) }
        }
        controlla(ora, finalCutAcceso: pid != nil)
        if let f = finitoAlle, ora - f > 60 { finitoAlle = nil }
        ritmo(attivo ? 3 : 5)
        mostra()
    }

    func controlla(_ ora: Double, finalCutAcceso: Bool) {
        // Final Cut chiuso o bloccato a metà export: errore sicuro
        if attivo, !finalCutAcceso {
            let persi = lista.filter { ["corso", "attesa", "verifica"].contains($0.stato) && (!riuscito($0) || ($0.diretto && $0.stato == "corso")) }
            for e in lista where ["corso", "attesa", "verifica"].contains(e.stato) && !persi.contains(where: { $0 === e }) { finisci(e) }
            for e in persi { sbaglia(e, "Final Cut si è chiuso prima della fine", zitto: persi.count > 1) }
            if persi.count > 1 { avvisa("Export non riusciti: \(persi.count)", "Final Cut si è chiuso prima della fine: " + nomi(persi)) }
            ultimoSegno = 0
            finitoAlle = ora; return
        }
        for e in lista where e.stato == "verifica" {
            if riuscito(e) { finisci(e) }
            else if let m = messaggio { sbaglia(e, m) }
            else if ora - e.sparito > 14 { e.stato = "interrotto"; e.nota = "Si è fermato senza creare il video. Se non l'hai annullato tu, controlla in Final Cut"; avvisa("Export interrotto: \(e.nome)", e.nota, soloSeLontano: true) }
            else if ora - e.sparito > 6 { cercaMotivo() }
        }
        // avanzamento fermo: può esserci un avviso di Final Cut che aspetta una risposta
        if let e = inCorso, problema.isEmpty, ora - e.ultimoCambio > 45 {
            if let m = messaggio { sbaglia(e, m) } else if ora - ultimoMotivo > 60 { cercaMotivo() }
        }
        sorveglia()
        // finito: niente file in scrittura e niente in "Condividi" da 12 secondi
        if attivo, ora - ultimoSegno > 12 {
            for e in lista where ["corso", "attesa"].contains(e.stato) { concludi(e) }
            if !lista.contains(where: { $0.stato == "verifica" }) {
                ultimoSegno = 0
                avvisaFine()
                finitoAlle = lista.contains { ["finito", "interrotto"].contains($0.stato) } ? ora : nil
            }
        }
    }
    /// Il video c'è, non è vuoto ed è stato scritto durante questo export (non è un vecchio file con lo stesso nome).
    func riuscito(_ e: Export) -> Bool {
        for c in Set([e.cartella] + lista.map { $0.cartella }) where !c.isEmpty {
            guard let a = try? FileManager.default.attributesOfItem(atPath: c + "/" + e.nome), let d = a[.modificationDate] as? Date else { continue }
            if (a[.size] as? Int ?? 0) > 0, d.timeIntervalSince1970 > e.nato - 5 { e.cartella = c; return true }
        }
        return false
    }
    func finisci(_ e: Export) { e.stato = "finito"; e.f = 1 }
    func nomi(_ v: [Export]) -> String { v.prefix(5).map { $0.nome }.joined(separator: ", ") + (v.count > 5 ? " e altri \(v.count - 5)" : "") }
    // MARK: guardia: export impallati e spazio che non basta per tutta la coda
    var giroAlle = adesso(), spazioDetto = false, erroriDetti: [Double] = []
    var spazioLibero: (String) -> Double? = { c in var s = statfs(); return statfs(c, &s) == 0 ? Double(s.f_bavail) * Double(s.f_bsize) : nil }
    var leggibile: Bool { problema.isEmpty && !chiusa }
    func sorveglia() {
        guard attivo else { return }
        for e in lista where !e.fermoDetto {
            guard let s = e.fermoDa(leggibile: leggibile) else { continue }
            e.fermoDetto = true
            let coda = validi.filter { $0.stato == "attesa" }.count
            avvisa("Export fermo: \(e.nome)", "Non avanza da \(Int(s / 60)) minuti. Guarda se Final Cut aspetta una risposta o si è bloccato." + (coda == 0 ? "" : coda == 1 ? " Ce n'è un altro in coda." : " Ce ne sono altri \(coda) in coda."))
        }
        guard !spazioDetto, leggibile else { return }
        let pesi = lista.compactMap { $0.peso }, medio = pesi.isEmpty ? 0 : pesi.reduce(0, +) / Double(pesi.count)
        guard medio > 0, let c = inCorso, !c.cartella.isEmpty, let libero = spazioLibero(c.cartella) else { return }
        let serve = lista.reduce(0.0) { $0 + ($1.stato == "corso" ? max(0, ($1.peso ?? medio) - $1.byte) : $1.stato == "attesa" ? medio : 0) }
        if serve > libero {
            spazioDetto = true
            func gb(_ x: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(x), countStyle: .file) }
            let n = validi.filter { $0.stato != "finito" }.count
            avvisa("Export: spazio insufficiente", "Restano \(gb(libero)), ne servono circa \(gb(serve)) per finire \(n == 1 ? "l'export" : "i \(n) export"). Libera spazio prima che si fermi.")
        }
    }
    func sbaglia(_ e: Export, _ perche: String, zitto: Bool = false) {
        e.stato = "errore"; e.nota = perche; e.visto = false
        // se ne falliscono tanti di fila bastano i primi tre avvisi: gli altri sono nel riepilogo finale
        erroriDetti.removeAll { adesso() - $0 > 600 }
        if !zitto, erroriDetti.count < 3 { erroriDetti.append(adesso()); avvisa("Export non riuscito: \(e.nome)", perche) }
    }
    /// Avviso su iPhone con un promemoria iCloud. Se sono al Mac (toccato nell'ultimo minuto) la fine la vedo già nella barra.
    var mandati: [String] = []
    func avvisa(_ titolo: String, _ nota: String, soloSeLontano: Bool = false) {
        if inProva { mandati.append(titolo); return }
        if soloSeLontano, let t = CGEventType(rawValue: ~0), CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: t) < 60 { return }
        // se c'è il Semaforo di Claude l'avviso lo mostra lui, altrimenti una normale notifica del Mac
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.semaforo.semaforo-claude").isEmpty {
            let c = UNMutableNotificationContent(); c.title = titolo; c.body = nota; c.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        } else {
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.semaforo.semaforo.avviso"), object: titolo + "\n" + nota, userInfo: nil, deliverImmediately: true)
        }
        guard UserDefaults.standard.bool(forKey: "telefono") else { return }
        let c = NSWorkspace.OpenConfiguration()
        c.arguments = [cartella.appendingPathComponent("avviso.txt").path, titolo, nota]; c.createsNewApplicationInstance = true; c.activates = false; c.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: casa.appendingPathComponent("Applications/Avviso Telefono.app"), configuration: c) { _, _ in }
    }
    /// Un solo avviso alla fine di tutta la coda.
    func avvisaFine() {
        let f = lista.filter { $0.stato == "finito" }, i = lista.filter { ["interrotto", "errore"].contains($0.stato) }
        spazioDetto = false; erroriDetti = []
        if !i.isEmpty { if f.count + i.count > 1 { avvisa("Export con problemi: \(i.count) su \(f.count + i.count)", "Da rifare: " + nomi(i)) } }      // di uno solo hai già avuto l'avviso
        else if !f.isEmpty { avvisa(f.count == 1 ? "Export finito: \(f[0].nome)" : "Export finiti: \(f.count)", nomi(f), soloSeLontano: true) }
    }
    @objc func telefono() { UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "telefono"), forKey: "telefono") }
    /// Sparito dalla lista di Final Cut.
    func concludi(_ e: Export) {
        if riuscito(e) { finisci(e) }
        else if e.stato == "attesa" { e.stato = "tolto" }
        else { e.stato = "verifica"; e.sparito = adesso(); messaggio = nil; cercaMotivo() }
    }
    /// Legge una volta le finestre di Final Cut in cerca di un avviso di errore.
    var messaggio: String?, ultimoMotivo = 0.0
    func cercaMotivo() {
        guard !inProva, let pid = pidFC, adesso() - ultimoMotivo >= 5 else { return }
        ultimoMotivo = adesso()
        let c = NSWorkspace.OpenConfiguration()
        c.arguments = [motivo.path, "\(pid)", "", "800"]; c.activates = false; c.createsNewApplicationInstance = true; c.addsToRecentItems = false
        try? FileManager.default.removeItem(at: motivo)
        NSWorkspace.shared.openApplication(at: lettore, configuration: c) { _, _ in }
        for t in [1.5, 4.0] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { if let x = try? String(contentsOf: motivo, encoding: .utf8) { self.messaggio = fraseErrore(x) } } }
    }
    var errori: [Export] { lista.filter { $0.stato == "errore" && !$0.visto } }
    var fermo: Bool { attivo && problema.isEmpty && !chiusa && (lista.contains { $0.fermoDa(leggibile: true) != nil }) }
    /// Rosso: errore sicuro (resta finché non apri il menu). Giallo: interrotto, o fermo da 5 minuti.
    var pericolo: NSColor? {
        if !errori.isEmpty { return .systemRed }
        return fermo || lista.contains { $0.stato == "interrotto" } ? .systemYellow : nil
    }
    func menuDidClose(_ m: NSMenu) { for e in lista { e.visto = true }; chiave = ""; DispatchQueue.main.async { self.mostra() } }

    func leggi(_ pid: Int32) {
        // se manca tanto leggo più di rado
        let attesa: Double = (restoTotale ?? 0) > 600 ? 12 : 5
        guard adesso() - ultimaLettura >= attesa else { return }
        inLettura = true; ultimaLettura = adesso()
        let c = NSWorkspace.OpenConfiguration()
        c.arguments = [lettura.path, "\(pid)", "attivit"]; c.activates = false; c.createsNewApplicationInstance = true; c.addsToRecentItems = false
        try? FileManager.default.removeItem(at: lettura)
        NSWorkspace.shared.openApplication(at: lettore, configuration: c) { _, _ in }
        aspetta(0)
    }
    /// Riapre la finestra di Final Cut e la riduce nel Dock. Al massimo ogni 30 secondi; senza permesso riprova ogni 20, così appena lo dai riparte da sola.
    var apertaAlle = -999.0, senzaPermesso = false
    func apriFinestra() {
        guard !inProva, let pid = pidFC, FileManager.default.fileExists(atPath: apritore.path) else { return }
        if let r = try? String(contentsOf: esitoApri, encoding: .utf8) { senzaPermesso = r.hasPrefix("#permesso") }
        guard adesso() - apertaAlle >= (senzaPermesso ? 20 : 30) else { return }
        apertaAlle = adesso()
        let c = NSWorkspace.OpenConfiguration(), chiesto = UserDefaults.standard.bool(forKey: "chiestoApri")
        c.arguments = [esitoApri.path, "\(pid)"] + (chiesto ? [] : ["chiedi"]); c.activates = false; c.createsNewApplicationInstance = true; c.addsToRecentItems = false
        UserDefaults.standard.set(true, forKey: "chiestoApri")
        try? FileManager.default.removeItem(at: esitoApri)
        NSWorkspace.shared.openApplication(at: apritore, configuration: c) { _, _ in }
    }
    /// Dal menu: mostra la richiesta di macOS e apre la pagina giusta delle Impostazioni.
    @objc func daiPermesso() {
        UserDefaults.standard.set(false, forKey: "chiestoApri"); apertaAlle = -999; apriFinestra()
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
    }
    /// Il permesso serve una volta sola: se manca lo dico con un solo avviso.
    var permessoDetto = false
    func aspetta(_ n: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if let t = try? String(contentsOf: lettura, encoding: .utf8) { self.inLettura = false; self.applica(interpreta(t)); self.mostra() }
            else if n < 18 { self.aspetta(n + 1) } else { self.inLettura = false }
        }
    }

    func applica(_ l: Lettura) {
        switch l {
        case .permesso: problema = "permesso"
        case .finestraChiusa:
            problema = "finestra"; apriFinestra()
            if senzaPermesso, !permessoDetto, !inProva { permessoDetto = true; avvisa("Export: manca un permesso", "Per vedere sempre percentuale e tempo clicca l'icona di Final Cut in alto, poi \"Dai il permesso\"") }
            for e in lista where e.stato == "corso" { e.stimaDaiByte() }
            if lista.count == 1, let e = lista.first, e.pesoNoto != nil { totaleFC = e.f }
        case .inattivo: problema = ""
        case .dati(let tot, let voci):
            problema = ""; ultimoSegno = adesso(); totaleFC = tot; chiusa = voci.isEmpty
            if chiusa { if lista.filter({ $0.stato == "corso" }).count == 1, lista.count == 1 { lista[0].aggiungi(tot); lista[0].pesoNoto = lista[0].peso ?? lista[0].pesoNoto }; return }
            for v in voci {
                let e = lista.first { $0.nome == v.nome } ?? { let e = Export(v.nome); lista.append(e); return e }()
                if let m = frasiErrore.first(where: { v.testo.lowercased().contains($0) }), !m.isEmpty { if e.stato != "errore" { sbaglia(e, v.testo) }; continue }
                let nuovo = v.inAttesa ? "attesa" : "corso"
                if e.stato != nuovo { e.stato = nuovo; e.ultimoCambio = adesso() }
                if !v.inAttesa { e.aggiungi(v.f); e.pesoNoto = e.peso ?? e.pesoNoto }
            }
            for e in lista where ["attesa", "corso"].contains(e.stato) && !voci.contains(where: { $0.nome == e.nome }) { concludi(e) }
        }
    }

    var validi: [Export] { lista.filter { !["tolto", "errore", "interrotto"].contains($0.stato) } }
    var inCorso: Export? { lista.first { $0.stato == "corso" } }
    var totale: Double? {
        if chiusa { return totaleFC }
        return validi.isEmpty ? totaleFC : validi.reduce(0) { $0 + $1.f } / Double(validi.count)
    }
    /// Quello in corso + quelli in attesa, contati come la media di quelli già visti (non so quanto sono lunghi).
    var restoTotale: Double? {
        guard let c = inCorso, let r = c.mancano else { return nil }
        let d = validi.compactMap { $0.durata }
        return r + Double(validi.filter { $0.stato == "attesa" }.count) * (d.isEmpty ? 0 : d.reduce(0, +) / Double(d.count))
    }

    var livello = 0, larga = (piena: 0.0, corta: 0.0)
    func diLarghezza() {
        if inProva { return }
        let w = item.button?.window, visibile = item.isVisible
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.semaforo.semaforo-claude").isEmpty {
            // senza Semaforo decido da solo
            var l = 0
            if visibile, let f = w?.frame, let tacca = (w?.screen ?? NSScreen.screens.first)?.auxiliaryTopRightArea?.minX, f.maxX > tacca { l = min(1, livelloSpazio(f.maxX - tacca, export: larga, semaforo: (0, 0), prima: livello)) }
            if l != livello { livello = l; mostra() }
        } else { diSpazio(visibile ? "export|\(w?.frame.maxX ?? 0)|\(larga.piena)|\(larga.corta)" : "export|0|0|0") }
    }
    func mostra() {
        let eraVisibile = item.isVisible
        defer { if item.isVisible || eraVisibile { diLarghezza() } }
        guard attivo || finitoAlle != nil || !errori.isEmpty else { if item.isVisible { item.isVisible = false }; chiave = ""; scrivi("nessun export"); return }
        var testo = "", sotto = "", corto: String? = nil, tinta: NSColor? = nil
        if !attivo, pericolo != nil { let n = validi.filter { $0.stato == "finito" }.count; testo = n > 0 ? "✓ \(n)" : ""; tinta = .systemGreen }
        else if !attivo { testo = validi.count > 1 ? "✓ \(validi.filter { $0.stato == "finito" }.count)" : "✓"; tinta = .systemGreen }
        else if problema == "permesso" || totale == nil || (problema == "finestra" && (totale ?? 0) <= 0) {
            // mai vuota: senza percentuale dico cosa manca e quanto video è già scritto
            let gb = lista.filter { $0.stato == "corso" }.reduce(0) { $0 + $1.byte }
            sotto = gb > 0 ? ByteCountFormatter.string(fromByteCount: Int64(gb), countStyle: .file) : ""
            testo = problema == "permesso" || (problema == "finestra" && senzaPermesso) ? "permesso" : "…"
        }
        else if let tot = totale {
            corto = pct(tot)
            let t = pct(tot) + (restoTotale.map { " · " + stima($0) } ?? "")
            if !chiusa, validi.count > 1, let c = inCorso {
                let k = validi.filter { $0.stato == "finito" }.count + 1
                let p = "\(k)/\(validi.count) · " + pct(c.f)
                testo = p; sotto = t
            } else if let x = restoTotale { testo = pct(tot); sotto = stima(x) }      // uno solo: percentuale e tempo
            else { testo = t }
        }
        guard let b = item.button else { return }
        var colore = NSColor.labelColor
        b.effectiveAppearance.performAsCurrentDrawingAppearance { colore = NSColor(cgColor: NSColor.labelColor.cgColor) ?? .labelColor }
        let k = "\(livello > 0)" + testo + "|\(sotto)|\(pericolo == nil ? 0 : pericolo == .systemRed ? 2 : 1)|\(b.effectiveAppearance.name.rawValue)"
        if k != chiave {
            chiave = k
            let piena = sotto.isEmpty ? disegna(testo, spazioPer: [], f: nil, tenue: false, colore: colore, tinta: tinta, pericolo: pericolo) : disegnaDue(testo, sotto, colore: colore, pericolo: pericolo)
            let corta = corto.map { disegna($0, spazioPer: [], f: nil, tenue: false, colore: colore, tinta: tinta, pericolo: pericolo) } ?? piena
            larga = (piena.size.width, min(piena.size.width, corta.size.width))
            b.image = livello > 0 && corta.size.width < piena.size.width ? corta : piena
            b.imagePosition = .imageOnly
            b.toolTip = errori.first.map { "Export non riuscito: " + $0.nome } ?? "Export di Final Cut Pro"
        }
        if !item.isVisible { item.isVisible = true }
        scrivi(testo + (sotto.isEmpty ? "" : " / " + sotto) + " | " + lista.map { "\($0.nome) \($0.stato) \(pct($0.f))" }.joined(separator: ", ") + (pericolo.map { $0 == .systemRed ? " | PERICOLO rosso: " + (errori.first?.nota ?? "") : " | PERICOLO giallo" } ?? "") + " | problema: \(problema) | freccetta chiusa: \(chiusa)")
    }
    func scrivi(_ s: String) {
        if s == scritto || inProva { return }
        scritto = s; try? (s + "\n").write(to: cartella.appendingPathComponent("stato.txt"), atomically: true, encoding: .utf8)
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems(); m.autoenablesItems = false
        let t = voce("film.stack", "Export di Final Cut", attivo ? (totale.map { "totale \(pct($0))" } ?? "in corso") + (restoTotale.map { " · manca \(stima($0))" } ?? "") : errori.isEmpty ? "finiti" : "qualcosa è andato storto")
        t.isEnabled = false; m.addItem(t); m.addItem(.separator())
        for e in lista where ["errore", "interrotto"].contains(e.stato) {
            let v = voce("exclamationmark.triangle.fill", e.nome + (e.stato == "errore" ? ": non riuscito" : ": interrotto"), String(e.nota.prefix(120)), azione: #selector(apri(_:)), self)
            v.representedObject = e.cartella; v.isEnabled = !e.cartella.isEmpty; m.addItem(v)
        }
        if fermo { let v = voce("exclamationmark.triangle", "L'export è fermo da più di 5 minuti", "controlla se Final Cut aspetta una risposta"); v.isEnabled = false; m.addItem(v) }
        for e in validi {
            let s = e.stato == "finito" ? "finito" : e.stato == "attesa" ? "in attesa" : pct(e.f) + (e.mancano.map { " · " + stima($0) } ?? "")
            let v = voce(e.stato == "finito" ? "checkmark.circle" : e.stato == "attesa" ? "clock" : "arrow.up.circle", e.nome, s, azione: #selector(apri(_:)), self)
            v.representedObject = e.cartella; v.isEnabled = !e.cartella.isEmpty; m.addItem(v)
        }
        if problema == "finestra" { let v = senzaPermesso ? voce("lock", "Dai il permesso", "accendi Apri Attività: serve una volta sola", azione: #selector(daiPermesso), self) : voce("macwindow", "Apro la finestra Attività in background", "la percentuale la leggo da lì"); v.isEnabled = senzaPermesso; m.addItem(v) }
        if problema == "permesso" { let v = voce("lock", "Manca il permesso di Accessibilità", "Impostazioni › Privacy e sicurezza › Accessibilità › Lettore Export", azione: #selector(daiPermesso), self); v.isEnabled = true; m.addItem(v) }
        if attivo, chiusa, problema.isEmpty { let v = voce("chevron.right", "Per vedere i singoli export", "apri la freccetta accanto a Condividi"); v.isEnabled = false; m.addItem(v) }
        m.addItem(.separator())
        let tel = voce("iphone", "Avvisa il telefono", azione: #selector(telefono), self); tel.state = UserDefaults.standard.bool(forKey: "telefono") ? .on : .off; m.addItem(tel)
        let l = voce("power", "Apri all'accensione del Mac", azione: #selector(login), self); l.state = SMAppService.mainApp.status == .enabled ? .on : .off; m.addItem(l)
        m.addItem(voce("xmark.circle", "Chiudi", azione: #selector(esci), self))
    }
    @objc func apri(_ s: NSMenuItem) { if let c = s.representedObject as? String { NSWorkspace.shared.open(URL(fileURLWithPath: c)) } }
    @objc func login() {
        let on = SMAppService.mainApp.status == .enabled
        if on { try? SMAppService.mainApp.unregister() } else { try? SMAppService.mainApp.register() }
        UserDefaults.standard.set(!on, forKey: "login")
    }
    @objc func esci() { NSApp.terminate(nil) }
}

let args = CommandLine.arguments
if args.count >= 3, args[1] == "--scrive" { for f in fileInScrittura(Int32(args[2]) ?? 0) { print(f) }; exit(0) }
if args.count >= 3, args[1] == "--prova-errori" {
    // export finti in una cartella temporanea: non tocca Final Cut né l'app accesa
    inProva = true; let dir = args[2]
    func riga(_ t: String, _ f: Double) -> String { "5\tAXGroup\t\t\t\t\t\t\n6\tAXStaticText\t\t\t\(t)\t\t\t\n6\tAXProgressIndicator\t\t\t\(f)\t\t0\t1\n" }
    func coda(_ r: [(String, Double)]) -> String { "4\tAXStaticText\t\t\tCondividi\t\t\t\n4\tAXProgressIndicator\t\t\t0.3\t\t0\t1\n4\tAXList\t\t\t\t\t\t\n" + r.map { riga($0.0, $0.1) }.joined() }
    func colore(_ a: App) -> String { a.pericolo == .systemRed ? "ROSSO" : a.pericolo == .systemYellow ? "GIALLO" : "nessuno" }
    func caso(_ nome: String, _ atteso: String, _ fai: (App) -> Void) {
        spostamento = 0; let a = App(); a.applica(interpreta(coda([("Esporto “a.mov”", 0.4), ("In sospeso Esporta file: “b.mov”", 0)]))); a.lista.forEach { $0.cartella = dir + "/" + nome }
        try? FileManager.default.createDirectory(atPath: dir + "/" + nome, withIntermediateDirectories: true); fai(a)
        let o = colore(a) + " " + a.lista.map { $0.nome + "=" + $0.stato }.joined(separator: ",")
        print(o == atteso ? "OK  " : "ERR ", nome, "→", o, o == atteso ? "" : "(atteso \(atteso))", a.errori.first?.nota ?? "")
    }
    func passa(_ a: App, _ s: Double, _ acceso: Bool = true) { spostamento += s; a.controlla(adesso(), finalCutAcceso: acceso) }
    func video(_ c: String, _ n: String, _ vecchio: Bool = false) {
        let p = dir + "/" + c + "/" + n; FileManager.default.createFile(atPath: p, contents: Data([1]))
        if vecchio { try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9999)], ofItemAtPath: p) }
    }
    let soloB = coda([("Esporto “b.mov”", 0.1)])
    caso("riuscito", "nessuno a.mov=finito,b.mov=corso") { video("riuscito", "a.mov"); $0.applica(interpreta(soloB)); passa($0, 3) }
    caso("messaggio", "ROSSO a.mov=errore,b.mov=corso") { $0.applica(interpreta(soloB)); $0.messaggio = fraseErrore("2\tAXStaticText\t\t\tCondivisione di “a” non riuscita.\t\t\t"); passa($0, 3) }
    caso("vecchio-file", "GIALLO a.mov=interrotto,b.mov=corso") { video("vecchio-file", "a.mov", true); $0.applica(interpreta(soloB)); passa($0, 3); passa($0, 12); $0.applica(interpreta(soloB)) }
    caso("video-in-ritardo", "nessuno a.mov=finito,b.mov=corso") { $0.applica(interpreta(soloB)); passa($0, 3); video("video-in-ritardo", "a.mov"); passa($0, 3) }
    caso("final-cut-chiuso", "ROSSO a.mov=errore,b.mov=errore") { passa($0, 3, false) }
    caso("chiuso-file-monco", "ROSSO a.mov=errore,b.mov=errore") { video("chiuso-file-monco", "a.mov"); $0.lista[0].diretto = true; passa($0, 3, false) }
    caso("tolto-dalla-coda", "nessuno a.mov=corso,b.mov=tolto") { $0.applica(interpreta(coda([("Esporto “a.mov”", 0.5)]))); passa($0, 3) }
    caso("riga-con-errore", "ROSSO a.mov=errore,b.mov=corso") { $0.applica(interpreta(coda([("Esportazione di “a.mov” non riuscita.", 0.4), ("Esporto “b.mov”", 0.1)]))) }
    caso("fermo-6-minuti", "GIALLO a.mov=corso,b.mov=attesa") { a in for _ in 0..<40 { spostamento += 10; a.applica(interpreta(coda([("Esporto “a.mov”", 0.4), ("In sospeso Esporta file: “b.mov”", 0)]))); a.controlla(adesso(), finalCutAcceso: true) } }
    caso("coda-finita", "nessuno a.mov=finito,b.mov=finito") { a in
        video("coda-finita", "a.mov"); a.applica(interpreta(soloB)); video("coda-finita", "b.mov"); passa(a, 13); passa(a, 13)
        print(a.mandati == ["Export finiti: 2"] ? "OK  " : "ERR ", "avviso fine", a.mandati)
    }
    caso("avviso-errore", "ROSSO a.mov=errore,b.mov=corso") { a in
        a.applica(interpreta(soloB)); a.messaggio = "Condivisione non riuscita."; passa(a, 3); passa(a, 3)
        print(a.mandati == ["Export non riuscito: a.mov"] ? "OK  " : "ERR ", "un solo avviso", a.mandati)
    }
    caso("fermo-un-solo-avviso", "GIALLO a.mov=corso,b.mov=attesa") { a in
        for _ in 0..<80 { passa(a, 10); a.applica(interpreta(coda([("Esporto “a.mov”", 0.4), ("In sospeso Esporta file: “b.mov”", 0)]))) }
        print(a.mandati == ["Export fermo: a.mov"] ? "OK  " : "ERR ", "impallato: un avviso", a.mandati)
    }
    caso("percentuale-ferma-ma-scrive", "nessuno a.mov=corso,b.mov=attesa") { a in
        for k in 0..<80 { a.lista[0].cresce(Double(k) * 1e6); passa(a, 10); a.applica(interpreta(coda([("Esporto “a.mov”", 0.4), ("In sospeso Esporta file: “b.mov”", 0)]))) }
        print(a.mandati.isEmpty ? "OK  " : "ERR ", "sta scrivendo: zitta", a.mandati)
    }
    caso("finestra-chiusa-impallato", "nessuno a.mov=corso,b.mov=attesa") { a in
        for k in 0..<80 { if k < 5 { a.lista[0].cresce(Double(k) * 1e6) }; a.ultimoSegno = adesso(); a.problema = "finestra"; passa(a, 10) }
        print(a.mandati == ["Export fermo: a.mov"] ? "OK  " : "ERR ", "impallato anche senza finestra", a.mandati)
    }
    caso("finestra-chiusa-a-meta", "nessuno a.mov=corso,b.mov=attesa") { a in
        for k in 0..<20 { let f = 0.2 + Double(k) * 0.01; a.applica(interpreta(coda([("Esporto “a.mov”", f), ("In sospeso Esporta file: “b.mov”", 0)]))); a.lista[0].cresce(f * 4e9); passa(a, 10) }
        for k in 0..<20 { a.lista[0].cresce((0.4 + Double(k) * 0.01) * 4e9); a.ultimoSegno = adesso(); a.applica(.finestraChiusa); passa(a, 10) }
        let f = a.lista[0].f, r = a.restoTotale ?? 0; print(abs(f - 0.59) < 0.03 && r > 60 ? "OK  " : "ERR ", "stima a finestra chiusa: \(pct(f)) (vero 59%), manca \(stima(r))")
    }
    for (libero, atteso) in [(2e9, ["Export: spazio insufficiente"]), (20e9, [])] as [(Double, [String])] {
        caso("spazio-\(Int(libero / 1e9))-GB", "nessuno a.mov=corso,b.mov=attesa") { a in
            a.spazioLibero = { _ in libero }
            for k in 0..<20 { let f = 0.4 + Double(k) * 0.01; a.applica(interpreta(coda([("Esporto “a.mov”", f), ("In sospeso Esporta file: “b.mov”", 0)]))); a.lista[0].cresce(f * 4e9); passa(a, 10) }
            print(a.mandati == atteso ? "OK  " : "ERR ", "spazio per la coda", a.mandati)
        }
    }
    caso("dieci-errori", "ROSSO " + "a.mov=errore,b.mov=errore") { a in
        for k in 0..<8 { let e = Export("x\(k).mov"); a.lista.append(e) }; for e in a.lista { a.sbaglia(e, "Spazio finito") }
        let n = a.mandati.count; a.avvisaFine(); print(n == 3 && a.mandati.last == "Export con problemi: 10 su 10" ? "OK  " : "ERR ", "tre avvisi e un riepilogo", a.mandati); a.lista.removeLast(8)
    }
    caso("chiuso-con-coda", "ROSSO a.mov=errore,b.mov=errore") { a in passa(a, 3, false); print(a.mandati == ["Export non riusciti: 2"] ? "OK  " : "ERR ", "un avviso per tutti", a.mandati) }
    caso("rosso-sparisce-se-visto", "nessuno a.mov=errore,b.mov=errore") { passa($0, 3, false); $0.lista.forEach { $0.visto = true } }
    exit(0)
}
/// Dati finti per vedere tutti i casi: --demo nella barra vera, --demo-immagini <cartella> in file. Non tocca Final Cut né il telefono.
let casiDemo: [(nome: String, sopra: String, sotto: String, tinta: NSColor?, pericolo: NSColor?, sec: Double)] = [
    ("Un solo export", "12%", "~9 min", nil, nil, 2), ("Un solo export", "38%", "~6 min", nil, nil, 2), ("Un solo export", "81%", "~2 min", nil, nil, 2),
    ("Due export in coda: il primo", "1/2 · 35%", "17% · ~14 min", nil, nil, 2.5), ("Due export in coda: il primo", "1/2 · 90%", "45% · ~8 min", nil, nil, 2.5),
    ("Due export in coda: il secondo", "2/2 · 40%", "70% · ~4 min", nil, nil, 2.5), ("Due export in coda: il secondo", "2/2 · 96%", "98% · <1 min", nil, nil, 2.5),
    ("Finiti tutti e due", "✓ 2", "", .systemGreen, nil, 4),
    ("Fermo da 5 minuti o interrotto", "66%", "~12 min", nil, .systemYellow, 4),
    ("Uno non riuscito, gli altri vanno avanti", "2/3 · 66%", "55% · ~12 min", nil, .systemRed, 4),
    ("Coda finita con un errore", "✓ 2", "", .systemGreen, .systemRed, 4),
]
func iconaDemo(_ n: Int, _ colore: NSColor) -> NSImage {
    let c = casiDemo[n]
    return c.sotto.isEmpty ? disegna(c.sopra, spazioPer: [], f: nil, tenue: false, colore: colore, tinta: c.tinta, pericolo: c.pericolo) : disegnaDue(c.sopra, c.sotto, colore: colore, pericolo: c.pericolo)
}
if args.count >= 3, args[1] == "--demo-immagini" {
    for (n, c) in casiDemo.enumerated() {
        let g = NSImage(size: NSSize(width: 900, height: 260), flipped: false) { r in
            NSColor(white: 0.12, alpha: 1).setFill(); r.fill()
            NSAttributedString(string: c.nome, attributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.lightGray]).draw(at: NSPoint(x: 40, y: 196))
            let cg = NSGraphicsContext.current!.cgContext, i = iconaDemo(n, .white); cg.translateBy(x: 40, y: 24); cg.scaleBy(x: 7, y: 7)
            i.draw(in: NSRect(origin: .zero, size: i.size)); return true
        }
        if let t = g.tiffRepresentation, let r = NSBitmapImageRep(data: t), let p = r.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: args[2] + String(format: "/%02d-%.1f.png", n, c.sec))) }
    }
    exit(0)
}
if args.count >= 2, args[1] == "--demo" {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let a = App()
    func passo(_ n: Int) {
        guard n < casiDemo.count else { a.item.isVisible = false; exit(0) }
        var c = NSColor.labelColor
        a.item.button?.effectiveAppearance.performAsCurrentDrawingAppearance { c = NSColor(cgColor: NSColor.labelColor.cgColor) ?? .labelColor }
        a.item.button?.image = iconaDemo(n, c); a.item.button?.imagePosition = .imageOnly; a.item.button?.toolTip = "Demo: " + casiDemo[n].nome; a.item.isVisible = true
        DispatchQueue.main.asyncAfter(deadline: .now() + casiDemo[n].sec) { passo(n + 1) }
    }
    DispatchQueue.main.async { passo(0) }
    app.run()
}
if args.count >= 3, args[1] == "--anteprima" {
    let casi: [(String, Double?, Bool, NSColor?)] = [("1/2 · 66%", 0.66, false, nil), ("33% · ~12 min", 0.33, true, nil), ("", nil, false, .systemGreen)]
    let g = NSImage(size: NSSize(width: 560, height: 560), flipped: false) { _ in
        for (z, (sf, c)) in [(NSColor(white: 0.16, alpha: 1), NSColor.white), (NSColor(white: 0.93, alpha: 1), NSColor.black)].enumerated() {
            sf.setFill(); NSRect(x: 0, y: z == 0 ? 280 : 0, width: 560, height: 280).fill()
            for (n, x) in casi.enumerated() {
                let i = n == 0 ? disegnaDue("2/3 · 66%", "55% · ~12 min", colore: c, pericolo: .systemRed) : n == 1 ? disegnaDue("66%", "~12 min", colore: c, pericolo: .systemYellow) : disegna(x.0, spazioPer: [], f: x.1, tenue: x.2, colore: c, tinta: x.3, pericolo: .systemRed); if z == 0 { print(Int(i.size.width), "pt") }
                let cg = NSGraphicsContext.current!.cgContext; cg.saveGState()
                cg.translateBy(x: 20, y: (z == 0 ? 280 : 0) + 186 - CGFloat(n) * 88); cg.scaleBy(x: 4, y: 4)
                i.draw(in: NSRect(x: 0, y: 0, width: i.size.width, height: 22)); cg.restoreGState()
            }
        }
        return true
    }
    if let t = g.tiffRepresentation, let r = NSBitmapImageRep(data: t), let p = r.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: args[2])) }
    exit(0)
}
let app = NSApplication.shared
let delegato = App()
app.delegate = delegato
app.setActivationPolicy(.accessory)
app.run()
