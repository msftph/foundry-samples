# Copyright (c) Microsoft. All rights reserved.

import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class StagedDeploymentTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.template = json.loads(
            (ROOT / "azuredeploy.json").read_text(encoding="utf-8")
        )
        cls.resources = cls.template["resources"]
        cls.modules = {
            resource["name"]: resource
            for resource in cls.resources
            if resource["type"] == "Microsoft.Resources/deployments"
        }
        cls.cosmos_data_role = next(
            resource
            for resource in cls.resources
            if resource["type"]
            == "Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments"
        )

    def test_infrastructure_phase_skips_only_host_and_post_host_roles(self):
        deferred = (
            self.modules["project-capability-host"],
            self.cosmos_data_role,
            self.modules["project-storage-owner"],
        )
        for resource in self.resources:
            with self.subTest(resource=resource["name"]):
                if resource in deferred:
                    self.assertEqual(
                        "[parameters('deployCapabilityHost')]",
                        resource.get("condition"),
                    )
                else:
                    self.assertNotIn("condition", resource)

    def test_agent_phase_preserves_role_and_connection_ordering(self):
        self.assertTrue(
            self.template["parameters"]["deployCapabilityHost"]["defaultValue"]
        )
        host_dependencies = self.modules["project-capability-host"]["dependsOn"]
        for name in (
            "project-cosmos-operator",
            "project-storage-contributor",
            "project-search-roles",
        ):
            self.assertIn(
                f"[resourceId('Microsoft.Resources/deployments', '{name}')]",
                host_dependencies,
            )
        self.assertEqual(
            3,
            sum(
                "Microsoft.CognitiveServices/accounts/projects/connections"
                in dependency
                for dependency in host_dependencies
            ),
        )
        for resource in (
            self.cosmos_data_role,
            self.modules["project-storage-owner"],
        ):
            with self.subTest(resource=resource["name"]):
                self.assertIn(
                    "[resourceId('Microsoft.Resources/deployments', "
                    "'project-capability-host')]",
                    resource["dependsOn"],
                )

    def test_storage_contributor_assignment_tracks_identity_recreation(self):
        module = self.modules["project-storage-contributor"]["properties"]
        self.assertIn(
            ".identity.principalId",
            module["parameters"]["projectPrincipalId"]["value"],
        )
        assignment = next(
            resource
            for resource in module["template"]["resources"]
            if resource["type"] == "Microsoft.Authorization/roleAssignments"
        )
        self.assertIn("parameters('projectPrincipalId')", assignment["name"])
        self.assertEqual(
            "[parameters('projectPrincipalId')]",
            assignment["properties"]["principalId"],
        )

    def test_ampls_associates_the_existing_blob_dns_zone(self):
        module = self.modules["monitor-private-link"]["properties"]
        zone_id = module["parameters"]["existingBlobDnsZoneId"]["value"]
        self.assertIn("parameters('dnsZonesSubscriptionId')", zone_id)
        self.assertIn("parameters('dnsZonesResourceGroupName')", zone_id)
        self.assertIn("privatelink.blob.core.windows.net", zone_id)
        template = module["template"]
        zone_group = next(
            resource
            for resource in template["resources"]
            if resource["type"]
            == "Microsoft.Network/privateEndpoints/privateDnsZoneGroups"
        )
        self.assertIn(
            "parameters('existingBlobDnsZoneId')",
            zone_group["properties"]["privateDnsZoneConfigs"],
        )
        self.assertNotIn(
            "privatelink.blob.core.windows.net",
            template["variables"]["monitorDnsZoneNames"],
        )
        self.assertEqual(
            "", template["parameters"]["existingBlobDnsZoneId"]["defaultValue"]
        )


if __name__ == "__main__":
    unittest.main()
