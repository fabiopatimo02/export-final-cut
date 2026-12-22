// Apri Attività: se la finestra "Attività in background" di Final Cut è chiusa la apre, apre la freccetta di Condividi
// e la riduce nel Dock, dove si può leggere lo stesso. Non porta Final Cut davanti. Poi si chiude.
// Il permesso Accessibilità è legato a questa app: se la ricompili va ridato.
// Uso: open -g -n "Apri Attività.app" --args <file esito> <pid> [chiedi]
import AppKit
let a = CommandLine.arguments
guard a.count > 2, let pid = Int32(a[2]) else { exit(3) }
func esito(_ s: String) -> Never { try? s.write(toFile: a[1], atomically: true, encoding: .utf8); exit(0) }
guard AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: a.contains("chiedi")] as CFDictionary) else { esito("#permesso") }
DispatchQueue.global().asyncAfter(deadline: .now() + 12) { esito("#tempo scaduto") }
let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 3)
func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
func testo(_ e: AXUIElement, _ k: String) -> String { attr(e, k) as? String ?? "" }
func figli(_ e: AXUIElement) -> [AXUIElement] { attr(e, "AXChildren") as? [AXUIElement] ?? [] }
let nome = "attività in background"
func finestra() -> AXUIElement? { (attr(app, "AXWindows") as? [AXUIElement] ?? []).first { testo($0, "AXTitle").lowercased() == nome } }
if finestra() != nil { esito("già aperta") }
guard let barra = attr(app, "AXMenuBar") else { esito("#nessun menu") }
var voce: AXUIElement?
for m in figli(barra as! AXUIElement).reversed() where voce == nil {        // il menu Finestra è verso la fine
    for l in figli(m) { if let v = figli(l).first(where: { testo($0, "AXTitle").lowercased() == nome }) { voce = v; break } }
}
guard let voce else { esito("#voce di menu non trovata") }
AXUIElementPerformAction(voce, kAXPressAction as CFString)                  // una volta sola: se Final Cut è lento aspetto e basta
for _ in 0..<30 {
    Thread.sleep(forTimeInterval: 0.2)
    guard let w = finestra() else { continue }
    func apri(_ e: AXUIElement, _ d: Int) -> Bool {
        let f = figli(e)
        if f.contains(where: { testo($0, "AXValue") == "Condividi" }), let t = f.first(where: { testo($0, "AXRole") == "AXDisclosureTriangle" }) {
            if (attr(t, "AXValue") as? NSNumber)?.intValue == 0 { AXUIElementPerformAction(t, kAXPressAction as CFString) }; return true
        }
        return d < 6 && f.contains { apri($0, d + 1) }
    }
    let freccetta = apri(w, 0); Thread.sleep(forTimeInterval: 0.3)
    let r = AXUIElementSetAttributeValue(w, "AXMinimized" as CFString, kCFBooleanTrue)
    esito("aperta" + (freccetta ? "" : ", senza freccetta") + (r == .success ? "" : ", non ridotta"))
}
esito("#la finestra non si è aperta")
