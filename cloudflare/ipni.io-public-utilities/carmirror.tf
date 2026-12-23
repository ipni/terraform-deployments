# The indexers' CAR mirror: an R2 bucket with a copy of the advertisements they
# ingested and their entries, one gzipped CAR per advertisement
# (<adCid>.car.gz), plus each provider's latest advertisement
# (<providerID>.head). An indexer that is catching up reads from it instead of
# the provider, which may be slow or gone.
#
# It replaces the mirror attached to sf, so that it outlives sf. The files are
# copied from there once; after that an indexer writes new ones with an S3 key
# limited to this bucket. That key is made by hand (R2 > Manage API tokens,
# Object Read & Write), as Terraform would keep it in the state.
#
# On ipni.io because R2 only serves a bucket on an active zone of its own
# account, and cid.contact is still pending in this one.

locals {
  carmirror_hostname = "carmirror.ipni.io"
}

resource "cloudflare_r2_bucket" "carmirror" {
  account_id = local.account_id
  name       = "ipni-carmirror"
  # A hint, only honoured when the bucket is first created: near
  # indexerschic1, between sf and indexersamst1.
  location = "enam"
  # Not Infrequent Access: it bills twice as much per write, and for reads.
  storage_class = "Standard"

  lifecycle {
    # For providers that are gone, this may be the only copy left.
    prevent_destroy = true
  }
}

# Public and read-only: the same files are public today at
# https://cid.contact/carmirror/. Indexers read them without credentials.
# Cloudflare adds the hostname's DNS record itself, so it isn't in dns.tf.
resource "cloudflare_r2_custom_domain" "carmirror" {
  account_id  = local.account_id
  bucket_name = cloudflare_r2_bucket.carmirror.name
  zone_id     = local.zone_id
  domain      = local.carmirror_hostname
  enabled     = true
  min_tls     = "1.2"

  # Never serve the bucket before the cache rule is there.
  depends_on = [cloudflare_ruleset.cache]
}

# Cloudflare caches .gz files and 404s by default. Neither is safe here: an
# indexer rewrites a CAR that was incomplete, and writes one that was missing.
# Little is lost, as most files are read once per indexer and R2 has no
# egress fees.
resource "cloudflare_ruleset" "cache" {
  zone_id = local.zone_id
  kind    = "zone"
  name    = "default"
  phase   = "http_request_cache_settings"
  rules = [{
    description = "CAR mirror: bypass cache (${local.managed_by})"
    enabled     = true
    expression  = "(http.host eq \"${local.carmirror_hostname}\")"
    action      = "set_cache_settings"
    action_parameters = {
      cache = false
    }
  }]
}
