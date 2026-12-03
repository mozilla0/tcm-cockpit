# TCM-Cockpit

**Eine Weboberfläche für Microsoft 365 Tenant Configuration Management (TCM): Konfigurationen mehrerer Kunden-Tenants sichern, vergleichen und auf Drift überwachen – ohne PowerShell.**

TCM ist der von Microsoft unterstützte Nachfolger-Ansatz zu Microsoft365DSC und als Graph-API (v1.0) verfügbar. Es liefert Snapshots, Baselines und Drift-Erkennung für Entra, Exchange Online, Intune, Teams, Defender und Purview, aber keine Oberfläche, keine lange Historie und keine Mandantenfähigkeit. Genau das ergänzt das TCM-Cockpit.

Seit November 2026 gibt es in Graph **beta** (Preview) zusätzlich Drift-Korrektur (`remediate`), den Monitor-Modus `applyOnce` und versionierte Vorlagen (`configurationTemplate`). Das Cockpit nutzt diese Funktionen als klar markierte Preview, siehe [Korrigieren und einmal anwenden](#korrigieren-und-einmal-anwenden-preview).

> **Status:** Konzept und klickbarer Prototyp mit simulierten Daten. Noch kein Produktivcode.
> Prototyp lokal öffnen: [`docs/prototype/index.html`](docs/prototype/index.html)

![Übersicht über alle Tenants](docs/screenshots/01-uebersicht.png)

---

## Inhalt

- [Funktionen](#funktionen)
- [Screenshots](#screenshots)
- [Architektur](#architektur)
- [Abläufe](#abläufe)
- [Drifts ausnehmen](#drifts-ausnehmen)
- [Korrigieren und einmal anwenden (Preview)](#korrigieren-und-einmal-anwenden-preview)
- [Microsoft Sentinel](#microsoft-sentinel)
- [Sicherheit](#sicherheit)
- [TCM-Limiten](#tcm-limiten)
- [Prototyp und Screenshots erzeugen](#prototyp-und-screenshots-erzeugen)
- [Repo-Struktur](#repo-struktur)
- [Roadmap](#roadmap)

## Funktionen

| Funktion | Ersetzt / ergänzt |
| --- | --- |
| **Mehrere Tenants** mit geführtem Onboarding per Admin-Consent | Ein Skript pro Kunde |
| **Snapshots** per Klick, dauerhaftes Archiv (TCM löscht nach 7 Tagen) | `Export-M365DSCConfiguration` |
| **Vergleich** zweier beliebiger Stände, auch aus dem Archiv | `New-M365DSCDeltaReport` |
| **Baselines** aus Snapshot, Katalog oder M365DSC-Import, versioniert, mit Parametern pro Tenant | Handgeschriebene `.ps1`-Konfigurationen |
| **Drift-Übersicht** über alle Kunden mit Soll/Ist, Verlauf und Schweregrad | TCM-Rohdaten via Graph |
| **Ausnahmen** mit Begründung, Ablaufdatum und Vier-Augen-Freigabe | – |
| **Überwachung der Überwachung:** Alarm, wenn Monitor-Läufe fehlschlagen oder ausbleiben | – |
| **Drift korrigieren** (Preview, nur Test-Tenants, nach Freigabe, nur unterstützte Ressourcentypen) | Manuelles Zurücksetzen im Admin Center |
| **Baseline einmal anwenden** (`applyOnce`, Preview, ein Test-Tenant pro Freigabe) | `Start-DscConfiguration` |
| **TCM-Vorlagen** (`configurationTemplate`, Preview) als gemeinsame Quelle für mehrere Monitore | – |
| **Microsoft Sentinel**: Incidents für Drifts, Cockpit-Aktionen und gestörte Überwachung, ohne sensible Werte | – |
| **Kontingent-Anzeige** für die TCM-Limiten pro Tenant | – |

## Screenshots

Alle Bilder stammen aus dem Prototyp mit acht simulierten Tenants.

| | |
| --- | --- |
| **Snapshots eines Tenants** – Archivstände älter als 7 Tage bleiben erhalten<br>![Snapshots](docs/screenshots/02-snapshots.png) | **Historischer Stand** – Abweichungen zum heutigen Stand markiert<br>![Archivstand](docs/screenshots/03-archivstand.png) |
| **Vergleich zweier Stände** – geändert, neu, entfernt<br>![Vergleich](docs/screenshots/04-vergleich.png) | **Drift-Detail** – Soll/Ist, Verlauf, Sentinel-Status<br>![Drift-Detail](docs/screenshots/07-drift-detail.png) |
| **Ausnahme erfassen** – Begründung, Dauer, Geltungsbereich<br>![Ausnahme erfassen](docs/screenshots/08-ausnahme-erfassen.png) | **Aktive Ausnahme**<br>![Ausnahme aktiv](docs/screenshots/09-ausnahme-aktiv.png) |
| **Baseline-Assistent** – Ressourcen und Soll-Werte wählen<br>![Baseline Ressourcen](docs/screenshots/05-baseline-ressourcen.png) | **Simulierter Monitor-Lauf** – neue und behobene Drifts<br>![Simulation](docs/screenshots/10-simulation.png) |
| **Vier-Augen-Prinzip** – Antrag wartet auf Freigabe durch eine zweite Person<br>![Vier-Augen](docs/screenshots/13-vier-augen.png) | **Drift korrigieren (Preview)** – nur Test-Tenants, Ablauf mit PIM und Vorher-Snapshot<br>![Drift korrigieren](docs/screenshots/11-drift-korrigieren.png) |
| **Einmal anwenden (Preview)** – nur Test-Tenants, Freigabe nötig<br>![Einmal anwenden](docs/screenshots/12-einmal-anwenden.png) | |

<details>
<summary>Baseline-Assistent, Schritt 3: Tenants zuweisen und TCM-Request</summary>

![Baseline zuweisen](docs/screenshots/06-baseline-zuweisen.png)
</details>

## Architektur

Ein Go-Backend spricht als einzige Komponente mit Microsoft Graph. Der Sync-Worker liest mit einer reinen Lese-App; geschrieben wird nur über eine getrennte Schreib-App und nur nach freigegebenen Aktionen. Klartext von Konfigurationen gibt es nur im Entschlüsselungs-Dienst. Die Oberfläche liest aus der eigenen Datenbank – dadurch bleibt Historie erhalten, die TCM längst gelöscht hat. Details: [Sicherheitskonzept](docs/security.md).

```mermaid
flowchart LR
    subgraph Benutzer
        B["Browser<br/>React · Fluent UI v9"]
    end
    subgraph Cockpit["TCM-Cockpit (Azure Container Apps, Region Schweiz)"]
        API["Cockpit-API (Go)<br/>REST · Login Entra ID · Freigaben"]
        W["Sync-Worker (Go)<br/>alle 6 h · kein eingehender Zugang"]
        DEC["Entschlüsselungs-Dienst<br/>einziger Ort mit Klartext"]
    end
    subgraph Daten
        DB[("PostgreSQL<br/>Metadaten · Row-Level Security")]
        BLOB[("Blob-Speicher<br/>Inhalte verschlüsselt")]
        KV["Key Vault<br/>Hauptschlüssel · Signaturschlüssel"]
        AUD[("Audit-Log<br/>unveränderlich")]
    end
    subgraph Microsoft
        ENTRA["Entra ID<br/>SSO · App-Rollen"]
        G["Graph TCM API v1.0"]
        T["Kunden-Tenants<br/>TCM-Dienstprinzipal"]
        S["Microsoft Sentinel"]
    end

    B -- HTTPS, Session-Cookie --> API
    B -. OIDC + PKCE .-> ENTRA
    API -- Jobs --> W
    API --> DB
    API -- Ansicht, Diff --> DEC
    API --> AUD
    W --> DB
    W -- verschlüsselt ablegen --> BLOB
    DEC --> BLOB
    DEC -- Schlüssel auspacken --> KV
    W -- "Lese-App (app-only)" --> G
    API -- "Schreib-App, nur nach Freigabe" --> G
    API -. "delegiert, beta, nur Test-Tenants" .-> G
    G -- liest Konfiguration --> T
    W -- Drifts, Aktionen, Läufe --> S
```

| Baustein | Wahl | Begründung |
| --- | --- | --- |
| Backend | Go | Speichersicher, offizielle SDKs (msgraph-sdk-go, MSAL Go), ein statisches Binary, einfache Parallelität über viele Tenants |
| Frontend | React, TypeScript, Fluent UI v9 | Wirkt wie das M365 Admin Center |
| Datenbank | PostgreSQL (nur Metadaten), Inhalte verschlüsselt im Blob-Speicher | Klartext nur im Entschlüsselungs-Dienst; Row-Level Security pro Tenant |
| Login | Entra ID, OIDC mit PKCE, Backend-for-Frontend | Keine Tokens im Browser, MFA über Conditional Access |
| Zugriff Kunden | Lese-App (`ConfigurationMonitoring.Read.All`) für den Abgleich, getrennte Schreib-App nur nach Freigabe; Managed Identity als Federated Credential | Kein Secret; eine übernommene Lese-Identität kann nichts ändern |

## Abläufe

### Drift-Lebenszyklus

```mermaid
stateDiagram-v2
    [*] --> Aktiv: Monitor-Lauf erkennt Abweichung
    Aktiv --> Behoben: Wert wieder wie Soll
    Aktiv --> Beantragt: Ausnahme, Soll-Übernahme oder Korrektur beantragt
    Beantragt --> Aktiv: abgelehnt oder zurückgezogen
    Beantragt --> Ausgenommen: Freigabe Ausnahme (zweite Person)
    Beantragt --> Behoben: Freigabe Korrektur (Preview, Test-Tenant)
    Beantragt --> [*]: Freigabe Soll-Übernahme (Baseline-Version +1)
    Ausgenommen --> Aktiv: Ausnahme abgelaufen oder aufgehoben
    Ausgenommen --> Behoben: Wert wieder wie Soll
    Behoben --> [*]
```

### Onboarding eines Tenants (ca. 15 Minuten)

```mermaid
sequenceDiagram
    autonumber
    actor A as Admin Cockpit
    participant C as TCM-Cockpit
    actor K as Admin Kunde
    participant E as Entra ID Kunde
    participant G as Graph TCM
    A->>C: Kunde + Domain erfassen
    C->>E: Tenant-ID über OpenID-Metadaten ermitteln
    C-->>K: Consent-Link
    K->>E: Admin-Consent Lese-App (Read.All) und Schreib-App (ReadWrite.All)
    K->>C: einmalige Anmeldung über die Onboarding-App
    C->>E: TCM-Dienstprinzipal + «M365 Admin Services» anlegen, Leserechte pro Workload
    Note over C: Datenschlüssel für Tenant erzeugen
    C->>G: Test-Snapshot (wenige Ressourcen pro Workload)
    G-->>C: OK / fehlende Rechte konkret benannt
    C->>E: Berechtigung der Onboarding-App entfernen und Entfernung prüfen
    A->>C: Baselines + Parameter zuweisen (Freigabe durch zweite Person)
    C->>G: Monitore anlegen, erster vollständiger Snapshot
```

### Woher Baselines kommen

1. **Aus einem Snapshot** eines sauber konfigurierten Referenz-Tenants: Ressourcen anhaken, kundenspezifische Werte als Parameter (`{breakGlassAccount}`) markieren.
2. **Aus einem Katalog** geprüfter Bausteine (z. B. Microsoft-Empfehlungen).
3. **Import aus Microsoft365DSC oder JSON:** TCM-Ressourcen verwenden dieselben Eigenschaften wie M365DSC (`Identity`, `Ensure` …), bestehende Konfigurationen lassen sich übernehmen.

Das Cockpit prüft vor dem Anlegen das Tageskontingent und erstellt pro Tenant einen Monitor:

```json
POST /v1.0/admin/configurationManagement/configurationMonitors
{
  "displayName": "M365 Grundschutz v3",
  "parameters": { "breakGlassAccount": "bg-admin@muster.example" },
  "baseline": {
    "displayName": "M365 Grundschutz",
    "resources": [
      {
        "displayName": "Remote-Domain «Default»",
        "resourceType": "microsoft.exchange.remotedomain",
        "properties": { "Identity": "Default", "AutoForwardEnabled": false, "Ensure": "Present" }
      }
    ]
  }
}
```

## Drifts ausnehmen

Nicht jede Abweichung ist ein Problem. Drifts lassen sich auf zwei Arten akzeptieren:

| Weg | Wann | Wirkung |
| --- | --- | --- |
| **Ausnahme** | Abweichung ist vorübergehend oder bewusst, soll aber sichtbar bleiben | Begründung (Pflicht) und Freigabe durch eine zweite Person. Dauer 30/90/180 Tage, nur dieser Tenant oder alle Tenants mit der Baseline; bei Schweregrad Hoch höchstens 30 Tage und nur dieser Tenant. Keine Drift-Meldung mehr, aber ein Prüf-Incident in Sentinel; erscheint im Monatsbericht. Nach Ablauf wieder aktiv. |
| **Ist als neues Soll übernehmen** | Abweichung soll dauerhaft gelten | Freigabe durch eine zweite Person, dann neue Baseline-Version oder Parameter für diesen Tenant. TCM meldet die Eigenschaft nicht mehr; Sentinel erhält einen Prüf-Incident. |

Die antragstellende Person kann nie selbst freigeben. Ausnahmen werden nur im Cockpit verwaltet. Würde stattdessen die TCM-Baseline geändert, löscht TCM alle bisherigen Resultate und Drifts dieses Monitors – das Cockpit archiviert sie in diesem Fall vorher.

## Korrigieren und einmal anwenden (Preview)

Diese Funktionen gibt es nur in Graph **beta**; das Cockpit verwendet dafür `msgraph-beta-sdk-go` neben `msgraph-sdk-go` und kennzeichnet sie in der Oberfläche als Preview.

| Funktion | Graph-Aufruf | Verhalten im Cockpit |
| --- | --- | --- |
| **Drift korrigieren** | `POST /beta/admin/configurationManagement/configurationDrifts/{id}/remediate` | Läuft synchron für eine Ressource und liefert ein `configurationDriftRemediationResult`. Erfolg: Drift wird in TCM `fixed`, Sentinel-Incident geschlossen. Fehler: Drift bleibt `active`, Fehlermeldung im Drift-Detail. |
| **Einmal anwenden** | `configurationMonitor` mit `"mode": "applyOnce"` | Setzt die Baseline einmalig als Hintergrundjob im Namen des Admins. Jede Ressource zählt **einmal** gegen das Tageskontingent von 800 (bei `monitorOnly` viermal). |
| **Vorlagen** | `POST /beta/admin/configurationManagement/configurationTemplates` | Wiederverwendbare, versionierte Baseline (max. 3 Versionen, `versions/latest` = neueste), die Monitore referenzieren. Optional im Baseline-Assistenten. |

**Berechtigungen (drei Beteiligte):** `remediate` und `applyOnce` gehen **nur delegiert**, nicht app-only. Nötig sind:

1. die Schreib-App mit `ConfigurationMonitoring.ReadWrite.All` (delegiert),
2. der TCM-Dienstprinzipal mit **delegierten** Workload-Rechten (z. B. `Policy.ReadWrite.ConditionalAccess`, `Exchange.Manage`) zusätzlich zu den App-Rechten fürs Überwachen,
3. der angemeldete Benutzer mit der passenden Admin-Rolle im Kunden-Tenant (z. B. Conditional Access Administrator).

**Schutzmassnahmen:** Weil diese Funktionen Kunden-Tenants verändern, gelten zusätzliche Regeln:

- Standardmässig nur für Tenants freigeschaltet, die als Test-Tenant markiert sind; produktiv erst nach allgemeiner Verfügbarkeit in v1.0.
- Jede Korrektur und jedes `applyOnce` braucht einen Antrag und die Freigabe durch eine zweite Person; `applyOnce` immer nur für einen Tenant pro Freigabe.
- Die Admin-Rolle wird per PIM bzw. GDAP für höchstens eine Stunde aktiviert; das Cockpit speichert keine Refresh-Tokens.
- Das delegierte Schreibrecht am TCM-Dienstprinzipal wird nur für die Dauer der Aktion vergeben und danach wieder entfernt.
- Vor jeder Änderung erstellt das Cockpit einen Snapshot der betroffenen Ressourcen als Rückfallpunkt; jede Ausführung erzeugt einen Prüf-Incident in Sentinel.

**Unterstützte Ressourcen (Stand 17.11.2026):** nur Teilmengen von Copilot (20 OCPS-Einstellungen), Agents (3), Exchange (11) und Entra (15). Was sich überwachen lässt, lässt sich nicht automatisch auch korrigieren. Das Cockpit führt eine Liste der unterstützten Typen und zeigt «Drift korrigieren» bzw. «Einmal anwenden» nur dort an; bei anderen Typen bleibt «Ist als neues Soll übernehmen» oder das Admin Center.

## Microsoft Sentinel

Ereignisse gehen über die Azure Monitor Logs Ingestion API (über Private Link) in die Tabelle `TCMDrift_CL`. Drei Analyseregeln erzeugen Incidents: pro neuem Drift, für jede Ausnahme, Soll-Übernahme oder Korrektur (Prüf-Incident) und wenn die Überwachung eines Tenants ausfällt. Soll/Ist-Werte stehen nie im Incident; sensible Werte wie Ausnahme-Konten werden schon beim Senden maskiert.

Vorlage (Bicep), KQL-Regel, Abfragen und Go-Beispiel: [`integrations/sentinel/`](integrations/sentinel/README.md)

## Sicherheit

Das Cockpit ist ein lohnendes Ziel, weil es Zugriff auf viele Tenants bündelt. Die Massnahmen aus dem Security-Review sind im [Sicherheitskonzept](docs/security.md) beschrieben; Schwachstellen bitte gemäss [SECURITY.md](SECURITY.md) melden.

- **Getrennte Identitäten:** Lese-App für den Abgleich, Schreib-App nur nach Freigabe, Onboarding-App mit automatisch entfernten Rechten. Managed Identity statt Secrets; feste ausgehende IP, damit Kunden Conditional Access für Workload-Identitäten nutzen können.
- **Vier-Augen-Prinzip:** für Ausnahmen, Soll-Übernahmen, Korrekturen, `applyOnce` und das Verteilen von Baselines.
- **Login:** Single-Tenant-App, OIDC mit PKCE, Backend-for-Frontend (Session-Cookie `HttpOnly`, `Secure`, `SameSite=Strict`), App-Rollen über Entra-Gruppen, Zugriff pro Kunde verpflichtend, Authentifizierungskontext (erneute MFA) für kritische Aktionen.
- **Verschlüsselung:** Envelope-Verschlüsselung pro Tenant (AES-256-GCM) mit Tenant-Bindung über Associated Data; Klartext nur im Entschlüsselungs-Dienst; Signatur mit nicht exportierbarem Schlüssel im Key Vault.
- **Erkennung:** Alarm bei fehlgeschlagenen oder ausbleibenden Monitor-Läufen; Audit-Logs der Kunden-Tenants ergänzen die 6-Stunden-Prüfung.
- **Nachvollziehbarkeit:** unveränderliches Audit-Log, Prüf-Incidents in Sentinel für jede Aktion, die einen Drift akzeptiert oder Konfiguration ändert.
- **Notfall:** dokumentierter Ablauf «Cockpit kompromittiert», der die Apps in allen Tenants mit einem Schritt sperrt.

## TCM-Limiten

| Limite (pro Tenant) | Wert |
| --- | --- |
| Monitore | 30 |
| Überwachte Ressourcen | 800 pro Tag über alle Monitore (Ressourcen × 4 Läufe) |
| Monitor-Intervall | fix 6 Stunden |
| `applyOnce` (Preview) | zählt jede Ressource einmal gegen die 800 pro Tag |
| Versionen pro TCM-Vorlage (Preview) | 3 |
| Snapshot-Volumen | 20'000 Ressourcen pro Monat |
| Sichtbare Snapshot-Jobs | 12 |
| Aufbewahrung Snapshots in TCM | 7 Tage |
| Aufbewahrung behobener Drifts in TCM | 30 Tage |

Neue Ressourcentypen erkennt das Cockpit ohne Code-Änderung aus dem TCM-Monitor-Schema und zeigt sie an; überwacht werden sie erst, wenn jemand sie in eine Baseline aufnimmt; neue API-Funktionen kommen per SDK-Update (Renovate, CI gegen Test-Tenant). Die Liste der korrigierbaren Typen muss nachgeführt werden, solange Microsoft sie nicht über die API liefert.

## Prototyp und Screenshots erzeugen

Der Prototyp ist eine einzelne HTML-Datei ohne Build-Schritt und ohne Server:

```bash
xdg-open docs/prototype/index.html      # oder im Browser öffnen
```

`docs/prototype/Main.dc.html` ist die Quelle aus dem Design-Canvas. Nach Änderungen daran:

```bash
python3 scripts/build_prototype.py                         # erzeugt docs/prototype/index.html
pip install playwright && playwright install chromium
python3 scripts/screenshots.py                             # erzeugt docs/screenshots/*.png
python3 scripts/screenshots.py --chrome /usr/bin/google-chrome   # mit lokalem Chrome
```

## Repo-Struktur

```
tcm-cockpit/
├── README.md
├── SECURITY.md                   # Schwachstellen melden
├── docs/
│   ├── security.md               # Sicherheitskonzept und Umsetzungsstand
│   ├── prototype/
│   │   ├── Main.dc.html          # Quelle des klickbaren Prototyps
│   │   └── index.html            # eigenständig lauffähig (generiert)
│   └── screenshots/              # generiert mit scripts/screenshots.py
├── integrations/
│   └── sentinel/                 # Bicep, drei KQL-Regeln, Beispiel-Ereignisse, Anleitung
└── scripts/
    ├── build_prototype.py
    └── screenshots.py
```

Geplant: `backend/` (Go), `frontend/` (React, TypeScript), `deploy/` (Container, Bicep).

## Roadmap

- [x] Grobkonzept, klickbarer Prototyp mit simulierten Tenants
- [x] Sentinel-Integration (Entwurf)
- [x] Security-Review und Massnahmen in Konzept, Prototyp und Sentinel-Vorlage
- [ ] Konfigurationsverwaltung im M365 Admin Center (Preview) testen und abgrenzen
- [ ] TCM in einem Test-Tenant einrichten, Pfade und Snapshot-Format in Graph Explorer prüfen
- [ ] Berechtigungen des TCM-Dienstprinzipals pro Workload dokumentieren
- [ ] Backend-MVP: Onboarding, Snapshot, Archiv, Vergleich für einen Tenant
- [ ] Baselines, Monitore, Drift-Abgleich, Ausnahmen
- [x] Prototyp: Drift korrigieren, `applyOnce` und TCM-Vorlagen (Graph beta, Preview)
- [ ] Delegierten Login (On-Behalf-Of) für Korrekturen umsetzen, delegierte Rechte des TCM-Dienstprinzipals im Onboarding ergänzen
- [ ] `remediate` und `applyOnce` im Test-Tenant prüfen, sobald v1.0 verfügbar ist auf v1.0 umstellen
- [ ] Sentinel-Anbindung produktiv, Kundenberichte
- [ ] Penetrationstest vor dem ersten Kunden-Tenant, danach halbjährlich

## Quellen

- [Tenant Configuration Management – API-Übersicht](https://learn.microsoft.com/en-us/graph/api/resources/unified-tenant-configuration-management-api-overview) (Microsoft Learn)
- [Authentifizierung für TCM einrichten](https://learn.microsoft.com/en-us/graph/utcm-authentication-setup) (Microsoft Learn)
- [configurationMonitor erstellen](https://learn.microsoft.com/en-us/graph/api/configurationmanagement-post-configurationmonitors) (Microsoft Learn)
- [createSnapshot](https://learn.microsoft.com/en-us/graph/api/configurationbaseline-createsnapshot) (Microsoft Learn)
- [What's new in Microsoft Graph – November 2026](https://learn.microsoft.com/en-us/graph/whats-new-overview) (Microsoft Learn)
- [configurationDrift: remediate (beta)](https://learn.microsoft.com/en-us/graph/api/configurationdrift-remediate?view=graph-rest-beta) (Microsoft Learn)
- [configurationTemplate erstellen (beta)](https://learn.microsoft.com/en-us/graph/api/configurationmanagement-post-configurationtemplates?view=graph-rest-beta) (Microsoft Learn)
- [Unterstützte Ressourcen für remediate und applyOnce](https://learn.microsoft.com/en-us/graph/utcm-remediation-applyonce-resources) (Microsoft Learn)
- [Managed Identity als Federated Identity Credential](https://learn.microsoft.com/en-us/entra/workload-id/workload-identity-federation-config-app-trust-managed-identity) (Microsoft Learn)
- [Migration von der HTTP Data Collector API zur Logs Ingestion API](https://learn.microsoft.com/azure/azure-monitor/logs/custom-logs-migrate) (Microsoft Learn)
- [Microsoft365DSC](https://microsoft.github.io/Microsoft365DSC/)

## Lizenz

[MIT](LICENSE)
