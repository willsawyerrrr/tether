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

module "macos" {
  source            = "git::https://github.com/willsawyerrrr/platform.git//terraform/modules/grafana-service?ref=main"
  service_namespace = "tether"
  service_name      = "macos"
  kind              = "native"
  folder_uid        = "services"
}

module "windows" {
  source            = "git::https://github.com/willsawyerrrr/platform.git//terraform/modules/grafana-service?ref=main"
  service_namespace = "tether"
  service_name      = "windows"
  kind              = "native"
  folder_uid        = "services"
}
