# Microsoft Sentinel

Das TCM-Cockpit meldet Drifts, sicherheitsrelevante Aktionen und den Zustand der Überwachung an Microsoft Sentinel. Pro neuem Drift entsteht ein Incident, der wieder geschlossen wird, sobald der Drift behoben ist. Ausnahmen, Soll-Übernahmen und Korrekturen erzeugen zusätzlich einen Prüf-Incident, und ausbleibende Monitor-Läufe lösen einen Alarm aus.

Übertragen wird über die **Azure Monitor Logs Ingestion API** (Data Collection Endpoint + Data Collection Rule). Die ältere HTTP Data Collector API wird nicht verwendet, weil Microsoft deren Unterstützung am 14. September 2026 beendet.

```mermaid
flowchart LR
    W["Sync-Worker<br/>(alle 6 h)"] -- "Drift-, Aktions- und<br/>Lauf-Ereignisse" --> DCE["Data Collection Endpoint<br/>(Private Link)"]
    DCE --> DCR["Data Collection Rule<br/>Custom-TCMDrift_CL"]
    DCR --> T[("Log Analytics<br/>TCMDrift_CL")]
    T --> R1["Regel 1<br/>Drift erkannt"]
    T --> R2["Regel 2<br/>Cockpit-Aktion"]
    T --> R3["Regel 3<br/>Überwachung gestört"]
    R1 --> I["Incidents"]
    R2 --> I
    R3 --> I
    I --> A["Automationsregel / Playbook<br/>Teams, E-Mail, ServiceNow"]
    W -. "Drift-Incident schliessen<br/>(behoben, Ausnahme)" .-> I
```

## Ereignisse

| EventType | Wann | Wirkung in Sentinel |
| --- | --- | --- |
| `DriftDetected` | Drift erstmals erkannt | Regel 1: Incident pro Drift (Schweregrad aus `Severity`) |
| `DriftResolved` | Drift im nächsten Lauf verschwunden | Cockpit schliesst den Drift-Incident («True Positive») |
| `DriftExcepted` | Ausnahme nach Vier-Augen-Freigabe aktiv | Regel 2: Prüf-Incident; Drift-Incident wird mit Begründung geschlossen («Benign Positive») |
| `ExceptionExpired` | Ausnahme abgelaufen, Drift besteht noch | Regel 1: neuer Drift-Incident |
| `DriftAccepted` | Ist-Wert als neues Soll übernommen (freigegeben) | Regel 2: Prüf-Incident |
| `RemediationApplied` / `ApplyOnceExecuted` | Korrektur bzw. einmaliges Anwenden ausgeführt (Preview) | Regel 2: Prüf-Incident |
| `MonitorRunSucceeded` | Monitor-Lauf pro Tenant erfolgreich | Grundlage für Regel 3 |
| `MonitorRunFailed` | Monitor-Lauf fehlgeschlagen (z. B. Rechte entzogen) | Regel 3: Incident «Überwachung gestört» |

Bleibt für einen bekannten Tenant 13 Stunden lang ein erfolgreicher Lauf aus, meldet Regel 3 das ebenfalls. So fällt auf, wenn ein Angreifer im Kunden-Tenant die Überwachung lahmlegt.

Schema: [`main.bicep`](main.bicep) (Spalten), Beispiele: [`sample-event.json`](sample-event.json).

## Schutz sensibler Werte

Soll/Ist-Werte können Kontonamen enthalten, etwa die von Conditional Access ausgenommenen Notfallkonten. Eine solche Liste ist für Angreifer wertvoll und gehört nicht in E-Mails oder Teams-Kanäle.

- Eigenschaften wie `excludeUsers`, `excludeGroups`, `includeUsers`, Weiterleitungsadressen und Kontolisten gelten als **sensibel**. Für sie überträgt das Cockpit nur Anzahl und Hash (`[maskiert: 2 Einträge, sha256:…]`) und setzt `ValueMasked = true`.
- Kein Alert und kein Incident enthält Soll/Ist-Werte; Titel und Beschreibung nennen nur Ressource, Eigenschaft und den Link ins Cockpit. Die Werte sieht nur, wer im Cockpit Zugriff auf den Tenant hat.
- Aufbewahrung: 90 Tage interaktiv, 365 Tage insgesamt (Parameter `retentionInDays`, `totalRetentionInDays`).

## Analyseregeln

| Regel | Abfrage | Intervall | Schutz vor Lücken und Doppelten |
| --- | --- | --- | --- |
| Konfigurations-Drift erkannt | [`analytics-rule.kql`](analytics-rule.kql) | 15 Min., Fenster 1 h | Überlappung; bereits gemeldete `DriftId` werden über den Alert-Titel übersprungen |
| Ausnahme, Soll-Übernahme oder Korrektur | [`cockpit-actions.kql`](cockpit-actions.kql) | 15 Min., Fenster 1 h | dito, Schlüssel `DriftId|EventType` |
| Überwachung eines Tenants gestört | [`monitor-health.kql`](monitor-health.kql) | 1 h, Blick 7 Tage | Unterdrückung 12 h, Gruppierung pro Tenant |

## Einrichtung

1. **Ressourcen anlegen** (Tabelle, DCE, DCR, Senderecht, drei Regeln):
   ```bash
   az bicep build --file main.bicep          # Entwurf – zuerst validieren
   az deployment group create -g <rg-des-workspace> -f main.bicep \
     -p workspaceName=<log-analytics-workspace> cockpitPrincipalId=<object-id-des-cockpits>
   ```
   Der Endpunkt ist standardmässig **nicht öffentlich** (`publicNetworkAccess = Disabled`). Das Cockpit sendet über einen Azure Monitor Private Link Scope. Nur für Tests `-p publicNetworkAccess=Enabled` setzen.
   Die Ausgaben `logsIngestionEndpoint`, `dcrImmutableId` und `streamName` kommen in die Cockpit-Konfiguration.
2. **Incidents schliessen:** Der Identität des Cockpits die Rolle «Microsoft Sentinel Responder» nur auf diesem Workspace geben.
3. **Benachrichtigung:** Automationsregel auf die drei Regeln, die ein Playbook (Logic App) für Teams/E-Mail startet. Das Playbook übernimmt nur Titel, Schweregrad und Link.
4. **Testen:** `sample-event.json` mit dem Beispiel unten senden; nach einigen Minuten erscheinen ein Drift-Incident und ein Incident «Überwachung gestört».

## Senden aus Go (Skizze)

```go
import (
    "context"
    "encoding/json"

    "github.com/Azure/azure-sdk-for-go/sdk/azidentity"
    "github.com/Azure/azure-sdk-for-go/sdk/monitor/ingestion/azlogs"
)

func sendEvents(ctx context.Context, endpoint, dcrID, stream string, events []DriftEvent) error {
    cred, err := azidentity.NewManagedIdentityCredential(nil) // Testbetrieb ohne Azure: NewClientCertificateCredential
    if err != nil {
        return err
    }
    client, err := azlogs.NewClient(endpoint, cred, nil)
    if err != nil {
        return err
    }
    for i := range events {
        events[i].MaskSensitiveValues() // excludeUsers & Co. nur als Anzahl + Hash
    }
    body, err := json.Marshal(events)
    if err != nil {
        return err
    }
    _, err = client.Upload(ctx, dcrID, stream, body, nil)
    return err
}
```

Fehlgeschlagene Übertragungen landen in einer Warteschlange in PostgreSQL und werden beim nächsten Lauf erneut gesendet, damit kein Ereignis verloren geht. Die Doppelprüfung in den Regeln verhindert doppelte Incidents.

## Abfragen

[`queries.kql`](queries.kql) enthält Abfragen für ein Workbook: offene Drifts pro Tenant, aktive Ausnahmen mit Ablaufdatum, mittlere Behebungszeit pro Workload.

## Offene Punkte

- Bicep-Vorlage gegen eine echte Subscription testen (inkl. Private Link Scope).
- Incident-Suche über die DriftId im Titel per Sentinel-API prüfen (Filter und Berechtigungen).
- Liste der sensiblen Eigenschaften pro Ressourcentyp vervollständigen.
