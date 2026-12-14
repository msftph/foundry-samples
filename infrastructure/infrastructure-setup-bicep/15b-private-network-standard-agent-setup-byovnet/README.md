---
description: Deploy Microsoft Foundry Agent Service with existing virtual network subnets and cross-subscription private DNS zones using Bicep.
page_type: sample
products:
- azure
- azure-resource-manager
languages:
- bicep
---

# Standard Agent Setup with Bring-Your-Own Virtual Network

This is the Bicep equivalent of [Terraform template 15b](../../infrastructure-setup-terraform/15b-private-network-standard-agent-setup-byovnet/README.md).
It deploys into an **existing workload resource group**, using existing agent and private endpoint subnets and existing private DNS zones, which can reside in a separate infrastructure subscription.
It does not create or update the VNet, subnets, subnet delegation, private DNS zones, or VNet links.

## Resources

- Microsoft Foundry account and project with system-assigned managed identities, a configurable model deployment, and an optional project capability host (enabled by default).
- Standard ZRS Storage, single-region Cosmos DB for NoSQL, and Standard Azure AI Search, with project connections and RBAC for agent files, threads, and vectors.
- Private endpoints and DNS zone groups for Foundry, Blob Storage, Cosmos DB, and AI Search.
- Log Analytics, workspace-based Application Insights, an Azure Monitor Private Link Scope (AMPLS), its private endpoint, a project tracing connection, and project trace-reader roles.

Network injection automatically creates the account capability host; this template does not create a second one.
Existing Bicep helpers from [template 15](../15-private-network-standard-agent-setup/) are reused for capability hosts, RBAC, workspace ID formatting, and private tracing. Keep the repository directory structure when using the Bicep source. The generated `azuredeploy.json` contains the required modules for standalone ARM deployment.

For a template that can also create networking, see [template 15](../15-private-network-standard-agent-setup/README.md).

## Prerequisites

1. Azure CLI with Bicep installed (`az bicep install`).
2. An existing workload resource group and a VNet in the same workload subscription. The VNet may be in a different resource group. Deploy all regional resources in the VNet's region.
3. An agent subnet already delegated to **Microsoft.App/environments**, dedicated to this Foundry account, and a separate subnet with capacity for the private endpoints. Subnet NSGs, routes, and DNS resolution must permit the required service traffic.
4. The following existing private DNS zones in one resource group in the infrastructure subscription. They must already resolve from the VNet through VNet links or your centralized DNS forwarding configuration.

   | Service | Private DNS zone |
   |---------|------------------|
   | Foundry | `privatelink.cognitiveservices.azure.com` |
   | Foundry | `privatelink.openai.azure.com` |
   | Foundry | `privatelink.services.ai.azure.com` |
   | Storage and Azure Monitor | `privatelink.blob.core.windows.net` |
   | Search | `privatelink.search.windows.net` |
   | Cosmos DB | `privatelink.documents.azure.com` |
   | Azure Monitor | `privatelink.monitor.azure.com` |
   | Azure Monitor | `privatelink.oms.opinsights.azure.com` |
   | Azure Monitor | `privatelink.ods.opinsights.azure.com` |
   | Azure Monitor | `privatelink.agentsvc.azure-automation.net` |

5. Contributor permissions to create workload resources, permission to join the existing subnets, and Owner or Role Based Access Control Administrator permissions to assign roles at the required resource scopes. The deploying identity also needs Private DNS Zone Contributor permissions over the infrastructure DNS zones. Cross-subscription DNS assumes both subscriptions are accessible in the same tenant.
6. Required resource providers registered in the workload subscription: `Microsoft.CognitiveServices`, `Microsoft.Storage`, `Microsoft.DocumentDB`, `Microsoft.Search`, `Microsoft.Network`, `Microsoft.App`, `Microsoft.ContainerService`, `Microsoft.Insights`, and `Microsoft.OperationalInsights`. Register `Microsoft.Network` in the DNS subscription as well.
7. Sufficient service and model quota in a supported region. The model defaults match Terraform 15b (`gpt-4o`, version `2024-11-20`, `GlobalStandard`, capacity `1`); change them if that model/version is unavailable.

## Parameters

Edit `main.bicepparam`, replacing every `<...>` placeholder.

| Parameter | Meaning |
|-----------|---------|
| `location` | Region of the existing VNet; defaults to the deployment resource group's region. |
| `agentSubnetId` | Full resource ID of the existing delegated agent subnet. |
| `privateEndpointSubnetId` | Full resource ID of the existing private endpoint subnet. |
| `dnsZonesResourceGroupName` | Existing resource group containing all DNS zones listed above. |
| `dnsZonesSubscriptionId` | Bare GUID of the DNS subscription; defaults to the workload subscription. |
| `resourceNamePrefix` | 2-10 lowercase alphanumeric characters; defaults to `aifoundry`. Other characters fail template evaluation with an explicit error. |
| `modelName`, `modelFormat`, `modelVersion`, `modelSkuName`, `modelCapacity` | Model deployment configuration. |
| `deployCapabilityHost` | Deploy the project capability host and its post-provisioning data-plane role assignments. Defaults to `true`; set to `false` for the first phase of a staged deployment. |

The deployment command's subscription and resource group replace Terraform's `subscription_id_resources` and `resource_group_name_resources`.
Resource names use a deterministic suffix derived from the workload resource group, rather than Terraform's random suffix, so redeploying with unchanged parameters reuses the same names. This is a new deployment, not an in-place migration of Terraform-managed resources.
Set `location` explicitly to the existing VNet's region; the resource group's metadata location can be different.

## Validate and deploy

From this directory, after signing in with `az login`, select the workload subscription and validate:

```powershell
az account set --subscription '<workload-subscription-id>'
az bicep build --file main.bicep --outfile azuredeploy.json
az bicep build-params --file main.bicepparam --outfile azuredeploy.parameters.json
az deployment group validate --resource-group '<workload-resource-group>' --template-file main.bicep --parameters main.bicepparam
az deployment group what-if --resource-group '<workload-resource-group>' --template-file main.bicep --parameters main.bicepparam
```

Review the changes, then deploy:

```powershell
az deployment group create --name foundry-byovnet --resource-group '<workload-resource-group>' --template-file main.bicep --parameters main.bicepparam
```

Outputs include the project endpoint and resource IDs. Access the private Foundry endpoint from the VNet, VPN, ExpressRoute, or a connected jump host.

### Two-stage deployment

Like [template 15a](../15a-private-network-evaluation-only-setup/add-project-capability-host.md), this template can provision the infrastructure first and add the project capability host later.
For a new environment, use this approach to separate initial role assignment creation from capability-host provisioning without adding deployment scripts or a fixed sleep.

1. **Infrastructure phase:** Set `deployCapabilityHost = false` in `main.bicepparam`, then run the validation, what-if, and deployment commands above. This creates the account, project, model, data stores, connections, private endpoints, tracing, and initial RBAC. It skips the project capability host, the Cosmos DB data contributor assignment, and the conditional Storage Blob Data Owner assignment. The account capability host is still created automatically by network injection. Standard agents are not ready to use yet.
2. **Agent phase:** Confirm that the account, project, and automatically created account capability host are all `Succeeded`, and allow initial RBAC time to propagate. Then change only `deployCapabilityHost` to `true`. Repeat validation, what-if, and deployment using the **same subscription, resource group, and other parameter values**. The project capability host is created before its Cosmos DB data contributor and conditional Storage Blob Data Owner assignments.

Unlike the evaluation-only 15a procedure, rerun **this full template** for the agent phase rather than deploying only the standalone capability-host module: the standard agent also needs those post-provisioning data-plane role assignments.
Deterministic resource names preserve the infrastructure and project between phases. If deploying the generated ARM files instead of Bicep, rebuild both files after changing `main.bicepparam`.

The phase boundary is manual; it does not detect whether RBAC is effective or guarantee propagation has completed. Seeing a role assignment listed is not proof of effective permissions. If capability-host provisioning reports a transient authorization error, allow more time and rerun the agent phase.
Use incremental deployment mode (the default). Setting `deployCapabilityHost` back to `false` does not delete a previously created host or its assignments in incremental mode; it is not a cleanup mechanism.

### Local regression checks

After rebuilding `azuredeploy.json`, check phase conditions, dependency ordering, Storage role-assignment naming, and AMPLS DNS wiring without creating Azure resources:

```powershell
python -m unittest discover -s tests -v
```

## Security and operational notes

- Authentication and network settings match Terraform 15b: Foundry and Search allow Entra ID and API-key authentication but disable public network access. Storage disables shared keys and public blobs, denies network traffic by default, and retains the trusted Azure services exception. Cosmos DB disables local authentication and public access.
- Application Insights uses private ingestion through AMPLS; public queries remain enabled, subject to authorization. The project receives Log Analytics Reader and Privileged Monitoring Data Reader on Application Insights to read traces, including GenAI content.
- The existing blob private DNS zone is associated with both the Storage and AMPLS private endpoints, so Azure Monitor's blob records are populated without creating or relinking the shared zone.
- The project receives Cosmos DB Operator, Storage Blob Data Contributor, Search Index Data Contributor, and Search Service Contributor before capability-host provisioning. Afterward, it receives Cosmos DB's built-in data contributor role at account scope and the same conditional Storage Blob Data Owner assignment as Terraform 15b, limited for blob-tag operations to this project's agent containers.
- The Storage Blob Data Contributor assignment name includes the project's principal ID, so recreating a project identity does not try to update an immutable role assignment to a different principal.
- Bicep uses dependency ordering and explicit `ServicePrincipal` role-assignment types instead of Terraform's fixed identity/RBAC sleeps. Use the two-stage deployment above to separate initial RBAC from capability-host provisioning. The default `deployCapabilityHost = true` preserves single-deployment behavior.
- The delegated agent subnet cannot be shared across Foundry accounts. This template does not add private tools, APIM, ACR, or managed networking.

## Cleanup

ARM deployments do not provide a Terraform-style `destroy`. Delete only the resources created by this sample, not the shared VNet, subnets, or DNS zones. Do not delete the workload resource group unless it is dedicated to this deployment.

Delete the **project capability host first**, then the account capability host before removing the Foundry account. If removing the account entirely, [purge the deleted account](https://learn.microsoft.com/azure/ai-services/recover-purge-resources?tabs=azure-portal#purge-a-deleted-resource) to release its network dependencies. Allow up to approximately 20 minutes for the delegated subnet to become reusable.
