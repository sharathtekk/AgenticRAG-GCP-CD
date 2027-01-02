# User stories: arXiv Paper Curator on GCP

Ready to copy into a ticket tool. Order, decisions and risks are in the [implementation plan](implementation-plan.md). Written 2026-12-29. Epic 1 is done and has no stories here.

**Fields**
- **Owner:** *You* = needs your account, payment or decision. *Claude* = implementation.
- **Size:** S = one small change, M = several files or systems, L = split it when scheduled.
- **Cluster:** *Yes* means the VMs must be running, which costs money.
- **Tests:** automated where the story changes code. Stories about accounts or the live system have a check to run instead.

## Running the tests

Tests live in [story-tests](story-tests) until their story is implemented. Implementing a story includes moving its file to the destination written on the file's first lines.

```bash
# Application stories: run from the arxiv-paper-curator folder
uv run python -m pytest -c pyproject.toml --rootdir . ../AgenticRAG-GCP-CD/docs/story-tests/app/FILE

# Infrastructure stories: run from the AgenticRAG-GCP-CD folder in Git Bash
bash docs/story-tests/cd/FILE
```

All of them were run on 2026-12-29 against the current code. None needs the cluster or any paid service.

| Story | File | Result today | Why |
|---|---|---|---|
| 2.2 | `tests/cluster_script_test.sh` (moved) | Passes | Protects the finished script |
| 3.1 | `app/test_indexing_safety.py` | 4 fail, 2 pass | Defects not fixed yet |
| 3.2 | `app/test_reindex.py` | 4 error | Command not written yet |
| 3.3 | `app/test_guardrail_failure.py` | 2 fail, 1 passes | Defect not fixed yet |
| 3.4 | Existing `tests/unit/services/agents` | 22 error, 21 pass | Fixtures missing |
| 3.5 | `app/test_isolated_startup.py` | 1 error | Needs real Redis today |
| 3.6 | `app/test_documentation.py` | 2 fail | Documentation is wrong |
| 3.8 | `app/test_agentic_options.py` | 4 fail | Options are ignored |
| 3.9 | `app/test_agentic_sources.py` | 2 fail, 1 passes | Sources are never recorded |
| 4.4, 6.1, 6.4, B.2 | `cd/helm_test.sh` | Passes | Protects existing safety rules |
| 5.1 | `cd/cluster_script_harness_test.sh` | 1 fails, 2 pass | Script does not support Harness yet |
| B.1 | `app/test_ollama_embeddings.py` | 1 fails, 3 error, 1 passes | Client not written yet |

---

# Epic 2: Working answers on real papers

## 2.1 Get a funded Jina API key

**Owner:** You | **Size:** S | **Cluster:** No | **Depends on:** nothing | **Blocks:** 2.4

**Status:** Done for now (2026-12-31). The key works (`200`), but Jina still rate-limits it (`429`).

**Description:** As the project owner, I need a Jina key with available balance, so that papers can be turned into searchable data. The stored key is valid but has no balance.

**Acceptance criteria**
1. Given the key in Secret Manager, when one test request is sent to Jina, then it returns `200`.
2. The newest version of `jina-api-key` holds that key: one copy, 65 characters.
3. The key does not appear in Git, tickets or chat.

**Check:** in Git Bash, paste the key once when asked. It prints only the last four characters and the result.

```bash
read -rsp "Key to test: " K; echo; printf 'header = "Authorization: Bearer %s"\n' "$K" | curl -s -K - -H "Content-Type: application/json" -d '{"model":"jina-embeddings-v3","input":["test"]}' -o /dev/null -w "ends in ${K: -4}: %{http_code}\n" https://api.jina.ai/v1/embeddings; unset K
```

## 2.2 Merge the cluster on/off script and planning documents

**Owner:** Claude; you approve | **Size:** S | **Cluster:** No | **Depends on:** nothing | **Blocks:** 2.3, 4.4

**Description:** As the project owner, I want the pause, delete and start script in the main branch, so that I can control cost from any checkout. Includes the Terraform test fix, README updates, this file and the plan.

**Acceptance criteria**
1. `pause`, `down` and `up` change nothing until the requested word is typed.
2. `down` stops if its plan would delete secrets, buckets or images, or if a public load balancer exists.
3. `up` and `pause` stop if their plan would delete anything.
4. No secret or `terraform.tfvars` is committed.
5. The pull request is merged to `main`.

**Tests:** `bash tests/cluster_script_test.sh`, plus `terraform test` in `terraform/infra` (3 pass).

## 2.3 Prove the cluster starts from paused

**Owner:** You run it; Claude checks | **Size:** S | **Cluster:** Yes | **Depends on:** 2.2 | **Blocks:** 2.4, 5.1

**Status:** Done for now (2026-12-31). Starting from paused has not been tested. A fresh build did pass its smoke test.

**Description:** As the project owner, I want one command that brings the paused system back with its data, so that I only pay while working.

**Note:** the cluster was deleted with `down` on 2026-12-29, so the first `up` builds a new, empty one. For criterion 2, first restore the 2026-12-28 backup, or load papers again and expect different counts. For criterion 1, `pause` it and run `up` again.

**Acceptance criteria**
1. Given a paused cluster, when `up` runs, then it ends with a passing smoke test.
2. Postgres still holds 30 papers, 20 with full text.
3. The time taken is recorded in the README.
4. `pause` afterwards leaves no VMs.

**Check**

```bash
bash scripts/cluster.sh up
kubectl exec -n arxiv postgres-0 -- psql -U postgres -d rag_db -Atc "select count(*), count(raw_text) from papers"   # 30|20
```

## 2.4 Index the stored papers

**Owner:** Claude | **Size:** S | **Cluster:** Yes | **Depends on:** 2.1, 2.3 | **Blocks:** 2.5, 2.6

**Status:** Done for now (2026-12-31). Only 4 of the 12 papers with text are indexed (140 chunks); the other 8 hit the Jina rate limit.

**Description:** As a researcher, I want the loaded papers to be searchable, so that questions can be answered from them. The index has 0 chunks today.

**Acceptance criteria**
1. The API and Airflow use the newest Jina key.
2. All 20 papers with full text have chunks in `arxiv-papers-chunks`.
3. Indexing reports 0 errors.
4. A search for words from a known title returns that paper first.

**Check:** `value` under `papers` should be 20.

```bash
kubectl exec -n arxiv opensearch-0 -- curl -s -H 'content-type: application/json' 'localhost:9200/arxiv-papers-chunks/_search?size=0' -d '{"aggs":{"papers":{"cardinality":{"field":"arxiv_id"}}}}'
```

## 2.5 Test every way of asking a question

**Owner:** Claude | **Size:** M | **Cluster:** Yes | **Depends on:** 2.4 | **Blocks:** 3.7, 5.2, 6.1, 6.4

**Status:** Done (2026-12-31). Every route works, but many answers were wrong; that is tracked in 3.10. See [the results](results/2.5.md).

**Description:** As a researcher, I want correct answers with sources from every entry point, so that I can trust the pilot.

**Acceptance criteria**
1. `/ask`, `/stream` and Gradio answer five prepared questions and name the right paper as a source.
2. `/ask-agentic` answers the same questions. Its missing sources are a known defect, fixed in 3.9.
3. `/ask-agentic` declines an off-topic question.
4. Repeating an `/ask` question returns the same answer faster, from the cache.
5. Questions, answers, sources and times are saved, with a short judgement of answer quality.

**Check:** with `kubectl -n arxiv port-forward svc/api 8000` running, send each question twice:

```bash
curl -s -w '\n%{time_total}s\n' localhost:8000/api/v1/ask -H 'content-type: application/json' -d '{"query":"QUESTION"}'
```

## 2.6 Prove data survives restarts and backups can be restored

**Owner:** Claude | **Size:** M | **Cluster:** Yes | **Depends on:** 2.4 | **Blocks:** 2.7, 5.3

**Description:** As the project owner, I want proof that data can be recovered, so that a failure does not lose the papers. Postgres restart and backup creation are already proven.

**Acceptance criteria**
1. After the OpenSearch pod is deleted, it returns with the same chunk count.
2. A dump restored into a scratch database has the same number of papers as the live one.
3. The scratch database is removed afterwards.
4. The restore steps in `helm/README.md` work exactly as written.

**Check:** follow "Restore a backup" in `helm/README.md`, then run 2.3's count query against `restored` and `rag_db`.

## 2.7 Prove delete and rebuild from nothing

**Owner:** You run it; Claude checks | **Size:** M | **Cluster:** Yes | **Depends on:** 2.6 | **Blocks:** 7.1

**Description:** As the project owner, I want to delete the costly parts and rebuild them later, so that long breaks cost almost nothing. This deletes all papers.

**Acceptance criteria**
1. After `down`, `status` shows no cluster, VMs, disks or NAT.
2. Secrets, images, PDFs and backups still exist.
3. `up` rebuilds everything without asking for a key, and the smoke test passes.
4. After the new Norton exclusion and one paper load, a question is answered.
5. The total rebuild time is recorded.

**Check:** `bash scripts/cluster.sh down`, `status`, then `up`.

---

# Epic 3: App reliability

All stories here change the `arxiv-paper-curator` repository.

## 3.1 Make indexing failures visible and safe

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** nothing | **Blocks:** 3.2, 3.6, B.1

**Description:** As the project owner, I want a failed indexing run to show as failed and leave existing search data alone, so that problems are noticed and search keeps working. Today Airflow shows success when nothing was indexed, and old chunks are deleted before their replacements exist.

**Acceptance criteria**
1. Given an embedding failure, when a paper is re-indexed, then its existing chunks are kept.
2. Old chunks are removed only after new embeddings are ready.
3. One failing paper does not stop the others.
4. The Airflow task fails when errors occurred and nothing was indexed.
5. The task succeeds, with the error count reported, when only some papers failed.
6. Papers without text are not counted as errors.

**Tests:** `app/test_indexing_safety.py`

## 3.2 Rebuild the search index from Postgres

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** 3.1 | **Blocks:** 3.6, B.1

**Description:** As the project owner, I want one command that re-indexes every stored paper, so that a lost or changed index can be recovered. The daily job indexes only its newest papers.

**Acceptance criteria**
1. Every paper with text is indexed exactly once, in batches.
2. Existing chunks are replaced, not duplicated.
3. An empty database is not an error.
4. Totals and errors are printed, and the command exits with a failure code if any paper failed.
5. The command and how to run it in the cluster are documented.

**Tests:** `app/test_reindex.py`. It defines the function to build, `reindex_all`.

## 3.3 Report model failures as errors

**Owner:** Claude | **Size:** S | **Cluster:** No | **Depends on:** nothing | **Blocks:** 3.6

**Description:** As a researcher, I want a clear message when the language model is unavailable, so that I do not think my question was rejected. Today a failure is scored 50, below the limit of 60, and shown as "out of scope".

**Acceptance criteria**
1. When the scope check cannot reach or understand the model, an error is raised instead of a score.
2. `/ask-agentic` then returns `503` with a "try again" message that does not mention scope.
3. Off-topic questions are still declined as before.

**Tests:** `app/test_guardrail_failure.py`

## 3.4 Repair the broken agent tests

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** nothing | **Blocks:** 3.6, 4.3

**Description:** As a developer, I want the agent tests to run, so that changes to the agent are checked. 22 tests cannot start because their shared fixtures were never written.

**Acceptance criteria**
1. The missing fixtures are defined in one shared file.
2. Tests that replace the old method name `create_llm` use the real one, `get_langchain_model`.
3. All 43 existing tests pass, and none is skipped or deleted.
4. Any product defect they reveal is fixed or gets its own story.

**Tests:** the existing suite: `uv run pytest tests/unit/services/agents`

## 3.5 Make API tests run without services

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** 3.8 | **Blocks:** 3.6, 4.3

**Description:** As a developer, I want the API tests to run on any machine, so that the pipeline can use them. Today they need Redis, wait about 30 seconds each without it, and can start the real Telegram bot.

**Acceptance criteria**
1. With no services running, `uv run pytest tests/api` passes.
2. No test connects to Redis, Postgres, OpenSearch, Ollama or Telegram, whatever `.env` contains.
3. The whole folder finishes in under a minute.

**Tests:** `app/test_isolated_startup.py`, plus the existing `tests/api`. The new test must be in `tests/api` to find its fixture. To run it from here, add `-p tests.api.conftest`.

## 3.6 Clean up formatting, lint and documentation

**Owner:** Claude | **Size:** S | **Cluster:** No | **Depends on:** 3.1 to 3.5, 3.8, 3.9 | **Blocks:** 3.7, 4.3

**Description:** As a developer, I want clean checks and correct documentation, so that the pipeline can enforce them. 13 files need formatting, 11 imports are unsorted, and the README lists endpoints that do not exist.

**Acceptance criteria**
1. `uv run ruff format --check` and `uv run ruff check` pass.
2. Formatting is a separate commit with no behaviour change.
3. Every endpoint in the README table exists.
4. `.env.example` uses the Langfuse names the app reads (`LANGFUSE__...`).
5. The known issues in `CLAUDE.md` match reality.

**Tests:** `app/test_documentation.py`

## 3.7 Release the fixes to the cluster

**Owner:** Claude; you approve | **Size:** S | **Cluster:** Yes | **Depends on:** 2.5, 3.6 | **Blocks:** 6.2

**Description:** As the project owner, I want the reliability fixes running in the cluster, so that the pilot benefits from them.

**Acceptance criteria**
1. Both images are built from a merged commit and tagged with it.
2. The smoke test passes on the new images.
3. The questions from 2.5 pass again, and `/ask-agentic` now lists sources.
4. Going back to `411b30a` is documented.

**Check:** `helm test app -n arxiv --logs`, then repeat 2.5.

## 3.8 Honour the options sent to /ask-agentic

**Owner:** Claude | **Size:** S | **Cluster:** No | **Depends on:** nothing | **Blocks:** 3.5, 3.6

**Description:** As an API user, I want the model, result count and search mode I send to be used, so that the response matches my request. They are ignored today, although the response repeats some of them as if they had been applied. This also causes two known test failures.

**Acceptance criteria**
1. The requested `model`, `top_k` and `use_hybrid` are passed to the agent and used in the search.
2. The response includes `rewritten_query`, empty when the question was not rewritten.
3. Defaults are unchanged when options are omitted.
4. One request's options never affect another's.

**Tests:** `app/test_agentic_options.py`, plus the existing `tests/api/routers/test_agentic_ask.py` (2 fail today). Criterion 4 needs a further test, written with the implementation.

## 3.9 Return sources from /ask-agentic

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** nothing | **Blocks:** 3.6

**Description:** As a researcher, I want the agent's answers to list the papers used, so that I can check them. No step in the agent records its sources, so the list is always empty.

**Acceptance criteria**
1. Given relevant papers were retrieved, the response lists their links.
2. Each paper appears once, even when several of its passages were used.
3. Papers judged not relevant are not listed.
4. The list is empty when the question is declined.

**Tests:** `app/test_agentic_sources.py` runs the real agent with a fake model. Criteria 3 and 4 need further tests, written with the implementation.

## 3.10 Improve answer quality

**Owner:** Claude; you judge the result | **Size:** L | **Cluster:** Yes | **Depends on:** 2.5 | **Blocks:** nothing

**Description:** As a researcher, I want answers that match the papers, so that I can rely on them without reading each paper. Testing for 2.5 found wrong answers, invented citations, cut-off prompts and no off-topic check on `/ask` and `/stream`. See [the results](results/2.5.md).

**Acceptance criteria**
1. The five questions from 2.5 are kept with the facts each answer must contain, taken from the papers.
2. On each of `/ask`, `/stream`, `/ask-agentic` and Gradio, at least four of the five answers are correct.
3. No answer cites a paper or ID that was not retrieved.
4. No prompt is longer than the model's limit: Ollama logs no `truncating input prompt`.
5. `/ask`, `/stream` and Gradio decline an off-topic question, as `/ask-agentic` does.
6. The model and settings used, response times and any change in running cost are recorded.

**Note:** no fix is chosen yet. Options include shorter context, a stricter prompt and a larger model. A larger model may need bigger VMs, so agree the cost first.

**Check:** ask the questions again, compare with the expected facts, then count cut-off prompts (should print `0`).

```bash
kubectl -n arxiv logs ollama-0 --since=1h | grep -c 'truncating input prompt'
```

---

# Epic 4: Continuous integration with Harness

## 4.1 Set up Harness and connect GitHub

**Owner:** You, guided | **Size:** S | **Cluster:** No | **Depends on:** a Harness account and GitHub access | **Blocks:** all of Epics 4 and 5

**Description:** As the project owner, I want Harness connected to both repositories, so that pipelines can run on changes.

**Acceptance criteria**
1. Harness reads both repositories through a connection limited to them.
2. The plan is confirmed to allow hosted builds and Helm deployments. If not, GitHub Actions is the fallback.
3. The account ID and hostname are noted for 4.2.

**Check:** the connection test in Harness succeeds for both repositories.

## 4.2 Let Harness push images without stored keys

**Owner:** Claude; you approve | **Size:** S | **Cluster:** No | **Depends on:** 4.1 | **Blocks:** 4.5

**Description:** As the project owner, I want Harness to use short-lived logins, so that no Google key can leak.

**Acceptance criteria**
1. Harness can push to the image registry and has no other Google permission.
2. Only your Harness account can log in.
3. No key file is created.
4. The Terraform change is applied with `running=false`, so no VM starts.

**Tests:** `terraform test` already checks the account restriction (`everything_enabled_but_stopped`). Then push a small test image from Harness and delete it.

## 4.3 Check every application pull request

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** 3.4, 3.5, 3.6, 4.1 | **Blocks:** 4.5

**Description:** As a developer, I want formatting and tests checked on each pull request, so that defects are caught before merging.

**Acceptance criteria**
1. Formatting, lint, unit and API tests run on every pull request.
2. A failing check blocks merging.
3. The pipeline definition is stored in Git.
4. No secret is available to these checks.

**Check:** open one pull request with a broken test and one with bad formatting. Both must be blocked.

## 4.4 Check every infrastructure pull request

**Owner:** Claude | **Size:** S | **Cluster:** No | **Depends on:** 2.2, 4.1 | **Blocks:** nothing

**Description:** As a developer, I want Terraform, Helm and script changes checked, so that unsafe settings are not merged.

**Acceptance criteria**
1. Terraform format, validation and tests run for each pull request.
2. The Helm lint and safety tests run: private by default, sign-in required, inbound traffic denied.
3. The cluster script tests and a shell script check run.
4. A failing check blocks merging.

**Tests:** `cd/helm_test.sh`, `tests/cluster_script_test.sh`, `terraform test`

## 4.5 Build and push images on merge

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** 4.2, 4.3 | **Blocks:** 5.2

**Description:** As a developer, I want images built automatically after a merge, so that every release can be traced to a commit.

**Acceptance criteria**
1. A merge to `main` produces both images, tagged with the commit.
2. A failed check produces no image.
3. A pull request never pushes an image.
4. The pipeline reads the Google project ID from a Harness secret. The ID is not written in the repository.

**Check:** merge a small change, then find its commit among the tags:

```bash
gcloud artifacts docker images list "us-central1-docker.pkg.dev/$(gcloud config get project)/arxiv" --include-tags
```

---

# Epic 5: Continuous deployment with Harness

## 5.1 Install the Harness delegate

**Owner:** Claude; you store the token | **Size:** S | **Cluster:** Yes | **Depends on:** 2.3, 4.1 | **Blocks:** 5.2

**Description:** As the project owner, I want Harness's agent running inside the cluster, so that it can deploy without opening the cluster to the internet.

**Acceptance criteria**
1. The delegate shows as connected in Harness.
2. It can change only the app's namespace.
3. `up` keeps it when a Harness account is configured, and still works when none is.
4. The token is only in Secret Manager.

**Tests:** `cd/cluster_script_harness_test.sh`. For criterion 2, `kubectl auth can-i` with the delegate's account must say `no` for another namespace.

## 5.2 Deploy the app with approval, test and rollback

**Owner:** Claude | **Size:** M | **Cluster:** Yes | **Depends on:** 2.5, 4.5, 5.1, 5.5 | **Blocks:** 5.3, 5.4

**Description:** As the project owner, I want a merged change released after one approval, so that releases are repeatable and safe.

**Acceptance criteria**
1. Nothing deploys without approval.
2. The deployed images match the approved commit.
3. The smoke test runs after each deployment.
4. A failed deployment or smoke test triggers a rollback.
5. If the cluster is paused, the pipeline stops with a clear message.

**Check:** release a visible change, then compare the running image with the commit:

```bash
kubectl -n arxiv get deploy api -o jsonpath='{.spec.template.spec.containers[0].image}'
```

## 5.3 Deploy database changes separately

**Owner:** Claude | **Size:** S | **Cluster:** Yes | **Depends on:** 2.6, 5.2 | **Blocks:** nothing

**Description:** As the project owner, I want database changes in their own manual pipeline, so that an app release can never affect stored data.

**Acceptance criteria**
1. The pipeline starts only by hand and needs approval.
2. It takes a backup before changing anything and stops if that fails.
3. Paper and chunk counts are the same before and after.

**Check:** release a harmless setting change and compare the counts from 2.3 and 2.4.

## 5.4 Prove automatic rollback

**Owner:** Claude | **Size:** S | **Cluster:** Yes | **Depends on:** 5.2 | **Blocks:** 7.1

**Description:** As the project owner, I want proof that a bad release is undone, so that I can deploy with confidence.

**Acceptance criteria**
1. Given an image that cannot start, when it is deployed, then the previous version is restored without manual work.
2. Given an image that starts but fails the smoke test, the same happens.
3. Harness shows the release as failed.
4. No stored data changes.

**Check:** deploy both kinds of broken image, then run `helm history app -n arxiv` and the smoke test.

## 5.5 Set up the Harness account and configure it for deployment

**Owner:** You, guided; Claude writes the files | **Size:** M | **Cluster:** Yes, for the delegate and cluster connection | **Depends on:** 4.1, 4.2, 5.1 | **Blocks:** 5.2

**Description:** As the project owner, I want my Harness account to know about the image registry, the cluster and the app's charts, so that a deployment pipeline has everything it needs.

**Tasks**
1. In the account from 4.1, create one project for this app, and note the account ID and hostname.
2. Set `harness_account_id` (and `harness_host`, if not `app.harness.io`) in `terraform.tfvars`, then apply `infra`.
3. Create a delegate token in Harness and store it in the `harness-delegate-token` secret with `scripts/seed-secrets.sh`. Install the delegate (5.1).
4. Add the connectors:
   - GitHub, for both repositories (from 4.1).
   - Google Cloud using OIDC, with the values from `terraform output harness_gcp_connector` (4.2).
   - Kubernetes cluster, connecting through the delegate.
5. Add the Google project ID as a Harness secret.
6. Define the service (the `helm/app` chart and both images), the environment and the infrastructure (namespace `arxiv`).

**Acceptance criteria**
1. The connection test succeeds for every connector.
2. No Google key or cluster password is stored in Harness.
3. The service lists the images in the registry by commit tag.
4. Harness definitions that can be stored in Git are in this repository, with no project ID or token in them.
5. The setup steps are written down, so the account can be configured again on a new project.

**Check:** in Harness, run the connection tests and select an image tag for the service.

---

# Epic 6: Operations

## 6.1 Turn on Langfuse tracing

**Owner:** You confirm; Claude implements | **Size:** M | **Cluster:** Only for the release and live checks | **Depends on:** 2.5 | **Blocks:** nothing

**Status:** In progress (2027-01-01). Approved. Code fixes and tests are committed; all 14 new tests pass. Deployed as `d53c427` with tracing on. `/ask`, `/stream`, `/ask-agentic` and feedback returned `200`. Not yet checked: the traces and score in Langfuse Cloud, and Gradio.

**Description:** As a developer, I want to see each step of an answer, so that I can find slow or poor results. Questions, prompts, answers and retrieved text will leave Google Cloud.

**Found by reading the code** (no live trace was run), so turning tracing on is not enough:
- `/ask` and `/stream` record nothing: the tracer calls `span()`, which the installed library (3.9.0) does not have.
- The agent's steps call `create_span` and `end_span`, which the tracer does not have, so their details are lost.
- Feedback fails: the library has `create_score`, not `score()`.
- `compose.yml` and local settings use `LANGFUSE_...`, but the app reads `LANGFUSE__...`, so local tracing is silently off.

This story changes the `arxiv-paper-curator` repository, and the cluster scripts if needed.

**Before starting, you confirm**
- You agree to the data above being sent to Langfuse Cloud (agreed 2027-01-01).
- The account is US (confirmed 2027-01-01), and the chart points to it.
- The keys in Secret Manager come from that cloud account (checked 2027-01-01: the US API returned 200). Keys made in a local Langfuse do not work there.

**Acceptance criteria**
1. A question to `/ask` and to `/stream` each appears as one trace showing embedding, search, prompt and model answer. A cached answer raises no error.
2. A question to `/ask-agentic` appears as one trace showing each agent step and model call.
3. Sending feedback for a trace adds a score to it.
4. With the `LANGFUSE__...` names set, local tracing finds its keys. `compose.yml` uses the same names for the app.
5. With Langfuse unreachable, all three endpoints still answer, and each takes no more than 2 seconds longer than with tracing off.
6. With tracing off or keys missing, answers work and no tracing errors are logged.
7. Tracing can be turned on in an existing install, and the command is documented.
8. Gradio questions appear as traces, through the endpoint it calls.

**Tests:** written with the implementation, in `arxiv-paper-curator/tests/unit`. They check the tracer against the real library's methods, so that a missing method fails. The existing tracer test passes today despite the defects. `cd/helm_test.sh` checks that keys are passed only when tracing is on. The traces themselves are checked in Langfuse.

## 6.2 Send alerts for failures

**Owner:** Claude | **Size:** M | **Cluster:** Yes | **Depends on:** 3.7 | **Blocks:** nothing

**Description:** As the project owner, I want an email when something breaks, so that I do not have to watch dashboards.

**Acceptance criteria**
1. Email is sent for a failed paper load, repeated pod restarts, and a disk above 80%.
2. Alerts are defined in Terraform.
3. Pausing the cluster does not trigger alerts.
4. Each alert says what to do first.

**Tests:** a `terraform test` for the three alerts and the email address, written with the implementation because the resource names are not decided yet. Then force a failed load and confirm the email.

## 6.3 Compare real cost with the budget

**Owner:** You and Claude | **Size:** S | **Cluster:** No | **Depends on:** a few days of billing data | **Blocks:** nothing

**Description:** As the project owner, I want actual cost figures, so that I can choose between pausing and deleting. The current figures are unchecked estimates.

**Acceptance criteria**
1. Cost per day is recorded for running, paused and deleted, or marked as not yet measured.
2. The three largest cost items are named.
3. Decision D4 in the plan is settled.

**Check:** the Google Cloud billing report, grouped by service, for days in each state.

## 6.4 Review access and secrets

**Owner:** Claude | **Size:** M | **Cluster:** Yes | **Depends on:** 2.5 | **Blocks:** nothing

**Description:** As the project owner, I want access limited to what is needed, so that the pilot is safe to share.

**Acceptance criteria**
1. A pod without permission cannot reach Postgres, Redis, OpenSearch or Ollama.
2. Nothing is reachable from the internet.
3. Unused secret versions are disabled.
4. Images are scanned, and serious findings are fixed or accepted in writing.

**Tests:** `cd/helm_test.sh` checks the rules in the charts. For the live rule, this must fail with a timeout:

```bash
kubectl -n arxiv run probe --rm -i --restart=Never --image=busybox -- nc -zv -w 5 postgres 5432
```

## 6.5 Open the Gradio app for testing with one command

**Owner:** Claude | **Size:** S | **Cluster:** Yes | **Depends on:** nothing | **Blocks:** nothing

**Status:** Done (2026-12-31); this story was written after the first version. From `scripts`, on port 17861, the checks passed and Gradio returned `200`; a missing project stopped the script. A busy port was reported correctly before the move. `-Install`, the missing-tool messages and fetching missing cluster credentials have not been tested.

**Description:** As the project owner, I want one command that opens Gradio on my machine, so that I can test it without remembering the `kubectl` command.

The script is `scripts/gradio-forward.ps1`, with `scripts/gradio-forward.cmd` to launch it and `scripts/gradio-forward.README.md` for prerequisites and options.

**Acceptance criteria**
1. Given the prerequisites are met, when the script runs, then Gradio answers at `http://localhost:7861` until Ctrl+C is pressed.
2. Before forwarding, it checks the tools, the Google Cloud login, the cluster context, the `gradio` service and the local port, and stops with a message saying what failed.
3. Missing tools are installed only when `-Install` is given.
4. `-CheckOnly` runs the checks without forwarding.
5. `-LocalPort` uses another port.
6. Fetching missing cluster credentials leaves the current `kubectl` context unchanged.
7. No project ID is written in the script or its README. The script uses `-Project`, or else the current `gcloud` project.
8. The script shows which project it uses, and stops if none is set.

**Check:** in PowerShell, from the repository folder:

```powershell
.\scripts\gradio-forward.cmd -CheckOnly
.\scripts\gradio-forward.cmd              # then open http://localhost:7861
```

---

# Epic 7: Handover

## 7.1 Write the runbook

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** 2.7, 5.4 | **Blocks:** 7.2

**Description:** As the project owner, I want one operating guide, so that I can run the system without help.

**Acceptance criteria**
1. It covers deploy, pause, delete, restore, re-index, key rotation and complete removal.
2. Every command has been run as written.
3. It says which shell to use for each command.
4. It covers the known problems: Norton, a changed home IP, and Jina balance.

**Check:** you complete one key rotation and one restore using only the guide.

## 7.2 Accept the finished pilot

**Owner:** You and Claude | **Size:** M | **Cluster:** Yes | **Depends on:** Epics 2 to 6 | **Blocks:** nothing

**Description:** As the project owner, I want to see everything work together once, so that I can sign the pilot off.

**Acceptance criteria**
1. In one session: start from nothing, load papers, ask questions, release a change, roll back, restore, and pause.
2. All automated tests pass.
3. Remaining defects are listed and accepted.

**Check:** follow the runbook from `up` to `pause` and record each result.

---

# Backlog

## B.1 Create embeddings in the cluster with Ollama

**Owner:** Claude | **Size:** L | **Cluster:** Yes, to test | **Depends on:** 3.1, 3.2 | **Blocks:** nothing

**Description:** As the project owner, I want embeddings created inside the cluster, so that the app needs no outside account or balance.

**Acceptance criteria**
1. A setting chooses Jina or Ollama. Jina stays the default.
2. With Ollama chosen, papers are indexed and questions answered with no Jina key present.
3. The model's vector size matches the index, or the index is recreated.
4. The whole index is rebuilt when the provider changes, because the two cannot be mixed.
5. Airflow is allowed to reach Ollama, which network rules block today, and memory is sufficient.
6. Quality and speed are compared with Jina using the questions from 2.5.

**Tests:** `app/test_ollama_embeddings.py`. It assumes a model with 1024 dimensions.

## B.2 Make the app public behind Google sign-in

**Owner:** Claude and you | **Size:** L | **Cluster:** Yes | **Depends on:** Epics 2 and 3, a domain, the guests' Google accounts | **Blocks:** nothing

**Description:** As the project owner, I want invited people to open the app in a browser, so that I can share the pilot safely.

**Acceptance criteria**
1. Both addresses use HTTPS with a valid certificate.
2. Traffic stays blocked until both addresses are proven to redirect to Google sign-in.
3. An invited account gets in, and another account is refused.
4. A long answer completes without being cut off.
5. `cluster.sh down` also removes the load balancer.

**Tests:** `cd/helm_test.sh` checks that public access cannot be turned on without sign-in. When criterion 5 is implemented, replace the "down stops while a public load balancer exists" check in `tests/cluster_script_test.sh`. The live check is step 5 of "Make it public" in `helm/README.md`.

## B.3 Skip large PDFs during paper loading

**Owner:** Claude | **Size:** M | **Cluster:** No | **Depends on:** nothing | **Blocks:** nothing

**Description:** As the project owner, I want PDFs over 5 MB skipped before they are downloaded, so that paper loading does not spend time on them or report them as errors. Today the size and page limits (20 MB, 30 pages) are checked only after the download, and a paper over either one is reported as `Docling parsing returned no result`, as happened with `2612.47326v1.pdf`. The page count is not known before downloading, so size is used for that decision.

This story changes the `arxiv-paper-curator` repository.

**Acceptance criteria**
1. A PDF whose reported size (`Content-Length`) is over 5 MB is not downloaded.
2. When no size is reported, the download stops once it passes 5 MB, and the partial file is removed.
3. A PDF of 5 MB or less but over 30 pages is not parsed, and the downloaded file is deleted.
4. An already cached PDF over 5 MB is not parsed.
5. A skipped paper is logged with the reason and is not counted as a download failure, parse failure or error.
6. A skipped paper is still saved with its title, authors and abstract.
7. A skipped paper does not stop the others.
8. The size limit is one setting, `PDF_PARSER__MAX_FILE_SIZE_MB`, with a default of 5 in the config and `.env.example`.

**Tests:** written with the implementation, in `arxiv-paper-curator/tests/unit`. The existing test that expects `Docling parsing returned no result` changes with it.
