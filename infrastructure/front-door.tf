# One origin group, origin, custom domain and route per prototype, all on the shared endpoint.
# The web apps have public access disabled, so Front Door reaches them via Private Link.
# NOTE: each Private Link connection must be approved on the web app (Networking > Private endpoint connections).

resource "azurerm_cdn_frontdoor_origin_group" "web_app" {
  for_each = local.app_services

  name                     = "${local.org}-fd-${local.service_name}-${replace(each.key, "_", "-")}-${var.environment}"
  cdn_frontdoor_profile_id = data.azurerm_cdn_frontdoor_profile.shared.id
  session_affinity_enabled = true

  # no health_probe: a single origin per group, and password-protected apps may not return 200 on "/"
  load_balancing {
    additional_latency_in_milliseconds = 0
    sample_size                        = 16
    successful_samples_required        = 3
  }

  provider = azurerm.tooling
}

resource "azurerm_cdn_frontdoor_origin" "web_app" {
  for_each = local.app_services

  name                          = "${local.org}-fd-${local.service_name}-${replace(each.key, "_", "-")}-${var.environment}"
  cdn_frontdoor_origin_group_id = azurerm_cdn_frontdoor_origin_group.web_app[each.key].id
  enabled                       = true

  certificate_name_check_enabled = true

  host_name          = azurerm_linux_web_app.web_app[each.key].default_hostname
  origin_host_header = azurerm_linux_web_app.web_app[each.key].default_hostname
  http_port          = 80
  https_port         = 443
  priority           = 1
  weight             = 1000

  private_link {
    request_message        = "Front Door access to ${each.value.name}"
    target_type            = "sites"
    location               = module.primary_region.location
    private_link_target_id = azurerm_linux_web_app.web_app[each.key].id
  }

  provider = azurerm.tooling
}

resource "azurerm_cdn_frontdoor_custom_domain" "web_app" {
  for_each = local.app_services

  name                     = "${local.org}-fd-${local.service_name}-${replace(each.key, "_", "-")}-${var.environment}"
  cdn_frontdoor_profile_id = data.azurerm_cdn_frontdoor_profile.shared.id
  host_name                = var.web_domains[each.key]

  tls {
    certificate_type = "ManagedCertificate"
  }

  provider = azurerm.tooling
}

resource "azurerm_cdn_frontdoor_route" "web_app" {
  for_each = local.app_services

  name                          = "${local.org}-fd-${local.service_name}-${replace(each.key, "_", "-")}-${var.environment}"
  cdn_frontdoor_endpoint_id     = data.azurerm_cdn_frontdoor_endpoint.shared.id
  cdn_frontdoor_origin_group_id = azurerm_cdn_frontdoor_origin_group.web_app[each.key].id
  cdn_frontdoor_origin_ids      = [azurerm_cdn_frontdoor_origin.web_app[each.key].id]

  forwarding_protocol    = "HttpsOnly"
  https_redirect_enabled = true
  patterns_to_match      = ["/*"]
  supported_protocols    = ["Http", "Https"]

  cdn_frontdoor_custom_domain_ids = [azurerm_cdn_frontdoor_custom_domain.web_app[each.key].id]
  link_to_default_domain          = false

  provider = azurerm.tooling
}

resource "azurerm_cdn_frontdoor_custom_domain_association" "web_app" {
  for_each = local.app_services

  cdn_frontdoor_custom_domain_id = azurerm_cdn_frontdoor_custom_domain.web_app[each.key].id
  cdn_frontdoor_route_ids        = [azurerm_cdn_frontdoor_route.web_app[each.key].id]

  provider = azurerm.tooling
}

# WAF: one shared policy for all prototypes
resource "azurerm_cdn_frontdoor_firewall_policy" "prototypes" {
  name                = replace("${local.org}-waf-${local.service_name}-${var.environment}", "-", "")
  resource_group_name = var.front_door_config.rg
  sku_name            = "Premium_AzureFrontDoor"
  enabled             = true
  mode                = "Prevention"

  tags = local.tags

  managed_rule {
    type    = "Microsoft_DefaultRuleSet"
    version = "2.2"
    action  = "Block"
  }

  managed_rule {
    type    = "Microsoft_BotManagerRuleSet"
    version = "1.1"
    action  = "Block"
  }

  provider = azurerm.tooling
}

resource "azurerm_cdn_frontdoor_security_policy" "prototypes" {
  name                     = replace("${local.org}-sec-${local.service_name}-${var.environment}", "-", "")
  cdn_frontdoor_profile_id = data.azurerm_cdn_frontdoor_profile.shared.id

  security_policies {
    firewall {
      cdn_frontdoor_firewall_policy_id = azurerm_cdn_frontdoor_firewall_policy.prototypes.id

      association {
        dynamic "domain" {
          for_each = azurerm_cdn_frontdoor_custom_domain.web_app
          content {
            cdn_frontdoor_domain_id = domain.value.id
          }
        }
        patterns_to_match = ["/*"]
      }
    }
  }

  provider = azurerm.tooling
}
