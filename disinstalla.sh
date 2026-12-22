#!/bin/bash
# Chiude Export Final Cut e sposta tutto nel Cestino. Per non lasciare l'avvio automatico, prima spegnilo dal menu dell'icona.
pkill -x ExportFC
for a in "Export Final Cut" "Lettore Export" "Apri Attività" "Avviso Telefono"; do mv "$HOME/Applications/$a.app" "$HOME/.Trash/" 2>/dev/null; done
mv "$HOME/Library/Application Support/Export Final Cut" "$HOME/.Trash/" 2>/dev/null
echo "✓ Tolto (i file sono nel Cestino)."
