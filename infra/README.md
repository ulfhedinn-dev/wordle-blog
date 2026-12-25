# Shared owner alert path (`ulfhedinn-owner-alerts`)

`owner-alerts.yml` is a small CloudFormation stack that lets ulfhedinn-dev sites without an AWS app of their own (wordle-blog, random-shopper, trmnl-school-menu) email the owner when something breaks. GitHub's own failure emails go to whoever triggered the run, which is usually the posting bot, so they don't count as an owner alert.

It lives here because wordle-blog is the first site to use it. It isn't wordle-blog-specific, and it can move to a shared ulfhedinn-dev IAM repo once one exists.

| Resource | Name |
|---|---|
| SNS topic | `ulfhedinn-owner-alerts` (us-east-1), with the owner's email subscription |
| IAM role | `github-owner-alerts-publish`: GitHub OIDC, `main` branch only, `sns:Publish` on that topic and nothing else |
| IAM user | `k3s-cluster-owner-alerts`: static key for the home k3s cluster (no OIDC there). `sns:Publish` on that topic, plus `cloudwatch:PutMetricData` in namespace `Ulfhedinn/K3s` only. No console login |
| IAM user | `k3s-cluster-grafana-readonly`: static key for the cluster Grafana's CloudWatch data source. Read-only: `cloudwatch:GetMetricData`, `GetMetricStatistics`, `ListMetrics`, `DescribeAlarms`, `DescribeAlarmsForMetric`, `DescribeAlarmHistory`; plus read-only CloudWatch Logs on the givemeyour-email Lambda and API Gateway log groups only (ULF-1230). No writes, no console login |
| CloudWatch alarm | `k3s-cluster-heartbeat-missing`: emails the topic after 15–20 minutes with no `Heartbeat` metric from the cluster, and again when it recovers |

Cost: about $0.40/month: $0.10 for the alarm and $0.30 for the one custom metric. SNS email is free for the first 1,000 a month, and IAM is free.

The topic policy also lets CloudWatch alarms in this account publish to the topic. A custom topic policy replaces the default one, so alarm actions fail without that grant.

## Deploy / update (owner-approved changes only)

This creates production AWS resources outside any app's deploy pipeline. Apply it only after the owner signs off on the change.

Before the first deploy, run two checks:

```sh
aws cloudformation validate-template --region us-east-1 --template-body file://infra/owner-alerts.yml
# The existing GitHub OIDC provider must list sts.amazonaws.com, or the role's aud condition never matches:
aws iam get-open-id-connect-provider --query ClientIDList \
  --open-id-connect-provider-arn "arn:aws:iam::$(aws sts get-caller-identity --query Account --output text):oidc-provider/token.actions.githubusercontent.com"
```

```sh
aws cloudformation deploy \
  --region us-east-1 \
  --stack-name ulfhedinn-owner-alerts \
  --template-file infra/owner-alerts.yml \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides \
      OwnerEmail='<owner alert address>' \
      GitHubOidcProviderArn="arn:aws:iam::$(aws sts get-caller-identity --query Account --output text):oidc-provider/token.actions.githubusercontent.com"
```

On later updates, **leave `OwnerEmail` out** of `--parameter-overrides`: `deploy` reuses the previous value. Only pass it to change the address. A new or mistyped address replaces the subscription, and alerts stop until someone confirms the new one.

After the first deploy:

1. Confirm the subscription **without clicking the link**. Every SNS email has an unsubscribe link that anyone can use, including a mail scanner or someone the alert was forwarded to. Confirming from the CLI means only an authenticated AWS principal can unsubscribe:
   - In the AWS Notifications email, copy the **Confirm subscription** link but don't open it. Take its `Token=` value.
   - Run `aws sns confirm-subscription --region us-east-1 --topic-arn <TopicArn> --token <Token> --authenticate-on-unsubscribe true`.
   - Check it worked: `aws sns list-subscriptions-by-topic --topic-arn <TopicArn>` should show a real subscription ARN, not `PendingConfirmation`.
   - If the link was already clicked, alerts still work, but anyone with an alert email can unsubscribe. That's acceptable. If it does get unsubscribed, re-running the deploy won't bring it back, because CloudFormation doesn't notice the deletion. Instead, run `aws sns subscribe --region us-east-1 --topic-arn <TopicArn> --protocol email --notification-endpoint <address>` and confirm it as above.
2. Set the repository **variables** (not secrets) on each site that uses it, taking the values from the stack outputs:
   - `OWNER_ALERTS_ROLE_ARN` = `RoleArn`
   - `OWNER_ALERTS_TOPIC_ARN` = `TopicArn`
3. Test: run that site's canary with `workflow_dispatch` on `main` while it fails, or publish by hand with `aws sns publish --topic-arn <TopicArn> --subject test --message test`. Then confirm the email arrived.

## Adding a site

Add its subject to the role's trust list in `owner-alerts.yml` and ship that as a reviewed PR. The subject has to be ID-qualified, because the plain `repo:ulfhedinn-dev/<repo>:…` form never matches this org's tokens (ULF-56):

```
repo:ulfhedinn-dev@337987238/<repo>@<repo-id>:ref:refs/heads/main
```

To get `<repo-id>`, run `gh api repos/ulfhedinn-dev/<repo> --jq .id`. Jobs that assume the role must **not** set `environment:`. A job with an environment gets an `environment:<name>` subject, and the role rejects it.

## k3s-cluster key

The cluster's access key is created by hand, never by CloudFormation, so the secret doesn't show up in stack outputs or events. It is piped straight into a SealedSecret, so the plaintext key is never written to disk or pasted anywhere; only the encrypted file is:

```sh
set -o pipefail
# Stop if the user already has a key: rotate instead (below).
aws iam list-access-keys --user-name k3s-cluster-owner-alerts
# Fetch the controller's public cert first, so a cluster problem stops you before a key exists.
# The read-only kubeconfig is enough.
kubeseal --controller-namespace sealed-secrets --controller-name sealed-secrets --fetch-cert > sealing-cert.pem
openssl x509 -in sealing-cert.pem -noout -enddate   # must print a date; stop here if it errors
aws iam create-access-key --user-name k3s-cluster-owner-alerts --output json \
  | jq '{apiVersion: "v1", kind: "Secret", type: "Opaque",
         metadata: {name: "owner-alerts-aws", namespace: "monitoring"},
         stringData: {AWS_ACCESS_KEY_ID: .AccessKey.AccessKeyId, AWS_SECRET_ACCESS_KEY: .AccessKey.SecretAccessKey}}' \
  | kubeseal --cert sealing-cert.pem --scope strict -o yaml \
  > sealed-secret-owner-alerts-aws.yaml
# --validate passes an empty file, so check the content too.
grep -q 'AWS_SECRET_ACCESS_KEY:' sealed-secret-owner-alerts-aws.yaml \
  && kubeseal --controller-namespace sealed-secrets --controller-name sealed-secrets --validate < sealed-secret-owner-alerts-aws.yaml
```

If any step after `create-access-key` fails, nobody holds the new key: delete it (`aws iam list-access-keys`, then `aws iam delete-access-key --access-key-id <id>`) and start again. Keep `cli_history` off in the AWS CLI config, or the secret is saved under `~/.aws/cli/history`.

Then commit the file to k3s-cluster as `infrastructure/monitoring/sealed-secret-owner-alerts-aws.yaml`. To rotate: create a second key the same way, land the new SealedSecret, wait for the cluster to pick it up, then `aws iam delete-access-key` the old one.

## k3s-cluster Grafana key

The cluster Grafana's CloudWatch data source uses its own read-only user, `k3s-cluster-grafana-readonly`, so a leaked Grafana key can read metrics and alarms but can't send alerts or write metrics, and can read logs only for the givemeyour-email groups. The key is made the same way as the one above: by hand, piped straight into a SealedSecret.

```sh
set -o pipefail
# Stop if the user already has a key: rotate instead (below).
aws iam list-access-keys --user-name k3s-cluster-grafana-readonly
kubeseal --controller-namespace sealed-secrets --controller-name sealed-secrets --fetch-cert > sealing-cert.pem
openssl x509 -in sealing-cert.pem -noout -enddate   # must print a date; stop here if it errors
aws iam create-access-key --user-name k3s-cluster-grafana-readonly --output json \
  | jq '{apiVersion: "v1", kind: "Secret", type: "Opaque",
         metadata: {name: "grafana-cloudwatch-readonly", namespace: "grafana"},
         stringData: {"aws-access-key-id": .AccessKey.AccessKeyId, "aws-secret-access-key": .AccessKey.SecretAccessKey}}' \
  | kubeseal --cert sealing-cert.pem --scope strict -o yaml \
  > sealed-secret-grafana-cloudwatch-readonly.yaml
grep -q 'aws-secret-access-key:' sealed-secret-grafana-cloudwatch-readonly.yaml \
  && kubeseal --controller-namespace sealed-secrets --controller-name sealed-secrets --validate < sealed-secret-grafana-cloudwatch-readonly.yaml
```

The same clean-up rule applies: if a step after `create-access-key` fails, delete the new key and start again.

Commit the file to k3s-cluster next to `infrastructure/monitoring/helmrelease-grafana.yaml`, where the Grafana CloudWatch data source reads it. Check the key from a shell that has it: `aws cloudwatch describe-alarms --max-items 1` should work and `aws cloudwatch put-metric-data` should be denied.

To rotate: create a second key the same way (a user can hold two), land the new SealedSecret, restart Grafana (`kubectl -n grafana rollout restart deploy/grafana`) and check a CloudWatch panel loads, then `aws iam delete-access-key` the old one. `aws iam get-access-key-last-used --access-key-id <old id>` should stop advancing before you delete it.

## Roll back

`aws cloudformation delete-stack --region us-east-1 --stack-name ulfhedinn-owner-alerts`. The sites' alert steps skip themselves when `OWNER_ALERTS_ROLE_ARN` is empty, so delete the repo variables as well. Delete the access keys of both k3s-cluster users (`k3s-cluster-owner-alerts` and `k3s-cluster-grafana-readonly`) first (`aws iam delete-access-key`), or CloudFormation can't delete the users. The same applies if you remove just one of them by reverting its part of the template and redeploying.
