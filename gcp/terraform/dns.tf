# Public DNS zone for jeffdoesdata.ca, plus the service account that
# cert-manager (Let's Encrypt DNS-01) uses to write _acme-challenge TXT records.
#
# Lab names live under lab.jeffdoesdata.ca and point at private
# 192.168.30.0/24 addresses — they only resolve to something reachable from
# inside the home network.  The service account KEY is deliberately not
# created here (a Terraform-made key lands in plaintext in the state
# bucket); create it with gcloud and pipe it straight into the cluster
# Secret.

# The zone was created by hand on 2026-12-28; this adopts it into state
# without changing it.
import {
  to = google_dns_managed_zone.jeffdoesdata
  id = "projects/${var.project_id}/managedZones/jeffdoesdata-ca"
}

resource "google_dns_managed_zone" "jeffdoesdata" {
  name        = "jeffdoesdata-ca"
  dns_name    = "jeffdoesdata.ca."
  description = "Public zone for jeffdoesdata.ca"
  visibility  = "public"

  # Deleting the zone would break the registrar's NS delegation.
  lifecycle {
    prevent_destroy = true
  }
}

# Only Let's Encrypt may issue certificates for this domain.
resource "google_dns_record_set" "caa" {
  managed_zone = google_dns_managed_zone.jeffdoesdata.name
  name         = google_dns_managed_zone.jeffdoesdata.dns_name
  type         = "CAA"
  ttl          = 3600
  rrdatas = [
    "0 issue \"letsencrypt.org\"",
    "0 issuewild \"letsencrypt.org\"",
  ]
}

# --- Lab host records ---

locals {
  lab_a_records = {
    "nas1"   = "192.168.30.9" # area51nas1 TrueNAS web UI
    "photos" = "192.168.30.9" # PhotoPrism TrueNAS app on area51nas1 (:20800)
    "nas2"   = "192.168.30.8" # area51nas2 TrueNAS web UI
  }
}

resource "google_dns_record_set" "lab_a" {
  for_each     = local.lab_a_records
  managed_zone = google_dns_managed_zone.jeffdoesdata.name
  name         = "${each.key}.lab.${google_dns_managed_zone.jeffdoesdata.dns_name}"
  type         = "A"
  ttl          = 300
  rrdatas      = [each.value]
}

# --- DNS-01 service account ---
# cert-manager in K3s is the single ACME client for every lab certificate
# (cluster ingress, NAS units, Zabbix); a separate push job delivers the
# non-cluster ones.  Scoped to this one zone.

resource "google_service_account" "acme_certmanager" {
  account_id   = "acme-certmanager"
  display_name = "ACME DNS-01 (cert-manager in K3s)"
  description  = "Writes _acme-challenge TXT records in jeffdoesdata-ca"
}

resource "google_dns_managed_zone_iam_member" "acme_dns_admin" {
  managed_zone = google_dns_managed_zone.jeffdoesdata.name
  role         = "roles/dns.admin"
  member       = "serviceAccount:${google_service_account.acme_certmanager.email}"
}

moved {
  from = google_dns_managed_zone_iam_member.acme_dns_admin["certmanager"]
  to   = google_dns_managed_zone_iam_member.acme_dns_admin
}
