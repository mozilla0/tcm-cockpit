# Microsoft Sentinel

Das TCM-Cockpit meldet Drift-Ereignisse an Microsoft Sentinel. Pro neu erkanntem Drift entsteht ein Incident; behobene oder ausgenommene Drifts schliessen ihn wieder.

Übertragen wird über die **Azure Monitor Logs Ingestion API** (Data Collection Endpoint + Data Collection Rule). Die ältere HTTP Data Collector API wird nicht verwendet: Microsoft beendet deren Unterstützung am 14. September 2026.

```mermaid
flowchart LR
    W["Sync-Worker<br/>(alle 6 h)"] -- "DriftDetected / DriftResolved /<br/>DriftExcepted / ExceptionExpired" --> DCE["Data Collection Endpoint"]
    DCE --> DCR["Data Collection Rule<br/>Custom-TCMDrift_CL"]
    DCR --> T[("Log Analytics<br/>TCMDrift_CL")]
    T --> R["Analyseregel<br/>alle 15 Min."]
    R --> I["Incident pro Drift"]
    I --> A["Automationsregel / Playbook<br/>Teams, E-Mail, ServiceNow"]
    W -. "Incident schliessen<br/>(behoben, Ausnahme)" .-> I
```

## Ereignisse

| EventType | Wann | Wirkung in Sentinel |
| --- | --- | --- |
| `DriftDetected` | Drift erstmals erkannt | Analyseregel erzeugt Incident (Schweregrad aus `Severity`) |
| `DriftResolved` | Drift im nächsten Lauf verschwunden | Cockpit schliesst den Incident (Klassifizierung «True Positive») |
| `DriftExcepted` | Ausnahme im Cockpit erfasst | Cockpit schliesst den Incident («Benign Positive», Begründung als Kommentar); keine weiteren Meldungen |
| `ExceptionExpired` | Ausnahme abgelaufen, Drift besteht noch | Wie `DriftDetected`: neuer Incident |

Schema und Beispiel: [`sample-event.json`](sample-event.json). Schweregrad: `High` für Zugriffs- und Datenabfluss-relevante Einstellungen (Bedingter Zugriff, Auto-Weiterleitung, Gastzugriff, Authentifizierung, Aufbewahrung), sonst `Medium`; pro Baseline-Ressource übersteuerbar.

## Einrichtung

1. **Ressourcen anlegen** (Tabelle, DCE, DCR, Senderecht, Analyseregel):
   ```bash
   az bicep build --file main.bicep          # Entwurf – zuerst validieren
   az deployment group create -g <rg-des-workspace> -f main.bicep \
     -p workspaceName=<log-analytics-workspace> cockpitPrincipalId=<object-id-des-cockpits>
   ```
   Die Ausgaben `logsIngestionEndpoint`, `dcrImmutableId` und `streamName` kommen in die Cockpit-Konfiguration.
2. **Incidents schliessen:** Der Identität des Cockpits die Rolle «Microsoft Sentinel Responder» auf dem Workspace geben.
3. **Benachrichtigung:** In Sentinel eine Automationsregel auf «TCM-Cockpit: Konfigurations-Drift erkannt» anlegen, die ein Playbook (Logic App) für Teams/E-Mail startet.
4. **Testen:** `sample-event.json` mit dem Beispiel unten senden (später auch per Knopf «Testereignis senden» in den Cockpit-Einstellungen); nach einigen Minuten erscheint ein Incident.

## Senden aus Go (Skizze)

```go
import (
    "context"
    "encoding/json"

    "github.com/Azure/azure-sdk-for-go/sdk/azidentity"
    "github.com/Azure/azure-sdk-for-go/sdk/monitor/ingestion/azlogs"
)

func sendDrift(ctx context.Context, endpoint, dcrID, stream string, events []DriftEvent) error {
    cred, err := azidentity.NewManagedIdentityCredential(nil) // Proxmox: NewClientCertificateCredential
    if err != nil {
        return err
    }
    client, err := azlogs.NewClient(endpoint, cred, nil)
    if err != nil {
        return err
    }
    body, err := json.Marshal(events)
    if err != nil {
        return err
    }
    _, err = client.Upload(ctx, dcrID, stream, body, nil)
    return err
}
```

Fehlgeschlagene Übertragungen landen in einer Warteschlange in PostgreSQL und werden beim nächsten Lauf erneut gesendet, damit kein Drift verloren geht.

## Abfragen

[`queries.kql`](queries.kql) enthält Abfragen für ein Workbook: offene Drifts pro Tenant, aktive Ausnahmen mit Ablaufdatum, mittlere Behebungszeit pro Workload.

## Offene Punkte

- Bicep-Vorlage gegen eine echte Subscription testen.
- Incident-Suche über die DriftId im Titel per Sentinel-API prüfen (Filter und Berechtigungen).
- Klären, ob Soll/Ist-Werte mit Personendaten (z. B. Ausnahme-Konten in `excludeUsers`) maskiert übertragen werden sollen.
