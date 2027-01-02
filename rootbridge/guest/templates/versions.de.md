## Versionsnummern

- Jeder Merge in den Hauptzweig erhöht die Versionsnummer einer Software: die letzte Stelle von selbst (3.0.1 auf 3.0.2), die mittlere bei einer
  spürbaren neuen Funktion (3.1.0), die erste bei einem Umbau oder wenn etwas Altes nicht mehr geht (4.0.0). Andere Zweige zählen nicht.
- Richte das in einem neuen Projekt gleich am Anfang ein: https://github.com/yurijde/versioning. Fehlt es in einem bestehenden, frage einmal, ob
  es eingerichtet werden soll.
- Frage vor dem Merge einer großen Änderung oder einer neuen Funktion in den Hauptzweig, welche Stelle steigen soll, und setze dann das
  Label `version:patch`, `version:minor` oder `version:major`. Entscheide das nicht selbst.
