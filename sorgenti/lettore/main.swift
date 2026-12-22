// Lettore Export: legge gli elementi di una finestra di un'app (di solito "Attività in background" di Final Cut)
// e li scrive in un file di testo, poi si chiude. Se lo ricompili, il permesso Accessibilità va ridato.
// Uso: open -n "Lettore Export.app" --args <file> <pid> [titolo finestra, "" = tutte] [max elementi] [timeout s]
import AppKit
let a = CommandLine.arguments
let uscita = a.count > 1 ? a[1] : NSHomeDirectory() + "/Library/Application Support/Export Final Cut/ax.txt"
func scrivi(_ r: [String]) { try? r.joined(separator: "\n").write(toFile: uscita, atomically: true, encoding: .utf8) }
guard AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) else { scrivi(["#permesso mancante"]); exit(2) }
guard a.count > 2, let pid = Int32(a[2]) else { scrivi(["#manca il pid"]); exit(3) }
let filtro = a.count > 3 ? a[3].lowercased() : ""
let massimo = a.count > 4 ? Int(a[4]) ?? 3000 : 3000
let attesa = a.count > 5 ? Float(a[5]) ?? 1 : 1
// se qualcosa si blocca, si chiude comunque
DispatchQueue.global().asyncAfter(deadline: .now() + 8) { scrivi(["#tempo scaduto"]); exit(4) }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, attesa)
func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
func s(_ e: AXUIElement, _ k: String) -> String {
    guard let v = attr(e, k) else { return "" }
    if let x = v as? String { return x }
    if let n = v as? NSNumber { return n.stringValue }
    return ""
}
var righe: [String] = [], n = 0
func giro(_ e: AXUIElement, _ d: Int) {
    n += 1; if d > 30 || n > massimo { return }
    let t = [s(e, "AXTitle"), s(e, "AXDescription"), s(e, "AXValue"), s(e, "AXHelp"), s(e, "AXMinValue"), s(e, "AXMaxValue")]
    righe.append("\(d)\t\(s(e, "AXRole"))\t" + t.joined(separator: "\t"))
    for c in (attr(e, "AXChildren") as? [AXUIElement]) ?? [] { giro(c, d + 1) }
}
let finestre = (attr(app, "AXWindows") as? [AXUIElement]) ?? []
for w in finestre where filtro.isEmpty || s(w, "AXTitle").lowercased().contains(filtro) { giro(w, 0) }
righe.insert("#elementi \(n) finestre \(finestre.count) ts \(Int(Date().timeIntervalSince1970))", at: 0)
scrivi(righe)
exit(0)
