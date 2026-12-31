# Implementation plan: arXiv Paper Curator on GCP

Status as of 2026-12-29. Epics contain stories, which are written out with acceptance criteria and tests in [stories.md](stories.md). Each story is one unit of work to review and accept before the next starts.

**Goal:** a low-cost pilot on Google Kubernetes Engine (GKE) that loads arXiv papers daily, answers questions about them, deploys through a pipeline, and can be shared with chosen people behind Google sign-in.

## 1. Where the project stands

| Area | State |
|---|---|
| Infrastructure, images, cluster add-ons | Images are stored. The cluster and its disks were deleted with `cluster.sh down` on 2026-12-29; `up` recreates them |
| API, Gradio, Airflow, databases | Deployed; smoke test passed |
| Paper loading | 30 papers were loaded, 20 with full text. They now exist only in the 2026-12-28 backup, which expires after 14 days. 10 skipped by the app's 30-page / 20 MB limits |
| **Search and answers** | **Not working: 0 chunks indexed.** The stored Jina key has no balance (error 402) |
| Backup | Runs and reaches the bucket. Restore not tested |
| Pause / down / up script | `pause` was proven through Terraform and `down` ran on 2026-12-29. `up` has not run end to end |
| CI/CD, public access, tracing, alerts | Not started, except the $100 budget alert |
| Tests | 75 unit tests pass; 22 agent tests error on missing fixtures. 13 files need formatting, 11 lint errors |

## 2. Prerequisites

| # | Prerequisite | Needed for | State |
|---|---|---|---|
| P1 | GCP project with billing, Owner role. Its ID is only in the git-ignored `terraform.tfvars` | Everything | Ready |
| P2 | `gcloud`, `kubectl`, `helm`, Docker Desktop, Git Bash, `uv` | Everything | Ready |
| P3 | Norton: gcloud trusts its certificate; cluster address excluded from HTTPS scanning | All cluster work | Ready. Redo the exclusion after each `down` |
| P4 | Home IP listed in `admin_cidrs` | All cluster work | Ready. Update when the IP changes |
| P5 | **Jina key that returns `200`** | Epic 2 onwards | **Blocked, owner: you** |
| P6 | Harness account; a card may be needed for its hosted builds | Epics 4 and 5 | Not started |
| P7 | GitHub token or app connection for Harness, both repositories | Epics 4 and 5 | Not started |
| P8 | A domain whose DNS you can edit | Backlog B.2 | Not confirmed |
| P9 | Google accounts of the people to invite | Backlog B.2 | Not started |
| P10 | Langfuse Cloud keys, and whether the account is EU or US | Story 6.1 | Keys stored; origin and region not confirmed |

## 3. Decisions

| # | Decision | Outcome |
|---|---|---|
| D1 | Embeddings | **Decided 2026-12-29:** keep Jina. Ollama embeddings are backlog story B.1 |
| D2 | Pipeline tool | **Decided 2026-12-29:** Harness |
| D3 | Public access | **Decided 2026-12-29:** stay private until Epics 2 and 3 are done. Public access is backlog story B.2 |
| D4 | Cluster between work sessions | **Open.** Recommended: `pause` for days, `down` for a week or more |

## 4. Order and dependencies

```mermaid
flowchart LR
  E1[1 Foundation: done] --> E2[2 Working answers]
  E1 --> E3[3 App reliability]
  E3 --> E4[4 CI]
  E2 --> E5[5 CD]
  E4 --> E5
  E2 --> E6[6 Operations]
  E3 --> E6
  E5 --> E7[7 Handover]
  E6 --> E7
  E2 -.-> B2[Backlog B.2: public access]
  E3 -.-> B2
```

Epic 3 needs neither Jina nor the cluster, so it can go ahead while Jina is blocked.

## 5. Stories

**Owner:** *You* = needs your account, payment or decision. *Claude* = implementation. **Size:** S = one small change, M = several files or systems, L = should be split if it grows. **Cluster:** whether VMs must be running, which costs money.

### Epic 1: Foundation (done)

| ID | Story | Evidence |
|---|---|---|
| 1.1 | App images ready for Kubernetes | Images `411b30a` in the registry |
| 1.2 | Network, GKE, registry, buckets, secrets, budget through Terraform | Plan showed no differences after apply |
| 1.3 | External Secrets and cluster configuration | Secret store ready |
| 1.4 | Database and app Helm charts installed | Smoke test passed |

### Epic 2: Working answers on real papers

| ID | Story | Owner | Depends on | Cluster | Size |
|---|---|---|---|---|---|
| 2.1 | Get a funded Jina key (P5) (**done for now**) | You | None | No | S |
| 2.2 | Commit and merge the script, test fix and docs | Claude, you approve | None | No | S |
| 2.3 | Prove `up` from the paused state (**done for now**) | You run, Claude checks | 2.2 | Yes | S |
| 2.4 | Index the stored papers (**done for now**) | Claude | 2.1, 2.3 | Yes | S |
| 2.5 | Test every way of asking a question (**done**) | Claude | 2.4 | Yes | M |
| 2.6 | Prove data survives restarts and a backup can be restored | Claude | 2.4 | Yes | M |
| 2.7 | Prove `down`, then `up` from nothing | You run, Claude checks | 2.6 | Yes | M |

Tasks and acceptance:

- **2.1** Test keys with the one-line check; save the working one if it is not already stored. *Done when* Jina returns `200` for the key in Secret Manager. **Done for now (2026-12-31):** The key works (`200`), but Jina still rate-limits it (`429`).
- **2.2** Review the diff, commit on `first-deployment`, open a pull request. *Done when* merged to `main`.
- **2.3** *Done when* the script ends with a passing smoke test and the 30 papers are still there. **Done for now (2026-12-31):** Starting from paused has not been tested. A fresh build did pass its smoke test.
- **2.4** Sync the key, restart API and Airflow, index all 30 papers. *Done when* the 20 papers with full text have chunks in `arxiv-papers-chunks`. **Done for now (2026-12-31):** Only 4 of the 12 papers with text are indexed (140 chunks); the other 8 hit the Jina rate limit.
- **2.5** Test `/ask`, `/stream`, `/ask-agentic` and Gradio with questions the papers can answer and one that is off topic; repeat a question to check the cache. *Done when* answers cite the right papers (except `/ask-agentic`, see 3.9), the off-topic question is declined, and response times are recorded. **Done (2026-12-31):** every route works; answer quality is tracked in 3.10 ([results](results/2.5.md)).
- **2.6** Restart OpenSearch and compare counts (Postgres is already proven); restore a dump into a scratch database. *Done when* counts match in both cases.
- **2.7** Run `down`, check `status` for leftovers, run `up`, add the new Norton exclusion, load papers for one weekday. *Done when* the app answers questions on the new cluster.

### Epic 3: App reliability (application repository)

| ID | Story | Owner | Depends on | Cluster | Size |
|---|---|---|---|---|---|
| 3.1 | Make indexing failures visible and safe | Claude | None | No | M |
| 3.2 | Add a command to rebuild the search index from Postgres | Claude | 3.1 | No | M |
| 3.3 | Report model failures as errors, not "out of scope" | Claude | None | No | S |
| 3.4 | Repair the 22 broken agent tests | Claude | None | No | M |
| 3.5 | Make API tests run without services | Claude | 3.8 | No | M |
| 3.6 | Clean up formatting, lint and wrong documentation | Claude | 3.1 to 3.5, 3.8, 3.9 | No | S |
| 3.7 | Build, push and deploy images with these fixes | Claude, you approve | 2.5, 3.6 | Yes | S |
| 3.8 | Honour the options sent to `/ask-agentic` | Claude | None | No | S |
| 3.9 | Return sources from `/ask-agentic` | Claude | None | No | M |
| 3.10 | Improve answer quality | Claude, you judge | 2.5 | Yes | L |

- **3.1** Today a Jina failure leaves the Airflow task green. Old chunks are also deleted *before* new embeddings exist, so an outage during re-indexing would empty the index. Embed first and replace after; fail the task when papers had text but nothing was indexed. *Done when* tests cover total failure, partial failure and a paper with no text.
- **3.2** The daily job indexes only its newest papers, so a lost index cannot be rebuilt today. *Done when* one command re-indexes every stored paper and is documented.
- **3.3** If the guardrail's model call fails, it scores 50 against a threshold of 60, so users see "out of scope". *Done when* they get a clear error and a test covers it.
- **3.4** Define the missing shared fixtures. *Done when* all 43 agent tests run and pass.
- **3.5** Stop the tests needing real Redis or Telegram. *Done when* the suite passes with no services running.
- **3.6** Run `ruff format` and `ruff check --fix` as a separate commit; correct endpoints in the README and Langfuse variable names in `.env.example`. *Done when* both ruff checks pass.
- **3.7** *Done when* the smoke test and story 2.5's questions pass on the new images.
- **3.8** The endpoint ignores the requested model, result count and search mode. This also causes the two known `KeyError` test failures. *Done when* the options are used and those tests pass.
- **3.9** No step in the agent records its sources, so the list is always empty. *Done when* each paper used is listed once.
- **3.10** Fix wrong answers, invented citations, cut-off prompts and the missing off-topic check ([results](results/2.5.md)). *Done when* at least four of the five test questions are answered correctly on every route, with no invented citations.

### Epic 4: Continuous integration

| ID | Story | Owner | Depends on | Cluster | Size |
|---|---|---|---|---|---|
| 4.1 | Set up the Harness account, project and GitHub connection | You, guided | D2, P6, P7 | No | S |
| 4.2 | Let Harness push images without stored keys | Claude, you approve | 4.1 | No | S |
| 4.3 | Check every application pull request | Claude | 4.1, 3.4 to 3.6 | No | M |
| 4.4 | Check every CD pull request | Claude | 2.2, 4.1 | No | S |
| 4.5 | Build and push images on `main` | Claude | 4.2, 4.3 | No | M |

- **4.1** Confirm the plan allows hosted builds and Helm deployments. If not, GitHub Actions is the fallback. *Done when* Harness can read both repositories.
- **4.2** Set `harness_account_id` in Terraform and apply with `-var running=false` so the VMs stay off. *Done when* a test pipeline can push to the registry, and only from your account.
- **4.3** Lint and unit tests. *Done when* a deliberately broken pull request is blocked.
- **4.4** Terraform format, validate and tests; Helm lint; shell script check. *Done when* a broken pull request is blocked.
- **4.5** Tag both images with the commit. *Done when* a merge produces both images with no manual step.

### Epic 5: Continuous deployment

| ID | Story | Owner | Depends on | Cluster | Size |
|---|---|---|---|---|---|
| 5.1 | Install the Harness delegate | Claude; you store the token | 4.1, 2.3 | Yes | S |
| 5.5 | Set up the Harness account and configure it for deployment (done before 5.2) | You, guided | 4.1, 4.2, 5.1 | Yes | M |
| 5.2 | Deploy the app with approval, smoke test and rollback | Claude | 5.5, 4.5, 2.5 | Yes | M |
| 5.3 | Separate, manually started pipeline for the databases | Claude | 5.2, 2.6 | Yes | S |
| 5.4 | Prove rollback | Claude | 5.2 | Yes | S |

- **5.1** Add the token to Secret Manager, set the account ID in `platform`, and make `cluster.sh` pass it so `up` does not remove the delegate. *Done when* Harness shows the delegate as connected.
- **5.5** Project, connectors (GitHub, Google Cloud by OIDC, cluster through the delegate), service and environment. *Done when* every connection test passes and no Google key is stored in Harness.
- **5.2** *Done when* a merged change reaches the cluster after one approval.
- **5.3** *Done when* a database chart change deploys with approval and no data loss.
- **5.4** Deploy a broken image. *Done when* the previous version is restored automatically.

### Epic 6: Operations

| ID | Story | Owner | Depends on | Cluster | Size |
|---|---|---|---|---|---|
| 6.1 | Turn on Langfuse tracing | You confirm, Claude | 2.5, P10 | Yes | S |
| 6.2 | Alert on failed paper loads, restarts and full disks | Claude | 3.7 | Yes | M |
| 6.3 | Check real cost against the $100 budget | You and Claude | A few days of billing | No | S |
| 6.4 | Review access and secrets | Claude | 2.5 | Yes | M |

- **6.1** Questions and prompts will leave GCP. *Done when* a test question appears as a trace.
- **6.2** *Done when* a forced failure sends an email. Add an uptime check when B.2 is done.
- **6.3** *Done when* actual cost per running day is written down and D4 is confirmed.
- **6.4** Test that network rules block unwanted connections, disable old secret versions, scan images. *Done when* findings are fixed or accepted.

### Epic 7: Handover

| ID | Story | Owner | Depends on | Cluster | Size |
|---|---|---|---|---|---|
| 7.1 | Write the runbook: deploy, pause, restore, rotate keys, tear down | Claude | 2.7, 5.4 | No | M |
| 7.2 | Final acceptance from a clean `up` | You and Claude | Epics 2 to 6 | Yes | M |

- **7.1** *Done when* you can follow it without help.
- **7.2** *Done when* load, ask, deploy, roll back and restore all work in one session.

## 6. Backlog

Agreed but not scheduled. Each is ready to split into tasks when you bring it forward.

| ID | Story | Owner | Depends on | Cluster | Size |
|---|---|---|---|---|---|
| B.1 | Create embeddings in the cluster with Ollama, so no outside account is needed | Claude | 3.1, 3.2 | Yes, to test | L |
| B.2 | Make the app public behind Google sign-in | Claude and you | Epics 2 and 3, P8, P9 | Yes | L |
| B.3 | Skip large PDFs during paper loading, so they are not downloaded or reported as errors | Claude | Nothing | No | M |

**B.1 tasks**
1. Choose an embedding model. One with 1024 dimensions keeps the current index mapping; any other size needs a mapping change.
2. Add an Ollama embedding client behind the existing factory, chosen by a setting, with tests. Jina stays available.
3. Add the model to the data chart, allow Airflow to reach Ollama (network rules block it today), and check that memory is sufficient.
4. Rebuild the whole index with the command from 3.2. Embeddings from two models cannot be mixed.

*Done when* papers index and questions are answered with no Jina key present, and quality and speed are compared with Jina.

**B.2 tasks**
1. Confirm a domain, reserve the address and certificate in Terraform, and add the DNS records (you). *Check:* the certificate is active.
2. Set up the Google consent screen, test users and sign-in client (you, guided), and store the secret with `seed-secrets.sh`.
3. Turn on the load balancer with traffic still blocked. *Check:* both addresses redirect to Google sign-in. The API has no login of its own, so this must come first.
4. Allow traffic, then test an invited account, a refused account and a long answer.
5. Teach `cluster.sh down` to remove the load balancer. For now it stops with instructions.

*Done when* invited people can use the app and nobody else can.

**B.3 tasks**
1. Check the reported size before downloading, and stop a download that passes 5 MB when no size is reported.
2. Return "skipped" as its own result through the parser and the loading pipeline, so it is not counted as a failure.
3. Apply the size limit to cached files too, and delete downloaded files that are over the page limit.
4. Lower the default `PDF_PARSER__MAX_FILE_SIZE_MB` to 5 and add tests.

*Done when* an oversized paper is saved with metadata only, the run reports no error for it, and the other papers load.

## 7. Risks

| Risk | Effect | Response |
|---|---|---|
| Jina stays unfunded | No search or answers | Bring backlog story B.1 forward |
| The 1B model answers poorly | A working pilot with weak answers | Measure in 2.5. Try a larger model, which will be slower on CPU |
| Interruptible (Spot) VM is reclaimed | Ollama and Airflow stop briefly | Accepted for a pilot |
| One replica, one zone | Short outages during deploys | Accepted for a pilot |
| Airflow 2.10 is out of support | No security fixes | Keep private; plan an upgrade before production |
| Cluster left running | Unplanned cost | Run `cluster.sh pause`. Budget alerts do not stop spending |

## 8. How we work through it

1. You pick one story. Claude restates its scope and says whether it costs money or needs you.
2. Claude implements and tests only that story, on its own branch.
3. You review the result against "Done when". Commits, pushes and billable changes need your approval.
4. The cluster is paused at the end of each session unless you say otherwise.

**Suggested first five:** 2.2 → 3.1 → 3.4 → 2.1 → 2.3. The first three are not blocked by Jina and cost nothing to run.
