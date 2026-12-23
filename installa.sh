#!/bin/bash
# Compila Export Final Cut e lo mette in ~/Applications.
# Serve: macOS 13+ (14+ per gli avvisi sull'iPhone) e Xcode Command Line Tools (xcode-select --install).
set -e
QUI="$(cd "$(dirname "$0")" && pwd)"; DEST="${DEST:-$HOME/Applications}"
app() {   # sorgente, nome dell'app, eseguibile; il Info.plist arriva dall'ingresso
  local A="$DEST/$2.app"; mkdir -p "$A/Contents/MacOS"
  echo "→ Compilo $2…"; swiftc -O "$QUI/sorgenti/$1/main.swift" -o "$A/Contents/MacOS/$3"
  cat > "$A/Contents/Info.plist"; codesign --force --sign - "$A" >/dev/null 2>&1
}
[ -z "$SOLO_COMPILA" ] && pkill -x ExportFC || true
app app "Export Final Cut" ExportFC <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.exportfinalcut.app</string>
<key>CFBundleName</key><string>Export Final Cut</string>
<key>CFBundleExecutable</key><string>ExportFC</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.6</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# Queste hanno i permessi: ricompilarle li farebbe perdere, quindi si creano solo se mancano.
[ -d "$DEST/Lettore Export.app" ] || app lettore "Lettore Export" Lettore <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.exportfinalcut.lettore</string>
<key>CFBundleName</key><string>Lettore Export</string>
<key>CFBundleExecutable</key><string>Lettore</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.6</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
[ -d "$DEST/Apri Attività.app" ] || app apri "Apri Attività" ApriAttivita <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.exportfinalcut.apri-attivita</string>
<key>CFBundleName</key><string>Apri Attività</string>
<key>CFBundleExecutable</key><string>ApriAttivita</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.6</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
[ -d "$DEST/Avviso Telefono.app" ] || app avviso "Avviso Telefono" AvvisoTelefono <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.exportfinalcut.avviso-telefono</string>
<key>CFBundleName</key><string>Avviso Telefono</string>
<key>CFBundleExecutable</key><string>AvvisoTelefono</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.6</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSRemindersFullAccessUsageDescription</key><string>Serve per avvisarti sull'iPhone quando un export finisce o va in errore.</string>
</dict></plist>
P
[ -n "$SOLO_COMPILA" ] && exit 0
open "$DEST/Export Final Cut.app"
echo "✓ Fatto. L'icona compare quando Final Cut esporta."
echo "  Al primo export consenti l'Accessibilità a Lettore Export e Apri Attività: Impostazioni di Sistema → Privacy e sicurezza → Accessibilità."
