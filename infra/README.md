# Shared owner alert path (`ulfhedinn-owner-alerts`)

`owner-alerts.yml` is a small CloudFormation stack that lets ulfhedinn-dev sites without an AWS app of their own (wordle-blog, random-shopper, trmnl-school-menu) email the owner when something breaks. GitHub's own failure emails go to whoever triggered the run, which is usually the posting bot, so they don't count as an owner alert.

It lives here because wordle-blog is the first site to use it. It isn't wordle-blog-specific, and it can move to a shared ulfhedinn-dev IAM repo once one exists.

| Resource | Name |
|---|---|
| SNS topic | `ulfhedinn-owner-alerts` (us-east-1), with the owner's email subscription |
| IAM role | `github-owner-alerts-publish`: GitHub OIDC, `main` branch only, `sns:Publish` on that topic and nothing else |

Cost: $0 (SNS email is free for the first 1,000 a month; IAM is free).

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

## Roll back

`aws cloudformation delete-stack --region us-east-1 --stack-name ulfhedinn-owner-alerts`. The sites' alert steps skip themselves when `OWNER_ALERTS_ROLE_ARN` is empty, so delete the repo variables as well.
