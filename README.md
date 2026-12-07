# VibroAdjust

Eigenständige Windows-Software zum Justieren, Beobachten und Optimieren von **BILZ-Schwingungsregelungen**
(Reglerkarte Festo NRK3-PI-24) über die serielle Schnittstelle. Zwei Steuerungen mit je drei Kanälen
lassen sich gleichzeitig bedienen.

## Funktionen

- Parameter lesen und senden (Kp, Tn, Sollwert, Dither, Rampe, Fenster) und die Livewerte anzeigen
- Ausrichten: alle 6 Kanäle beider Steuerungen in einer Ansicht
- Auto-Optimierung von Kp und Tn mit Sicherheitsabfrage
- Lastwechsel-Aufzeichnung und Gütekennzahlen (Log-Dateien neben der exe)
- Laden und Speichern der Parameterdateien der Originalsoftware (`.blz`, `.dat`)

## Wichtige Hinweise

- **Einsatz auf eigene Verantwortung.** Das Programm schreibt in echte Anlagen. Es gibt keine Gewährleistung.
- VibroAdjust ist eine unabhängige Software. Sie wird **nicht** von BILZ oder Festo entwickelt, geprüft
  oder freigegeben. „BILZ“ und „Festo“ sind Marken ihrer jeweiligen Inhaber und werden hier nur
  verwendet, um die Kompatibilität zu beschreiben.
- Das Kommunikationsprotokoll wurde zum Zweck der Interoperabilität durch Beobachten der seriellen
  Kommunikation ermittelt. Es enthält keinen Code der Originalsoftware.

## Bauen

Lazarus (Free Pascal 3.2.x), Windows:

```
lazbuild VibroAdjust.lpi
```

Für die Weitergabe den Build-Modus **Release** verwenden (ohne Debug-Informationen, etwa 6 statt 55 MB):

```
lazbuild -B --bm=Release VibroAdjust.lpi
```

Benötigt die Pakete LCL, TAChart und FlexiPackage sowie Ararat Synapse (Pfad in den Projektoptionen).

Die eingebetteten Dateien werden mit Python-Skripten erzeugt (nicht von Hand ändern):

- `tools\gen_logos.py` erzeugt `ulogos.pas` (Logos)
- `tools\gen_license.py` erzeugt `ulicense.pas` (Lizenztext aus `LICENSE` und `THIRD_PARTY_NOTICES.txt`)

## Lizenz

VibroAdjust steht unter der **GNU General Public License, Version 3 oder neuer** (`GPL-3.0-or-later`),
siehe [LICENSE](LICENSE). Copyright (C) 2026 JaKSo.

Der Lizenztext und die Hinweise zu Komponenten Dritter (Synapse, FlexiSwitch, Lazarus/Free Pascal,
siehe [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt)) sind in der Programmdatei eingebettet und über den
Knopf **Info / Lizenz** in der Kopfzeile abrufbar. Die exe kann deshalb allein weitergegeben werden.
Der Quelltext liegt unter <https://github.com/Beachbone/VibroAdjust>; die Programmdatei verweist im Info-Fenster darauf.
Wer eine geänderte exe weitergibt, muss den passenden Quelltext bereitstellen (GPL, Abschnitt 6).

Ausgenommen von der Lizenz sind die Programmzeichen (Messuhr und JaKSo-Zeichen): Das JaKSo-Zeichen und der
Name JaKSo gehören dem Urheber; Programm- und JaKSo-Zeichen dürfen in geänderten Fassungen nicht ohne
Zustimmung weiterverwendet werden.
