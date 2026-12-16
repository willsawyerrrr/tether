terraform {
  required_version = "~> 1.17"

  cloud {
    organization = "willsawyerrrr-dev"

    workspaces {
      name = "tether-grafana"
    }
  }

  required_providers {
    grafana = {
      source  = "grafana/grafana"
      version = "~> 5.3"
    }
  }
}

provider "grafana" {
  url = "https://willsawyerrrrdev.grafana.net"
}

# Every `service.name` Tether sends telemetry as, in namespace `tether`.
locals {
  services = {
    "macos"   = "native"
    "windows" = "native"
  }
}

module "service" {
  source   = "git::https://github.com/willsawyerrrr/platform.git//terraform/modules/grafana-service?ref=main"
  for_each = local.services

  service_namespace = "tether"
  service_name      = each.key
  kind              = each.value
  folder_uid        = "services"
}

module "app" {
  source = "git::https://github.com/willsawyerrrr/platform.git//terraform/modules/grafana-app?ref=main"

  service_namespace = "tether"
  title             = "Tether"
  services          = local.services
  folder_uid        = "services"
}

moved {
  from = module.macos
  to   = module.service["macos"]
}

moved {
  from = module.windows
  to   = module.service["windows"]
}
