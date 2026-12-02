// TCM-Cockpit → Microsoft Sentinel
// Legt Tabelle TCMDrift_CL, Data Collection Endpoint und Rule (Logs Ingestion API),
// die Senderechte für das Cockpit und eine Analyseregel (Incident pro Drift) an.
//
// Status: Entwurf, noch nicht gegen eine Subscription getestet.
// Vor dem Einsatz prüfen:  az bicep build --file main.bicep
// Bereitstellen:           az deployment group create -g <rg-des-workspace> -f main.bicep \
//                            -p workspaceName=<law> cockpitPrincipalId=<object-id>

@description('Name des bestehenden Log-Analytics-Workspace, auf dem Microsoft Sentinel aktiviert ist')
param workspaceName string

@description('Object-ID der Managed Identity bzw. des Dienstprinzipals, mit dem das Cockpit sendet')
param cockpitPrincipalId string

@description('Region für DCE und DCR (Standard: Region der Ressourcengruppe)')
param location string = resourceGroup().location

@description('Aufbewahrung der Tabelle in Tagen')
param retentionInDays int = 365

var tableName = 'TCMDrift_CL'
var streamName = 'Custom-${tableName}'

var columns = [
  { name: 'TimeGenerated', type: 'datetime' }
  { name: 'EventType', type: 'string' }          // DriftDetected | DriftResolved | DriftExcepted | ExceptionExpired
  { name: 'DriftId', type: 'string' }
  { name: 'TenantId', type: 'string' }
  { name: 'TenantName', type: 'string' }
  { name: 'Workload', type: 'string' }
  { name: 'ResourceType', type: 'string' }
  { name: 'ResourceName', type: 'string' }
  { name: 'Property', type: 'string' }
  { name: 'ExpectedValue', type: 'string' }
  { name: 'ActualValue', type: 'string' }
  { name: 'Baseline', type: 'string' }
  { name: 'BaselineVersion', type: 'string' }
  { name: 'MonitorId', type: 'string' }
  { name: 'Severity', type: 'string' }           // High | Medium | Low | Informational
  { name: 'FirstDetected', type: 'datetime' }
  { name: 'ResolvedAt', type: 'datetime' }
  { name: 'ExceptionReason', type: 'string' }
  { name: 'ExceptionUntil', type: 'datetime' }
  { name: 'ExceptionBy', type: 'string' }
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
      publicNetworkAccess: 'Enabled'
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

// Rolle «Monitoring Metrics Publisher» auf der DCR: erlaubt dem Cockpit das Senden
resource publisher 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(dcr.id, cockpitPrincipalId, 'monitoring-metrics-publisher')
  scope: dcr
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '3913510d-42f4-4e42-8a64-420c390055eb')
    principalId: cockpitPrincipalId
    principalType: 'ServicePrincipal'
  }
}

// Analyseregel: ein Incident pro neu erkanntem Drift
resource driftRule 'Microsoft.SecurityInsights/alertRules@2023-02-01' = {
  scope: workspace
  name: guid(workspace.id, 'tcm-cockpit-drift-detected')
  kind: 'Scheduled'
  properties: {
    displayName: 'TCM-Cockpit: Konfigurations-Drift erkannt'
    description: 'Ein M365-Tenant weicht von seiner Baseline ab (gemeldet vom TCM-Cockpit). Ausgenommene Drifts werden nicht gemeldet.'
    enabled: true
    severity: 'Medium'
    query: loadTextContent('analytics-rule.kql')
    queryFrequency: 'PT15M'
    queryPeriod: 'PT15M'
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
      alertDescriptionFormat: '{{Property}}: Soll {{ExpectedValue}}, Ist {{ActualValue}}. Baseline {{Baseline}} {{BaselineVersion}}. Details: {{CockpitUrl}}'
      alertSeverityColumnName: 'Severity'
    }
    customDetails: {
      Tenant: 'TenantName'
      TenantId: 'TenantId'
      Workload: 'Workload'
      Ressource: 'ResourceName'
      Eigenschaft: 'Property'
      Soll: 'ExpectedValue'
      Ist: 'ActualValue'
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

output logsIngestionEndpoint string = dce.properties.logsIngestion.endpoint
output dcrImmutableId string = dcr.properties.immutableId
output streamName string = streamName
