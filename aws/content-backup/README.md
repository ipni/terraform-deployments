# Content cluster backup bucket

The S3 bucket that the `content-backup` CronJob in
[ipni/workers](https://github.com/ipni/workers) (`content.yml`) copies the
content cluster's pins into, and the IAM user it writes as. See the comment
at the top of `main.tf` for why it exists and how the bucket is laid out.

Applied **by hand**, by someone with IAM rights, like `bootstrap/`. CI does
not plan or apply this stack: its roles can only reach state.

## Apply

```sh
aws login
cd aws/content-backup
terraform init
terraform plan     # expect: 1 bucket and its 5 settings, 1 IAM user and its policy
terraform apply
```

If the bucket name is taken (names are global), set `-var bucket_name=...` and
use the same name in the workers vault below.

## Give the CronJob its key

The access key is created outside Terraform so that its secret never lands in
state:

```sh
aws iam create-access-key --user-name ipni-content-backup-writer
```

Put the key ID and secret in the ipni/workers group vault for the content
boxes (`group_vars/ipfs_nodes/vault.yml`) as
`vault_content_backup_aws_access_key_id` and
`vault_content_backup_aws_secret_access_key`, store a copy in the operators'
secret store, then run `ansible-playbook content.yml` from ipni/workers.
Don't paste the secret anywhere else.

To rotate: create a second key, update the vault and run `content.yml`, then
`aws iam delete-access-key` the old one.

## Restore

```sh
aws s3 ls s3://ipni-content-backup/pinsets/          # the pinset for a given day
aws s3 cp s3://ipni-content-backup/cars/<cid>.car .  # CARs are in Glacier Instant Retrieval
ipfs dag import <cid>.car                            # then pin it in the cluster
```

The ipni/workers README ("Content backup") has the steps for the cluster.
