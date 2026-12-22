resource "aws_s3_bucket" "artifacts" {
  bucket_prefix = "appconfig-poc-"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "server" {
  bucket      = aws_s3_bucket.artifacts.id
  key         = "app/server.py"
  source      = "${path.module}/app/server.py"
  source_hash = filemd5("${path.module}/app/server.py")
}
