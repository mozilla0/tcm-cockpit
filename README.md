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
| **Ausnahmen** mit Begründung und Ablaufdatum | – |
| **Drift korrigieren** per Klick (Preview, nur unterstützte Ressourcentypen) | Manuelles Zurücksetzen im Admin Center |
| **Baseline einmal anwenden** (`applyOnce`, Preview) | `Start-DscConfiguration` |
| **TCM-Vorlagen** (`configurationTemplate`, Preview) als gemeinsame Quelle für mehrere Monitore | – |
| **Microsoft Sentinel**: ein Incident pro Drift, automatisch geschlossen | – |
| **Kontingent-Anzeige** für die TCM-Limiten pro Tenant | – |

## Screenshots

Alle Bilder stammen aus dem Prototyp mit acht simulierten Tenants.

| | |
| --- | --- |
| **Snapshots eines Tenants** – Archivstände älter als 7 Tage bleiben erhalten<br>![Snapshots](docs/screenshots/02-snapshots.png) | **Historischer Stand** – Abweichungen zum heutigen Stand markiert<br>![Archivstand](docs/screenshots/03-archivstand.png) |
| **Vergleich zweier Stände** – geändert, neu, entfernt<br>![Vergleich](docs/screenshots/04-vergleich.png) | **Drift-Detail** – Soll/Ist, Verlauf, Sentinel-Status<br>![Drift-Detail](docs/screenshots/07-drift-detail.png) |
| **Ausnahme erfassen** – Begründung, Dauer, Geltungsbereich<br>![Ausnahme erfassen](docs/screenshots/08-ausnahme-erfassen.png) | **Aktive Ausnahme**<br>![Ausnahme aktiv](docs/screenshots/09-ausnahme-aktiv.png) |
| **Baseline-Assistent** – Ressourcen und Soll-Werte wählen<br>![Baseline Ressourcen](docs/screenshots/05-baseline-ressourcen.png) | **Simulierter Monitor-Lauf** – neue und behobene Drifts<br>![Simulation](docs/screenshots/10-simulation.png) |

| **Drift korrigieren (Preview)** – Rolle, Recht und Request vor dem Ausführen<br>![Drift korrigieren](docs/screenshots/11-drift-korrigieren.png) | **Einmal anwenden (Preview)** – Modus, TCM-Vorlage, Hinweis auf nicht unterstützte Ressourcen<br>![Einmal anwenden](docs/screenshots/12-einmal-anwenden.png) |

<details>
<summary>Baseline-Assistent, Schritt 3: Tenants zuweisen und TCM-Request</summary>

![Baseline zuweisen](docs/screenshots/06-baseline-zuweisen.png)
</details>

## Architektur

Ein Go-Backend (API und Sync-Worker in einem Binary) spricht als einzige Komponente mit Microsoft Graph. Die Oberfläche liest nur aus der eigenen Datenbank – dadurch bleibt Historie erhalten, die TCM längst gelöscht hat.

```mermaid
flowchart LR
    subgraph Benutzer
        B["Browser<br/>React · Fluent UI v9"]
    end
    subgraph Cockpit["TCM-Cockpit (Azure Container Apps oder Docker/Proxmox)"]
        API["Cockpit-API (Go)<br/>REST · Login Entra ID"]
        W["Sync-Worker (Go)<br/>alle 6 h · Snapshot-Jobs"]
    end
    subgraph Daten
        DB[("PostgreSQL<br/>Tenants · Baselines · Drifts")]
        BLOB[("Blob-Speicher<br/>Snapshot-JSON verschlüsselt")]
        KV["Key Vault / OpenBao<br/>Hauptschlüssel"]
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
    W --> DB
    W --> BLOB
    W -- Schlüssel auspacken --> KV
    API -- app-only --> G
    API -. delegiert, beta: remediate / applyOnce .-> G
    W -- app-only --> G
    G -- liest Konfiguration --> T
    W -- Drift-Ereignisse --> S
```

| Baustein | Wahl | Begründung |
| --- | --- | --- |
| Backend | Go | Speichersicher, offizielle SDKs (msgraph-sdk-go, MSAL Go), ein statisches Binary, einfache Parallelität über viele Tenants |
| Frontend | React, TypeScript, Fluent UI v9 | Wirkt wie das M365 Admin Center |
| Datenbank | PostgreSQL (JSONB) | Diffs und Filter direkt in SQL |
| Login | Entra ID, OIDC mit PKCE, Backend-for-Frontend | Keine Tokens im Browser, MFA über Conditional Access |
| Zugriff Kunden | Multi-Tenant-App, app-only; Managed Identity als Federated Credential | Kein Secret, kein Zertifikat in Azure |

## Abläufe

### Drift-Lebenszyklus

```mermaid
stateDiagram-v2
    [*] --> Aktiv: Monitor-Lauf erkennt Abweichung
    Aktiv --> Behoben: Wert wieder wie Soll
    Aktiv --> Behoben: Korrektur im Cockpit (remediate, Preview)
    Aktiv --> Ausgenommen: Ausnahme mit Begründung + Ablaufdatum
    Ausgenommen --> Aktiv: Ausnahme abgelaufen oder aufgehoben
    Ausgenommen --> Behoben: Wert wieder wie Soll
    Aktiv --> [*]: Ist als neues Soll übernommen (Baseline-Version +1)
    Behoben --> [*]
```

### Onboarding eines Tenants (ca. 15 Minuten)

```mermaid
sequenceDiagram
    autonumber
    actor A as Admin Cockpit
    participant C as TCM-Cockpit
    actor K as Global Admin Kunde
    participant E as Entra ID Kunde
    participant G as Graph TCM
    A->>C: Kunde + Domain erfassen
    C->>E: Tenant-ID über OpenID-Metadaten ermitteln
    C-->>K: Consent-Link
    K->>E: Admin-Consent (ConfigurationMonitoring.ReadWrite.All)
    K->>C: einmalige delegierte Anmeldung
    C->>E: TCM-Dienstprinzipal + «M365 Admin Services» anlegen, Leserechte pro Workload
    Note over C: Datenschlüssel für Tenant erzeugen
    C->>G: Test-Snapshot (wenige Ressourcen pro Workload)
    G-->>C: OK / fehlende Rechte konkret benannt
    A->>C: Baselines + Parameter zuweisen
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
  "parameters": { "breakGlassAccount": "bg-admin@muster.ch" },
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
| **Ausnahme** | Abweichung ist vorübergehend oder bewusst, soll aber sichtbar bleiben | Begründung (Pflicht), Dauer 30/90/180 Tage, nur dieser Tenant oder alle Tenants mit der Baseline. Keine Meldungen und kein Sentinel-Incident mehr; erscheint im Monatsbericht. Nach Ablauf wieder aktiv. |
| **Ist als neues Soll übernehmen** | Abweichung soll dauerhaft gelten | Neue Baseline-Version oder Parameter für diesen Tenant. TCM meldet die Eigenschaft nicht mehr. |

Ausnahmen werden nur im Cockpit verwaltet. Würde stattdessen die TCM-Baseline geändert, löscht TCM alle bisherigen Resultate und Drifts dieses Monitors – das Cockpit archiviert sie in diesem Fall vorher.

## Korrigieren und einmal anwenden (Preview)

Diese Funktionen gibt es nur in Graph **beta**; das Cockpit verwendet dafür `msgraph-beta-sdk-go` neben `msgraph-sdk-go` und kennzeichnet sie in der Oberfläche als Preview.

| Funktion | Graph-Aufruf | Verhalten im Cockpit |
| --- | --- | --- |
| **Drift korrigieren** | `POST /beta/admin/configurationManagement/configurationDrifts/{id}/remediate` | Läuft synchron für eine Ressource und liefert ein `configurationDriftRemediationResult`. Erfolg: Drift wird in TCM `fixed`, Sentinel-Incident geschlossen. Fehler: Drift bleibt `active`, Fehlermeldung im Drift-Detail. |
| **Einmal anwenden** | `configurationMonitor` mit `"mode": "applyOnce"` | Setzt die Baseline einmalig als Hintergrundjob im Namen des Admins. Jede Ressource zählt **einmal** gegen das Tageskontingent von 800 (bei `monitorOnly` viermal). |
| **Vorlagen** | `POST /beta/admin/configurationManagement/configurationTemplates` | Wiederverwendbare, versionierte Baseline (max. 3 Versionen, `versions/latest` = neueste), die Monitore referenzieren. Optional im Baseline-Assistenten. |

**Berechtigungen (drei Beteiligte):** `remediate` und `applyOnce` gehen **nur delegiert**, nicht app-only. Nötig sind:

1. die Cockpit-App mit `ConfigurationMonitoring.ReadWrite.All` (delegiert),
2. der TCM-Dienstprinzipal mit **delegierten** Workload-Rechten (z. B. `Policy.ReadWrite.ConditionalAccess`, `Exchange.Manage`) zusätzlich zu den App-Rechten fürs Überwachen,
3. der angemeldete Benutzer mit der passenden Admin-Rolle im Kunden-Tenant (z. B. Conditional Access Administrator).

**Unterstützte Ressourcen (Stand 17.11.2026):** nur Teilmengen von Copilot (20 OCPS-Einstellungen), Agents (3), Exchange (11) und Entra (15). Was sich überwachen lässt, lässt sich nicht automatisch auch korrigieren. Das Cockpit führt eine Liste der unterstützten Typen und zeigt «Drift korrigieren» bzw. «Einmal anwenden» nur dort an; bei anderen Typen bleibt «Ist als neues Soll übernehmen» oder das Admin Center.

## Microsoft Sentinel

Drift-Ereignisse gehen über die Azure Monitor Logs Ingestion API in die Tabelle `TCMDrift_CL`. Eine Analyseregel erzeugt pro neuem Drift einen Incident; das Cockpit schliesst ihn, sobald der Drift behoben oder ausgenommen ist.

Vorlage (Bicep), KQL-Regel, Abfragen und Go-Beispiel: [`integrations/sentinel/`](integrations/sentinel/README.md)

## Sicherheit

- **Login:** Single-Tenant-App, OIDC mit PKCE, Backend-for-Frontend (Session-Cookie `HttpOnly`, `Secure`, `SameSite=Strict`), App-Rollen `Cockpit.Admin`, `Cockpit.Operator`, `Cockpit.Reader` über Entra-Gruppen, MFA per Conditional Access.
- **Korrekturen (Preview):** `remediate` und `applyOnce` laufen nur mit delegiertem Token des angemeldeten Admins im Kunden-Tenant (On-Behalf-Of), nie app-only. Jede Korrektur verlangt eine Bestätigung mit Vorschau und landet im Audit-Log.
- **Kunden-Tenants:** Getrennte Multi-Tenant-App, app-only. In Azure ohne Secret über Managed Identity als Federated Identity Credential; auf Proxmox Zertifikat mit nicht exportierbarem Schlüssel.
- **Verschlüsselung:** Envelope-Verschlüsselung mit eigenem Datenschlüssel pro Tenant (AES-256-GCM), Hauptschlüssel in Key Vault bzw. OpenBao. Crypto-Shredding beim Offboarding.
- **Tenant-Bindung:** Tenant-ID, Snapshot-ID und Typ als Associated Data – ein Snapshot von Tenant A lässt sich nicht als Daten von Tenant B entschlüsseln. Vor jedem Schreibzugriff Abgleich der Tenant-ID im Token.
- **Integrität und Kontrolle:** SHA-256-Hash und Signatur pro Snapshot, Vier-Augen-Freigabe beim Verteilen von Baselines, Audit-Log jeder Aktion, Exporte verschlüsselt und protokolliert.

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

Neue Ressourcentypen übernimmt das Cockpit ohne Code-Änderung aus dem TCM-Monitor-Schema; neue API-Funktionen kommen per SDK-Update (Renovate, CI gegen Test-Tenant). Die Liste der korrigierbaren Typen muss nachgeführt werden, solange Microsoft sie nicht über die API liefert.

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
├── docs/
│   ├── prototype/
│   │   ├── Main.dc.html          # Quelle des klickbaren Prototyps
│   │   └── index.html            # eigenständig lauffähig (generiert)
│   └── screenshots/              # generiert mit scripts/screenshots.py
├── integrations/
│   └── sentinel/                 # Bicep, KQL, Beispiel-Ereignis, Anleitung
└── scripts/
    ├── build_prototype.py
    └── screenshots.py
```

Geplant: `backend/` (Go), `frontend/` (React, TypeScript), `deploy/` (Container, Bicep).

## Roadmap

- [x] Grobkonzept, klickbarer Prototyp mit simulierten Tenants
- [x] Sentinel-Integration (Entwurf)
- [ ] Konfigurationsverwaltung im M365 Admin Center (Preview) testen und abgrenzen
- [ ] TCM in einem Test-Tenant einrichten, Pfade und Snapshot-Format in Graph Explorer prüfen
- [ ] Berechtigungen des TCM-Dienstprinzipals pro Workload dokumentieren
- [ ] Backend-MVP: Onboarding, Snapshot, Archiv, Vergleich für einen Tenant
- [ ] Baselines, Monitore, Drift-Abgleich, Ausnahmen
- [x] Prototyp: Drift korrigieren, `applyOnce` und TCM-Vorlagen (Graph beta, Preview)
- [ ] Delegierten Login (On-Behalf-Of) für Korrekturen umsetzen, delegierte Rechte des TCM-Dienstprinzipals im Onboarding ergänzen
- [ ] `remediate` und `applyOnce` im Test-Tenant prüfen, sobald v1.0 verfügbar ist auf v1.0 umstellen
- [ ] Sentinel-Anbindung produktiv, Kundenberichte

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
