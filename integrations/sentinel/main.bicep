// TCM-Cockpit → Microsoft Sentinel
// Legt Tabelle TCMDrift_CL, Data Collection Endpoint und Rule (Logs Ingestion API),
// das Senderecht für das Cockpit und drei Analyseregeln an:
//   1. Drift erkannt            → ein Incident pro neuem Drift (ohne Soll/Ist-Werte)
//   2. Cockpit-Aktion           → Prüf-Incident bei Ausnahme, Soll-Übernahme, Korrektur
//   3. Überwachung gestört      → Monitor-Lauf fehlgeschlagen oder ausgeblieben
//
// Status: Entwurf, noch nicht gegen eine Subscription getestet.
// Vor dem Einsatz prüfen:  az bicep build --file main.bicep
// Bereitstellen:           az deployment group create -g <rg-des-workspace> -f main.bicep \
//                            -p workspaceName=<law> cockpitPrincipalId=<object-id>

@description('Name des bestehenden Log-Analytics-Workspace, auf dem Microsoft Sentinel aktiviert ist')
param workspaceName string

@description('Object-ID der Managed Identity bzw. des Dienstprinzipals, mit dem das Cockpit sendet')
param cockpitPrincipalId string

@description('Region für DCE und DCR (Standard: Region der Ressourcengruppe, empfohlen: switzerlandnorth)')
param location string = resourceGroup().location

@description('Öffentlicher Zugriff auf den Data Collection Endpoint. Produktiv «Disabled» mit Azure Monitor Private Link Scope.')
@allowed([ 'Enabled', 'Disabled' ])
param publicNetworkAccess string = 'Disabled'

@description('Interaktive Aufbewahrung der Tabelle in Tagen')
param retentionInDays int = 90

@description('Gesamte Aufbewahrung inkl. Archiv in Tagen')
param totalRetentionInDays int = 365

var tableName = 'TCMDrift_CL'
var streamName = 'Custom-${tableName}'

var columns = [
  { name: 'TimeGenerated', type: 'datetime' }
  // DriftDetected | DriftResolved | DriftExcepted | ExceptionExpired | DriftAccepted |
  // RemediationApplied | ApplyOnceExecuted | MonitorRunSucceeded | MonitorRunFailed
  { name: 'EventType', type: 'string' }
  { name: 'DriftId', type: 'string' }
  { name: 'TenantId', type: 'string' }
  { name: 'TenantName', type: 'string' }
  { name: 'Workload', type: 'string' }
  { name: 'ResourceType', type: 'string' }
  { name: 'ResourceName', type: 'string' }
  { name: 'Property', type: 'string' }
  { name: 'ExpectedValue', type: 'string' }      // bei sensiblen Eigenschaften maskiert
  { name: 'ActualValue', type: 'string' }        // bei sensiblen Eigenschaften maskiert
  { name: 'ValueMasked', type: 'boolean' }
  { name: 'Baseline', type: 'string' }
  { name: 'BaselineVersion', type: 'string' }
  { name: 'MonitorId', type: 'string' }
  { name: 'Severity', type: 'string' }           // High | Medium | Low | Informational
  { name: 'FirstDetected', type: 'datetime' }
  { name: 'ResolvedAt', type: 'datetime' }
  { name: 'Actor', type: 'string' }              // wer die Aktion beantragt hat
  { name: 'ApprovedBy', type: 'string' }         // wer sie freigegeben hat (Vier-Augen)
  { name: 'ExceptionReason', type: 'string' }
  { name: 'ExceptionUntil', type: 'datetime' }
  { name: 'Details', type: 'string' }            // z. B. Fehlergrund bei MonitorRunFailed
  { name: 'CockpitUrl', type: 'string' }
]

resource workspace 'Microsoft.OperationalInsights/workspaces@2022-10-01' existing = {
  name: workspaceName
}

resource table 'Microsoft.OperationalInsights/workspaces/tables@2022-10-01' = {
  parent: workspace
  name: tableName
  properties: {
    retentionInDays: retentionInDays
    totalRetentionInDays: totalRetentionInDays
    schema: {
      name: tableName
      columns: columns
    }
  }
}

resource dce 'Microsoft.Insights/dataCollectionEndpoints@2022-06-01' = {
  name: 'dce-tcm-cockpit'
  location: location
  properties: {
    networkAcls: {
      publicNetworkAccess: publicNetworkAccess
    }
  }
}

resource dcr 'Microsoft.Insights/dataCollectionRules@2022-06-01' = {
  name: 'dcr-tcm-cockpit-drift'
  location: location
  properties: {
    dataCollectionEndpointId: dce.id
    streamDeclarations: {
      '${streamName}': {
        columns: columns
      }
    }
    destinations: {
      logAnalytics: [
        {
          name: 'sentinel'
          workspaceResourceId: workspace.id
        }
      ]
    }
    dataFlows: [
      {
        streams: [ streamName ]
        destinations: [ 'sentinel' ]
        transformKql: 'source'
        outputStream: streamName
      }
    ]
  }
  dependsOn: [ table ]
}

// Rolle «Monitoring Metrics Publisher» nur auf dieser DCR: erlaubt dem Cockpit das Senden, sonst nichts
resource publisher 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(dcr.id, cockpitPrincipalId, 'monitoring-metrics-publisher')
  scope: dcr
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '3913510d-42f4-4e42-8a64-420c390055eb')
    principalId: cockpitPrincipalId
    principalType: 'ServicePrincipal'
  }
}

// 1. Drift erkannt: ein Incident pro neuem Drift; Werte nur im Cockpit
resource driftRule 'Microsoft.SecurityInsights/alertRules@2023-02-01' = {
  scope: workspace
  name: guid(workspace.id, 'tcm-cockpit-drift-detected')
  kind: 'Scheduled'
  properties: {
    displayName: 'TCM-Cockpit: Konfigurations-Drift erkannt'
    description: 'Ein M365-Tenant weicht von seiner Baseline ab (gemeldet vom TCM-Cockpit). Soll/Ist-Werte stehen aus Schutzgründen nur im Cockpit.'
    enabled: true
    severity: 'Medium'
    query: loadTextContent('analytics-rule.kql')
    queryFrequency: 'PT15M'
    queryPeriod: 'PT2H'
    triggerOperator: 'GreaterThan'
    triggerThreshold: 0
    suppressionEnabled: false
    suppressionDuration: 'PT1H'
    tactics: [ 'DefenseEvasion', 'Persistence' ]
    eventGroupingSettings: {
      aggregationKind: 'AlertPerResult'
    }
    alertDetailsOverride: {
      alertDisplayNameFormat: 'TCM-Drift: {{ResourceName}} ({{TenantName}}) [{{DriftId}}]'
      alertDescriptionFormat: 'Eigenschaft {{Property}} weicht von Baseline {{Baseline}} {{BaselineVersion}} ab. Details im Cockpit: {{CockpitUrl}}'
      alertSeverityColumnName: 'Severity'
    }
    customDetails: {
      Tenant: 'TenantName'
      TenantId: 'TenantId'
      Workload: 'Workload'
      Ressource: 'ResourceName'
      Eigenschaft: 'Property'
      Baseline: 'Baseline'
      DriftId: 'DriftId'
    }
    incidentConfiguration: {
      createIncident: true
      groupingConfiguration: {
        enabled: false
        reopenClosedIncident: false
        lookbackDuration: 'PT5H'
        matchingMethod: 'AllEntities'
      }
    }
  }
}

// 2. Sicherheitsrelevante Aktionen im Cockpit: Ausnahme, Soll-Übernahme, Korrektur
resource actionRule 'Microsoft.SecurityInsights/alertRules@2023-02-01' = {
  scope: workspace
  name: guid(workspace.id, 'tcm-cockpit-actions')
  kind: 'Scheduled'
  properties: {
    displayName: 'TCM-Cockpit: Ausnahme, Soll-Übernahme oder Korrektur'
    description: 'Prüf-Incident für jede Aktion, die einen Drift akzeptiert oder Konfiguration ändert. Erkennt, wenn ein kompromittiertes Konto Abweichungen legalisiert.'
    enabled: true
    severity: 'Medium'
    query: loadTextContent('cockpit-actions.kql')
    queryFrequency: 'PT15M'
    queryPeriod: 'PT2H'
    triggerOperator: 'GreaterThan'
    triggerThreshold: 0
    suppressionEnabled: false
    suppressionDuration: 'PT1H'
    tactics: [ 'DefenseEvasion' ]
    eventGroupingSettings: {
      aggregationKind: 'AlertPerResult'
    }
    alertDetailsOverride: {
      alertDisplayNameFormat: 'TCM-Aktion: {{EventType}} {{ResourceName}} ({{TenantName}}) [{{Key}}]'
      alertDescriptionFormat: 'Beantragt von {{Actor}}, freigegeben von {{ApprovedBy}}. Begründung: {{ExceptionReason}}. Details: {{CockpitUrl}}'
      alertSeverityColumnName: 'Severity'
    }
    customDetails: {
      Tenant: 'TenantName'
      Aktion: 'EventType'
      Antrag: 'Actor'
      Freigabe: 'ApprovedBy'
      GueltigBis: 'ExceptionUntil'
      DriftId: 'DriftId'
    }
    incidentConfiguration: {
      createIncident: true
      groupingConfiguration: {
        enabled: false
        reopenClosedIncident: false
        lookbackDuration: 'PT5H'
        matchingMethod: 'AllEntities'
      }
    }
  }
}

// 3. Überwachung gestört: Monitor-Lauf fehlgeschlagen oder ausgeblieben
resource healthRule 'Microsoft.SecurityInsights/alertRules@2023-02-01' = {
  scope: workspace
  name: guid(workspace.id, 'tcm-cockpit-monitor-health')
  kind: 'Scheduled'
  properties: {
    displayName: 'TCM-Cockpit: Überwachung eines Tenants gestört'
    description: 'Ein Tenant liefert keine vollständigen Monitor-Läufe mehr. Mögliche Ursache: dem TCM-Dienstprinzipal wurden Rechte entzogen.'
    enabled: true
    severity: 'High'
    query: loadTextContent('monitor-health.kql')
    queryFrequency: 'PT1H'
    queryPeriod: 'P7D'
    triggerOperator: 'GreaterThan'
    triggerThreshold: 0
    suppressionEnabled: true
    suppressionDuration: 'PT12H'
    tactics: [ 'DefenseEvasion', 'Impact' ]
    eventGroupingSettings: {
      aggregationKind: 'AlertPerResult'
    }
    alertDetailsOverride: {
      alertDisplayNameFormat: 'TCM-Überwachung gestört: {{TenantName}} ({{Art}})'
      alertDescriptionFormat: '{{Grund}}'
    }
    customDetails: {
      Tenant: 'TenantName'
      TenantId: 'TenantId'
      Art: 'Art'
    }
    incidentConfiguration: {
      createIncident: true
      groupingConfiguration: {
        enabled: true
        reopenClosedIncident: false
        lookbackDuration: 'P1D'
        matchingMethod: 'Selected'
        groupByCustomDetails: [ 'TenantId' ]
      }
    }
  }
}

output logsIngestionEndpoint string = dce.properties.logsIngestion.endpoint
output dcrImmutableId string = dcr.properties.immutableId
output streamName string = streamName
