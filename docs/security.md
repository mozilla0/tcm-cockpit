# Sicherheitskonzept TCM-Cockpit

Stand: 3. Dezember 2026, nach dem Security-Review des Konzepts (Commit `0515d15`).

Das TCM-Cockpit bündelt den Zugriff auf die Konfiguration vieler Microsoft-365-Tenants. Ein Einbruch ins Cockpit würde deshalb alle angebundenen Tenants gleichzeitig treffen. Dieses Dokument beschreibt, wie das Design dieses Risiko begrenzt, und hält fest, welche Befunde des Reviews im Konzept, im Prototyp und in den Vorlagen bereits umgesetzt sind.

## Schutzziele

| Gut | Warum schützenswert |
| --- | --- |
| Identitäten des Cockpits in den Kunden-Tenants | Wer sie übernimmt, liest (Lese-App) oder ändert (Schreib-App) die Konfiguration aller Kunden |
| Snapshots und Baselines | Enthalten die komplette Sicherheitskonfiguration, inkl. Ausnahmen und Notfallkonten |
| Ausnahmen und Soll-Übernahmen | Können eine Hintertür «legalisieren» und Drift-Alarme stummschalten |
| Audit-Log | Beweismittel nach einem Vorfall |

## Bedrohungen

- Übernahme eines Operator-Kontos (Phishing, Token-Diebstahl)
- Kompromittierung des Cockpit-Hosts oder seiner Managed Identity
- Angreifer in einem einzelnen Kunden-Tenant, der die Überwachung blind machen will
- Böswillige oder fehlerhafte Insider
- Kompromittierte Abhängigkeiten (SDKs, Container-Images)

## Identitäten und Berechtigungen

| Identität | Wo | Rechte | Wann aktiv |
| --- | --- | --- | --- |
| **Lese-App** (Multi-Tenant) | Kunden-Tenants | `ConfigurationMonitoring.Read.All` (app-only) | Dauernd, nur vom Sync-Worker genutzt |
| **Schreib-App** (Multi-Tenant) | Kunden-Tenants | `ConfigurationMonitoring.ReadWrite.All` (app-only für Snapshots und Monitore; delegiert für Preview-Korrekturen) | Nur nach einer freigegebenen Aktion |
| **Onboarding-App** | Kunden-Tenant | `Application.ReadWrite.All`, `AppRoleAssignment.ReadWrite.All` (delegiert) | Nur während des Onboardings; die Berechtigung wird am Ende automatisch entfernt und die Entfernung geprüft. Alternative: PowerShell-Script, das der Kunde selbst ausführt |
| **TCM-Dienstprinzipal** | Kunden-Tenant | Leserechte pro Workload; Schreibrechte (z. B. `Policy.ReadWrite.ConditionalAccess`) nur befristet für eine freigegebene Korrektur | Leserechte dauernd, Schreibrechte höchstens 1 Stunde |
| **Login-App** (Single-Tenant) | eigener Tenant | OIDC, App-Rollen `Cockpit.Admin`, `Cockpit.Operator`, `Cockpit.Reader`, «Zuweisung erforderlich» aktiv | Bei jeder Anmeldung |

Die Lese- und die Schreib-App nutzen Managed Identities als Federated Identity Credential; es gibt keine Secrets. Der Sync-Worker hat keinen eingehenden Netzwerkzugang und eine feste ausgehende IP. Diese IP und die App-IDs erhalten die Kunden, damit sie Anmeldungen der Apps überwachen und – mit Lizenz «Workload Identities Premium» – per Conditional Access auf diese IP beschränken können. Alle Apps sind als verifizierter Herausgeber registriert.

## Vier-Augen-Prinzip

Die antragstellende Person kann nie selbst freigeben. Anträge und Freigaben stehen im Audit-Log und gehen als Ereignis an Sentinel.

| Aktion | Antrag | Freigabe | Zusätzliche Grenzen | Sentinel |
| --- | --- | --- | --- | --- |
| Ausnahme | Operator | zweite Person | Schweregrad Hoch: max. 30 Tage, nur ein Tenant | `DriftExcepted` → Prüf-Incident |
| Ist als neues Soll übernehmen | Operator | zweite Person | – | `DriftAccepted` → Prüf-Incident |
| Baseline verteilen | Operator | zweite Person | Probelauf mit erwarteten Drifts | – |
| Drift korrigieren (Preview) | Operator | zweite Person | nur Test-Tenants, PIM ≤ 1 h, Vorher-Snapshot | `RemediationApplied` → Prüf-Incident |
| Einmal anwenden (Preview) | Operator | zweite Person | nur Test-Tenants, ein Tenant pro Freigabe | `ApplyOnceExecuted` → Prüf-Incident |
| Export | Operator | zweite Person | Begründung, Empfängerschlüssel | Audit-Ereignis |

## Login und Autorisierung

- Backend-for-Frontend: Tokens bleiben im Backend, der Browser hat nur ein Session-Cookie (`HttpOnly`, `Secure`, `SameSite=Strict`) plus CSRF-Token für ändernde Aufrufe.
- Session höchstens 8 Stunden, Abmeldung nach 30 Minuten Inaktivität.
- Kritische Aktionen (Freigaben, Export, Preview-Korrekturen) verlangen einen Conditional-Access-Authentifizierungskontext, also eine frische MFA mit phishing-resistenter Methode.
- Zugriff pro Kunde ist verpflichtend: Jede Anfrage wird zentral in der Datenzugriffsschicht gegen die Tenant-Zuordnung der Person geprüft; PostgreSQL Row-Level Security verhindert Querzugriffe zusätzlich. Automatische Tests prüfen den Zugriff auf fremde IDs.

## Verschlüsselung und Datenmodell

- In PostgreSQL liegen nur Metadaten im Klartext (Tenant, Zeitpunkt, Ressourcentyp, Hash, Status).
- Snapshot- und Baseline-Inhalte liegen verschlüsselt im Blob-Speicher: pro Tenant ein Datenschlüssel (AES-256-GCM), eingepackt mit einem Hauptschlüssel im Key Vault.
- Tenant-ID, Objekt-ID und Typ fliessen als Associated Data ein; ein Inhalt von Tenant A lässt sich nicht als Inhalt von Tenant B entschlüsseln.
- Klartext gibt es nur im **Entschlüsselungs-Dienst**. Er liefert Ansichten und Diffs, nachdem er Rolle und Tenant geprüft hat, und protokolliert jeden Zugriff. Diffs werden dort im Speicher berechnet, nicht in SQL.
- Jeder Snapshot wird mit einem nicht exportierbaren Schlüssel im Key Vault signiert; Datenbank und Signaturschlüssel liegen damit in getrennten Vertrauensbereichen.
- Schlüsselrotation jährlich. Crypto-Shredding beim Offboarding: Der Tenant-Schlüssel wird gelöscht; wegen des Löschschutzes im Key Vault ist er erst nach Ablauf der Schutzfrist (7–90 Tage) endgültig weg.
- Sensible Werte (z. B. Kennwörter in Verbindungseinstellungen) werden schon beim Speichern geschwärzt.

## Erkennung

TCM prüft nur alle 6 Stunden und nur die Eigenschaften in der Baseline. Deshalb:

- Nach jedem Monitor-Lauf meldet das Cockpit pro Tenant `MonitorRunSucceeded` oder `MonitorRunFailed`. Fehlt 13 Stunden lang ein erfolgreicher Lauf oder schlägt einer fehl, entsteht ein Incident «Überwachung gestört». So fällt auf, wenn jemand dem TCM-Dienstprinzipal Rechte entzieht.
- Änderungen am TCM-Dienstprinzipal und an den Cockpit-Apps im Kunden-Tenant sind selbst ein Alarm.
- Das Entra-Audit-Log und das Unified Audit Log der Kunden-Tenants werden ergänzend in Sentinel ausgewertet; TCM ist die Soll-Ist-Kontrolle, nicht die Echtzeit-Erkennung.

## Microsoft Sentinel

- Soll/Ist-Werte stehen nie in Alerts oder Incidents; Playbooks übernehmen nur Titel, Schweregrad und Link.
- Sensible Eigenschaften (`excludeUsers`, `excludeGroups`, Weiterleitungsadressen, Kontolisten) werden beim Senden auf Anzahl und Hash reduziert (`ValueMasked = true`).
- Data Collection Endpoint nur über Private Link; Aufbewahrung 90 Tage interaktiv, 365 Tage gesamt.
- Details: [integrations/sentinel](../integrations/sentinel/README.md).

## Betrieb und Lieferkette

- Produktiv nur in Azure, Region Schweiz; Proxmox ausschliesslich für Tests mit Demo-Daten.
- Audit-Log zusätzlich in unveränderlichem Speicher (Immutable Blob) und in Sentinel.
- Container-Images mit gepinnten Basis-Images, signiert (cosign), SBOM pro Release, `govulncheck` in der CI.
- SDK-Updates per Renovate nur mit Review, kein automatisches Zusammenführen.
- Neue Ressourcentypen aus dem TCM-Schema werden nur angezeigt, nicht automatisch überwacht.
- Graph beta nur hinter Funktionsschalter mit Ablaufdatum.
- Strukturierte Logs mit Maskierung; Tokens und Konfigurationswerte werden nie geloggt.
- Frontend: React-Escaping, kein `innerHTML`, strikte Content Security Policy, Schriften selbst gehostet.

## Notfallablauf «Cockpit kompromittiert»

1. Federated Identity Credentials der Lese- und Schreib-App entfernen (sperrt alle Tenants auf einmal).
2. Apps im eigenen Tenant deaktivieren, alle Sessions der Login-App widerrufen.
3. Kunden informieren, mit App-IDs und Zeitraum für die Prüfung ihrer Anmelde-Logs.
4. Audit-Log aus dem unveränderlichen Speicher sichern, Ausnahmen und Soll-Übernahmen der letzten 30 Tage überprüfen.
5. Wiederinbetriebnahme erst nach Ursachenanalyse, mit neuen Managed Identities.

## Datenschutz

Konfigurationen enthalten Personendaten (Konten, Gruppen). Vor dem Produktivbetrieb: Auftragsbearbeitungsvertrag nach nDSG mit jedem Kunden, Datenstandort Schweiz, festgelegte Aufbewahrungsfristen. Dies ist keine Rechtsberatung; für den Vertrag eine Fachperson beiziehen.

## Umsetzungsstand der Review-Befunde

| ID | Befund | Stand |
| --- | --- | --- |
| K1 | Eine App für alle Tenants | Konzept: Lese-/Schreib-App, isolierter Worker, Notfallablauf. Umsetzung mit dem Backend |
| K2 | Schreibende Preview-Funktionen | Konzept und Prototyp: nur Test-Tenants, Vier-Augen, PIM, befristete Schreibrechte, Vorher-Snapshot |
| H1 | Onboarding hinterlässt hohe Rechte | Konzept und Prototyp: Onboarding-App mit automatischer Entfernung; kleinste ausreichende Admin-Rolle im Test-Tenant ermitteln |
| H2 | Ausnahmen ohne zweite Person | Prototyp: Vier-Augen, Grenzen für Schweregrad Hoch; Sentinel: Regel «Cockpit-Aktion» |
| H3 | Blinde Flecken der Erkennung | Prototyp: Hinweis «Überwachung gestört»; Sentinel: Regel «Überwachung gestört»; Konzept: Audit-Logs |
| H4 | Verschlüsselungskonzept nicht schlüssig | Konzept: Metadaten/Inhalte getrennt, Entschlüsselungs-Dienst, Signatur im Key Vault |
| H5 | Sensible Werte in Sentinel | Sentinel-Vorlage: keine Werte im Incident, Maskierung, kürzere Aufbewahrung |
| H6 | Mandantentrennung | Konzept: verpflichtende Tenant-Zuordnung, Row-Level Security, Tests |
| M1 | Session und erneute Anmeldung | Konzept: Authentifizierungskontext, Session-Grenzen, CSRF |
| M2 | Audit-Log änderbar | Konzept: unveränderlicher Speicher und Sentinel |
| M3 | Betrieb auf Proxmox | Konzept: produktiv nur Azure Schweiz |
| M4 | Lücken in der Sentinel-Regel, öffentlicher Endpunkt | Sentinel-Vorlage: Fenster 1 h mit Doppelprüfung, Private Link als Standard |
| M5 | Exporte | Konzept und Prototyp: Export nur auf Antrag mit Freigabe |
| M6 | Lieferkette | Konzept: Signatur, Pinning, Review statt Automerge, neue Typen nur anzeigen |
| M7 | Graph beta | Konzept: Funktionsschalter mit Ablaufdatum, nur Test-Tenants |
| M8 | Datenschutz | Konzept: Region, Aufbewahrung, Vertrag; offen bis zum ersten Kunden |
| N1 | Repo-Schutz | `SECURITY.md` vorhanden; Branch-Schutz und Secret Scanning ab dem ersten Produktivcode |
| N2 | Google Fonts im Prototyp | Bewusst belassen (nur Prototyp); im Produkt selbst gehostet |
| N3 | XSS über fremde Namen | Konzept: Escaping, kein `innerHTML`, CSP |
| N4 | Logging | Konzept: Maskierung, keine Tokens |
| N5 | Wöchentliche Prüfaufgabe | Nur Lesen und Melden, keine Schreibrechte ins Repo |
