// Avviso Telefono: crea un promemoria iCloud che suona subito su iPhone (e Mac), poi si chiude.
// Il permesso Promemoria è legato a questa app: NON ricompilarla, altrimenti va ridato.
// Uso: open -n "Avviso Telefono.app" --args <file esito> <titolo> [nota] [secondi di anticipo]
import AppKit
import EventKit
let a = CommandLine.arguments
guard a.count > 2 else { exit(3) }
func esito(_ s: String) -> Never { try? (s + "\n").write(toFile: a[1], atomically: true, encoding: .utf8); exit(0) }
let nomeLista = "Avvisi Mac"
let db = EKEventStore()
func manda() {
    do {
        var lista = db.calendars(for: .reminder).first { $0.title == nomeLista && $0.source.sourceType == .calDAV }
        if lista == nil {
            let icloud = db.sources.first { $0.sourceType == .calDAV && $0.title.lowercased().contains("icloud") } ?? db.defaultCalendarForNewReminders()?.source
            guard let icloud, icloud.sourceType == .calDAV else { esito("#promemoria iCloud spenti") }
            let l = EKCalendar(for: .reminder, eventStore: db); l.title = nomeLista; l.source = icloud
            try db.saveCalendar(l, commit: true); lista = l
        }
        let r = EKReminder(eventStore: db), quando = Date().addingTimeInterval(a.count > 4 ? Double(a[4]) ?? 40 : 40)
        r.title = a[2]; r.notes = a.count > 3 && !a[3].isEmpty ? a[3] : nil; r.calendar = lista
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: quando)
        r.addAlarm(EKAlarm(absoluteDate: quando))
        try db.save(r, commit: true)
        // segna come fatti gli avvisi vecchi di questa lista (solo quelli di più di un'ora fa), così non si accumulano
        db.fetchReminders(matching: db.predicateForIncompleteReminders(withDueDateStarting: nil, ending: Date().addingTimeInterval(-3600), calendars: [lista!])) { v in
            for x in v ?? [] { x.isCompleted = true; try? db.save(x, commit: false) }
            try? db.commit(); esito("ok")
        }
    } catch { esito("#errore \(error.localizedDescription)") }
}
NSApplication.shared.setActivationPolicy(.accessory)
if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined { NSApp.activate(ignoringOtherApps: true) }
db.requestFullAccessToReminders { ok, _ in if ok { manda() } else { esito("#permesso mancante") } }
DispatchQueue.main.asyncAfter(deadline: .now() + 120) { esito("#tempo scaduto") }
NSApp.run()
