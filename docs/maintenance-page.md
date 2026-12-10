# Maintenance page

The maintenance page tells users the service is unavailable while we do work that needs them kept off the app, such as rewriting data the running code can't read yet. It's a static nginx site in `maintenance_page/`, deployed alongside the app in the environment's namespace. Test, preproduction and production have one. Development and review apps don't.

## Turning it on and off

```bash
gh workflow run maintenance.yml -f environment=<test|preproduction|production> -f mode=enable
gh workflow run maintenance.yml -f environment=<test|preproduction|production> -f mode=disable
```

Enabling builds and pushes the page's image to `ghcr.io/dfe-digital/find-a-lost-trn-maintenance`, then runs `maintenance_page/scripts/failover.sh`. That creates the `find-a-lost-trn-maintenance` deployment and service, points the environment's internal ingress at it, and adds two ingresses: a temp host that still reaches the app, and a maintenance host that always shows the page. Disabling runs `failback.sh`, which points the ingress back at the app and deletes everything enabling created.

The public host follows the internal ingress. Front Door sends the internal host name to the cluster, because the domains config doesn't set `null_host_header`, so there's no separate external ingress to switch.

| Environment   | Public host                                | Temp host, reaches the app                        | Maintenance host, shows the page                         |
| ------------- | ------------------------------------------ | ------------------------------------------------- | -------------------------------------------------------- |
| Test          | `test.find-a-lost-trn.education.gov.uk`    | `find-a-lost-trn-temp.test.teacherservices.cloud` | `find-a-lost-trn-maintenance.test.teacherservices.cloud` |
| Preproduction | `preprod.find-a-lost-trn.education.gov.uk` | `find-a-lost-trn-temp.test.teacherservices.cloud` | `find-a-lost-trn-maintenance.test.teacherservices.cloud` |
| Production    | `find-a-lost-trn.education.gov.uk`         | `find-a-lost-trn-temp.teacherservices.cloud`      | `find-a-lost-trn-maintenance.teacherservices.cloud`      |

Check the public host after every enable or disable, not only the workflow's result.

**Test and preproduction share their maintenance objects.** Both run in the `tra-test` namespace, so they share one maintenance deployment, service, maintenance host and temp host. Enabling the second one repoints the temp host at it. Disabling either deletes the deployment and service the other is still pointing at, which leaves the other answering 503 until it's disabled too or a deploy resets its ingress.

## Keeping the page up through a deploy

Every deploy is a terraform apply, and the apply resets the ingress to the app. To keep users on the page across a deploy, set `send_traffic_to_maintenance_page` to `true` in that environment's `terraform/aks/workspace_variables/<environment>.tfvars.json`. The apply then points the ingress at the maintenance service instead.

**Only set it while maintenance is enabled in that environment.** Without the maintenance service, the ingress has nothing to send traffic to and answers 503.

While the flag is `true`, the deploy's smoke test skips itself with a warning, because every page would answer with the maintenance page. A run that warns after maintenance has ended means the flag was left on. Set the flag back to `false` in a later change: that deploy is what brings users back. Then disable maintenance to clean up.

## What to expect while it's up

- `/` answers 200 with the page. Every other path answers 500 with the page, so `/health` and `/health/all` fail.
- StatusCake alerts its contact groups, because it checks `/health/all`.
- A deploy's "Deploy Domains" jobs go red on the health check and post a failure to Teams. The app deploy itself is unaffected.

## If the page disappears

Put it back with the tag of the image the enable run built. The script stops on an unbound variable without it. It takes the tag alone, after the `:`, not the whole image reference: the reference's slashes break the script's substitution.

```bash
kubectl -n <namespace> get deployment find-a-lost-trn-maintenance -o jsonpath='{.spec.template.spec.containers[0].image}' | sed 's/.*://'
MAINTENANCE_IMAGE_TAG=<tag> make <environment> maintenance-fail-over
```

Or re-run the enable workflow, which builds a new image and takes a couple of minutes longer. If an enable fails at the image push with `denied`, re-run it. If it keeps failing, someone with package admin in DFE-Digital needs to give this repo's Actions write access to the `find-a-lost-trn-maintenance` package.
