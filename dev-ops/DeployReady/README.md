# Kora Analytics API: DeployReady

An automated delivery pipeline for a small Node.js API. Every merge to `main` is tested, built into a Docker image, deployed to AWS and health-checked. If the new version is unhealthy, the previous one is restored automatically.

**Live endpoint:** http://51.21.4.190/health

| Document | Contents |
| --- | --- |
| [DEPLOYMENT.md](DEPLOYMENT.md) | Server setup, IAM roles, pipeline and rollback |
| [OBSERVABILITY.md](OBSERVABILITY.md) | Logs, health checks, alarm and troubleshooting |

## Architecture

```mermaid
flowchart TD
    dev[Merge to main] --> test

    subgraph gha[GitHub Actions]
        test[Test] --> build[Build image] --> deploy[Deploy]
    end

    build -->|push image| ecr[Amazon ECR]
    deploy -->|run deploy.sh through SSM| api

    subgraph ec2[EC2 server]
        timer[Health check, every minute] --> api[kora-api container]
    end

    ecr -->|pull image| api
    user[Users] -->|HTTP port 80| api
    api -->|logs| cw[CloudWatch]
    timer -->|health metric| cw
    cw -->|alarm| email[Email through SNS]
```

## The API

| Method | Route | Description |
| --- | --- | --- |
| GET | `/health` | Returns `{ "status": "ok" }` |
| GET | `/metrics` | Returns uptime, memory use and Node version |
| POST | `/data` | Returns the JSON body it receives |

The application logic is unchanged from the original challenge.

## Run it locally

You need Git and Docker with Docker Compose.

```bash
git clone https://github.com/adeyemodanointed/AmaliTech-DEG-Project-based-challenges.git
cd AmaliTech-DEG-Project-based-challenges/dev-ops/DeployReady
cp .env.example .env
docker compose up --build
```

In another terminal:

```bash
curl http://localhost:3000/health
```

To use a different port inside the container, change `PORT` in `.env`. The address on your machine stays `localhost:3000`.

To run the tests, you need Node.js 22:

```bash
cd app
npm ci
npm test
```

## Project structure

```text
.github/workflows/deploy.yml    Pipeline (at the top of the repository)
dev-ops/DeployReady/
├── app/                        The Node.js API and its tests
├── scripts/deploy.sh           Deploys, checks health and rolls back
├── monitoring/                 The health check that runs on the server
├── docs/images/                Screenshots
├── Dockerfile
├── docker-compose.yml
├── .env.example
├── DEPLOYMENT.md
└── OBSERVABILITY.md
```

## Key decisions

| Decision | Why |
| --- | --- |
| Run the container as the `node` user | Limits what an attacker could do if the app were compromised |
| Copy the package files before the code in the Dockerfile | Docker can reuse the installed dependencies when only the code changes |
| Tag images with the Git commit ID | Shows exactly what is running and gives rollbacks an exact target |
| Use OIDC instead of AWS access keys | No long-lived AWS credentials are stored in GitHub |
| Deploy through SSM instead of SSH | Port 22 stays limited to my IP |
| Send logs to CloudWatch | Logs survive when a deployment replaces the container |

## Bonus

I added a CloudWatch alarm that emails me when `/health` stops responding. See [OBSERVABILITY.md](OBSERVABILITY.md#alarm).

## Known limitations

Each deployment causes a short downtime, there is one server, and traffic uses HTTP rather than HTTPS. [DEPLOYMENT.md](DEPLOYMENT.md#known-limitations) explains what I would change for production.
