# Off-box backup of the IPNI content cluster (ipni/workers, content.yml): every
# pin the cluster holds, exported as a CAR file, plus a daily copy of the
# pinset. The three content boxes hold every pin, but an unpin on one box
# reaches all three and nothing else holds some of the content (dist.ipfs.tech,
# the sites recovered from the retired collab cluster, users' pins), so this is
# the copy that survives a mistake or losing all three boxes.
#
# Applied by hand by someone with IAM rights, like bootstrap/: the CI roles
# can only reach state, not create buckets or IAM users.
#
# Layout (written by the content-backup CronJob in ipni/workers):
#   cars/<cid>.car         one per pinned root CID, never rewritten
#   pinsets/<date>.ndjson  the cluster's pinset (names, metadata) that day
#   incoming/<cid>.car     an upload in progress; moved to cars/ only once
#                          `ipfs dag export` exits cleanly

terraform {
  required_version = ">= 1.16"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      managed-by = "terraform: ipni/terraform-deployments aws/content-backup"
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-2"
}

variable "bucket_name" {
  type    = string
  default = "ipni-content-backup"
}

resource "aws_s3_bucket" "backup" {
  bucket = var.bucket_name

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_ownership_controls" "backup" {
  bucket = aws_s3_bucket.backup.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "backup" {
  bucket                  = aws_s3_bucket.backup.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backup" {
  bucket = aws_s3_bucket.backup.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Versioning: the writer can overwrite an object (S3 has no put-only
# permission), so a bad overwrite leaves the previous version recoverable.
resource "aws_s3_bucket_versioning" "backup" {
  bucket = aws_s3_bucket.backup.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backup" {
  bucket = aws_s3_bucket.backup.id

  # Partial uploads from a job that died: incoming/ only ever holds work in
  # progress, and a CAR is moved out of it as soon as it is complete.
  rule {
    id     = "expire-incoming"
    status = "Enabled"
    filter {
      prefix = "incoming/"
    }
    expiration {
      days = 2
    }
    noncurrent_version_expiration {
      noncurrent_days = 1
    }
  }

  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 2
    }
  }

  # An overwritten or deleted CAR or pinset stays recoverable for 90 days.
  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

# The CronJob's identity. The boxes are not in AWS, so it needs a long-lived
# access key: create it by hand (README) so its secret never lands in state.
resource "aws_iam_user" "writer" {
  name = "ipni-content-backup-writer"
}

# Write and read, but no delete outside incoming/: a compromised box cannot
# remove the backup, and versioning covers overwrites.
data "aws_iam_policy_document" "writer" {
  statement {
    sid       = "List"
    actions   = ["s3:ListBucket", "s3:ListBucketMultipartUploads"]
    resources = [aws_s3_bucket.backup.arn]
  }

  statement {
    sid = "ReadWrite"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:AbortMultipartUpload",
      "s3:ListMultipartUploadParts",
    ]
    resources = [
      "${aws_s3_bucket.backup.arn}/cars/*",
      "${aws_s3_bucket.backup.arn}/pinsets/*",
      "${aws_s3_bucket.backup.arn}/incoming/*",
    ]
  }

  # rclone's move from incoming/ to cars/ is a server-side copy, then a delete.
  statement {
    sid       = "DeleteIncoming"
    actions   = ["s3:DeleteObject"]
    resources = ["${aws_s3_bucket.backup.arn}/incoming/*"]
  }
}

resource "aws_iam_user_policy" "writer" {
  name   = "content-backup-writer"
  user   = aws_iam_user.writer.name
  policy = data.aws_iam_policy_document.writer.json
}

output "bucket" {
  value = aws_s3_bucket.backup.id
}

output "region" {
  value = var.region
}

output "writer_user" {
  value = aws_iam_user.writer.name
}
