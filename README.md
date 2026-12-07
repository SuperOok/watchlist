# Matchlist

iPhone-App (SwiftUI, iOS 17+) für eine gemeinsame Streaming-Watchlist zweier Personen.

## Konzept

| Bereich | Inhalt |
|---|---|
| **Entdecken** | Zwei Bereiche: **Von Partner:in** (offene Vorschläge der anderen Person, Anzahl als Badge am Tab) und **Streaming** (aktuell im Abo verfügbare Titel der eigenen Dienste via TMDB, Region DE). Filter: Alle/Filme/Serien und Genre; bei Streaming zusätzlich Sortierung. Pro Titel: „Will ich sehen“, „Eher nicht“, „Schon gesehen“. |
| **Gemeinsam** | Titel, die beide sehen wollen (Match). |
| **Einzeln** | Titel, die nur eine Person sehen will (Umschalter oben). |
| **Archiv** | „Gesehen“ (Zusammen / Ich / Partner:in) mit Popcorn-Bewertung (1–5) und „Abgelehnt“; sortierbar nach Datum, Bewertung, Bewertungsdatum oder alphabetisch. |

Jede Person hat pro Titel eine Entscheidung, die im Eintrag oder per Wischgeste jederzeit geändert werden kann. Ein Match entsteht, sobald beide „Will ich sehen“ gewählt haben.

Ein Match wird mit einer Animation angezeigt (sie ist auch das App-Icon, siehe `tools/`): zwei Hände greifen gleichzeitig in eine Popcorntüte. Beim Start erscheint „Watchlist“ über dieser Animation, das W dreht sich zum M – „Matchlist“.

**Teilen aus Streaming-Apps:** Über „Teilen → Watchlist“ (Netflix, Disney+, Apple TV, Prime Video, Safari) erkennt die Share Extension Titel und Dienst aus Link bzw. Text, sucht den Treffer bei TMDB und merkt ihn vor. Die App übernimmt gemerkte Titel beim nächsten Öffnen.

Pro Titel: Titel, Art, Jahr, Genre, Streaming-Dienst(e), Länge, IMDb- und Rotten-Tomatoes-Bewertung, YouTube-Trailer, Zusammenfassung, wer ihn hinzugefügt hat. Alle Listen lassen sich nach Streaming-Dienst filtern.

## Architektur

- **Sync:** Core Data + `NSPersistentCloudKitContainer` mit privatem und geteiltem Store. Eine Person lädt über *Einstellungen → Partner:in einladen* ein (CloudKit-Share, Versand per Nachricht). Nach Annahme arbeiten beide auf derselben CloudKit-Zone; zuvor privat angelegte Titel der eingeladenen Person werden automatisch übernommen.
- **Datenmodell:** `Household` → `Title` (`WatchTitle`) → `Vote` (Entscheidung + Popcorn-Bewertung je Person). Getrennte Vote-Datensätze vermeiden Schreibkonflikte zwischen den Geräten.
- **Share Extension:** Target `WatchlistShare`; Austausch mit der App über die App Group `group.de.hfuhrmann.Watchlist` (Warteschlange `ShareInbox`, API-Keys, Dienstauswahl). Gemeinsamer Code liegt in `Shared/`.
- **Doppelte Einträge:** Fügen beide denselben Titel vor dem Sync hinzu, werden die Einträge zusammengeführt und als beidseitiger Daumen hoch gewertet.
- **Metadaten:** TMDB (Suche, Poster, Genres, Länge, Trailer, Streaming-Anbieter in DE via JustWatch-Daten) und OMDb (IMDb/Rotten Tomatoes). Beide Keys sind kostenlos und werden in den Einstellungen hinterlegt. Ohne Keys funktioniert die manuelle Eingabe.

## Einrichtung

1. `Watchlist.xcodeproj` öffnen, unter *Signing & Capabilities* das (bezahlte) Developer-Team wählen.
2. Bundle-IDs (`de.hfuhrmann.Watchlist`, `de.hfuhrmann.Watchlist.Share`), iCloud-Container `iCloud.de.hfuhrmann.Watchlist` und App Group `group.de.hfuhrmann.Watchlist` ggf. anpassen (Container-ID auch in `PersistenceController.cloudKitContainerID`, App Group in `AppGroup.identifier` und beiden `.entitlements`-Dateien). Das Team muss für beide Targets gesetzt werden.
3. Auf beiden iPhones installieren (beide mit eigener Apple-ID bei iCloud angemeldet).
4. Vor der Veröffentlichung per TestFlight: im CloudKit-Dashboard das Schema von *Development* nach *Production* deployen.

Simulator-Test mit Beispieldaten: Startargument `-seedDemo` (nur Debug).

## Grenzen

- Netflix, Disney+ und Apple TV bieten keine öffentliche Schnittstelle zum Auslesen persönlicher Merklisten; ein automatischer Import aus den Streaming-Profilen ist nicht möglich. Ersatz: Teilen-Erweiterung und „Entdecken“.
- Die Verfügbarkeitsdaten (TMDB/JustWatch) können einige Tage hinterherhinken. Netflix-Links enthalten keinen Titel; beim Teilen nur eines Netflix-Links muss der Titel in der Extension eingetippt werden.
