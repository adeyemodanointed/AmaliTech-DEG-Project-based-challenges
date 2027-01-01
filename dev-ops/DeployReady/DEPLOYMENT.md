# Deployment

The Kora Analytics API runs as a Docker container on an AWS EC2 server. Every merge to `main` is tested, built, deployed and health-checked automatically. A release that fails its health check is rolled back.

**Live endpoint:** http://51.21.4.190/health

## Cloud provider and service

I used **AWS** because it is the cloud platform I have access to and have used before.

| Service | What it does here |
| --- | --- |
| EC2 (`t3.micro`, Amazon Linux 2023) | Runs the container |
| ECR | Stores the Docker images privately |
| Systems Manager (SSM) | Lets the pipeline run the deploy script on the server |
| IAM | Controls what the server and the pipeline may do |
| CloudWatch and SNS | Logs, health metric, alarm and email alerts |

I chose EC2 because the brief asks for a virtual machine, and one small container does not need a cluster. Everything runs in `eu-north-1` (Stockholm).

## How I set up the server

1. Launched a `t3.micro` instance with Amazon Linux 2023.
2. Attached the IAM role `kora-ec2-role`.
3. Created a security group with these inbound rules:

   | Port | Source | Purpose |
   | --- | --- | --- |
   | 80 (HTTP) | Anywhere | Public access to the API |
   | 22 (SSH) | My IP only | Administration |

4. Attached an Elastic IP, so the address stays the same if the server is stopped and started.

### IAM roles

There are two roles, each limited to its own job.

**`kora-ec2-role`, used by the server**

| Policy | Allows |
| --- | --- |
| `AmazonSSMManagedInstanceCore` | Receiving commands through SSM |
| `AmazonEC2ContainerRegistryReadOnly` | Pulling images, but not pushing them |
| `kora-write-logs` | Writing to the `/kora/api` log group only |
| `kora-write-metrics` | Publishing metrics in the `Kora` namespace only |

**`kora-github-role`, used by the pipeline**

| Policy | Allows |
| --- | --- |
| `kora-ecr-push` | Pushing images to the `kora-api` repository only |
| `kora-ssm-deploy` | Running shell commands on this one server, and reading the results |

Only workflows running on the `main` branch of this repository can use `kora-github-role`.

## How I installed Docker and pulled the image

On the server:

```bash
sudo dnf install -y docker
sudo systemctl enable --now docker
```

`enable --now` starts Docker immediately and again after every reboot.

The image is **not built on the server**. It is built elsewhere, stored in ECR, and the server only pulls it. I did the first deployment by hand, building the image in AWS CloudShell, to understand each step before automating it. The pipeline now does the building.

To pull an image manually, replace `COMMIT_ID` with a tag from ECR:

```bash
REGISTRY=$(aws sts get-caller-identity --query Account --output text).dkr.ecr.eu-north-1.amazonaws.com
aws ecr get-login-password --region eu-north-1 | sudo docker login --username AWS --password-stdin $REGISTRY
sudo docker pull $REGISTRY/kora-api:COMMIT_ID
```

The server logs in using its IAM role, so no AWS keys are stored on it.

## How to check that the container is running

On the server:

```bash
sudo docker ps --filter name=kora-api
```

The status should start with `Up`. The image tag is the Git commit that is currently live.

From anywhere:

```bash
curl http://51.21.4.190/health
```

Expected response: `{"status":"ok"}`

## How to view the logs

On the server:

```bash
sudo docker logs --tail 50 kora-api
```

Logs are also kept in CloudWatch, in the log group `/kora/api`, with one stream per release. See [OBSERVABILITY.md](OBSERVABILITY.md).

## How a deployment works

The workflow is in [`.github/workflows/deploy.yml`](../../.github/workflows/deploy.yml). It is at the top of the repository because GitHub only runs workflows from there.

| Job | Runs on | What it does |
| --- | --- | --- |
| `test` | Pull requests and `main` | Installs dependencies and runs the tests |
| `build` | `main` only, if `test` passes | Builds the image, tags it with the commit ID and pushes it to ECR |
| `deploy` | `main` only, if `build` passes | Runs [`scripts/deploy.sh`](scripts/deploy.sh) on the server through SSM |

The deploy script:

1. Notes which image is running now.
2. Pulls the new image. If this fails, it stops and the live app is not touched.
3. Replaces the old container with the new one.
4. Tries `/health` up to 10 times.
5. If the app is healthy, the deployment succeeds.
6. If not, it prints the container's logs, restarts the previous image and fails the workflow.

The workflow stays red even when the rollback succeeds, so a failed release is never hidden. Images are tagged with the commit ID rather than `latest`, so a rollback always returns to one exact version.

### Testing the rollback

I broke a release on purpose by making the container start a file that does not exist. The tests and the build still passed, because neither of them starts the container.

- The new container crashed with `Cannot find module '/app/missing.js'`.
- All 10 health checks failed.
- The script restored the previous image, `/health` returned `ok` again, and the workflow failed as intended.

See the [failed run](https://github.com/adeyemodanointed/AmaliTech-DEG-Project-based-challenges/actions/runs/53126725341) and the [successful run after the fix](https://github.com/adeyemodanointed/AmaliTech-DEG-Project-based-challenges/actions/runs/53127732804).

![Failed deployment and automatic rollback](docs/images/rollback.png)

## Why there is no SSH key or registry token in GitHub

The brief gives an SSH key and a registry token as examples of secrets. This setup needs neither:

- **OIDC instead of AWS keys.** GitHub proves its identity to AWS and receives temporary credentials for each run. These also provide the ECR login, so there is no long-lived key or token to leak.
- **SSM instead of SSH.** GitHub's runners do not use my IP, so deploying over SSH would have meant opening port 22 more widely. With SSM, the port stays restricted.

GitHub stores one secret, `AWS_ROLE_ARN`, and one variable, `EC2_INSTANCE_ID`.

## Bonus: cloud monitoring alarm

I added a CloudWatch alarm that emails me when `/health` stops responding. The pipeline only checks health during a deployment, so without the alarm a crash at any other time would go unnoticed until a customer complained, which is the problem Kora started with. Setup and testing are described in [OBSERVABILITY.md](OBSERVABILITY.md).

## Problems I solved

**GitHub could not assume the AWS role.** The pipeline failed with `Not authorized to perform sts:AssumeRoleWithWebIdentity`. I used CloudTrail to compare the identity GitHub sent with the one my trust policy expected. GitHub was including numeric account and repository IDs that my policy did not have. I updated the policy to the exact value instead of loosening it with a wildcard.

**A syntax error in the deploy script.** When I added CloudWatch logging, a misplaced `}` made `deploy.sh` invalid. The [deploy failed](https://github.com/adeyemodanointed/AmaliTech-DEG-Project-based-challenges/actions/runs/53129174031), and I corrected it in the next pull request.

## Known limitations

- **Short downtime on each deployment**, because the old container is removed before the new one starts. Running both versions behind a load balancer would avoid this.
- **One server**, so the API is down if the server is down.
- **HTTP only.** Production would need a domain name and a TLS certificate.
- **The server was set up by hand.** Terraform would make it repeatable.
