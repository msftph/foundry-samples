@description('Region of the existing VNet.')
param location string

@description('Name of the resource exposed through Private Link.')
param resourceName string

@description('Resource ID of the resource exposed through Private Link.')
param targetResourceId string

@description('Private Link group ID.')
param groupId string

@description('Resource ID of the existing private endpoint subnet.')
param subnetId string

@description('Subscription containing the existing private DNS zones.')
param dnsZonesSubscriptionId string

@description('Resource group containing the existing private DNS zones.')
param dnsZonesResourceGroupName string

@description('Names of the existing private DNS zones to associate with this endpoint.')
param dnsZoneNames string[]

resource privateEndpoint 'Microsoft.Network/privateEndpoints@2024-05-01' = {
  name: '${resourceName}-private-endpoint'
  location: location
  properties: {
    subnet: {
      id: subnetId
    }
    privateLinkServiceConnections: [
      {
        name: '${resourceName}-private-link-service-connection'
        properties: {
          privateLinkServiceId: targetResourceId
          groupIds: [
            groupId
          ]
        }
      }
    ]
  }
}

resource dnsZoneGroup 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = {
  parent: privateEndpoint
  name: '${resourceName}-dns-config'
  properties: {
    privateDnsZoneConfigs: [
      for zoneName in dnsZoneNames: {
        name: replace(zoneName, '.', '-')
        properties: {
          privateDnsZoneId: resourceId(
            dnsZonesSubscriptionId,
            dnsZonesResourceGroupName,
            'Microsoft.Network/privateDnsZones',
            zoneName
          )
        }
      }
    ]
  }
}
